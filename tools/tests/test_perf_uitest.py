#!/usr/bin/env python3
"""TLS-117..123 回归：perf_regression 配置口径 + uitest 合并语义。"""
import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load(rel, name):
    spec = importlib.util.spec_from_file_location(name, ROOT / rel)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


class PerfConfigTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # psutil 在 VM 缺失时注入桩（本测试只用配置/门禁纯逻辑）
        if "psutil" not in sys.modules:
            import types
            stub = types.ModuleType("psutil")
            stub.NoSuchProcess = type("NoSuchProcess", (Exception,), {})
            stub.process_iter = lambda attrs=None: iter(())
            stub.cpu_count = lambda logical=True: 1
            sys.modules["psutil"] = stub
        cls.m = load("installer/build/windows/perf_regression.py", "perf_t")

    def test_mode_category_and_restore(self):
        m = self.m
        with tempfile.TemporaryDirectory() as td:
            m.CONFIG_DIR = Path(td)
            cfg = Path(td) / "config.json"
            cfg.write_text(json.dumps({"audio": {
                "audioMode": "wasapi", "modeCategory": "pipeline",
                "attachmentMode": "sysapo"}}), encoding="utf-8")
            for mode in ("sysapo", "voicemeeter_api"):
                backups = m.patch_config(mode)
                data = json.loads(cfg.read_text(encoding="utf-8"))
                self.assertEqual(data["audio"]["modeCategory"],
                                 "attachment", mode)
                self.assertEqual(data["audio"]["attachmentMode"], mode)
                # session_state 原本不存在 -> 记 None，恢复时删除
                sess = Path(td) / "session_state.json"
                sess.write_text("{}", encoding="utf-8")
                m.restore_config(backups)
                self.assertFalse(sess.exists())
                self.assertIn("wasapi", cfg.read_text(encoding="utf-8"))

    def test_gate_strict_missing_gpu(self):
        m = self.m
        summary = {"rss_avg_mb": 1, "cpu_avg_pct_core": 1}
        ok, _ = m.gate_result("sysapo", "startup", summary, {},
                              strict=False)
        self.assertTrue(ok)
        ok, notes = m.gate_result("sysapo", "startup", summary, {},
                                  strict=True)
        self.assertFalse(ok)
        self.assertTrue(any("gpu_3d_avg" in n for n in notes))


def hit(ts, cid="gate.enable", value=True, widget="switch"):
    return {"ts": ts, "action": "control.hit", "data": {
        "id": cid, "widget": widget, "value": value,
        "geo": {"rect": {"x": 0, "y": 0, "w": 100, "h": 50},
                "viewport": {"w": 1000, "h": 800}, "dpr": 1.0,
                "localPoint": {"x": 50, "y": 25}}}}


class CollectMergeTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.m = load("tools/gen/uitest/ui_trace_collect.py", "collect_t")

    def stats(self):
        return {"skipped_no_id": 0, "skipped_no_geo": 0,
                "skipped_bad_rect": 0, "merged_repeats": 0,
                "merged_drags": 0, "has_header": False}

    def test_short_gap_merges_long_gap_not(self):
        m = self.m
        rows = [hit("2026-12-12T00:00:00"), hit("2026-12-12T00:00:01"),
                hit("2026-12-12T00:01:00")]
        steps = m.build_steps(rows, self.stats())
        self.assertEqual(len(steps), 2)
        self.assertEqual(steps[0].get("repeat"), 2)

    def test_repeat_merge_keeps_last_value(self):
        m = self.m
        rows = [hit("2026-12-12T00:00:00", value=False),
                hit("2026-12-12T00:00:01", value=True)]
        steps = m.build_steps(rows, self.stats())
        self.assertEqual(steps[0].get("repeat"), 2)
        self.assertEqual(steps[0].get("valueFrom"), False)
        self.assertEqual(steps[0].get("lastValue"), True)

    def test_intervening_event_breaks_merge(self):
        m = self.m
        rows = [hit("2026-12-12T00:00:00"),
                {"ts": "2026-12-12T00:00:00.500", "action": "nav",
                 "data": {}},
                hit("2026-12-12T00:00:01")]
        steps = m.build_steps(rows, self.stats())
        self.assertEqual(len(steps), 2)

    def test_derived_events_do_not_break_merge(self):
        # 真实录制里 control.hit 之间会夹着 param.send / engine.ack 等派生
        # 事件；它们不是独立操作，不能把同一次连点/拖动拆成多步。
        m = self.m
        rows = [hit("2026-12-12T00:00:00"),
                {"ts": "2026-12-12T00:00:00.300", "cat": "param",
                 "action": "send.dropped", "data": {}},
                {"ts": "2026-12-12T00:00:00.400", "cat": "engine",
                 "action": "ack", "data": {}},
                hit("2026-12-12T00:00:01")]
        steps = m.build_steps(rows, self.stats())
        self.assertEqual(len(steps), 1)
        self.assertEqual(steps[0].get("repeat"), 2)


def scroll(ts, cid="settings.listView", offset=312.4, **extra):
    data = {"id": cid, "offset": offset}
    data.update(extra)
    return {"ts": ts, "action": "scroll", "data": data}


def hit_w(ts, w, cid="shell.railToggle"):
    """命中事件，控件矩形宽度指定为 w（None 表示缺 w 字段）。"""
    row = hit(ts, cid=cid)
    if w is None:
        del row["data"]["geo"]["rect"]["w"]
    else:
        row["data"]["geo"]["rect"]["w"] = w
    return row


class CollectScrollWpxTest(unittest.TestCase):
    """C9（2026-12-20）：滚动采集与控件绝对像素宽度（wpx）的采集 → 生成口径。

    scroll：滚动后控件的 rect 都是滚动后的坐标，回放必须先重现滚动，否则
    后续位置断言逐条错位；采集端漏掉/采错一步，回放就整体失真。
    wpx：控件几何随前序状态变化（导航轨折叠 184px → 64px），回放要先比宽度
    才能给出「布局状态与录制不同」而不是误导性的「横向偏移超限」。
    """

    @classmethod
    def setUpClass(cls):
        cls.collect = load("tools/gen/uitest/ui_trace_collect.py", "collect_sw_t")
        cls.gen = load("tools/gen/uitest/ui_case_gen.py", "gen_sw_t")

    def stats(self):
        return {"skipped_no_id": 0, "skipped_no_geo": 0,
                "skipped_bad_rect": 0, "merged_repeats": 0,
                "merged_drags": 0, "has_header": False}

    def test_scroll_step_collected_with_context(self):
        stats = self.stats()
        rows = [scroll("2026-12-12T00:00:00", maxExtent=1200.0, axis="vertical",
                       viewport={"w": 800, "h": 600}, dpr=1.25)]
        steps = self.collect.build_steps(rows, stats)
        self.assertEqual(len(steps), 1)
        self.assertEqual(dict(steps[0]), {
            "kind": "scroll", "id": "settings.listView", "offset": 312.4,
            "maxExtent": 1200.0, "axis": "vertical",
            "viewport": {"w": 800, "h": 600}, "dpr": 1.25})
        self.assertEqual(stats["scrolls"], 1)

    def test_scroll_without_id_or_numeric_offset_is_dropped(self):
        stats = self.stats()
        rows = [scroll("2026-12-12T00:00:00", cid=""),
                scroll("2026-12-12T00:00:01", offset="lots"),
                scroll("2026-12-12T00:00:02", offset=None)]
        self.assertEqual(self.collect.build_steps(rows, stats), [])
        self.assertEqual(stats.get("scrolls", 0), 0)

    def test_scroll_between_hits_breaks_repeat_merge(self):
        # 滚动前后同一控件的两次命中是两次独立操作，不得合并成 repeat=2。
        rows = [hit("2026-12-12T00:00:00"),
                scroll("2026-12-12T00:00:00.500"),
                hit("2026-12-12T00:00:01")]
        steps = self.collect.build_steps(rows, self.stats())
        self.assertEqual([s["kind"] for s in steps], ["tap", "scroll", "tap"])
        self.assertNotIn("repeat", steps[0])

    def test_wpx_recorded_from_recorded_rect_width(self):
        stats = self.stats()
        rows = [hit_w("2026-12-12T00:00:00", 184),
                hit_w("2026-12-12T00:00:05", 64.26),
                hit_w("2026-12-12T00:00:10", -5)]
        steps = self.collect.build_steps(rows, stats)
        self.assertEqual(len(steps), 3)
        self.assertEqual(steps[0]["wpx"], 184.0)
        self.assertEqual(steps[1]["wpx"], 64.3)
        self.assertNotIn("wpx", steps[2], "非正宽度不得记成 wpx")

    def test_hit_without_rect_width_is_dropped_not_wpx_less(self):
        # 缺 w 连 rel 都归一化不了：整条丢弃并计数，不得生成没有宽度的步骤。
        stats = self.stats()
        steps = self.collect.build_steps(
            [hit_w("2026-12-12T00:00:00", None)], stats)
        self.assertEqual(steps, [])
        self.assertEqual(stats["skipped_bad_rect"], 1)

    def test_gen_emits_expected_width_px_only_for_positive_numbers(self):
        base = {"id": "gate.enable", "widget": "switch", "kind": "tap",
                "rel": {"x": 0.1, "y": 0.1, "w": 0.1, "h": 0.05}}
        body = self.gen._build_body(dict(base, wpx=184.0), 0, False)
        self.assertIn("expectedWidthPx: 184.0,", body)
        for bad in (None, 0, -3, "184"):
            step = dict(base) if bad is None else dict(base, wpx=bad)
            self.assertNotIn("expectedWidthPx",
                             self.gen._build_body(step, 0, False), repr(bad))

    def test_gen_scroll_step_replays_page_scroll(self):
        body = self.gen._build_body(
            {"id": "settings.listView", "kind": "scroll", "offset": 312.4,
             "section": "settings"}, 0, False)
        self.assertIn("applyPageScroll(tester, 312.4)", body)
        self.assertIn("AuraTestPage.settings", body)
        with self.assertRaises(ValueError):
            self.gen._build_body({"id": "settings.listView", "kind": "scroll"},
                                 0, False)


class GenTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.m = load("tools/gen/uitest/ui_case_gen.py", "gen_t")

    def step(self, **kw):
        s = {"id": "gate.enable", "widget": "switch", "kind": "tap",
             "rel": {"x": 0.1, "y": 0.1, "w": 0.1, "h": 0.05}}
        s.update(kw)
        return s

    def test_repeat_replayed_each_time(self):
        body = self.m._build_body(self.step(repeat=3), 0, False)
        self.assertIn("i0 < 3", body)

    def test_unknown_kind_and_raw_slider(self):
        with self.assertRaises(ValueError):
            self.m._build_body(self.step(kind="swipe"), 0, False)
        with self.assertRaises(ValueError):
            self.m._build_body(self.step(widget="rawSlider"), 0, False)

    def test_locale_from_env_passed_to_pump(self):
        spec = {
            "scenario": "scene", "session": "s", "collectedAt": "now",
            "env": {"dpr": 1.0, "logicalSize": {"w": 1280, "h": 860},
                    "locale": "en"},
            "steps": [self.step()],
        }
        rendered, _ = self.m.render_spec(spec, "loc")
        self.assertIn("locale: 'en'", rendered)

    def test_target_platform_from_env_os(self):
        spec = {
            "scenario": "scene", "session": "s", "collectedAt": "now",
            "env": {"dpr": 1.0, "logicalSize": {"w": 1280, "h": 860},
                    "os": "Windows 10 Pro"},
            "steps": [self.step()],
        }
        rendered, _ = self.m.render_spec(spec, "win")
        self.assertIn("targetPlatform: TargetPlatform.windows", rendered)


class ParamStateAssertionTest(unittest.TestCase):
    """M-12：录制带 param 的控件在回放后必须断言模型状态确实发生变化。"""

    @classmethod
    def setUpClass(cls):
        cls.collect = load("tools/gen/uitest/ui_trace_collect.py", "collect_p_t")
        cls.gen = load("tools/gen/uitest/ui_case_gen.py", "gen_p_t")

    def stats(self):
        return {"skipped_no_id": 0, "skipped_no_geo": 0,
                "skipped_bad_rect": 0, "merged_repeats": 0,
                "merged_drags": 0, "has_header": False}

    def step(self, **kw):
        s = {"id": "param.gate.enable", "widget": "auraSwitch", "kind": "tap",
             "rel": {"x": 0.1, "y": 0.1, "w": 0.1, "h": 0.05}}
        s.update(kw)
        return s

    def test_collect_preserves_param_and_ignores_empty(self):
        row = hit("2026-12-12T00:00:00", cid="param.gate.enable",
                  value=True, widget="auraSwitch")
        row["data"]["param"] = "gate.enable"
        steps = self.collect.build_steps([row], self.stats())
        self.assertEqual(steps[0]["param"], "gate.enable")

        empty = hit("2026-12-12T00:00:01", cid="param.gate.enable",
                    value=False, widget="auraSwitch")
        empty["data"]["param"] = ""
        steps = self.collect.build_steps([empty], self.stats())
        self.assertNotIn("param", steps[0])

    def test_gen_emits_expect_param_value_for_tap(self):
        body = self.gen._build_body(
            self.step(param="gate.enable", valueFrom=True, lastValue=True),
            0, False)
        self.assertIn("expectParamValue(", body)
        self.assertIn("'gate.enable'", body)
        self.assertIn("true,", body)
        self.assertIn("步骤 1 操作后模型参数 gate.enable 未变为录制值", body)
        self.assertNotIn("readParamValue", body)

    def test_gen_emits_preset_and_expect_param_value_for_drag(self):
        body = self.gen._build_body(
            self.step(id="param.gate.threshold", widget="slider", kind="drag",
                      param="gate.threshold", valueFrom=-60.0, valueTo=-30.0,
                      lastValue=-30.0, dragSamples=3),
            0, False)
        self.assertIn("setParamValue(model, 'gate.threshold', -60.0);", body)
        self.assertIn("expectParamValue(", body)
        self.assertIn("'gate.threshold'", body)
        self.assertIn("-30.0,", body)
        self.assertIn("步骤 1 操作后模型参数 gate.threshold 未变为录制值", body)
        self.assertNotIn("expectParamChanged(", body)
        self.assertLess(body.index("setParamValue("),
                        body.index("await dragControl("))

    def test_gen_slider_tap_falls_back_to_change_assertion(self):
        body = self.gen._build_body(
            self.step(id="param.gate.threshold", widget="slider",
                      param="gate.threshold", valueFrom=-30.0,
                      lastValue=-30.0),
            0, False)
        self.assertIn("expectParamChanged(", body)
        self.assertNotIn("expectParamValue(", body)
        self.assertNotIn("setParamValue(", body)

    def test_gen_drag_without_value_to_falls_back_to_change_assertion(self):
        body = self.gen._build_body(
            self.step(id="param.gate.threshold", widget="slider", kind="drag",
                      param="gate.threshold", valueFrom=-60.0,
                      dragSamples=3),
            0, False)
        self.assertIn("setParamValue(model, 'gate.threshold', -60.0);", body)
        self.assertIn("expectParamChanged(", body)
        self.assertNotIn("expectParamValue(", body)

    def test_gen_repeat_switch_expected_value_uses_parity(self):
        even = self.gen._build_body(
            self.step(param="gate.enable", repeat=4,
                      valueFrom=False, lastValue=False),
            0, False)
        self.assertIn("expectParamValue(", even)
        self.assertIn("true,", even)
        odd = self.gen._build_body(
            self.step(param="gate.enable", repeat=3,
                      valueFrom=False, lastValue=False),
            0, False)
        self.assertIn("expectParamValue(", odd)
        self.assertIn("false,", odd)

    def test_gen_emits_change_assertion_without_recorded_value(self):
        body = self.gen._build_body(
            self.step(param="gate.enable", valueFrom=None, lastValue=None),
            0, False)
        self.assertIn("expectParamChanged(", body)

    def test_gen_skips_state_assertion_without_param(self):
        no_param = self.gen._build_body(
            self.step(valueFrom=True, lastValue=True), 0, False)
        self.assertNotIn("expectParamChanged(", no_param)
        self.assertNotIn("readParamValue", no_param)

    def test_gen_repeat_asserts_each_tap(self):
        body = self.gen._build_body(
            self.step(param="gate.enable", repeat=3), 0, False)
        self.assertIn("i0 < 3", body)
        self.assertIn("final before0 = readParamValue(model, 'gate.enable');", body)
        self.assertEqual(body.count("expectParamChanged("), 1)
        self.assertLess(body.index("final before0"),
                        body.index("expectParamChanged("))

    def test_gen_rejects_non_string_param(self):
        with self.assertRaises(ValueError):
            self.gen._build_body(self.step(param=123), 0, False)

    def test_gen_pre_sets_switch_initial_state_from_first_hit(self):
        spec = {
            "scenario": "scene", "session": "s", "collectedAt": "now",
            "env": {"dpr": 1.0, "logicalSize": {"w": 1280, "h": 860}},
            "steps": [
                self.step(id="param.deesser.enable", param="deesser.enable",
                          valueFrom=False, lastValue=False),
                self.step(id="param.deesser.enable", param="deesser.enable",
                          valueFrom=True, lastValue=True),
                self.step(id="param.gate.enable", param="gate.enable",
                          valueFrom=True, lastValue=True),
            ],
        }
        rendered, _ = self.gen.render_spec(spec, "init")
        self.assertIn("setParamValue(model, 'deesser.enable', true);", rendered)
        self.assertIn("setParamValue(model, 'gate.enable', false);", rendered)
        self.assertEqual(
            rendered.count("setParamValue(model, 'deesser.enable'"), 1)
        self.assertLess(
            rendered.index("setParamValue(model, 'deesser.enable'"),
            rendered.index("await ensureAuraTestPage("))


if __name__ == "__main__":
    unittest.main(verbosity=2)
