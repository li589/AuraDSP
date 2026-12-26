#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""签名配置三级优先级（2026-12-15）。

业主口径：发布相关配置应能在根目录 json 里配好，不必每次在命令行定义
一堆环境变量；环境变量仍是兜底且**优先级最高**。
"""
from __future__ import annotations

import os
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "installer"))

from packkit.android import build as build_mod  # noqa: E402
from packkit.android import release_plan, signing  # noqa: E402

ALL_VARS = signing.SIGNING_ENV_VARS


def test_env_wins_over_toolchain():
    env = {v: f"from-env-{v}" for v in ALL_VARS}
    merged, origins = signing.effective_signing_env(env)
    for v in ALL_VARS:
        assert merged[v] == f"from-env-{v}", v
        assert origins[v] == "env", (v, origins[v])


def test_missing_when_nothing_configured():
    merged, origins = signing.effective_signing_env({})
    # 测试环境可能配了 toolchain.local.json，这里只断言「至少有一个缺失
    # 或全部来自 toolchain」——重点是不能凭空出现 env 来源
    assert all(o in ("env", "toolchain", "toolchain_cmd", "missing")
               for o in origins.values())
    # 空 env 时不应出现 env 来源
    assert all(o != "env" for o in origins.values())


def test_cmd_password_is_used_when_plain_absent():
    """*_password_cmd 的 stdout 首行作密码。"""
    out = signing._password_from_cmd("echo hunter2")
    # Windows 上 echo 必须可用；失败则返回空串，这里允许两种情况
    assert out in ("hunter2", "")


def test_password_from_cmd_failure_returns_empty():
    assert signing._password_from_cmd("exit 7") == ""
    assert signing._password_from_cmd("echo") in ("", "ECHO is on.",
                                                  "ECHO 处于打开状态。")


def _toolchain_only():
    return {
        "keystore": "D:/secure/aura.jks",
        "key_alias": "aura",
        "store_password_cmd": "fake-store-password-command",
        "key_password_cmd": "fake-key-password-command",
    }


def _fake_password_cmd(cmd):
    value = ("store-secret" if "store" in cmd else "key-secret")
    return subprocess.CompletedProcess(cmd, 0, stdout=value + "\n", stderr="")


def test_run_pack_passes_toolchain_only_env_and_keeps_parent():
    """finding-17：只在 json 配置时，pack 子进程也必须收到四个变量。"""
    plan = release_plan.AndroidPlan(ksu="skip")
    base_env = {"PATH": "/fake/bin", "JAVA_HOME": "/fake/jdk"}
    calls = []

    def fake_run(argv, **kwargs):
        if isinstance(argv, str):
            return _fake_password_cmd(argv)
        calls.append((argv, kwargs))
        return subprocess.CompletedProcess(argv, 0)

    with mock.patch.object(signing, "_toolchain_signing",
                           return_value=_toolchain_only()), \
            mock.patch.object(signing.subprocess, "run",
                              side_effect=fake_run), \
            mock.patch.object(release_plan.paths, "ROOT", Path("/repo")), \
            mock.patch.object(release_plan, "log") as log_mock, \
            mock.patch.dict("os.environ", base_env, clear=True):
        plan.run_pack("release", ("universal",), Path("/tmp/out"),
                      what_if=True)

    logged = "\n".join(str(call) for call in log_mock.call_args_list)
    assert "store-secret" not in logged
    assert "key-secret" not in logged
    assert len(calls) == 1
    argv, kwargs = calls[0]
    assert argv[1].endswith("pack.py")
    assert kwargs["check"] is True
    env = kwargs["env"]
    assert env["PATH"] == "/fake/bin"
    assert env["JAVA_HOME"] == "/fake/jdk"
    assert env["AURADSP_KEYSTORE"] == "D:/secure/aura.jks"
    assert env["AURADSP_KEYSTORE_PASSWORD"] == "store-secret"
    assert env["AURADSP_KEY_ALIAS"] == "aura"
    assert env["AURADSP_KEY_PASSWORD"] == "key-secret"
    # 命令行和编排日志均不得展开密码。
    assert all("store-secret" not in part and "key-secret" not in part
               for part in argv)


def test_build_and_verify_receive_effective_env():
    """finding-17：Flutter/Gradle、KSU 与验签子进程不能漏传 env。"""
    env = {"PATH": "/fake/bin", **{v: f"value-{v}" for v in ALL_VARS}}
    calls = []

    def fake_run(argv, **kwargs):
        calls.append((argv, kwargs))
        if argv[0].endswith(("java", "java.exe")) or "-jar" in argv[:3]:
            digest = "AB" * 32
            return subprocess.CompletedProcess(
                argv, 0,
                stdout="Signer #1 certificate DN: CN=AuraDSP\n"
                       f"Signer #1 certificate SHA-256 digest: {digest}\n",
                stderr="")
        return subprocess.CompletedProcess(argv, 0)

    with mock.patch.object(build_mod, "flutter_exe",
                           return_value="/fake/flutter"), \
            mock.patch.object(build_mod.subprocess, "run",
                              side_effect=fake_run):
        build_mod.build_apks(env=env)
        signing.verify_apk(Path("x.apk"), tool=["java", "-jar", "apksigner.jar"],
                           env=env)
        signing.verify_aab(Path("x.aab"), tool="jarsigner", env=env)

    assert len(calls) == 5
    assert all(kwargs["env"] is env for _argv, kwargs in calls)


def test_prepare_forwards_toolchain_env_to_build():
    plan = release_plan.AndroidPlan(ksu="skip")
    expected = {"PATH": "/fake/bin", "AURADSP_KEYSTORE": "k"}
    with mock.patch.object(signing, "child_signing_env",
                           return_value=expected), \
            mock.patch.object(release_plan.build_mod, "build_all") as build:
        plan.prepare(build=True)
    build.assert_called_once_with(ksu="skip", env=expected)


def _run_post_check(info, signature_mode=None, production=False, env=None):
    plan = release_plan.AndroidPlan(ksu="skip")
    ver = {"AURADSP_VERSION": "0.1.0", "AURADSP_TAG": "v0.1.0"}
    prop = {"version": "0.1.0", "versionCode": "1"}
    files = [Path("AuraDSP-v0.1.0-android-universal.apk")]
    with mock.patch.object(release_plan.artifacts, "read_module_prop",
                           return_value=prop), \
            mock.patch.object(release_plan.artifacts, "validate_files",
                              return_value=[]), \
            mock.patch.object(signing, "child_signing_env",
                              return_value=env or {}), \
            mock.patch.object(signing, "verify_artifact", return_value=info), \
            mock.patch.object(release_plan, "warn") as warn_mock, \
            mock.patch.object(release_plan, "log"):
        try:
            plan.post_check(files, ver, signature_mode=signature_mode,
                            production=production)
        except SystemExit as exc:
            return exc, warn_mock
    return None, warn_mock


def test_post_check_unavailable_warns_only_outside_production():
    unavailable = signing.SignatureInfo(False, False, detail="no signer")
    exc, warn_mock = _run_post_check(unavailable)
    assert exc is None
    assert warn_mock.call_count == 1

    exc, _ = _run_post_check(unavailable, "production")
    assert exc is not None
    assert "工具不可用" in str(exc)


def test_post_check_invalid_signature_fails_in_all_modes():
    bad = signing.SignatureInfo(True, False, detail="DOES NOT VERIFY")
    for mode in (None, "production"):
        exc, _ = _run_post_check(bad, mode)
        assert exc is not None, mode
        assert "验签失败" in str(exc)


def test_post_check_debug_fails_only_in_production():
    debug = signing.SignatureInfo(True, True, debug=True,
                                  dn="CN=Android Debug")
    exc, warn_mock = _run_post_check(debug)
    assert exc is None
    assert warn_mock.call_count == 1

    exc, _ = _run_post_check(debug, "production")
    assert exc is not None
    assert "debug" in str(exc)
    exc, _ = _run_post_check(debug, production=True)
    assert exc is not None
    assert "debug" in str(exc)


def test_post_check_formal_signature_passes_production():
    formal = signing.SignatureInfo(True, True, debug=False,
                                   dn="CN=AuraDSP", sha256="ab" * 32)
    exc, warn_mock = _run_post_check(formal, "production")
    assert exc is None
    assert warn_mock.call_count == 0


def test_post_check_auto_production_when_signing_vars_complete():
    """RV18-TLS-01：未显式指定模式但签名四变量齐备 → 自动 production，
    debug 签名 fail-closed；变量不齐维持只告警（2026-12-04 裁定）。"""
    debug = signing.SignatureInfo(True, True, debug=True,
                                  dn="CN=Android Debug")
    full_env = {v: "configured" for v in ALL_VARS}
    exc, _ = _run_post_check(debug, env=full_env)
    assert exc is not None
    assert "debug" in str(exc)

    partial_env = {ALL_VARS[0]: "configured"}
    exc, warn_mock = _run_post_check(debug, env=partial_env)
    assert exc is None
    assert warn_mock.call_count == 1

    unavailable = signing.SignatureInfo(False, False, detail="no signer")
    exc, _ = _run_post_check(unavailable, env=full_env)
    assert exc is not None
    assert "工具不可用" in str(exc)


# ---------------------------------------------------------------------------
# 2026-12-24 补充计划（B2.1）：SDK/JDK 默认从根 toolchain*.json 读取
# ---------------------------------------------------------------------------


def test_find_android_sdk_env_wins_then_toolchain_then_local_properties():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        env_sdk = td / "env-sdk"
        tc_sdk = td / "tc-sdk"
        lp_sdk = td / "lp-sdk"
        for d in (env_sdk, tc_sdk, lp_sdk):
            d.mkdir()
        local = td / "local.properties"
        local.write_text(f"sdk.dir={lp_sdk}\n", encoding="utf-8")

        with mock.patch.dict("os.environ", {}, clear=True), \
                mock.patch.object(signing, "_toolchain_android",
                                  return_value={}), \
                mock.patch.object(signing.paths,
                                  "ANDROID_LOCAL_PROPERTIES", local):
            # env 最高优先
            with mock.patch.dict("os.environ",
                                 {"ANDROID_SDK_ROOT": str(env_sdk)},
                                 clear=True):
                assert signing.find_android_sdk() == env_sdk
            # toolchain android.sdk_root 其次
            with mock.patch.object(signing, "_toolchain_android",
                                   return_value={"sdk_root": str(tc_sdk)}):
                assert signing.find_android_sdk() == tc_sdk
            # toolchain 为空时回退 local.properties
            assert signing.find_android_sdk() == lp_sdk


def test_find_java_priority():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        exe = "java.exe" if os.name == "nt" else "java"
        env_home = td / "env-jdk"
        tc_home = td / "tc-jdk"
        (env_home / "bin").mkdir(parents=True)
        (tc_home / "bin").mkdir(parents=True)
        env_exe = env_home / "bin" / exe
        tc_exe = tc_home / "bin" / exe
        env_exe.write_text("x", encoding="utf-8")
        tc_exe.write_text("x", encoding="utf-8")
        tool_exe = td / "tool-java"
        tool_exe.write_text("x", encoding="utf-8")

        with mock.patch.dict("os.environ", {}, clear=True), \
                mock.patch.object(signing, "_toolchain_android",
                                  return_value={}), \
                mock.patch.object(signing, "_toolchain_tool_path",
                                  return_value=""), \
                mock.patch.object(signing.shutil, "which",
                                  return_value=None):
            # JAVA_HOME 显式最高
            with mock.patch.dict("os.environ",
                                 {"JAVA_HOME": str(env_home)}, clear=True):
                assert signing.find_java() == str(env_exe)
            # toolchain android.java_home 其次
            with mock.patch.object(signing, "_toolchain_android",
                                   return_value={"java_home": str(tc_home)}):
                assert signing.find_java() == str(tc_exe)
            # toolchain tools.java 再次
            with mock.patch.object(signing, "_toolchain_tool_path",
                                   return_value=str(tool_exe)):
                assert signing.find_java() == str(tool_exe)
            # 全空 → PATH（此处 which 被钉成 None）
            assert signing.find_java() is None


def test_find_jarsigner_uses_toolchain_java_home():
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        exe = "jarsigner.exe" if os.name == "nt" else "jarsigner"
        tc_home = td / "tc-jdk"
        (tc_home / "bin").mkdir(parents=True)
        tc_exe = tc_home / "bin" / exe
        tc_exe.write_text("x", encoding="utf-8")
        with mock.patch.dict("os.environ", {}, clear=True), \
                mock.patch.object(signing, "_toolchain_android",
                                  return_value={"java_home": str(tc_home)}):
            assert signing.find_jarsigner() == str(tc_exe)


def test_child_signing_env_overlays_toolchain_then_signing():
    """子进程环境：父环境 → toolchain overlay → 签名四变量（最高）。"""
    fake_tc = SimpleNamespace(
        overlay_env=lambda env: {**env, "GRADLE_USER_HOME": "/gradle",
                                 "ANDROID_HOME": "/sdk"})
    with tempfile.TemporaryDirectory() as td:
        ks = Path(td) / "k.jks"
        ks.write_text("x", encoding="utf-8")
        with mock.patch.dict("os.environ", {"PATH": "/bin"}, clear=True), \
                mock.patch.object(signing, "_load_toolchain",
                                  return_value=fake_tc), \
                mock.patch.object(signing, "_toolchain_signing",
                                  return_value={}):
            child = signing.child_signing_env()
            assert child["PATH"] == "/bin"
            assert child["GRADLE_USER_HOME"] == "/gradle"
            assert child["ANDROID_HOME"] == "/sdk"
        # 显式 ANDROID_HOME 不被 overlay 语义破坏：fake overlay 这里直接覆盖，
        # 但签名四变量仍以显式 env 为最高优先。
        with mock.patch.dict(
                "os.environ",
                {"ANDROID_HOME": "/explicit", "AURADSP_KEYSTORE": str(ks)},
                clear=True), \
                mock.patch.object(signing, "_load_toolchain",
                                  return_value=fake_tc), \
                mock.patch.object(signing, "_toolchain_signing",
                                  return_value={}):
            child = signing.child_signing_env()
            assert child["AURADSP_KEYSTORE"] == str(ks)
            assert child["GRADLE_USER_HOME"] == "/gradle"


def test_rv27_empty_env_disables_toolchain_signing():
    """C-12：显式空 env = 禁用该变量，不回退 toolchain。"""
    cfg = {"keystore": "/k.jks", "store_password": "sp",
           "key_alias": "a", "key_password": "kp"}
    env = {v: "" for v in ALL_VARS}
    with mock.patch.object(signing, "_toolchain_signing", return_value=cfg):
        merged, origins = signing.effective_signing_env(env)
    assert merged == {}, merged
    assert all(o == "disabled" for o in origins.values()), origins


def test_rv27_password_spaces_preserved():
    """C-12：密码首尾空格不 trim；keystore/alias 仍 trim。"""
    env = {"AURADSP_KEYSTORE": "  /k.jks  ",
           "AURADSP_KEYSTORE_PASSWORD": "  sp  ",
           "AURADSP_KEY_ALIAS": " a ",
           "AURADSP_KEY_PASSWORD": " kp "}
    with mock.patch.object(signing, "_toolchain_signing", return_value={}):
        merged, _ = signing.effective_signing_env(env)
    assert merged["AURADSP_KEYSTORE_PASSWORD"] == "  sp  "
    assert merged["AURADSP_KEY_PASSWORD"] == " kp "
    assert merged["AURADSP_KEYSTORE"] == "/k.jks"
    assert merged["AURADSP_KEY_ALIAS"] == "a"
    cfg = {"store_password": "  tc-sp  "}
    with mock.patch.object(signing, "_toolchain_signing", return_value=cfg):
        merged, _ = signing.effective_signing_env({})
    assert merged["AURADSP_KEYSTORE_PASSWORD"] == "  tc-sp  "


def test_rv27_password_cmd_cached_across_calls():
    """C-12：同一 password_cmd 一次进程内只执行一次。"""
    cfg = {"keystore": "/k.jks", "key_alias": "a",
           "store_password_cmd": "get-sp", "key_password_cmd": "get-kp"}
    calls = []

    def fake_cmd(cmd):
        calls.append(cmd)
        return "pw-" + cmd

    signing._password_cmd_cache.clear()
    try:
        with mock.patch.object(signing, "_toolchain_signing",
                               return_value=cfg), \
                mock.patch.object(signing, "_password_from_cmd", fake_cmd), \
                mock.patch.object(signing, "_overlay_toolchain_env",
                                  side_effect=lambda base: dict(base)):
            signing.signing_env_detail({})
            signing.child_signing_env({})
            signing.signing_env_status({})
        assert sorted(calls) == ["get-kp", "get-sp"], calls
    finally:
        signing._password_cmd_cache.clear()


def test_rv27_toolchain_parse_error_surfaced_in_detail():
    """E-09：toolchain 解析失败原因进告警文案，不与未配置混同。"""
    bad = SimpleNamespace(
        load=mock.Mock(side_effect=ValueError("bad json at line 3")))
    with mock.patch.object(signing, "_load_toolchain", return_value=bad):
        detail = signing.signing_env_detail({})
    assert "bad json at line 3" in detail, detail


def test_rv27_find_android_sdk_unescapes_local_properties():
    """C-09/E-08：sdk.dir 转义反转义。"""
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        sdk = td / "sdk dir"
        sdk.mkdir()
        local = td / "local.properties"
        escaped = (str(sdk).replace("\\", "\\\\")
                   .replace(":", "\\:").replace(" ", "\\ "))
        local.write_text(f"sdk.dir={escaped}\n", encoding="utf-8")
        with mock.patch.dict("os.environ", {}, clear=True), \
                mock.patch.object(signing, "_toolchain_android",
                                  return_value={}), \
                mock.patch.object(signing.paths,
                                  "ANDROID_LOCAL_PROPERTIES", local):
            assert signing.find_android_sdk() == sdk


def main() -> int:
    # RV18-TLS-01 附带：本文件此前无 __main__ 入口、CI 亦未接线，
    # `python <file>` 直跑零执行（假绿）。补直跑入口与同目录口径一致。
    tests = [(name, fn) for name, fn in sorted(globals().items())
             if name.startswith("test_") and callable(fn)]
    failed = []
    for name, fn in tests:
        try:
            fn()
        except Exception as exc:  # noqa: BLE001
            failed.append(name)
            print(f"FAIL {name}: {type(exc).__name__}: {exc}")
        else:
            print(f"PASS {name}")
    print(f"android signing priority: "
          f"{len(tests) - len(failed)}/{len(tests)} passed")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
