#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""push_via_api 回归测试（TLS-38 分支一致性与自愈对齐守卫）。

纯函数层测试，不触网络与真实仓库：
python3 tools/tests/test_push_via_api.py
"""
import importlib.util
import pathlib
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


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
