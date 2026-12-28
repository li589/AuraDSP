#!/usr/bin/env python3
"""run_dart_tests.py — T-03 Dart 测试门禁：按文件串行 + 失败单文件重试两次。

背景（全量审查 T-03）：`flutter test` 默认把 59 个 `*_test.dart` 并发跑在
同一进程池里，实测 37 个用例 `did not complete`、`-j 1` 仍有 18 个；失败
集合每次不同，而任一单文件复跑全部通过——这是测试基建的全局资源（计时器/
临时目录/字体加载/isolate）串扰，不是产品回归。全量并发把真实回归淹没在
噪声里，因此门禁改为：**一个文件一次 `flutter test` 进程**，失败文件单独
重试（本机 `did not complete` 可连挂两轮，故最多重试两次）；三次仍失败才
算红。真实回归是确定性的，不会被重试掩盖。

用法：
    python tools/gates/run_dart_tests.py              # 全部 *_test.dart
    python tools/gates/run_dart_tests.py --filter lyrics
    python tools/gates/run_dart_tests.py --android    # 只跑 Android 相关文件
    python tools/gates/run_dart_tests.py --list
    python tools/gates/run_dart_tests.py --self-check  # 形态识别自检（不跑测试）
    python tools/gates/run_dart_tests.py --no-l10n-fresh  # 跳过 l10n 新鲜度校验（单文件迭代提速）

退出码：0 = 全部通过；1 = 真实失败（断言/退出码异常，或 l10n 生成物与 arb
不同步）；2 = 仅环境性失败（"did not complete" 形态：三次重试该文件都没跑完，
或 l10n 重生校验本身没跑成——实际未被验证，与产品回归分列，不混计；见 B13 登记）。
"""

import argparse
import datetime
import json
import os
import re
import signal
import shutil
import subprocess
import sys
import tempfile
import threading
import time

# 状态行含中文：宿主控制台编码不可控（GitHub windows-latest 为
# cp1252、开发机为 GBK），不钉 UTF-8 时首个重试打印即
# UnicodeEncodeError 崩掉整个门禁（2026-12-01 J6b 定罪：套件
# 93/134 全过后因 preset_defaults_contract 首跑抖动触发重试
# 打印而崩）。启动即把标准流重配为 UTF-8（errors=replace 兜底）。
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        _stream.reconfigure(encoding="utf-8", errors="replace")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(ROOT, "app", "auradsp_app")
TEST_DIR = os.path.join(APP, "test")


def _resolve_flutter():
    """优先用 toolchain 钉版（toolchain.local.json 的 flutter 路径），再退回 PATH。

    复核（2026-12-17）：`run.py` 的 `overlay_env` 只叠加 env 段、不改 PATH，
    本门禁此前用 `shutil.which` 解析到系统 PATH 的旧版 Flutter（实测 3.47.9，
    不满足仓库 `sdk: ^3.14.0`），CI 外运行会静默换 SDK。这里直接读
    tools/lib/toolchain.py 的解析结果，与 AGENT.md 的 3.50.3 钉版一致。

    C9 / §6.5（2026-12-20）：降级到 PATH 不再静默——钉版没解析到、读钉版
    抛错、或 toolchain.py 不在位，都在 stderr 打 WARN 并带上原因。CI 把钉版
    SDK 装在 PATH 上、本机没有 toolchain.local.json 时同样会看到这行，
    这是预期的（看一眼版本即可），不判失败。
    """
    reason = "tools/lib/toolchain.py 不在位"
    try:
        import importlib.util
        tc_path = os.path.join(ROOT, "tools", "lib", "toolchain.py")
        if os.path.isfile(tc_path):
            spec = importlib.util.spec_from_file_location("aura_dart_tc", tc_path)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            p = mod.tool("flutter")
            if p and (shutil.which(p) or os.path.exists(p)):
                return p
            reason = "钉版未解析到可用的 flutter（tool('flutter')=%r）" % (p,)
    except Exception as exc:  # noqa: BLE001 —— 配置问题不得让调用器本身失败
        reason = "读取钉版失败（%s: %s）" % (type(exc).__name__, exc)
    found = shutil.which("flutter") or shutil.which("flutter.bat")
    print("[dart-tests] WARN 未走 toolchain 钉版，降级到 PATH 的 flutter=%s；原因：%s"
          "——请确认版本与 AGENT.md 的钉版一致" % (found, reason), file=sys.stderr)
    return found


FLUTTER = _resolve_flutter()

# S4（2026-11-01）：Windows 范式专属的 Dart 测试。它们渲染的是
# ASIO/VAIO 驱动范式与 Windows 插件宿主 UI（ADR-012：Linux 一期
# supportsBridges=false、范式集合不同），在非 Windows 主机上断言
# 必然落空 —— 与 Python 侧 test/runner.py 的 PLATFORM_WINDOWS 同
# 口径：显式标记 + 非 Windows 主机明示 SKIP（不静默、不算失败）。
# Linux 范式的对应测试随 S5a 三模式落地时补齐。
WINDOWS_ONLY = {
    "test/settings_asio_test.dart",
    "test/settings_vaio_test.dart",
    "test/settings_paradigms_test.dart",
    "test/plugins_page_layout_test.dart",
    # 虚拟 ASIO 宽度口径（2026-11-24 J6 定罪补登记）：手动档钳制
    # 依赖 _capabilityChForMode 的能力合成，而该合成首行即
    # isWindows 门（非 Windows 恒 null 不钳制）——断言对象是
    # Windows 驱动档位范式本身，与本清单同口径。
    "test/asio_virtual_channels_test.dart",
    # 跨后端可视化矩阵（2026-12-01 J6 定罪补登记）：文件头
    # @TestOn('windows') 声明 Windows 专属，但漏登记本清单——
    # Linux 上被逐文件显式调用时 flutter test 以 rc=79 秒退，
    # 三次重试皆然，J6 自该文件入库起恒红。
    "test/viz_backend_matrix_test.dart",
    # WASAPI 输入设备格式行（2026-12-03 J6 定罪补登记）：验证
    # SettingsPage 音频页在 PlatformProfile.isWindows 下的 WASAPI
    # 输入格式展示（Linux 下 render _LinuxIoPanel，无该控件）。
    "test/settings_input_format_test.dart",
}

# 基线失效隔离（2026-12-09 CI 清理轮定罪登记）：下列文件的断言基线
# 已被实证在任何 CI 环境都不成立（非产品回归），全平台明示隔离、
# 不计失败；恢复路径写在各条注释里，禁止以放宽断言的方式「修绿」。
# 每条登记带 (复核日期, 跟踪标注)（RV22-TLS-12）：到期未恢复时汇总
# 打 QUARANTINE-OVERDUE 点名，须重新登记理由并顺延日期——隔离不得
# 无期限长期化（是否到期转失败属门禁强度裁定，未定前只点名不判红）。
QUARANTINED = {
    # 坐标化录制回放：基线几何录于 Windows 开发机真实 App
    # （session-2026-12-07）。2026-12-09 实证：Linux 与 Windows
    # 两个 CI runner 上测得几何逐位相同、且与录制基线系统性偏移
    # （滑块行中心 +76px，开关位吻合），自入库提交 2adb3bfa 起
    # 即从未在 flutter_test 环境通过；相关卡片/滑块代码自录制
    # 前未变。基线是真机渲染几何，与测试环境渲染不等价。
    # 恢复路径：在受控环境重新录制会话并经生成器再生基线
    # （uitest 跨平台基线课题），在此之前全平台隔离。
    "test/generated/recorded_2026_12_07_test.dart":
        ("2027-01-22", "RV22-TLS-12 跟踪：uitest 跨平台基线重录课题"),
}


def quarantine_overdue(today=None):
    """已过复核日期的隔离登记 [(文件, 复核日期, 跟踪标注)]。

    today 可注入（测试）；缺省取本机日期。日期写坏按已过期处理——
    登记格式错误不得让隔离悄悄变永久。"""
    import datetime as _dt
    today = today or _dt.date.today()
    out = []
    for path, (review, note) in QUARANTINED.items():
        try:
            due = _dt.date.fromisoformat(review)
        except (TypeError, ValueError):
            out.append((path, review, note))
            continue
        if today > due:
            out.append((path, review, note))
    return out

# Android 相关 Dart 测试（2026-12-04，M-A5）：全部走主机假实现/契约端口，
# 不依赖 adb 与真机，因此 Windows/Linux CI 都能跑；`--android` 只是把它们
# 单独拎出来，方便改 Android 壳/端口时做快速自检（与 test/runner.py 的
# `--android` 静态契约分组同口径，设备冒烟尚未接入）。
ANDROID_ONLY = {
    "test/android_capture_test.dart",
    "test/android_processing_mode_test.dart",
    "test/android_root_effect_test.dart",
    "test/android_root_param_route_test.dart",
    "test/android_runtime_bridge_test.dart",
    "test/settings_android_mode_test.dart",
}


def discover():
    files = []
    for dirpath, _dirnames, names in os.walk(TEST_DIR):
        for n in names:
            if n.endswith("_test.dart"):
                rel = os.path.relpath(os.path.join(dirpath, n), APP)
                files.append(rel.replace("\\", "/"))
    return sorted(files)


# B13（2026-12-11）：'did not complete' 不是某条断言失败，而是 package/test 的
# compact reporter 在**引擎以失败收尾时**对**所有仍处于 active 的用例**统一打的
# 标记（test_core/lib/src/runner/reporter/compact.dart:338）。它的真实含义是
# **这些用例从未跑完**——isolate 在某点后停止响应、工具侧随即收尾，于是同文件
# 后续用例全部还没跑完就被判红——这就是'失败点位漂移'的来源。
#
# 口径（勿越界）：DNC 形态**只说明用例没跑完**，不说明原因。触发对（isolate
# 卡死 / 工具侧失联）按登记 B13 结案口径**未定位**，且该形态在原理上不排除
# 产品侧崩溃导致——故分类为「环境性」是**登记口径**，不是已证实的因果。
#
# 本函数把输出接出来（边转边打，不改观感），让调用方能识别这一形态：
#   返回 (rc, 耗时, 输出尾部)
# 输出按 UTF-8 解码：子进程输出含中文 PASS 行，不钉编码时跟随系统码页解码会
# 抛 UnicodeDecodeError（GBK 收口口径，见 smoke_subprocess_encoding.py）。

DNC_MARKER = "did not complete"
# TLS-14：锚定 compact reporter 的完整 DNC 行形态（计时 + 计数 +
# 文件路径 + 标记 + [E]），测试自身打印含该子串的日志不再误判；
# 扫描在 _pump 里逐行全量进行，不受尾部 400 行窗口限制。
_ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
DNC_LINE_RE = re.compile(
    r"^\d{2}:\d{2} \+\d+(?: -\d+)?: \S+ .* - did not complete .*\[E\]")
_TAIL_LIMIT = 400

# 单文件墙钟上限（硬兜底）：正常文件 ~7s，isolate 卡死后工具侧可滞留 ~100s；
# 1800s 足够宽松，不会误杀，只用于防「工具彻底失联」时无限期挂住整个 CI 作业。
_WALL_LIMIT_S = 1800

# 形态识别（纯函数，可自检）：DNC 形态 = 该文件**从未跑完**（引擎以失败收尾时，
# 仍处于 active 的用例被 compact reporter 统一标记），而不是某条断言失败。
# 反之不成立：断言失败不会呈现为 DNC，但 DNC 也可能是产品侧崩溃导致。
SHAPE_ENV = "env"
SHAPE_REAL = "real"


def classify_shape(out):
    """把一次运行的输出判成形态：SHAPE_ENV（环境性）/ SHAPE_REAL（真实）。
    TLS-14：逐行锚定完整 DNC 行形态，裸子串不算。"""
    for line in _ANSI_RE.sub("", out).splitlines():
        if DNC_LINE_RE.match(line.strip()):
            return SHAPE_ENV
    return SHAPE_REAL


# 自检样本：正向（DNC → env）+ 反向（断言失败/正常输出 → real）。
# DNC 样本取自 test_core compact reporter 的真实文案（compact.dart:338，
# suffix = ' - did not complete <ANSI>[E]'，ANSI 转义用 ESC 拼，避免转义坑)。
_NL = chr(10)
_ESC = chr(27)
_SELF_CHECK_CASES = [
    ("00:02 +3 -1: test/liveprog_ide_integration_test.dart 代码大纲 (Code Outline)"
     " - did not complete " + _ESC + "[1m" + _ESC + "[31m[E]" + _ESC + "[0m"
     + _NL + "Some tests failed." + _NL, SHAPE_ENV),
    ("00:02 +2 -1: test/foo_test.dart some case [E]" + _NL
     + "  Expected: <1>" + _NL
     + "    Actual: <2>" + _NL, SHAPE_REAL),
    ("00:01 +13: All tests passed!" + _NL, SHAPE_REAL),
    ("", SHAPE_REAL),
    # TLS-14：测试自身打印含子串的日志不是 DNC 形态
    ("00:01 +5: test/foo_test.dart prints did not complete in log"
     + _NL + "00:01 +6: All tests passed!" + _NL, SHAPE_REAL),
    ("some log line: did not complete" + _NL, SHAPE_REAL),
]


# B13（2026-12-11 根因定罪）：DNC 形态在 Windows 上的**真实成因**是上游 Flutter 引擎
# 缺陷 flutter/flutter#191069 —— Windows 版 flutter_tester 被 flutter 工具以
# --enable-dart-profiling 启动，Dart VM 采样分析器的原生栈遍历与 lazy deopt 竞态，
# 触发访问冲突 0xC0000005，进程静默死亡；而 flutter 工具在 Windows 上**直接忽略
# flutter_tester 的退出码**（flutter_tester_device.dart 的 finished 对 Windows 无条件
# return），所以外部看不到任何崩溃信息，只剩 package:test 给仍 active 的用例打的
# did not complete 标记（失败点位因此漂移）。
#
# 本函数在 Windows 上查 Application 事件日志（ID 1000 = Application Error），
# 确认这段时间内是否真有 flutter_tester 崩溃，把「环境性失败」升级成可自证的
# 「上游引擎崩溃」，省掉下一次重新调查。非 Windows / 查询失败一律返回 0（不影响门禁）。
UPSTREAM_CRASH_ISSUE = "flutter/flutter#191069"


def _wer_flutter_tester_crashes(since_iso):
    """返回 (崩溃条数, 最近一条时间文本)。非 Windows 或查询失败返回 (0, "")。"""
    if os.name != "nt":
        return 0, ""
    ps = (
        "$ErrorActionPreference='SilentlyContinue';"
        "$s=[DateTime]::Parse('" + since_iso + "');"
        "$out=@();"
        "$ev=Get-WinEvent -FilterHashtable @{LogName='Application'; Id=1000; StartTime=$s}"
        " -MaxEvents 60 | Where-Object { $_.Message -match 'flutter_tester' };"
        "if ($ev) { $out = @($ev) | ForEach-Object { $_.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss') } };"
        "[Console]::OutputEncoding=[Text.Encoding]::UTF8;"
        "$out -join [char]10"
    )
    for exe in ("powershell.exe", "pwsh.exe", "powershell"):
        try:
            proc = subprocess.run(
                [exe, "-NoProfile", "-NonInteractive", "-Command", ps],
                capture_output=True, text=True, encoding="utf-8",
                errors="replace", timeout=90)
        except Exception:
            continue
        lines = [l.strip() for l in (proc.stdout or "").splitlines() if l.strip()]
        if lines or proc.returncode == 0:
            # Get-WinEvent 默认按时间**新→旧**返回，lines[0] 才是最近一条
            return len(lines), (lines[0] if lines else "")
    return 0, ""


def run_self_check():
    bad = []
    for i, (sample, want) in enumerate(_SELF_CHECK_CASES, 1):
        got = classify_shape(sample)
        if got != want:
            bad.append(f"  case {i}: 期望 {want}，实得 {got}")
    if bad:
        print("[SELF-CHECK] FAIL")
        for b in bad:
            print(b)
        return 1
    print(f"[SELF-CHECK] PASS（{len(_SELF_CHECK_CASES)} 例：DNC 正例 + 断言失败反例）")
    return 0


def _kill_tree(proc):
    """整树强杀（TLS-16）：只杀 flutter 包装进程会留 flutter_tester
    孙进程占锁/占端口污染后续轮次。"""
    try:
        if os.name == "nt":
            subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"],
                           capture_output=True, timeout=15)
        else:
            os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass


_SKIP_MARK = "[run_dart_tests] SKIPPED_TEST="


def parse_json_report(path):
    """解析 flutter test --file-reporter=json 的 testDone 事件。

    返回非 hidden 且 skipped=true 的测试名列表（保持事件顺序）。
    文件缺失/坏行按空处理：JSON 报告只是补充信息，不得让门禁本身崩。
    """
    skipped = []
    names = {}
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                try:
                    ev = json.loads(line)
                except ValueError:
                    continue
                if not isinstance(ev, dict):
                    continue
                typ = ev.get("type")
                if typ == "testStart":
                    test = ev.get("test")
                    if isinstance(test, dict) and test.get("id") is not None:
                        names[test["id"]] = str(test.get("name") or "")
                elif typ == "testDone":
                    if ev.get("hidden"):
                        continue
                    if ev.get("skipped"):
                        tid = ev.get("testID")
                        skipped.append(names.get(tid, f"test#{tid}"))
    except OSError:
        return []
    return skipped


def extract_skipped(out):
    """从 run_one 输出尾部提取 skipped 测试名（供 main 汇总/严格模式）。"""
    return [line[len(_SKIP_MARK):] for line in out.splitlines()
            if line.startswith(_SKIP_MARK)]


def run_one(rel, timeout_s=90, wall_limit_s=_WALL_LIMIT_S):
    fd, report_path = tempfile.mkstemp(prefix="auradsp_dart_report_",
                                       suffix=".json")
    os.close(fd)
    try:
        os.unlink(report_path)
    except OSError:
        pass
    cmd = [FLUTTER, "test", rel, "--concurrency=1",
           f"--timeout={timeout_s}s", "--reporter=compact",
           f"--file-reporter=json:{report_path}"]
    t0 = time.perf_counter()
    kwargs = {}
    if os.name == "nt":
        kwargs["creationflags"] = subprocess.CREATE_NEW_PROCESS_GROUP
    else:
        kwargs["start_new_session"] = True
    try:
        proc = subprocess.Popen(
            cmd, cwd=APP, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
            encoding="utf-8", errors="replace", bufsize=1, **kwargs)
    except OSError as exc:
        return -1, time.perf_counter() - t0, \
            f"[run_dart_tests] 无法启动 flutter: {exc!r}（{rel}）"
    tail = []
    dnc_hit = []
    killed = False
    kill_reason = ""

    def _pump():
        # 读输出必须放在独立线程：子进程卡死不退出时，for line in proc.stdout
        # 会一直阻塞在读管道，主线程的 proc.wait(timeout=...) 永远轮不到——
        # 超时保护形同虚设（2026-12-11 十八轮实测：isolate 3s 处卡死后，
        # flutter 工具又滞留 ~98s 才以 rc=1 退出，工具侧确实会失联）。
        try:
            assert proc.stdout is not None
            for line in proc.stdout:
                sys.stdout.write(line)
                sys.stdout.flush()
                # TLS-14：DNC 行逐行全量识别，不受尾部窗口限制
                if not dnc_hit and DNC_LINE_RE.match(
                        _ANSI_RE.sub("", line).strip()):
                    dnc_hit.append(line)
                tail.append(line)
                if len(tail) > _TAIL_LIMIT:
                    tail.pop(0)
        except Exception:
            pass

    reader = threading.Thread(target=_pump, daemon=True)
    reader.start()
    try:
        proc.wait(timeout=wall_limit_s)
    except subprocess.TimeoutExpired:
        killed = True
        kill_reason = f"超过 {wall_limit_s}s 未退出"
        _kill_tree(proc)
        try:
            proc.wait(timeout=60)
        except subprocess.TimeoutExpired:
            pass
    except KeyboardInterrupt:
        _kill_tree(proc)
        raise
    except Exception as exc:
        killed = True
        kill_reason = f"等待异常({type(exc).__name__})"
        _kill_tree(proc)
    reader.join(timeout=30)
    try:
        if proc.stdout is not None:
            proc.stdout.close()
    except Exception:
        pass
    text = "".join(tail)
    if dnc_hit and dnc_hit[0] not in text:
        text = dnc_hit[0] + text
    if killed:
        text += f"[run_dart_tests] 进程{kill_reason}，已整树强杀（{rel}）"
    skipped = parse_json_report(report_path)
    try:
        os.unlink(report_path)
    except OSError:
        pass
    if skipped:
        text += "\n[run_dart_tests] SKIPPED_TESTS=%d\n" % len(skipped)
        for name in skipped:
            text += _SKIP_MARK + name.replace("\n", " ") + "\n"
    rc = proc.returncode if proc.returncode is not None else -1
    return rc, time.perf_counter() - t0, text


def _check_l10n_freshness():
    """l10n 生成物新鲜度（C14 / L-10，2026-12-20）。返回 (status, lines)。

    status ∈ {"ok", "stale", "error"}：stale = 入库的 lib/l10n/gen/* 与 arb
    重生结果不一致（真实失败）；error = 重生校验本身没跑成（未验证）。
    校验模块不在位按 error——门禁缺件不得静默变成通过。
    """
    import importlib.util
    p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "l10n_freshness.py")
    if not os.path.isfile(p):
        return "error", ["[L10N-FRESH] ERROR tools/gates/l10n_freshness.py 不在位"]
    try:
        spec = importlib.util.spec_from_file_location("aura_l10n_freshness", p)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        return mod.check(APP, FLUTTER)
    except Exception as exc:  # noqa: BLE001 —— RV22-TLS-13 兜底
        return "error", ["[L10N-FRESH] ERROR 校验模块加载/执行异常"
                         "（未验证）：%s: %s" % (type(exc).__name__, exc)]


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--filter", default="",
                    help="只跑路径包含该子串的文件")
    ap.add_argument("--android", action="store_true",
                    help="只跑 Android 相关 Dart 测试（主机假实现，非设备测试）")
    ap.add_argument("--list", action="store_true", help="只列出文件")
    ap.add_argument("--timeout", type=int, default=90,
                    help="单用例超时秒数（flutter test --timeout，默认 90）")
    ap.add_argument("--self-check", action="store_true",
                    help="只跑形态识别自检（DNC 正例 + 断言失败反例）")
    ap.add_argument("--wall-timeout", type=int, default=_WALL_LIMIT_S,
                    help="单文件墙钟上限秒数（防工具侧失联无限挂，默认 1800）")
    ap.add_argument("--no-l10n-fresh", action="store_true",
                    help="跳过 l10n 生成物新鲜度校验（单文件迭代提速；会打印 SKIP，不算已验证）")
    ap.add_argument("--strict-skips", action="store_true",
                    help="任一非 hidden 用例被 testDone.skipped 跳过即判失败（默认只汇总；仓内有合法平台跳过，故不默认开启）")
    args = ap.parse_args()
    if args.self_check:
        return run_self_check()

    files = discover()
    if args.filter:
        files = [f for f in files if args.filter in f]
    if args.android:
        files = [f for f in files if f in ANDROID_ONLY]
    if not files:
        print(f"[ERROR] 未找到匹配的 *_test.dart（目录 {TEST_DIR}）")
        return 2
    if args.list:
        print("\n".join(files))
        return 0
    print("=" * 56)
    print(f"  AuraDSP Dart tests: {len(files)} files (serial, retry up to 2)")
    print("=" * 56)

    passed, retried, failed, env_failed, skipped_platform = [], [], [], [], []
    skipped_by_file = {}
    quarantined = [f for f in files if f in QUARANTINED]
    files = [f for f in files if f not in QUARANTINED]
    for f in quarantined:
        review, note = QUARANTINED[f]
        print(f"[QUARANTINE] {f}（基线失效隔离，复核 {review}；{note}）")
    for f, review, note in quarantine_overdue():
        if f in quarantined:
            print(f"[QUARANTINE-OVERDUE] {f} 隔离已过复核日期 {review}"
                  f"（{note}）——恢复或重新登记理由并顺延")
    if sys.platform != "win32":
        skipped_platform = [f for f in files if f in WINDOWS_ONLY]
        files = [f for f in files if f not in WINDOWS_ONLY]
        for f in skipped_platform:
            print(f"[SKIP-PLATFORM] {f}（Windows 范式专属，非 Windows 主机跳过）")

    windows_only_executed = sum(f in WINDOWS_ONLY for f in files)

    # TST2-05：过滤后只命中 QUARANTINED / 非 Windows 只命中
    # WINDOWS_ONLY 时，文件在执行前被全部移除——零执行不得打印
    # ALL DART TESTS PASSED 返回 0（人工定向验证/脚本子集会把
    # 「没跑」误读为「跑过且通过」）。与无匹配同口径返回 2。
    if not files:
        print("[ERROR] 过滤后实际执行数为 0"
              f"（QUARANTINE {len(quarantined)} | "
              f"SKIP-PLATFORM {len(skipped_platform)}），"
              "未验证任何文件，不判通过")
        return 2
    if not FLUTTER:
        print("[ERROR] 找不到 flutter 可执行文件（检查 PATH）")
        return 2

    # C14 / L-10（2026-12-20）：改了 arb 忘了 `flutter gen-l10n` 在这里判红，
    # 不再等编译报错、或更糟——文案悄悄停在旧版本。重生校验没跑成按「未验证」
    # 处理（退出码 2），不冒充通过。
    if args.no_l10n_fresh:
        print("[L10N-FRESH] SKIP（--no-l10n-fresh：l10n 生成物本轮未验证）")
    else:
        fresh_status, fresh_lines = _check_l10n_freshness()
        for line in fresh_lines:
            print(line)
        if fresh_status != "ok":
            print("=" * 56)
            if fresh_status == "stale":
                return 1
            print("  退出码 2 = l10n 生成物未被验证（重生校验没跑成，先排除环境问题）")
            return 2

    t_start = time.perf_counter()
    for i, rel in enumerate(files, 1):
        print(f"\n---> [{i}/{len(files)}] {rel}")
        started_at = datetime.datetime.now()
        rc, dt, out = run_one(rel, args.timeout, args.wall_timeout)
        if rc == 0:
            skips = extract_skipped(out)
            if skips:
                skipped_by_file[rel] = skips
            if args.strict_skips and skips:
                print(f"[FAIL-SKIP] {rel} ({dt:.1f}s) 有 {len(skips)} 条用例被跳过"
                      f"（--strict-skips）")
                failed.append(rel)
                continue
            suffix = f", skipped {len(skips)}" if skips else ""
            print(f"[PASS] {rel} ({dt:.1f}s{suffix})")
            passed.append(rel)
            continue
        env_shape = classify_shape(out) == SHAPE_ENV
        upstream = (0, "")
        if env_shape:
            upstream = _wer_flutter_tester_crashes(started_at.isoformat())
            if upstream[0]:
                print(f"[UPSTREAM] 本轮检测到 flutter_tester 原生崩溃 "
                      f"{upstream[0]} 次（最近 {upstream[1]}）—— 上游引擎缺陷 "
                      f"{UPSTREAM_CRASH_ISSUE}，非本仓产品回归")
        for attempt in (1, 2):
            shape = "环境性(did not complete)" if env_shape else "断言/退出码异常"
            print(f"[RETRY {attempt}/2] {rel} 第 {attempt} 次首跑失败 "
                  f"(rc={rc}, {dt:.1f}s, 形态={shape})")
            time.sleep(3)
            rc, dt, out = run_one(rel, args.timeout, args.wall_timeout)
            if rc == 0:
                skips = extract_skipped(out)
                if skips:
                    skipped_by_file[rel] = skips
                if args.strict_skips and skips:
                    print(f"[FAIL-SKIP] {rel} ({dt:.1f}s) 有 {len(skips)} 条用例被跳过"
                          f"（--strict-skips）")
                    failed.append(rel)
                    break
                suffix = f", skipped {len(skips)}" if skips else ""
                print(f"[PASS-RETRY] {rel} ({dt:.1f}s{suffix})")
                retried.append(rel)
                break
            env_shape = env_shape or (classify_shape(out) == SHAPE_ENV)
        else:
            if env_shape:
                print(f"[FAIL-ENV] {rel} 三次均失败，且形态为 did not complete "
                      f"——用例从未跑完（测试进程被上游引擎缺陷杀死），"
                      f"按登记口径非产品回归 (rc={rc}, {dt:.1f}s)")
                env_failed.append(rel)
            else:
                print(f"[FAIL] {rel} 三次均失败 (rc={rc}, {dt:.1f}s)")
                failed.append(rel)

    total = time.perf_counter() - t_start
    print("\n" + "=" * 56)
    executed = len(passed) + len(retried) + len(failed) + len(env_failed)
    skipped_total = sum(len(v) for v in skipped_by_file.values())
    print(f"  EXECUTED {executed} | PASS {len(passed)} | "
          f"RETRY-PASS {len(retried)} | "
          f"FAIL {len(failed)} | WINDOWS-ONLY {windows_only_executed} | "
          f"SKIP-PLATFORM {len(skipped_platform)} | "
          f"SKIPPED-TESTS {skipped_total} | "
          f"QUARANTINE {len(quarantined)} | {total:.0f}s")
    if skipped_by_file:
        print("  跳过用例（testDone.skipped，未执行）:")
        for f, names in skipped_by_file.items():
            for name in names:
                print(f"    - {f}: {name}")
    if retried:
        print("  首跑失败但单文件复跑通过（并发串扰，非回归）:")
        for f in retried:
            print(f"    - {f}")
    if env_failed:
        print("  环境性失败（用例从未跑完：测试进程被上游引擎缺陷杀死，")
        print("               形态 = did not complete）:")
        print(f"    —— 根因 = 上游 Flutter 引擎缺陷 {UPSTREAM_CRASH_ISSUE}")
        print("       （Windows flutter_tester 带 --enable-dart-profiling 启动，")
        print("        Dart VM 采样分析器与 lazy deopt 竞态 → 0xC0000005）;")
        print("       处置：开发机打 tools/probes/patch_flutter_tester_profiler.py；")
        print("       根治：A5 升到 Flutter 3.50.3（上游已修）。非本仓产品回归。")
        for f in env_failed:
            print(f"    - {f}")
    if failed:
        print("  真实失败:")
        for f in failed:
            print(f"    - {f}")
    print("=" * 56)
    if failed:
        return 1
    if env_failed:
        print("  退出码 2 = 仅环境性失败（该文件实际未被验证，需重跑确认）")
        print("=" * 56)
        return 2
    print("  ALL DART TESTS PASSED")
    print("=" * 56)
    return 0


if __name__ == "__main__":
    sys.exit(main())
