#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""toolchain.json 解析回归（2026-12-12）。

钉住的行为
----------
`toolchain.json` 是新设备部署时**唯一要改的文件**，因此它的解析语义必须稳：

  * 配置文件可解析且 schema 可辨识；
  * `tool()` 的解析顺序：显式路径 → search_dirs → PATH → 原名；
  * 显式给的不存在路径**原样返回**（让调用方拿到确切路径去报错，
    而不是静默退回 PATH 拿到另一个版本）；
  * `env` 段值为 null 时**删除**该变量，不是设成字符串 "None"；
  * 缺失配置文件不抛异常（构建链不能在换机器时直接炸）。

这些点任意一条退化，都会让「只改一个文件就能部署」的承诺失效。
"""
import importlib.util
import json
import os
import pathlib
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location(
    "toolchain", ROOT / "tools" / "lib" / "toolchain.py")
tc = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tc)


class SdkRegistry(unittest.TestCase):
    """sdk 段是「登记区」，不是编译路径来源。

    它的语义必须钉死，否则会误导后来人以为改了这里就改了编译行为。
    """

    def setUp(self):
        self._saved = tc._cache

    def tearDown(self):
        tc._pin_cache(None)
        tc._cache = self._saved

    def test_sdk_returns_registered_value(self):
        tc._pin_cache({"sdk": {"vst3": "C:/fake/vst3sdk"}})
        self.assertEqual(tc.sdk("vst3"), "C:/fake/vst3sdk")

    def test_empty_sdk_falls_back_to_env(self):
        tc._pin_cache({"sdk": {"wdk_root": ""}})
        old = os.environ.get("WDKContentRoot")
        try:
            os.environ["WDKContentRoot"] = "C:/wkd-env"
            self.assertEqual(tc.sdk("wdk_root"), "C:/wkd-env")
        finally:
            if old is None:
                os.environ.pop("WDKContentRoot", None)
            else:
                os.environ["WDKContentRoot"] = old

    def test_list_sdks_skips_comments_and_empty(self):
        tc._pin_cache({"sdk": {"_comment": "说明", "vst3": "C:/a", "vst2": ""}})
        self.assertEqual(tc.list_sdks(), {"vst3": "C:/a"})

    def test_overlay_does_not_clobber_existing_env(self):
        """sdk 里有值也不能覆盖环境里已有的正确设置。"""
        tc._pin_cache({"sdk": {"windows_sdk_root": "C:/fake-kits"}})
        out = tc.overlay_env({"WindowsSdkDir": "C:/real-kits"})
        self.assertEqual(out["WindowsSdkDir"], "C:/real-kits",
                         "已在环境里的值不应被 sdk 登记覆盖")

    def test_overlay_fills_missing_env(self):
        tc._pin_cache({"sdk": {"windows_sdk_root": "C:/fake-kits"}})
        out = tc.overlay_env({})
        self.assertEqual(out["WindowsSdkDir"], "C:/fake-kits")


class Merge(unittest.TestCase):
    """模板 + 本机覆盖的深合并语义。

    拆分的目的是：模板入库共享，本机路径不入库。合并语义错了会出现
    「我改了 local 怎么没生效」或「改一个键把整个段冲掉」。
    """

    def test_deep_merge_nested_dict(self):
        base = {"tools": {"a": {"path": "x"}, "b": {"path": "y"}}}
        local = {"tools": {"a": {"path": "z"}}}
        out = tc._deep_merge(base, local)
        self.assertEqual(out["tools"]["a"]["path"], "z", "local 应覆盖同名键")
        self.assertEqual(out["tools"]["b"]["path"], "y", "未覆盖的键应保留")

    def test_merge_does_not_mutate_base(self):
        base = {"tools": {"a": {"path": "x"}}}
        tc._deep_merge(base, {"tools": {"a": {"path": "z"}}})
        self.assertEqual(base["tools"]["a"]["path"], "x", "不能修改入参")

    def test_underscore_keys_ignored_in_override(self):
        """local 里的 _README 说明不该带进结果。"""
        base = {"_README": ["template doc"], "shell": "powershell"}
        local = {"_README": ["local doc"], "shell": "bash"}
        out = tc._deep_merge(base, local)
        self.assertEqual(out["_README"], ["template doc"])
        self.assertEqual(out["shell"], "bash")

    def test_non_dict_value_replaces(self):
        base = {"search_dirs": ["a"]}
        local = {"search_dirs": ["b"]}
        out = tc._deep_merge(base, local)
        self.assertEqual(out["search_dirs"], ["b"], "列表应整体替换而非拼接")


class BuildChainExport(unittest.TestCase):
    """`--export` 是 build 脚本取工具路径的唯一接缝。

    它的输出会被 build_engine.sh 等 `eval`，格式错一处整条构建就断。
    这里的断言钉住：关键变量存在、格式可被 shell 解析、配置错误可见。
    """

    def setUp(self):
        self._saved = tc._cache

    def tearDown(self):
        tc._cache = self._saved

    def test_exports_key_tools(self):
        text = tc.export_shell()
        for var in ("CMAKE=", "FLUTTER=", "PYTHON=", "NINJA=", "GIT="):
            self.assertIn(var, text, f"--export 缺少 {var}")

    def test_every_line_is_shell_safe(self):
        """每行必须是注释、KEY="value"、export 或 unset——不能有裸文字。"""
        import re
        for line in tc.export_shell().splitlines():
            if not line.strip():
                continue
            ok = bool(re.match(
                r'^(#|[A-Z0-9_]+="[^"]*"|export [A-Z0-9_]+="[^"]*"'
                r'|unset [A-Z0-9_]+)', line))
            self.assertTrue(ok, f"无法被 shell 安全解析的行: {line!r}")

    def test_broken_path_is_reported(self):
        """登记成绝对路径但文件不存在 → 必须导出 BROKEN 计数。

        这是 A/B 对照暴露的坑：配置写错却静默回落到系统 PATH 里的同名
        工具，错误永远不暴露。
        """
        tc._pin_cache({"tools": {"ghost": {
            "path": r"C:\nonexistent\ghost.exe"}}})
        text = tc.export_shell()
        self.assertIn('TOOLCHAIN_BROKEN_COUNT="1"', text)
        self.assertIn('TOOLCHAIN_BROKEN_LIST="ghost"', text)

    def test_healthy_config_has_no_broken_marker(self):
        tc._pin_cache({"tools": {"python": {"path": "python"}}})
        text = tc.export_shell()
        self.assertNotIn("TOOLCHAIN_BROKEN_COUNT", text)


class ProjectMRoot(unittest.TestCase):
    """run._projectm_root 的可用性判据（toolchain → CMake 的接缝）。

    这一层必须只认「真的能用」的目录：登记了路径但尚未 build 过的情况
    很常见（Linux VM 实测 build/projectm-sdk 里只有 config.h 没有 .so）。
    此时必须返回空串让桥保持关闭，而不是把坏路径交给 CMake 导致配置失败。
    """

    def setUp(self):
        self.td = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.td.name)
        rs = importlib.util.spec_from_file_location(
            "loader_run", ROOT / "tools" / "run.py")
        self.run = importlib.util.module_from_spec(rs)
        rs.loader.exec_module(self.run)
        self._saved_cache = tc._cache

    def tearDown(self):
        tc._cache = self._saved_cache
        self.td.cleanup()

    def _make_sdk(self, name, with_lib=True, with_header=True):
        root = self.dir / name
        if with_header:
            h = root / "include" / "projectM-4"
            h.mkdir(parents=True)
            (h / "core.h").write_text("", encoding="utf-8")
        if with_lib:
            lib = root / "lib"
            lib.mkdir(parents=True)
            (lib / "libprojectM-4.so").write_text("", encoding="utf-8")
        return root

    def test_usable_root_returned(self):
        root = self._make_sdk("good")
        tc._pin_cache({"sdk": {"projectm_linux_x64": str(root)}})
        self.run.PLATFORM = "linux"
        self.assertEqual(self.run._projectm_root(tc), str(root))

    def test_missing_lib_rejected(self):
        """只有头、没有 .so（VM 上的真实状况）→ 必须判不可用。"""
        root = self._make_sdk("headonly", with_lib=False)
        tc._pin_cache({"sdk": {"projectm_linux_x64": str(root)}})
        self.run.PLATFORM = "linux"
        self.assertEqual(self.run._projectm_root(tc), "")

    def test_missing_header_rejected(self):
        root = self._make_sdk("libonly", with_header=False)
        tc._pin_cache({"sdk": {"projectm_linux_x64": str(root)}})
        self.run.PLATFORM = "linux"
        self.assertEqual(self.run._projectm_root(tc), "")

    def test_empty_registration_rejected(self):
        tc._pin_cache({"sdk": {"projectm_linux_x64": ""}})
        self.run.PLATFORM = "linux"
        self.assertEqual(self.run._projectm_root(tc), "")

    def test_windows_abi_mismatch_rejected(self):
        """MSVC 构建不能吃 MinGW 的 .dll.a（实测 configure rc=1）。

        这是 A/B 对照实验发现的：登记项坏掉时旧实现会回退到 mingw 版，
        把 ABI 不符的库交给 MSVC 链接器，CMake 得到 LIBRARY-NOTFOUND。
        正确行为是判定「不可用」，让桥保持关闭。
        """
        root = self.dir / "mingw_only"
        h = root / "include" / "projectM-4"
        h.mkdir(parents=True)
        (h / "core.h").write_text("", encoding="utf-8")
        lib = root / "lib"
        lib.mkdir()
        (lib / "libprojectM-4.dll.a").write_text("", encoding="utf-8")

        old_platform = self.run.PLATFORM
        old_mingw = {k: os.environ.pop(k, None)
                     for k in ("MSYSTEM", "MINGW_PREFIX")}
        try:
            self.run.PLATFORM = "win"
            # 只有 msvc 槽位登记了 mingw 版目录 -> 应判不可用
            tc._pin_cache({"sdk": {"projectm_windows_x64_msvc": str(root)}})
            self.assertEqual(self.run._projectm_root(tc), "",
                             "MSVC 不得接受 .dll.a")

            # 同一目录当作 mingw 槽位 + mingw 环境 -> 应可用
            tc._pin_cache({"sdk": {"projectm_windows_x64_mingw": str(root)}})
            os.environ["MSYSTEM"] = "MINGW64"
            self.assertEqual(self.run._projectm_root(tc), str(root))
        finally:
            self.run.PLATFORM = old_platform
            os.environ.pop("MSYSTEM", None)
            for k, v in old_mingw.items():
                if v is not None:
                    os.environ[k] = v

    def test_msvc_lib_accepted(self):
        """MSVC 的 projectM-4.lib 必须被接受。

        MSVC 场景必须钉住「不在 MinGW 环境里」：`_projectm_root` 以
        MSYSTEM / MINGW_PREFIX 判定当前是不是 mingw 壳（Git Bash 会导出
        MSYSTEM=MINGW64），不排除时 msvc 槽位根本不会被查询——本机
        （Git Bash）实测因此恒失败。CI 不跑 pytest，这条只在本地生效。
        """
        root = self.dir / "msvc"
        h = root / "include" / "projectM-4"
        h.mkdir(parents=True)
        (h / "core.h").write_text("", encoding="utf-8")
        lib = root / "lib"
        lib.mkdir()
        (lib / "projectM-4.lib").write_text("", encoding="utf-8")

        old_platform = self.run.PLATFORM
        old_mingw = {k: os.environ.pop(k, None)
                     for k in ("MSYSTEM", "MINGW_PREFIX")}
        try:
            self.run.PLATFORM = "win"
            tc._pin_cache({"sdk": {"projectm_windows_x64_msvc": str(root)}})
            self.assertEqual(self.run._projectm_root(tc), str(root))
        finally:
            self.run.PLATFORM = old_platform
            for k, v in old_mingw.items():
                if v is not None:
                    os.environ[k] = v


class ConfigShape(unittest.TestCase):
    def test_config_parses(self):
        cfg = tc.load()
        self.assertIsInstance(cfg, dict)
        self.assertIn("tools", cfg, "必须有 tools 段")
        self.assertIn("shell", cfg, "必须有 shell 段")

    def test_required_tools_present(self):
        """业主点名的工具都必须出现在配置里（哪怕值为空）。"""
        cfg = tc.load()
        tools = cfg.get("tools", {})
        for name in ("python", "cmake", "git", "flutter", "aoci",
                     "java", "gradle", "powershell", "bash"):
            self.assertIn(name, tools, f"toolchain.json 缺少 {name} 项")

    def test_shell_is_known(self):
        self.assertIn(tc.preferred_shell(), ("powershell", "pwsh", "bash"))


class Resolution(unittest.TestCase):
    def setUp(self):
        self.td = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self.td.name)
        self._saved = tc._cache

    def tearDown(self):
        tc._pin_cache(None)
        tc._cache = self._saved
        self.td.cleanup()

    def _install(self, cfg: dict):
        tc._pin_cache(cfg)

    def test_explicit_absolute_path_returned_even_if_missing(self):
        """显式路径即使不存在也原样返回——不能静默换成 PATH 里的另一个。"""
        ghost = str(self.dir / "no-such-tool.exe")
        self._install({"tools": {"x": {"path": ghost}}, "search_dirs": []})
        self.assertEqual(tc.tool("x"), ghost)

    def test_search_dirs_used(self):
        exe = self.dir / "mytool.exe"
        exe.write_text("", encoding="utf-8")
        self._install({"tools": {"x": {"path": "mytool"}},
                       "search_dirs": [str(self.dir)]})
        self.assertEqual(pathlib.Path(tc.tool("x")), exe)

    def test_plain_name_falls_back_to_path(self):
        """只写命令名且 search_dirs 里没有时，应走 PATH 找到真实路径。"""
        self._install({"tools": {"git": {"path": "git"}}, "search_dirs": []})
        got = tc.tool("git")
        self.assertTrue(got, "git 应能从 PATH 解析到")

    def test_string_form_supported(self):
        """tools 段既能写对象也能写裸字符串，两种都要认。"""
        exe = self.dir / "s.exe"
        exe.write_text("", encoding="utf-8")
        self._install({"tools": {"x": str(exe)}, "search_dirs": []})
        self.assertEqual(tc.tool("x"), str(exe))


class EnvOverlay(unittest.TestCase):
    def setUp(self):
        self._saved = tc._cache

    def tearDown(self):
        tc._pin_cache(None)
        tc._cache = self._saved

    def test_null_value_removes_var(self):
        tc._pin_cache({"env": {"TO_DELETE": None, "TO_SET": "v1"}})
        base = {"TO_DELETE": "present", "KEEP": "k"}
        out = tc.overlay_env(base)
        self.assertNotIn("TO_DELETE", out, "null 值应删除变量")
        self.assertEqual(out["TO_SET"], "v1")
        self.assertEqual(out["KEEP"], "k", "无关变量不能被冲掉")

    def test_base_not_mutated(self):
        tc._pin_cache({"env": {"X": "1"}})
        base = {"A": "a"}
        tc.overlay_env(base)
        self.assertNotIn("X", base, "overlay_env 不能修改入参")


class MissingConfig(unittest.TestCase):
    def test_missing_file_returns_empty_not_raise(self):
        """配置缺失时不能让构建脚本直接崩——只降级到 PATH 解析。"""
        saved, saved_path, saved_local = tc._cache, tc.CONFIG_PATH, tc.LOCAL_PATH
        try:
            tc._cache = None
            tc.CONFIG_PATH = ROOT / "definitely-no-such-toolchain.json"
            tc.LOCAL_PATH = ROOT / "definitely-no-such-toolchain.local.json"
            cfg = tc.load(reload=True)
            self.assertEqual(cfg, {})
            # 关键：后续查询不抛异常
            self.assertIsInstance(tc.tool("python"), str)
            self.assertIsInstance(tc.overlay_env(), dict)
        finally:
            tc._cache, tc.CONFIG_PATH, tc.LOCAL_PATH = (
                saved, saved_path, saved_local)


if __name__ == "__main__":
    sys.exit(0 if unittest.main(exit=False).result.wasSuccessful() else 1)

class ArtifactResolve(unittest.TestCase):
    """构建产物四级解析（2026-12-15 业主口径：根 json 配好就不必设环境变量）。

    语义必须钉死：
      * 环境变量优先级最高（命令行显式指定优先）；
      * export_artifacts_env 已存在时**绝不覆盖**；
      * 解析不到返回空串（调用方据此 SKIP，不误报 FAIL）。
    """

    def setUp(self):
        self._saved = dict(os.environ)
        tc.load(reload=True)

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self._saved)
        tc.load(reload=True)

    def test_env_has_priority_over_config(self):
        """显式环境变量压过配置里的路径。"""
        name = "projectm_bridge"
        env_name = tc.artifact_env_name(name)
        self.assertTrue(env_name, "artifacts.projectm_bridge 应登记 env")
        os.environ[env_name] = str(ROOT / "tools" / "lib" / "toolchain.py")
        got = tc.resolve_artifact(name)
        self.assertTrue(got.endswith("toolchain.py"), got)

    def test_export_never_overrides_existing(self):
        """export_artifacts_env 对已存在的变量一律不覆盖。"""
        name = "projectm_bridge"
        env_name = tc.artifact_env_name(name)
        os.environ[env_name] = "D:/explicit/keep.dll"
        applied = tc.export_artifacts_env([name])
        self.assertNotIn(env_name, applied)
        self.assertEqual(os.environ[env_name], "D:/explicit/keep.dll")

    def test_missing_artifact_returns_empty(self):
        """不存在且探测不到的产物返回空串。"""
        self.assertEqual(tc.resolve_artifact("no_such_artifact_xyz"), "")

    def test_relative_path_anchored_at_repo_root(self):
        """配置里的相对路径基于仓库根，而不是当前工作目录。"""
        orig = os.getcwd()
        with tempfile.TemporaryDirectory() as td:
            os.chdir(td)
            try:
                spec = tc._artifact_spec("projectm_bridge")
                raw = spec.get("windows")
                if raw:
                    expanded = tc._expand_artifact_path(raw)
                    self.assertTrue(expanded.startswith(str(ROOT)), expanded)
            finally:
                os.chdir(orig)

