#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""test_smoke_runner.py — runner.py smoke 结果语义回归（T14，2026-12-17）。

测试门禁复审 finding-1：runner 曾把「整脚本跳过（rc=0）」计 PASS，并在
PASS+SKIP 混合时仍打印 `ALL SMOKE TESTS PASSED [100%]`。本文件用替身
smoke 与 monkeypatch 钉住决策表，不跑真引擎、不碰音频：

  * rc=0 -> PASS；rc=2 -> SKIP（不计 passed）；其它非零 -> FAIL；
  * 超时优先于 rc=2；
  * PASS+SKIP 混合不得写 `[100%]`；全 SKIP 返回 2；空选择不得全绿；
  * strict 模式把 rc=2 判 FAIL，但不影响平台不支持造成的 SKIP；
  * runner 不解析自由文本（只打印 SKIP 的 rc=0 脚本仍计 PASS，证明必须
    由脚本自己迁移退出码，不能靠 runner 猜）。

用法：python tools/tests/test_smoke_runner.py
"""
import contextlib
import importlib.util
import io
import os
import pathlib
import tempfile
import unittest

TOOLS = pathlib.Path(__file__).resolve().parents[1]
ROOT = TOOLS.parent
spec = importlib.util.spec_from_file_location(
    "smoke_runner_under_test", ROOT / "test" / "runner.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class SmokeRunnerContract(unittest.TestCase):
    """runner 的 PASS/SKIP/FAIL 决策表与汇总文案。"""

    def setUp(self):
        self.td = tempfile.TemporaryDirectory()
        self.smoke_dir = pathlib.Path(self.td.name)
        self.files = {}

        saved = {}
        names = ("SMOKE_DIR", "smoke_files", "_run_timed", "_progress_ui",
                 "required_platform", "platform_supported",
                 "CURRENT_PLATFORM", "EXCLUSIVE_SMOKES")
        for n in names:
            saved[n] = getattr(runner, n)
        self._saved = saved

        runner.SMOKE_DIR = str(self.smoke_dir)
        runner.smoke_files = []
        runner._progress_ui = lambda *a, **k: None
        runner.required_platform = lambda sf: "windows"
        runner.platform_supported = lambda req: True
        runner.CURRENT_PLATFORM = "windows"
        runner.EXCLUSIVE_SMOKES = frozenset()

        # 替身执行：按文件名查 rc；缺省 rc=0，支持超时标志。
        self.rc_map = {}
        self.timeout_map = {}

        def fake_run_timed(cmd, timeout_s, cwd=None):
            name = os.path.basename(cmd[-1])
            return self.rc_map.get(name, 0), self.timeout_map.get(name, False)

        runner._run_timed = fake_run_timed

    def tearDown(self):
        for n, v in self._saved.items():
            setattr(runner, n, v)
        self.td.cleanup()

    # --- helpers -----------------------------------------------------
    def _add(self, files):
        """files: {name: script_text}；脚本不会真的执行（替身）。"""
        runner.smoke_files = []
        for name, body in files.items():
            (self.smoke_dir / name).write_text(body, encoding="utf-8")
            self.files[name] = body
        runner.smoke_files = list(files)

    def _run(self, **kwargs):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = runner.run_smoke_tests(**kwargs)
        return rc, out.getvalue()

    # --- cases -------------------------------------------------------
    def test_pass_only(self):
        self._add({"a.py": "", "b.py": ""})
        rc, text = self._run()
        self.assertEqual(rc, 0)
        self.assertIn("ALL SMOKE TESTS PASSED [100%]", text)
        self.assertNotIn("WITH SKIPS", text)
        self.assertNotIn("SKIPPED (env)", text)

    def test_all_env_skip_returns_two(self):
        self._add({"a.py": ""})
        self.rc_map["a.py"] = 2
        rc, text = self._run()
        self.assertEqual(rc, 2, "全跳过必须返回 2，不能返回 0")
        self.assertIn("ALL SMOKE TESTS SKIPPED", text)
        self.assertNotIn("PASSED", text)
        self.assertIn("PASS 0 | SKIP 1 | FAIL 0", text)
        self.assertIn("SKIPPED (env): a.py", text)

    def test_mixed_pass_and_env_skip_no_100_percent(self):
        self._add({"a.py": "", "b.py": ""})
        self.rc_map["b.py"] = 2
        rc, text = self._run()
        self.assertEqual(rc, 0, "非 strict 模式下环境跳过不应阻断")
        self.assertIn("ALL SMOKE TESTS PASSED WITH SKIPS", text)
        self.assertNotIn("[100%]", text, "PASS+SKIP 混合不得宣称 100%")
        self.assertIn("PASS 1 | SKIP 1 | FAIL 0", text)
        self.assertIn("SKIPPED (env): b.py", text)

    def test_platform_skip_breakdown(self):
        self._add({"win.py": "", "any.py": ""})
        # 让 win.py 在平台过滤时被跳过
        runner.required_platform = lambda sf: (
            "windows" if sf == "win.py" else "any")
        runner.platform_supported = lambda req: req != "windows"
        runner.CURRENT_PLATFORM = "linux"
        rc, text = self._run()
        self.assertEqual(rc, 0)
        self.assertIn("ALL SMOKE TESTS PASSED WITH SKIPS", text)
        self.assertNotIn("[100%]", text)
        self.assertIn("SKIPPED (platform): win.py", text)

    def test_failure_returns_one(self):
        self._add({"a.py": ""})
        self.rc_map["a.py"] = 1
        rc, text = self._run()
        self.assertEqual(rc, 1)
        self.assertIn("SOME SMOKE TESTS FAILED", text)
        self.assertNotIn("ALL SMOKE TESTS PASSED", text)

    def test_timeout_beats_skip_code(self):
        """超时优先于 rc=2：不能把超时误计为 SKIP。"""
        self._add({"a.py": ""})
        self.rc_map["a.py"] = 2
        self.timeout_map["a.py"] = True
        rc, text = self._run()
        self.assertEqual(rc, 1)
        self.assertIn("[FAIL] a.py timeout", text)

    def test_unknown_nonzero_is_fail(self):
        """rc=3/77 等（含「必跑未执行」）一律 FAIL，不能滑向 SKIP。"""
        for rc_value in (3, 77):
            self._add({"a.py": ""})
            self.rc_map["a.py"] = rc_value
            rc, text = self._run()
            self.assertEqual(rc, 1, f"rc={rc_value} 必须判失败")
            self.assertIn(f"returned code {rc_value}", text)

    def test_strict_makes_env_skip_fail(self):
        self._add({"a.py": "", "b.py": ""})
        self.rc_map["b.py"] = 2
        rc, text = self._run(strict_env_skip=True)
        self.assertEqual(rc, 1)
        self.assertIn("strict", text)
        self.assertNotIn("SKIPPED (env)", text)

    def test_strict_ignores_platform_skip(self):
        self._add({"win.py": "", "any.py": ""})
        runner.required_platform = lambda sf: (
            "windows" if sf == "win.py" else "any")
        runner.platform_supported = lambda req: req != "windows"
        runner.CURRENT_PLATFORM = "linux"
        rc, text = self._run(strict_env_skip=True)
        self.assertEqual(rc, 0,
                         "平台不支持是宿主机事实，strict 不应误判失败")
        self.assertIn("WITH SKIPS", text)

    def test_empty_selection_is_not_green(self):
        runner.smoke_files = []
        rc, text = self._run(only=[])
        self.assertEqual(rc, 1)
        self.assertIn("NO SMOKE TESTS SELECTED", text)
        self.assertNotIn("PASSED", text)

    def test_missing_registered_file_is_fail(self):
        self._add({"gone.py": ""})
        (self.smoke_dir / "gone.py").unlink()
        runner.smoke_files = ["gone.py"]
        rc, text = self._run()
        self.assertEqual(rc, 1)
        self.assertIn("File not found", text)
        self.assertNotIn("PASSED", text)

    def test_runner_does_not_parse_free_text_skip(self):
        """负向契约：只打印 SKIP 但 rc=0 的脚本仍计 PASS。

        runner 不解析 stdout——这类脚本必须自己迁移退出码，否则由
        smoke_skip_contract 的源码契约拦下。
        """
        self._add({"a.py": ""})
        rc, text = self._run()
        self.assertEqual(rc, 0)
        self.assertIn("[PASS] a.py", text)
        # 同一批里若有真 rc=2，则走 SKIP 分支：
        self._add({"a.py": ""})
        self.rc_map["a.py"] = 2
        rc2, text2 = self._run()
        self.assertEqual(rc2, 2)
        self.assertIn("[SKIP] a.py (rc=2)", text2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
