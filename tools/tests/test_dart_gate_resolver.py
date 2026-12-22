# -*- coding: utf-8 -*-
"""test_dart_gate_resolver — Dart 门禁的 flutter 解析口径（C9 / §6.5，2026-12-20）。

_resolve_flutter：钉版优先；任何降级到 PATH 的路径都必须在 stderr 留下带原因的
WARN（此前 `except Exception: pass` 静默吞掉，CI 外会无声换 SDK）。
用临时 ROOT 下的替身 toolchain.py 走真实导入路径，不碰仓库的钉版配置。
"""
import contextlib
import importlib.util
import io
import pathlib
import tempfile
import unittest
from unittest import mock

GATES = pathlib.Path(__file__).resolve().parents[1] / "gates"

STUB = """
def tool(name):
    return %r
"""
BROKEN = "raise ValueError('bad json')\n"


def load_gate():
    spec = importlib.util.spec_from_file_location("run_dart_tests", GATES / "run_dart_tests.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def resolve(tool_result=None, broken=False, tc_exists=True, which=None):
    """在临时 ROOT 下跑 _resolve_flutter；返回 (结果, stderr)。"""
    gate = load_gate()
    err = io.StringIO()
    with tempfile.TemporaryDirectory(prefix="aura_resolver_") as td:
        root = pathlib.Path(td)
        if tc_exists:
            (root / "tools" / "lib").mkdir(parents=True)
            (root / "tools" / "lib" / "toolchain.py").write_text(
                BROKEN if broken else STUB % (tool_result,), encoding="utf-8")
        table = dict(which or {})

        def fake_which(p):
            # 真实 which 对不存在的路径返回 None；替身按表查，其余交给真实实现
            return table[p] if p in table else __import__("shutil").which(p)

        with mock.patch.object(gate, "ROOT", str(root)), \
                mock.patch.object(gate.shutil, "which", side_effect=fake_which), \
                contextlib.redirect_stderr(err):
            return gate._resolve_flutter(), err.getvalue()


class ResolveFlutter(unittest.TestCase):
    def test_pinned_toolchain_wins_without_warning(self):
        result, err = resolve(tool_result="/pin/flutter.bat",
                              which={"/pin/flutter.bat": "/pin/flutter.bat",
                                     "flutter": "/path/flutter.bat"})
        self.assertEqual(result, "/pin/flutter.bat")
        self.assertEqual(err, "", "走钉版不得打 WARN")

    def test_unresolved_pin_warns_and_falls_back(self):
        result, err = resolve(tool_result=None, which={"flutter": "/path/flutter.bat"})
        self.assertEqual(result, "/path/flutter.bat")
        self.assertIn("WARN", err)
        self.assertIn("钉版未解析到", err)
        self.assertIn("/path/flutter.bat", err)

    def test_broken_pin_config_warns_with_exception_type(self):
        result, err = resolve(broken=True, which={"flutter": "/path/flutter.bat"})
        self.assertEqual(result, "/path/flutter.bat")
        self.assertIn("WARN", err)
        self.assertIn("ValueError", err)
        self.assertIn("bad json", err)

    def test_missing_toolchain_module_warns(self):
        result, err = resolve(tc_exists=False, which={"flutter": "/path/flutter.bat"})
        self.assertEqual(result, "/path/flutter.bat")
        self.assertIn("WARN", err)
        self.assertIn("toolchain.py 不在位", err)

    def test_nothing_on_path_warns_and_returns_none(self):
        result, err = resolve(tool_result=None,
                              which={"flutter": None, "flutter.bat": None})
        self.assertIsNone(result)
        self.assertIn("WARN", err)
        self.assertIn("flutter=None", err)


class QuarantineRegistry(unittest.TestCase):
    """RV22-TLS-12：隔离登记带复核日期/跟踪标注，过期可点名。"""

    def test_every_entry_has_review_date_and_note(self):
        import datetime
        gate = load_gate()
        self.assertTrue(gate.QUARANTINED)
        for path, (review, note) in gate.QUARANTINED.items():
            datetime.date.fromisoformat(review)  # 写坏即红
            self.assertTrue(note.strip(), path)

    def test_overdue_detection(self):
        import datetime
        gate = load_gate()
        self.assertEqual(
            gate.quarantine_overdue(datetime.date(2026, 12, 22)), [])
        overdue = gate.quarantine_overdue(datetime.date(2999, 1, 1))
        self.assertEqual({p for p, _r, _n in overdue},
                         set(gate.QUARANTINED))


if __name__ == "__main__":
    unittest.main(verbosity=2)
