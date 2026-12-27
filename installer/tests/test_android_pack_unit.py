#!/usr/bin/env python3
"""Android 打包内核单测（M-A5，2026-12-04）。

只测纯函数与参数契约：不构建 Flutter、不调用 apksigner、不连设备。
与 `test/smoke/smoke_android_installer_contract.py` 的分工：

- smoke 守「文件/接线/CI/忽略规则」这些静态事实；
- 本文件守「命名、ELF 对齐、APK/AAB/KSU 结构校验、清单格式」这些行为。

不引入 pytest：本仓测试一律 `python <file>` 直跑，CI 亦同。
"""

from __future__ import annotations

import os
import struct
import sys
import tempfile
import zipfile
from contextlib import ExitStack
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

_INSTALLER = Path(__file__).resolve().parents[1]
if str(_INSTALLER) not in sys.path:
    sys.path.insert(0, str(_INSTALLER))

from packkit import naming, paths  # noqa: E402
from packkit.android import artifacts, cli, release_plan, signing  # noqa: E402

FAILURES: list[str] = []


def check(name: str, cond: bool, extra: str = "") -> None:
    print(f"  {'PASS' if cond else 'FAIL'} {name} {extra}")
    if not cond:
        FAILURES.append(name)


def elf64(align: int) -> bytes:
    ehdr = bytearray(64)
    ehdr[0:4] = b"\x7fELF"
    ehdr[4] = 2
    ehdr[5] = 1
    struct.pack_into("<Q", ehdr, 0x20, 64)
    struct.pack_into("<H", ehdr, 0x36, 56)
    struct.pack_into("<H", ehdr, 0x38, 1)
    phdr = bytearray(56)
    struct.pack_into("<I", phdr, 0, 1)
    struct.pack_into("<Q", phdr, 48, align)
    return bytes(ehdr + phdr)


def elf32(align: int) -> bytes:
    ehdr = bytearray(52)
    ehdr[0:4] = b"\x7fELF"
    ehdr[4] = 1
    ehdr[5] = 1
    struct.pack_into("<I", ehdr, 0x1C, 52)
    struct.pack_into("<H", ehdr, 0x2A, 32)
    struct.pack_into("<H", ehdr, 0x2C, 1)
    phdr = bytearray(32)
    struct.pack_into("<I", phdr, 0, 1)
    struct.pack_into("<I", phdr, 28, align)
    return bytes(ehdr + phdr)


def make_apk(path: Path, abis, *, align: int = 0x4000,
             libs=artifacts.REQUIRED_LIBS, manifest=True,
             lib_bytes: bytes | None = None) -> Path:
    with zipfile.ZipFile(path, "w") as z:
        if manifest:
            z.writestr("AndroidManifest.xml", b"<manifest/>")
        for abi in abis:
            for lib in libs:
                z.writestr(f"lib/{abi}/{lib}",
                           elf64(align) if lib_bytes is None else lib_bytes)
    return path


def make_aab(path: Path, abis, *, align: int = 0x4000) -> Path:
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("base/manifest/AndroidManifest.xml", b"<manifest/>")
        for abi in abis:
            for lib in artifacts.REQUIRED_LIBS:
                z.writestr(f"base/lib/{abi}/{lib}", elf64(align))
    return path


def make_ksu(path: Path, version: str = "0.5.8",
             code: str = "13", *, missing: str = "",
             prop_text: str | None = None) -> Path:
    with zipfile.ZipFile(path, "w") as z:
        for entry in artifacts.KSU_REQUIRED_ENTRIES:
            if entry == missing:
                continue
            if entry == "module.prop":
                z.writestr(entry, prop_text if prop_text is not None
                           else f"version={version}\nversionCode={code}\n")
            else:
                z.writestr(entry, b"")
    return path


# ---------------------------------------------------------------------------
# 命名
# ---------------------------------------------------------------------------

def test_naming() -> None:
    print("== Android 命名 ==")
    check("ANDROID_MODES 顺序",
          naming.ANDROID_MODES == ("arm64-v8a", "armeabi-v7a", "universal",
                                   "aab", "ksu"))
    n = naming.AndroidArtifactNames(
        version="0.1.0", tag="v0.1.0", module_version="0.5.8",
        module_code="13")
    check("arm64 split", n.build("arm64-v8a")
          == "AuraDSP-v0.1.0-android-arm64-v8a.apk")
    check("armv7 split", n.build("armeabi-v7a")
          == "AuraDSP-v0.1.0-android-armeabi-v7a.apk")
    check("universal", n.build("universal")
          == "AuraDSP-v0.1.0-android-universal.apk")
    check("aab", n.build("aab") == "AuraDSP-v0.1.0.aab")
    check("ksu 版本自动补 v", n.build("ksu")
          == "AuraDSP-KSU-v0.5.8-code13.zip")
    check("ksu 缺 module 版本时退回 tag",
          naming.AndroidArtifactNames("0.1.0", "v0.1.0").build("ksu")
          == "AuraDSP-KSU-v0.1.0-code1.zip")
    check("交付名 = 构建名", all(n.delivery(m) == n.build(m)
                                for m in naming.ANDROID_MODES))


# ---------------------------------------------------------------------------
# ELF / APK / AAB / KSU
# ---------------------------------------------------------------------------

def test_elf() -> None:
    print("== ELF 对齐解析 ==")
    check("ELF64 16KB", artifacts.elf_load_alignments(elf64(0x4000)) == [0x4000])
    check("ELF64 4KB", artifacts.elf_load_alignments(elf64(0x1000)) == [0x1000])
    check("ELF32 16KB", artifacts.elf_load_alignments(elf32(0x4000)) == [0x4000])
    check("ELF32 4KB", artifacts.elf_load_alignments(elf32(0x1000)) == [0x1000])
    try:
        artifacts.elf_load_alignments(b"not-elf")
    except ValueError:
        check("非 ELF 被拒绝", True)
    else:
        check("非 ELF 被拒绝", False)
    try:
        artifacts.elf_load_alignments(elf64(0x4000)[:40])
    except ValueError:
        check("截断 ELF 被拒绝", True)
    else:
        check("截断 ELF 被拒绝", False)
    # INS-75：畸形 phentsize（小于 phdr 结构）不得抛 struct.error 穿透，
    # 须转 ValueError，check_apk 层再转 problem 而非 traceback。
    bad = bytearray(elf64(0x4000))
    struct.pack_into("<H", bad, 0x36, 8)  # phentsize=8 << 56
    try:
        artifacts.elf_load_alignments(bytes(bad[:72]))
    except ValueError:
        check("INS-75 畸形 phentsize 转 ValueError", True)
    except Exception as exc:  # noqa: BLE001 - 正是要钉住未捕获异常类型
        check("INS-75 畸形 phentsize 转 ValueError", False,
              f"抛了 {type(exc).__name__}: {exc}")
    else:
        check("INS-75 畸形 phentsize 转 ValueError", False, "未抛异常")
    with tempfile.TemporaryDirectory() as td:
        apk = make_apk(Path(td) / "badelf.apk", ["arm64-v8a"],
                       lib_bytes=bytes(bad[:72]))
        try:
            problems = artifacts.check_apk(apk, ("arm64-v8a",))
        except Exception as exc:  # noqa: BLE001
            check("INS-75 畸形 ELF 在 check_apk 报 problem 不崩", False,
                  f"抛了 {type(exc).__name__}: {exc}")
        else:
            check("INS-75 畸形 ELF 在 check_apk 报 problem 不崩",
                  any("ELF 解析失败" in p for p in problems),
                  str(problems))


def test_apk() -> None:
    print("== APK 结构校验 ==")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        ok = make_apk(base / "ok.apk", ["arm64-v8a"])
        check("单 ABI APK 通过",
              artifacts.check_apk(ok, ("arm64-v8a",)) == [])

        extra = make_apk(base / "extra.apk", ["arm64-v8a", "x86_64"])
        problems = artifacts.check_apk(extra, ("arm64-v8a",))
        check("多出 ABI 默认拒绝",
              any("多出 ABI" in p for p in problems))
        check("多出 ABI 可显式放行",
              artifacts.check_apk(extra, ("arm64-v8a",),
                                  allow_extra_abis=True) == [])

        missing = make_apk(base / "missing.apk", ["arm64-v8a"],
                           libs=("libauradsp_engine.so",))
        problems = artifacts.check_apk(missing, ("arm64-v8a",))
        check("缺 .so 被拒绝",
              any("libauradsp_audio.so" in p for p in problems))

        low = make_apk(base / "low.apk", ["arm64-v8a"], align=0x1000)
        problems = artifacts.check_apk(low, ("arm64-v8a",))
        check("4KB 对齐被拒绝",
              any("16KB" in p for p in problems))

        no_manifest = make_apk(base / "nomanifest.apk", ["arm64-v8a"],
                               manifest=False)
        problems = artifacts.check_apk(no_manifest, ("arm64-v8a",))
        check("缺 AndroidManifest 被拒绝",
              any("AndroidManifest.xml" in p for p in problems))

        garbage = base / "garbage.apk"
        garbage.write_bytes(b"not a zip")
        problems = artifacts.check_apk(garbage, ("arm64-v8a",))
        check("坏 zip 被拒绝", any("不是可读" in p for p in problems))


def test_aab() -> None:
    print("== AAB 结构校验 ==")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        ok = make_aab(base / "ok.aab", ["arm64-v8a", "armeabi-v7a"])
        check("双 ABI AAB 通过",
              artifacts.check_aab(ok, ("arm64-v8a", "armeabi-v7a")) == [])
        low = make_aab(base / "low.aab", ["arm64-v8a"], align=0x1000)
        problems = artifacts.check_aab(low, ("arm64-v8a",))
        check("AAB 4KB 对齐被拒绝",
              any("16KB" in p for p in problems))
        missing = make_aab(base / "one.aab", ["arm64-v8a"])
        problems = artifacts.check_aab(missing, ("arm64-v8a", "armeabi-v7a"))
        check("AAB 缺 ABI 被拒绝",
              any("armeabi-v7a" in p for p in problems))
        # INS-76 集成订正：AGP bundle 不应用 abiFilters，x86_64
        # .so 恒在 base；多余 ABI 逐 .so 校验对齐，对齐合格放行、
        # 4KB 对齐拒绝。
        extra = make_aab(base / "extra.aab",
                         ["arm64-v8a", "armeabi-v7a", "x86_64"])
        check("INS-76 AAB 多余 ABI 对齐合格放行",
              artifacts.check_aab(extra, ("arm64-v8a", "armeabi-v7a")) == [])
        extra_low = make_aab(base / "extra_low.aab",
                             ["arm64-v8a", "armeabi-v7a", "x86_64"],
                             align=0x1000)
        problems = artifacts.check_aab(extra_low,
                                       ("arm64-v8a", "armeabi-v7a"))
        check("INS-76 AAB 多余 ABI 4KB 对齐被拒绝",
              any("x86_64" in p and "16KB" in p for p in problems),
              str(problems))


def test_ksu() -> None:
    print("== KSU 模块结构 ==")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        ok = make_ksu(base / "ok.zip")
        check("KSU zip 通过",
              artifacts.check_ksu_zip(ok, "0.5.8", "13") == [])
        bad_ver = make_ksu(base / "badver.zip", version="0.1.0")
        problems = artifacts.check_ksu_zip(bad_ver, "0.5.8", "13")
        check("KSU 版本不匹配被拒绝",
              any("version=" in p for p in problems))
        bad_code = make_ksu(base / "badcode.zip", code="1")
        problems = artifacts.check_ksu_zip(bad_code, "0.5.8", "13")
        check("KSU versionCode 不匹配被拒绝",
              any("versionCode=" in p for p in problems))
        missing = make_ksu(base / "missing.zip",
                           missing="files/libauradsp_effect.so")
        problems = artifacts.check_ksu_zip(missing, "0.5.8", "13")
        check("KSU 缺效果库被拒绝",
              any("libauradsp_effect.so" in p for p in problems))
        # INS-71：缺键/空值/重复键一律 problem，不得放行。
        for label, prop_text, needle in (
                ("缺 version", "id=x\nversionCode=13\n", "version"),
                ("缺 versionCode", "id=x\nversion=0.5.8\n", "versionCode"),
                ("version 空值", "version=\nversionCode=13\n", "version"),
                ("versionCode 空值", "version=0.5.8\nversionCode=\n",
                 "versionCode"),
                ("version 重复键",
                 "version=0.5.8\nversion=0.5.8\nversionCode=13\n",
                 "version")):
            p = make_ksu(base / f"prop-{label}.zip", prop_text=prop_text)
            problems = artifacts.check_ksu_zip(p, "0.5.8", "13")
            check(f"INS-71 module.prop {label} 被拒绝",
                  any(needle in x for x in problems), str(problems))


def test_sources_and_manifest() -> None:
    print("== 产物定位与清单 ==")
    # INS-84：真实 module.prop 为 version=0.1.0（无 v）/versionCode=1，
    # 夹具用真实格式，不再钉 vv 假契约。
    prop = {"version": "0.1.0", "versionCode": "1"}
    names = naming.AndroidArtifactNames("0.1.0", "v0.1.0",
                                        "0.1.0", "1")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        apk_dir = base / "apk"
        bundle_dir = base / "bundle"
        bundle_dir_debug = base / "bundle-debug"
        ksu_dir = base / "ksu"
        for d in (apk_dir, bundle_dir, bundle_dir_debug, ksu_dir):
            d.mkdir()
        for name in ("app-arm64-v8a-release.apk", "app-armeabi-v7a-release.apk",
                     "app-release.apk", "app-arm64-v8a-debug.apk",
                     "app-armeabi-v7a-debug.apk", "app-debug.apk"):
            (apk_dir / name).write_bytes(b"apk")
        (bundle_dir / "app-release.aab").write_bytes(b"aab")
        (bundle_dir_debug / "app-debug.aab").write_bytes(b"aab")
        # INS-84：真实产物名 AuraDSP_Engine_v0.1.0.zip 字面量钉死。
        (ksu_dir / "AuraDSP_Engine_v0.1.0.zip").write_bytes(b"zip")
        with mock.patch.object(paths, "ANDROID_KSU_OUT", ksu_dir):
            check("INS-84 ksu_zip_path 真实产物名",
                  artifacts.ksu_zip_path({"version": "0.1.0"}).name
                  == "AuraDSP_Engine_v0.1.0.zip")

        with mock.patch.object(paths, "ANDROID_APK_DIR", apk_dir), \
                mock.patch.object(paths, "ANDROID_BUNDLE_DIR", bundle_dir), \
                mock.patch.object(paths, "ANDROID_BUNDLE_DIR_DEBUG",
                                  bundle_dir_debug), \
                mock.patch.object(paths, "ANDROID_KSU_OUT", ksu_dir):
            sources = artifacts.artifact_sources(names, prop, ksu="auto")
            check("auto 纳入已存在的 KSU zip", set(sources) == {
                "arm64-v8a", "armeabi-v7a", "universal", "aab", "ksu"})
            check("split 源名", sources["arm64-v8a"].name
                  == "app-arm64-v8a-release.apk")
            check("AAB 源名", sources["aab"].name == "app-release.aab")
            dbg_sources = artifacts.artifact_sources(
                names, prop, ksu="skip", config="Debug")
            check("Debug split 源名",
                  dbg_sources["arm64-v8a"].name
                  == "app-arm64-v8a-debug.apk"
                  and dbg_sources["armeabi-v7a"].name
                  == "app-armeabi-v7a-debug.apk")
            check("Debug universal 源名",
                  dbg_sources["universal"].name == "app-debug.apk")
            check("Debug AAB 源名与目录",
                  dbg_sources["aab"].name == "app-debug.aab"
                  and dbg_sources["aab"].parent == bundle_dir_debug)
            check("config 大小写归一",
                  artifacts.artifact_sources(
                      names, prop, ksu="skip", config="debug")["aab"]
                  == dbg_sources["aab"])
            check("ksu skip 排除",
                  "ksu" not in artifacts.artifact_sources(
                      names, prop, ksu="skip"))
            check("ksu require 即使缺文件也纳入",
                  "ksu" in artifacts.artifact_sources(
                      names, prop, ksu="require"))

        # INS-81：四件齐测，摘要用已知向量字面量钉死（不取自被测
        # sha256_file 自引用）：sha256("a"/"b"/"alpha"/"") 为公开向量。
        known = {
            "a.apk": ("a",
                      "ca978112ca1bbdcafac231b39a23dc4da786eff8147c4e72b9807785afee48bb"),
            "b.apk": ("b",
                      "3e23e8160039594a33894f6564e1b1348bbd7a0088d42c4acb73eeaed59c009d"),
            "c.aab": ("alpha",
                      "8ed3f6ad685b959ead7022518e1af76cd816f8e8ec7ccdda1ed4018e8f2223f8"),
            "d.zip": ("",
                      "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        }
        files4 = []
        for fname, (content, _digest) in known.items():
            p = base / fname
            p.write_bytes(content.encode())
            files4.append(p)
        f1, f2 = files4[1], files4[0]
        sums = artifacts.write_sha256sums(base, files4)
        raw = sums.read_bytes()
        check("SHA256SUMS 无 CRLF", b"\r\n" not in raw)
        lines = raw.decode("utf-8").splitlines()
        check("INS-81 SHA256SUMS 四件摘要值（已知向量）",
              lines == [f"{known[n][1]}  {n}" for n in sorted(known)],
              str(lines))
        check("SHA256SUMS 小写十六进制",
              lines[0].split("  ")[0] == lines[0].split("  ")[0].lower())

        manifest = artifacts.write_manifest(
            base, {"AURADSP_VERSION": "0.1.0", "AURADSP_TAG": "v0.1.0",
                   "AURADSP_BUILD": "1"}, prop, files4,
            {"b.apk": "debug 签名（不可用于发布）"})
        text = manifest.read_text(encoding="utf-8")
        check("清单含 module 版本线",
              "module_version: 0.1.0" in text
              and "module_code: 1" in text)
        check("清单标注签名状态", "[debug 签名（不可用于发布）]" in text)
        check("INS-81 清单四件摘要值（已知向量）",
              all(f"{digest}  " in text and fname in text
                  for fname, (_c, digest) in known.items()))


# ---------------------------------------------------------------------------
# 签名 / CLI / 平台策略
# ---------------------------------------------------------------------------

def test_validate_files() -> None:
    print("== validate_files（INS-67）==")
    prop = {"version": "0.1.0", "versionCode": "1"}
    names = naming.AndroidArtifactNames("0.1.0", "v0.1.0", "0.1.0", "1")
    check("INS-67 空集报 problem",
          artifacts.validate_files([], names, prop) != [])
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        unknown = base / "random.apk"
        unknown.write_bytes(b"x")
        problems = artifacts.validate_files([unknown], names, prop)
        check("INS-67 未知文件名报 problem",
              any("random.apk" in p for p in problems), str(problems))
        good = make_apk(base / names.build("arm64-v8a"), ["arm64-v8a"])
        check("INS-67 已知交付名正常校验通过",
              artifacts.validate_files([good], names, prop) == [])
        other = base / "sub"
        other.mkdir()
        dup = make_apk(other / names.build("arm64-v8a"), ["arm64-v8a"])
        problems = artifacts.validate_files([good, dup], names, prop)
        check("INS-67 同模式重复文件报 problem",
              any("重复" in p for p in problems), str(problems))


def _fake_tool(code: str) -> list[str]:
    return [sys.executable, "-c", code]


def test_signing_verify() -> None:
    print("== 验签（INS-68）==")
    apk = Path("whatever.apk")
    empty = signing.verify_apk(apk, tool=_fake_tool("pass"))
    check("INS-68 apksigner rc=0 空输出不得 ok",
          empty.available and not empty.ok, str(empty))
    check("INS-68 空输出不得称正式签名",
          "正式签名" not in signing.describe(empty),
          signing.describe(empty))
    digest = "AB" * 32
    formal = signing.verify_apk(apk, tool=_fake_tool(
        "print('Signer #1 certificate DN: CN=AuraDSP, O=AuraDSP')\n"
        f"print('Signer #1 certificate SHA-256 digest: {digest}')"))
    check("INS-68 正式 DN+摘要 ok",
          formal.ok and not formal.debug
          and formal.dn.startswith("CN=AuraDSP")
          and formal.sha256 == digest.lower(), str(formal))
    debug = signing.verify_apk(apk, tool=_fake_tool(
        "print('Signer #1 certificate DN: CN=Android Debug, O=Android')\n"
        f"print('Signer #1 certificate SHA-256 digest: {digest}')"))
    check("INS-68 debug DN 标记 debug",
          debug.ok and debug.debug, str(debug))
    no_digest = signing.verify_apk(apk, tool=_fake_tool(
        "print('Signer #1 certificate DN: CN=AuraDSP')"))
    check("INS-68 有 DN 无摘要不得 ok", not no_digest.ok, str(no_digest))
    failed = signing.verify_apk(apk, tool=_fake_tool(
        "import sys; print('DOES NOT VERIFY'); sys.exit(1)"))
    check("INS-68 apksigner rc!=0 不 ok",
          failed.available and not failed.ok, str(failed))

    aab = Path("whatever.aab")
    empty_aab = signing.verify_aab(aab, tool=sys.executable)
    # jarsigner 位置被 python 顶替：参数不合会 rc!=0 或空输出，均不得 ok。
    check("INS-68 jarsigner 无 DN 输出不得 ok",
          not empty_aab.ok, str(empty_aab))
    with tempfile.TemporaryDirectory() as td:
        script = Path(td) / "fake_jarsigner.py"
        script.write_text(
            "print('jar verified.')\n"
            "print('X.509, CN=AuraDSP, O=AuraDSP')\n", encoding="utf-8")
        # verify_aab 的 tool 是单个可执行路径。
        # 2026-12-12：原实现写死 `#!/bin/sh ... exec python ...`，在 Windows
        # 上执行会 WinError 193（不是有效的 Win32 应用程序）。改为跨平台：
        # Windows 用 .cmd 批处理，POSIX 用 sh 脚本，两者都 exec python。
        if os.name == "nt":
            wrapper = Path(td) / "jarsigner.cmd"
            wrapper.write_text(
                f'@echo off\r\n"{sys.executable}" "{script}" %*\r\n',
                encoding="utf-8")
        else:
            wrapper = Path(td) / "jarsigner"
            wrapper.write_text(
                f'#!/bin/sh\nexec "{sys.executable}" "{script}" "$@"\n',
                encoding="utf-8")
            wrapper.chmod(0o755)
        ok_aab = signing.verify_aab(aab, tool=str(wrapper))
        check("INS-68 AAB 有 DN ok",
              ok_aab.ok and "CN=AuraDSP" in ok_aab.dn, str(ok_aab))
        script.write_text("print('jar verified.')\n", encoding="utf-8")
        nodn_aab = signing.verify_aab(aab, tool=str(wrapper))
        check("INS-68 AAB rc=0 无 DN 不得 ok",
              not nodn_aab.ok, str(nodn_aab))

    # find_apksigner：jar 在场但无 java 时回退 PATH。
    with tempfile.TemporaryDirectory() as td:
        jar = Path(td) / "apksigner.jar"
        jar.write_bytes(b"jar")
        with mock.patch.dict("os.environ",
                             {"AURADSP_APKSIGNER_JAR": str(jar)}), \
                mock.patch.object(signing, "find_java", return_value=None), \
                mock.patch.object(signing.shutil, "which",
                                  side_effect=lambda n: "/usr/bin/apksigner"
                                  if n == "apksigner" else None):
            check("INS-68 jar 在场无 java 回退 PATH apksigner",
                  signing.find_apksigner() == ["/usr/bin/apksigner"],
                  str(signing.find_apksigner()))


def test_signing_env() -> None:
    print("== 签名环境口径 ==")
    # 本测只钉「签名四变量」语义；屏蔽本机 toolchain.local.json 的
    # signing.android，否则有真实签名配置的机器会三项全红。
    with mock.patch.object(signing, "_toolchain_signing", return_value={}):
        complete, missing = signing.signing_env_status({})
        check("空环境：缺四项", not complete
              and missing == list(signing.SIGNING_ENV_VARS))
        complete, missing = signing.signing_env_status({
            "AURADSP_KEYSTORE": "k", "AURADSP_KEYSTORE_PASSWORD": "p",
            "AURADSP_KEY_ALIAS": "a", "AURADSP_KEY_PASSWORD": "p"})
        check("四项齐备", complete and missing == [])
        complete, missing = signing.signing_env_status({
            "AURADSP_KEYSTORE": "k", "AURADSP_KEYSTORE_PASSWORD": "  ",
            "AURADSP_KEY_ALIAS": "a", "AURADSP_KEY_PASSWORD": "p"})
        check("空白值算缺失", not complete
              and missing == ["AURADSP_KEYSTORE_PASSWORD"])
        check("缺密钥描述含回退说明",
              "回退 debug" in signing.signing_env_detail({}))


def test_cli() -> None:
    print("== CLI 参数 ==")
    args = cli.parse_args([])
    check("默认 collect-only", not args.build)
    check("默认 ksu auto", args.ksu == "auto")
    check("默认输出 dist/android", args.out == paths.ANDROID_DIST_DIR)
    args = cli.parse_args(["--build", "--ksu", "require",
                           "--no-aab", "--no-universal", "--no-split"])
    check("参数透传", args.build and args.ksu == "require"
          and args.no_aab and args.no_universal and args.no_split)
    args = cli.parse_args(["--build", "--config", "debug"])
    check("--config 归一 Debug", args.build and args.config == "Debug")
    args = cli.parse_args(["--build", "--no-progress-ui"])
    check("--no-progress-ui 解析", args.no_progress_ui)


def test_cli_config_forwarding() -> None:
    print("== CLI --config 透传 ==")
    ver = {"AURADSP_VERSION": "0.1.0", "AURADSP_TAG": "v0.1.0",
           "AURADSP_BUILD": "1"}
    prop = {"version": "0.1.0", "versionCode": "1000"}
    names = SimpleNamespace(build=lambda mode: f"{mode}.bin")
    with mock.patch.object(cli.artifacts, "resolve_all",
                           return_value=(ver, prop, names)), \
            mock.patch.object(cli, "_preflight",
                              return_value=[cli.Gate("平台", "OK", "x")]), \
            mock.patch.object(cli, "print_gates"), \
            mock.patch.object(cli.signing, "child_signing_env",
                              return_value={}), \
            mock.patch.object(cli.build_mod, "build_all") as ba, \
            mock.patch.object(cli.artifacts, "artifact_sources",
                              return_value={}) as asrc, \
            mock.patch.object(cli.artifacts, "validate_sources",
                              return_value=[]), \
            mock.patch.object(cli.artifacts, "copy_artifacts",
                              return_value={}), \
            mock.patch.object(cli, "_signature_report", return_value={}), \
            mock.patch.object(cli.artifacts, "write_sha256sums"), \
            mock.patch.object(cli.artifacts, "write_manifest"):
        rc = cli.main(["--build", "--config", "Debug", "--ksu", "skip",
                       "--no-progress-ui"])
    check("--config 透传到 build_all",
          rc == 0 and ba.call_args.kwargs == {"ksu": "skip", "env": {},
                                              "config": "Debug"},
          str(ba.call_args))
    check("--config 透传到 artifact_sources",
          asrc.call_count == 2
          and all(c.kwargs.get("config") == "Debug"
                  for c in asrc.call_args_list),
          str(asrc.call_args_list))


def test_preflight() -> None:
    print("== 预检门禁 ==")
    ver = {"AURADSP_TAG": "v0.1.0", "AURADSP_BUILD": "1000"}
    prop = {"version": "0.1.0", "versionCode": "1000"}

    def gates_for(*, build: bool, ksu: str, hal_exists: bool,
                  missing: list[str] | None = None,
                  what_if: bool = False):
        args = SimpleNamespace(build=build, ksu=ksu, what_if=what_if)
        with tempfile.TemporaryDirectory() as td:
            hal = Path(td) / "libauradsp_effect.so"
            if hal_exists:
                hal.write_bytes(b"so")
            with mock.patch.object(cli.paths, "ANDROID_HAL_EFFECT_SO", hal), \
                    mock.patch.object(cli.build_mod, "flutter_exe",
                                      return_value="/x/flutter"), \
                    mock.patch.object(cli.signing, "find_android_sdk",
                                      return_value=None), \
                    mock.patch.object(cli.signing, "find_apksigner",
                                      return_value=None), \
                    mock.patch.object(cli.signing, "find_jarsigner",
                                      return_value=None), \
                    mock.patch.object(cli.signing, "signing_env_status",
                                      return_value=(False, ["A"])), \
                    mock.patch.object(cli.signing, "signing_env_detail",
                                      return_value="缺 A"), \
                    mock.patch.object(cli.signing, "child_signing_env",
                                      return_value={}), \
                    mock.patch.object(cli.build_mod, "hal_prerequisites",
                                      return_value=(missing or [], {})) as hp:
                gates = cli._preflight(args, ver, prop, {})
        ksu_gate = [g for g in gates if g.name == "KSU 模块"][0]
        return ksu_gate, hp

    gate, hp = gates_for(build=True, ksu="require", hal_exists=False,
                         missing=[])
    check("--build --ksu require 缺 HAL 但前置齐备 → OK",
          gate.status == "OK" and "构建阶段生成" in gate.detail, gate.detail)
    check("前置齐备时检查了 hal_prerequisites", hp.called)
    gate, _ = gates_for(build=True, ksu="require", hal_exists=False,
                        missing=["NDK", "Ninja"])
    check("--build --ksu require 缺前置 → FAIL",
          gate.status == "FAIL" and "NDK" in gate.detail
          and "Ninja" in gate.detail, gate.detail)
    gate, _ = gates_for(build=True, ksu="auto", hal_exists=False,
                        missing=["Ninja"])
    check("--build --ksu auto 缺 Ninja → WARN 且提示跳过",
          gate.status == "WARN" and "Ninja" in gate.detail
          and "auto 将跳过" in gate.detail, gate.detail)
    gate, _ = gates_for(build=True, ksu="auto", hal_exists=False, missing=[])
    check("--build --ksu auto 前置齐备 → WARN 将生成",
          gate.status == "WARN" and "构建阶段将生成" in gate.detail,
          gate.detail)
    gate, hp = gates_for(build=True, ksu="skip", hal_exists=False)
    check("--ksu skip 不检查 HAL 前置",
          gate.status == "OK" and not hp.called, gate.detail)
    gate, hp = gates_for(build=False, ksu="require", hal_exists=False)
    check("无 --build --ksu require 缺 HAL → FAIL",
          gate.status == "FAIL" and not hp.called, gate.detail)
    gate, _ = gates_for(build=False, ksu="auto", hal_exists=False)
    check("无 --build --ksu auto 缺 HAL → WARN",
          gate.status == "WARN" and "auto 模式将跳过" in gate.detail,
          gate.detail)
    gate, _ = gates_for(build=False, ksu="require", hal_exists=True)
    check("HAL 在位 → OK", gate.status == "OK" and "在位" in gate.detail,
          gate.detail)
    gate, _ = gates_for(build=True, ksu="require", hal_exists=True,
                        missing=["NDK"])
    check("--build --ksu require HAL 在位但缺前置 → FAIL",
          gate.status == "FAIL" and "NDK" in gate.detail, gate.detail)
    gate, _ = gates_for(build=True, ksu="auto", hal_exists=True,
                        missing=["NDK"])
    check("--build --ksu auto HAL 在位但缺前置 → WARN 沿用现有 .so",
          gate.status == "WARN" and "沿用现有 .so" in gate.detail,
          gate.detail)
    gate, _ = gates_for(build=True, ksu="require", hal_exists=True, missing=[])
    check("--build --ksu require HAL 在位且前置齐备 → OK 将重建",
          gate.status == "OK" and "构建阶段将重建" in gate.detail,
          gate.detail)


def test_ins82_what_if_and_sign_before_copy() -> None:
    """INS-82：--what-if 有 FAIL 门 → 退出码 2；验签先于复制（失败不留半成品）。"""
    print("== INS-82 what-if 退出码 / 验签先于复制 ==")
    ver = {"AURADSP_VERSION": "0.1.0", "AURADSP_TAG": "v0.1.0",
           "AURADSP_BUILD": "1"}
    prop = {"version": "0.1.0", "versionCode": "1000"}
    names = SimpleNamespace(build=lambda mode: f"auradsp-{mode}.apk")
    ok_gates = [cli.Gate("平台", "OK", "x")]
    fail_gates = ok_gates + [cli.Gate("KSU 模块", "FAIL", "缺 HAL 效果库")]

    def patched(gates, sources, verify):
        return (
            mock.patch.object(cli.artifacts, "resolve_all",
                              return_value=(ver, prop, names)),
            mock.patch.object(cli, "_preflight", return_value=gates),
            mock.patch.object(cli, "print_gates"),
            mock.patch.object(cli.signing, "child_signing_env",
                              return_value={}),
            mock.patch.object(cli.artifacts, "artifact_sources",
                              return_value=sources),
            mock.patch.object(cli.artifacts, "validate_sources",
                              return_value=[]),
            mock.patch.object(cli.signing, "verify_artifact",
                              side_effect=verify),
        )

    def enter(stack, patches):
        for p in patches:
            stack.enter_context(p)

    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        out = root / "out"
        src = root / "app-release.apk"
        src.write_bytes(b"apk")
        sources = {"arm64-v8a": src}

        # ---- what-if：只读，但要把「正式打包会失败」如实带出去
        with ExitStack() as st:
            enter(st, patched(ok_gates, sources, None))
            rc_ok = cli.main(["--what-if", "--out", str(out)])
        with ExitStack() as st:
            enter(st, patched(fail_gates, sources, None))
            rc_fail = cli.main(["--what-if", "--out", str(out)])
        check("INS-82 what-if 无 FAIL 门 → 0", rc_ok == 0)
        check("INS-82 what-if 有 FAIL 门 → 2（run_pack check=True 能拿到失败信号）",
              rc_fail == 2, f"rc={rc_fail}")
        check("INS-82 what-if 不落任何文件", not out.exists())

        # ---- 验签失败：复制之前就退出，out 目录不出现新产物
        bad = signing.SignatureInfo(available=True, ok=False,
                                    detail="signature invalid")
        with ExitStack() as st:
            enter(st, patched(ok_gates, sources,
                              lambda path, env=None: bad))
            cp = st.enter_context(
                mock.patch.object(cli.artifacts, "copy_artifacts",
                                  wraps=cli.artifacts.copy_artifacts))
            raised = None
            try:
                cli.main(["--out", str(out), "--no-progress-ui"])
            except SystemExit as exc:
                raised = exc
        check("INS-82 验签失败 → 以错误退出",
              raised is not None and raised.code not in (0, None),
              repr(raised))
        check("INS-82 验签失败时没有复制任何产物（此前是「新产物 + 旧清单」）",
              not cp.called and not out.exists(),
              f"copy called={cp.called} out exists={out.exists()}")

        # ---- 验签通过：清单里的签名按交付名对上
        good = signing.SignatureInfo(available=True, ok=True, dn="CN=Aura",
                                     sha256="ab" * 32)
        with ExitStack() as st:
            enter(st, patched(ok_gates, sources,
                              lambda path, env=None: good))
            st.enter_context(
                mock.patch.object(cli.artifacts, "write_sha256sums"))
            wm = st.enter_context(
                mock.patch.object(cli.artifacts, "write_manifest",
                                  wraps=cli.artifacts.write_manifest))
            rc = cli.main(["--out", str(out), "--no-progress-ui"])
        check("INS-82 验签通过 → 0 且产物已交付",
              rc == 0 and (out / "auradsp-arm64-v8a.apk").is_file())
        sigs = wm.call_args.args[4] if wm.called else None
        check("INS-82 清单按交付名记签名",
              sigs == {"auradsp-arm64-v8a.apk": signing.describe(good)},
              repr(sigs))


def test_release_plan() -> None:
    print("== AndroidPlan 策略 ==")
    plan = release_plan.AndroidPlan()
    check("默认档位 release", plan.default_tiers() == ("release",))
    check("normalize 空请求 → release",
          plan.normalize_tiers([]) == ["release"])
    check("normalize release 通过",
          plan.normalize_tiers(["release"]) == ["release"])
    try:
        plan.normalize_tiers(["full"])
    except SystemExit:
        check("多档位被拒绝", True)
    else:
        check("多档位被拒绝", False)
    plans = plan.tier_plans(["release"])
    check("单档位映射五类产物",
          plans == (("release", naming.ANDROID_MODES),))
    try:
        plan.run_pack("release", naming.ANDROID_MODES, Path("."),
                      what_if=True, sign=True)
    except SystemExit:
        check("Android 拒绝 --sign（签名走 env）", True)
    else:
        check("Android 拒绝 --sign（签名走 env）", False)
    # INS-01 同型：release.py 无条件转发两参数，None 须接受、非空拒绝
    from unittest import mock
    with mock.patch("packkit.android.release_plan.subprocess.run") as run:
        try:
            plan.run_pack("release", naming.ANDROID_MODES, Path("."),
                          what_if=True, signature_mode=None,
                          setup_signature_check=None)
            check("INS-01 Android run_pack 接受编排转发", run.called)
        except TypeError as exc:
            check("INS-01 Android run_pack 接受编排转发", False, str(exc))
    try:
        plan.run_pack("release", naming.ANDROID_MODES, Path("."),
                      what_if=True, signature_mode="test")
    except SystemExit:
        check("INS-01 Android 拒绝非空 signature_mode", True)
    except TypeError:
        check("INS-01 Android 拒绝非空 signature_mode", False, "TypeError")
    else:
        check("INS-01 Android 拒绝非空 signature_mode", False)


def main() -> int:
    test_naming()
    test_elf()
    test_apk()
    test_aab()
    test_ksu()
    test_sources_and_manifest()
    test_validate_files()
    test_signing_verify()
    test_signing_env()
    test_cli()
    test_cli_config_forwarding()
    test_preflight()
    test_ins82_what_if_and_sign_before_copy()
    test_release_plan()
    if FAILURES:
        print(f"\ntest_android_pack_unit: {len(FAILURES)} FAIL")
        return 1
    print("\ntest_android_pack_unit: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
