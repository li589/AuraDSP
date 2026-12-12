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
        cls.m = load("tools/build/windows/perf_regression.py", "perf_t")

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

    def test_intervening_event_breaks_merge(self):
        m = self.m
        rows = [hit("2026-12-12T00:00:00"),
                {"ts": "2026-12-12T00:00:00.500", "action": "nav",
                 "data": {}},
                hit("2026-12-12T00:00:01")]
        steps = m.build_steps(rows, self.stats())
        self.assertEqual(len(steps), 2)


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


if __name__ == "__main__":
    unittest.main(verbosity=2)
