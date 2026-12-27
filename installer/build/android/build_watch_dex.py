#!/usr/bin/env python
"""构建 Root 守望守护进程 dex（watch_daemon.dex）并放入 Flutter assets。

守护进程（android/daemon/src/com/auradsp/watch/*.java）以 root
app_process 运行，独立于 App 进程（后台冻结规避，见 WatchDaemon 注释）。
产物：app/auradsp_app/android/app/src/main/assets/watch_daemon.dex
App 首次开启增强模式时把该 asset 经 su 复制到设备并拉起。

用法：
    python tools/run.py build-watch-dex [--sdk <AndroidSDK>]
    python installer/build/android/build_watch_dex.py [--sdk <AndroidSDK>]

SDK 解析顺序：--sdk > ANDROID_HOME > ANDROID_SDK_ROOT > ANDROID_SDK >
toolchain android.sdk_root > local.properties > 本机默认路径。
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
if ROOT not in sys.path:
    sys.path.insert(0, ROOT)
APP = os.path.join(ROOT, "app", "auradsp_app")
SRC = os.path.join(APP, "android", "daemon", "src")
ASSET_DIR = os.path.join(APP, "android", "app", "src", "main", "assets")
ASSET = os.path.join(ASSET_DIR, "watch_daemon.dex")
MIN_API = "26"


def _unescape_properties(value: str) -> str:
    out = []
    i = 0
    while i < len(value):
        ch = value[i]
        if ch == "\\" and i + 1 < len(value) and value[i + 1] in ":\\ ":
            out.append(value[i + 1])
            i += 2
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def _toolchain_sdk() -> str | None:
    try:
        from installer.build.common import load_toolchain_module

        tc = load_toolchain_module()
        if tc is None:
            return None
        raw = str(tc.android("sdk_root") or "").strip()
        return raw or None
    except Exception:
        return None


def _local_properties_sdk() -> str | None:
    local = os.path.join(APP, "android", "local.properties")
    if not os.path.isfile(local):
        return None
    try:
        with open(local, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError:
        return None
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("sdk.dir="):
            raw = _unescape_properties(line.split("=", 1)[1].strip())
            if raw:
                return raw
    return None


def _default_sdk_candidates():
    local_app = os.environ.get("LOCALAPPDATA")
    if local_app:
        yield os.path.join(local_app, "Android", "Sdk")
    home = os.path.expanduser("~")
    yield os.path.join(home, "Android", "Sdk")
    yield os.path.join(home, "Library", "Android", "sdk")


def find_sdk(explicit: str | None) -> str:
    candidates = [
        explicit,
        os.environ.get("ANDROID_HOME"),
        os.environ.get("ANDROID_SDK_ROOT"),
        os.environ.get("ANDROID_SDK"),
        _toolchain_sdk(),
        _local_properties_sdk(),
        *_default_sdk_candidates(),
    ]
    for cand in candidates:
        if cand and os.path.isdir(os.path.join(cand, "platforms")):
            return cand
    raise SystemExit("Android SDK not found; pass --sdk, set ANDROID_HOME, "
                     "or configure toolchain android.sdk_root / local.properties")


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


def tool_versions(android_jar: str, d8: str, javac: str | None) -> str:
    """RV27 E-06：声明实际选用的工具版本（最高版本策略的可见性）。

    dex 字节随 android.jar/d8/javac 版本漂移，--check 假红时先看这里
    是否与入库 dex 的生成机一致，再判断源码是否真漂移。"""
    jar_ver = os.path.basename(os.path.dirname(android_jar))
    d8_ver = os.path.basename(os.path.dirname(d8))
    return (f"android.jar={jar_ver} d8={d8_ver} "
            f"javac={javac or '未找到'}")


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
    print(f"watch-dex 工具: {tool_versions(android_jar, d8, javac)}")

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
                print("watch_daemon.dex 与源码不一致（或工具版本与生成机"
                      "不同，见上方工具行），请重跑 "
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
