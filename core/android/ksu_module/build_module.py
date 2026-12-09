#!/usr/bin/env python3
"""build_module.py — package the AuraDSP KSU module zip.

Inputs:  ksu_module/ (module skeleton) + ../hal/effect/build/libauradsp_effect.so
Output:  ksu_module/out/AuaraDSP_Engine_v<ver>.zip

版本双线规范（docs/10-架构/版本双线规范-2026-12-08.md）：
本模块走独立版本线，与 Win/Linux/Android App 的主线版本解耦。
version / versionCode 由 module.prop 读取，文件名自动生成为
AuaraDSP_Engine_v{version}.zip（例如 0.1.0 -> AuaraDSP_Engine_v0.1.0.zip）。

Install: adb push out/AuaraDSP_Engine_v*.zip /data/local/tmp/
         su -c 'ksud module install /data/local/tmp/AuaraDSP_Engine_v*.zip'
Reboot to activate (post-fs-data.sh runs before audio services start).

The .so is stripped at packaging time (the build keeps symbols for addr2line).
"""
import os
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
ANDROID_DIR = os.path.dirname(HERE)
SO_SRC = os.path.join(ANDROID_DIR, "hal", "effect", "build", "libauradsp_effect.so")
OUT = os.path.join(HERE, "out")


def _unescape_properties(value):
    """properties 文件的转义反转义（五域 G4-5）：`\\:` / `\\\\` / `\\ ` 还原。
    Windows 的 local.properties 常写成 `sdk.dir=D\\:\\\\Android\\\\Sdk`，
    不还原会得到带反斜杠的假路径。"""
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


def _sdk_roots():
    roots = []
    for name in ("ANDROID_HOME", "ANDROID_SDK_ROOT", "ANDROID_SDK"):
        raw = os.environ.get(name)
        if raw:
            roots.append(Path(raw))
    local = Path(HERE).parents[2] / "app" / "auradsp_app" / "android" / "local.properties"
    if local.is_file():
        for line in local.read_text(encoding="utf-8", errors="replace").splitlines():
            line = line.strip()
            if line.startswith(("sdk.dir=", "ndk.dir=")):
                roots.append(Path(_unescape_properties(line.split("=", 1)[1].strip())))
    return [p for p in roots if p.is_dir()]


def _ndk_roots():
    roots = []
    for name in ("AURADSP_NDK", "ANDROID_NDK_HOME", "ANDROID_NDK"):
        raw = os.environ.get(name)
        if raw:
            roots.append(Path(raw))
    for sdk in _sdk_roots():
        ndk = sdk / "ndk"
        if ndk.is_dir():
            roots.extend(sorted((p for p in ndk.iterdir() if p.is_dir()),
                                key=lambda p: p.name, reverse=True))
        if (sdk / "toolchains" / "llvm").is_dir():
            roots.append(sdk)
    return [p for p in roots if p.is_dir()]


def find_strip():
    """按 NDK env/SDK 目录/PATH 定位 llvm-strip，不硬编码本机路径。"""
    host_tags = ("windows-x86_64", "linux-x86_64", "darwin-x86_64")
    exe = "llvm-strip.exe" if os.name == "nt" else "llvm-strip"
    for ndk in _ndk_roots():
        for tag in host_tags:
            candidate = ndk / "toolchains" / "llvm" / "prebuilt" / tag / "bin" / exe
            if candidate.is_file():
                return str(candidate)
    found = shutil.which("llvm-strip") or shutil.which(exe)
    return found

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
    ver_match = re.search(r"^version=(.+)$", prop, re.M)
    code_match = re.search(r"^versionCode=(.+)$", prop, re.M)
    if not ver_match or not code_match:
        print("ERROR: module.prop missing version/versionCode")
        return 1
    ver = ver_match.group(1).strip()
    code = code_match.group(1).strip()

    work = os.path.join(OUT, "pkg")
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(os.path.join(work, "files"))

    for name in MODULE_FILES:
        shutil.copy2(os.path.join(HERE, name), os.path.join(work, name))

    so_dst = os.path.join(work, "files", "libauradsp_effect.so")
    strip = find_strip()
    if strip:
        subprocess.run([strip, "--strip-unneeded", SO_SRC, "-o", so_dst], check=True)
        print(f"[pkg] stripped with {strip}: {os.path.getsize(SO_SRC)} "
              f"-> {os.path.getsize(so_dst)} bytes")
    else:
        shutil.copy2(SO_SRC, so_dst)
        print("[pkg] WARN: llvm-strip not found, packaging unstripped .so")

    # 双线版本规范：文件名只带版本号，不带 code（模块名 AuraDSP Engine）。
    # 老格式 auradsp_effect_<ver>_code<code>.zip 已废弃。
    zip_path = os.path.join(OUT, f"AuaraDSP_Engine_v{ver}.zip")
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
