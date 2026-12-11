#!/usr/bin/env python3
"""Android 打包内核单测（M-A5，2026-12-04）。

只测纯函数与参数契约：不构建 Flutter、不调用 apksigner、不连设备。
与 `test/smoke/smoke_android_installer_contract.py` 的分工：

- smoke 守「文件/接线/CI/忽略规则」这些静态事实；
- 本文件守「命名、ELF 对齐、APK/AAB/KSU 结构校验、清单格式」这些行为。

不引入 pytest：本仓测试一律 `python <file>` 直跑，CI 亦同。
"""

from __future__ import annotations

import struct
import sys
import tempfile
import zipfile
from pathlib import Path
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
             libs=artifacts.REQUIRED_LIBS, manifest=True) -> Path:
    with zipfile.ZipFile(path, "w") as z:
        if manifest:
            z.writestr("AndroidManifest.xml", b"<manifest/>")
        for abi in abis:
            for lib in libs:
                z.writestr(f"lib/{abi}/{lib}", elf64(align))
    return path


def make_aab(path: Path, abis, *, align: int = 0x4000) -> Path:
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("base/manifest/AndroidManifest.xml", b"<manifest/>")
        for abi in abis:
            for lib in artifacts.REQUIRED_LIBS:
                z.writestr(f"base/lib/{abi}/{lib}", elf64(align))
    return path


def make_ksu(path: Path, version: str = "v0.5.8",
             code: str = "13", *, missing: str = "") -> Path:
    with zipfile.ZipFile(path, "w") as z:
        for entry in artifacts.KSU_REQUIRED_ENTRIES:
            if entry == missing:
                continue
            if entry == "module.prop":
                z.writestr(entry, f"version={version}\nversionCode={code}\n")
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


def test_ksu() -> None:
    print("== KSU 模块结构 ==")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        ok = make_ksu(base / "ok.zip")
        check("KSU zip 通过",
              artifacts.check_ksu_zip(ok, "v0.5.8", "13") == [])
        bad_ver = make_ksu(base / "badver.zip", version="v0.1.0")
        problems = artifacts.check_ksu_zip(bad_ver, "v0.5.8", "13")
        check("KSU 版本不匹配被拒绝",
              any("version=" in p for p in problems))
        bad_code = make_ksu(base / "badcode.zip", code="1")
        problems = artifacts.check_ksu_zip(bad_code, "v0.5.8", "13")
        check("KSU versionCode 不匹配被拒绝",
              any("versionCode=" in p for p in problems))
        missing = make_ksu(base / "missing.zip",
                           missing="files/libauradsp_effect.so")
        problems = artifacts.check_ksu_zip(missing, "v0.5.8", "13")
        check("KSU 缺效果库被拒绝",
              any("libauradsp_effect.so" in p for p in problems))


def test_sources_and_manifest() -> None:
    print("== 产物定位与清单 ==")
    prop = {"version": "v0.5.8", "versionCode": "13"}
    names = naming.AndroidArtifactNames("0.1.0", "v0.1.0",
                                        "v0.5.8", "13")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        apk_dir = base / "apk"
        bundle_dir = base / "bundle"
        ksu_dir = base / "ksu"
        for d in (apk_dir, bundle_dir, ksu_dir):
            d.mkdir()
        for name in ("app-arm64-v8a-release.apk", "app-armeabi-v7a-release.apk",
                     "app-release.apk"):
            (apk_dir / name).write_bytes(b"apk")
        (bundle_dir / "app-release.aab").write_bytes(b"aab")
        # KSU zip 命名以 ksu_module/build_module.py 的现行格式为准；本夹具的
        # prop["version"] 自带 "v" 前缀，故文件名出现 "vv"（与实现一致）。
        (ksu_dir / "AuaraDSP_Engine_vv0.5.8.zip").write_bytes(b"zip")

        with mock.patch.object(paths, "ANDROID_APK_DIR", apk_dir), \
                mock.patch.object(paths, "ANDROID_BUNDLE_DIR", bundle_dir), \
                mock.patch.object(paths, "ANDROID_KSU_OUT", ksu_dir):
            sources = artifacts.artifact_sources(names, prop, ksu="auto")
            check("auto 纳入已存在的 KSU zip", set(sources) == {
                "arm64-v8a", "armeabi-v7a", "universal", "aab", "ksu"})
            check("split 源名", sources["arm64-v8a"].name
                  == "app-arm64-v8a-release.apk")
            check("AAB 源名", sources["aab"].name == "app-release.aab")
            check("ksu skip 排除",
                  "ksu" not in artifacts.artifact_sources(
                      names, prop, ksu="skip"))
            check("ksu require 即使缺文件也纳入",
                  "ksu" in artifacts.artifact_sources(
                      names, prop, ksu="require"))

        f1 = base / "b.apk"
        f2 = base / "a.apk"
        f1.write_bytes(b"b")
        f2.write_bytes(b"a")
        sums = artifacts.write_sha256sums(base, [f1, f2])
        raw = sums.read_bytes()
        check("SHA256SUMS 无 CRLF", b"\r\n" not in raw)
        lines = raw.decode("utf-8").splitlines()
        check("SHA256SUMS 按名排序",
              lines[0].endswith("  a.apk") and lines[1].endswith("  b.apk"))
        check("SHA256SUMS 小写十六进制",
              lines[0].split("  ")[0] == lines[0].split("  ")[0].lower())

        manifest = artifacts.write_manifest(
            base, {"AURADSP_VERSION": "0.1.0", "AURADSP_TAG": "v0.1.0",
                   "AURADSP_BUILD": "1"}, prop, [f1, f2],
            {"b.apk": "debug 签名（不可用于发布）"})
        text = manifest.read_text(encoding="utf-8")
        check("清单含 module 版本线",
              "module_version: v0.5.8" in text
              and "module_code: 13" in text)
        check("清单标注签名状态", "[debug 签名（不可用于发布）]" in text)


# ---------------------------------------------------------------------------
# 签名 / CLI / 平台策略
# ---------------------------------------------------------------------------

def test_signing_env() -> None:
    print("== 签名环境口径 ==")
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
    test_signing_env()
    test_cli()
    test_release_plan()
    if FAILURES:
        print(f"\ntest_android_pack_unit: {len(FAILURES)} FAIL")
        return 1
    print("\ntest_android_pack_unit: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
