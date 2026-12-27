#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""patch_flutter_tester_profiler.py — 开发机本地补丁：关掉 Windows 测试器的 Dart 采样分析器。

## 为什么需要这个补丁（B13 根因，2026-12-11 定罪）

B13「LiveProg 整文件连跑偶发 did not complete」的根因**不在本仓代码**，而是 Flutter
3.47.x 的上游缺陷：

  flutter/flutter#191069
  「[Windows] Random crash 0xC0000005 in Dart VM profiler (ProfilerNativeStackWalker)
   during debug/profile runs」
  标签：c: regression / dependency: dart / platform-windows / found in release: 3.47 / r: fixed

机理链（每环都有本机取证）：
  1. flutter test 在 Windows 上启动 flutter_tester 时**硬带 --enable-dart-profiling**
     （flutter_tools/lib/src/test/flutter_tester_device.dart 与 .../test/runner.dart，
      源码行：if (debuggingOptions.enableDartProfiling) '--enable-dart-profiling',
      DebuggingOptions.enabled() 的该字段默认 true，CLI 无开关可关）。
  2. Dart VM 的采样分析器原生栈遍历（ProfilerNativeStackWalker）与 lazy deopt 竞态
     → **访问冲突 0xC0000005** → flutter_tester 进程静默死亡。
     本机证据：Windows 事件日志 Application Error (ID 1000) 里 flutter_tester.exe
     崩溃事件 106 条；进程退出码 -1073741819 = 0xC0000005。
  3. flutter 工具在 Windows 上**直接忽略 flutter_tester 的退出码**
     （flutter_tester_device.dart 的 finished 对 Windows 无条件 return）→ stderr 全空、
     无任何 Dart 异常或堆栈 → 外部完全看不出崩溃原因。
  4. 测试进程死亡 ⇒ package:test 引擎收尾时把**所有仍处于 active 的用例**统一标成
     did not complete → 这就是「失败点位漂移」的来源（崩在哪个用例纯属随机）。
  5. 本仓的 Dart 代码只是**工作量**：越重的 Dart 执行量（AppModel 构造、LiveprogPage
     整树）采样越多，撞上竞态的概率越高。实测对照组：
     preset_defaults_contract_test.dart 0/10、responsive_layout_test.dart 0/10、
     liveprog_ide_integration_test.dart 3/10、最小合成件 A（AppModel + 一个 Text）
     1/12、最小合成件 B（同样设 physicalSize 但不建 AppModel）0/12。
     ⇒ 触发对不是「某个用例对」，而是「profiler 开启 × 足够重的 Dart 负载」。

## 本补丁做什么

**只改开发机本地 SDK 源码**，把那枚 --enable-dart-profiling 参数摘掉，并让 flutter
工具重建快照。**不动仓库代码、不动 CI、不动产品行为**；可一键还原。

上游已在 3.48+ 修复（issue 标 r: fixed），所以 **A5 升到 Flutter 3.50.3 后本补丁应当
退役**（脚本会检测并提示）。

## 用法

    python tools/probes/patch_flutter_tester_profiler.py             # 打补丁（幂等）
    python tools/probes/patch_flutter_tester_profiler.py --status    # 只看状态
    python tools/probes/patch_flutter_tester_profiler.py --restore   # 还原
    python tools/probes/patch_flutter_tester_profiler.py --sdk <Flutter SDK 根目录>
    python tools/probes/patch_flutter_tester_profiler.py --no-verify # 跳过验证跑批
"""
import argparse
import os
import re
import shutil
import subprocess
import sys

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

NEEDLE = "if (debuggingOptions.enableDartProfiling) '--enable-dart-profiling',"
MARK = "AURADSP-PATCH-B13-191069"
REPLACEMENT = (
    "        // " + MARK + ": --enable-dart-profiling 已摘除 —— "
    "规避 flutter/flutter#191069（Windows Dart VM 采样分析器 0xC0000005）。"
    "A5 升到 Flutter 3.50.3 后本补丁应退役。"
)

TARGETS = [
    os.path.join("packages", "flutter_tools", "lib", "src", "test",
                 "flutter_tester_device.dart"),
    os.path.join("packages", "flutter_tools", "lib", "src", "test",
                 "runner.dart"),
]


def find_sdk(explicit=None):
    if explicit:
        return os.path.abspath(explicit)
    env = os.environ.get("FLUTTER_ROOT")
    if env and os.path.isdir(os.path.join(env, "packages", "flutter_tools")):
        return os.path.abspath(env)
    exe = shutil.which("flutter.bat") or shutil.which("flutter")
    if exe:
        root = os.path.dirname(os.path.dirname(os.path.abspath(exe)))
        if os.path.isdir(os.path.join(root, "packages", "flutter_tools")):
            return root
    return None


def sdk_version(sdk):
    try:
        out = subprocess.run([os.path.join(sdk, "bin", "flutter.bat"), "--version"],
                             capture_output=True, text=True, encoding="utf-8",
                             errors="replace", timeout=180)
        m = re.search(r"Flutter\s+([0-9]+\.[0-9]+\.[0-9]+)", out.stdout or "")
        return m.group(1) if m else "?"
    except Exception:
        return "?"


def state(sdk):
    patched, backed = 0, 0
    for rel in TARGETS:
        path = os.path.join(sdk, rel)
        if not os.path.isfile(path):
            continue
        with open(path, encoding="utf-8") as f:
            src = f.read()
        if MARK in src:
            patched += 1
        if os.path.isfile(path + ".auradsp-bak"):
            backed += 1
    return patched, backed


def force_rebuild(sdk):
    cache = os.path.join(sdk, "bin", "cache")
    removed = []
    for name in ("flutter_tools.snapshot", "flutter_tools.stamp"):
        p = os.path.join(cache, name)
        if os.path.isfile(p):
            try:
                os.remove(p)
                removed.append(name)
            except OSError as exc:
                print(f"[WARN] 无法删除 {name}: {exc}", file=sys.stderr)
    return removed


def rebuild(sdk):
    # TLS-36：查退出码，失败向上传播（旧实现返回值被忽略）
    try:
        proc = subprocess.run(
            [os.path.join(sdk, "bin", "flutter.bat"), "--version"],
            capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=900)
        if proc.returncode != 0:
            print(f"[ERROR] flutter 工具重建失败 rc={proc.returncode}: "
                  f"{(proc.stderr or proc.stdout or '')[-400:]}",
                  file=sys.stderr)
            return False
        return True
    except Exception as exc:
        print(f"[ERROR] 触发重建失败: {exc}", file=sys.stderr)
        return False


def verify(sdk):
    """实跑一个最小测试，用 --verbose 抓 tester 启动参数，确认参数已消失。"""
    repo = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    app = os.path.join(repo, "app", "auradsp_app")
    test_file = "test/preset_defaults_contract_test.dart"
    if not os.path.isfile(os.path.join(app, test_file)):
        return None, "找不到验证用测试文件 " + test_file
    cmd = [os.path.join(sdk, "bin", "flutter.bat"), "test", test_file,
           "--concurrency=1", "--reporter=compact", "--verbose"]
    try:
        proc = subprocess.run(cmd, cwd=app, capture_output=True, text=True,
                              encoding="utf-8", errors="replace", timeout=900)
    except Exception as exc:
        return None, f"验证跑批失败: {exc}"
    out = (proc.stdout or "") + (proc.stderr or "")
    # TLS-36：必须确认 tester 真启动且跑批成功——旧实现不查
    # returncode，tester 根本没起来也报「参数已消失」假绿。
    launched = ("flutter_tester" in out
                or "All tests passed" in out
                or re.search(r"\+\d+.*:.*test/", out) is not None)
    if proc.returncode != 0:
        return False, (f"验证失败：flutter test 退出码 {proc.returncode}，"
                       f"输出尾部: {out[-300:]}")
    if not launched:
        return False, "验证失败：输出中无 tester 启动痕迹，无法确认参数已摘除"
    has = "--enable-dart-profiling" in out
    return (not has), ("验证通过：tester 启动参数已无 --enable-dart-profiling"
                       if not has else "验证失败：参数仍在 tester 启动参数里")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--sdk", help="Flutter SDK 根目录（默认自动探测）")
    ap.add_argument("--status", action="store_true", help="只看状态，不改任何东西")
    ap.add_argument("--restore", action="store_true", help="还原补丁")
    ap.add_argument("--no-verify", action="store_true", help="跳过验证跑批")
    args = ap.parse_args()

    sdk = find_sdk(args.sdk)
    if not sdk:
        print("[ERROR] 找不到 Flutter SDK（用 --sdk 指定，或把 flutter 放进 PATH）",
              file=sys.stderr)
        return 2
    ver = sdk_version(sdk)
    patched, backed = state(sdk)
    print(f"[SDK ] {sdk}")
    print(f"[VER ] Flutter {ver}")
    print(f"[STAT] 已打补丁 {patched}/{len(TARGETS)} 个文件，备份 {backed} 份")

    if args.status:
        return 0

    if args.restore:
        for rel in TARGETS:
            path = os.path.join(sdk, rel)
            bak = path + ".auradsp-bak"
            if os.path.isfile(bak):
                shutil.copyfile(bak, path)
                os.remove(bak)
                print(f"[RST ] 已还原 {rel}")
        removed = force_rebuild(sdk)
        print(f"[RST ] 已删除快照 {removed}（下次 flutter 调用会自动重建）")
        if not rebuild(sdk):
            print("[RST ] 还原后重建失败", file=sys.stderr)
            return 1
        print("[RST ] 还原完成")
        return 0

    if patched == len(TARGETS):
        print("[SKIP] 补丁已存在，无需重复打")
    else:
        for rel in TARGETS:
            path = os.path.join(sdk, rel)
            if not os.path.isfile(path):
                print(f"[WARN] 目标不存在，跳过: {rel}", file=sys.stderr)
                continue
            with open(path, encoding="utf-8") as f:
                src = f.read()
            if MARK in src:
                print(f"[SKIP] {rel} 已有补丁标记")
                continue
            if NEEDLE not in src:
                print(f"[WARN] {rel} 里找不到目标参数行（上游可能已改，"
                      f"或该路径已不需要）", file=sys.stderr)
                continue
            bak = path + ".auradsp-bak"
            if not os.path.isfile(bak):
                with open(bak, "w", encoding="utf-8", newline="") as f:
                    f.write(src)
            out_lines = []
            for line in src.splitlines(keepends=True):
                if NEEDLE in line:
                    indent = line[:len(line) - len(line.lstrip())]
                    out_lines.append(indent + REPLACEMENT + chr(10))
                else:
                    out_lines.append(line)
            with open(path, "w", encoding="utf-8", newline="") as f:
                f.write("".join(out_lines))
            print(f"[PATCH] {rel}")
        # TLS-36：半打补丁即失败且保留快照/备份——旧实现只打上
        # 1/2 个文件也删快照返回 0，量测在错误前提下进行。
        patched_now, _ = state(sdk)
        if patched_now != len(TARGETS):
            print(f"[ERROR] 补丁不完整：{patched_now}/{len(TARGETS)} 个文件"
                  f"已打，快照未删、备份保留，请检查上方 WARN",
                  file=sys.stderr)
            return 1
        removed = force_rebuild(sdk)
        print(f"[PATCH] 已删除快照 {removed}，正在重建 flutter 工具……")
        if not rebuild(sdk):
            return 1

    if not args.no_verify:
        ok, msg = verify(sdk)
        print(f"[VERIFY] {msg}")
        if ok is not True:  # 验证不了同样不报成功
            return 1
    print("[DONE ] 完成。A5 升到 Flutter 3.50.3 后应退役本补丁（上游已修 #191069）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
