#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""abi_consistency 回归测试（TLS-02/03/05/06）。

python3 tools/tests/test_abi_consistency.py
"""
import importlib.util
import pathlib
import subprocess
import sys
import tempfile
import unittest

SRC = pathlib.Path(__file__).resolve().parents[1] / "gates" / "abi_consistency.py"
spec = importlib.util.spec_from_file_location("abi_consistency", SRC)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class StripComments(unittest.TestCase):
    def test_string_with_comment_markers_consumed(self):
        text = 'const char* s = "//x"; int auradsp_a(void);\n'
        out = mod.strip_c_comments(text)
        self.assertIn("auradsp_a", out)
        self.assertNotIn("//x", out)  # 字符串内容被清空，不冒充注释/声明

    def test_comment_decl_removed(self):
        text = "/* int auradsp_fake(void); */\nint auradsp_real(void);\n"
        out = mod.strip_c_comments(text)
        self.assertNotIn("auradsp_fake", out)
        self.assertIn("auradsp_real", out)

    def test_line_comment_after_string(self):
        text = 'const char* s = "a\\"b"; // int auradsp_fake(void);\n'
        out = mod.strip_c_comments(text)
        self.assertNotIn("auradsp_fake", out)


class ParseHeader(unittest.TestCase):
    def _parse(self, text):
        with tempfile.TemporaryDirectory() as td:
            p = pathlib.Path(td) / "h.h"
            p.write_text(text, encoding="utf-8")
            return mod.parse_header(p)

    def test_comment_decl_not_registered(self):
        decls = self._parse(
            "/* int auradsp_fake(int a); */\nint auradsp_real(void);\n")
        self.assertEqual(decls, {"auradsp_real": 0})

    def test_conflicting_duplicate_raises(self):
        with self.assertRaises(ValueError):
            self._parse("int auradsp_a(int x);\nint auradsp_a(int x, int y);\n")


class BridgeHeader(unittest.TestCase):
    def _parse(self, text):
        with tempfile.TemporaryDirectory() as td:
            p = pathlib.Path(td) / "b.h"
            p.write_text(text, encoding="utf-8")
            return mod.parse_bridge_header(p)

    def test_inline_call_not_declaration(self):
        decls = self._parse(
            "int asio_real(int a);\n"
            "static inline int helper(void) { return asio_fake(1); }\n")
        self.assertIn("asio_real", decls)
        self.assertNotIn("asio_fake", decls)


FIELD = "stage_ch_" + "levels"  # 动态拼名，避免本测试文件被 M1 自命中


class VizMirrorCriterion(unittest.TestCase):
    def test_from_import_structure(self):
        text = ("from ctypes import Structure, c_float\n"
                "class VizFrame(Structure):\n"
                "    _fields_ = [('%s', c_float * 8)]\n" % FIELD)
        self.assertTrue(mod.defines_viz_frame(text))

    def test_dynamic_assignment(self):
        text = "VizFrame._fields_ = [('%s', c_float)]\n" % FIELD
        self.assertTrue(mod.defines_viz_frame(text))

    def test_list_form(self):
        text = "_fields_ = list([('%s', c_float)])\n" % FIELD
        self.assertTrue(mod.defines_viz_frame(text))

    def test_bracket_in_string(self):
        text = ("_fields_ = [('note', ']'), "
                "('%s', c_float)]\n" % FIELD)
        self.assertTrue(mod.defines_viz_frame(text))

    def test_mention_only_not_flagged(self):
        text = "# stage_ch_levels is a field name\nx = 'stage_ch_levels'\n"
        self.assertFalse(mod.defines_viz_frame(text))


class CliArgs(unittest.TestCase):
    def _run(self, *args):
        return subprocess.run([sys.executable, str(SRC), *args],
                              capture_output=True, text=True,
                              encoding="utf-8", errors="replace",
                              timeout=120)

    def test_both_only_rejected(self):
        r = self._run("--viz-only", "--bridges-only")
        self.assertNotEqual(r.returncode, 0)

    def test_unknown_arg_rejected(self):
        r = self._run("--bogus")
        self.assertNotEqual(r.returncode, 0)


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
