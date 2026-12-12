# -*- coding: utf-8 -*-
"""smoke_android_deploy_hygiene — 部署/解锁工具卫生门禁（2026-12-06 审查 R10–R16）。

这些不变量都是纯逻辑或纯文本，不需要设备、不需要 adb：

  R10 模块 id 白名单拒绝 shell 元字符（id 会拼进 root shell）
  R11 非法图案序列的异常不回显原值（图案节点序列本身是凭据）
  R12 凭据注入支持 stdin 通道（不把秘密放进本机 argv）
  R13 用户态 RUNNING_UNLOCKED 与窗口锁屏标志冲突时返回 unknown
  R14 wait_boot 要求 boot id 变化（否则会把旧周期的 boot_completed 当成功）
  R16 customize.sh 不再声称复用旧快照（该分支只可能 abort）

R15（发布清单递归）另有 smoke_dist_manifest_recursive。
"""
import sys
from pathlib import Path

TEST_DIR = Path(__file__).resolve().parents[1]
ROOT = TEST_DIR.parent
sys.path.insert(0, str(ROOT / "installer"))

from packkit.android import deploy, unlock  # noqa: E402

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def main():
    print("R10 模块 id 白名单")
    for bad in ("evil; rm -rf /", "a$(id)", "x`id`", "a b", "a'b", ""):
        check(not deploy.is_valid_module_id(bad),
              "拒绝危险 id %r" % bad)
    for good in ("auradsp", "auradsp-root", "auradsp_v2.1"):
        check(deploy.is_valid_module_id(good), "接受合法 id %r" % good)
    # 远端路径必须固定，不能掺入 zip 文件名
    src = (ROOT / "installer/packkit/android/deploy.py").read_text(
        encoding="utf-8")
    check("REMOTE_KSU_ZIP" in src, "远端路径使用固定常量 REMOTE_KSU_ZIP")
    # 旧实现是 f"{REMOTE_TMP}/{zip_path.name}"——文件名直接进 root shell 命令。
    # 日志/错误文案里出现 zip_path.name 无害（纯本地输出），只禁止它参与路径拼接。
    check("}/{zip_path.name}" not in src,
          "远端路径不再拼接 zip_path.name（文件名不进 root shell）")

    print("R11 图案序列脱敏")
    try:
        unlock._pattern_indices("12-99-very-secret")
        check(False, "非法序列应抛 ValueError")
    except ValueError as exc:
        msg = str(exc)
        check("12-99-very-secret" not in msg, "异常不回显原始序列")
        check("very-secret" not in msg, "异常不回显序列片段")
        check("1..9" in msg or "1-2-3-6-9" in msg, "异常仍给出期望格式")

    print("R12 凭据不走 argv")
    check("stdin_text" in src, "inject() 支持 stdin 通道")
    check("read -r s" in src, "设备侧从 stdin 读凭据")
    check("回退为命令行传参" in src, "stdin 失败有回退且明确告警")
    # 行为级验证（TST1-48）：捕获 inject 实际发出的 argv/input，
    # secret 只许出现在 stdin，argv 里连形态都不许有。
    import subprocess as _sp
    captured = {}

    class _Proc:
        returncode = 0
        stdout = ""
        stderr = ""

    def _fake_run(argv, **kw):
        captured["argv"] = list(argv)
        captured["input"] = kw.get("input")
        return _Proc()

    _orig_run = deploy.subprocess.run
    deploy.subprocess.run = _fake_run
    try:
        d = deploy.Adb("adb", "fake-serial")
        secret = "s3cr3t-pin-9876"
        d.inject(["input", "text", secret], stdin_text=secret)
        check(all(secret not in a for a in captured["argv"]),
              "inject stdin 通道：argv 不含 secret")
        check(captured["input"] == secret + "\n",
              "inject stdin 通道：secret 只在 stdin input")
        check(captured["argv"][-1] == 'read -r s; input text "$s"',
              "inject stdin 通道：远端脚本为固定 read 形态")
        # shell 构造器行为：远端路径固定、id 注入被拒（不只查文案）。
        check(deploy.flash_push_argv("adb", "s", Path("/tmp/evil;rm.zip"))[-1]
              == deploy.REMOTE_KSU_ZIP,
              "flash_push_argv 远端路径固定为 REMOTE_KSU_ZIP")
        check(deploy.REMOTE_KSU_ZIP in deploy.flash_install_shell()
              and "evil" not in deploy.flash_install_shell(),
              "flash_install_shell 只含固定远端路径")
        try:
            deploy.module_uninstall_shell("x; rm -rf /")
            check(False, "module_uninstall_shell 拒绝注入 id")
        except ValueError:
            check(True, "module_uninstall_shell 拒绝注入 id")
        try:
            deploy.su_shell("echo 'hi'")
            check(False, "su_shell 拒绝单引号")
        except ValueError:
            check(True, "su_shell 拒绝单引号")
    finally:
        deploy.subprocess.run = _orig_run

    print("R13 锁屏状态冲突")
    user_unlocked = "Started users state: {0=RUNNING_UNLOCKED}"
    conflict = "isKeyguardShowing=false\nmDreamingLockscreen=true\n"
    check(unlock.parse_lock_state(conflict, user_unlocked) == "unknown",
          "用户态 unlocked + 窗口锁屏 → unknown（继续注入复验）")
    clean = ("isKeyguardShowing=false\nmDreamingLockscreen=false\n"
             "mScreenLocked=false\n")
    check(unlock.parse_lock_state(clean, user_unlocked) == "unlocked",
          "无冲突时仍判 unlocked")
    check(unlock.parse_lock_state("isKeyguardShowing=true\n",
                                  user_unlocked) == "locked",
          "keyguard 优先判 locked")
    check(unlock.parse_lock_state(
        clean, "Started users state: {0=RUNNING_LOCKED}") == "locked",
        "用户态 RUNNING_LOCKED 判 locked")

    print("R14 重启周期校验")
    check("previous_boot_id" in src, "wait_boot 接受重启前 boot id")
    check("read_boot_id" in src, "提供 boot id 读取（属性 + 内核双来源）")
    check("restart_seen and completed == \"1\"" in src
          and "not previous_boot_id or boot_changed" in src,
          "有基线等 id 改变；无基线先观察重启证据才接受 boot_completed")

    class FakeClock:
        # TST1-26: cap total clock calls so a busy-wait regression in the
        # code under test fails fast instead of hanging the whole gate
        # (fake time only advances via sleep()).
        MAX_CALLS = 100_000

        def __init__(self):
            self.now = 100.0
            self.calls = 0

        def _tick(self):
            self.calls += 1
            if self.calls > self.MAX_CALLS:
                raise AssertionError(
                    f"FakeClock call cap exceeded ({self.MAX_CALLS}); "
                    "busy-wait regression in wait logic?")

        def __call__(self):
            self._tick()
            return self.now

        def sleep(self, seconds):
            self._tick()
            self.now += seconds

    def run_wait(states, completed, boot_ids, previous="", timeout=30):
        """按轮次注入 adb 结果；不触设备、不真实 sleep。"""
        clock = FakeClock()
        state_iter = iter(states)
        completed_iter = iter(completed)
        boot_iter = iter(boot_ids)
        d = deploy.Adb("adb", "fake-serial")

        def run(argv, *, check=True):
            if argv[-1] == "get-state":
                try:
                    return next(state_iter)
                except StopIteration:
                    return states[-1]
            if "getprop sys.boot_completed;" in argv[-1]:
                try:
                    return next(completed_iter)
                except StopIteration:
                    return completed[-1]
            raise AssertionError(f"未预期的 run argv: {argv}")

        def read_id():
            try:
                return next(boot_iter)
            except StopIteration:
                return boot_ids[-1]

        result = d.wait_boot(
            timeout, previous_boot_id=previous, clock=clock,
            sleep=clock.sleep, run=run, read_boot_id=read_id)
        return result, clock.now

    ok, elapsed = run_wait(
        ["device"], ["1"], ["old-boot"], previous="", timeout=6)
    check(not ok, "空基线 + 旧 boot_completed=1 持续在线不得首轮成功")
    check(elapsed >= 6, "空基线旧周期一直在线时等待到超时（不是立即返回）")

    ok, _ = run_wait(
        ["device", "offline", "device", "device"],
        ["1", "0", "1"], ["old", "", "new", "new"], previous="")
    check(ok, "空基线观察到离线后，0→1 可确认新周期并成功")

    ok, _ = run_wait(
        ["device", "device", "device"],
        ["1", "1", "1"], ["old", "new", "new"], previous="old")
    check(ok, "有基线时 boot id 变化后可接受 boot_completed=1")

    ok, _ = run_wait(
        ["device", "device", "device"],
        ["1", "1", "1"], ["old", "old", "old"], previous="old", timeout=6)
    check(not ok, "有基线但 id 始终不变时不得成功")

    ok, _ = run_wait(
        ["device"], ["1"], [""], previous="old", timeout=12)
    check(not ok, "未观察到重启时，持续读不到 id 也不能降级放行")

    ok, _ = run_wait(
        ["offline", "device"], ["1"], [""], previous="old", timeout=30)
    check(ok, "确认断连后连续约 10s 读不到 id，可降级等待 boot_completed=1")

    ok, _ = run_wait(
        ["device", "device", "device"],
        ["1", "", "1"], ["old", "new", "new"], previous="")
    check(ok, "空基线观察到 boot_completed 合法清零后可等待 1 成功")

    check(deploy.Adb._parse_boot_completed_output("1\n__AURA_BOOT_RC__0") == "1",
          "启动标志命令成功标记可解析")
    check(deploy.Adb._parse_boot_completed_output("__AURA_BOOT_RC__1") is None,
          "getprop 失败不冒充 boot_completed=0")
    check(deploy.Adb._parse_boot_completed_output("error: closed") is None,
          "adb 错误文本不冒充启动标志清零")
    check(deploy.Adb._parse_boot_completed_output("") is None,
          "生产路径无退出标记的空 stdout 不冒充属性清零")
    check(deploy.Adb._parse_boot_completed_output(
        "", allow_unmarked=True) == "", "注入测试桩可模拟合法空属性")

    print("R16 customize.sh 覆盖安装分支")
    cust = (ROOT / "core/android/ksu_module/customize.sh").read_text(
        encoding="utf-8")
    check("reusing previous snapshot" not in cust,
          "不再声称复用旧快照")
    check("uninstall the old module" in cust,
          "tmpfs 已挂载时给出可执行的卸载指引")
    check("$MODPATH/soundfx_orig" in cust,
          "仍以 MODPATH 作为新模块的快照落点（非旧模块目录）")

    print("smoke_android_deploy_hygiene: " + ("FAIL" if FAILS else "PASS"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
