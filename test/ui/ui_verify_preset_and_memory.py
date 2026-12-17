"""
ui_verify_preset_and_memory.py
自动化验证方向 4：外置参数配置、预设系统 v2 与持久化记忆

2026-12-17 测试门禁复审 finding-2/3 重写：
  * 不再读真实 %APPDATA%、不再自建 Popen/FindWindow、不再 taskkill /IM：
    整个用例走 `AuraAppSession`（会话级隔离数据根 + 独立实例标题/互斥量 +
    Job/PID 所有权），退出后只用 `app.snapshot_state()` 读**本次运行产物**；
  * config/session 缺失或不可解析一律判红（不再 `if exists` 放行）；
  * 预置 profile 里 closeToTray=false，关窗即退出，避免「隐藏到托盘后强杀」
    把退出落盘验证变成假象。

验证清单：
1. 隔离 profile 的 config.json：启动后由 App 落盘（含 paths.pluginScanDirs）；
2. presets/factory/ 出厂预设目录存在、至少一份且每份可解析；
3. 效果页 → 设置页导航确有画面响应；
4. 退出后 session_state.json 落盘且可解析；
5. App 进程优雅退出（exit code 0，未被终止）。
"""

import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ui_test_kit import AuraAppSession  # noqa: E402

FAILURES = []


def check(cond, msg):
    print(("[PASS] " if cond else "[FAIL] ") + msg)
    if not cond:
        FAILURES.append(msg)
    return cond


def diff_pixels(img_a, img_b):
    if img_a is None or img_b is None:
        return None
    if img_a.size != img_b.size:
        return -1
    a = img_a.convert("L").tobytes()
    b = img_b.convert("L").tobytes()
    return sum(1 for x, y in zip(a, b) if abs(x - y) > 15)


def capture_checked(app, path, label):
    """截图并校验落盘非空；失败记 failure 并返回 None。"""
    try:
        img = app.capture(path)
    except Exception as e:  # noqa: BLE001
        check(False, "%s 截图失败: %s" % (label, e))
        return None
    check(os.path.isfile(path) and os.path.getsize(path) > 0,
          "%s 截图落盘非空: %s" % (label, path))
    return img


def main():
    print("=" * 60)
    print("  Direction 4: Preset v2 & Memory Verification (isolated)")
    print("=" * 60)

    out_dir = os.path.abspath(os.path.join("docs", "ui-redesign"))
    os.makedirs(out_dir, exist_ok=True)

    with AuraAppSession(width=1400, height=900,
                        title="Preset v2 & Memory Verify") as app:
        print(f"[*] 隔离数据根: {app.data_root}")

        # 截图 1：效果页全景与预设卡片
        app.navigate_to("effects", delay=0.8)
        shot1 = os.path.join(out_dir, "preset_v2_01_effects_overview.png")
        img = capture_checked(app, shot1, "效果页")

        # 截图 2：设置页（06 持久化记忆与外置配置卡片）
        app.navigate_to("settings", delay=1.0)
        shot2 = os.path.join(out_dir, "preset_v2_02_settings_memory.png")
        img2 = capture_checked(app, shot2, "设置页")
        d = diff_pixels(img, img2)
        check(d is not None and d >= 200,
              f"效果页 vs 设置页画面差分 {d} >= 200（导航确有响应）")

    # 会话已关闭；数据根保留在隔离运行根内，读取本次产物快照。
    snap = app.snapshot_state()

    # 1. config.json：由 App 启动链落盘（本用例预置的只有 version/closeToTray）
    cfg_item = snap["config.json"]
    if check(cfg_item["exists"], f"config.json 落盘: {cfg_item['path']}"):
        if check("json" in cfg_item, "config.json 可解析"):
            cfg = cfg_item["json"]
            check(isinstance(cfg, dict) and bool(cfg),
                  "config.json 为非空 JSON 对象")
            paths = cfg.get("paths", {}) if isinstance(cfg, dict) else {}
            # 启动链 ensurePluginScanDirs 会写入该字段；它是 App 真写过
            # config 的证据（区别于本用例预置的 closeToTray 基线）。
            check("pluginScanDirs" in paths or "customPluginDirs" in paths,
                  "config.json 含 App 落盘的扫描目录字段")
            print(f"[*] config.json: pluginScanDirs="
                  f"{paths.get('pluginScanDirs')}")
        else:
            check(False, "config.json 解析失败: %s"
                  % cfg_item.get("error"))

    # 2. 出厂预设：目录存在、至少一份且每份可解析
    factory_dir = os.path.join(app.appdata_dir(), "presets", "factory")
    check(os.path.isdir(factory_dir), f"出厂预设目录存在: {factory_dir}")
    if os.path.isdir(factory_dir):
        files = sorted(f for f in os.listdir(factory_dir)
                       if f.endswith(".json"))
        check(len(files) >= 1, f"出厂预设至少 1 份（got {len(files)}: {files}）")
        for name in files:
            try:
                with open(os.path.join(factory_dir, name),
                          "r", encoding="utf-8") as f:
                    preset = json.load(f)
                check(isinstance(preset, dict) and bool(preset),
                      f"出厂预设 {name} 为非空 JSON 对象")
            except (OSError, ValueError) as e:
                check(False, f"出厂预设 {name} 可解析: {e}")

    # 3. session_state.json：退出后必须落盘且可解析
    sess_item = snap["session_state.json"]
    if check(sess_item["exists"],
             f"session_state.json 退出后落盘: {sess_item['path']}"):
        if check("json" in sess_item, "session_state.json 可解析"):
            sess = sess_item["json"]
            check(isinstance(sess, dict) and bool(sess),
                  "session_state.json 为非空 JSON 对象")
            check("slots" in sess or "pluginPath" in sess,
                  "session_state.json 含插件状态记录")
            print(f"[*] session_state.json: version={sess.get('version')}, "
                  f"savedAt={sess.get('savedAt')}")
        else:
            check(False, "session_state.json 解析失败: %s"
                  % sess_item.get("error"))

    # 4. 退出质量：必须真正退出且 exit code 0（不是被终止）
    check(app.graceful,
          f"App 优雅退出（exit_code={app.exit_code}，graceful={app.graceful}）")

    print("=" * 60)
    if FAILURES:
        print(f"  PRESET V2 & MEMORY CHECKS FAILED ({len(FAILURES)}): {FAILURES}")
        print("=" * 60)
        return 1
    print("  ALL PRESET V2 & MEMORY CHECKS PASSED")
    print("=" * 60)
    return 0


if __name__ == "__main__":
    sys.exit(main())
