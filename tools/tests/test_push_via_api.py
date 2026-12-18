#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""push_via_api 回归测试（TLS-38 分支一致性与自愈对齐守卫）。

纯函数层测试，不触网络与真实仓库：
python3 tools/tests/test_push_via_api.py
"""
import importlib.util
import pathlib
import subprocess
import sys
import unittest

SRC = pathlib.Path(__file__).resolve().parents[1] / "build" / "push_via_api.py"
spec = importlib.util.spec_from_file_location("push_via_api", SRC)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class BranchGuard(unittest.TestCase):
    def test_same_branch_ok(self):
        self.assertEqual(
            mod.guard_branch("feature/linux", "feature/linux"),
            "feature/linux")

    def test_mismatch_rejected(self):
        with self.assertRaises(mod.BranchMismatch):
            mod.guard_branch("main", "feature/linux")

    def test_current_branch_used_when_unspecified(self):
        self.assertEqual(
            mod.guard_branch("", "feature/linux"), "feature/linux")
        self.assertEqual(
            mod.guard_branch(None, "feature/linux"), "feature/linux")


class SelfHealGuard(unittest.TestCase):
    def test_same_clean_branch_allows_reset(self):
        self.assertTrue(
            mod.self_heal_allowed("feature/linux", "feature/linux", ""))

    def test_dirty_tree_blocks_reset(self):
        self.assertFalse(
            mod.self_heal_allowed(
                "feature/linux", "feature/linux", " M file.dart\n"))

    def test_branch_switch_blocks_reset(self):
        self.assertFalse(
            mod.self_heal_allowed("feature/linux", "main", ""))


class GhHttpStatus(unittest.TestCase):
    """RV18-TLS-04：只有 404 是分支不存在，401/限流不得误判。"""

    def _exc(self, stderr):
        return subprocess.CalledProcessError(1, ["gh"], stderr=stderr)

    def test_404(self):
        self.assertEqual(
            mod.gh_http_status(self._exc(b"gh: Not Found (HTTP 404)")), 404)

    def test_401_not_404(self):
        self.assertEqual(
            mod.gh_http_status(
                self._exc(b"gh: Bad credentials (HTTP 401)")), 401)

    def test_network_error_no_status(self):
        self.assertIsNone(
            mod.gh_http_status(self._exc(b"dial tcp: i/o timeout")))

    def test_error_text_decodes(self):
        self.assertIn("HTTP 422", mod.gh_error_text(
            self._exc(b"gh: Validation Failed (HTTP 422)")))

if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
