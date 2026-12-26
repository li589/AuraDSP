#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""fetch_via_api 回归测试（TLS-34 父链闭包 / TLS-35 origin 解析）。

纯函数层测试，不触网络与真实仓库：python3 tools/tests/test_fetch_via_api.py
"""
import importlib.util
import pathlib
import sys
import unittest

SRC = pathlib.Path(__file__).resolve().parents[1] / "remote" / "fetch_via_api.py"
spec = importlib.util.spec_from_file_location("fetch_via_api", SRC)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)


class ParseOrigin(unittest.TestCase):
    def test_https(self):
        self.assertEqual(
            mod.parse_origin("https://github.com/li589/AuraDSP.git"),
            ("li589", "AuraDSP"))

    def test_https_no_git_suffix(self):
        self.assertEqual(
            mod.parse_origin("https://github.com/someone/fork"),
            ("someone", "fork"))

    def test_scp_like(self):
        self.assertEqual(
            mod.parse_origin("git@github.com:li589/AuraDSP.git"),
            ("li589", "AuraDSP"))

    def test_ssh_url_with_port(self):
        self.assertEqual(
            mod.parse_origin("ssh://git@github.com:22/li589/AuraDSP.git"),
            ("li589", "AuraDSP"))

    def test_https_with_userinfo_and_port(self):
        self.assertEqual(
            mod.parse_origin("https://user@github.com:443/li589/AuraDSP.git"),
            ("li589", "AuraDSP"))

    def test_git_suffix_only_at_end(self):
        # 路径中段含 .git 不得被误删
        self.assertEqual(
            mod.parse_origin("https://github.com/li589/my.git.repo.git"),
            ("li589", "my.git.repo"))

    def test_unparseable_raises_not_fallback(self):
        for bad in ("", "not a url", "https://github.com/onlyowner",
                    "/local/path/repo.git", "git@github.com:"):
            with self.assertRaises(ValueError, msg=bad):
                mod.parse_origin(bad)


class MissingParents(unittest.TestCase):
    def _c(self, sha, parents):
        return {"sha": sha, "parents": parents}

    def test_closed_when_parent_local(self):
        todo = [self._c("b", ["a"])]
        self.assertEqual(mod.missing_parents(todo, lambda s: s == "a"), [])

    def test_closed_when_parent_collected(self):
        todo = [self._c("c", ["b"]), self._c("b", ["a"])]
        self.assertEqual(mod.missing_parents(todo, lambda s: s == "a"), [])

    def test_merge_second_parent_missing(self):
        todo = [self._c("m", ["a", "x"])]
        self.assertEqual(mod.missing_parents(todo, lambda s: s == "a"), ["x"])

    def test_root_commit_closed(self):
        self.assertEqual(mod.missing_parents([self._c("r", [])],
                                             lambda s: False), [])


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
