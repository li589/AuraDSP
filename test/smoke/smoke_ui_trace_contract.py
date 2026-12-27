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
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DART_ROOT = os.path.join(ROOT, "app", "auradsp_app")
TRACE = os.path.join(DART_ROOT, "lib", "core", "debug", "debug_trace.dart")
PROBE = os.path.join(DART_ROOT, "test", "_ui_probe.dart")
MAIN = os.path.join(DART_ROOT, "lib", "main.dart")
COLLECT = os.path.join(ROOT, "tools", "gen", "uitest", "ui_trace_collect.py")
GEN = os.path.join(ROOT, "tools", "gen", "uitest", "ui_case_gen.py")
WINDOW_PORT = os.path.join(DART_ROOT, "lib", "platform", "port", "window.dart")
LIST_UI = os.path.join(DART_ROOT, "lib", "features", "plugins", "plugins_list.dart")
SLOT_UI = os.path.join(DART_ROOT, "lib", "features", "plugins", "plugins_slots.dart")
SHELL_UI = os.path.join(DART_ROOT, "lib", "features", "shell.dart")
CARDS_UI = os.path.join(DART_ROOT, "lib", "features", "effects", "cards_common.dart")
CHROME_UI = os.path.join(DART_ROOT, "lib", "ui", "chrome.dart")
WIDGETS_UI = os.path.join(DART_ROOT, "lib", "ui", "widgets.dart")
PLUG_TRACE_UI = os.path.join(DART_ROOT, "lib", "features", "plugins", "plugins_trace.dart")
HERO_UI = os.path.join(DART_ROOT, "lib", "features", "plugins", "plugins_hero.dart")
SCAN_DIRS_UI = os.path.join(
    DART_ROOT, "lib", "features", "plugins", "plugin_scan_dirs_section.dart")
EFFECTS_DIR = os.path.join(DART_ROOT, "lib", "features", "effects")
S2_TEST = os.path.join(DART_ROOT, "test", "ui_trace_s2_test.dart")

_spec = importlib.util.spec_from_file_location("ui_case_gen", GEN)
ui_case_gen = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_case_gen)

FAIL = []
SKIPS = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def call_args(text, name):
    """控件构造调用点的实参文本列表（多行感知；跳过类声明）。"""
    out = []
    for m in re.finditer(r"(?<![A-Za-z0-9_])" + re.escape(name) + r"(?:<[^()]*?>)?\(", text):
        before = text[max(0, m.start() - 8):m.start()]
        if re.search(r"class\s+$", before):
            continue
        i, depth, n = m.end(), 1, len(text)
        arg0 = i
        while i < n and depth:
            c = text[i]
            if c in "'\"":
                q = c
                i += 1
                while i < n and text[i] != q:
                    if text[i] == "\\":
                        i += 1
                    i += 1
            elif c == "/" and i + 1 < n and text[i + 1] == "/":
                while i < n and text[i] != "\n":
                    i += 1
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
            i += 1
        if depth == 0:
            out.append(text[arg0:i - 1])
    return out


def base_step(idx="gate.enable", **overrides):
    step = {
        "kind": "tap",
        "id": idx,
        "widget": "switch",
        "section": "gate",
        "label": "开关",
        "rel": {"x": 0.1, "y": 0.2, "w": 0.3, "h": 0.04},
        "anchor": {"x": 0.5, "y": 0.5},
        "repeat": 1,
    }
    step.update(overrides)
    return step


def base_spec(steps=None):
    return {
        "scenario": "scene",
        "session": "session",
        "collectedAt": "now",
        "env": {"dpr": 1.0,
                "logicalSize": {"w": 1280, "h": 860}},
        "steps": steps if steps is not None else [base_step()],
    }


def expect_value_error(name, fn, needle):
    try:
        fn()
    except ValueError as exc:
        check(name, needle in str(exc), f"实际错误: {exc}")
    except Exception as exc:  # noqa: BLE001 - 门禁要把异常类型也钉住
        check(name, False, f"应抛 ValueError，实际 {type(exc).__name__}: {exc}")
    else:
        check(name, False, "非法输入竟然生成成功")


def generated_sample_for_toolchain(tmpdir):
    """供 dart format / flutter analyze 的两步骤真实样例。"""
    spec = base_spec([
        base_step("gate.enable", label="第一'步\\$"),
        base_step("chain.item", widget="button", section="chain",
                  id="chain.node", rel={"x": .2, "y": .3, "w": .4, "h": .1}),
    ])
    path = os.path.join(tmpdir, "toolchain_sample_test.dart")
    rc = subprocess.run(
        [sys.executable, GEN, "--spec", _write_json(spec, tmpdir),
         "--out", path], capture_output=True, text=True, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, encoding="utf-8", errors="replace", timeout=120)
    if rc.returncode != 0:
        raise RuntimeError(f"生成器实跑失败: {rc.stderr[-800:]}")
    return path


def _write_json(spec, tmpdir):
    path = os.path.join(tmpdir, "toolchain_spec.json")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(spec, f, ensure_ascii=False)
    return path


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
    check("controlHit 记录 dpr（值须为 dpr 变量，非任意字面量）",
          trace.count("'dpr': dpr") >= 2)
    # 匹配 `text:` 与 `'text':` 两种写法，且要求 text 前是词边界：
    # `context:` 的尾部也是 "text:"，裸子串判据会把传 context 的调用误判成
    # 采集文本（2026-12-13 基础控件辅助函数引入后实测误伤）；而旧判据
    # 又拦不住 Dart 里更常见的带引号 map 键 `'text': …`。
    check("controlHit 不记录用户输入内容",
          not re.search(r"['\"]?\btext['\"]?\s*:", trace) and
          "TextField" not in trace,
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
    check("性能帧回调在 dispose 时注销",
          "removeTimingsCallback(timingsCallback)" in main_dart
          and "_frameTimingsCallback" in main_dart,
          "只取消定时器会在销毁后继续向无界列表追加帧数据")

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
    check("文件名不重复追加 _test",
          "stem[:-5] if stem.endswith('_test')" in gen)
    check("生成器为带 param 的步骤产出模型状态断言（等值/变化）",
          "expectParamValue(" in gen and "expectParamChanged(" in gen
          and "readParamValue(model," in gen
          and "param_changed_in_loop" in gen,
          "M-12：只断言 takeException()==null 时点空/点错也能过")
    check("滑块拖动生成预置初态 + 终点等值断言",
          "setParamValue(model," in gen and "_tap_expected" in gen
          and "value_to != 'null'" in gen,
          "C-10/D-03：滑块预置初态后等值")
    check("采集器保留 control.hit 的 param 字段",
          "step['param'] = param" in collect,
          "丢了 param 生成器就无法断言模型状态")

    print("生成器：页面映射、单场景顺序执行与字面量安全")
    for section, expected in (("settings", "settings"), ("liveprog", "liveprog"),
                              ("chain", "chain"), ("plugins", "plugins"),
                              ("gate", "effects")):
        check(f"page_of({section})", ui_case_gen.page_of(
            {"section": section, "widget": "button"}) == expected)

    two_steps = [
        base_step("gate.enable"),
        base_step("chain.node", widget="button", section="chain"),
    ]
    rendered, count = ui_case_gen.render_spec(base_spec(two_steps), "seq")
    check("两个步骤都保留", count == 2 and "finder0" in rendered
          and "finder1" in rendered and "finder2" not in rendered)
    check("一个场景只有一个 testWidgets",
          len(re.findall(r"\btestWidgets\s*\(", rendered)) == 1)
    check("pumpAuraApp 只在场景开始调用一次",
          len(re.findall(r"\bpumpAuraApp\s*\(", rendered)) == 1)
    check("每步调用 ensureAuraTestPage（共两次）",
          len(re.findall(r"\bensureAuraTestPage\s*\(", rendered)) == 2)
    check("finder 序号按步骤递增",
          rendered.index("final finder0") < rendered.index("final finder1"))
    compact_rendered = re.sub(r"\s+", " ", rendered)
    check("两步之间保留顺序且逐步取异常",
          compact_rendered.index("await tapControl( tester, finder0,")
          < rendered.index("final finder1")
          and rendered.count("tester.takeException()") == 2)

    state_step = base_step(
        "param.gate.enable", widget="auraSwitch", param="gate.enable",
        valueFrom=True, lastValue=True)
    state_rendered, _ = ui_case_gen.render_spec(
        base_spec([state_step]), "state")
    check("带 param 的开关步骤生成等值断言",
          "expectParamValue(" in state_rendered
          and "'gate.enable'" in state_rendered
          and "true," in state_rendered)
    check("开关首次命中反推前态并预置（回放与录制同态）",
          "setParamValue(model, 'gate.enable', false);" in state_rendered)
    plain_rendered, _ = ui_case_gen.render_spec(
        base_spec([base_step("gate.enable")]), "plain")
    check("无 param 的步骤不生成模型状态断言",
          "expectParamChanged(" not in plain_rendered
          and "expectParamValue(" not in plain_rendered)
    win_spec = base_spec([base_step("gate.enable")])
    win_spec["env"]["os"] = "Windows 10 Pro"
    win_rendered, _ = ui_case_gen.render_spec(win_spec, "win")
    check("按录制 OS 生成 targetPlatform（回放与录制同平台）",
          "targetPlatform: TargetPlatform.windows" in win_rendered)

    evil = "a'b\\c$d\ne\r\t\x01"
    escaped = ui_case_gen.dart_str(evil)
    check("dart_str 转义引号/反斜杠/$/换行/控制字符",
          escaped == "'a\\'b\\\\c\\$d\\ne\\r\\t\\u0001'", escaped)
    check("dart_str(None) 为 null", ui_case_gen.dart_str(None) == "null")
    evil_id = "ev'il\\$"
    evil_spec = base_spec([base_step(
        evil_id, widget="button", label=evil,
        section="settings\n */",
    )])
    evil_spec["scenario"] = "s\n*/'$"
    evil_spec["session"] = "sess\r\n*/"
    evil_rendered, _ = ui_case_gen.render_spec(evil_spec, "evil")
    check("步骤 id 经 dart_str 进入 ValueKey",
          "ValueKey('ev\\'il\\\\\\$')" in evil_rendered)
    header = evil_rendered.split("import ", 1)[0]
    check("恶意 label 不会形成真实换行或注释终止",
          header.count("*/") == 1 and header.rstrip().endswith("*/")
          and all(not any(ord(ch) < 32 for ch in line[3:])
                  for line in header.splitlines() if line.startswith(" * ")))
    check("HEADER 的 scenario/session/collected 清理换行",
          "s * /'$" in evil_rendered and "sess  * /" in evil_rendered)

    drag_missing = base_step("slider.x", widget="slider", kind="drag")
    drag_body = ui_case_gen.build_body(drag_missing, 0, False)
    check("拖动缺 valueFrom/valueTo 生成 null 而非 None",
          "valueFrom: null" in drag_body and "valueTo: null" in drag_body
          and "None" not in drag_body)

    bad_cases = [
        ("NaN 坐标", lambda: ui_case_gen.build_body(
            base_step(rel={"x": float("nan"), "y": 0, "w": 1, "h": 1}), 3, False),
         "步骤 4"),
        ("Inf 拖动值", lambda: ui_case_gen.build_body(
            base_step(kind="drag", valueFrom=0, valueTo=float("inf")), 1, False),
         "valueTo"),
        ("非数字 anchor", lambda: ui_case_gen.build_body(
            base_step(anchor={"x": "bad", "y": 0}), 0, False), "anchor.x"),
        ("repeat 非整数", lambda: ui_case_gen.build_body(
            base_step(repeat=1.5), 2, False), "repeat"),
        ("dragSamples 非数字", lambda: ui_case_gen.build_body(
            base_step(kind="drag", dragSamples="many"), 0, False), "dragSamples"),
        ("零宽矩形", lambda: ui_case_gen.build_body(
            base_step(rel={"x": 0, "y": 0, "w": 0, "h": 1}), 0, False), "rel.w"),
    ]
    for name, fn, needle in bad_cases:
        expect_value_error(name, fn, needle)

    bad_cli_dir = tempfile.mkdtemp(prefix="smoke_ui_bad_")
    try:
        bad_cli_spec = base_spec([base_step(repeat="NaN")])
        bad_cli_path = os.path.join(bad_cli_dir, "bad_spec.json")
        with open(bad_cli_path, "w", encoding="utf-8") as f:
            json.dump(bad_cli_spec, f)
        bad_cli_out = os.path.join(bad_cli_dir, "bad_test.dart")
        bad_cli = subprocess.run(
            [sys.executable, GEN, "--spec", bad_cli_path, "--out", bad_cli_out],
            capture_output=True, text=True, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, encoding="utf-8", errors="replace", timeout=60)
        check("非法步骤走 main 统一错误并返回 2（无 traceback）",
              bad_cli.returncode == 2 and "步骤 1" in bad_cli.stderr
              and "Traceback" not in bad_cli.stderr,
              f"rc={bad_cli.returncode}, stderr={bad_cli.stderr[-500:]}")
        check("非法步骤不写出半成测试", not os.path.exists(bad_cli_out))
    finally:
        shutil.rmtree(bad_cli_dir, ignore_errors=True)

    print("回放端：辅助库口径")
    check("辅助库存在", os.path.exists(PROBE))
    check("比例换算以逻辑视口为准",
          "physicalSize / tester.view.devicePixelRatio" in probe)
    check("pumpAuraApp 按录制 locale 回放（布局与录制同语言）",
          "String locale = 'zh'" in probe and "Locale(locale)" in probe)
    check("pumpAuraApp 使用应用主题（滑块高度与录制一致）",
          "buildAuraTheme(AuraThemeId.auraDark)" in probe
          and "ThemeData.dark()" not in probe,
          "ThemeData.dark() 的滑块高 48，应用主题 44，3 个滑块会把下方卡片推低 12px")
    check("pumpAuraApp 按录制 OS 覆盖 targetPlatform（回放与录制同平台）",
          "TargetPlatform? targetPlatform" in probe
          and "debugDefaultTargetPlatformOverride = targetPlatform" in probe
          and "debugDefaultTargetPlatformOverride = null" in probe)
    check("正向断言：中心点 + 尺寸",
          "actual.center.dx" in probe and "actual.width" in probe)
    check("tapControl 支持控件内锚点",
          "anchor.dx * rect.width" in probe,
          "只点中心：滑块类控件的值会与录制不一致")
    check("回放辅助库提供模型状态等值/变化断言",
          "void expectParamValue(" in probe
          and "void expectParamChanged(" in probe
          and "Object? readParamValue(" in probe
          and "void setParamValue(" in probe
          and "model.getParamById(paramId)" in probe
          and "isNot(equals(before))" in probe
          and "closeTo(expected.toDouble(), 1e-6)" in probe,
          "M-12：点按后必须核对模型参数确实变为录制值")
    check("dragControl 按 Slider 轨道几何与值域映射终点",
          "getPreferredRect(" in probe and "fractionForValue(" in probe
          and "trackShape" in probe,
          "C-10/D-03：滑块预置初态后等值")
    for enum_name in ("liveprog", "chain", "settings"):
        check(f"AuraTestPage.{enum_name} 已接入",
              re.search(rf"\b{enum_name}\b", probe) is not None)
    check("_appPageOf/_pageOf 完整 switch 覆盖四页",
          all(f"AuraTestPage.{name} =>" in probe
              for name in ("plugins", "effects", "liveprog", "chain", "settings")))
    check("settings 通过 shell.topAction.settings 打开并等待 SettingsPage",
          "shell.topAction.settings" in probe
          and "find.byType(SettingsPage)" in probe
          and "pumpAndSettle()" in probe)
    check("插件窄屏有 topAction.plugins 兜底",
          "shell.topAction.plugins" in probe and "target" in probe
          and "找不到 ${appPage.name} 的导航入口" in probe)

    print("S2 覆盖：可点击面均已接入几何上报与语义 key")
    # 2026-12-13 S2 收尾：两枚 key 都补了逐实例后缀。旧实现里包裹头是
    # const 同名 key、快扫条目（id 为空）全叫 plug.item.——页面上有两个就
    # 重名，而生成器每步断言 findsOneWidget，必红。
    check("包裹头的 key 逐包裹唯一（带包路径后缀）",
          "ValueKey('plug.bundle.header#$bundlePath')" in listing and
          "const ValueKey('plug.bundle.header')" not in listing,
          "const 同名 key 在多个包裹时重名")
    check("包裹头上报几何（InkWell 自身的 context）",
          "widget: 'bundleHeader'" in listing and
          "baseControlTraceId(key)" in listing)
    check("列表项的 key 逐条唯一（无 id 时退回路径）",
          "_pluginItemId(plugin)" in listing and
          "const ValueKey('plug.item." not in listing and
          "plugin.id.isNotEmpty ? plugin.id : plugin.path" in listing)
    check("厂商头 / 筛选药丸 / 紧凑按钮都上报几何",
          "widget: 'vendorHeader'" in listing and
          "widget: 'pill'" in listing and
          listing.count("baseControlHit(") >= 4,
          "列表区手写控件有漏接")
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
    effects_page = read(os.path.join(
        DART_ROOT, "lib", "features", "effects_page.dart"))
    # 单通道（2026-12-13 owner 裁定「只留一套、不要冗余」）：cards_common 里的
    # 参数控件不再自己写上报/登记，key 直接挂在基础控件上，由控件在构建期
    # 登记、被点到时自报。此前是「调用方自报 + key 挂外层 KeyedSubtree」，
    # 与基础控件自报两套写法并存，是重复上报与覆盖率算不准的来源。
    check("cards_common 不再手写上报/登记（统一走基础控件）",
          "controlHit(" not in cards and "registerControl(" not in cards and
          "KeyedSubtree(" not in cards and "uiControl(" not in cards,
          "参数控件自己写上报会与基础控件自报并存；回退成两套须先改这条")
    # L6/L7（2026-12-25 复审）：已选中的 choice chip 与 displayValue 覆盖的
    # ParamSwitch 不声明 traceParam（点击不改变模型值/显示值≠模型值），
    # 未选中/无覆盖时仍由基础控件自报；key 仍直接挂在基础控件上。
    check("参数开关 / 选项组 / 自动增益行的 key 直接挂在基础控件上",
          re.search(r"AuraSwitch\(\s*key: ValueKey\('param\.\$\{param\.id\}'\),"
                    r"\s*traceSection: param\.section,"
                    r"\s*traceParam: displayValue == null \? param\.id : null,", cards)
          and re.search(r"AuraChoiceChip\(\s*key: ValueKey\('\$\{param\.id\}#\$idx'\),"
                        r"\s*traceSection: param\.section,"
                        r"\s*traceParam: cur == idx \? null : param\.id,", cards)
          and re.search(r"AuraChoiceChip\(\s*key: ValueKey\('\$\{param\.id\}#\$i'\),"
                        r"\s*traceSection: param\.section,"
                        r"\s*traceParam: cur == i \? null : param\.id,", cards)
          and re.search(r"AuraSwitch\(\s*key: ValueKey\(traceId\),"
                        r"\s*traceSection: traceSection \?\? 'effects',"
                        r"\s*traceParam: traceParam,", cards),
          "key 不在控件本体上，控件就不会登记/自报，覆盖率分母里没有它")
    check("手写滑块：构建期登记 + 拖动时上报都由 ValueSlider 完成，带引擎参数 id",
          "controlParam: param.id," in cards and
          "param: widget.controlParam," in effects_page and
          "DebugTrace.instance.registerControl(traceId, kind: 'slider');" in effects_page and
          "context: sliderContext" in effects_page and ".uiControl(" not in effects_page,
          "滑块必须由 ValueSlider 内层 Slider 用 sliderContext 上报；"
          "以本地化 label 为 id 的旧值事件已随单通道合并去掉（APP2-51）")

    print("S2 收尾（2026-12-13）：基础控件录制约定")
    # 约定正文见 debug_trace.dart 的 baseControlTraceId。这里钉它的几个硬点：
    chrome = read(CHROME_UI)
    widgets = read(WIDGETS_UI)
    check("基础控件约定的辅助函数在调试总线上（五个控件共用）",
          "String? baseControlTraceId(Key? key)" in trace and
          "void registerBaseControl(" in trace and
          "void baseControlHit(" in trace and
          "没接 key 的实例不上报" in trace)
    # 2026-12-27：AuraMenuDropdown（菜单式下拉，3d479336 引入）与 AuraDropdown
    # 同属基础控件、同一套约定（widget 标签同为 'dropdown'），计数由 4/4 增至
    # 5/5。只加控件不改这里会让 J3 与本机冒烟必红（第七轮后 HEAD 即如此）。
    check("AuraSwitch / AuraChip / AuraSegmented / AuraDropdown / AuraMenuDropdown / AuraChoiceChip 都自报",
          chrome.count("baseControlHit(") == 5 and
          chrome.count("class AuraMenuDropdown<T>") == 1 and
          all(k in chrome for k in ("widget: 'auraSwitch'", "widget: 'chip'",
                                    "widget: 'segment'", "widget: 'dropdown'")) and
          "widget: 'choice'" in widgets)
    check("id 取自 ValueKey<String>：六个控件都用 baseControlTraceId",
          chrome.count("baseControlTraceId(") == 5 and
          "baseControlTraceId(key)" in widgets)
    check("分段控件每段一枚 key（#序号），用分段内层 context",
          "ValueKey('$traceId#$k')" in chrome and "context: segContext" in chrome,
          "用外层 context 会录到整条控件，分不出点了哪一段")
    # 一次交互只出一条 ui 控件事件：已接 key 的只出 control.hit，`tap` 只在
    # 未接 key 时发（2026-12-13 之前基础控件接了 key 也两条都发）。
    tap_guard = re.compile(r"if \(traceId == null\)(?:\s*\{)?\s*DebugTrace\.instance\.tap\(")
    check("已接 key 的基础控件只出 control.hit（tap 仅作未接 key 的兜底）",
          chrome.count("DebugTrace.instance.tap(") == 4 and
          widgets.count("DebugTrace.instance.tap(") == 1 and
          len(tap_guard.findall(chrome)) == 4 and len(tap_guard.findall(widgets)) == 1,
          "接了 key 还发 tap 就是同一次交互两条事件")
    print("单通道（2026-12-13）：ui 控件事件只有 control.hit 一条通道")
    lib_ui_calls = []
    for base, _dirs, files in os.walk(os.path.join(DART_ROOT, "lib")):
        for fn in files:
            if fn.endswith(".dart") and ".uiControl(" in read(os.path.join(base, fn)):
                lib_ui_calls.append(fn)
    check("旧通道 uiControl 已删，lib 内无调用",
          "void uiControl(" not in trace and not lib_ui_calls,
          "仍有 uiControl 调用：%s" % lib_ui_calls)
    check("登记 id ≡ 命中 id：controlHit 登记的就是它上报的 id，并计入命中集合",
          re.search(r"registerControl\(id, kind: widget\);\s*_hitSeen\.add\(id\);",
                    trace) is not None,
          "登记与命中不同口径，覆盖率 = 命中 ∩ 登记 / 登记 就算不准")
    check("control.hit 带引擎参数 id（param 字段，UI→DSP 链路核对用）",
          trace.count("'param': ?param,") == 2 and "String? param," in trace,
          "旧通道并进来时唯一的独有信息就是引擎参数 id，不能丢")
    check("AuraTracedAction：回调不带 context 的手写控件的录制包装",
          "class AuraTracedAction extends StatelessWidget" in widgets and
          "key: ValueKey(id)," in widgets and "typedef TracedReport" in widgets)
    plug_trace = read(PLUG_TRACE_UI)
    hero = read(HERO_UI)
    check("插件页手写按钮 / 下拉经 _PlugTraced 接入，section 固定 plugins",
          "super(section: 'plugins')" in plug_trace and
          hero.count("_PlugTraced(") >= 8 and
          "plug.hero.bypass" in hero and "plug.hero.autoApply" in hero)
    scan_dirs = read(SCAN_DIRS_UI)
    check("扫描目录区：行内控件按列表序号编号（不把本机目录写进录制）",
          "'plug.scanDirs.row#$rowIndex'" in scan_dirs and
          scan_dirs.count("AuraTracedAction(") >= 5)

    print("S2 收尾（2026-12-13）：特效页控件都带稳定 id")
    # 特效页（S2 的完成定义范围）：手写滑块必须 controlId + controlSection 成对
    # （section 决定生成器回放时加载哪一类，缺了会落到 front 类而找不到控件）；
    # 基础控件必须自带 key，没有例外——cards_common.dart 的参数控件也是把 key
    # 直接挂在 AuraSwitch / AuraChoiceChip 上（2026-12-13 单通道合并之前有三处
    # 把 key 挂在外层包装上，由调用方自己上报）。
    unpaired, unkeyed = [], []
    for fn in sorted(os.listdir(EFFECTS_DIR)):
        if not fn.endswith(".dart"):
            continue
        src = read(os.path.join(EFFECTS_DIR, fn))
        for a in call_args(src, "ValueSlider"):
            # controlSection 既可是字面量（手写卡），也可是表达式（ParamSlider 的 param.section）。
            if not re.search(r"controlId: '[^']+',\s*controlSection: ('[a-z_]+'|\w+\.section),", a):
                unpaired.append(fn)
        for w in ("AuraSwitch", "AuraChip", "AuraChoiceChip", "AuraSegmented", "AuraDropdown"):
            for a in call_args(src, w):
                if not re.search(r"\bkey\s*:\s*(const )?ValueKey\s*\(", a):
                    unkeyed.append("%s:%s" % (fn, w))
    interactive = read(os.path.join(DART_ROOT, "lib", "features", "interactive_eq.dart"))
    page_src = read(os.path.join(DART_ROOT, "lib", "features", "effects_page.dart"))
    for a in call_args(interactive + "\n" + page_src, "AuraChip") + \
            call_args(interactive + "\n" + page_src, "AuraChoiceChip") + \
            call_args(interactive + "\n" + page_src, "AuraDropdown"):
        if not re.search(r"\bkey\s*:\s*(const )?ValueKey\s*\(", a):
            unkeyed.append("interactive_eq/effects_page")
    check("手写滑块 controlId 与 controlSection 成对",
          not unpaired, "不成对：%s" % sorted(set(unpaired)))
    check("特效页基础控件都带 ValueKey（录制 id 即 key）",
          not unkeyed, "缺 key：%s" % sorted(set(unkeyed)))
    check("行为门在位：ui_trace_s2_test.dart（不重名 / 不重复上报 / 矩形一致）",
          os.path.isfile(S2_TEST) and "录制 id 不重名" in read(S2_TEST) and
          "不重复上报" in read(S2_TEST))
    single_test = os.path.join(DART_ROOT, "test", "ui_trace_single_channel_test.dart")
    single_src = read(single_test) if os.path.isfile(single_test) else ""
    check("行为门在位：ui_trace_single_channel_test.dart（一次交互一条 / 构建期登记 / param）",
          "一次交互恰好一条 ui 控件事件" in single_src and
          "必须在构建期登记" in single_src and "须带引擎参数 id" in single_src,
          "单通道契约的三个硬点各有一条行为断言")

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
                 "param": "test.param",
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

    try:
        rc = subprocess.run(
            [sys.executable, COLLECT, "--trace", trace_path,
             "--out", spec_path, "--scenario", "smoke"],
            capture_output=True, text=True, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, encoding="utf-8", errors="replace",
            timeout=60,
        )
    except subprocess.TimeoutExpired:
        check("采集器在 60s 内完成", False, "timeout")
        rc = None
    if rc is not None:
        check("采集器返回 0", rc.returncode == 0, rc.stderr[-300:])
    # 产物缺失即 FAIL（TST1-11）：旧写法 exists 守卫使整段断言静默跳过。
    check("采集器产出 spec 文件", os.path.isfile(spec_path), spec_path)
    if os.path.isfile(spec_path):
        spec = json.loads(read(spec_path))
        step = spec["steps"][0] if spec.get("steps") else {}
        check("场景脚本步骤产出", bool(spec.get("steps")))
        check("步骤坐标已归一化（<1 的比例值）",
              step.get("rel", {}).get("w", 9) < 1.0,
              f"实测 rel={step.get('rel')}")
        check("场景脚本保留引擎参数 id（param）",
              step.get("param") == "test.param",
              f"实测 param={step.get('param')!r}")
        try:
            rc2 = subprocess.run(
                [sys.executable, GEN, "--spec", spec_path, "--out", out_path],
                capture_output=True, text=True, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, encoding="utf-8", errors="replace",
                timeout=60,
            )
        except subprocess.TimeoutExpired:
            check("生成器在 60s 内完成", False, "timeout")
            rc2 = None
        if rc2 is not None:
            check("生成器返回 0", rc2.returncode == 0, rc2.stderr[-300:])
        check("生成器产出测试文件", os.path.isfile(out_path), out_path)
        if os.path.isfile(out_path):
            generated = read(out_path)
            check("生成物含相对矩形断言", "expectRelRect(" in generated)
            check("生成物不含绝对像素",
                  "fromLTWH(60" not in generated,
                  "归一化失效：绝对坐标漏进了测试")

    print("工具链实跑：dart format + flutter analyze 临时生成样例")
    dart = shutil.which("dart")
    flutter = shutil.which("flutter")
    if not dart:
        print("SKIP dart format：PATH 中无 dart")
        SKIPS.append("dart format")
    else:
        sample = generated_sample_for_toolchain(tmpdir)
        proc = subprocess.run(
            [dart, "format", "--output=none", "--set-exit-if-changed", sample],
            cwd=DART_ROOT, capture_output=True, text=True, errors="replace", timeout=120,
        )
        check("生成样例通过 dart format 且无需重排", proc.returncode == 0,
              ((proc.stdout or "") + (proc.stderr or ""))[-800:])

    package_config = os.path.join(DART_ROOT, ".dart_tool", "package_config.json")
    if not flutter:
        print("SKIP flutter analyze：PATH 中无 flutter")
        SKIPS.append("flutter analyze")
    elif not os.path.isfile(package_config):
        print("SKIP flutter analyze：.dart_tool/package_config.json 不在场"
              "（先 flutter pub get）")
        SKIPS.append("flutter analyze (package_config)")
    else:
        # 必须放在 test/generated 下，生成文件的 ../_ui_probe.dart 才有效；
        # 使用唯一临时文件名并在 finally 中删除，不入库、不改生产 UI。
        import tempfile as _tempfile
        fd, local_sample = _tempfile.mkstemp(
            prefix="smoke_ui_contract_", suffix="_test.dart",
            dir=os.path.join(DART_ROOT, "test", "generated"))
        os.close(fd)
        try:
            spec = base_spec([
                base_step("gate.enable", label="第一'步\\$"),
                base_step("chain.node", widget="button", section="chain"),
            ])
            rc = subprocess.run(
                [sys.executable, GEN, "--spec", _write_json(spec, tmpdir),
                 "--out", local_sample], capture_output=True, text=True, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, encoding="utf-8", errors="replace",
                timeout=120)
            check("CLI 生成 analyze 样例返回 0", rc.returncode == 0,
                  rc.stderr[-500:])
            proc = subprocess.run(
                [flutter, "analyze", "--no-pub", local_sample],
                cwd=DART_ROOT, capture_output=True, text=True, errors="replace", timeout=300,
            )
            check("生成样例通过 flutter analyze", proc.returncode == 0,
                  ((proc.stdout or "") + (proc.stderr or ""))[-1200:])
        finally:
            try:
                os.unlink(local_sample)
            except OSError:
                pass

    shutil.rmtree(tmpdir, ignore_errors=True)

    print()
    if SKIPS:
        print("SKIP: " + ", ".join(SKIPS))
    print("smoke_ui_trace_contract: " + ("FAIL" if FAIL else "PASS"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
