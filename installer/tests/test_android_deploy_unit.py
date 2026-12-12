#!/usr/bin/env python3
"""Android 真机部署工具单测（deploy.py，2026-12-06）。

只测纯函数区与参数/命令构造契约：不连设备、不调 adb、不重启。
真机行为由交付前的验证步骤覆盖（见 installer/android/README.md）。

不引入 pytest：本仓测试一律 `python <file>` 直跑（与 pack 系列单测同口径）。
"""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path
from unittest import mock

_INSTALLER = Path(__file__).resolve().parents[1]
if str(_INSTALLER) not in sys.path:
    sys.path.insert(0, str(_INSTALLER))

from packkit.android import deploy  # noqa: E402

FAILURES: list[str] = []


def check(name: str, cond: bool, extra: str = "") -> None:
    print(f"  {'PASS' if cond else 'FAIL'} {name} {extra}")
    if not cond:
        FAILURES.append(name)


def expect_die(name: str, fn) -> None:
    try:
        fn()
    except SystemExit as exc:
        check(name, "error:" in str(exc.code), f"-> {exc.code}")
        return
    check(name, False, "未抛 SystemExit")


def test_find_adb(tmp_path: Path) -> None:
    fake = tmp_path / "adb"
    fake.write_text("#!/bin/sh\n")
    fake_env = {"AURADSP_ADB": str(fake)}
    check("find_adb: AURADSP_ADB 优先",
          deploy.find_adb(env=fake_env, which=lambda _n: "/usr/bin/adb")
          == str(fake))
    check("find_adb: 显式路径优先于环境",
          deploy.find_adb(explicit=str(fake), env={}, which=lambda _n: "x")
          == str(fake))
    check("find_adb: PATH 回退",
          deploy.find_adb(env={}, which=lambda _n: "/usr/bin/adb")
          == "/usr/bin/adb")
    sdk = tmp_path / "sdk"
    (sdk / "platform-tools").mkdir(parents=True)
    (sdk / "platform-tools" / "adb.exe").write_text("x")
    check("find_adb: ANDROID_HOME 回退",
          deploy.find_adb(env={"ANDROID_HOME": str(sdk)}, which=lambda _n: None)
          == str(sdk / "platform-tools" / "adb.exe"))
    check("find_adb: 全空返回 None",
          deploy.find_adb(env={}, which=lambda _n: None) is None)


def test_serial_policy() -> None:
    check("serial: --serial 优先",
          deploy.resolve_serial("AAA", {"AURADSP_ANDROID_SERIAL": "BBB"}) == "AAA")
    check("serial: 环境回退",
          deploy.resolve_serial(None, {"AURADSP_ANDROID_SERIAL": "BBB"}) == "BBB")
    expect_die("serial: 缺省必须失败",
               lambda: deploy.resolve_serial(None, {}))
    check("allowlist: 未设置则放行",
          deploy.check_allowlist("AAA", {}) is None)
    check("allowlist: 名单内放行",
          deploy.check_allowlist("AAA",
                                 {"AURADSP_ANDROID_ALLOWED_SERIALS": "AAA,CCC"})
          is None)
    expect_die("allowlist: 名单外拒绝",
               lambda: deploy.check_allowlist(
                   "BBB", {"AURADSP_ANDROID_ALLOWED_SERIALS": "AAA"}))


def test_module_id(tmp_path: Path) -> None:
    prop = "id=auradsp_jdsp\nname=AuraDSP\n"
    check("module.prop 解析 id",
          deploy.parse_module_id(prop) == "auradsp_jdsp")
    check("module.prop 无 id 返回 None",
          deploy.parse_module_id("name=x\n") is None)
    z = tmp_path / "m.zip"
    with zipfile.ZipFile(z, "w") as zf:
        zf.writestr("module.prop", prop)
        zf.writestr("files/x.so", b"x")
    check("zip 内 module.prop 解析",
          deploy.read_module_id_from_zip(z) == "auradsp_jdsp")
    bad = tmp_path / "bad.zip"
    bad.write_bytes(b"not a zip")
    check("坏 zip 返回 None", deploy.read_module_id_from_zip(bad) is None)
    # R10：id 会进 root shell，不合 KSU 规则的一律当作没有 id。
    for evil in ("x;reboot", "x && reboot", "$(id)", "`id`", "a b",
                 "1abc", "-a", "a/../b", "a'b"):
        check(f"module.prop 拒绝非法 id {evil!r}",
              deploy.parse_module_id(f"id={evil}\n") is None)
    check("module.prop 接受 a.module / module-101 形态",
          deploy.parse_module_id("id=a.module\n") == "a.module"
          and deploy.parse_module_id("id=m-101\n") == "m-101")
    evil_zip = tmp_path / "evil.zip"
    with zipfile.ZipFile(evil_zip, "w") as zf:
        zf.writestr("module.prop", "id=x;reboot\n")
    check("zip 内非法 id 返回 None",
          deploy.read_module_id_from_zip(evil_zip) is None)


def test_apk_resolution(tmp_path: Path) -> None:
    d = tmp_path / "dist"
    d.mkdir()
    for name in ("AuraDSP-v0.1.0-android-arm64-v8a.apk",
                 "AuraDSP-v0.1.0-android-armeabi-v7a.apk",
                 "AuraDSP-v0.1.0-android-universal.apk"):
        (d / name).write_bytes(b"apk")
    check("apk: 按 ABI 命中 split",
          deploy.resolve_apk(d, "arm64-v8a").name
          == "AuraDSP-v0.1.0-android-arm64-v8a.apk")
    check("apk: 未知 ABI 回落 universal",
          deploy.resolve_apk(d, "x86_64").name
          == "AuraDSP-v0.1.0-android-universal.apk")
    explicit = d / "AuraDSP-v0.1.0-android-universal.apk"
    check("apk: 显式路径",
          deploy.resolve_apk(d, "arm64-v8a", explicit) == explicit)
    expect_die("apk: 显式路径缺失失败",
               lambda: deploy.resolve_apk(d, None, tmp_path / "none.apk"))
    empty = tmp_path / "empty"
    empty.mkdir()
    expect_die("apk: 目录无产物失败", lambda: deploy.resolve_apk(empty, None))

    # INS-73：split 名不得硬编码 v0.1.0；新版本 split 须命中，
    # 多版本并存不得按 mtime 静默装错，版本参数可显式选定。
    d2 = tmp_path / "dist2"
    d2.mkdir()
    (d2 / "AuraDSP-v0.2.0-android-arm64-v8a.apk").write_bytes(b"apk")
    (d2 / "AuraDSP-v0.1.0-android-universal.apk").write_bytes(b"old")
    check("INS-73 新版本 split 命中（非硬编码 v0.1.0）",
          deploy.resolve_apk(d2, "arm64-v8a").name
          == "AuraDSP-v0.2.0-android-arm64-v8a.apk")
    (d2 / "AuraDSP-v0.1.0-android-arm64-v8a.apk").write_bytes(b"old")
    expect_die("INS-73 多版本 split 并存拒绝静默选包",
               lambda: deploy.resolve_apk(d2, "arm64-v8a"))
    check("INS-73 版本参数选定 split",
          deploy.resolve_apk(d2, "arm64-v8a", version="0.2.0").name
          == "AuraDSP-v0.2.0-android-arm64-v8a.apk")
    check("INS-73 版本参数接受 v 前缀",
          deploy.resolve_apk(d2, "arm64-v8a", version="v0.1.0").name
          == "AuraDSP-v0.1.0-android-arm64-v8a.apk")
    expect_die("INS-73 指定版本缺 split 不回落旧 universal",
               lambda: deploy.resolve_apk(d2, "armeabi-v7a",
                                          version="0.2.0"))
    # 只有异 ABI split、无 universal：不得装错架构。
    d3 = tmp_path / "dist3"
    d3.mkdir()
    (d3 / "AuraDSP-v0.2.0-android-armeabi-v7a.apk").write_bytes(b"apk")
    expect_die("INS-73 只有异 ABI split 时拒绝",
               lambda: deploy.resolve_apk(d3, "arm64-v8a"))


def test_ksu_resolution(tmp_path: Path) -> None:
    d = tmp_path / "ksu"
    d.mkdir()
    old = d / "AuraDSP-KSU-v0.1.0-code1.zip"
    new = d / "AuraDSP-KSU-v0.1.0-code2.zip"
    old.write_bytes(b"1")
    time.sleep(0.01)
    new.write_bytes(b"2")
    check("ksu: 取最新 zip", deploy.resolve_ksu_zip(d) == new)
    check("ksu: 显式路径", deploy.resolve_ksu_zip(d, old) == old)
    expect_die("ksu: 无 zip 失败",
               lambda: deploy.resolve_ksu_zip(tmp_path / "empty"))


def test_commands() -> None:
    adb, sn = "adb", "SN1"
    apk = Path("x.apk")
    z = Path("m.zip")
    check("instal argv",
          deploy.install_argv(adb, sn, apk)
          == ["adb", "-s", "SN1", "install", "-r", str(apk)])
    check("uninstall argv",
          deploy.uninstall_argv(adb, sn)
          == ["adb", "-s", "SN1", "uninstall", "com.auradsp.app"])
    check("push argv",
          deploy.flash_push_argv(adb, sn, z)
          == ["adb", "-s", "SN1", "push", str(z),
              "/data/local/tmp/auradsp-ksu-module.zip"])
    evil = Path("x;reboot $(id).zip")
    check("push argv: 本地文件名不影响远端路径（R10）",
          deploy.flash_push_argv(adb, sn, evil)[-1]
          == "/data/local/tmp/auradsp-ksu-module.zip")
    check("reboot argv",
          deploy.reboot_argv(adb, sn) == ["adb", "-s", "SN1", "reboot"])
    shell = deploy.flash_install_shell()
    check("flash shell 走 su 且尝试 ksud 两路径",
          shell.startswith("su -c '") and "module install" in shell
          and "/data/adb/ksu/bin/ksud" in shell
          and "/data/local/tmp/auradsp-ksu-module.zip" in shell)
    unm = deploy.module_uninstall_shell("auradsp_jdsp")
    check("uninstall-module shell",
          unm.startswith("su -c '") and "module uninstall auradsp_jdsp" in unm)
    check("uninstall-module shell: 非法 id 拒绝（R10）",
          _raises(lambda: deploy.module_uninstall_shell("x;reboot"))
          and _raises(lambda: deploy.module_uninstall_shell("$(id)")))
    check("su_shell: 单引号拒绝",
          _raises(lambda: deploy.su_shell("echo 'x'")))


def _raises(fn) -> bool:
    try:
        fn()
    except ValueError:
        return True
    return False


def test_dumpsys_parse() -> None:
    text = ("    versionCode=2001 minSdk=26 targetSdk=36\n"
            "    versionName=0.1.0\n"
            "    firstInstallTime=2026-12-05 22:16:57\n"
            "    lastUpdateTime=2026-12-06 20:30:38\n")
    v = deploy.parse_app_version(text)
    check("dumpsys: versionName", v.get("versionName") == "0.1.0")
    check("dumpsys: versionCode（保留 minSdk 尾注）",
          v.get("versionCode", "").startswith("2001"))
    check("dumpsys: 空输出", deploy.parse_app_version("") == {})


def test_build_status() -> None:
    probe = {
        "app_version": "versionCode=2001\nversionName=0.1.0",
        "root_id": "uid=0(root) gid=0(root) context=u:r:ksu:s0",
        "module_present": "present",
        "module_markers": "",
        "soundfx_tmpfs": "1",
        "xml_bind": "1",
        "xml_entries": "2",
    }
    rows = dict((name, (ok, detail)) for name, ok, detail in
                deploy.build_status(probe))
    check("status: 应用已装", rows["应用"][0])
    check("status: root 可用", rows["Root"][0])
    check("status: 模块启用", rows["模块"] == (True, "已安装且启用"))
    check("status: 运行时部署通过", rows["运行时部署"][0])

    removed = dict(probe)
    removed["module_markers"] = "/data/adb/modules/x/remove"
    rows2 = dict((name, ok) for name, ok, _d in deploy.build_status(removed))
    check("status: remove 标记 → 模块未通过", rows2["模块"] is False)

    absent = dict(probe)
    absent["module_present"] = "absent"
    rows3 = dict((name, ok) for name, ok, _d in deploy.build_status(absent))
    check("status: 模块缺失 → 模块未通过", rows3["模块"] is False)

    no_live = dict(probe)
    no_live["soundfx_tmpfs"] = "0"
    rows4 = dict((name, ok) for name, ok, _d in deploy.build_status(no_live))
    check("status: tmpfs 缺失 → 运行时未通过", rows4["运行时部署"] is False)

    disabled = dict(probe)
    disabled["app_disabled"] = "package:com.auradsp.app"
    rows5 = dict((name, (ok, detail)) for name, ok, detail in
                 deploy.build_status(disabled))
    check("status: 系统禁用 → 应用未通过且给出恢复指引",
          rows5["应用"][0] is False and "pm enable" in rows5["应用"][1])


class _FakeTime:
    def __init__(self):
        self.now = 1000.0

    def time(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


_LOCKED = ("isKeyguardShowing=true\n", "")
_UNLOCKED = ("isKeyguardShowing=false\nmDreamingLockscreen=false\n",
             "Started users state: {0=RUNNING_UNLOCKED}")
_UNKNOWN = ("", "")


class _FakeAdb:
    """cmd_unlock 假 Adb：unlock_on 决定哪条通道的 text 注入能解锁。"""

    def __init__(self, initial=_LOCKED, unlock_on="stdin"):
        self.initial = initial
        self.unlock_on = unlock_on
        self.unlocked = initial is _UNLOCKED
        self.injected = []  # (argv, stdin_text)

    def lock_dumps(self):
        return _UNLOCKED if self.unlocked else self.initial

    def screen_size(self):
        return (1080, 2400)

    def inject(self, argv, *, stdin_text=None):
        self.injected.append((list(argv), stdin_text))
        if argv[:2] == ["input", "text"]:
            channel = "stdin" if stdin_text is not None else "argv"
            if channel == self.unlock_on:
                self.unlocked = True


def _run_unlock(fake):
    warns = []
    with mock.patch.object(deploy, "time", _FakeTime()), \
            mock.patch.object(deploy, "warn", warns.append), \
            mock.patch.object(deploy, "log", lambda *_a: None):
        rc = deploy.cmd_unlock(fake, "pin", "1234", 1)
    return rc, warns


def _text_injects(fake):
    return [(a, s) for a, s in fake.injected if a[:2] == ["input", "text"]]


def test_cmd_unlock() -> None:
    # INS-78：假 Adb 钉口径。smoke R12 明示保留 argv 回退+告警，
    # R13 明示 unknown 继续注入复验；故不改 stdin-only，只钉行为。
    fake = _FakeAdb(initial=_UNLOCKED)
    rc, _ = _run_unlock(fake)
    check("INS-78 已解锁绝不注入", rc == 0 and fake.injected == [])

    fake = _FakeAdb(unlock_on="stdin")
    rc, warns = _run_unlock(fake)
    texts = _text_injects(fake)
    check("INS-78 stdin 解锁成功不回退 argv",
          rc == 0 and len(texts) == 1 and texts[0][1] == "1234"
          and all("1234" not in a for a, _s in fake.injected)
          and warns == [], f"rc={rc} texts={texts} warns={warns}")

    fake = _FakeAdb(unlock_on="argv")
    rc, warns = _run_unlock(fake)
    texts = _text_injects(fake)
    check("INS-78 stdin 失败只回退 argv 一次且告警",
          rc == 0 and len(texts) == 2
          and texts[0][1] == "1234" and texts[1][1] is None
          and sum("1234" in a for a, _s in fake.injected) == 1
          and any("回退" in w for w in warns),
          f"rc={rc} texts={texts} warns={warns}")

    fake = _FakeAdb(unlock_on="never")
    rc, warns = _run_unlock(fake)
    texts = _text_injects(fake)
    check("INS-78 两通道都失败 rc=3 且总尝试两次",
          rc == 3 and len(texts) == 2
          and any("回退" in w for w in warns),
          f"rc={rc} texts={texts}")

    fake = _FakeAdb(initial=_UNKNOWN, unlock_on="stdin")
    rc, _ = _run_unlock(fake)
    check("INS-78 unknown 仍注入复验（R13 口径）",
          rc == 0 and len(_text_injects(fake)) == 1)


def test_wait_boot_offline_evidence() -> None:
    # INS-79：adb 真实报错走 stderr 且格式为 error: device '…' not found。
    check("INS-79 离线证据认真实 adb 格式",
          deploy.Adb._offline_evidence(
              "error: device 'fake-serial' not found"))
    check("INS-79 离线证据认 error: closed",
          deploy.Adb._offline_evidence("error: closed"))
    check("INS-79 device 状态不是离线证据",
          not deploy.Adb._offline_evidence("device"))

    d = deploy.Adb("adb", "fake-serial")
    proc = subprocess.CompletedProcess(
        args=["adb"], returncode=1, stdout="",
        stderr="error: device 'fake-serial' not found\n")
    with mock.patch.object(deploy.subprocess, "run", return_value=proc):
        out = d.run(["adb", "-s", "fake-serial", "get-state"], check=False)
    check("INS-79 Adb.run 失败时把 stderr 纳入证据",
          "error: device 'fake-serial' not found" in out, repr(out))
    ok_proc = subprocess.CompletedProcess(
        args=["adb"], returncode=0, stdout="device\n", stderr="warn\n")
    with mock.patch.object(deploy.subprocess, "run", return_value=ok_proc):
        out = d.run(["adb", "-s", "fake-serial", "get-state"], check=False)
    check("INS-79 Adb.run 成功时只回 stdout", out == "device\n", repr(out))

    clock = _FakeTime()
    states = iter(["error: device 'fake-serial' not found", "device"])

    def run(argv, *, check=True):
        if argv[-1] == "get-state":
            return next(states, "device")
        return "1"

    result = d.wait_boot(30, previous_boot_id="", clock=clock.time,
                         sleep=clock.sleep, run=run,
                         read_boot_id=lambda: "new-boot")
    check("INS-79 真实离线格式可作重启证据", result is True)


def main() -> int:
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        test_find_adb(tmp)
        test_serial_policy()
        test_module_id(tmp)
        test_apk_resolution(tmp)
        test_ksu_resolution(tmp)
        test_commands()
        test_dumpsys_parse()
        test_build_status()
    test_cmd_unlock()
    test_wait_boot_offline_evidence()
    print()
    if FAILURES:
        print(f"FAILED {len(FAILURES)}: {FAILURES}")
        return 1
    print("ALL DEPLOY UNIT TESTS PASSED")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
