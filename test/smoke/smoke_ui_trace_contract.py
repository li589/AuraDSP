# -*- coding: utf-8 -*-
"""smoke_ui_trace_contract — UI 录制/生成链路的契约（2026-12-07）

本门禁锁的是**离线工具链的输入输出契约**，不是具体布局。任一条失守，
生成的 UI 测试都会静默失效（坐标全偏、或跑不起来），而这种失效不会
自己报错——它只是变得毫无意义。所以每一步的形态都必须钉住。

锁四件事：
  1. 录制端：controlHit/sessionHeader/frameSample 的字段与单位口径；
  2. 发行安全：录制器入口先判 enabled，Release 不产生数据；
  3. 采集器：归一化存在、丢坏数据、按会话切分；
  4. 生成器：只产相对坐标、带容差、产出可被 dart format 接受。
"""
import json
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DART_ROOT = os.path.join(ROOT, "app", "auradsp_app")
TRACE = os.path.join(DART_ROOT, "lib", "core", "debug", "debug_trace.dart")
PROBE = os.path.join(DART_ROOT, "test", "_ui_probe.dart")
MAIN = os.path.join(DART_ROOT, "lib", "main.dart")
COLLECT = os.path.join(ROOT, "tools", "uitest", "ui_trace_collect.py")
GEN = os.path.join(ROOT, "tools", "uitest", "ui_case_gen.py")
WINDOW_PORT = os.path.join(DART_ROOT, "lib", "platform", "port", "window.dart")
LIST_UI = os.path.join(DART_ROOT, "lib", "features", "plugins", "plugins_list.dart")
SLOT_UI = os.path.join(DART_ROOT, "lib", "features", "plugins", "plugins_slots.dart")
SHELL_UI = os.path.join(DART_ROOT, "lib", "features", "shell.dart")
CARDS_UI = os.path.join(DART_ROOT, "lib", "features", "effects", "cards_common.dart")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def main():
    trace = read(TRACE)
    probe = read(PROBE)
    main_dart = read(MAIN)
    collect = read(COLLECT)
    gen = read(GEN)
    listing = read(LIST_UI)

    print("录制端：三类事件的字段与单位")
    check("controlHit 存在", "void controlHit(" in trace)
    check("controlHit 记录 rect", "'rect':" in trace)
    check("controlHit 记录 localPoint（点击点相对控件）",
          "'localPoint':" in trace,
          "缺 localPoint 就无法复现滑块起点位置")
    check("controlHit 记录 viewport（归一化基准）", "'viewport':" in trace)
    check("controlHit 记录 dpr", "'dpr': dpr" in trace or "'dpr':" in trace)
    check("controlHit 不记录用户输入内容",
          "text:" not in trace and "TextField" not in trace,
          "调试总线里出现了文本内容采集")
    check("几何失败时安静降级", "'geometry': 'unavailable'" in trace)
    check("sessionHeader 存在", "void sessionHeader(" in trace)
    check("frameSample 存在", "void frameSample(" in trace)
    check("交互延迟有真实调用方（不是死 API）",
          "_pointerClock" in trace and "interactionLatency(" in trace,
          "interactionLatency 无接线，性能字段永远是空的")
    check("一次按下只产一条延迟（拖动不该刷屏）",
          "_pointerClock = null;" in trace,
          "未消费指针起点，滑块拖动会产出几十条延迟")
    check("性能采样走 FrameTiming（系统埋点）",
          "addTimingsCallback" in main_dart,
          "自采样会给测量本身引入开销")

    print("发行安全：默认关闭、零开销")
    check("controlHit 入口先判 enabled",
          re.search(r"if \(!enabled \|\| id\.isEmpty\) return;", trace) is not None)
    check("frameSample 入口先判 enabled",
          re.search(r"void frameSample\([\s\S]{0,200}if \(!enabled\) return;", trace)
          is not None)
    check("性能采样只在调试模式注册回调",
          "if (!DebugTrace.instance.enabled) return;" in main_dart,
          "Release 下仍注册 FrameTiming 回调")

    print("采集器：归一化 + 容错 + 会话切分")
    check("采集器存在", os.path.exists(COLLECT))
    check("按视口归一化",
          "def norm_rect(" in collect and "/ vw" in collect)
    check("点击点按控件归一化（anchor）", "def norm_anchor(" in collect)
    check("坏 JSONL 行跳过（录制被杀会留半行）",
          "json.JSONDecodeError" in collect)
    check("按会话切分避免跨会话混淆",
          "def group_by_session(" in collect)
    check("缺几何的事件计入统计而非静默丢弃",
          "skipped_no_geo" in collect)
    check("连续同控件点击合并（拖动会刷几十条）",
          "merged_repeats" in collect)

    print("生成器：只产相对坐标 + 显式容差")
    check("生成器存在", os.path.exists(GEN))
    check("生成相对矩形断言", "expectRelRect(" in gen)
    check("生成器不写绝对像素坐标",
          not re.search(r"Rect\.fromLTWH\(\s*[1-9][0-9]", gen),
          "模板里出现了绝对像素矩形")
    check("容差随模式切换（rel/px）",
          "toleranceKind" in gen and "strict" in gen)
    check("缺视口时拒绝生成（坐标会全错）",
          "缺少 logicalSize" in gen)
    check("文件名不重复追加 _test", "_test' " in gen or "stem[:-5]" in gen)

    print("回放端：辅助库口径")
    check("辅助库存在", os.path.exists(PROBE))
    check("比例换算以逻辑视口为准",
          "physicalSize / tester.view.devicePixelRatio" in probe)
    check("正向断言：中心点 + 尺寸",
          "actual.center.dx" in probe and "actual.width" in probe)
    check("tapControl 支持控件内锚点",
          "anchor.dx * rect.width" in probe,
          "只点中心：滑块类控件的值会与录制不一致")

    print("S2 覆盖：可点击面均已接入几何上报与语义 key")
    check("包裹头有 ValueKey", "ValueKey('plug.bundle.header')" in listing)
    check("包内子项有按 id 的 ValueKey", "ValueKey('plug.item.${plugin.id}')" in listing)
    shell = read(SHELL_UI)
    check("侧栏导航上报几何", "widget: 'navRail'" in shell)
    check("底部导航上报几何", "widget: 'navBottom'" in shell)
    check("顶栏图标动作上报几何（一处覆盖四个入口）",
          "widget: 'iconAction'" in shell,
          "顶栏入口未接；四个按钮各写一遍会漏")
    slots = read(SLOT_UI)
    check("插槽 tab 有语义 key", "ValueKey('plug.slot." in slots)
    check("插槽 tab 上报几何（用 LayoutBuilder 内层 context）",
          "widget: 'slotTab'" in slots,
          "用了外层 context 会拿到 LayoutBuilder 的 box 而非插槽本身")
    cards = read(CARDS_UI)
    check("EffectSwitchCard / LabeledChoice 上报几何",
          "widget: 'labeledChoice'" in cards and "widget: 'autogain'" in cards)
    check("cards_common 里交互点均有几何（拖动终态事件除外）",
          cards.count("controlHit(") >= cards.count("uiControl(") - 1,
          "仍有无几何的交互点；唯一的正当例外是 slider.end——拖动过程已由 "
          "onChanged 上报几何，终态只需记值")

    print("端到端实跑：样例录制 → 场景脚本 → 生成测试")
    sample = {
        "ts": "2026-12-07T18:01:00.000", "seq": 1, "session": "s1",
        "cat": "lifecycle", "action": "session.header",
        "data": {"session": "s1", "dpr": 1.0,
                 "logicalSize": {"w": 1280.0, "h": 860.0},
                 "viewport": {"w": 1280.0, "h": 860.0}},
    }
    hit = {
        "ts": "2026-12-07T18:01:01.000", "seq": 2, "session": "s1",
        "cat": "ui", "action": "control.hit",
        "data": {"id": "plug.bundle.header", "widget": "button",
                 "geo": {"rect": {"x": 60.0, "y": 400.0, "w": 800.0, "h": 32.0},
                         "localPoint": {"x": 400.0, "y": 16.0},
                         "viewport": {"w": 1280.0, "h": 860.0}, "dpr": 1.0}},
    }
    tmpdir = tempfile.mkdtemp(prefix="smoke_uitrace_")
    trace_path = os.path.join(tmpdir, "trace.jsonl")
    spec_path = os.path.join(tmpdir, "spec.json")
    out_path = os.path.join(tmpdir, "demo_test.dart")
    with open(trace_path, "w", encoding="utf-8") as f:
        f.write(json.dumps(sample, ensure_ascii=False) + "\n")
        f.write(json.dumps(hit, ensure_ascii=False) + "\n")
        f.write("{broken line\n")  # 半行必须被跳过

    rc = subprocess.run(
        [sys.executable, COLLECT, "--trace", trace_path,
         "--out", spec_path, "--scenario", "smoke"],
        capture_output=True, text=True,
    )
    check("采集器返回 0", rc.returncode == 0, rc.stderr[-300:])
    if os.path.exists(spec_path):
        spec = json.loads(read(spec_path))
        step = spec["steps"][0] if spec.get("steps") else {}
        check("场景脚本步骤产出", bool(spec.get("steps")))
        check("步骤坐标已归一化（<1 的比例值）",
              step.get("rel", {}).get("w", 9) < 1.0,
              f"实测 rel={step.get('rel')}")
        rc2 = subprocess.run(
            [sys.executable, GEN, "--spec", spec_path, "--out", out_path],
            capture_output=True, text=True,
        )
        check("生成器返回 0", rc2.returncode == 0, rc2.stderr[-300:])
        if os.path.exists(out_path):
            generated = read(out_path)
            check("生成物含相对矩形断言", "expectRelRect(" in generated)
            check("生成物不含绝对像素",
                  "fromLTWH(60" not in generated,
                  "归一化失效：绝对坐标漏进了测试")
    import shutil
    shutil.rmtree(tmpdir, ignore_errors=True)

    print()
    print("smoke_ui_trace_contract: " + ("FAIL" if FAIL else "PASS"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
