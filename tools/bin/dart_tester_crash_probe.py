#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""dart_tester_crash_probe.py — 量测「flutter_tester 原生崩溃」在某组测试上的发生率。

## 用途

B13（LiveProg 整文件连跑偶发 did not complete）的根因是上游 Flutter 引擎缺陷
flutter/flutter#191069：Windows 版 flutter_tester 被 flutter 工具以
--enable-dart-profiling 启动，Dart VM 采样分析器与 lazy deopt 竞态 → 0xC0000005
→ 进程静默死亡 → package:test 把仍 active 的用例统一判 did not complete。

该缺陷**随机发作**，单次跑批不能定论，只能用「重复 N 轮 × 统计发生率」来比较
两个条件（打补丁前 / 打补丁后、不同 SDK 版本）。本工具就是这个量测器。

## 用法

    # 量测真实测试文件的崩溃率（路径相对 app/auradsp_app）
    python tools/bin/dart_tester_crash_probe.py --reps 20 test/liveprog_ide_integration_test.dart

    # 量测最小合成件（自动生成到 .tmp/）：AppModel+平凡 Text vs 不建 AppModel
    python tools/bin/dart_tester_crash_probe.py --synthetic --reps 20

    # 指定 SDK（默认取 PATH 上的 flutter）
    python tools/bin/dart_tester_crash_probe.py --sdk <path-to-flutter.bat> --reps 20

## 判定口径

- 「崩溃」= 本轮输出里出现 did not complete 标记（= 测试进程提前死，剩余用例没跑完）。
- 归因：命中崩溃时自动查 Windows 事件日志（Application / ID 1000）确认
  flutter_tester 是否有原生崩溃；命中则标注为上游引擎缺陷 #191069。
- 统计显著性：真实发生率 p 时，N 轮全不崩的概率 = (1-p)^N。p=30% 时 N=20
  → 0.08%；两个 30% 的文件合计 N=40 → 6e-7。所以「20 轮零崩溃」是有力的反证，
  「一轮没崩」则什么都不能说明。
"""
import argparse
import datetime
import os
import re
import subprocess
import sys
import time

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
APP = os.path.join(REPO, "app", "auradsp_app")
TMP = os.path.join(REPO, ".tmp")
DNC_MARKER = "did not complete"
_PROG = re.compile(r"^(\d\d:\d\d) \+(\d+)(?: -(\d+))?: (.*)$")

SYNTH_MODEL_ONLY = """
// 生成件：AppModel(testing:true) + 平凡 widget（B13 最小合成件 A）
import 'package:auradsp_app/core/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (int i = 0; i < 8; i++) {
    testWidgets('model only case $i', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final model = AppModel(testing: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Center(child: Text('hi')))),
      );
      await tester.pumpAndSettle();
    });
  }
}
"""

SYNTH_PLAIN = """
// 生成件：同样设 physicalSize 但**不建 AppModel**（B13 最小合成件 B，对照组）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (int i = 0; i < 8; i++) {
    testWidgets('plain case $i', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Center(child: Text('hi')))),
      );
      await tester.pumpAndSettle();
    });
  }
}
"""


def wer_flutter_tester_crashes(since_iso):
    """查 Windows 事件日志确认 flutter_tester 原生崩溃（TLS-59：
    本文件内实现，不再 import run_dart_tests 私有函数靠副作用；
    归因窗口为本轮开始时刻之后，并行跑的其它 flutter test 事件
    可能混入，计数仅作佐证不作定罪）。"""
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
        lines = [l.strip() for l in (proc.stdout or "").splitlines()
                 if l.strip()]
        if lines or proc.returncode == 0:
            return len(lines), (lines[0] if lines else "")
    return 0, ""


def run_one(flutter, rel, timeout=600):
    """返回 (rc, dt, dnc, site, valid)。valid=False 表示本轮没有
    「确有测试执行」的证据（路径错/加载失败/编译错误），不得计为
    未崩溃（TLS-58 假阴性）。"""
    cmd = [flutter, "test", rel, "--concurrency=1", "--reporter=compact"]
    t0 = time.perf_counter()
    try:
        proc = subprocess.run(cmd, cwd=APP, capture_output=True, text=True,
                              encoding="utf-8", errors="replace",
                              timeout=timeout)
        rc, out = proc.returncode, (proc.stdout or "") + (proc.stderr or "")
    except subprocess.TimeoutExpired as exc:
        # TLS-58：保留 partial output，超时前已出现的 DNC 不抹掉
        rc = -999
        out = ((exc.stdout or b"").decode("utf-8", "replace")
               if isinstance(exc.stdout, bytes) else (exc.stdout or ""))
        out += ((exc.stderr or b"").decode("utf-8", "replace")
                if isinstance(exc.stderr, bytes) else (exc.stderr or ""))
    except FileNotFoundError:
        return -127, time.perf_counter() - t0, False, None, False
    dt = time.perf_counter() - t0
    site = None
    ran_evidence = False
    for raw in out.splitlines():
        line = raw.strip()
        m = _PROG.match(line)
        if m:
            ran_evidence = True
            if DNC_MARKER not in line:
                site = m.group(4)
        if "All tests passed" in line or "Some tests failed" in line:
            ran_evidence = True
    return rc, dt, (DNC_MARKER in out), site, ran_evidence


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("files", nargs="*", help="测试文件（相对 app/auradsp_app）")
    ap.add_argument("--reps", type=int, default=10, help="每个文件重复轮数")
    ap.add_argument("--sdk", help="flutter 可执行路径（默认取 PATH）")
    ap.add_argument("--synthetic", action="store_true", help="量测最小合成件 A/B")
    args = ap.parse_args()

    if args.reps < 1:
        ap.error("--reps 必须 >= 1")
    flutter = args.sdk or "flutter.bat"
    wer = wer_flutter_tester_crashes

    targets = []
    if args.synthetic:
        os.makedirs(TMP, exist_ok=True)
        a = os.path.join(TMP, "b13_probe_modelonly_test.dart")
        b = os.path.join(TMP, "b13_probe_plain_test.dart")
        with open(a, "w", encoding="utf-8") as f:
            f.write(SYNTH_MODEL_ONLY)
        with open(b, "w", encoding="utf-8") as f:
            f.write(SYNTH_PLAIN)
        targets = [("合成件A(AppModel+Text)", os.path.relpath(a, APP).replace(chr(92), "/")),
                   ("合成件B(不建AppModel)", os.path.relpath(b, APP).replace(chr(92), "/"))]
    for f in args.files:
        targets.append((f, f))
    if not targets:
        ap.error("至少给一个测试文件，或用 --synthetic")

    print(f"[PROBE] flutter={flutter}  reps={args.reps}")
    any_invalid = False
    for label, rel in targets:
        crashes, rcs, sites, upstream, invalid = 0, {}, {}, 0, 0
        for _ in range(args.reps):
            started = datetime.datetime.now()
            rc, dt, dnc, site, valid = run_one(flutter, rel)
            rcs[rc] = rcs.get(rc, 0) + 1
            if not valid:
                invalid += 1
                any_invalid = True
                continue
            if dnc:
                crashes += 1
                k = (site or "?")[:48]
                sites[k] = sites.get(k, 0) + 1
                if wer(started.isoformat())[0]:
                    upstream += 1
        head = f"=== {label}  ({rel})"
        stat = (f"    崩溃 {crashes}/{args.reps - invalid} 有效轮"
                f"（无效 {invalid} 轮）  rc分布={rcs}  "
                f"事件日志佐证 {upstream} 次")
        print(head)
        print(stat)
        for k, v in sorted(sites.items(), key=lambda x: -x[1]):
            print(f"      崩点 x{v}: {k}")
    if any_invalid:
        print("[PROBE] 存在无效轮次，量测结论不可信（rc=1）")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
