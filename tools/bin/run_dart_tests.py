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
    python tools/bin/run_dart_tests.py              # 全部 *_test.dart
    python tools/bin/run_dart_tests.py --filter lyrics
    python tools/bin/run_dart_tests.py --android    # 只跑 Android 相关文件
    python tools/bin/run_dart_tests.py --list
"""

import argparse
import os
import shutil
import subprocess
import sys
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
FLUTTER = shutil.which("flutter") or shutil.which("flutter.bat")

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
QUARANTINED = {
    # 坐标化录制回放：基线几何录于 Windows 开发机真实 App
    # （session-2026-12-07）。2026-12-09 实证：Linux 与 Windows
    # 两个 CI runner 上测得几何逐位相同、且与录制基线系统性偏移
    # （滑块行中心 +76px，开关位吻合），自入库提交 2adb3bfa 起
    # 即从未在 flutter_test 环境通过；相关卡片/滑块代码自录制
    # 前未变。基线是真机渲染几何，与测试环境渲染不等价。
    # 恢复路径：在受控环境重新录制会话并经生成器再生基线
    # （uitest 跨平台基线课题），在此之前全平台隔离。
    "test/generated/recorded_2026_12_07_test.dart",
}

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


def run_one(rel, timeout_s=90):
    cmd = [FLUTTER, "test", rel, "--concurrency=1",
           f"--timeout={timeout_s}s", "--reporter=compact"]
    t0 = time.perf_counter()
    res = subprocess.run(cmd, cwd=APP, check=False)
    return res.returncode, time.perf_counter() - t0


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--filter", default="",
                    help="只跑路径包含该子串的文件")
    ap.add_argument("--android", action="store_true",
                    help="只跑 Android 相关 Dart 测试（主机假实现，非设备测试）")
    ap.add_argument("--list", action="store_true", help="只列出文件")
    ap.add_argument("--timeout", type=int, default=90,
                    help="单用例超时秒数（flutter test --timeout，默认 90）")
    args = ap.parse_args()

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
    if not FLUTTER:
        print("[ERROR] 找不到 flutter 可执行文件（检查 PATH）")
        return 2

    print("=" * 56)
    print(f"  AuraDSP Dart tests: {len(files)} files (serial, retry up to 2)")
    print("=" * 56)

    passed, retried, failed, skipped_platform = [], [], [], []
    quarantined = [f for f in files if f in QUARANTINED]
    files = [f for f in files if f not in QUARANTINED]
    for f in quarantined:
        print(f"[QUARANTINE] {f}（基线失效隔离，见 QUARANTINED 登记注释）")
    if sys.platform != "win32":
        skipped_platform = [f for f in files if f in WINDOWS_ONLY]
        files = [f for f in files if f not in WINDOWS_ONLY]
        for f in skipped_platform:
            print(f"[SKIP-PLATFORM] {f}（Windows 范式专属，非 Windows 主机跳过）")

    windows_only_executed = sum(f in WINDOWS_ONLY for f in files)

    t_start = time.perf_counter()
    for i, rel in enumerate(files, 1):
        print(f"\n---> [{i}/{len(files)}] {rel}")
        rc, dt = run_one(rel, args.timeout)
        if rc == 0:
            print(f"[PASS] {rel} ({dt:.1f}s)")
            passed.append(rel)
            continue
        for attempt in (1, 2):
            print(f"[RETRY {attempt}/2] {rel} 第 {attempt} 次首跑失败 "
                  f"(rc={rc}, {dt:.1f}s)")
            time.sleep(3)
            rc, dt = run_one(rel, args.timeout)
            if rc == 0:
                print(f"[PASS-RETRY] {rel} ({dt:.1f}s)")
                retried.append(rel)
                break
        else:
            print(f"[FAIL] {rel} 三次均失败 (rc={rc}, {dt:.1f}s)")
            failed.append(rel)

    total = time.perf_counter() - t_start
    print("\n" + "=" * 56)
    print(f"  PASS {len(passed)} | RETRY-PASS {len(retried)} | "
          f"FAIL {len(failed)} | WINDOWS-ONLY {windows_only_executed} | "
          f"SKIP-PLATFORM {len(skipped_platform)} | "
          f"QUARANTINE {len(quarantined)} | {total:.0f}s")
    if retried:
        print("  首跑失败但单文件复跑通过（并发串扰，非回归）:")
        for f in retried:
            print(f"    - {f}")
    if failed:
        print("  真实失败:")
        for f in failed:
            print(f"    - {f}")
        print("=" * 56)
        return 1
    print("  ALL DART TESTS PASSED")
    print("=" * 56)
    return 0


if __name__ == "__main__":
    sys.exit(main())
