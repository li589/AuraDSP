#!/usr/bin/env python
"""构建 Root 守望守护进程 dex（watch_daemon.dex）并放入 Flutter assets。

守护进程（android/daemon/src/com/auradsp/watch/*.java）以 root
app_process 运行，独立于 App 进程（后台冻结规避，见 WatchDaemon 注释）。
产物：app/auradsp_app/android/app/src/main/assets/watch_daemon.dex
App 首次开启增强模式时把该 asset 经 su 复制到设备并拉起。

用法：
    python tools/run.py build-watch-dex [--sdk <AndroidSDK>]
    python installer/build/android/build_watch_dex.py [--sdk <AndroidSDK>]

SDK 解析顺序：--sdk > ANDROID_HOME > ANDROID_SDK_ROOT > 本机默认路径。
javac 必须在 PATH（本仓库约定 JDK 17）。
"""
from __future__ import annotations

import argparse
import glob
import hashlib
import re
import os
import shutil
import subprocess
import sys
import tempfile

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.dirname(os.path.abspath(__file__)))))
APP = os.path.join(ROOT, "app", "auradsp_app")
SRC = os.path.join(APP, "android", "daemon", "src")
ASSET_DIR = os.path.join(APP, "android", "app", "src", "main", "assets")
ASSET = os.path.join(ASSET_DIR, "watch_daemon.dex")
MIN_API = "26"


def find_sdk(explicit: str | None) -> str:
    for cand in (
        explicit,
        os.environ.get("ANDROID_HOME"),
        os.environ.get("ANDROID_SDK_ROOT"),
    ):
        if cand and os.path.isdir(os.path.join(cand, "platforms")):
            return cand
    raise SystemExit("Android SDK not found; pass --sdk or set ANDROID_HOME")


def _version_key(path: str):
    """TLS-66：版本号数值排序（字典序下 android-9 > android-34）。"""
    nums = [int(n) for n in re.findall(r"\d+", os.path.basename(
        os.path.dirname(path)))]
    return nums or [0]


def pick_android_jar(sdk: str) -> str:
    jars = glob.glob(os.path.join(sdk, "platforms", "android-*", "android.jar"))
    if not jars:
        raise SystemExit(f"no android.jar under {sdk}/platforms")
    return max(jars, key=_version_key)


def pick_d8(sdk: str) -> str:
    # TLS-66：d8 按平台选可执行名（Windows d8.bat / POSIX d8）
    name = "d8.bat" if os.name == "nt" else "d8"
    cands = glob.glob(os.path.join(sdk, "build-tools", "*", name))
    if not cands:
        raise SystemExit(f"no {name} under {sdk}/build-tools")
    return max(cands, key=_version_key)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sdk")
    ap.add_argument("--check", action="store_true",
                    help="重建到临时目录并与入库 dex 比对哈希，漂移退出 1")
    args = ap.parse_args(argv)
    sdk = find_sdk(args.sdk)
    android_jar = pick_android_jar(sdk)
    d8 = pick_d8(sdk)
    javac = shutil.which("javac")
    if not javac:
        raise SystemExit("javac not found on PATH")

    sources = sorted(glob.glob(
        os.path.join(SRC, "com", "auradsp", "watch", "*.java")))
    if not sources:
        raise SystemExit(f"no daemon sources under {SRC}")

    with tempfile.TemporaryDirectory(prefix="auradsp_watch_") as tmp:
        classes = os.path.join(tmp, "classes")
        os.makedirs(classes)
        subprocess.run(
            [javac, "-encoding", "UTF-8", "-source", "8", "-target", "8",
             "-bootclasspath", android_jar, "-d", classes, *sources],
            check=True,
        )
        # d8 只吃 class 文件/jar（目录不支持）：先打 jar 再 dex。
        jar_tool = shutil.which("jar")
        if not jar_tool:
            raise SystemExit("jar not found on PATH")
        classes_jar = os.path.join(tmp, "classes.jar")
        subprocess.run(
            [jar_tool, "cf", classes_jar, "-C", classes, "."],
            check=True,
        )
        d8_cmd = (["cmd", "/c", d8] if os.name == "nt" else [d8]) + [
            "--min-api", MIN_API, "--output", tmp, classes_jar]
        subprocess.run(d8_cmd, check=True)
        dex = os.path.join(tmp, "classes.dex")
        if not os.path.exists(dex):
            raise SystemExit("d8 produced no classes.dex")
        if args.check:
            # TLS-66：产物新鲜度门——Java 源改了忘重跑在此判红
            def _sha(path):
                return hashlib.sha256(open(path, "rb").read()).hexdigest()
            if not os.path.isfile(ASSET) or _sha(dex) != _sha(ASSET):
                print("watch_daemon.dex 与源码不一致，请重跑 "
                      "python tools/run.py build-watch-dex")
                return 1
            print("watch_daemon.dex 新鲜度 OK")
            return 0
        os.makedirs(ASSET_DIR, exist_ok=True)
        shutil.copyfile(dex, ASSET)
        size = os.path.getsize(ASSET)
        print(f"watch daemon dex -> {os.path.relpath(ASSET, ROOT)} ({size} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
