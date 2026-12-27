#!/usr/bin/env python3
"""build_module.py — package the AuraDSP KSU module zip.

Inputs:  ksu_module/ (module skeleton) + ../hal/effect/build/libauradsp_effect.so
Output:  ksu_module/out/AuraDSP_Engine_v<ver>.zip

版本双线规范（docs/10-架构/版本双线规范-2026-12-08.md）：
本模块走独立版本线，与 Win/Linux/Android App 的主线版本解耦。
version / versionCode 由 module.prop 读取，文件名自动生成为
AuraDSP_Engine_v{version}.zip（例如 0.1.0 -> AuraDSP_Engine_v0.1.0.zip）。

Install: adb push out/AuraDSP_Engine_v*.zip /data/local/tmp/
         su -c 'ksud module install /data/local/tmp/AuraDSP_Engine_v*.zip'
Reboot to activate (post-fs-data.sh runs before audio services start).

The .so is stripped at packaging time (the build keeps symbols for addr2line).
"""
import os
import re
import shutil
import struct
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
            # 版本号数值序（字典序会把 9.x 排到 30.x 前，AND-35）。
            def _ver_key(p):
                return [int(x) if x.isdigit() else 0
                        for x in re.split(r"[._-]", p.name)]
            roots.extend(sorted((p for p in ndk.iterdir() if p.is_dir()),
                                key=_ver_key, reverse=True))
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

REQUIRED_EXPORTS = ("createEffect", "destroyEffect", "queryEffect")
EM_AARCH64 = 183


def validate_so(path):
    """AND-35：打包前验 .so 身份——ELF64/AArch64/DYN + 三导出齐全。

    陈旧/错 ABI/spike 产物此前只查存在就进正式模块包，装机才暴露。
    返回错误字符串，None = 通过。纯标准库解析，不依赖 readelf。
    """
    data = Path(path).read_bytes()
    if len(data) < 64 or data[:4] != b"\x7fELF":
        return "not an ELF file"
    if data[4] != 2 or data[5] != 1:
        return "not ELF64 little-endian"
    e_type, e_machine = struct.unpack_from("<HH", data, 16)
    if e_type != 3:
        return f"not a shared object (e_type={e_type})"
    if e_machine != EM_AARCH64:
        return f"wrong ABI (e_machine={e_machine}, want AArch64)"
    e_shoff = struct.unpack_from("<Q", data, 0x28)[0]
    e_shentsize, e_shnum = struct.unpack_from("<HH", data, 0x3A)
    if e_shoff == 0 or e_shentsize < 64 or e_shnum == 0:
        return "no section headers (cannot verify exports)"
    sections = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        if off + 64 > len(data):
            return "truncated section headers"
        sh_type = struct.unpack_from("<I", data, off + 4)[0]
        sh_offset, sh_size = struct.unpack_from("<QQ", data, off + 24)
        sh_link = struct.unpack_from("<I", data, off + 40)[0]
        sh_entsize = struct.unpack_from("<Q", data, off + 56)[0]
        sections.append((sh_type, sh_offset, sh_size, sh_link, sh_entsize))
    exports = set()
    for sh_type, sh_offset, sh_size, sh_link, sh_entsize in sections:
        if sh_type != 11 or sh_entsize == 0:  # SHT_DYNSYM
            continue
        if sh_link >= len(sections):
            return "dynsym strtab link out of range"
        _, str_off, str_size, _, _ = sections[sh_link]
        strtab = data[str_off:str_off + str_size]
        for j in range(sh_size // sh_entsize):
            soff = sh_offset + j * sh_entsize
            if soff + 24 > len(data):
                return "truncated dynsym"
            st_name = struct.unpack_from("<I", data, soff)[0]
            st_info = data[soff + 4]
            st_shndx = struct.unpack_from("<H", data, soff + 6)[0]
            if st_shndx == 0 or (st_info >> 4) not in (1, 2):
                continue
            end = strtab.find(b"\x00", st_name)
            if end < 0:
                continue
            exports.add(strtab[st_name:end].decode("utf-8", "replace"))
    missing = [name for name in REQUIRED_EXPORTS if name not in exports]
    if missing:
        return f"missing exports: {', '.join(missing)}"
    return None


def check_freshness(so_path):
    """AND-35/RV27 E-07：.so 不得旧于全部 HAL 输入（陈旧产物假绿进包）。

    基线含 hal 源码、engine 内核、platform-src AIDL 源、aidl-gen 生成桩
    与 stubs——仅引擎侧变更 + 缺 NDK 时 auto 沿用旧 .so 也在此判红，
    不再只看 hal/{effect,src,include}。"""
    root = Path(ANDROID_DIR)
    hal = root / "hal"
    newest = 0.0
    newest_name = ""
    bases = (hal / "effect", hal / "src", hal / "include",
             root / "engine", root / "platform-src",
             root / "aidl-gen", root / "stubs")
    for base in bases:
        if not base.is_dir():
            continue
        for f in base.rglob("*"):
            if "build" in f.parts:
                continue
            if f.is_file() and f.suffix in (
                    ".cpp", ".h", ".hpp", ".c", ".txt", ".aidl", ".cmake"):
                mtime = f.stat().st_mtime
                if mtime > newest:
                    newest, newest_name = mtime, str(f)
    if Path(so_path).stat().st_mtime < newest:
        return (f"stale .so: older than {newest_name} "
                "(rebuild hal/effect, or pass --allow-stale)")
    return None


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
    err = validate_so(SO_SRC)
    if err:
        print(f"ERROR: {SO_SRC}: {err}")
        return 1
    if "--allow-stale" not in sys.argv:
        err = check_freshness(SO_SRC)
        if err:
            print(f"ERROR: {err}")
            return 1
    prop = open(os.path.join(HERE, "module.prop"), encoding="utf-8").read()
    ver_match = re.search(r"^version=(.+)$", prop, re.M)
    code_match = re.search(r"^versionCode=(.+)$", prop, re.M)
    if not ver_match or not code_match:
        print("ERROR: module.prop missing version/versionCode")
        return 1
    ver = ver_match.group(1).strip()
    code = code_match.group(1).strip()
    # AND-35：version 直接拼 zip 文件名，先白名单清洗防路径注入。
    if not re.fullmatch(r"[0-9A-Za-z][0-9A-Za-z._-]*", ver):
        print(f"ERROR: unsafe version in module.prop: {ver!r}")
        return 1
    if not code.isdigit():
        print(f"ERROR: versionCode not numeric: {code!r}")
        return 1

    work = os.path.join(OUT, "pkg")
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(os.path.join(work, "files"))

    for name in MODULE_FILES:
        shutil.copy2(os.path.join(HERE, name), os.path.join(work, name))

    so_dst = os.path.join(work, "files", "libauradsp_effect.so")
    strip = find_strip()
    if not strip:
        # AND-35：strip 缺失照常打包会改变体积与符号面，正式包拒绝。
        print("ERROR: llvm-strip not found (set AURADSP_NDK/ANDROID_NDK)")
        return 1
    subprocess.run([strip, "--strip-unneeded", SO_SRC, "-o", so_dst], check=True)
    print(f"[pkg] stripped with {strip}: {os.path.getsize(SO_SRC)} "
          f"-> {os.path.getsize(so_dst)} bytes")

    # 双线版本规范：文件名只带版本号，不带 code（模块名 AuraDSP Engine）。
    # 老格式 auradsp_effect_<ver>_code<code>.zip 已废弃。
    zip_path = os.path.join(OUT, f"AuraDSP_Engine_v{ver}.zip")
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
