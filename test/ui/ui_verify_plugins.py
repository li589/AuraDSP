"""ui_verify_plugins.py — 自动化验证方向 3（M1 第三方插件宿主最小版 VST3/CLAP 64位）

基于统一 UI 测试基建 AuraAppSession 运行。

判定口径（TST1-05）：缓存/会话文件缺失或内容不成立、截图失败、
关键点击前后画面无差分，一律记 failure 并以非零退出；不再恒 return 0。
本机未装任何插件时扫描缓存应为空表——此时「挂载列表中插件」无从
成立，记 failure 并在输出中明示（而非伪装 PASS）；装有插件的
验证机上则要求会话落盘带 pluginPath。
"""

import json
import os
import sys
import time

from ui_test_kit import AuraAppSession

FAILURES = []


def check(cond, msg):
    print(("[PASS] " if cond else "[FAIL] ") + msg)
    if not cond:
        FAILURES.append(msg)
    return cond


def diff_pixels(img_a, img_b):
    """两截图的显著差异像素数；任一为 None 返回 None（截图失败）。"""
    if img_a is None or img_b is None:
        return None
    if img_a.size != img_b.size:
        return -1
    a = img_a.convert("L").tobytes()
    b = img_b.convert("L").tobytes()
    return sum(1 for x, y in zip(a, b) if abs(x - y) > 15)


def capture_checked(app, path, label):
    try:
        img = app.capture(path)
    except Exception as e:  # 截图失败必须进 failures，不能继续假绿
        check(False, "%s 截图失败: %s" % (label, e))
        return None
    check(os.path.isfile(path) and os.path.getsize(path) > 0,
          "%s 截图落盘非空: %s" % (label, path))
    return img


def check_differ(img_a, img_b, label, min_diff=200):
    d = diff_pixels(img_a, img_b)
    check(d is not None and d >= min_diff,
          "%s 画面差分 %s >= %d（控件确有响应）" % (label, d, min_diff))


def main():
    appdata = os.environ.get("APPDATA", "")
    if not appdata:
        check(False, "APPDATA 未设置，无法定位插件缓存/会话文件")
        return 1
    out_dir = os.path.abspath("docs/ui-redesign")
    plugin_cache = os.path.join(appdata, "AuraDSP", "plugins", "plugin_cache.json")
    session_file = os.path.join(appdata, "AuraDSP", "session_state.json")
    cached_count = None

    with AuraAppSession(width=1400, height=900, title="Plugin Center UI Verify") as app:
        # 1. 语义化导航到“插件中心”
        print("[*] Navigating to Plugins Center...")
        app.navigate_to("plugins")
        time.sleep(1.0)
        img1 = capture_checked(
            app, os.path.join(out_dir, "plugin_m1_01_overview.png"), "插件中心")

        # 2. 点击“扫描系统插件”按钮
        print("[*] Scanning system plugins...")
        app.click(1220, 142)
        app.click(680, 142)
        time.sleep(2.0)

        # 验证插件缓存文件：扫描后必须落盘且为合法 JSON 容器
        if check(os.path.isfile(plugin_cache),
                 "插件缓存文件存在: %s" % plugin_cache):
            try:
                with open(plugin_cache, "r", encoding="utf-8") as f:
                    cached = json.load(f)
                check(isinstance(cached, (list, dict)),
                      "插件缓存为 JSON 容器（%s）" % type(cached).__name__)
                cached_count = len(cached)
                print("[*] Cached plugins: %d" % cached_count)
            except (OSError, ValueError) as e:
                check(False, "插件缓存可解析: %s" % e)

        img2 = capture_checked(
            app, os.path.join(out_dir, "plugin_m1_02_scanned_library.png"),
            "扫描后列表")

        # 3. 挂载列表中插件（无插件时无从挂载，如实记 failure）
        print("[*] Loading plugin in the library list...")
        check(bool(cached_count),
              "扫描到至少一个插件可供挂载（cached=%s）" % cached_count)
        app.click(1310, 285)
        time.sleep(1.5)
        img3 = capture_checked(
            app, os.path.join(out_dir, "plugin_m1_03_active_hero.png"),
            "挂载后")
        check_differ(img2, img3, "挂载点击前后")

        # 4. 切换旁路开关
        print("[*] Toggling plugin bypass...")
        app.click(1200, 68)
        time.sleep(0.8)
        img4 = capture_checked(
            app, os.path.join(out_dir, "plugin_m1_04_bypass_toggled.png"),
            "旁路切换后")
        check_differ(img3, img4, "旁路切换前后", min_diff=50)

        # 5. 导航至“处理链”页面验证联动
        print("[*] Navigating to Chain Page...")
        app.navigate_to("chain")
        time.sleep(1.0)
        img5 = capture_checked(
            app, os.path.join(out_dir, "plugin_m1_05_chain_slot.png"),
            "处理链页")
        check_differ(img1, img5, "插件中心 vs 处理链页")

    # 退出上下文管理器后，验证会话记忆落盘
    if check(os.path.isfile(session_file),
             "会话文件存在: %s" % session_file):
        try:
            with open(session_file, "r", encoding="utf-8") as f:
                sess = json.load(f)
            check(isinstance(sess, dict), "会话文件为 JSON 对象")
            if cached_count:
                check(bool(sess.get("pluginPath")),
                      "会话落盘带 pluginPath（got %r）"
                      % sess.get("pluginPath"))
                check("pluginBypass" in sess,
                      "会话落盘带 pluginBypass（got %r）"
                      % sess.get("pluginBypass"))
        except (OSError, ValueError) as e:
            check(False, "会话文件可解析: %s" % e)

    print("\n=======================================================")
    if FAILURES:
        print("  Direction 3 UI Verification FAILED (%d): %s"
              % (len(FAILURES), FAILURES))
        print("=======================================================\n")
        return 1
    print("  Direction 3 UI Verification COMPLETE (all checks passed)")
    print("=======================================================\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
