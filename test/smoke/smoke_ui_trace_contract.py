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
    check("正向断言：中心点 + 尺寸",
          "actual.center.dx" in probe and "actual.width" in probe)
    check("tapControl 支持控件内锚点",
          "anchor.dx * rect.width" in probe,
          "只点中心：滑块类控件的值会与录制不一致")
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
    effects_page = read(os.path.join(
        DART_ROOT, "lib", "features", "effects_page.dart"))
    check("cards_common 里交互点均有几何（拖动终态事件除外）",
          # ParamSlider 的几何在 ValueSlider 内层 Slider 统一上报；
          # cards_common 只剩 switch/choice/autogain 三类自身回调。
          cards.count("controlHit(") + 1 >= cards.count("uiControl(") - 1
          and "controlId: 'param.${param.id}'" in cards
          and "DebugTrace.instance.controlHit(" in effects_page
          and "context: sliderContext" in effects_page,
          "仍有无几何的交互点；slider 必须由 ValueSlider 内层 Slider "
          "用 sliderContext 上报，slider.end 只记值")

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
