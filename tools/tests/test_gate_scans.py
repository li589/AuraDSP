#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""门禁扫描器回归测试（TLS-26/27/31/46）。

python3 tools/tests/test_gate_scans.py
"""
import importlib.util
import pathlib
import sys
import unittest

BIN = pathlib.Path(__file__).resolve().parents[1] / "gates"


def load(name):
    spec = importlib.util.spec_from_file_location(name, BIN / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


sw = load("dart_swallow_scan")
pi = load("patch_id_scan")
dm = load("dist_manifest")


class SwallowScan(unittest.TestCase):
    def _viol(self, src):
        sites = sw.analyze_source(src)
        return [v for s in sites for v in s["violations"]]

    def test_nested_block_comment(self):
        src = ("/* outer /* inner */ still comment\n"
               "catch (_) {} */\n"
               "void f() { try { g(); } catch (e) { swallow(e); } }\n")
        sites = sw.analyze_source(src)
        self.assertEqual(len(sites), 1)  # 注释里的 catch 不算

    def test_lazy_reason_rejected(self):
        src = "void f() { try { g(); } catch (_) { /* swallow: ok ok ok */ } }"
        self.assertTrue(any("R4" in v for v in self._viol(src)))

    def test_marker_must_be_comment(self):
        src = ("void f() { try { g(); } catch (_) "
               "{ var s = 'swallow: cleanup path is safe here'; } }")
        self.assertTrue(self._viol(src))

    def test_xswallow_not_logging(self):
        src = "void f() { try { g(); } catch (e) { xswallow(e); } }"
        sites = sw.analyze_source(src)
        self.assertEqual(sites[0]["logged"], [])

    def test_loop_implicit_next_round(self):
        src = ("void f() { while (true) { try { g(); } "
               "catch (e) { } } }")
        self.assertTrue(any("R2" in v for v in self._viol(src)))

    def test_loop_finally_path(self):
        src = ("void f() { while (true) { try { g(); } "
               "catch (e) { swallow(e); } finally { h(); } } }")
        self.assertTrue(any("R2" in v for v in self._viol(src)))

    def test_loop_with_throttled_ok(self):
        src = ("void f() { while (true) { try { g(); } "
               "catch (e) { swallowThrottled(e); } } }")
        self.assertEqual(self._viol(src), [])

    def test_loop_return_fallback_not_shell(self):
        src = ("int f() { while (true) { try { return g(); } "
               "catch (e) { return -1; } } }")
        self.assertFalse(any("R2" in v for v in self._viol(src)))


class PatchId(unittest.TestCase):
    def test_four_digit_not_truncated(self):
        num, alias, viol = pi.evaluate(" P-1234", {"P-123"})
        self.assertTrue(viol)  # 不得识别为 P-123 蒙混

    def test_normal_id(self):
        num, alias, viol = pi.evaluate(" P-018 B1-c", {"P-018"})
        self.assertEqual((num, alias, viol), ("P-018", "B1-c", []))

    def test_alias_punctuation_normalized(self):
        # 别名带标点不得绕 G3：B1-c. 与 B1-c 视为同一别名
        self.assertEqual(pi.alias_of(" P-018 B1-c."), "B1-c")
        self.assertEqual(pi.alias_of(" P-018 (B1-c)"), "B1-c")


class DistManifest(unittest.TestCase):
    def test_versioned_so(self):
        self.assertTrue(dm.is_artifact("libprojectM-4.so.4"))
        self.assertTrue(dm.is_artifact("libfoo.so.1.2.3"))

    def test_notes_txt_not_artifact(self):
        self.assertFalse(dm.is_artifact("plugin_host_notes.txt"))

    def test_plugin_host_binary(self):
        self.assertTrue(dm.is_artifact("plugin_host_x86.exe"))
        self.assertTrue(dm.is_artifact("plugin_host_linux"))


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
