#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""run.py 自身回归：注册表完整性、平台门禁、命令组装、日志落位。

重点钉三件事（都是重构最容易悄悄破坏的契约）：
  1. 注册表里的每个 path 都真实存在（注册即真相，防漂移）；
  2. name 唯一（否则 find() 返回第一个，重名工具静默失效）；
  3. 命令组装按 interpreter 正确分派（pwsh / bash / python）。

python3 tools/tests/test_run_registry.py
"""
import importlib.util
import json
import pathlib
import sys
import unittest

TOOLS = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("run", TOOLS / "run.py")
run = importlib.util.module_from_spec(spec)
spec.loader.exec_module(run)


class RegistryIntegrity(unittest.TestCase):
    def setUp(self):
        self.reg = run.load_registry()

    def test_every_path_exists(self):
        """注册项的 path 必须存在——否则 run.py 调用时才发现，属延迟失败。"""
        missing = []
        for t in self.reg["tools"]:
            p = (TOOLS / t["path"]).resolve()
            if not p.is_file():
                missing.append(f"{t['name']} -> {t['path']}")
        self.assertEqual(missing, [], "注册表与磁盘漂移：" + "; ".join(missing))

    def test_names_unique(self):
        names = [t["name"] for t in self.reg["tools"]]
        dup = {n for n in names if names.count(n) > 1}
        self.assertEqual(dup, set(), f"重名工具会静默取第一条：{dup}")

    def test_required_fields(self):
        for t in self.reg["tools"]:
            for f in ("name", "path", "group", "desc", "platforms",
                      "interpreter", "kind"):
                self.assertIn(f, t, f"{t.get('name')} 缺字段 {f}")

    def test_platforms_declared(self):
        for t in self.reg["tools"]:
            for p in t["platforms"]:
                self.assertIn(p, ("win", "linux", "mac"),
                              f"{t['name']} 平台名非法：{p}")

    def test_gate_group_nonempty(self):
        gates = [t for t in self.reg["tools"] if t["group"] == "gate"]
        self.assertGreater(len(gates), 0, "gate 组为空会让 gate all 形同虚设")

    def test_generated_artifact_freshness_gates_registered(self):
        """缺口#17：gen 组的生成器各自已有 --check，但 `gate all` 只跑 gate 组。
        生成器若不同时以 gate 身份登记，改引擎源码后忘重生不会在任何静态
        门禁判红（param_defaults_contract.g.dart 已三次陈旧）。"""
        for path in ("gen/gen_param_contract.py", "gen/gen_apo_param_layout.py"):
            gates = [t for t in self.reg["tools"]
                     if t["path"] == path and t["group"] == "gate"]
            self.assertTrue(gates, f"{path} 没有 gate 组登记，生成物陈旧不会判红")
            for t in gates:
                self.assertEqual(t.get("check_args"), ["--check"],
                                 f"{t['name']} 缺 check_args：gate 会走生成分支写盘")


class CommandAssembly(unittest.TestCase):
    def test_pwsh_dispatch(self):
        cmd = run.command_for({"interpreter": "pwsh"}, pathlib.Path("x.ps1"))
        self.assertEqual(cmd[0], "pwsh")
        self.assertIn("-File", cmd)

    def test_bash_dispatch(self):
        cmd = run.command_for({"interpreter": "bash"}, pathlib.Path("x.sh"))
        self.assertEqual(cmd[0], "bash")

    def test_python_dispatch(self):
        cmd = run.command_for({"interpreter": "python"}, pathlib.Path("x.py"))
        self.assertTrue(cmd[0].endswith(("python", "python3", ".exe")))

    def test_platform_mismatch_exits(self):
        """平台不匹配必须明确拒绝，不能放行让脚本神秘失败。"""
        other = "linux" if run.PLATFORM != "linux" else "win"
        with self.assertRaises(SystemExit) as ctx:
            run.check_platform({"name": "x", "platforms": [other]})
        self.assertIn("不支持当前平台", str(ctx.exception.code))


if __name__ == "__main__":
    sys.exit(0 if unittest.main(exit=False).result.wasSuccessful() else 1)
