# -*- coding: utf-8 -*-
"""test_engine_artifact — 引擎产物解析与 require_engine_lib 守卫（C3，2026-12-20）。

require_engine_lib 是「整脚本依赖引擎」冒烟的统一守卫：缺失 → SKIP + 退出 2。
这里用临时目录夹具钉住三条口径（真相源优先 / 副本回落 / 缺失 SKIP），
以及「env 显式错位是配置错误 → 退出 1，不得被 SKIP 吞掉」。
"""
import contextlib
import io
import os
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "test"))
import engine_artifact as EA  # noqa: E402


class RequireEngineLib(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="auradsp_ea_")
        self.root = pathlib.Path(self.tmp.name)
        env = mock.patch.dict(os.environ)
        env.start()
        os.environ.pop("AURADSP_ENGINE_DLL", None)
        self.addCleanup(env.stop)
        self.addCleanup(self.tmp.cleanup)
        self.platform = EA.current_platform()
        if self.platform not in ("windows", "linux"):
            self.skipTest("本平台无引擎产物定义")

    def truth(self):
        return pathlib.Path(EA.engine_lib_path(str(self.root), self.platform))

    def copy(self):
        return pathlib.Path(EA.binaries_path(EA.engine_lib_name(self.platform),
                                              str(self.root), self.platform))

    @staticmethod
    def touch(path):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"MZ")
        return str(path)

    def run_require(self):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            try:
                return ("ok", EA.require_engine_lib(root=str(self.root)), out.getvalue())
            except SystemExit as exc:
                return ("exit", exc.code, out.getvalue())

    def test_truth_source_wins(self):
        truth = self.touch(self.truth())
        self.touch(self.copy())
        kind, value, out = self.run_require()
        self.assertEqual(kind, "ok")
        self.assertEqual(os.path.normcase(value), os.path.normcase(truth))
        self.assertIn("[artifact] engine:", out)

    def test_falls_back_to_copy(self):
        copy = self.touch(self.copy())
        kind, value, out = self.run_require()
        self.assertEqual(kind, "ok")
        self.assertEqual(os.path.normcase(value), os.path.normcase(copy))
        self.assertIn("WARN", out, "回落副本必须告警（副本可能陈旧）")

    def test_missing_skips_with_rc2(self):
        kind, code, out = self.run_require()
        self.assertEqual(kind, "exit")
        self.assertEqual(code, 2, "缺失必须是整脚本 SKIP（rc=2），不得崩溃或 PASS")
        self.assertIn("SKIP", out)
        self.assertIn(EA.engine_lib_name(self.platform), out)

    def test_resolve_returns_none_when_missing(self):
        """对照：resolve_engine_lib 只负责解析（缺失给 None），退出 2 由 require 负责。"""
        self.assertIsNone(EA.resolve_engine_lib(root=str(self.root)))

    def test_explicit_env_mispoint_is_config_error(self):
        self.touch(self.truth())
        os.environ["AURADSP_ENGINE_DLL"] = str(self.root / "nope" / "engine.bin")
        kind, code, out = self.run_require()
        self.assertEqual(kind, "exit")
        self.assertEqual(code, 1, "env 指向不存在的文件是配置错误：FAIL(1)，不得回落副本、不得 SKIP")
        self.assertIn("FAIL", out)
        self.assertNotIn("SKIP", out)


if __name__ == "__main__":
    unittest.main(verbosity=2)
