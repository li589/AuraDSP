#!/usr/bin/env python3
"""packkit 内核单测（平台无关，CI 与本地共用）。

与 `windows/tests/test_pack_fixture.py` 分工：
- fixture 测的是**CLI 行为契约**（真跑四种模式、断言产物结构）；
- 本文件测的是**内核纯函数**（命名、轮次、哈希清单、交付归集、Setup 尾块），
  跑得快、失败点精确，改内核先跑这个。

不引入 pytest：本仓测试一律 `python <file>` 直跑，CI 亦同。
"""

from __future__ import annotations

import io
import json
import os
import struct
import sys
import tempfile
import zipfile
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

_INSTALLER = Path(__file__).resolve().parents[1]
if str(_INSTALLER) not in sys.path:
    sys.path.insert(0, str(_INSTALLER))

from packkit import hashing, naming, resources  # noqa: E402
from packkit.archives import zip_dir  # noqa: E402
from packkit.deliver import (  # noqa: E402
    DeliveryItem,
    DeliveryResult,
    make_dir,
    materialize,
    write_sums,
)
from packkit.resources import resource_pack_paths  # noqa: E402
from packkit.version import resolve_version  # noqa: E402
from packkit.windows import installer_build, setup_image, signing  # noqa: E402

FAILURES: list[str] = []


def check(name: str, cond: bool, extra: str = "") -> None:
    print(f"  {'PASS' if cond else 'FAIL'} {name} {extra}")
    if not cond:
        FAILURES.append(name)


# ---------------------------------------------------------------------------
# 命名
# ---------------------------------------------------------------------------

def test_naming() -> None:
    print("== 命名单一真相源 ==")
    n = naming.ArtifactNames("v0.1.0")
    check("driver 构建名", n.build("driver") == "AuraDSP-Driver-x64-v0.1.0.zip")
    check("portable 构建名", n.build("portable") == "AuraDSP-Windows-x64-v0.1.0.zip")
    check("setup 构建名", n.build("setup") == "AuraDSP-Setup-x64-v0.1.0.exe")
    check("driver 交付名",
          n.delivery("driver") == "AuraDSP-Driver-Windows-x64.zip")
    check("setup 交付名", n.delivery("setup") == "AuraDSP-Setup.exe")
    check("full 交付名",
          n.delivery("portable", "full") == "AuraDSP-Windows-x64-Full-v0.1.0.zip")
    check("light 交付名",
          n.delivery("portable", "light") == "AuraDSP-Windows-x64-Light-v0.1.0.zip")
    check("core 交付名退回构建名",
          n.delivery("portable", "core") == n.build("portable"))
    check("交付清单名（带轮次）", naming.ArtifactNames.sums(59) == "SHA256SUMS-r59.txt")
    check("交付清单名（无轮次）", naming.ArtifactNames.sums() == "SHA256SUMS.txt")
    check("full 与 light 交付名不同",
          n.delivery("portable", "full") != n.delivery("portable", "light"),
          "——同名会互相覆盖（r52 教训）")


def test_round() -> None:
    print("== 交付轮次推导 ==")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        check("空目录从 r1 起", naming.next_round(base) == 1)
        for name in ("deliver-r58", "deliver-r59", "deliver-r54b", "other"):
            (base / name).mkdir()
        check("取最大轮次 +1（忽略 r54b 临时目录）", naming.next_round(base) == 60)
        check("显式轮次优先", naming.next_round(base, 70) == 70)
        check("轮次解析", naming.round_of("deliver-r58") == 58
              and naming.round_of("deliver-r54b") is None)
        check("目录名生成", naming.delivery_dirname(60) == "deliver-r60")


# ---------------------------------------------------------------------------
# 哈希清单
# ---------------------------------------------------------------------------

def test_hashing() -> None:
    print("== 哈希清单（LF / 大小写分域） ==")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        a = base / "a.bin"
        a.write_bytes(b"alpha")
        b = base / "b.bin"
        b.write_bytes(b"beta")

        sums = base / "SHA256SUMS.txt"
        n = hashing.merge_sha256sums(sums, [a])
        raw = sums.read_bytes()
        check("pack 清单条数", n == 1)
        check("pack 清单无 CR", b"\r" not in raw)
        check("pack 清单小写", hashing.sha256_file(a) in raw.decode())
        n = hashing.merge_sha256sums(sums, [b])
        text = sums.read_text(encoding="utf-8")
        check("合并保留旧条目", n == 2 and "a.bin" in text and "b.bin" in text)
        check("合并后仍无 CR", b"\r" not in sums.read_bytes())
        check("按文件名排序", text.index("a.bin") < text.index("b.bin"))

        delivery = base / "SHA256SUMS-r60.txt"
        hashing.write_delivery_sums(delivery, {"b.bin": hashing.sha256_file(b),
                                               "a.bin": hashing.sha256_file(a)})
        dtext = delivery.read_text(encoding="utf-8")
        first = dtext.splitlines()[0]
        check("交付清单大写", first.split()[0].isupper())
        check("交付清单保持给定顺序", dtext.splitlines()[0].endswith("b.bin"))
        check("交付清单无 CR", b"\r" not in delivery.read_bytes())
        check("read_sha256sums 可回读", hashing.read_sha256sums(delivery)["a.bin"]
              == hashing.sha256_file(a))


# ---------------------------------------------------------------------------
# 交付归集
# ---------------------------------------------------------------------------

def test_delivery() -> None:
    print("== 交付归集 ==")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        src = base / "src"
        src.mkdir()
        names = naming.ArtifactNames("v0.1.0")
        plans = [(naming.ArtifactNames("v0.1.0").build("setup"), "setup"),
                 (names.build("driver"), "driver"),
                 (names.build("portable"), "portable")]
        items = []
        for build_name, kind in plans:
            p = src / build_name
            p.write_bytes(kind.encode())
            items.append(DeliveryItem(p, names.delivery(kind, "full")))

        dest = make_dir(base, 60)
        files = materialize(dest, items)
        check("四件按交付名落位", [f.name for f in files] == [
            "AuraDSP-Setup.exe",
            "AuraDSP-Driver-Windows-x64.zip",
            "AuraDSP-Windows-x64-Full-v0.1.0.zip",
        ])
        check("来源保留（拷贝非移动）", (src / names.build("setup")).is_file())

        sums = write_sums(dest, 60, files)
        check("清单落盘", sums.is_file() and sums.name == "SHA256SUMS-r60.txt")
        check("清单条数", len(sums.read_text(encoding="utf-8").splitlines()) == 3)

        result = DeliveryResult(dir=dest, files=files, sums=sums)
        check("总字节数", result.total_bytes == sum(f.stat().st_size for f in files))
        check("摘要可复算", result.digests()["AuraDSP-Setup.exe"]
              == hashing.sha256_file(dest / "AuraDSP-Setup.exe"))


# ---------------------------------------------------------------------------
# 资源档位顺序
# ---------------------------------------------------------------------------

def test_resources_order() -> None:
    print("== 资源档位顺序 ==")
    with tempfile.TemporaryDirectory() as td:
        packs = Path(td)
        for name in ("auradsp-resource-core.zip",
                     "auradsp-resource-full.zip",
                     "auradsp-addon-headphone-ddc.zip",
                     "auradsp-addon-community-tuning.zip"):
            (packs / name).write_bytes(b"z")
        light = [p.name for p in resource_pack_paths("light", packs)]
        check("light = core + headphone-ddc", light == [
            "auradsp-resource-core.zip", "auradsp-addon-headphone-ddc.zip"])
        full = [p.name for p in resource_pack_paths("full", packs)]
        check("full 只有 full 包（自足）", full == ["auradsp-resource-full.zip"])
        addons = [p.name for p in resource_pack_paths("addons", packs)]
        check("addons 先 core 后 full 再 addon",
              addons[:2] == ["auradsp-resource-core.zip",
                             "auradsp-resource-full.zip"]
              and addons[-1] == "auradsp-addon-headphone-ddc.zip")
        check("core 无包", resource_pack_paths("core", packs) == [])
        check("none 无包", resource_pack_paths("none", packs) == [])


def _light_validation_result(pack_names: tuple[str, ...]) -> str:
    with tempfile.TemporaryDirectory() as td:
        packs = Path(td)
        for name in pack_names:
            (packs / name).write_bytes(b"z")
        try:
            resources.validate_resource_tier("light", packs)
        except SystemExit:
            return "rejected"
        except AttributeError:
            return "missing-validator"
        return "accepted"


def test_light_resource_completeness() -> None:
    print("== light 资源完整性 ==")
    core = "auradsp-resource-core.zip"
    headphone_ddc = "auradsp-addon-headphone-ddc.zip"
    check("light 缺 headphone-ddc 必须失败",
          _light_validation_result((core,)) == "rejected")
    check("light 缺 core 必须失败",
          _light_validation_result((headphone_ddc,)) == "rejected")
    check("light 两件都缺必须失败",
          _light_validation_result(()) == "rejected")
    check("light 两件齐全必须通过",
          _light_validation_result((core, headphone_ddc)) == "accepted")


# ---------------------------------------------------------------------------
# Setup 尾块
# ---------------------------------------------------------------------------

def _stored_zip(entries: dict[str, bytes]) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_STORED) as zf:
        for name, data in entries.items():
            zf.writestr(name, data)
    return buf.getvalue()


def test_setup_image() -> None:
    print("== Setup 尾块与自检 ==")
    check("尾块 80 字节", setup_image.FOOTER_SIZE == 80)
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        payload = _stored_zip({"payload/auradsp_app.exe": b"MZ-app"})
        payload_sha = hashing.sha256_bytes(payload)
        wizard = _stored_zip({
            "auradsp_setup.exe": b"MZ-wizard",
            "wizard_manifest.json": json.dumps({
                "payloadSha256": payload_sha,
                "payloadFiles": setup_image.payload_file_manifest(payload),
                "files": {"auradsp_setup.exe":
                          hashing.sha256_bytes(b"MZ-wizard")},
            }).encode(),
        })
        shell = b"MZ-shell" + b"\0" * 64

        exe = base / "AuraDSP-Setup.exe"
        meta = setup_image.assemble(exe, shell, wizard, payload)
        check("拼装返回载荷哈希", meta["payload_sha256"] == payload_sha)
        check("尾块在文件末尾", exe.read_bytes()[-80:-72] == setup_image.FOOTER_MAGIC)

        ok = setup_image.verify(exe)
        check("自检通过", ok)

        wizard_src = base / "wizard-src"
        wizard_src.mkdir()
        (wizard_src / "auradsp_setup.exe").write_bytes(b"MZ-wizard")
        setup_image.build_wizard_zip(
            wizard_src, base / "built-wizard.zip",
            {"AURADSP_VERSION": "0.1.0",
             "AURADSP_FULL_VERSION": "0.1.0.1"}, payload)
        with zipfile.ZipFile(base / "built-wizard.zip") as built:
            built_manifest = json.loads(built.read("wizard_manifest.json"))
        check("构建器写入真实 ZIP-P 完整清单",
              built_manifest["payloadFiles"] ==
              setup_image.payload_file_manifest(payload))
        check("构建器写入 setupSignatureCheck 默认 verify",
              built_manifest.get("setupSignatureCheck") == "verify")
        setup_image.build_wizard_zip(
            wizard_src, base / "skip-wizard.zip",
            {"AURADSP_VERSION": "0.1.0",
             "AURADSP_FULL_VERSION": "0.1.0.1"}, payload,
            setup_signature_check="skip")
        with zipfile.ZipFile(base / "skip-wizard.zip") as built:
            skip_manifest = json.loads(built.read("wizard_manifest.json"))
        check("构建器写入 setupSignatureCheck skip 标记",
              skip_manifest.get("setupSignatureCheck") == "skip")

        bad_wizard = _stored_zip({
            "auradsp_setup.exe": b"MZ-wizard",
            "wizard_manifest.json": json.dumps({
                "payloadSha256": payload_sha, "payloadFiles": [],
            }).encode(),
        })
        bad_manifest = base / "bad-manifest.exe"
        setup_image.assemble(bad_manifest, shell, bad_wizard, payload)
        check("可信清单缺失条目则自检失败", not setup_image.verify(bad_manifest))

        blob = bytearray(exe.read_bytes())
        blob[exe.stat().st_size - 80 - 1] ^= 0xFF  # 改载荷最后一字节
        broken = base / "broken.exe"
        broken.write_bytes(bytes(blob))
        check("载荷被改则自检失败", not setup_image.verify(broken))


def test_version() -> None:
    print("== 版本真相源 ==")
    ver = resolve_version()
    check("四个变量齐备", set(ver) == {"AURADSP_VERSION", "AURADSP_BUILD",
                                       "AURADSP_FULL_VERSION", "AURADSP_TAG"})
    check("tag 与版本一致", ver["AURADSP_TAG"] == f"v{ver['AURADSP_VERSION']}")
    check("full version 含 build",
          ver["AURADSP_FULL_VERSION"] == f"{ver['AURADSP_VERSION']}.{ver['AURADSP_BUILD']}")


def test_installer_unsigned_test_mode() -> None:
    print("== 安装器验签策略 ==")
    unsigned = mock.Mock(signature_mode="unsigned", setup_signature_check=None,
                         sign=False, cert_thumbprint="")
    with mock.patch.dict(os.environ, {}, clear=True):
        configure = installer_build.installer_configure_args(unsigned)
        check("unsigned 默认关闭验签配置",
              "-DAURADSP_SETUP_SIGNATURE_CHECK=OFF" in configure)
        check("unsigned 测试宏仅显式开启",
              "-DAURADSP_SETUP_UNSIGNED_TEST_ONLY=ON" in configure)

    skip = mock.Mock(signature_mode="test", setup_signature_check="skip",
                     sign=False, cert_thumbprint="")
    with mock.patch.object(installer_build, "resolve_signer_thumbprint",
                           return_value="00112233445566778899AABBCCDDEEFF00112233"), \
            mock.patch.dict(os.environ, {}, clear=True):
        configure = installer_build.installer_configure_args(skip)
        check("签名包可显式关闭 Setup 验签",
              "-DAURADSP_SETUP_SIGNATURE_CHECK=OFF" in configure)
        check("签名包关闭验签不打开 unsigned 宏",
              "-DAURADSP_SETUP_UNSIGNED_TEST_ONLY=ON" not in configure)

    # test 默认不强制验签：自签证书链天然不受信，提权安装会误报
    # （2026-12-13 owner 裁定 IN-?）。显式 verify 仍可开启。
    test_default = mock.Mock(signature_mode="test", setup_signature_check=None,
                             sign=False, cert_thumbprint="")
    with mock.patch.object(installer_build, "resolve_signer_thumbprint",
                           return_value="00112233445566778899AABBCCDDEEFF00112233"), \
            mock.patch.dict(os.environ, {}, clear=True):
        configure = installer_build.installer_configure_args(test_default)
        check("test 默认关闭 Setup 验签（自签链不受信，开箱即用提权）",
              "-DAURADSP_SETUP_SIGNATURE_CHECK=OFF" in configure)

    verify = mock.Mock(signature_mode="test", setup_signature_check="verify",
                       sign=False, cert_thumbprint="")
    with mock.patch.object(installer_build, "resolve_signer_thumbprint",
                           return_value="00112233445566778899AABBCCDDEEFF00112233"), \
            mock.patch.dict(os.environ, {}, clear=True):
        configure = installer_build.installer_configure_args(verify)
        check("test 显式验签开启",
              "-DAURADSP_SETUP_SIGNATURE_CHECK=ON" in configure)

    # 2026-12-18：production + verify 缺发布者证书须在配置阶段 die 给出
    # 可执行提示，不得落到 CMake FATAL_ERROR 的裸 CalledProcessError 回溯。
    prod_nocert = mock.Mock(signature_mode="production",
                            setup_signature_check="verify",
                            sign=False, cert_thumbprint="")
    with mock.patch.object(installer_build, "resolve_signer_thumbprint",
                           return_value=""), \
            mock.patch.dict(os.environ, {}, clear=True):
        try:
            installer_build.installer_configure_args(prod_nocert)
            check("production+verify 缺证书配置阶段明确报错", False)
        except SystemExit as exc:
            check("production+verify 缺证书配置阶段明确报错",
                  "未配置证书" in str(exc), str(exc))

    prod_skip = mock.Mock(signature_mode="production",
                          setup_signature_check="skip",
                          sign=False, cert_thumbprint="")
    with mock.patch.object(installer_build, "resolve_signer_thumbprint",
                           return_value="00112233445566778899AABBCCDDEEFF00112233"), \
            mock.patch.dict(os.environ, {}, clear=True):
        try:
            installer_build.installer_configure_args(prod_skip)
            check("production+skip 配置阶段拒绝", False)
        except SystemExit as exc:
            check("production+skip 配置阶段拒绝",
                  "不得关闭" in str(exc), str(exc))

    bad_env = mock.Mock(signature_mode="production", setup_signature_check="verify",
                        sign=False, cert_thumbprint="")
    with mock.patch.object(installer_build, "resolve_signer_thumbprint",
                           return_value="00112233445566778899AABBCCDDEEFF00112233"), \
            mock.patch.dict(os.environ,
                            {"AURADSP_SETUP_UNSIGNED_TEST_ONLY": "1"},
                            clear=True):
        try:
            installer_build.installer_configure_args(bad_env)
        except SystemExit:
            check("unsigned 绕过 env 不得混入签名包", True)
        else:
            check("unsigned 绕过 env 不得混入签名包", False)


def test_driver_signature_gate() -> None:
    print("== Windows 驱动载荷签名门 ==")
    with tempfile.TemporaryDirectory() as td:
        dest = Path(td)
        cat = dest / "auravaiodriver.cat"
        cat.write_bytes(b"fixture")

        with mock.patch.object(signing.sys, "platform", "linux"), \
                mock.patch.object(signing, "authenticode_info",
                                  side_effect=AssertionError("不得执行真实签名验证")):
            try:
                signing.check_driver_payload_signed(dest, warn_only=False)
            except SystemExit:
                check("非 Windows 正式签名门失败关闭", True)
            else:
                check("非 Windows 正式签名门失败关闭", False)

            try:
                signing.check_driver_payload_signed(dest, warn_only=True)
            except (SystemExit, AssertionError) as e:
                check("非 Windows fixture 仅 warn-only 可绕过", False, f"→ {e}")
            else:
                check("非 Windows fixture 仅 warn-only 可绕过", True)

        cat.unlink()
        try:
            signing.check_driver_payload_signed(dest, warn_only=False)
        except SystemExit:
            check("缺 .cat 正式签名门仍拒绝", True)
        else:
            check("缺 .cat 正式签名门仍拒绝", False)
        try:
            signing.check_driver_payload_signed(dest, warn_only=True)
        except SystemExit as e:
            check("缺 .cat staging 仍只警告", False, f"→ {e}")
        else:
            check("缺 .cat staging 仍只警告", True)

        cat.write_bytes(b"fixture")
        with mock.patch.object(signing.sys, "platform", "win32"), \
                mock.patch.object(signing, "authenticode_info",
                                  return_value=("Valid", "A" * 40)):
            try:
                signing.check_driver_payload_signed(dest, warn_only=False)
            except SystemExit as e:
                check("Windows 有效签名行为保持", False, f"→ {e}")
            else:
                check("Windows 有效签名行为保持", True)

        # INS-28/74：状态矩阵——完整性失败不得被 .cer 背书放行，
        # 仅链未受信类（UnknownError/NotTrusted）可背书。
        (dest / "AuraDSP_TestSign.cer").write_bytes(b"cer")
        for status, want_ok in (("HashMismatch", False),
                                ("NotSigned", False),
                                ("UnknownError", True),
                                ("NotTrusted", True)):
            with mock.patch.object(signing.sys, "platform", "win32"), \
                    mock.patch.object(signing, "authenticode_info",
                                      return_value=(status, "A" * 40)), \
                    mock.patch.object(signing, "cert_thumbprint",
                                      return_value="A" * 40):
                try:
                    signing.check_driver_payload_signed(dest, warn_only=False)
                    ok = True
                except SystemExit:
                    ok = False
            check(f"INS-28 .cat 状态 {status} 背书口径", ok == want_ok)
        # 背书指纹不一致仍拒绝；Valid + .cer 不一致拒绝
        for status in ("UnknownError", "Valid"):
            with mock.patch.object(signing.sys, "platform", "win32"), \
                    mock.patch.object(signing, "authenticode_info",
                                      return_value=(status, "A" * 40)), \
                    mock.patch.object(signing, "cert_thumbprint",
                                      return_value="B" * 40):
                try:
                    signing.check_driver_payload_signed(dest, warn_only=False)
                    ok = True
                except SystemExit:
                    ok = False
            check(f"INS-74 {status} + .cer 指纹不一致拒绝", not ok)
        # 多 .cat 逐验：第二只 HashMismatch 不得漏
        (dest / "second.cat").write_bytes(b"fixture")
        infos = {"auravaiodriver.cat": ("Valid", "A" * 40),
                 "second.cat": ("HashMismatch", "A" * 40)}
        with mock.patch.object(signing.sys, "platform", "win32"), \
                mock.patch.object(
                    signing, "authenticode_info",
                    side_effect=lambda p: infos[p.name]), \
                mock.patch.object(signing, "cert_thumbprint",
                                  return_value="A" * 40):
            try:
                signing.check_driver_payload_signed(dest, warn_only=False)
                ok = True
            except SystemExit:
                ok = False
        check("INS-74 多 .cat 逐验不漏 HashMismatch", not ok)


def test_release_setup_unsigned_env_guard() -> None:
    print("== 发布编排未签名后门拦截（INS-12） ==")
    from packkit.windows import release_plan as win_plan_mod
    plan = win_plan_mod.WindowsPlan()
    with tempfile.TemporaryDirectory() as td:
        out_dir = Path(td)
        with mock.patch.object(win_plan_mod.subprocess, "run") as run_mock, \
                mock.patch.dict(
                    os.environ,
                    {"AURADSP_SETUP_UNSIGNED_TEST_ONLY": "1"},
                    clear=True):
            try:
                plan.run_pack("full", ("driver", "portable", "setup"),
                              out_dir, what_if=False)
            except SystemExit:
                check("env 残留 + setup 模式：编排层 SystemExit", True)
            else:
                check("env 残留 + setup 模式：编排层 SystemExit", False)
            check("拒绝时未 spawn pack 子进程", run_mock.call_count == 0)
            # 不含 setup 的档位不受影响
            run_mock.reset_mock()
            plan.run_pack("light", ("portable",), out_dir, what_if=False)
            check("env 残留但无 setup：正常 spawn", run_mock.call_count == 1)
        with mock.patch.object(win_plan_mod.subprocess, "run") as run_mock, \
                mock.patch.dict(os.environ, {}, clear=True):
            plan.run_pack("full", ("driver", "portable", "setup"),
                          out_dir, what_if=False)
            check("env 干净 + setup：正常 spawn", run_mock.call_count == 1)


def test_release_sign_forwarding() -> None:
    print("== 发布编排签名参数转发（INS-14-5） ==")
    from packkit.windows import release_plan as win_plan_mod
    import release as release_mod
    plan = win_plan_mod.WindowsPlan()
    with tempfile.TemporaryDirectory() as td:
        out_dir = Path(td)
        with mock.patch.object(win_plan_mod.subprocess, "run") as run_mock, \
                mock.patch.dict(os.environ, {}, clear=True):
            plan.run_pack("full", ("setup",), out_dir, what_if=False,
                          sign=True, cert_thumbprint="ABC123",
                          signature_mode="test", setup_signature_check="verify")
            cmd = run_mock.call_args[0][0]
            check("run_pack 转发 --sign", "--sign" in cmd)
            check("run_pack 转发测试签名模式",
                  "--signature-mode" in cmd and
                  cmd[cmd.index("--signature-mode") + 1] == "test")
            check("run_pack 转发 Setup 验签策略",
                  "--setup-signature-check" in cmd and
                  cmd[cmd.index("--setup-signature-check") + 1] == "verify")
            check("run_pack 转发 --cert-thumbprint 值",
                  "--cert-thumbprint" in cmd and
                  cmd[cmd.index("--cert-thumbprint") + 1] == "ABC123")
            run_mock.reset_mock()
            plan.run_pack("full", ("setup",), out_dir, what_if=False)
            cmd = run_mock.call_args[0][0]
            # INS-24：编排默认改为 production 正式签名，不再静默 unsigned。
            check("未显式指定时默认转发 production 签名",
                  "--signature-mode" in cmd and
                  cmd[cmd.index("--signature-mode") + 1] == "production" and
                  "--setup-signature-check" in cmd and
                  cmd[cmd.index("--setup-signature-check") + 1] == "verify")
            check("默认路径不转发旧式 --sign", "--sign" not in cmd)
            # 显式 test 仍走 test，不被默认覆盖。
            run_mock.reset_mock()
            plan.run_pack("full", ("setup",), out_dir, what_if=False,
                          signature_mode="test")
            cmd = run_mock.call_args[0][0]
            check("显式 test 不被默认覆盖",
                  cmd[cmd.index("--signature-mode") + 1] == "test")
            # 显式 unsigned 仍被编排拒绝（INS-12 口径不变）。
            try:
                plan.run_pack("full", ("setup",), out_dir, what_if=False,
                              signature_mode="unsigned")
            except SystemExit:
                check("显式 unsigned 仍被编排拒绝", True)
            else:
                check("显式 unsigned 仍被编排拒绝", False)
    ns = release_mod.parse_args(["--sign", "--cert-thumbprint", "ABC123",
                                 "--signature-mode", "test",
                                 "--setup-signature-check", "verify"])
    check("release CLI 接受签名与验签策略参数",
          ns.sign is True and ns.cert_thumbprint == "ABC123"
          and ns.signature_mode == "test"
          and ns.setup_signature_check == "verify")


def test_signer_thumbprint_failures() -> None:
    print("== 发布者指纹解析失败口径（INS-13） ==")
    args = mock.Mock(cert_thumbprint="")
    fake_os = mock.Mock()
    fake_os.name = "nt"
    fake_os.environ = {"AURADSP_SIGN_PFX": r"C:\x.pfx",
                       "AURADSP_SIGN_PASS": "s3cret-value"}
    bad = mock.Mock(returncode=1, stdout="")
    with mock.patch.object(signing, "os", fake_os), \
            mock.patch.object(signing, "_run_ps", return_value=bad) as ps_mock:
        try:
            signing.resolve_signer_thumbprint(args)
        except SystemExit:
            check("PFX 读取失败抛 SystemExit（die 口径）", True)
        except RuntimeError:
            check("PFX 读取失败抛 SystemExit（die 口径）", False)
        else:
            check("PFX 读取失败抛 SystemExit（die 口径）", False)
        called_ps = ps_mock.call_args[0][0] if ps_mock.call_args else ""
        check("PS 命令不含口令明文", "s3cret-value" not in called_ps,
              f"→ {called_ps[:80]}")
    good = mock.Mock(
        returncode=0,
        stdout="00112233445566778899AABBCCDDEEFF00112233\n")
    with mock.patch.object(signing, "os", fake_os), \
            mock.patch.object(signing, "_run_ps", return_value=good):
        thumb = signing.resolve_signer_thumbprint(args)
        check("PFX 成功路径返回指纹",
              thumb == "00112233445566778899AABBCCDDEEFF00112233")


def test_signing_policy() -> None:
    print("== 签名策略组合/产物分发 (INS-25/31/40/41) ==")
    import types
    def ns(**kw):
        base = dict(signature_mode=None, sign=False, cert_thumbprint="",
                    setup_signature_check=None, signtool="signtool.exe")
        base.update(kw)
        return types.SimpleNamespace(**base)
    # INS-25：zip 不得送 signtool（test 模式也不崩）
    with tempfile.TemporaryDirectory() as td:
        z = Path(td) / "AuraDSP-driver.zip"
        z.write_bytes(b"PK")
        try:
            signing.sign_file(ns(signature_mode="test"), z)
            check("INS-25 zip 跳过 Authenticode 签名", True)
        except SystemExit as e:
            check("INS-25 zip 跳过 Authenticode 签名", False, str(e))
    # INS-31：矛盾组合显式拒绝
    for name, args in (
            ("--sign + unsigned", ns(sign=True, signature_mode="unsigned")),
            ("--sign + test", ns(sign=True, signature_mode="test")),
            ("test + 显式 thumbprint",
             ns(signature_mode="test", cert_thumbprint="A" * 40))):
        with mock.patch.dict(os.environ, {}, clear=True):
            try:
                signing.resolve_signature_mode(args)
                signing.resolve_signer_thumbprint(args)
                check(f"INS-31 矛盾组合拒绝: {name}", False)
            except SystemExit:
                check(f"INS-31 矛盾组合拒绝: {name}", True)
    # unsigned + verify：configure 阶段即拒绝，不迟至 CMake
    with mock.patch.dict(os.environ, {}, clear=True):
        try:
            installer_build.installer_configure_args(
                ns(signature_mode="unsigned", setup_signature_check="verify"))
            check("INS-31 unsigned+verify 拒绝", False)
        except SystemExit:
            check("INS-31 unsigned+verify 拒绝", True)
        # 大写 SKIP 归一化，不得绕过 OFF/ON 判读
        cfg = installer_build.installer_configure_args(
            ns(signature_mode="unsigned", setup_signature_check="SKIP"))
        check("INS-31 大写 SKIP 归一为 skip",
              "-DAURADSP_SETUP_SIGNATURE_CHECK=OFF" in cfg
              and "-DAURADSP_SETUP_UNSIGNED_TEST_ONLY=ON" in cfg)
        try:
            installer_build.installer_configure_args(
                ns(signature_mode="test", setup_signature_check="bogus"))
            check("INS-31 未知 setup_signature_check 拒绝", False)
        except SystemExit:
            check("INS-31 未知 setup_signature_check 拒绝", True)
    # INS-40：production PFX 口令不得进 signtool argv
    fake_os = mock.Mock()
    fake_os.name = "nt"
    fake_os.environ = {"AURADSP_SIGN_PFX": r"C:\x.pfx",
                       "AURADSP_SIGN_PASS": "s3cret-value"}
    if hasattr(signing, "_thumb_cache"):
        signing._thumb_cache.clear()
    with tempfile.TemporaryDirectory() as td:
        exe = Path(td) / "AuraDSP-Setup.exe"
        exe.write_bytes(b"MZ")
        def fake_ps(ps, extra_env=None):
            # PFX 导入回指纹；签后复验（INS-05）回 Status|指纹。
            out = ("Valid|00112233445566778899AABBCCDDEEFF00112233\n"
                   if "Get-AuthenticodeSignature" in ps
                   else "00112233445566778899AABBCCDDEEFF00112233\n")
            return mock.Mock(returncode=0, stdout=out)
        with mock.patch.object(signing, "os", fake_os), \
                mock.patch.object(signing, "_resolve_signtool",
                                  return_value="signtool.exe"), \
                mock.patch.object(signing, "_run_ps", side_effect=fake_ps), \
                mock.patch.object(signing.subprocess, "run") as run_mock:
            signing.sign_file(ns(signature_mode="production"), exe)
        cmd = run_mock.call_args[0][0]
        check("INS-40 signtool argv 无口令",
              "s3cret-value" not in cmd and "/p" not in cmd, str(cmd))
        check("INS-40 改走 /sha1 指纹签名", "/sha1" in cmd)
    # RV22-INS-05: signtool rc=0 但产物签名者与 pin 不符（假 signtool）须拒绝
    if hasattr(signing, "_thumb_cache"):
        signing._thumb_cache.clear()
    with tempfile.TemporaryDirectory() as td:
        exe = Path(td) / "AuraDSP-Setup.exe"
        exe.write_bytes(b"MZ")
        with mock.patch.object(signing, "os", fake_os), \
                mock.patch.object(signing, "_resolve_signtool",
                                  return_value="signtool.exe"), \
                mock.patch.object(
                    signing, "authenticode_info",
                    return_value=("Valid", "F" * 40)), \
                mock.patch.object(signing.subprocess, "run"):
            try:
                signing.sign_file(
                    ns(signature_mode="production",
                       cert_thumbprint="A" * 40), exe)
                check("INS-05 签后签名者不符拒绝", False)
            except SystemExit:
                check("INS-05 签后签名者不符拒绝", True)
    # INS-41：测试证书选取须查 EKU/生效期；指纹解析有缓存
    if hasattr(signing, "_thumb_cache"):
        signing._thumb_cache.clear()
    with mock.patch.object(signing.os, "name", "nt"), \
            mock.patch.object(
                signing, "_run_ps",
                return_value=mock.Mock(returncode=0, stdout="A" * 40 + "\n")) as ps_mock:
        t1 = signing.resolve_signer_thumbprint(ns(signature_mode="test"))
        t2 = signing.resolve_signer_thumbprint(ns(signature_mode="test"))
    ps = ps_mock.call_args[0][0] if ps_mock.call_args else ""
    check("INS-41 测试证书查代码签名 EKU", "1.3.6.1.5.5.7.3.3" in ps)
    check("INS-41 指纹解析缓存（只查一次证书库）",
          t1 == t2 == "A" * 40 and ps_mock.call_count == 1,
          f"calls={ps_mock.call_count}")


def test_installer_dir_stamp() -> None:
    print("== installer 复用印章 (INS-26) ==")
    import types
    with tempfile.TemporaryDirectory() as td:
        d = Path(td)
        (d / "bootstrapper.exe").write_bytes(b"MZshell")
        (d / "wizard" / "data" / "flutter_assets").mkdir(parents=True)
        (d / "wizard" / "auradsp_setup.exe").write_bytes(b"MZwizard")
        (d / "wizard" / "flutter_windows.dll").write_bytes(b"MZflutter")
        (d / "wizard" / "data" / "app.so").write_bytes(b"app-so-v1")
        (d / "wizard" / "data" / "flutter_assets" / "x.txt").write_bytes(b"x")
        args = types.SimpleNamespace(
            build_installer=False, installer_build_dir=str(d),
            signature_mode="test", sign=False, cert_thumbprint="",
            setup_signature_check="verify")
        with mock.patch.object(
                installer_build, "resolve_signer_thumbprint",
                return_value="A" * 40):
            try:
                installer_build.resolve_installer_dir(args)
                check("INS-26 无印章复用拒绝", False)
            except SystemExit:
                check("INS-26 无印章复用拒绝", True)
            installer_build.write_installer_stamp(args, d)
            try:
                got = installer_build.resolve_installer_dir(args)
                check("INS-26 印章相符可复用", got == d)
            except SystemExit as e:
                check("INS-26 印章相符可复用", False, str(e))
            # 策略错配（旧 unsigned 壳 + 本轮 test）拒绝
            args2 = types.SimpleNamespace(
                build_installer=False, installer_build_dir=str(d),
                signature_mode="unsigned", sign=False, cert_thumbprint="",
                setup_signature_check="skip")
            try:
                installer_build.resolve_installer_dir(args2)
                check("INS-26 策略错配复用拒绝", False)
            except SystemExit:
                check("INS-26 策略错配复用拒绝", True)
            # 向导被替换（哈希变）拒绝
            (d / "wizard" / "auradsp_setup.exe").write_bytes(b"MZtampered")
            try:
                installer_build.resolve_installer_dir(args)
                check("INS-26 向导哈希变化拒绝", False)
            except SystemExit:
                check("INS-26 向导哈希变化拒绝", True)
            (d / "wizard" / "auradsp_setup.exe").write_bytes(b"MZwizard")
            # RV27-C-02：印章覆盖 wizard 全树——Dart 改动主要落
            # data/app.so、exe 常不变，只改 app.so 也必须拒绝复用。
            (d / "wizard" / "data" / "app.so").write_bytes(b"app-so-v2")
            try:
                installer_build.resolve_installer_dir(args)
                check("RV27-C-02 app.so 变化拒绝复用", False)
            except SystemExit:
                check("RV27-C-02 app.so 变化拒绝复用", True)
            (d / "wizard" / "data" / "app.so").write_bytes(b"app-so-v1")
            # 全树清单：新增/删除文件同样拒绝（陈旧插件/资产混入）。
            (d / "wizard" / "stale_plugin.dll").write_bytes(b"MZstale")
            try:
                installer_build.resolve_installer_dir(args)
                check("RV27-C-02 wizard 新增文件拒绝复用", False)
            except SystemExit:
                check("RV27-C-02 wizard 新增文件拒绝复用", True)
            (d / "wizard" / "stale_plugin.dll").unlink()
            (d / "wizard" / "flutter_windows.dll").unlink()
            try:
                installer_build.resolve_installer_dir(args)
                check("RV27-C-02 wizard 缺文件拒绝复用", False)
            except SystemExit:
                check("RV27-C-02 wizard 缺文件拒绝复用", True)
            (d / "wizard" / "flutter_windows.dll").write_bytes(b"MZflutter")
            # 旧格式印章（无 stampVersion/wizardFiles）即使两件哈希
            # 相符也 fail-closed，要求 --build-installer 重建。
            stamp_path = d / installer_build.STAMP_NAME
            recorded = json.loads(stamp_path.read_text(encoding="utf-8"))
            check("RV27-C-02 新印章带版本与全树清单",
                  recorded.get("stampVersion") == 2
                  and recorded.get("wizardFiles", {}).get("data/app.so")
                  and recorded.get("wizardFiles", {}).get(
                      "flutter_windows.dll")
                  and recorded.get("wizardFiles", {}).get(
                      "data/flutter_assets/x.txt"),
                  str(sorted(recorded)))
            for key in ("stampVersion", "wizardFiles"):
                recorded.pop(key, None)
            stamp_path.write_text(json.dumps(recorded), encoding="utf-8")
            try:
                installer_build.resolve_installer_dir(args)
                check("RV27-C-02 旧格式印章拒绝复用", False)
            except SystemExit:
                check("RV27-C-02 旧格式印章拒绝复用", True)
            installer_build.write_installer_stamp(args, d)
            check("RV27-C-02 重落新印章后可复用",
                  installer_build.resolve_installer_dir(args) == d)


def test_install_vaio_contract() -> None:
    """INS-29/38/39：ps1 静态契约（VM 无 Windows，待集成验证）。"""
    print("== install_vaio.ps1 契约 (INS-29/38/39) ==")
    ps1 = (_INSTALLER / "windows" / "custom_installer" / "driver"
           / "install_vaio.ps1").read_bytes().decode("utf-8-sig")
    install = ps1.split("if ($Action -eq 'install')", 1)[1] \
                 .split("if ($Action -eq 'uninstall')", 1)[0]
    check("INS-29 install 先删旧 DriverStore 包再 add-driver",
          "Remove-StagedVaioPackages" in install
          and install.index("Remove-StagedVaioPackages")
          < install.index("/add-driver"))
    # INS-38：随包驱动文件只在 install 前置检查（卸载靠已发布包名 + 硬件
    # ID，文件坏了也得能卸）；卸载时包删不掉必须以独立退出码上报。
    uninstall = ps1.split("if ($Action -eq 'uninstall')", 1)[1]
    check("INS-38 驱动文件检查只管 install",
          "if ($Action -eq 'install' -and -not (Test-DriverFiles)) { exit 4 }"
          in ps1
          and "if (-not (Test-DriverFiles)) { exit 4 }" not in ps1
          and "Test-DriverFiles" not in uninstall)
    tail = uninstall.split("if ($pkgDeleteFailed) {", 1)
    check("INS-38 卸载包删不掉 → exit 9，且不再无条件 exit 0",
          len(tail) == 2 and "exit 9" in tail[1]
          and tail[1].index("exit 9") < tail[1].rindex("exit 0")
          and "Done with warnings" not in ps1)
    check("INS-38 退出码 9 写进文件头",
          "9  uninstall" in ps1.split(".EXAMPLE", 1)[0])
    check("INS-39 PnP 枚举只看 PresentOnly", "-PresentOnly" in ps1)
    check("INS-39 bcdedit 退出码被检查",
          "Get-TestSigning" in ps1 and "$LASTEXITCODE" in
          ps1.split("function Get-TestSigning", 1)[1].split("function", 1)[0])
    check("INS-39 devcon 判读不只靠英文成功串",
          "$devsNow.Count -gt 0" in install
          and "devconCode -eq 1" in install)


def test_wizard_elevation_guards_contract() -> None:
    """INS-45/46/47：向导提权守卫静态契约（Dart 单测待集成验证）。"""
    print("== 向导提权守卫契约 (INS-45/46/47) ==")
    wiz = _INSTALLER / "windows" / "custom_installer" / "wizard" / "lib"
    app = (wiz / "src" / "app.dart").read_text(encoding="utf-8")
    eng = (wiz / "src" / "engine" / "install_engine.dart").read_text(
        encoding="utf-8")
    pol = (wiz / "src" / "engine" / "update_policy.dart").read_text(
        encoding="utf-8")
    check("INS-45 纯守卫函数存在",
          "manifestDirMatchesExeDir" in pol
          and "isSafeManifestRelPath" in pol)
    load = app.split("void _loadUninstallManifest()", 1)[1] \
              .split("Future<void> _restoreResumeOptions", 1)[0]
    check("INS-45 卸载清单 installDir 与 exe 目录核对",
          "manifestDirMatchesExeDir" in load)
    backup = eng.split("backupFiles", 1)[1].split("// 3)", 1)[0]
    check("INS-47 备份步路径守卫",
          "isSafeManifestRelPath" in backup and "_withinDir" in backup)
    check("INS-46 执行前按清单 sha256 验真",
          "_verifyManifestFile" in eng
          and eng.count("_verifyManifestFile") >= 4)


def test_windows_pack_gates() -> None:
    """INS-30/32/33/34/35/36/37。"""
    print("== Windows 打包门 (INS-30/32/33/34/35/36/37) ==")
    import os as _os
    import types
    from packkit import staging as staging_mod
    from packkit.windows import driver as driver_mod
    from packkit.windows import modes as modes_mod
    from packkit.windows import toolchain as toolchain_mod

    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        # INS-30: staging 缺 projectM 桥对即拒绝
        st = base / "staging"
        st.mkdir()
        (st / "auradsp_app.exe").write_bytes(b"MZ")
        try:
            staging_mod.check_staging(st)
            check("INS-30 缺 projectM 桥对拒绝", False)
        except SystemExit:
            check("INS-30 缺 projectM 桥对拒绝", True)
        (st / "auradsp_projectm_bridge.dll").write_bytes(b"MZ")
        (st / "projectM-4.dll").write_bytes(b"MZ")
        try:
            staging_mod.check_staging(st)
            check("INS-30 桥对齐备通过", True)
        except SystemExit:
            check("INS-30 桥对齐备通过", False)

        # INS-32: what-if staging 不落盘
        args = types.SimpleNamespace(
            what_if=True, staging=st, build_driver=False,
            allow_unsigned_driver=False)
        before = sorted(x.name for x in st.iterdir())
        with mock.patch.object(modes_mod, "complete_payload_tree") as cpt, \
                mock.patch.object(modes_mod, "apply_defaults") as ad, \
                mock.patch.object(modes_mod, "refresh_dist_manifest") as rm:
            modes_mod.mode_staging(args, {}, base)
        check("INS-32 what-if staging 无副作用",
              not cpt.called and not ad.called and not rm.called
              and sorted(x.name for x in st.iterdir()) == before)
        # INS-32: what-if setup + build-installer 不真构建
        args2 = types.SimpleNamespace(
            what_if=True, staging=st, asio_driver=None, driver_dir=None,
            build_installer=True, installer_build_dir=None,
            resources="core")
        with mock.patch.object(modes_mod, "find_asio_driver",
                               return_value=base / "a.dll"), \
                mock.patch.object(modes_mod, "find_driver_dir",
                                  return_value=base), \
                mock.patch.object(modes_mod, "resolve_apo_assets"), \
                mock.patch.object(modes_mod, "resolve_installer_dir") as rid:
            modes_mod.mode_setup(args2, {"AURADSP_TAG": "v0.1.0"}, base)
        check("INS-32 what-if setup 不构建 installer", not rid.called)

        # INS-33: .sys 比 .cat 新 = 目录脱钩
        ddir = base / "drv"
        ddir.mkdir()
        sysf = ddir / driver_mod.DRIVER_SYS_NAME
        catf = ddir / driver_mod.DRIVER_CAT_NAME
        sysf.write_bytes(b"sys")
        catf.write_bytes(b"cat")
        _os.utime(catf, (1000000, 1000000))
        _os.utime(sysf, (2000000, 2000000))
        with mock.patch.object(driver_mod, "driver_source_files",
                               return_value=[]):
            probs = driver_mod.check_driver_freshness(ddir)
        check("INS-33 sys 新于 cat 判脱钩", bool(probs), str(probs))
        _os.utime(sysf, (1000000, 1000000))
        _os.utime(catf, (2000000, 2000000))
        with mock.patch.object(driver_mod, "driver_source_files",
                               return_value=[]):
            probs = driver_mod.check_driver_freshness(ddir)
        check("INS-33 cat 不旧于 sys 通过", probs == [], str(probs))

        # INS-34: Debug 件不得压过 Release；备份目录 touch 不劫持
        rel = base / "out" / "Release"
        dbg = base / "out" / "Debug"
        rel.mkdir(parents=True)
        dbg.mkdir(parents=True)
        (rel / "auraasio_driver.dll").write_bytes(b"rel")
        (dbg / "auraasio_driver.dll").write_bytes(b"dbg")
        _os.utime(rel / "auraasio_driver.dll", (1000000, 1000000))
        _os.utime(dbg / "auraasio_driver.dll", (3000000, 3000000))
        with mock.patch.object(toolchain_mod, "DRIVERS_ROOT", base / "out"):
            got = toolchain_mod.find_asio_driver(None)
        check("INS-34 ASIO 优先 Release 而非最新 Debug",
              got is not None and "Release" in str(got), str(got))

        # INS-35: stage_driver_files 清陈旧件、签名门验最终 dest
        from packkit.windows import driver_payload as dp_mod
        dest = base / "driver"
        dest.mkdir()
        (dest / "stale_old.sys").write_bytes(b"old")
        (dest / "AuraDSP_TestSign.cer").write_bytes(b"stale-cer")
        src = base / "drvsrc"
        src.mkdir()
        for n in ("AuraVaioDriver.sys", "auravaiodriver.cat",
                  "AuraVaioDriver.inf", "devcon.exe"):
            (src / n).write_bytes(b"x")
        apo = types.SimpleNamespace(
            config_exe=base / "apo_config.exe", apo_dll=base / "AuraApo.dll",
            inspect=base / "apo_inspect.exe",
            engine_dll=base / "auradsp_engine_apo.dll")
        for f in (apo.config_exe, apo.apo_dll, apo.inspect, apo.engine_dll):
            f.write_bytes(b"x")
        asio = base / "auraasio_driver.dll"
        asio.write_bytes(b"x")
        ps1 = base / "install_driver.ps1"
        ps1.write_bytes(b"x")
        gate_seen = []
        def fake_gate(d, *, warn_only):
            gate_seen.append(sorted(x.name for x in d.iterdir()))
        with mock.patch.object(dp_mod, "check_driver_payload_signed",
                               side_effect=fake_gate):
            # fixture 件无真签名：warn_only 与 staging 同口径（非 Windows
            # 正式口径会拒绝，见 RV22-INS-05 devcon 验证）。
            dp_mod.stage_driver_files(dest, src, asio, ps1, apo,
                                      include_asio_dll=True,
                                      sign_warn_only=True)
        names = sorted(x.name for x in dest.iterdir())
        check("INS-35 陈旧 driver 件被清理",
              "stale_old.sys" not in names
              and "AuraDSP_TestSign.cer" not in names, str(names))
        check("INS-35 签名门验最终 dest 全貌",
              gate_seen and "install_vaio.ps1" in gate_seen[-1]
              and "auraasio_driver.dll" in gate_seen[-1], str(gate_seen))

        # RV22-INS-05: devcon 拷入/随包前验 Authenticode Valid
        devcon = base / "devcon.exe"
        devcon.write_bytes(b"MZ")
        with mock.patch.object(dp_mod.sys, "platform", "win32"):
            with mock.patch.object(dp_mod, "authenticode_info",
                                   return_value=("Valid", "A" * 40)):
                try:
                    dp_mod._verify_devcon(devcon, warn_only=False)
                    check("INS-05 devcon Valid 放行", True)
                except SystemExit as e:
                    check("INS-05 devcon Valid 放行", False, str(e))
            for status, thumb in (("NotSigned", ""), ("HashMismatch", "A" * 40),
                                  ("Valid", "")):
                with mock.patch.object(dp_mod, "authenticode_info",
                                       return_value=(status, thumb)):
                    try:
                        dp_mod._verify_devcon(devcon, warn_only=False)
                        check(f"INS-05 devcon {status}/thumb={bool(thumb)} 拒绝", False)
                    except SystemExit:
                        check(f"INS-05 devcon {status}/thumb={bool(thumb)} 拒绝", True)
                    try:
                        dp_mod._verify_devcon(devcon, warn_only=True)
                        check(f"INS-05 devcon {status}/thumb={bool(thumb)} warn_only 只警告", True)
                    except SystemExit as e:
                        check(f"INS-05 devcon {status}/thumb={bool(thumb)} warn_only 只警告",
                              False, str(e))

        # INS-36: 向导被替换 / 偏移不闭合 / flags 非零 自检失败
        payload = _stored_zip({"payload/auradsp_app.exe": b"MZ-app"})
        psha = hashing.sha256_bytes(payload)
        def wiz(exe_bytes, files_hash):
            return _stored_zip({
                "auradsp_setup.exe": exe_bytes,
                "wizard_manifest.json": json.dumps({
                    "payloadSha256": psha,
                    "payloadFiles": setup_image.payload_file_manifest(payload),
                    "files": {"auradsp_setup.exe": files_hash},
                }).encode()})
        shell = b"MZ-shell" + b"\0" * 64
        good = base / "good.exe"
        setup_image.assemble(good, shell,
                             wiz(b"MZ-wizard", hashing.sha256_bytes(b"MZ-wizard")),
                             payload)
        check("INS-36 正常包自检通过", setup_image.verify(good))
        tampered = base / "tampered.exe"
        setup_image.assemble(tampered, shell,
                             wiz(b"MZ-EVIL!!", hashing.sha256_bytes(b"MZ-wizard")),
                             payload)
        check("INS-36 向导被替换自检失败", not setup_image.verify(tampered))

        # INS-37: PE 头超 4KB + 证书表尾块定位；RVA 目录数不足不误读
        import struct as _st
        pe = bytearray(8192)
        pe[0:2] = b"MZ"
        _st.pack_into("<I", pe, 0x3C, 6000)          # e_lfanew beyond 4KB
        pe[6000:6004] = b"PE\0\0"
        opt = 6000 + 24
        _st.pack_into("<H", pe, opt, 0x20B)          # PE32+
        _st.pack_into("<I", pe, opt + 108, 16)       # NumberOfRvaAndSizes
        signed = base / "signed.exe"
        meta = setup_image.assemble(signed, bytes(pe),
                                    wiz(b"MZ-wizard",
                                        hashing.sha256_bytes(b"MZ-wizard")),
                                    payload)
        cert = b"CERTBLOB" * 16
        blob = signed.read_bytes()
        # cert table points after footer
        pe2 = bytearray(blob[:8192])
        _st.pack_into("<II", pe2, opt + 112 + 32, len(blob), len(cert))
        signed.write_bytes(bytes(pe2) + blob[8192:] + cert)
        check("INS-37 大 PE 头签名包尾块定位", setup_image.verify(signed))


def test_installer_build_config() -> None:
    print("== installer 构建配置 ==")
    check("Debug 归一",
          installer_build._installer_config(SimpleNamespace(build_type="debug"))
          == "Debug")
    check("Release 默认",
          installer_build._installer_config(SimpleNamespace()) == "Release")
    check("Debug flutter 标志",
          installer_build._flutter_build_flag("Debug") == "--debug")
    check("Release flutter 标志",
          installer_build._flutter_build_flag("Release") == "--release")
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        boot = base / "boot"
        wiz = base / "wiz"
        dist = base / "dist"
        args = SimpleNamespace(build_type="Debug", signature_mode="unsigned",
                               setup_signature_check="skip", sign=False,
                               cert_thumbprint="")
        calls = []

        def fake_run(cmd, **kw):
            calls.append(cmd)
            if cmd[:2] == ["cmake", "--build"]:
                out = base / "installer" / "bootstrapper" / "Debug" / "bootstrapper.exe"
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(b"MZ-shell")
            elif "flutter" in cmd:
                out = (wiz / "build" / "windows" / "x64" / "runner"
                       / "Debug" / "auradsp_setup.exe")
                out.parent.mkdir(parents=True, exist_ok=True)
                out.write_bytes(b"MZ-wizard")
            return SimpleNamespace(returncode=0)

        with mock.patch.object(installer_build.os, "name", "nt"), \
                mock.patch.object(installer_build, "BUILD_DIR", base), \
                mock.patch.object(installer_build, "WIZARD_DIR", wiz), \
                mock.patch.object(installer_build, "INSTALLER_BUILD_DIR", dist), \
                mock.patch.object(installer_build, "BOOTSTRAPPER_SRC",
                                  base / "src"), \
                mock.patch.object(installer_build, "ENV_SANITIZER",
                                  base / "sanitize.py"), \
                mock.patch.object(installer_build, "resolve_signature_mode",
                                  return_value="unsigned"), \
                mock.patch.object(installer_build,
                                  "resolve_setup_signature_check",
                                  return_value="skip"), \
                mock.patch.object(installer_build,
                                  "resolve_signer_thumbprint",
                                  return_value=""), \
                mock.patch.object(installer_build.subprocess, "run",
                                  side_effect=fake_run):
            got = installer_build.build_installer_artifacts(args)
        cmake_build = [c for c in calls if c[:2] == ["cmake", "--build"]]
        check("Debug 引导壳 cmake --config Debug",
              len(cmake_build) == 1
              and cmake_build[0][cmake_build[0].index("--config") + 1]
              == "Debug", str(cmake_build))
        check("Debug 向导 flutter --debug",
              any("flutter" in c and "--debug" in c for c in calls),
              str(calls))
        check("Debug 产物汇集",
              got == dist
              and (dist / "bootstrapper.exe").is_file()
              and (dist / "wizard" / "auradsp_setup.exe").is_file())


def test_windows_pack_cli_contract() -> None:
    print("== Windows pack CLI --build/--config ==")
    from packkit.windows import cli as wcli
    args = wcli.parse_args(["--build", "--config", "debug"])
    check("--build 聚合 staging+installer",
          args.build_staging and args.build_installer)
    check("--config 归一 Debug", args.build_type == "Debug")
    args = wcli.parse_args(["--build", "--force"])
    check("--force 透传开关", args.force)
    args = wcli.parse_args(["--build-type", "Release"])
    check("--build-type 兼容别名",
          args.build_type == "Release" and not args.build_staging)
    args = wcli.parse_args(["--build-staging"])
    check("--build-staging 细粒度保留",
          args.build_staging and not args.build_installer)
    args = wcli.parse_args(["--build-installer"])
    check("--build-installer 细粒度保留",
          args.build_installer and not args.build_staging)
    try:
        with mock.patch("sys.stderr", new=io.StringIO()):
            wcli.parse_args(["--clean"])
        check("--clean 已删除", False)
    except SystemExit:
        check("--clean 已删除", True)
    with tempfile.TemporaryDirectory() as td:
        out = Path(td) / "out"
        with mock.patch.object(
                wcli, "resolve_version",
                return_value={"AURADSP_VERSION": "0.1.0",
                              "AURADSP_TAG": "v0.1.0"}), \
                mock.patch.object(wcli, "build_staging") as bs, \
                mock.patch.object(wcli, "build_installer_artifacts") as bi, \
                mock.patch.object(wcli, "check_staging"), \
                mock.patch.object(wcli, "_run_driver_gates"), \
                mock.patch.object(
                    wcli, "MODE_FUNCS",
                    {"staging": lambda args, ver, out: out / "x.bin"}), \
                mock.patch.object(wcli, "sign_file"), \
                mock.patch.object(wcli, "ui_cancelled", return_value=False), \
                mock.patch.object(wcli, "ui_step"), \
                mock.patch.object(wcli, "log"):
            rc = wcli._main_impl(["--build", "--config", "Debug",
                                  "--mode", "staging", "--out", str(out)])
        check("--config 透传到 build_staging",
              rc == 0 and bs.call_args.args[0].build_type == "Debug",
              str(bs.call_args))
        check("--build --mode staging 也构建 installer",
              bi.called and bi.call_args.args[0].build_type == "Debug",
              str(bi.call_args))


def test_windows_config_discovery() -> None:
    print("== RV27-C-01 Windows Debug 资产发现 ==")
    from packkit.windows import driver as driver_mod
    from packkit.windows import toolchain as tc_mod
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        rel = base / "out" / "Release"
        dbg = base / "out" / "Debug"
        rel.mkdir(parents=True)
        dbg.mkdir(parents=True)
        (rel / "auraasio_driver.dll").write_bytes(b"rel")
        (dbg / "auraasio_driver.dll").write_bytes(b"dbg")
        with mock.patch.object(tc_mod, "DRIVERS_ROOT", base / "out"):
            got_rel = tc_mod.find_asio_driver(None)
            got_dbg = tc_mod.find_asio_driver(None, "Debug")
        check("Release 仍优先 Release",
              got_rel is not None and "Release" in str(got_rel), str(got_rel))
        check("Debug 只取 Debug ASIO",
              got_dbg is not None and "Debug" in str(got_dbg), str(got_dbg))

        bridges = base / "bridges"
        engine = base / "engine"
        for root in (bridges, engine):
            (root / "Release").mkdir(parents=True)
            (root / "Debug").mkdir(parents=True)
        for name in ("apo_inspect.exe", "apo_config.exe", "AuraApo.dll"):
            (bridges / "Release" / name).write_bytes(b"rel")
            (bridges / "Debug" / name).write_bytes(b"dbg")
        (engine / "Release" / "auradsp_engine_apo.dll").write_bytes(b"rel")
        (engine / "Debug" / "auradsp_engine_apo.dll").write_bytes(b"dbg")
        with mock.patch.object(tc_mod, "BRIDGES_OUT", bridges), \
                mock.patch.object(tc_mod, "ENGINE_OUT", engine):
            got_built = tc_mod.find_built("apo_config.exe", None, "Debug")
            got_engine = tc_mod.find_engine_apo(None, "Debug")
            args = SimpleNamespace(
                build_type="Debug", apo_inspect=None, apo_config=None,
                apo_dll=None, apo_engine=None)
            apo = tc_mod.resolve_apo_assets(args)
            check("Debug find_built 取 Debug",
                  got_built is not None and "Debug" in str(got_built),
                  str(got_built))
            check("Debug find_engine_apo 取 Debug",
                  got_engine is not None and "Debug" in str(got_engine),
                  str(got_engine))
            check("Debug resolve_apo_assets 全取 Debug",
                  all("Debug" in str(p) for p in apo),
                  str(apo))
        # Debug 缺失时不得回落 Release
        (dbg / "auraasio_driver.dll").unlink()
        with mock.patch.object(tc_mod, "DRIVERS_ROOT", base / "out"):
            check("Debug 缺 ASIO 不回落 Release",
                  tc_mod.find_asio_driver(None, "Debug") is None)
        with mock.patch.object(tc_mod, "BRIDGES_OUT", bridges):
            (bridges / "Debug" / "apo_config.exe").unlink()
            check("Debug 缺 apo_config 不回落 Release",
                  tc_mod.find_built("apo_config.exe", None, "Debug") is None)

        drv_root = base / "drv"
        for cfg in ("Release", "Debug"):
            d = drv_root / "modern" / "x64" / cfg / "AuraVaioDriver"
            d.mkdir(parents=True)
            (d / driver_mod.DRIVER_SYS_NAME).write_bytes(b"sys")
            (d / driver_mod.DRIVER_CAT_NAME).write_bytes(b"cat")
            (d / driver_mod.DRIVER_INF_NAME).write_bytes(b"inf")
        with mock.patch.object(driver_mod, "DRIVER_SRC_ROOT", drv_root):
            got_drv_dbg = driver_mod.find_driver_dir(None, "Debug")
            got_drv_rel = driver_mod.find_driver_dir(None, "Release")
            check("Debug 驱动目录取 Debug",
                  got_drv_dbg is not None and "Debug" in str(got_drv_dbg),
                  str(got_drv_dbg))
            check("Release 驱动目录仍优先 Release",
                  got_drv_rel is not None and "Release" in str(got_drv_rel),
                  str(got_drv_rel))
            dbg_dir = drv_root / "modern" / "x64" / "Debug" / "AuraVaioDriver"
            for f in dbg_dir.iterdir():
                f.unlink()
            dbg_dir.rmdir()
            check("Debug 缺驱动目录不回落 Release",
                  driver_mod.find_driver_dir(None, "Debug") is None)


def test_paths_exist() -> None:
    """工具脚本类路径常量必须指向真实文件（防「路径回潮」）。

    2026-12-12 实测：f7e36561 把 tools/windows/* 迁到 tools/build/windows/*，
    registry.json 同步了，installer/packkit/paths.py 的 BUILD_WINDOWS_PS1 /
    SYNC_ARTIFACTS 漏改，导致 pack.py --build-staging 与 Linux sync 直接指向
    不存在的文件。这里只校验「工具/脚本」类常量，构建产物目录（Linux bundle、
    Android dist）允许缺席。
    """
    print("== paths 工具常量存在性 ==")
    from packkit import paths as P
    from pathlib import Path as _Path
    artifact_dirs = {
        "LINUX_BUNDLE", "ANDROID_DIST_DIR", "ANDROID_APK_DIR",
        "ANDROID_BUNDLE_DIR", "LINUX_APPDIR",
    }
    missing = []
    for name in ("BUILD_WINDOWS_PS1", "RESOURCE_PIPELINE", "DIST_MANIFEST",
                 "ENV_SANITIZER", "VERSION_RESOLVER", "SYNC_ARTIFACTS"):
        val = getattr(P, name, None)
        if not isinstance(val, _Path):
            missing.append(f"{name} 不是 Path")
        elif not val.is_file():
            try:
                rel = val.relative_to(P.ROOT)
            except Exception:
                rel = val
            missing.append(f"{name} -> {rel}")
    check("工具脚本常量全部存在", not missing,
          "" if not missing else "缺失: " + "; ".join(missing))
    # 反向：这些常量必须落在 tools/ 或 installer/ 内，不能指到仓库外
    for name in ("BUILD_WINDOWS_PS1", "SYNC_ARTIFACTS"):
        val = getattr(P, name)
        inside = str(val).startswith(str(P.ROOT))
        check(f"{name} 落在仓库内", inside, str(val))


def test_run_ps_file_psmodulepath() -> None:
    """run_ps_file 在退回 5.1 时会清洗 PS7 污染，Authenticode 命令仍可加载。

    根因：从 pwsh 7 会话经 Python subprocess 拉起 powershell 5.1 时，
    子进程继承 PS7 的 PSModulePath，5.1 先命中 PS7 版
    Microsoft.PowerShell.Security → Get-AuthenticodeSignature
    CommandNotFoundException（2026-12-12 驱动重签实测）。
    选中 pwsh 时不清洗（pwsh 原生兼容 PS7 模块）；退回 5.1 时 _ps_env 剥离。
    """
    print("== run_ps_file PSModulePath 隔离 ==")
    if os.name != "nt":
        check("非 Windows 跳过", True)
        return
    # 1) 纯逻辑：_ps_env 必须剥掉 PS7 路径
    polluted = r"C:\Program Files\PowerShell\7\Modules;C:\Windows\System32\WindowsPowerShell\v1.0\Modules"
    orig = os.environ.get("PSModulePath", "")
    os.environ["PSModulePath"] = polluted
    try:
        cleaned = signing._ps_env().get("PSModulePath", "")
    finally:
        os.environ["PSModulePath"] = orig
    check("_ps_env 剥离 PS7 模块路径",
          "powershell\\7" not in cleaned.lower(), cleaned[:120])
    # 保留项：非 PS7 的路径原样留着（不能把 PSModulePath 清空）
    check("_ps_env 未清空其余模块路径",
          cleaned.strip() != "" and
          "windowspowershell" in cleaned.lower(), cleaned[:120])

    # 2) 端到端：强制走 5.1 分支，验证 Authenticode 命令可加载
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        script = Path(td) / "probe.ps1"
        script.write_text(
            "try { Get-AuthenticodeSignature -FilePath "
            "$env:SystemRoot\\System32\\notepad.exe -EA Stop | Out-Null; "
            "Write-Output 'SIG_OK' } "
            "catch { Write-Output ('SIG_FAIL:' + $_.Exception.GetType().Name) }\n",
            encoding="utf-8-sig")
        os.environ["PSModulePath"] = polluted
        try:
            # 只让 5.1 可选：mock 掉 _ps_exe 强制返回 powershell + needs_clean
            with mock.patch.object(signing, "_ps_exe",
                                   return_value=("powershell", True)):
                r = signing.run_ps_file(script)
        finally:
            os.environ["PSModulePath"] = orig
        out = (r.stdout or "") + (r.stderr or "")
        check("5.1 下 Authenticode 命令可加载", "SIG_OK" in out,
              out.strip()[:120])


def test_run_ps_file_stream() -> None:
    """run_ps_file 的 stream 语义（Codex review 2026-12-13）。

    build_windows.ps1 这类长构建必须实时输出，不能 capture_output 压到退出
    才吐（构建期间无进度、失败无实时诊断，违反 AGENT.md 构建输出口径）。
    """
    print("== run_ps_file stream 模式 ==")
    if os.name != "nt":
        check("非 Windows 跳过", True)
        return
    import tempfile
    with tempfile.TemporaryDirectory() as td:
        p = Path(td) / "probe.ps1"
        p.write_text('Write-Output "hello-stream"\n', encoding="utf-8-sig")
        cap = signing.run_ps_file(p, stream=False)
        check("stream=False 捕获输出",
              "hello-stream" in (cap.stdout or "") and cap.returncode == 0)
        live = signing.run_ps_file(p, stream=True)
        check("stream=True 不捕获（实时输出）",
              live.stdout is None and live.stderr is None
              and live.returncode == 0)


def main() -> int:
    for fn in (test_naming, test_round, test_hashing, test_delivery,
               test_resources_order, test_light_resource_completeness,
               test_setup_image, test_version, test_installer_unsigned_test_mode,
               test_release_setup_unsigned_env_guard,
               test_release_sign_forwarding,
               test_signer_thumbprint_failures,
               test_driver_signature_gate, test_signing_policy,
               test_installer_dir_stamp,
               test_install_vaio_contract,
               test_wizard_elevation_guards_contract,
               test_windows_pack_gates,
               test_installer_build_config,
               test_windows_pack_cli_contract,
               test_windows_config_discovery,
               test_paths_exist,
               test_run_ps_file_psmodulepath,
               test_run_ps_file_stream):
        fn()
        print()
    print(f"{'ALL PASS' if not FAILURES else 'FAILURES: ' + ', '.join(FAILURES)}")
    return 0 if not FAILURES else 1


if __name__ == "__main__":
    raise SystemExit(main())
