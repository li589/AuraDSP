#!/usr/bin/env python
"""构建 Root 守望守护进程 dex（watch_daemon.dex）并放入 Flutter assets。

守护进程（android/daemon/src/com/auradsp/watch/*.java）以 root
app_process 运行，独立于 App 进程（后台冻结规避，见 WatchDaemon 注释）。
产物：app/auradsp_app/android/app/src/main/assets/watch_daemon.dex
App 首次开启增强模式时把该 asset 经 su 复制到设备并拉起。

用法：
    python tools/bin/build_watch_dex.py [--sdk <AndroidSDK>]

SDK 解析顺序：--sdk > ANDROID_HOME > ANDROID_SDK_ROOT > 本机默认路径。
javac 必须在 PATH（本仓库约定 JDK 17）。
"""
from __future__ import annotations

import argparse
import glob
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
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
        r"D:\myPrograms\AndroidDevelop\Android-SDK",
    ):
        if cand and os.path.isdir(os.path.join(cand, "platforms")):
            return cand
    raise SystemExit("Android SDK not found; pass --sdk or set ANDROID_HOME")


def pick_android_jar(sdk: str) -> str:
    jars = sorted(glob.glob(os.path.join(sdk, "platforms", "android-*", "android.jar")))
    if not jars:
        raise SystemExit(f"no android.jar under {sdk}/platforms")
    return jars[-1]


def pick_d8(sdk: str) -> str:
    bats = sorted(glob.glob(os.path.join(sdk, "build-tools", "*", "d8.bat")))
    if not bats:
        raise SystemExit(f"no d8.bat under {sdk}/build-tools")
    return bats[-1]


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sdk")
    args = ap.parse_args()
    sdk = find_sdk(args.sdk)
    android_jar = pick_android_jar(sdk)
    d8 = pick_d8(sdk)
    javac = shutil.which("javac")
    if not javac:
        raise SystemExit("javac not found on PATH")

    sources = glob.glob(os.path.join(SRC, "com", "auradsp", "watch", "*.java"))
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
        subprocess.run(
            ["cmd", "/c", d8, "--min-api", MIN_API, "--output", tmp, classes_jar],
            check=True,
        )
        dex = os.path.join(tmp, "classes.dex")
        if not os.path.exists(dex):
            raise SystemExit("d8 produced no classes.dex")
        os.makedirs(ASSET_DIR, exist_ok=True)
        shutil.copyfile(dex, ASSET)
        size = os.path.getsize(ASSET)
        print(f"watch daemon dex -> {os.path.relpath(ASSET, ROOT)} ({size} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
