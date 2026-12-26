#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""push_via_api 回归测试（TLS-38 分支一致性与自愈对齐守卫）。

纯函数层测试，不触网络与真实仓库：
python3 tools/tests/test_push_via_api.py
"""
import importlib.util
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

SRC = pathlib.Path(__file__).resolve().parents[1] / "remote" / "push_via_api.py"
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


class IgnoredTrackedPrecheck(unittest.TestCase):
    """TLS-38 残余：ignored→tracked 预检（porcelain 查不到 ignored）。"""

    def test_newly_tracked_excludes_current(self):
        self.assertEqual(
            mod.newly_tracked_paths(
                ["a.txt", "gen/out.bin"], ["a.txt"]),
            ["gen/out.bin"])

    def test_newly_tracked_case_insensitive(self):
        # Windows/macOS 上 Foo.txt 与 foo.txt 同文件，不得算新 tracked
        self.assertEqual(
            mod.newly_tracked_paths(["Foo.txt"], ["foo.txt"]), [])

    def test_exact_ignored_conflict_named(self):
        self.assertEqual(
            mod.ignored_tracked_conflicts(
                ["gen/out.bin", "src/main.py"],
                ["gen/out.bin", "build/cache.tmp"]),
            ["gen/out.bin"])

    def test_ignored_dir_prefix_conflict(self):
        # ignored 文件在目标新目录之下 / ignored 路径是目标的父级
        self.assertEqual(
            mod.ignored_tracked_conflicts(
                ["build/tool.exe"], ["build/tool.exe.bak"]),
            [])
        self.assertEqual(
            mod.ignored_tracked_conflicts(
                ["build/sub/tool.exe"], ["build"]),
            ["build/sub/tool.exe"])
        self.assertEqual(
            mod.ignored_tracked_conflicts(
                ["config"], ["config/local.ini"]),
            ["config"])

    def test_case_insensitive_conflict(self):
        self.assertEqual(
            mod.ignored_tracked_conflicts(
                ["Gen/Out.BIN"], ["gen/out.bin"]),
            ["Gen/Out.BIN"])

    def test_no_conflict_when_disjoint(self):
        self.assertEqual(
            mod.ignored_tracked_conflicts(
                ["src/new.py"], ["src/new.py.bak", "other/new.py"]),
            [])

    def test_second_clean_check_blocks_dirty_after_fetch(self):
        # fetch 前干净、fetch 窗口内变脏：第二次复核必须挡住 reset
        self.assertTrue(mod.self_heal_allowed("b", "b", ""))
        self.assertFalse(
            mod.self_heal_allowed("b", "b", "?? fresh.txt\n"))
        self.assertFalse(mod.self_heal_allowed("b", "other", ""))


class IgnoredPrecheckRealRepo(unittest.TestCase):
    """真实 git 仓库验证 ls-tree/ls-files 接线（不触网络）。"""

    def test_ignored_file_colliding_with_new_tracked(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp)
            env = dict(os.environ, GIT_AUTHOR_NAME="t",
                       GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t",
                       GIT_COMMITTER_EMAIL="t@t")

            def git(*args):
                subprocess.check_call(["git"] + list(args), cwd=tmp,
                                      env=env,
                                      stdout=subprocess.DEVNULL,
                                      stderr=subprocess.DEVNULL)

            git("init", "-q")
            (root / ".gitignore").write_text("gen/\n", encoding="utf-8")
            (root / "a.txt").write_text("a", encoding="utf-8")
            git("add", ".gitignore", "a.txt")
            git("commit", "-qm", "base")
            # 目标提交：gen/out.bin 变 tracked
            (root / "gen").mkdir()
            (root / "gen" / "out.bin").write_text("remote", encoding="utf-8")
            git("add", "-f", "gen/out.bin")
            git("commit", "-qm", "track gen")
            target = subprocess.check_output(
                ["git", "rev-parse", "HEAD"], cwd=tmp, text=True,
                encoding="utf-8", errors="replace").strip()
            git("reset", "-q", "--hard", "HEAD~1")
            # 本地 ignored 内容（porcelain 看不见）
            (root / "gen").mkdir(exist_ok=True)
            (root / "gen" / "out.bin").write_text("local", encoding="utf-8")
            self.assertEqual(
                subprocess.check_output(
                    ["git", "status", "--porcelain"], cwd=tmp,
                    text=True, encoding="utf-8", errors="replace"), "")
            old_cwd = os.getcwd()
            os.chdir(tmp)
            try:
                conflicts = mod.ignored_tracked_conflicts(
                    mod.newly_tracked_paths(
                        mod._git_path_list("ls-tree", "-r", "--name-only",
                                           "-z", target),
                        mod._git_path_list("ls-tree", "-r", "--name-only",
                                           "-z", "HEAD")),
                    mod._git_path_list("ls-files", "--others", "--ignored",
                                       "--exclude-standard", "-z"))
            finally:
                os.chdir(old_cwd)
            self.assertEqual(conflicts, ["gen/out.bin"])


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
