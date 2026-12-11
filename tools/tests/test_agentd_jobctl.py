#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""agentd/jobctl 回归测试（TLS-74/75/76/77/81/82/84/86）。

python3 tools/tests/test_agentd_jobctl.py
"""
import importlib.util
import json
import math
import os
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

BASE = pathlib.Path(__file__).resolve().parents[1] / "remote" / "agentd"


def load(name):
    spec = importlib.util.spec_from_file_location(name, BASE / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


agentd = load("agentd")
jobctl = load("jobctl")


class ValidateSpec(unittest.TestCase):
    def test_good(self):
        self.assertIsNone(agentd.validate_spec(
            {"id": "job-1", "cmd": ["echo", "hi"], "timeout_s": 60}))

    def test_non_dict(self):
        self.assertIsNotNone(agentd.validate_spec([1, 2]))
        self.assertIsNotNone(agentd.validate_spec("x"))

    def test_timeout_string_nan_inf_negative(self):
        for bad in ("abc", math.nan, math.inf, -5, 0, True):
            self.assertIsNotNone(agentd.validate_spec(
                {"id": "j", "cmd": ["x"], "timeout_s": bad}), repr(bad))

    def test_cmd_must_be_str_argv(self):
        for bad in ("echo hi", [], [1, 2], None):
            self.assertIsNotNone(agentd.validate_spec(
                {"id": "j", "cmd": bad}), repr(bad))

    def test_bad_id_and_env(self):
        self.assertIsNotNone(agentd.validate_spec(
            {"id": "../evil", "cmd": ["x"]}))
        self.assertIsNotNone(agentd.validate_spec(
            {"id": "j", "cmd": ["x"], "env": {"A": 1}}))


class DuplicateReject(unittest.TestCase):
    def test_duplicate_does_not_overwrite_status(self):
        with tempfile.TemporaryDirectory() as td:
            root = pathlib.Path(td)
            d = agentd.Agentd(root)
            d.prepare()
            run = root / "runs" / "job-1"
            run.mkdir(parents=True)
            (run / "status.json").write_text(json.dumps(
                {"id": "job-1", "state": "running"}), encoding="utf-8")
            spec_path = root / "inbox" / "dup.json"
            spec_path.write_text(json.dumps(
                {"id": "job-1", "cmd": ["echo"]}), encoding="utf-8")
            d._start_one(spec_path)
            st = json.loads((run / "status.json").read_text(encoding="utf-8"))
            self.assertEqual(st["state"], "running")  # 原任务状态未被覆写
            self.assertFalse(spec_path.exists())       # 新 spec 已移走


class PidAlive(unittest.TestCase):
    def test_permission_error_means_alive(self):
        if os.name == "nt":
            self.skipTest("posix only")
        with mock.patch("os.kill", side_effect=PermissionError):
            self.assertTrue(agentd.pid_alive(12345))

    def test_no_such_process(self):
        if os.name == "nt":
            self.skipTest("posix only")
        with mock.patch("os.kill", side_effect=ProcessLookupError):
            self.assertFalse(agentd.pid_alive(12345))

    def test_non_int_pid(self):
        self.assertFalse(agentd.pid_alive("123"))  # type: ignore[arg-type]


class JobctlValidation(unittest.TestCase):
    def test_job_id(self):
        self.assertTrue(jobctl.valid_job_id("20261209-120000-ab12cd"))
        for bad in ("../etc", "-oProxyCommand=x", "a/b", "", "a b"):
            self.assertFalse(jobctl.valid_job_id(bad), bad)

    def test_host(self):
        self.assertTrue(jobctl.valid_host("li-kali"))
        self.assertTrue(jobctl.valid_host("user@host.example"))
        for bad in ("-oProxyCommand=touch /tmp/x", "--help", "a;b", "a b",
                    ""):
            self.assertFalse(jobctl.valid_host(bad), bad)

    def test_root(self):
        self.assertTrue(jobctl.valid_root("agentd"))
        self.assertTrue(jobctl.valid_root("work/agentd"))
        for bad in ("../etc", "/abs", "a;rm -rf", "a b", "", "a/../b"):
            self.assertFalse(jobctl.valid_root(bad), bad)

    def test_submit_rejects_bad_spec_id(self):
        class FakeT:
            def put(self, *a):
                raise AssertionError("must not put")
            def fetch_text(self, *a):
                return None
        with tempfile.TemporaryDirectory() as td:
            jf = pathlib.Path(td) / "job.json"
            jf.write_text(json.dumps({"id": "../evil", "cmd": ["x"]}),
                          encoding="utf-8")
            args = mock.Mock(job_file=str(jf), cmd=[], tag=None, cwd=None,
                             timeout=None)
            self.assertEqual(jobctl.cmd_submit(FakeT(), args), 1)

    def test_submit_job_file_and_cmd_mutually_exclusive(self):
        class FakeT:
            def put(self, *a):
                raise AssertionError("must not put")
            def fetch_text(self, *a):
                return None
        with tempfile.TemporaryDirectory() as td:
            jf = pathlib.Path(td) / "job.json"
            jf.write_text(json.dumps({"id": "j1", "cmd": ["x"]}),
                          encoding="utf-8")
            args = mock.Mock(job_file=str(jf), cmd=["echo"], tag=None,
                             cwd=None, timeout=None)
            self.assertEqual(jobctl.cmd_submit(FakeT(), args), 1)

    def test_submit_non_dict_spec(self):
        class FakeT:
            def put(self, *a):
                raise AssertionError("must not put")
            def fetch_text(self, *a):
                return None
        with tempfile.TemporaryDirectory() as td:
            jf = pathlib.Path(td) / "job.json"
            jf.write_text("[1,2]", encoding="utf-8")
            args = mock.Mock(job_file=str(jf), cmd=[], tag=None, cwd=None,
                             timeout=None)
            self.assertEqual(jobctl.cmd_submit(FakeT(), args), 1)

    def test_dashdash_only_for_submit(self):
        # 非 submit 子命令的尾随 -- 参数不得被吞：argparse 报错退出
        with self.assertRaises(SystemExit) as cm:
            jobctl.main(["status", "somehost", "job1", "--", "extra"])
        self.assertNotEqual(cm.exception.code, 0)


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
