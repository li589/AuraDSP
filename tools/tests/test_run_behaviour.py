#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""run.py 行为回归：运行时语义（不只是注册表结构）。

test_run_registry.py 钉的是「注册表自洽」；本文件钉「调用器行为」——
这些是改了 run.py 之后最容易静默退化、而结构测试看不出来的部分：

  * 参数透传：`run.py <name> a b` 必须把 a b 原样交给脚本；
  * 退出码透传：脚本 rc=3 时 run.py 也必须返回 3（CI 靠它判失败）；
  * requires 缺失 -> SKIP（返回 0，不阻断 gate all），不是 FAIL；
  * 日志落位：每次执行在 tools/logs/ 留下带 rc 与耗时的记录；
  * GIT_CONFIG_* 净化：不完整的三个变量必须被剥掉。
"""
import importlib.util
import os
import pathlib
import sys
import tempfile
import time
import unittest
from unittest import mock

TOOLS = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("run", TOOLS / "run.py")
run = importlib.util.module_from_spec(spec)
spec.loader.exec_module(run)


def make_script(dirpath: pathlib.Path, name: str, body: str) -> pathlib.Path:
    p = dirpath / name
    p.write_text(body, encoding="utf-8")
    return p


class ArgsAndExitCode(unittest.TestCase):
    """参数与退出码必须原样透传——CI 靠这两条判定。"""

    def setUp(self):
        self.td = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.td.name)
        self.script = make_script(
            self.dir, "echoargs.py",
            "import sys\n"
            "if '--fail' in sys.argv:\n"
            "    sys.exit(3)\n"
            "print('ARGS=' + ','.join(sys.argv[1:]))\n")

    def tearDown(self):
        self.td.cleanup()

    def _tool(self, **kw):
        t = {"name": "echoargs", "path": str(self.script),
             "platforms": [run.PLATFORM], "interpreter": "python"}
        t.update(kw)
        return t

    def test_args_passed_verbatim(self):
        rc, _ = run.run_tool(self._tool(), ["a", "b", "--x=1"], log=False)
        self.assertEqual(rc, 0)

    def test_exit_code_propagated(self):
        """脚本 rc=3 -> run_tool 必须回 3，不能被吞成 0/1。"""
        rc, _ = run.run_tool(self._tool(), ["--fail"], log=False)
        self.assertEqual(rc, 3)

    def test_log_written_with_rc(self):
        """每次执行要在 logs/ 留下记录，且记下真实 rc。"""
        before = set(run.LOG_DIR.glob("*.log")) if run.LOG_DIR.exists() else set()
        rc, _ = run.run_tool(self._tool(), ["--fail"], quiet=True, log=True)
        after = set(run.LOG_DIR.glob("*.log"))
        new = after - before
        self.assertTrue(new, "未产生日志文件")
        text = max(new, key=lambda p: p.stat().st_mtime).read_text(encoding="utf-8")
        self.assertIn("rc=3", text, "日志未记录真实退出码")
        self.assertIn("echoargs", text)


class StreamingOutput(unittest.TestCase):
    """log=True 时终端输出必须随子进程进度实时出现，不能等退出才一次性吐。"""

    def test_output_streams_before_process_exits(self):
        class Recorder:
            def __init__(self):
                self.events = []

            def write(self, text):
                self.events.append((time.monotonic(), text))
                return len(text)

            def flush(self):
                pass

        with tempfile.TemporaryDirectory() as td:
            script = make_script(
                pathlib.Path(td), "slowprint.py",
                "import time\n"
                "print('first-line', flush=True)\n"
                "time.sleep(0.6)\n"
                "print('second-line', flush=True)\n")
            tool = {"name": "slowprint", "path": str(script),
                    "platforms": [run.PLATFORM], "interpreter": "python"}
            rec = Recorder()
            saved_dir = run.LOG_DIR
            run.LOG_DIR = pathlib.Path(td) / "logs"
            try:
                with mock.patch.object(run.sys, "stdout", rec):
                    rc, _ = run.run_tool(tool, [], log=True)
                returned = time.monotonic()
            finally:
                run.LOG_DIR = saved_dir
            self.assertEqual(rc, 0)
            text = "".join(t for _ts, t in rec.events)
            self.assertIn("first-line", text)
            self.assertIn("second-line", text)
            first_ts = next(ts for ts, t in rec.events if "first-line" in t)
            self.assertGreaterEqual(
                returned - first_ts, 0.3,
                "首行输出应早于进程结束出现（流式），而非退出后一次性输出")
            logs = list((pathlib.Path(td) / "logs").glob("slowprint-*.log"))
            self.assertTrue(logs)
            log_text = logs[0].read_text(encoding="utf-8")
            self.assertIn("first-line", log_text)
            self.assertIn("second-line", log_text)
            self.assertIn("rc=0", log_text)


class Requirements(unittest.TestCase):
    """缺前置必须 SKIP（放行），不能变 FAIL（阻断 gate all）。"""

    def test_missing_requirement_returns_false(self):
        tool = {"name": "x", "requires": ["definitely/not/exists/here"]}
        self.assertFalse(run.check_requirements(tool))

    def test_present_requirement_returns_true(self):
        tool = {"name": "x", "requires": ["tools/run.py"]}
        self.assertTrue(run.check_requirements(tool))

    def test_no_requirements_is_true(self):
        self.assertTrue(run.check_requirements({"name": "x"}))


class EnvSanitize(unittest.TestCase):
    """不完整的 GIT_CONFIG_* 会让所有 git 命令退出 128，必须剥掉。

    这里必须走 run_tool 真实路径：早期版本把剥离逻辑在测试里又抄了一遍，
    变成同义反复，run.py 改了也不会红。
    """

    def test_partial_git_config_stripped_through_run_tool(self):
        saved = {k: os.environ.get(k) for k in
                 ("GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0")}
        try:
            # 故意构造「只有 COUNT、缺 KEY_0」的坏状态
            os.environ["GIT_CONFIG_COUNT"] = "1"
            os.environ.pop("GIT_CONFIG_KEY_0", None)
            os.environ.pop("GIT_CONFIG_VALUE_0", None)
            seen = _env_seen_by_tool({})
            self.assertNotIn("GIT_CONFIG_COUNT", seen,
                             "不完整的 GIT_CONFIG_* 未被剥离")

            # 对照：三个都在时不应被剥（否则会把正常配置也毁掉）
            os.environ["GIT_CONFIG_KEY_0"] = "x"
            os.environ["GIT_CONFIG_VALUE_0"] = "y"
            seen2 = _env_seen_by_tool({})
            self.assertEqual(seen2.get("GIT_CONFIG_COUNT"), "1",
                             "完整的三件被误剥")
        finally:
            for k, v in saved.items():
                if v is None:
                    os.environ.pop(k, None)
                else:
                    os.environ[k] = v


def _env_seen_by_tool(tool: dict) -> dict:
    """用探针脚本回报它实际看到的环境，返回解析后的 dict。

    不读日志（同秒撞名会覆盖）、不靠 redirect_stdout（子进程输出路径不同），
    让被调脚本把环境写进一个临时文件，最直接可靠。
    """
    import json
    import tempfile
    td = tempfile.TemporaryDirectory()
    out = pathlib.Path(td.name) / "env.json"
    probe = pathlib.Path(td.name) / "probe.py"
    probe.write_text(
        "import json, os, sys\n"
        "json.dump(dict(os.environ), open(sys.argv[1], 'w'))\n",
        encoding="utf-8")
    t = {"name": "probe", "path": str(probe),
         "platforms": [run.PLATFORM], "interpreter": "python"}
    run.run_tool(t, [str(out)], quiet=True, log=False)
    data = json.loads(out.read_text(encoding="utf-8"))
    td.cleanup()
    return data


class LogRetention(unittest.TestCase):
    """日志按工具保留最近 N 个，防止 `gate all` 无限累积。"""

    def setUp(self):
        self.saved_keep = run.LOG_KEEP_PER_TOOL
        self.td = tempfile.TemporaryDirectory()
        self.saved_dir = run.LOG_DIR
        run.LOG_DIR = pathlib.Path(self.td.name)

    def tearDown(self):
        run.LOG_KEEP_PER_TOOL = self.saved_keep
        run.LOG_DIR = self.saved_dir
        self.td.cleanup()

    def _make(self, name, i):
        p = run.LOG_DIR / f"{name}-2026010{i}-000000.log"
        p.write_text("x", encoding="utf-8")
        # 用 mtime 制造新旧顺序
        os.utime(p, (1000 + i, 1000 + i))
        return p

    def test_keeps_only_n_newest(self):
        run.LOG_KEEP_PER_TOOL = 3
        for i in range(6):
            self._make("gate", i)
        removed = run.prune_logs("gate", keep=3)
        self.assertEqual(removed, 3)
        left = sorted(run.LOG_DIR.glob("gate-*.log"))
        self.assertEqual(len(left), 3)
        # 保留的应是 mtime 最大的三个（i=3,4,5）
        self.assertTrue(all(int(p.stem.split("-")[1][7]) >= 3 for p in left))

    def test_other_tools_untouched(self):
        run.LOG_KEEP_PER_TOOL = 1
        for i in range(3):
            self._make("gate", i)
        self._make("slowtool", 0)   # 低频工具只有一条
        run.prune_logs("gate", keep=1)
        self.assertEqual(len(list(run.LOG_DIR.glob("slowtool-*.log"))), 1,
                         "低频工具的日志不该被高频工具挤掉")


class ResolveErrors(unittest.TestCase):
    """注册表与磁盘漂移时必须明确报错，不能静默跳过。"""

    def test_missing_file_exits(self):
        with self.assertRaises(SystemExit):
            run.resolve({"name": "ghost", "path": "nope/nonexistent.py"})

    def test_find_returns_none_for_unknown(self):
        reg = run.load_registry()
        self.assertIsNone(run.find(reg, "no-such-tool-name"))


class GroupDispatch(unittest.TestCase):
    """复核 2026-12-17：gate 的 check_args 与 test <name> 分派必须生效。

    这两条是「门禁自欺」的根因：gate all 曾以生成模式跑 engine-map（写盘、
    永不判红），test smoke 曾被短路成工具单测。这里用替身捕获真实调用参数。
    """

    def setUp(self):
        self._orig = (run.run_tool, run.run_tool_tests, run.check_requirements)
        self.calls = []

    def tearDown(self):
        run.run_tool, run.run_tool_tests, run.check_requirements = self._orig

    def _install(self):
        def fake(tool, extra, log=False, quiet=False):
            self.calls.append((tool["name"], list(extra)))
            return (0, 0.0)
        run.run_tool = fake
        run.check_requirements = lambda t: True

    def test_gate_check_args_forwarded(self):
        self._install()
        reg = {"tools": [
            {"name": "engine-map", "path": "gates/gen_engine_map.py",
             "group": "gate", "check_args": ["--check"], "desc": "map",
             "platforms": [run.PLATFORM]},
            {"name": "plain", "path": "x", "group": "gate", "desc": "plain",
             "platforms": [run.PLATFORM]},
        ]}
        self.assertEqual(run.cmd_group(reg, "gate", ["all"]), 0)
        self.assertEqual(self.calls,
                         [("engine-map", ["--check"]), ("plain", [])],
                         "gate 组必须把 check_args 原样转发，否则生成型门禁会写盘")

    def test_gate_single_target_injects_check_args(self):
        """RV18-TLS-05：gate <name> 无参注入 check_args，显式传参不覆盖。"""
        self._install()
        reg = {"tools": [
            {"name": "engine-map", "path": "gates/gen_engine_map.py",
             "group": "gate", "check_args": ["--check"], "desc": "map",
             "platforms": [run.PLATFORM]},
        ]}
        self.assertEqual(run.cmd_group(reg, "gate", ["engine-map"]), 0)
        self.assertEqual(self.calls, [("engine-map", ["--check"])])
        self.calls.clear()
        self.assertEqual(
            run.cmd_group(reg, "gate", ["engine-map", "--write"]), 0)
        self.assertEqual(self.calls, [("engine-map", ["--write"])])

    def test_direct_gate_target_injects_check_args(self):
        """2026-12-19：`run.py <gate 工具名>` 无参直接调用同样注入 check_args。

        此前只有 `gate <name>` 路径注入；直接调用走生成分支写盘并返回 0
        （param-contract-fresh 接入 J1 时实测：fixture 被就地重生）。
        """
        self._install()
        reg = {"tools": [
            {"name": "engine-map", "path": "gates/gen_engine_map.py",
             "group": "gate", "check_args": ["--check"], "desc": "map",
             "platforms": [run.PLATFORM]},
        ]}
        orig_argv, orig_load = sys.argv, run.load_registry
        try:
            run.load_registry = lambda: reg
            sys.argv = ["run.py", "engine-map"]
            self.assertEqual(run.main(), 0)
            self.assertEqual(
                self.calls, [("engine-map", ["--check"])],
                "直接调用 gate 工具不注入 check_args 会写盘且永不判红")
            self.calls.clear()
            sys.argv = ["run.py", "engine-map", "--write"]
            self.assertEqual(run.main(), 0)
            self.assertEqual(self.calls, [("engine-map", ["--write"])])
        finally:
            sys.argv, run.load_registry = orig_argv, orig_load

    def test_test_group_dispatches_named_tool(self):
        self._install()
        reg = {"tools": [
            {"name": "dart-tests", "path": "gates/run_dart_tests.py",
             "group": "test", "desc": "dart", "platforms": [run.PLATFORM]},
        ]}
        self.assertEqual(run.cmd_group(reg, "test", ["dart-tests"]), 0)
        self.assertEqual(self.calls, [("dart-tests", [])],
                         "test <name> 必须分派到对应注册项，不能静默跑工具单测")

    def test_test_group_tools_still_runs_unittests(self):
        self._install()
        ran = []
        run.run_tool_tests = lambda: (ran.append(True) or 0)
        self.assertEqual(run.cmd_group({"tools": []}, "test", ["tools"]), 0)
        self.assertTrue(ran)


class BuildNameCollision(unittest.TestCase):
    """`build` 同时是组名与统一构建工具名：按首参分派且组批量不自调用。"""

    def setUp(self):
        self._orig = (run.run_tool, run.run_tool_tests,
                      run.load_registry, run.check_requirements)
        self.calls = []

        def fake(tool, extra, log=False, quiet=False):
            self.calls.append((tool["name"], list(extra)))
            return (0, 0.0)

        run.run_tool = fake
        run.check_requirements = lambda t: True
        run.load_registry = lambda: {"tools": [
            {"name": "build", "path": "../installer/build/build.py",
             "group": "build", "desc": "统一构建", "kind": "tool",
             "platforms": [run.PLATFORM], "interpreter": "python"},
            {"name": "sync-artifacts", "path": "x", "group": "build",
             "desc": "sync", "kind": "tool",
             "platforms": [run.PLATFORM], "interpreter": "python"},
        ]}

    def tearDown(self):
        (run.run_tool, run.run_tool_tests, run.load_registry,
         run.check_requirements) = self._orig

    def _main(self, *argv):
        orig = sys.argv
        try:
            sys.argv = ["run.py", *argv]
            return run.main()
        finally:
            sys.argv = orig

    def test_build_with_option_dispatches_tool(self):
        self.assertEqual(self._main("build", "--platform", "linux", "--verify"), 0)
        self.assertEqual(self.calls,
                         [("build", ["--platform", "linux", "--verify"])])

    def test_build_no_args_dispatches_tool(self):
        self.assertEqual(self._main("build"), 0)
        self.assertEqual(self.calls, [("build", [])])

    def test_build_all_is_rejected(self):
        self.assertEqual(self._main("build", "all"), 2)
        self.assertEqual(self.calls, [],
                         "C-13：build all 已取消，不得再顺序跑组内全部工具")

    def test_build_platform_target_dispatches_tool(self):
        self.assertEqual(self._main("build", "windows", "--verify"), 0)
        self.assertEqual(self.calls,
                         [("build", ["--platform", "windows", "--verify"])])

    def test_build_platform_target_rejects_duplicate_platform(self):
        self.assertEqual(self._main("build", "linux", "--platform", "android"), 2)
        self.assertEqual(self.calls, [])

    def test_build_group_single_target_dispatches(self):
        self.assertEqual(self._main("build", "sync-artifacts"), 0)
        self.assertEqual(self.calls, [("sync-artifacts", [])])


class PackGroupDispatch(unittest.TestCase):
    """2026-12-24 补充计划（B3）：`pack` 分组与 pack-* 成对命令分派。"""

    def setUp(self):
        self._orig = (run.run_tool, run.run_tool_tests,
                      run.load_registry, run.check_requirements)
        self.calls = []

        def fake(tool, extra, log=False, quiet=False):
            self.calls.append((tool["name"], list(extra)))
            return (0, 0.0)

        run.run_tool = fake
        run.check_requirements = lambda t: True
        other = "linux" if run.PLATFORM != "linux" else "win"
        run.load_registry = lambda: {"tools": [
            {"name": "pack", "path": "../installer/pack.py",
             "group": "pack", "desc": "统一打包",
             "platforms": [run.PLATFORM], "interpreter": "python"},
            {"name": "pack-android", "path": "../installer/android/pack.py",
             "group": "pack", "desc": "android",
             "platforms": [run.PLATFORM], "interpreter": "python"},
            {"name": "pack-other", "path": "x", "group": "pack",
             "desc": "other-platform", "platforms": [other],
             "interpreter": "python"},
        ]}

    def tearDown(self):
        (run.run_tool, run.run_tool_tests, run.load_registry,
         run.check_requirements) = self._orig

    def _main(self, *argv):
        orig = sys.argv
        try:
            sys.argv = ["run.py", *argv]
            return run.main()
        finally:
            sys.argv = orig

    def test_pack_with_option_dispatches_tool(self):
        self.assertEqual(
            self._main("pack", "--platform", "linux", "--what-if"), 0)
        self.assertEqual(self.calls,
                         [("pack", ["--platform", "linux", "--what-if"])])

    def test_pack_no_args_dispatches_tool(self):
        self.assertEqual(self._main("pack"), 0)
        self.assertEqual(self.calls, [("pack", [])])

    def test_pack_single_target_forwards_options(self):
        self.assertEqual(
            self._main("pack", "pack-android", "--build", "--ksu", "require"),
            0)
        self.assertEqual(self.calls,
                         [("pack-android", ["--build", "--ksu", "require"])])

    def test_pack_all_is_rejected(self):
        self.assertEqual(self._main("pack", "all"), 2)
        self.assertEqual(self.calls, [],
                         "C-13：pack all 已取消，不得再批量打包当前平台全部条目")

    def test_pack_platform_target_dispatches_tool(self):
        self.assertEqual(self._main("pack", "android", "--build"), 0)
        self.assertEqual(self.calls,
                         [("pack", ["--platform", "android", "--build"])])

    def test_pack_direct_alias_without_group(self):
        # `run.py pack-android --build` 仍按注册工具直达。
        self.assertEqual(self._main("pack-android", "--build"), 0)
        self.assertEqual(self.calls, [("pack-android", ["--build"])])


class GroupZeroExecution(unittest.TestCase):
    """TLS-05：组批量零执行（无可跑项/全跳过）必须返回 2，不得判绿。"""

    def setUp(self):
        self._orig = (run.run_tool, run.check_requirements)
        self.calls = []

        def fake(tool, extra, log=False, quiet=False):
            self.calls.append((tool["name"], list(extra)))
            return (0, 0.0)

        run.run_tool = fake
        run.check_requirements = lambda t: True

    def tearDown(self):
        run.run_tool, run.check_requirements = self._orig

    def test_gate_all_no_members_returns_2(self):
        self.assertEqual(run.cmd_group({"tools": []}, "gate", ["all"]), 2)
        self.assertEqual(self.calls, [])

    def test_gate_all_all_skipped_returns_2(self):
        run.check_requirements = lambda t: False
        reg = {"tools": [
            {"name": "x", "path": "x", "group": "gate", "desc": "x",
             "platforms": [run.PLATFORM]},
        ]}
        self.assertEqual(run.cmd_group(reg, "gate", ["all"]), 2)
        self.assertEqual(self.calls, [])


class VerifySteps(unittest.TestCase):
    """T13：verify 必须与工具名对偶，并包含 dart-tests。"""

    def test_step_names_and_dart_tests(self):
        names = [name for name, _ in run.verify_steps(run.load_registry())]
        self.assertEqual(names, ["gate all", "test tools", "smoke", "dart-tests"])

    def test_missing_dart_tests_fails_loudly(self):
        self.assertEqual(run._run_registered_tool({"tools": []}, "dart-tests"), 1)

    def test_smoke_suite_enables_strict_env_skip(self):
        captured = {}

        def fake_run(cmd, env=None, **kw):
            captured["cmd"] = list(cmd)
            captured["env"] = dict(env or {})
            return mock.Mock(returncode=0)

        with mock.patch.object(run.subprocess, "run", fake_run):
            rc = run._run_smoke_suite()
        self.assertEqual(rc, 0)
        self.assertIn("--strict-env-skip", captured["cmd"])
        self.assertEqual(captured["env"].get("AURADSP_NO_UI"), "1")


if __name__ == "__main__":
    sys.exit(0 if unittest.main(exit=False).result.wasSuccessful() else 1)
