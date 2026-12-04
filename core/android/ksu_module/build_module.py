#!/usr/bin/env python3
"""build_module.py — package the AuraDSP KSU module zip.

Inputs:  ksu_module/ (module skeleton) + ../hal/effect/build/libauradsp_effect.so
Output:  ksu_module/out/auradsp_effect_v<ver>.zip

Install: adb push out/auradsp_effect_v*.zip /data/local/tmp/
         su -c 'ksud module install /data/local/tmp/auradsp_effect_v*.zip'
Reboot to activate (post-fs-data.sh runs before audio services start).

The .so is stripped at packaging time (the build keeps symbols for addr2line).
"""
import os
import re
import shutil
import subprocess
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ANDROID_DIR = os.path.dirname(HERE)
SO_SRC = os.path.join(ANDROID_DIR, "hal", "effect", "build", "libauradsp_effect.so")
STRIP = r"D:/myPrograms/AndroidDevelop/Android-SDK/ndk/30.0.14904198/toolchains/llvm/prebuilt/windows-x86_64/bin/llvm-strip.exe"
OUT = os.path.join(HERE, "out")

MODULE_FILES = [
    "module.prop",
    "post-fs-data.sh",
    "service.sh",
    "customize.sh",
    "uninstall.sh",
    "sepolicy.rule",
]


def main() -> int:
    if not os.path.isfile(SO_SRC):
        print(f"ERROR: missing {SO_SRC} — build hal/effect first")
        return 1
    prop = open(os.path.join(HERE, "module.prop"), encoding="utf-8").read()
    ver = re.search(r"^version=(.+)$", prop, re.M).group(1).strip()
    code = re.search(r"^versionCode=(.+)$", prop, re.M).group(1).strip()

    work = os.path.join(OUT, "pkg")
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(os.path.join(work, "files"))

    for name in MODULE_FILES:
        shutil.copy2(os.path.join(HERE, name), os.path.join(work, name))

    so_dst = os.path.join(work, "files", "libauradsp_effect.so")
    if os.path.isfile(STRIP):
        subprocess.run([STRIP, "--strip-unneeded", SO_SRC, "-o", so_dst], check=True)
        print(f"[pkg] stripped: {os.path.getsize(SO_SRC)} -> {os.path.getsize(so_dst)} bytes")
    else:
        shutil.copy2(SO_SRC, so_dst)
        print("[pkg] WARN: llvm-strip not found, packaging unstripped .so")

    zip_path = os.path.join(OUT, f"auradsp_effect_{ver}_code{code}.zip")
    if os.path.exists(zip_path):
        os.remove(zip_path)
    with zipfile.ZipFile(zip_path, "w", zipfile.ZIP_DEFLATED) as z:
        for name in MODULE_FILES:
            z.write(os.path.join(work, name), name)
        z.write(so_dst, "files/libauradsp_effect.so")
    print(f"[pkg] {zip_path} ({os.path.getsize(zip_path)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
