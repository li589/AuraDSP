#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""统一构建系统单测（全部 mock / 临时目录，不触发真实编译与发布）。

运行：python installer/build/tests/test_build_unit.py
"""

from __future__ import annotations

import inspect
import io
import json
import os
import shutil
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

ROOT = Path(__file__).resolve().parents[3]
for _p in (str(ROOT), str(ROOT / "installer")):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from installer.build import common, params  # noqa: E402
from installer.build import build as build_mod  # noqa: E402
from installer.build.android import build as android_build  # noqa: E402
from installer.build.android import build_watch_dex as watch_dex  # noqa: E402
from installer.build.build import BuildSystem, run_cli  # noqa: E402
from installer.build.linux import build as linux_build  # noqa: E402
from installer.build.params import (  # noqa: E402
    BuildConfig,
    BuildParams,
    Platform,
    convert_old_build_args,
    create_build_parser,
    normalize_config,
    validate_params,
)
from installer.build.windows import build as win_build  # noqa: E402
from installer.build.windows.build import (  # noqa: E402
    WindowsBuilder,
    _effective_skips,
    build_script_args,
    staging_build_argv,
)


def _mk_aidl_gen_ready(root: Path) -> None:
    """RV27 C-06：带印章的就绪 aidl-gen 夹具（源清单+分组+产物）。"""
    for _ver, dirs in android_build.AIDL_GEN_GROUPS:
        for rel in dirs:
            d = root / "core" / "android" / "platform-src" / rel
            d.mkdir(parents=True, exist_ok=True)
            (d / "Sample.aidl").write_text("package x;\n", encoding="utf-8")
    out = root / "core" / "android" / "aidl-gen"
    (out / "gen-src").mkdir(parents=True, exist_ok=True)
    (out / "include").mkdir(parents=True, exist_ok=True)
    (out / "gen-src" / "stub.cpp").write_text("// stub\n", encoding="utf-8")
    (out / "include" / "stub.h").write_text("// stub\n", encoding="utf-8")
    (out / android_build.AIDL_GEN_STAMP).write_text(
        json.dumps(android_build._aidl_gen_stamp(root, "/sdk/aidl")),
        encoding="utf-8")


class TestParams(unittest.TestCase):
    def test_unified_parse_and_validate(self):
        parser = create_build_parser()
        args = parser.parse_args([
            "--platform", "LINUX", "--config", "debug",
            "--targets", "engine,flutter", "--clean",
        ])
        p = BuildParams.from_args(args)
        self.assertEqual(p.platform, Platform.LINUX)
        self.assertEqual(p.config, BuildConfig.DEBUG)
        self.assertEqual(p.targets, ["engine", "flutter"])
        self.assertTrue(p.clean)
        self.assertEqual(validate_params(p), [])
        for removed in ("--verbose", "--quiet", "--log-file"):
            with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                parser.parse_args(["--platform", "linux", removed])
        self.assertFalse(parser.parse_args(["--platform", "linux"]).no_progress_ui)
        self.assertTrue(parser.parse_args(
            ["--platform", "linux", "--no-progress-ui"]).no_progress_ui)

    def test_short_options_and_target_normalization(self):
        parser = create_build_parser()
        args = parser.parse_args([
            "-p", "Windows", "-c", "release", "-t", " ALL , all ",
        ])
        p = BuildParams.from_args(args)
        self.assertEqual(p.platform, Platform.WINDOWS)
        self.assertEqual(p.config, BuildConfig.RELEASE)
        self.assertEqual(p.targets, ["all"])

    def test_platform_required_on_unified_parser(self):
        parser = create_build_parser()
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as ctx:
            parser.parse_args(["--config", "Release"])
        self.assertEqual(ctx.exception.code, 2)

    def test_platform_specific_parser_omits_platform(self):
        parser = create_build_parser(include_platform=False, prog="build-windows")
        args = parser.parse_args(["--config", "Debug", "--skip-drivers"])
        self.assertFalse(hasattr(args, "platform"))
        with self.assertRaises(ValueError):
            BuildParams.from_args(args)

    def test_from_args_requires_platform(self):
        args = SimpleNamespace(platform=None)
        with self.assertRaises(ValueError):
            BuildParams.from_args(args)

    def test_old_powershell_args(self):
        old = [
            "-BuildType", "Release", "-SkipEngine", "-SkipDrivers",
            "-SkipFlutter", "-SkipHostX86", "-SkipTestTargets",
            "-Force", "-Package", "-BuildAddons",
        ]
        self.assertEqual(convert_old_build_args(old), [
            "--config", "Release", "--skip-engine", "--skip-drivers",
            "--skip-flutter", "--skip-host-x86", "--skip-test-targets",
            "--force", "--package", "--build-addons",
        ])
        self.assertEqual(
            convert_old_build_args(["-buildtype=Debug", "-Package:$true"]),
            ["--config", "Debug", "--package"])
        self.assertEqual(
            convert_old_build_args(["-BuildType:Release", "-SkipDrivers:$false"]),
            ["--config", "Release"])
        self.assertEqual(
            convert_old_build_args(["--platform", "windows", "--targets", "engine"]),
            ["--platform", "windows", "--targets", "engine"])

    def test_noforce_old_args_and_parser(self):
        # RV27-C-05：-NoForce 是显式关开关，旧参转换与新 CLI 都要认；
        # :$false 与既有开关同规（显式关闭该开关本身，不输出）。
        self.assertEqual(convert_old_build_args(["-NoForce"]), ["--no-force"])
        self.assertEqual(convert_old_build_args(["-noforce:$true"]),
                         ["--no-force"])
        self.assertEqual(convert_old_build_args(["-NoForce:$false"]), [])
        self.assertEqual(convert_old_build_args(["-NoForce=1"]),
                         ["--no-force"])
        parser = create_build_parser(include_platform=False)
        self.assertFalse(parser.parse_args([]).force)
        self.assertFalse(parser.parse_args(["--no-force"]).force)
        self.assertTrue(parser.parse_args(["--force"]).force)
        # 后出现者胜（与 ps1 显式传参口径一致地可覆盖）。
        self.assertFalse(
            parser.parse_args(["--force", "--no-force"]).force)
        self.assertTrue(
            parser.parse_args(["--no-force", "--force"]).force)
        args = parser.parse_args(convert_old_build_args(["-NoForce"]))
        args.platform = Platform.WINDOWS.value
        self.assertFalse(BuildParams.from_args(args).force)

    def test_windows_script_contracts(self):
        # RV27-C-03/C-05/C-11：ps1 静态契约（VM 无 MSVC/PS，待开发机复核）。
        main_ps1 = ROOT / "installer/build/windows/build_windows.ps1"
        thin_ps1 = ROOT / "tools/build/windows/build_windows.ps1"
        toolchain_ps1 = ROOT / "tools/build/toolchain.ps1"
        main_bytes = main_ps1.read_bytes()
        self.assertTrue(main_bytes.startswith(b"\xef\xbb\xbf"),
                        "主 build_windows.ps1 须带 UTF-8 BOM")
        self.assertTrue(toolchain_ps1.read_bytes().startswith(
            b"\xef\xbb\xbf"), "toolchain.ps1 含中文须带 UTF-8 BOM")
        thin = thin_ps1.read_text(encoding="utf-8-sig")
        self.assertIn("[switch]$NoForce", thin)
        main = main_bytes.decode("utf-8-sig")
        # Step 5 先落 projectM 桥对、再 pack staging 补 driver/：
        # staging 模式的缺桥拒包门不豁免，干净机 dist 才能自包含。
        self.assertLess(main.index('projectm.py" $DistPortable'),
                        main.index("python $PackPy --mode staging"))

    def test_old_args_flow_into_parser(self):
        parser = create_build_parser(include_platform=False)
        converted = convert_old_build_args(
            ["-BuildType", "Debug", "-SkipDrivers", "-Force"])
        args = parser.parse_args(converted)
        args.platform = Platform.WINDOWS.value
        p = BuildParams.from_args(args)
        self.assertEqual(p.config, BuildConfig.DEBUG)
        self.assertTrue(p.skip_drivers)
        self.assertTrue(p.force)

    def test_validate_params_rules(self):
        def errs(**kw):
            base = dict(platform=Platform.WINDOWS)
            base.update(kw)
            return validate_params(BuildParams(**base))

        self.assertTrue(errs(package=True, config=BuildConfig.DEBUG))
        self.assertEqual(errs(package=True), [])
        self.assertTrue(errs(platform=Platform.LINUX, package=True))
        self.assertTrue(errs(platform=Platform.ANDROID, build_addons=True))
        self.assertTrue(errs(targets=["bogus"]))
        self.assertTrue(errs(clean=True, verify=True))
        self.assertTrue(errs(ksu="nope"))
        self.assertEqual(errs(platform=Platform.ANDROID, targets=["hal"]), [])
        self.assertEqual(errs(platform=Platform.ANDROID, targets=["all"]), [])

    def test_normalize_config_case_insensitive(self):
        self.assertEqual(normalize_config("release"), "Release")
        self.assertEqual(normalize_config(" DEBUG "), "Debug")
        with self.assertRaises(ValueError):
            normalize_config("Profile")

    def test_legacy_pack_parser_removed(self):
        for name in ("PackParams", "create_pack_parser",
                     "convert_old_pack_args", "ResourceTier", "PackMode",
                     "SignatureMode"):
            self.assertFalse(hasattr(params, name), name)


class TestCommon(unittest.TestCase):
    def test_merge_dict_deep_and_skips_private(self):
        base = {"a": {"x": 1, "y": 2}, "b": 1}
        common.merge_dict(base, {"a": {"y": 3}, "b": 4, "_README": ["x"]})
        self.assertEqual(base, {"a": {"x": 1, "y": 3}, "b": 4})

    def test_clean_windows_env_merges_path_variants(self):
        env = {
            "Path": "A;B",
            "PATH": "B;C",
            "foo": "1",
            "FOO": "2",
        }
        cleaned = common.clean_windows_env(env)
        self.assertEqual(cleaned["PATH"], "A;B;C")
        self.assertEqual(cleaned["foo"], "1")
        self.assertNotIn("Path", cleaned)
        self.assertNotIn("FOO", cleaned)

    def test_resolve_tool_prefers_toolchain_file(self):
        with tempfile.TemporaryDirectory() as td:
            exe = Path(td) / "mytool.exe"
            exe.write_text("x", encoding="utf-8")
            fake_tc = SimpleNamespace(tool=lambda name: str(exe))
            with mock.patch.object(common, "load_toolchain_module",
                                   return_value=fake_tc):
                self.assertEqual(common.resolve_tool("mytool"), str(exe))

    def test_build_environment_overlays_tokenchain(self):
        fake_tc = SimpleNamespace(
            overlay_env=lambda env: {**env, "FROM_TOOLCHAIN": "1"})
        with mock.patch.object(common, "load_toolchain_module",
                               return_value=fake_tc):
            env = common.build_environment({"PATH": "x"})
        self.assertEqual(env["FROM_TOOLCHAIN"], "1")
        self.assertEqual(env["PATH"], "x")

    def test_die_returns_system_exit(self):
        exc = common.die("boom")
        self.assertIsInstance(exc, SystemExit)
        self.assertIn("[build]", str(exc))

    def test_validate_git_environment_strips_incomplete(self):
        saved = {k: os.environ.get(k) for k in
                 ("GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0")}
        try:
            os.environ["GIT_CONFIG_COUNT"] = "1"
            os.environ.pop("GIT_CONFIG_KEY_0", None)
            os.environ.pop("GIT_CONFIG_VALUE_0", None)
            with redirect_stdout(io.StringIO()):
                self.assertTrue(common.validate_git_environment())
            self.assertNotIn("GIT_CONFIG_COUNT", os.environ)
        finally:
            for key, value in saved.items():
                if value is None:
                    os.environ.pop(key, None)
                else:
                    os.environ[key] = value


class TestWatchDexSdk(unittest.TestCase):
    @staticmethod
    def _mk_sdk(base: Path, name: str) -> Path:
        p = base / name
        (p / "platforms").mkdir(parents=True)
        return p

    def test_find_sdk_fallbacks(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            explicit = self._mk_sdk(base, "explicit")
            env_sdk = self._mk_sdk(base, "env")
            tc_sdk = self._mk_sdk(base, "tc")
            lp_sdk = self._mk_sdk(base, "lp")
            app = base / "app"
            (app / "android").mkdir(parents=True)
            escaped = str(lp_sdk).replace(":", "\\:")
            (app / "android" / "local.properties").write_text(
                f"sdk.dir={escaped}\n", encoding="utf-8")
            with mock.patch.dict(os.environ, {"ANDROID_HOME": str(env_sdk)},
                                 clear=True), \
                    mock.patch.object(watch_dex, "APP", str(app)), \
                    mock.patch.object(watch_dex, "_toolchain_sdk",
                                      return_value=None), \
                    mock.patch.object(watch_dex, "_default_sdk_candidates",
                                      return_value=iter(())):
                self.assertEqual(watch_dex.find_sdk(str(explicit)),
                                 str(explicit))
                self.assertEqual(watch_dex.find_sdk(None), str(env_sdk))
            with mock.patch.dict(os.environ, {}, clear=True), \
                    mock.patch.object(watch_dex, "APP", str(app)), \
                    mock.patch.object(watch_dex, "_toolchain_sdk",
                                      return_value=str(tc_sdk)), \
                    mock.patch.object(watch_dex, "_default_sdk_candidates",
                                      return_value=iter(())):
                self.assertEqual(watch_dex.find_sdk(None), str(tc_sdk))
            with mock.patch.dict(os.environ, {}, clear=True), \
                    mock.patch.object(watch_dex, "APP", str(app)), \
                    mock.patch.object(watch_dex, "_toolchain_sdk",
                                      return_value=None), \
                    mock.patch.object(watch_dex, "_default_sdk_candidates",
                                      return_value=iter(())):
                self.assertEqual(watch_dex.find_sdk(None), str(lp_sdk))


class TestWindowsBuilder(unittest.TestCase):
    def test_staging_build_argv(self):
        self.assertEqual(staging_build_argv("release"),
                         ["-BuildType", "Release", "-NoForce"])
        self.assertEqual(staging_build_argv("Debug", True, True),
                         ["-BuildType", "Debug", "-SkipDrivers",
                          "-Force"])

    def test_build_script_args_full_mapping(self):
        p = BuildParams(
            platform=Platform.WINDOWS,
            config=BuildConfig.RELEASE,
            targets=["all"],
            skip_engine=True,
            skip_drivers=True,
            skip_flutter=True,
            skip_host_x86=True,
            skip_test_targets=True,
            force=True,
            package=True,
            build_addons=True,
        )
        self.assertEqual(build_script_args(p), [
            "-BuildType", "Release", "-SkipEngine", "-SkipDrivers",
            "-SkipFlutter", "-SkipHostX86", "-SkipTestTargets",
            "-Force", "-Package", "-BuildAddons",
        ])

    def test_skip_host_arm64_mapping(self):
        p = BuildParams(
            platform=Platform.WINDOWS,
            config=BuildConfig.RELEASE,
            skip_host_arm64=True,
        )
        self.assertIn("-SkipHostArm64", build_script_args(p))
        self.assertTrue(_effective_skips(p)["host_arm64"])
        self.assertEqual(
            convert_old_build_args(["-SkipHostArm64"]),
            ["--skip-host-arm64"])

    def test_targets_map_to_skips(self):
        p = BuildParams(platform=Platform.WINDOWS, targets=["engine"])
        skips = _effective_skips(p)
        self.assertFalse(skips["engine"])
        self.assertTrue(skips["drivers"])
        self.assertTrue(skips["flutter"])
        self.assertTrue(skips["test_targets"])
        self.assertFalse(skips["host_x86"])
        self.assertEqual(build_script_args(p), [
            "-BuildType", "Release", "-SkipDrivers", "-SkipFlutter",
            "-SkipTestTargets", "-NoForce",
        ])

    def test_build_delegates_to_ps_runner(self):
        builder = WindowsBuilder()
        p = BuildParams(platform=Platform.WINDOWS, package=True)
        result = SimpleNamespace(returncode=0)
        with mock.patch.object(win_build, "invoke_build_script",
                               return_value=result) as inv, \
                redirect_stdout(io.StringIO()):
            builder.build(p)
        inv.assert_called_once()
        args, kwargs = inv.call_args
        self.assertEqual(args[0], ["-BuildType", "Release",
                                    "-NoForce", "-Package"])
        self.assertEqual(kwargs["script"], builder.build_script)
        self.assertEqual(kwargs["cwd"], builder.project_root)
        self.assertTrue(kwargs["stream"])

    def test_build_failure_raises(self):
        builder = WindowsBuilder()
        p = BuildParams(platform=Platform.WINDOWS)
        with mock.patch.object(win_build, "invoke_build_script",
                               return_value=SimpleNamespace(returncode=7)), \
                redirect_stdout(io.StringIO()), \
                self.assertRaises(common.BuildError) as ctx:
            builder.build(p)
        self.assertIn("exit=7", str(ctx.exception))

    def test_build_rejects_wrong_platform_and_package_debug(self):
        builder = WindowsBuilder()
        with self.assertRaises(common.BuildError):
            builder.build(BuildParams(platform=Platform.LINUX))
        with self.assertRaises(common.BuildError):
            builder.build(BuildParams(platform=Platform.WINDOWS,
                                      config=BuildConfig.DEBUG, package=True))

    def test_validate_environment_non_windows(self):
        builder = WindowsBuilder()
        with mock.patch.object(win_build, "os",
                               SimpleNamespace(name="posix")), \
                redirect_stdout(io.StringIO()):
            self.assertFalse(builder.validate_environment())

    def test_validate_environment_ok_with_fake_tools(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            script = root / "installer" / "build" / "windows" / "build_windows.ps1"
            script.parent.mkdir(parents=True)
            script.write_text("# ps1\n", encoding="utf-8")
            builder = WindowsBuilder(root)
            with mock.patch.object(win_build, "os",
                                   SimpleNamespace(name="nt")), \
                    mock.patch.object(win_build, "resolve_tool",
                                      side_effect=lambda name: f"/x/{name}"), \
                    redirect_stdout(io.StringIO()):
                ok = builder.validate_environment(
                    BuildParams(platform=Platform.WINDOWS))
        self.assertTrue(ok)

    def test_validate_environment_missing_tools(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            script = root / "installer" / "build" / "windows" / "build_windows.ps1"
            script.parent.mkdir(parents=True)
            script.write_text("# ps1\n", encoding="utf-8")
            builder = WindowsBuilder(root)
            with mock.patch.object(win_build, "os",
                                   SimpleNamespace(name="nt")), \
                    mock.patch.object(win_build, "resolve_tool",
                                      return_value=None), \
                    redirect_stdout(io.StringIO()):
                ok = builder.validate_environment(
                    BuildParams(platform=Platform.WINDOWS))
        self.assertFalse(ok)

    def test_validate_environment_probes_powershell_fallback(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            script = root / "installer" / "build" / "windows" / "build_windows.ps1"
            script.parent.mkdir(parents=True)
            script.write_text("# ps1\n", encoding="utf-8")
            builder = WindowsBuilder(root)

            def fake_resolve(name):
                if name == "powershell":
                    return "/x/powershell"
                if name == "pwsh":
                    return None
                return f"/x/{name}"

            with mock.patch.object(win_build, "os",
                                   SimpleNamespace(name="nt")), \
                    mock.patch.object(win_build, "resolve_tool",
                                      side_effect=fake_resolve), \
                    redirect_stdout(io.StringIO()):
                ok = builder.validate_environment(
                    BuildParams(platform=Platform.WINDOWS))
        self.assertTrue(ok)


class TestLinuxBuilder(unittest.TestCase):
    def _make_sdk_layout(self, base: Path) -> tuple[Path, Path]:
        src = base / "src"
        src.mkdir(parents=True)
        (src / "CMakeLists.txt").write_text("v1\n", encoding="utf-8")
        install = base / "install"
        (install / "lib").mkdir(parents=True)
        (install / "include" / "projectM-4").mkdir(parents=True)
        (install / "include" / "projectM-4" / "core.h").write_text(
            "", encoding="utf-8")
        (install / "lib" / "libprojectM-4.so").write_bytes(b"so")
        (install / "lib" / "libprojectM-4.so.4").write_bytes(b"so")
        return src, install

    def test_sdk_stamp_roundtrip(self):
        with tempfile.TemporaryDirectory() as td:
            src, install = self._make_sdk_layout(Path(td))
            self.assertIsNotNone(
                linux_build._sdk_rebuild_reason(install, src))
            linux_build._write_sdk_stamp(install, src)
            self.assertIsNone(
                linux_build._sdk_rebuild_reason(install, src))
            (src / "CMakeLists.txt").write_text("v2\n", encoding="utf-8")
            self.assertIn("vendor", linux_build._sdk_rebuild_reason(
                install, src))
            (install / "lib" / "libprojectM-4.so.4").unlink()
            self.assertIsNotNone(
                linux_build._sdk_rebuild_reason(install, src))

    def test_build_projectm_injects_and_rebuilds_sdk(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src, install = self._make_sdk_layout(base)
            root = base / "repo"
            (root / "vendor" / "libprojectm").mkdir(parents=True)
            vendor_src = root / "vendor" / "libprojectm" / "source"
            shutil.copytree(src, vendor_src)
            bridge_build = base / "bridge-build"
            bridge_so = base / "bridge.so"
            bridge_so.write_bytes(b"so")
            calls = []

            def fake_run(cmd, cwd, what):
                calls.append((list(cmd), cwd, what))

            linux_build._write_sdk_stamp(install, vendor_src)
            rebuilt = []

            def fake_rebuild():
                rebuilt.append(1)
                linux_build._write_sdk_stamp(install, vendor_src)

            kw = dict(
                root=root, pm_sdk_install=install,
                pm_bridge_src=base / "bridge-src",
                pm_bridge_build=bridge_build, pm_bridge_so=bridge_so,
                run=fake_run, build_pm_sdk=fake_rebuild,
                die_fn=lambda m: common.BuildError(m),
                log_fn=lambda m: None,
                external_sdk=False,
            )
            linux_build._build_projectm(**kw)
            self.assertEqual(rebuilt, [])
            self.assertTrue(any("$ORIGIN" in " ".join(c)
                                for c, _cwd, _what in calls))
            calls.clear()
            (vendor_src / "CMakeLists.txt").write_text("v2\n", encoding="utf-8")
            linux_build._build_projectm(**kw)
            self.assertEqual(rebuilt, [1])
            self.assertTrue(any("projectM bridge configure" == what
                                for _c, _cwd, what in calls))

    def test_normalize_projectm_sdk_root(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            _src, install = self._make_sdk_layout(base)
            self.assertEqual(
                linux_build._normalize_projectm_sdk_root(install), install)
            # Release 布局：头与库都在 Release/ 下，返回 Release 目录
            rel = base / "sdk-rel"
            (rel / "Release" / "include" / "projectM-4").mkdir(parents=True)
            (rel / "Release" / "include" / "projectM-4" / "core.h"
             ).write_text("", encoding="utf-8")
            (rel / "Release" / "lib").mkdir()
            (rel / "Release" / "lib" / "libprojectM-4.so.4.2.0"
             ).write_bytes(b"so")
            self.assertEqual(linux_build._normalize_projectm_sdk_root(rel),
                             rel / "Release")
            # 仅有头无库 → 无效
            empty = base / "empty"
            (empty / "include" / "projectM-4").mkdir(parents=True)
            (empty / "include" / "projectM-4" / "core.h"
             ).write_text("", encoding="utf-8")
            (empty / "lib").mkdir()
            self.assertIsNone(linux_build._normalize_projectm_sdk_root(empty))
            self.assertIsNone(linux_build._normalize_projectm_sdk_root(
                base / "missing"))

    def test_external_projectm_sdk_from_toolchain(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            _src, valid = self._make_sdk_layout(base)
            bad = base / "bad-sdk"
            bad.mkdir()
            seen = {}

            def fake_tc(mapping):
                return SimpleNamespace(
                    sdk=lambda key: mapping.get(key, ""))

            with mock.patch.object(linux_build, "load_toolchain_module",
                                   return_value=fake_tc(
                                       {"projectm_linux_x64": str(valid)})):
                self.assertEqual(linux_build._external_projectm_sdk(), valid)
                seen["valid"] = True
            with mock.patch.object(linux_build, "load_toolchain_module",
                                   return_value=fake_tc(
                                       {"projectm_linux_x64": str(bad),
                                        "projectm": str(valid)})):
                self.assertEqual(linux_build._external_projectm_sdk(), valid)
            with mock.patch.object(linux_build, "load_toolchain_module",
                                   return_value=fake_tc(
                                       {"projectm_linux_x64": str(bad)})):
                self.assertIsNone(linux_build._external_projectm_sdk())
            with mock.patch.object(linux_build, "load_toolchain_module",
                                   return_value=None):
                self.assertIsNone(linux_build._external_projectm_sdk())
            self.assertTrue(seen.get("valid"))

    def test_build_projectm_ignores_external_sdk_and_uses_vendor(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src, external = self._make_sdk_layout(base)
            root = base / "repo"
            vendor_src = root / "vendor" / "libprojectm" / "source"
            vendor_src.parent.mkdir(parents=True)
            shutil.copytree(src, vendor_src)
            local_install = base / "local-install"
            (local_install / "lib").mkdir(parents=True)
            (local_install / "include" / "projectM-4").mkdir(parents=True)
            (local_install / "include" / "projectM-4" / "core.h").write_text(
                "", encoding="utf-8")
            (local_install / "lib" / "libprojectM-4.so").write_bytes(b"so")
            (local_install / "lib" / "libprojectM-4.so.4").write_bytes(b"so")
            linux_build._write_sdk_stamp(local_install, vendor_src)
            bridge_build = base / "bridge-build"
            bridge_so = base / "bridge.so"
            bridge_so.write_bytes(b"so")
            calls = []

            def fake_run(cmd, cwd, what, **kw):
                calls.append((list(cmd), cwd, what, kw))

            def fail_rebuild(*args, **kwargs):
                raise AssertionError("本地 vendor 印章相符时不应重编")

            with mock.patch.object(linux_build, "_external_projectm_sdk",
                                   return_value=external):
                linux_build._build_projectm(
                    root=root,
                    pm_sdk_install=local_install,
                    pm_bridge_src=base / "bridge-src",
                    pm_bridge_build=bridge_build,
                    pm_bridge_so=bridge_so,
                    run=fake_run, build_pm_sdk=fail_rebuild,
                    die_fn=lambda m: common.BuildError(m),
                    log_fn=lambda m: None,
                    env={"TOOLCHAIN_MARK": "1"},
                    external_sdk=external,
                )
            configure = [c for c, _cwd, what, _kw in calls
                         if what == "projectM bridge configure"]
            self.assertEqual(len(configure), 1)
            self.assertIn(f"-DAURADSP_PROJECTM_ROOT={local_install}",
                          configure[0])
            self.assertNotIn(f"-DAURADSP_PROJECTM_ROOT={external}",
                             configure[0])
            self.assertTrue(all(kw.get("env") == {"TOOLCHAIN_MARK": "1"}
                                for _c, _cwd, _w, kw in calls))

    def test_build_projectm_rebuilds_vendor_even_with_external_sdk(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src, external = self._make_sdk_layout(base)
            root = base / "repo"
            vendor_src = root / "vendor" / "libprojectm" / "source"
            vendor_src.parent.mkdir(parents=True)
            shutil.copytree(src, vendor_src)
            local_install = base / "local-install"
            (local_install / "lib").mkdir(parents=True)
            (local_install / "include" / "projectM-4").mkdir(parents=True)
            (local_install / "include" / "projectM-4" / "core.h").write_text(
                "", encoding="utf-8")
            (local_install / "lib" / "libprojectM-4.so").write_bytes(b"so")
            (local_install / "lib" / "libprojectM-4.so.4").write_bytes(b"so")
            bridge_build = base / "bridge-build"
            bridge_so = base / "bridge.so"
            bridge_so.write_bytes(b"so")
            calls = []
            rebuilt = []

            def fake_run(cmd, cwd, what, **kw):
                calls.append((list(cmd), cwd, what, kw))

            def fake_rebuild(*args, **kwargs):
                rebuilt.append(1)
                linux_build._write_sdk_stamp(local_install, vendor_src)

            linux_build._build_projectm(
                root=root,
                pm_sdk_install=local_install,
                pm_bridge_src=base / "bridge-src",
                pm_bridge_build=bridge_build,
                pm_bridge_so=bridge_so,
                run=fake_run, build_pm_sdk=fake_rebuild,
                die_fn=lambda m: common.BuildError(m),
                log_fn=lambda m: None,
                external_sdk=external,
            )
            self.assertEqual(rebuilt, [1])
            configure = [c for c, _cwd, what, _kw in calls
                         if what == "projectM bridge configure"]
            self.assertEqual(len(configure), 1)
            self.assertIn(f"-DAURADSP_PROJECTM_ROOT={local_install}",
                          configure[0])

    def test_build_linux_env_passthrough(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            app = root / "app"
            sync = root / "sync.py"
            calls = []
            pm_kwargs = []
            marker = {"TOOLCHAIN_MARK": "1"}

            def fake_run(cmd, cwd, what, **kw):
                calls.append((list(cmd), Path(cwd), what, kw))

            def fake_runner(cmd, cwd=None, **kw):
                calls.append((list(cmd), Path(cwd or "."), "sync-exec", kw))
                return SimpleNamespace(returncode=0)

            with mock.patch.object(linux_build, "resolve_tool",
                                   side_effect=lambda n: n):
                linux_build.build_linux(
                    root=root, app_dir=app, sync_artifacts=sync,
                    targets=["all"], config="Release",
                    run=fake_run,
                    build_projectm=lambda **kw: pm_kwargs.append(kw),
                    die_fn=lambda m: common.BuildError(m),
                    log_fn=lambda m: None, warn_fn=lambda m: None,
                    runner=fake_runner, env=marker,
                )
            self.assertEqual(pm_kwargs, [{"env": marker}])
            self.assertTrue(calls)
            engine_env = dict(marker)
            engine_env["AURADSP_BUILD_PROJECTM_BRIDGE"] = "OFF"
            for _c, _cwd, what, kw in calls:
                if what in ("configure", "engine"):
                    self.assertEqual(kw.get("env"), engine_env)
                else:
                    self.assertEqual(kw.get("env"), marker)

    def test_linux_builder_build_passes_build_environment(self):
        with tempfile.TemporaryDirectory() as td:
            builder = linux_build.LinuxBuilder(td)
            p = BuildParams(platform=Platform.LINUX)
            sentinel = {"FROM_TOOLCHAIN": "1"}
            with mock.patch.object(linux_build, "build_environment",
                                   return_value=sentinel), \
                    mock.patch.object(linux_build, "build_linux") as bl, \
                    redirect_stdout(io.StringIO()):
                builder.build(p)
            self.assertEqual(bl.call_args.kwargs["env"], sentinel)

    def test_build_linux_full_command_plan(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            app = root / "app"
            sync = root / "sync.py"
            calls = []
            projectm_called = []

            def fake_run(cmd, cwd, what):
                calls.append((list(cmd), Path(cwd), what))

            def fake_runner(cmd, cwd=None):
                calls.append((list(cmd), Path(cwd or "."), "sync-exec"))
                return SimpleNamespace(returncode=0)

            with mock.patch.object(linux_build, "resolve_tool",
                                   side_effect=lambda n: n):
                linux_build.build_linux(
                    root=root, app_dir=app, sync_artifacts=sync,
                    targets=["all"], config="Release",
                    run=fake_run,
                    build_projectm=lambda: projectm_called.append(1),
                    die_fn=lambda m: common.BuildError(m),
                    log_fn=lambda m: None, warn_fn=lambda m: None,
                    runner=fake_runner,
                )
            self.assertEqual(projectm_called, [1])
            self.assertEqual(calls[0][0],
                             ["cmake", "--preset", "linux-x64",
                              "-DAURADSP_BUILD_HOST_X86=ON",
                              "-DAURADSP_BUILD_PROJECTM_BRIDGE=OFF",
                              "-DAURADSP_PROJECTM_ROOT="])
            self.assertEqual(calls[1][0],
                             ["cmake", "--build", "--preset",
                              "linux-x64-release"])
            self.assertEqual(calls[2][0],
                             ["flutter", "build", "linux", "--release",
                              "--no-tree-shake-icons"])
            self.assertEqual(calls[2][1], app)
            self.assertEqual(calls[3][0],
                             [sys.executable, str(sync), "--config", "Release"])
            self.assertEqual(calls[3][1], root)

    def test_build_linux_debug_command_plan(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            app = root / "app"
            sync = root / "sync.py"
            calls = []

            def fake_run(cmd, cwd, what):
                calls.append((list(cmd), Path(cwd), what))

            def fake_runner(cmd, cwd=None):
                calls.append((list(cmd), Path(cwd or "."), "sync-exec"))
                return SimpleNamespace(returncode=0)

            with mock.patch.object(linux_build, "resolve_tool",
                                   side_effect=lambda n: n):
                linux_build.build_linux(
                    root=root, app_dir=app, sync_artifacts=sync,
                    targets=["engine", "flutter", "sync"], config="Debug",
                    run=fake_run,
                    build_projectm=lambda: None,
                    die_fn=lambda m: common.BuildError(m),
                    log_fn=lambda m: None, warn_fn=lambda m: None,
                    runner=fake_runner,
                )
            self.assertEqual(calls[1][0],
                             ["cmake", "--build", "--preset",
                              "linux-x64-debug"])
            self.assertEqual(calls[2][0],
                             ["flutter", "build", "linux", "--debug",
                              "--no-tree-shake-icons"])
            self.assertEqual(calls[3][0],
                             [sys.executable, str(sync), "--config", "Debug"])

    def test_build_linux_sync_rc_tolerance(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            with mock.patch.object(linux_build, "resolve_tool",
                                   side_effect=lambda n: n):
                linux_build.build_linux(
                    root=root, app_dir=root, sync_artifacts=root / "s.py",
                    targets=["sync"], config="Release",
                    run=lambda *a: None, build_projectm=lambda: None,
                    die_fn=lambda m: common.BuildError(m),
                    log_fn=lambda m: None, warn_fn=lambda m: None,
                    runner=lambda cmd, cwd=None: SimpleNamespace(returncode=2),
                )
                with self.assertRaises(common.BuildError):
                    linux_build.build_linux(
                        root=root, app_dir=root,
                        sync_artifacts=root / "s.py",
                        targets=["sync"], config="Release",
                        run=lambda *a: None, build_projectm=lambda: None,
                        die_fn=lambda m: common.BuildError(m),
                        log_fn=lambda m: None, warn_fn=lambda m: None,
                        runner=lambda cmd, cwd=None:
                            SimpleNamespace(returncode=1),
                    )

    def test_build_linux_missing_tool(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            with mock.patch.object(linux_build, "resolve_tool",
                                   return_value=None):
                with self.assertRaises(common.BuildError) as ctx:
                    linux_build.build_linux(
                        root=root, app_dir=root,
                        sync_artifacts=root / "s.py",
                        targets=["engine"], config="Release",
                        run=lambda *a: None,
                        die_fn=lambda m: common.BuildError(m),
                        log_fn=lambda m: None,
                    )
        self.assertIn("cmake", str(ctx.exception))

    def test_linux_builder_skip_flutter_keeps_other_steps(self):
        with tempfile.TemporaryDirectory() as td:
            builder = linux_build.LinuxBuilder(td)
            p = BuildParams(platform=Platform.LINUX, skip_flutter=True)
            with mock.patch.object(linux_build, "build_linux") as bl, \
                    redirect_stdout(io.StringIO()):
                builder.build(p)
            bl.assert_called_once()
            kwargs = bl.call_args.kwargs
            self.assertNotIn("flutter", kwargs["targets"])
            self.assertIn("engine", kwargs["targets"])
            self.assertIn("projectm", kwargs["targets"])
            self.assertIn("sync", kwargs["targets"])

    def test_linux_builder_rejects_wrong_platform(self):
        with tempfile.TemporaryDirectory() as td:
            builder = linux_build.LinuxBuilder(td)
            with self.assertRaises(common.BuildError):
                builder.build(BuildParams(platform=Platform.WINDOWS))

    def test_linux_validate_environment(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "app" / "auradsp_app").mkdir(parents=True)
            builder = linux_build.LinuxBuilder(root)
            with mock.patch.object(linux_build, "host_supports",
                                   return_value=True), \
                    mock.patch.object(linux_build, "resolve_tool",
                                      side_effect=lambda n: f"/x/{n}"), \
                    redirect_stdout(io.StringIO()):
                self.assertTrue(builder.validate_environment(
                    BuildParams(platform=Platform.LINUX)))
            with mock.patch.object(linux_build, "host_supports",
                                   return_value=True), \
                    mock.patch.object(linux_build, "resolve_tool",
                                      return_value=None), \
                    redirect_stdout(io.StringIO()):
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.LINUX)))
            params = BuildParams(platform=Platform.LINUX, skip_flutter=True)
            with mock.patch.object(linux_build, "host_supports",
                                   return_value=True), \
                    mock.patch.object(linux_build, "resolve_tool",
                                      side_effect=lambda n: f"/x/{n}"), \
                    redirect_stdout(io.StringIO()):
                self.assertTrue(builder.validate_environment(params))

    def test_linux_validate_environment_rejects_non_linux_host(self):
        with tempfile.TemporaryDirectory() as td:
            builder = linux_build.LinuxBuilder(td)
            out = io.StringIO()
            with mock.patch.object(linux_build, "host_supports",
                                   return_value=False), \
                    mock.patch.object(linux_build, "host_platform",
                                      return_value="windows"), \
                    redirect_stdout(out):
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.LINUX)))
            self.assertIn("只能在 Linux 宿主", out.getvalue())

    def test_linux_clean(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            builder = linux_build.LinuxBuilder(root)
            (root / "build" / "projectm-sdk" / "linux-x64").mkdir(parents=True)
            builder.pm_bridge_build.mkdir(parents=True)
            (root / "app" / "auradsp_app" / "build").mkdir(parents=True)
            with redirect_stdout(io.StringIO()):
                builder.clean("Release")
            self.assertFalse(builder.pm_bridge_build.exists())

    def test_sync_artifacts_platform_layout_config(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location(
            "sync_artifacts_under_test",
            ROOT / "tools" / "build" / "sync_artifacts.py")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        with mock.patch.object(mod.sys, "platform", "linux"):
            sources, targets, dedicated, dist = mod.platform_layout("Debug")
            self.assertEqual(sources[0][0],
                             mod.ROOT / "core/desktop/linux/out/Debug")
            self.assertIn(mod.ROOT / "app/auradsp_app/build/linux/x64/debug/bundle/lib",
                          targets)
            self.assertEqual(sources[3][0],
                             mod.ROOT / "build/projectm-bridge-linux")
            self.assertIsNone(dedicated)
            self.assertEqual(dist, "AuraDSP-Linux-x64")
        with mock.patch.object(mod.sys, "platform", "win32"):
            sources, targets, dedicated, dist = mod.platform_layout("Debug")
            self.assertEqual(sources[0][0],
                             mod.ROOT / "core/desktop/windows/out/Debug")
            self.assertEqual(sources[3][0],
                             mod.ROOT / "core/desktop/windows-drivers/out/Debug")
            self.assertIn(mod.ROOT / "app/auradsp_app/build/windows/x64/runner/Debug",
                          targets)
            self.assertEqual(dedicated[1],
                             mod.ROOT / "core/desktop/windows-drivers/out/Debug/auradsp_engine.dll")
            self.assertEqual(dist, "AuraDSP-Windows-x64")


class TestAndroidBuilder(unittest.TestCase):
    def test_build_apks_three_commands_and_env_identity(self):
        env = {"PATH": "/fake"}
        calls = []

        def fake_run(cmd, **kwargs):
            calls.append((list(cmd), kwargs))
            return SimpleNamespace(returncode=0)

        with tempfile.TemporaryDirectory() as td:
            android_build.build_apks(
                env=env, flutter_exe="/fake/flutter",
                app_dir=Path(td), log_fn=lambda m: None,
                die_fn=lambda m: common.BuildError(m), runner=fake_run)
        self.assertEqual(len(calls), 3)
        self.assertTrue(calls[0][0][:2] == ["/fake/flutter", "build"])
        self.assertIn("--split-per-abi", calls[0][0])
        self.assertEqual(calls[1][0][:3],
                         ["/fake/flutter", "build", "apk"])
        self.assertNotIn("--split-per-abi", calls[1][0])
        self.assertEqual(calls[2][0][:3],
                         ["/fake/flutter", "build", "appbundle"])
        for _cmd, kwargs in calls:
            self.assertIs(kwargs["env"], env)

    def test_build_apks_debug_mode(self):
        calls = []
        with tempfile.TemporaryDirectory() as td:
            android_build.build_apks(
                env=None, flutter_exe="/fake/flutter", config="debug",
                app_dir=Path(td), log_fn=lambda m: None,
                die_fn=lambda m: common.BuildError(m),
                runner=lambda cmd, **kw: (
                    calls.append(cmd), SimpleNamespace(returncode=0))[1])
        self.assertTrue(all("--debug" in c for c in calls))

    def test_build_apks_missing_flutter_and_failure(self):
        with tempfile.TemporaryDirectory() as td:
            with mock.patch.object(android_build, "find_flutter_exe",
                                   return_value=None):
                with self.assertRaises(common.BuildError) as ctx:
                    android_build.build_apks(
                        app_dir=Path(td), die_fn=lambda m: common.BuildError(m),
                        log_fn=lambda m: None)
            self.assertIn("flutter", str(ctx.exception))
            with self.assertRaises(common.BuildError) as ctx:
                android_build.build_apks(
                    app_dir=Path(td), flutter_exe="/fake/flutter",
                    die_fn=lambda m: common.BuildError(m),
                    log_fn=lambda m: None,
                    runner=lambda cmd, **kw: SimpleNamespace(returncode=2))
            self.assertIn("rc=2", str(ctx.exception))

    def test_read_module_prop(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "module.prop"
            p.write_text("# c\nid=x\nversion=0.1.0\nversionCode=1000\n",
                         encoding="utf-8")
            prop = android_build.read_module_prop(
                p, die_fn=lambda m: common.BuildError(m))
            self.assertEqual(prop["version"], "0.1.0")
            self.assertEqual(prop["versionCode"], "1000")
            p.write_text("id=x\nversion=0.1.0\n", encoding="utf-8")
            with self.assertRaises(common.BuildError):
                android_build.read_module_prop(
                    p, die_fn=lambda m: common.BuildError(m))
            with self.assertRaises(common.BuildError):
                android_build.read_module_prop(
                    Path(td) / "missing.prop",
                    die_fn=lambda m: common.BuildError(m))

    def test_ksu_zip_path_naming(self):
        out = android_build.ksu_zip_path(
            {"version": "0.1.0", "versionCode": "1000"}, out_dir=Path("x"))
        self.assertEqual(out, Path("x") / "AuraDSP_Engine_v0.1.0.zip")

    def _ksu_fixture(self, td: Path):
        root = td / "repo"
        ksu_dir = root / "core" / "android" / "ksu_module"
        ksu_dir.mkdir(parents=True)
        (ksu_dir / "build_module.py").write_text(
            "# stub\n", encoding="utf-8")
        out_dir = ksu_dir / "out"
        out_dir.mkdir()
        prop = ksu_dir / "module.prop"
        prop.write_text("version=0.1.0\nversionCode=1000\n", encoding="utf-8")
        hal = root / "core" / "android" / "hal" / "effect" / "build" / \
            "libauradsp_effect.so"
        hal.parent.mkdir(parents=True)
        hal.write_bytes(b"so")
        return root, ksu_dir, out_dir, prop, hal

    def test_build_ksu_skip_and_missing_hal(self):
        calls = []
        runner = lambda *a, **kw: calls.append((a, kw)) or \
            SimpleNamespace(returncode=0)
        self.assertIsNone(android_build.build_ksu(
            "skip", log_fn=lambda m: None, warn_fn=lambda m: None,
            die_fn=lambda m: common.BuildError(m), runner=runner))
        self.assertEqual(calls, [])
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            hal = root / "missing.so"
            warnings = []
            result = android_build.build_ksu(
                "auto", log_fn=lambda m: None,
                warn_fn=warnings.append,
                die_fn=lambda m: common.BuildError(m), runner=runner,
                root=root, hal_so=hal, ksu_dir=root, ksu_out=root,
                module_prop=root / "module.prop")
            self.assertIsNone(result)
            self.assertTrue(warnings)
            with self.assertRaises(common.BuildError):
                android_build.build_ksu(
                    "require", log_fn=lambda m: None,
                    warn_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m), runner=runner,
                    root=root, hal_so=hal, ksu_dir=root, ksu_out=root,
                    module_prop=root / "module.prop")
            self.assertEqual(calls, [])

    def test_build_ksu_success_with_env(self):
        with tempfile.TemporaryDirectory() as td:
            root, ksu_dir, out_dir, prop, hal = self._ksu_fixture(Path(td))
            env = {"PATH": "/fake"}
            calls = []

            def fake_run(cmd, **kwargs):
                calls.append((list(cmd), kwargs))
                (out_dir / "AuraDSP_Engine_v0.1.0.zip").write_bytes(b"PK")
                return SimpleNamespace(returncode=0)

            result = android_build.build_ksu(
                "require", env=env, log_fn=lambda m: None,
                warn_fn=lambda m: None,
                die_fn=lambda m: common.BuildError(m),
                root=root, hal_so=hal, ksu_dir=ksu_dir, ksu_out=out_dir,
                module_prop=prop, runner=fake_run)
            self.assertEqual(
                result, out_dir / "AuraDSP_Engine_v0.1.0.zip")
            self.assertEqual(calls[0][0],
                             [sys.executable, str(ksu_dir / "build_module.py")])
            self.assertEqual(calls[0][1]["cwd"], str(root))
            self.assertIs(calls[0][1]["env"], env)

    def test_build_ksu_missing_output_and_runner_failure(self):
        with tempfile.TemporaryDirectory() as td:
            root, ksu_dir, out_dir, prop, hal = self._ksu_fixture(Path(td))
            with self.assertRaises(common.BuildError) as ctx:
                android_build.build_ksu(
                    "require", log_fn=lambda m: None,
                    warn_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    root=root, hal_so=hal, ksu_dir=ksu_dir, ksu_out=out_dir,
                    module_prop=prop,
                    runner=lambda cmd, **kw: SimpleNamespace(returncode=0))
            self.assertIn("未找到产物", str(ctx.exception))
            with self.assertRaises(common.BuildError):
                android_build.build_ksu(
                    "require", log_fn=lambda m: None,
                    warn_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    root=root, hal_so=hal, ksu_dir=ksu_dir, ksu_out=out_dir,
                    module_prop=prop,
                    runner=lambda cmd, **kw: SimpleNamespace(returncode=3))

    def test_android_builder_target_selection(self):
        with tempfile.TemporaryDirectory() as td:
            builder = android_build.AndroidBuilder(td)
            env = {"X": "1"}
            with mock.patch.object(android_build, "build_apks") as apks, \
                    mock.patch.object(android_build, "build_hal") as hal, \
                    mock.patch.object(android_build, "build_ksu") as ksu, \
                    mock.patch.object(android_build, "build_environment",
                                      return_value=env), \
                    redirect_stdout(io.StringIO()):
                builder.build(BuildParams(platform=Platform.ANDROID,
                                          targets=["flutter"]))
                apks.assert_called_once()
                hal.assert_not_called()
                ksu.assert_not_called()
                apks.reset_mock()
                builder.build(BuildParams(platform=Platform.ANDROID,
                                          targets=["ksu"], ksu="require"))
                apks.assert_not_called()
                hal.assert_not_called()
                ksu.assert_called_once()
                ksu.reset_mock()
                builder.build(BuildParams(platform=Platform.ANDROID,
                                          targets=["hal"]))
                apks.assert_not_called()
                hal.assert_called_once()
                ksu.assert_not_called()
                hal.reset_mock()
                builder.build(BuildParams(platform=Platform.ANDROID,
                                          targets=["all"]))
                apks.assert_called_once()
                hal.assert_called_once()
                ksu.assert_called_once()
                for call in (apks.call_args, hal.call_args, ksu.call_args):
                    self.assertIs(call.kwargs["env"], env)
            with self.assertRaises(common.BuildError):
                builder.build(BuildParams(platform=Platform.WINDOWS))

    def test_build_hal_command_plan(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            hal_src = root / "core" / "android" / "hal" / "effect"
            hal_src.mkdir(parents=True)
            (hal_src / "CMakeLists.txt").write_text("# cmake\n",
                                                    encoding="utf-8")
            _mk_aidl_gen_ready(root)
            ndk = root / "ndk"
            (ndk / "build" / "cmake").mkdir(parents=True)
            (ndk / "build" / "cmake"
             / "android.toolchain.cmake").write_text("", encoding="utf-8")
            hal_build = hal_src / "build"
            hal_so = hal_build / "libauradsp_effect.so"
            calls = []
            env = {"PATH": "/fake"}

            def fake_run(cmd, **kwargs):
                calls.append((list(cmd), kwargs))
                if "--build" in cmd:
                    hal_so.parent.mkdir(parents=True, exist_ok=True)
                    hal_so.write_bytes(b"so")
                return SimpleNamespace(returncode=0)

            result = android_build.build_hal(
                env=env, config="Debug", root=root, hal_src=hal_src,
                hal_build=hal_build, hal_so=hal_so,
                cmake_exe="/sdk/cmake", ndk_root=ndk,
                ninja_exe="/sdk/ninja", log_fn=lambda m: None,
                die_fn=lambda m: common.BuildError(m), runner=fake_run)
            self.assertEqual(result, hal_so)
            self.assertEqual(len(calls), 2)
            configure = calls[0][0]
            self.assertEqual(configure[:2], ["/sdk/cmake", "-S"])
            self.assertIn("-G", configure)
            self.assertIn("Ninja", configure)
            self.assertIn(f"-DCMAKE_TOOLCHAIN_FILE={ndk / 'build' / 'cmake' / 'android.toolchain.cmake'}",
                          configure)
            self.assertIn("-DANDROID_ABI=arm64-v8a", configure)
            self.assertIn("-DANDROID_PLATFORM=android-34", configure)
            self.assertIn("-DCMAKE_BUILD_TYPE=Debug", configure)
            self.assertIn("-DCMAKE_MAKE_PROGRAM=/sdk/ninja", configure)
            self.assertEqual(calls[1][0],
                             ["/sdk/cmake", "--build", str(hal_build)])
            self.assertTrue(all(kw["env"] is env for _c, kw in calls))

    def test_build_hal_missing_prerequisites(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            hal_src = root / "core" / "android" / "hal" / "effect"
            hal_src.mkdir(parents=True)
            (hal_src / "CMakeLists.txt").write_text("# cmake\n",
                                                    encoding="utf-8")
            with mock.patch.object(android_build, "find_android_ndk",
                                   return_value=None), \
                    self.assertRaises(android_build.HalUnavailable):
                android_build.build_hal(
                    env={}, root=root, hal_src=hal_src,
                    log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=0))
            ndk = root / "ndk"
            (ndk / "build" / "cmake").mkdir(parents=True)
            (ndk / "build" / "cmake"
             / "android.toolchain.cmake").write_text("", encoding="utf-8")
            with mock.patch.object(android_build, "find_android_aidl",
                                   return_value=None), \
                    self.assertRaises(android_build.HalUnavailable) as ctx:
                android_build.build_hal(
                    env={}, root=root, hal_src=hal_src,
                    cmake_exe="/sdk/cmake", ndk_root=ndk,
                    ninja_exe="/sdk/ninja",
                    log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=0))
            self.assertIn("aidl", str(ctx.exception))

    def test_build_hal_missing_cmake_toolchain_and_cmakelists(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            hal_src = root / "core" / "android" / "hal" / "effect"
            hal_src.mkdir(parents=True)
            (hal_src / "CMakeLists.txt").write_text("# cmake\n",
                                                    encoding="utf-8")
            _mk_aidl_gen_ready(root)
            ndk = root / "ndk"
            (ndk / "build" / "cmake").mkdir(parents=True)
            with self.assertRaises(android_build.HalUnavailable) as ctx:
                android_build.build_hal(
                    env={}, root=root, hal_src=hal_src,
                    cmake_exe="/sdk/cmake", ndk_root=ndk,
                    ninja_exe="/sdk/ninja", log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=0))
            self.assertIn("toolchain", str(ctx.exception))
            (ndk / "build" / "cmake"
             / "android.toolchain.cmake").write_text("", encoding="utf-8")
            with mock.patch.object(android_build, "find_android_cmake",
                                   return_value=None), \
                    self.assertRaises(android_build.HalUnavailable) as ctx:
                android_build.build_hal(
                    env={}, root=root, hal_src=hal_src,
                    ndk_root=ndk, ninja_exe="/sdk/ninja",
                    log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=0))
            self.assertIn("CMake", str(ctx.exception))
            (hal_src / "CMakeLists.txt").unlink()
            with self.assertRaises(android_build.HalUnavailable) as ctx:
                android_build.build_hal(
                    env={}, root=root, hal_src=hal_src,
                    cmake_exe="/sdk/cmake", ndk_root=ndk,
                    ninja_exe="/sdk/ninja", log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=0))
            self.assertIn("HAL 源码目录缺失", str(ctx.exception))

    def test_build_hal_missing_ninja_raises_hal_unavailable(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            hal_src = root / "core" / "android" / "hal" / "effect"
            hal_src.mkdir(parents=True)
            (hal_src / "CMakeLists.txt").write_text("# cmake\n",
                                                    encoding="utf-8")
            _mk_aidl_gen_ready(root)
            ndk = root / "ndk"
            (ndk / "build" / "cmake").mkdir(parents=True)
            (ndk / "build" / "cmake"
             / "android.toolchain.cmake").write_text("", encoding="utf-8")
            with mock.patch.object(android_build, "find_android_ninja",
                                   return_value=None), \
                    self.assertRaises(android_build.HalUnavailable) as ctx:
                android_build.build_hal(
                    env={}, root=root, hal_src=hal_src,
                    cmake_exe="/sdk/cmake", ndk_root=ndk,
                    log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=0))
            self.assertIn("Ninja", str(ctx.exception))

    def test_build_hal_auto_generates_aidl_gen(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            hal_src = root / "core" / "android" / "hal" / "effect"
            hal_src.mkdir(parents=True)
            (hal_src / "CMakeLists.txt").write_text("# cmake\n",
                                                    encoding="utf-8")
            platform_src = root / "core" / "android" / "platform-src"
            for rel in (
                "platform_system_hardware_interfaces/media/aidl/android/media/audio/common",
                "platform_system_hardware_interfaces/media/aidl/android/media/audio/eraser",
                "platform_system_hardware_interfaces/media/aidl/android/media/soundtrigger",
                "android_hardware_interfaces/audio/aidl/android/hardware/audio/effect",
                "android_hardware_interfaces/audio/aidl/android/hardware/audio/common",
                "android_hardware_interfaces/common/fmq/aidl/android/hardware/common/fmq",
                "android_hardware_interfaces/common/aidl/android/hardware/common",
            ):
                d = platform_src / rel
                d.mkdir(parents=True)
                (d / "Sample.aidl").write_text("package x;\n",
                                               encoding="utf-8")
            ndk = root / "ndk"
            (ndk / "build" / "cmake").mkdir(parents=True)
            (ndk / "build" / "cmake"
             / "android.toolchain.cmake").write_text("", encoding="utf-8")
            hal_build = hal_src / "build"
            hal_so = hal_build / "libauradsp_effect.so"
            calls = []

            def fake_run(cmd, **kwargs):
                calls.append((list(cmd), kwargs))
                if "--build" in cmd:
                    hal_so.parent.mkdir(parents=True, exist_ok=True)
                    hal_so.write_bytes(b"so")
                return SimpleNamespace(returncode=0)

            with mock.patch.object(android_build, "find_android_aidl",
                                   return_value="/sdk/aidl"):
                result = android_build.build_hal(
                    env={}, root=root, hal_src=hal_src,
                    hal_build=hal_build, hal_so=hal_so,
                    cmake_exe="/sdk/cmake", ndk_root=ndk,
                    ninja_exe="/sdk/ninja", log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m), runner=fake_run)
            self.assertEqual(result, hal_so)
            aidl_calls = [c for c, _kw in calls if c[0] == "/sdk/aidl"]
            self.assertEqual(len(aidl_calls), 5)
            self.assertTrue(all("--lang=ndk" in c for c in aidl_calls))
            self.assertTrue(all("--min_sdk_version=34" in c for c in aidl_calls))
            self.assertTrue(any("--version" in c and "4" in c
                                for c in aidl_calls))
            self.assertTrue(any("--version" in c and "3" in c
                                for c in aidl_calls))
            self.assertTrue(any("--version" in c and "1" in c
                                for c in aidl_calls))
            self.assertTrue(any("--version" in c and "2" in c
                                for c in aidl_calls))
            gen_src = root / "core" / "android" / "aidl-gen" / "gen-src"
            self.assertTrue(gen_src.is_dir())
            configure = [c for c, _kw in calls if "-S" in c][0]
            self.assertIn("-DCMAKE_MAKE_PROGRAM=/sdk/ninja", configure)

    def test_generate_aidl_gen_failure_leaves_no_partial_output(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            platform_src = root / "core" / "android" / "platform-src"
            for rel in (
                "platform_system_hardware_interfaces/media/aidl/android/media/audio/common",
                "platform_system_hardware_interfaces/media/aidl/android/media/audio/eraser",
                "platform_system_hardware_interfaces/media/aidl/android/media/soundtrigger",
                "android_hardware_interfaces/audio/aidl/android/hardware/audio/effect",
                "android_hardware_interfaces/audio/aidl/android/hardware/audio/common",
                "android_hardware_interfaces/common/fmq/aidl/android/hardware/common/fmq",
                "android_hardware_interfaces/common/aidl/android/hardware/common",
            ):
                d = platform_src / rel
                d.mkdir(parents=True)
                (d / "Sample.aidl").write_text("package x;\n",
                                               encoding="utf-8")
            with self.assertRaises(common.BuildError):
                android_build.generate_aidl_gen(
                    root=root, aidl_exe="/sdk/aidl",
                    log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=1))
            self.assertFalse(
                (root / "core" / "android" / "aidl-gen").exists())
            self.assertFalse(
                (root / "core" / "android" / "aidl-gen.tmp").exists())

    def test_build_all_hal_policy(self):
        env = {"PATH": "/fake"}
        with mock.patch.object(android_build, "build_apks") as apks, \
                mock.patch.object(android_build, "build_hal") as hal, \
                mock.patch.object(android_build, "build_ksu") as ksu:
            warnings = []
            android_build.build_all(
                ksu="auto", env=env, config="Debug",
                log_fn=lambda m: None, warn_fn=warnings.append,
                die_fn=lambda m: common.BuildError(m))
            apks.assert_called_once()
            hal.assert_called_once()
            ksu.assert_called_once()
            self.assertEqual(apks.call_args.kwargs["config"], "Debug")
            self.assertEqual(hal.call_args.kwargs["config"], "Debug")
            apks.reset_mock(); hal.reset_mock(); ksu.reset_mock()
            hal.side_effect = android_build.HalUnavailable("no ndk")
            android_build.build_all(
                ksu="auto", env=env, log_fn=lambda m: None,
                warn_fn=warnings.append,
                die_fn=lambda m: common.BuildError(m))
            self.assertTrue(any("no ndk" in w for w in warnings))
            ksu.assert_called_once()
            apks.reset_mock(); hal.reset_mock(); ksu.reset_mock()
            with self.assertRaises(android_build.HalUnavailable):
                android_build.build_all(
                    ksu="require", env=env, log_fn=lambda m: None,
                    warn_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m))
            ksu.assert_not_called()
            apks.reset_mock(); hal.reset_mock(); ksu.reset_mock()
            hal.side_effect = None
            android_build.build_all(
                ksu="skip", env=env, log_fn=lambda m: None,
                warn_fn=lambda m: None,
                die_fn=lambda m: common.BuildError(m))
            hal.assert_not_called()
            ksu.assert_called_once()

    def test_android_builder_validate_and_clean(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            builder = android_build.AndroidBuilder(root)
            builder.app_dir.mkdir(parents=True)
            with mock.patch.object(android_build, "host_supports",
                                   return_value=True), \
                    mock.patch.object(android_build, "find_flutter_exe",
                                      return_value="/x/flutter"), \
                    mock.patch.object(android_build, "find_android_ndk",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_sdk",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_cmake",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_ninja",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_aidl",
                                      return_value=None), \
                    redirect_stdout(io.StringIO()):
                self.assertTrue(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID)))
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, ksu="require")))
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, targets=["hal"])))
            _mk_aidl_gen_ready(builder.project_root)
            builder.hal_src.mkdir(parents=True, exist_ok=True)
            (builder.hal_src / "CMakeLists.txt").write_text(
                "# cmake\n", encoding="utf-8")
            fake_ndk = builder.project_root / "ndk"
            (fake_ndk / "build" / "cmake").mkdir(parents=True)
            (fake_ndk / "build" / "cmake"
             / "android.toolchain.cmake").write_text("", encoding="utf-8")
            with mock.patch.object(android_build, "host_supports",
                                   return_value=True), \
                    mock.patch.object(android_build, "find_flutter_exe",
                                      return_value="/x/flutter"), \
                    mock.patch.object(android_build, "find_android_ndk",
                                      return_value=fake_ndk), \
                    mock.patch.object(android_build, "find_android_sdk",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_cmake",
                                      return_value="/x/cmake"), \
                    mock.patch.object(android_build, "find_android_ninja",
                                      return_value="/x/ninja"), \
                    redirect_stdout(io.StringIO()):
                self.assertTrue(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, ksu="require")))
            (builder.app_dir / "build").mkdir()
            builder.ksu_out.mkdir(parents=True)
            builder.hal_build_dir.mkdir(parents=True)
            with redirect_stdout(io.StringIO()):
                builder.clean("Debug")
            self.assertFalse((builder.app_dir / "build").exists())
            self.assertFalse(builder.ksu_out.exists())
            self.assertFalse(builder.hal_build_dir.exists())

    def _hal_ready_builder(self, td: str):
        root = Path(td)
        builder = android_build.AndroidBuilder(root)
        builder.app_dir.mkdir(parents=True)
        _mk_aidl_gen_ready(root)
        builder.hal_src.mkdir(parents=True)
        (builder.hal_src / "CMakeLists.txt").write_text(
            "# cmake\n", encoding="utf-8")
        fake_ndk = root / "ndk"
        (fake_ndk / "build" / "cmake").mkdir(parents=True)
        (fake_ndk / "build" / "cmake"
         / "android.toolchain.cmake").write_text("", encoding="utf-8")
        return builder, fake_ndk

    def test_android_validate_environment_skips_flutter_when_not_needed(self):
        with tempfile.TemporaryDirectory() as td:
            builder, fake_ndk = self._hal_ready_builder(td)
            with mock.patch.object(android_build, "host_supports",
                                   return_value=True), \
                    mock.patch.object(android_build, "find_flutter_exe",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_ndk",
                                      return_value=fake_ndk), \
                    mock.patch.object(android_build, "find_android_sdk",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_cmake",
                                      return_value="/x/cmake"), \
                    mock.patch.object(android_build, "find_android_ninja",
                                      return_value="/x/ninja"), \
                    redirect_stdout(io.StringIO()):
                self.assertTrue(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, targets=["hal"])))
                self.assertTrue(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, targets=["hal"],
                                skip_flutter=True)))
                self.assertTrue(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, skip_flutter=True)))
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID)))
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID,
                                targets=["flutter"])))
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, targets=["ksu"],
                                ksu="require")))
            builder.hal_so.parent.mkdir(parents=True)
            builder.hal_so.write_bytes(b"so")
            with mock.patch.object(android_build, "host_supports",
                                   return_value=True), \
                    mock.patch.object(android_build, "find_flutter_exe",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_ndk",
                                      return_value=fake_ndk), \
                    mock.patch.object(android_build, "find_android_sdk",
                                      return_value=None), \
                    mock.patch.object(android_build, "find_android_cmake",
                                      return_value="/x/cmake"), \
                    mock.patch.object(android_build, "find_android_ninja",
                                      return_value="/x/ninja"), \
                    redirect_stdout(io.StringIO()):
                self.assertTrue(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID, targets=["ksu"],
                                ksu="require")))

    def test_android_validate_environment_hal_prerequisites(self):
        with tempfile.TemporaryDirectory() as td:
            builder, fake_ndk = self._hal_ready_builder(td)
            common_patches = [
                mock.patch.object(android_build, "host_supports",
                                  return_value=True),
                mock.patch.object(android_build, "find_flutter_exe",
                                  return_value="/x/flutter"),
                mock.patch.object(android_build, "find_android_ndk",
                                  return_value=fake_ndk),
                mock.patch.object(android_build, "find_android_sdk",
                                  return_value=None),
                mock.patch.object(android_build, "find_android_cmake",
                                  return_value="/x/cmake"),
            ]
            for p in common_patches:
                p.start()
            try:
                with mock.patch.object(android_build, "find_android_ninja",
                                       return_value=None), \
                        redirect_stdout(io.StringIO()):
                    self.assertFalse(builder.validate_environment(
                        BuildParams(platform=Platform.ANDROID,
                                    targets=["hal"])))
                with mock.patch.object(android_build, "find_android_ninja",
                                       return_value="/x/ninja"), \
                        redirect_stdout(io.StringIO()):
                    self.assertTrue(builder.validate_environment(
                        BuildParams(platform=Platform.ANDROID,
                                    targets=["hal"])))
                toolchain = (fake_ndk / "build" / "cmake"
                             / "android.toolchain.cmake")
                toolchain.unlink()
                with mock.patch.object(android_build, "find_android_ninja",
                                       return_value="/x/ninja"), \
                        redirect_stdout(io.StringIO()):
                    self.assertFalse(builder.validate_environment(
                        BuildParams(platform=Platform.ANDROID,
                                    targets=["hal"])))
                toolchain.write_text("", encoding="utf-8")
                cmake_lists = builder.hal_src / "CMakeLists.txt"
                cmake_lists.unlink()
                with mock.patch.object(android_build, "find_android_ninja",
                                       return_value="/x/ninja"), \
                        redirect_stdout(io.StringIO()):
                    self.assertFalse(builder.validate_environment(
                        BuildParams(platform=Platform.ANDROID,
                                    targets=["hal"])))
                cmake_lists.write_text("# cmake\n", encoding="utf-8")
                aidl_gen = (builder.project_root / "core" / "android"
                            / "aidl-gen" / "gen-src")
                shutil.rmtree(aidl_gen)
                with mock.patch.object(android_build, "find_android_ninja",
                                       return_value="/x/ninja"), \
                        mock.patch.object(android_build, "find_android_aidl",
                                          return_value=None), \
                        redirect_stdout(io.StringIO()):
                    self.assertFalse(builder.validate_environment(
                        BuildParams(platform=Platform.ANDROID,
                                    targets=["hal"])))
                with mock.patch.object(android_build, "find_android_ninja",
                                       return_value="/x/ninja"), \
                        mock.patch.object(android_build, "find_android_aidl",
                                          return_value="/x/aidl"), \
                        redirect_stdout(io.StringIO()):
                    self.assertTrue(builder.validate_environment(
                        BuildParams(platform=Platform.ANDROID,
                                    targets=["hal"])))
            finally:
                for p in common_patches:
                    p.stop()

    def test_android_validate_environment_rejects_unsupported_host(self):
        with tempfile.TemporaryDirectory() as td:
            builder = android_build.AndroidBuilder(td)
            out = io.StringIO()
            with mock.patch.object(android_build, "host_supports",
                                   return_value=False), \
                    mock.patch.object(android_build, "host_platform",
                                      return_value="macos"), \
                    redirect_stdout(out):
                self.assertFalse(builder.validate_environment(
                    BuildParams(platform=Platform.ANDROID)))
            self.assertIn("Windows/Linux 宿主", out.getvalue())


class TestBuildSystemAndCli(unittest.TestCase):
    def test_create_builder_platform_map(self):
        system = BuildSystem()
        self.assertIsInstance(system._create_builder(Platform.WINDOWS),
                              WindowsBuilder)
        self.assertIsInstance(system._create_builder(Platform.LINUX),
                              linux_build.LinuxBuilder)
        self.assertIsInstance(system._create_builder(Platform.ANDROID),
                              android_build.AndroidBuilder)

    def test_as_platform_accepts_str_and_rejects_unknown(self):
        self.assertEqual(BuildSystem._as_platform("LINUX"), Platform.LINUX)
        self.assertEqual(BuildSystem._as_platform(Platform.WINDOWS),
                         Platform.WINDOWS)
        with self.assertRaises(common.BuildError):
            BuildSystem._as_platform("macos")

    def _fake_builder(self, env_ok=True):
        calls = []

        class FakeBuilder:
            def validate_environment(self, params):
                calls.append(("validate", params.platform))
                return env_ok

            def clean(self, config):
                calls.append(("clean", config))

            def build(self, params):
                calls.append(("build", params.platform))

        return FakeBuilder(), calls

    def test_build_verify_skips_compile(self):
        system = BuildSystem()
        builder, calls = self._fake_builder()
        p = BuildParams(platform=Platform.WINDOWS, verify=True)
        with mock.patch.object(build_mod, "host_supports",
                               return_value=True), \
                mock.patch.object(system, "_create_builder",
                                  return_value=builder), \
                redirect_stdout(io.StringIO()):
            rc = system.build(p)
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [("validate", Platform.WINDOWS)])

    def test_build_clean_then_build(self):
        system = BuildSystem()
        builder, calls = self._fake_builder()
        p = BuildParams(platform=Platform.WINDOWS, clean=True)
        with mock.patch.object(build_mod, "host_supports",
                               return_value=True), \
                mock.patch.object(system, "_create_builder",
                                  return_value=builder), \
                redirect_stdout(io.StringIO()):
            rc = system.build(p)
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [
            ("validate", Platform.WINDOWS),
            ("clean", "Release"),
            ("build", Platform.WINDOWS),
        ])

    def test_build_invalid_params_and_env_failure(self):
        system = BuildSystem()
        with self.assertRaises(common.BuildError):
            system.build(BuildParams(platform=Platform.LINUX, package=True))
        builder, _ = self._fake_builder(env_ok=False)
        with mock.patch.object(build_mod, "host_supports",
                               return_value=True), \
                mock.patch.object(system, "_create_builder",
                                  return_value=builder), \
                redirect_stdout(io.StringIO()), \
                self.assertRaises(common.BuildError):
            system.build(BuildParams(platform=Platform.WINDOWS))

    def test_build_rejects_unsupported_host(self):
        system = BuildSystem()
        with mock.patch.object(build_mod, "host_supports",
                               return_value=False), \
                mock.patch.object(common, "host_platform",
                                  return_value="windows"):
            with self.assertRaises(common.BuildError) as ctx:
                system.build(BuildParams(platform=Platform.LINUX, verify=True))
        self.assertIn("只能在 Linux 宿主", str(ctx.exception))
        with mock.patch.object(build_mod, "host_supports",
                               return_value=False), \
                mock.patch.object(common, "host_platform",
                                  return_value="linux"):
            with self.assertRaises(common.BuildError) as ctx:
                system.build(BuildParams(platform=Platform.WINDOWS, verify=True))
        self.assertIn("只能在 Windows 宿主", str(ctx.exception))
        with mock.patch.object(build_mod, "host_supports",
                               return_value=False), \
                mock.patch.object(common, "host_platform",
                                  return_value="macos"):
            with self.assertRaises(common.BuildError) as ctx:
                system.build(BuildParams(platform=Platform.ANDROID, verify=True))
        self.assertIn("只能在 Windows/Linux 宿主", str(ctx.exception))

    def test_run_cli_platform_injection_and_old_args(self):
        captured = []

        def fake_build(self, p):
            captured.append(p)
            return 0

        with mock.patch.object(BuildSystem, "build", fake_build):
            rc = run_cli(platform=Platform.WINDOWS,
                         argv=["-BuildType", "Debug", "-SkipDrivers", "--verify"])
        self.assertEqual(rc, 0)
        self.assertEqual(len(captured), 1)
        self.assertEqual(captured[0].platform, Platform.WINDOWS)
        self.assertEqual(captured[0].config, BuildConfig.DEBUG)
        self.assertTrue(captured[0].skip_drivers)
        self.assertTrue(captured[0].verify)

    def test_run_cli_error_mapping(self):
        class FakeUI:
            def __init__(self):
                self.done_calls = []

            def done(self, ok=True, text=""):
                self.done_calls.append((ok, text))

        err = io.StringIO()
        ui = FakeUI()
        with mock.patch.object(build_mod, "open_progress_ui",
                               return_value=ui), \
                mock.patch.object(BuildSystem, "build",
                                  side_effect=common.BuildError("boom")), \
                redirect_stderr(err):
            self.assertEqual(run_cli(platform=Platform.LINUX, argv=[]), 1)
        self.assertIn("boom", err.getvalue())
        self.assertEqual(ui.done_calls[-1][0], False)
        with mock.patch.object(build_mod, "open_progress_ui",
                               return_value=FakeUI()), \
                mock.patch.object(BuildSystem, "build",
                                  side_effect=SystemExit("bad")), \
                redirect_stderr(io.StringIO()):
            self.assertEqual(run_cli(platform=Platform.LINUX, argv=[]), 1)
        with mock.patch.object(build_mod, "open_progress_ui",
                               return_value=FakeUI()), \
                mock.patch.object(BuildSystem, "build",
                                  side_effect=KeyboardInterrupt), \
                redirect_stderr(io.StringIO()):
            self.assertEqual(run_cli(platform=Platform.LINUX, argv=[]), 130)

    def test_run_cli_progress_ui_default_and_disable(self):
        opened = []

        class FakeUI:
            def __init__(self):
                self.done_calls = []

            def done(self, ok=True, text=""):
                self.done_calls.append((ok, text))

        def fake_open(title, total=None):
            ui = FakeUI()
            opened.append((title, ui))
            return ui

        saved = os.environ.pop("AURADSP_NO_UI", None)
        try:
            with mock.patch.object(build_mod, "open_progress_ui",
                                   side_effect=fake_open), \
                    mock.patch.object(BuildSystem, "build", return_value=0):
                self.assertEqual(run_cli(platform=Platform.LINUX, argv=[]), 0)
            self.assertEqual(len(opened), 1)
            self.assertIn("linux", opened[0][0])
            self.assertEqual(opened[0][1].done_calls[-1][0], True)

            opened.clear()
            with mock.patch.object(build_mod, "open_progress_ui",
                                   side_effect=fake_open), \
                    mock.patch.object(BuildSystem, "build", return_value=0):
                self.assertEqual(run_cli(platform=Platform.LINUX,
                                         argv=["--verify"]), 0)
            self.assertEqual(opened, [], "--verify 只读不开窗")

            opened.clear()
            with mock.patch.object(build_mod, "open_progress_ui",
                                   side_effect=fake_open), \
                    mock.patch.object(BuildSystem, "build", return_value=0):
                self.assertEqual(run_cli(platform=Platform.LINUX,
                                         argv=["--no-progress-ui"]), 0)
            self.assertEqual(os.environ.get("AURADSP_NO_UI"), "1")
        finally:
            if saved is None:
                os.environ.pop("AURADSP_NO_UI", None)
            else:
                os.environ["AURADSP_NO_UI"] = saved

    def test_clean_and_verify_helpers(self):
        system = BuildSystem()
        builder, calls = self._fake_builder()
        with mock.patch.object(system, "_create_builder",
                               return_value=builder), \
                redirect_stdout(io.StringIO()):
            system.clean("linux", "debug")
            self.assertTrue(system.verify("windows"))
        self.assertEqual(calls, [
            ("clean", "Debug"),
            ("validate", Platform.WINDOWS),
        ])


class TestPackkitThinShells(unittest.TestCase):
    def test_linux_shell_preserves_patch_points(self):
        from packkit.linux import build as shell
        for name in ("ROOT", "PM_SDK_INSTALL", "PM_BRIDGE_SRC",
                     "PM_BRIDGE_BUILD", "PM_BRIDGE_SO", "_PM_SDK_CMAKE_OPTS",
                     "_SDK_STAMP", "_run", "_vendor_fingerprint",
                     "_write_sdk_stamp", "_sdk_rebuild_reason",
                     "_build_pm_sdk", "_build_projectm", "build_linux"):
            self.assertTrue(hasattr(shell, name), name)
        self.assertEqual(inspect.signature(shell.build_linux).parameters, {})

    def test_android_shell_preserves_patch_points_and_env(self):
        from packkit.android import build as shell
        for name in ("FLUTTER_TARGETS", "flutter_exe", "build_apks",
                     "build_hal", "HalUnavailable", "hal_prerequisites",
                     "build_ksu", "build_all"):
            self.assertTrue(hasattr(shell, name), name)
        env = {"PATH": "/fake"}
        calls = []
        with mock.patch.object(shell, "flutter_exe",
                               return_value="/fake/flutter"), \
                mock.patch.object(shell.subprocess, "run",
                                  side_effect=lambda cmd, **kw:
                                  (calls.append((cmd, kw)),
                                   SimpleNamespace(returncode=0))[1]), \
                redirect_stdout(io.StringIO()):
            shell.build_apks(env=env)
        self.assertEqual(len(calls), 3)
        self.assertTrue(all(kw["env"] is env for _cmd, kw in calls))
        with mock.patch.object(shell._impl, "build_hal",
                               return_value=Path("/fake/so")) as bh:
            shell.build_hal(env=env, config="Debug")
        self.assertIs(bh.call_args.kwargs["env"], env)
        self.assertEqual(bh.call_args.kwargs["config"], "Debug")

    def test_windows_build_staging_uses_build_layer(self):
        from packkit.windows import installer_build as ib
        args = SimpleNamespace(build_type="Release", skip_drivers=True)
        with mock.patch.object(ib, "os", SimpleNamespace(name="nt")), \
                mock.patch.object(
                    ib, "run_ps_file",
                    return_value=SimpleNamespace(returncode=0)) as rpf, \
                redirect_stdout(io.StringIO()):
            ib.build_staging(args)
        rpf.assert_called_once_with(
            ib.BUILD_WINDOWS_PS1,
            ["-BuildType", "Release", "-SkipDrivers", "-NoForce"],
            cwd=ib.ROOT, stream=True)

    def test_windows_build_staging_failure_and_platform_gate(self):
        from packkit.windows import installer_build as ib
        args = SimpleNamespace(build_type="Debug", skip_drivers=False)
        with mock.patch.object(ib, "os", SimpleNamespace(name="posix")), \
                self.assertRaises(SystemExit) as ctx:
            ib.build_staging(args)
        self.assertIn("只能在 Windows 上执行", str(ctx.exception))
        with mock.patch.object(ib, "os", SimpleNamespace(name="nt")), \
                mock.patch.object(
                    ib, "run_ps_file",
                    return_value=SimpleNamespace(returncode=9)), \
                redirect_stdout(io.StringIO()), \
                self.assertRaises(SystemExit) as ctx:
            ib.build_staging(args)
        self.assertIn("exit=9", str(ctx.exception))


class TestRv27W2Android(unittest.TestCase):
    """RV27 W2：C-06/E-01/E-02、C-09/E-08、E-06、E-07 回归。"""

    def test_find_android_sdk_unescapes_local_properties(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            sdk = root / "sdk dir"
            sdk.mkdir()
            lp = root / "app" / "auradsp_app" / "android"
            lp.mkdir(parents=True)
            escaped = str(sdk).replace("\\", "\\\\").replace(":", "\\:").replace(" ", "\\ ")
            (lp / "local.properties").write_text(
                f"sdk.dir={escaped}\n", encoding="utf-8")
            with mock.patch.object(android_build, "_toolchain_android_value",
                                   return_value=""):
                self.assertEqual(
                    android_build.find_android_sdk({}, root), sdk)

    def _aidl_fixture(self, root: Path):
        for _ver, dirs in android_build.AIDL_GEN_GROUPS:
            for rel in dirs:
                d = root / "core" / "android" / "platform-src" / rel
                d.mkdir(parents=True, exist_ok=True)
                (d / "Sample.aidl").write_text("package x;\n",
                                               encoding="utf-8")

    def test_aidl_gen_stamp_gates_readiness(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self._aidl_fixture(root)
            # 无印章的旧生成物（任意 .cpp）不再判就绪
            gen = root / "core" / "android" / "aidl-gen" / "gen-src"
            gen.mkdir(parents=True)
            (gen / "stub.cpp").write_text("// old\n", encoding="utf-8")
            self.assertFalse(android_build._aidl_gen_ready(root))

            def fake_run(cmd, **kwargs):
                out = Path(cmd[cmd.index("-o") + 1])
                hdr = Path(cmd[cmd.index("-h") + 1])
                (out / "gen.cpp").write_text("// gen\n", encoding="utf-8")
                (hdr / "gen.h").write_text("// gen\n", encoding="utf-8")
                return SimpleNamespace(returncode=0)

            android_build.generate_aidl_gen(
                root=root, aidl_exe="/sdk/build-tools/35.0.0/aidl",
                env={}, log_fn=lambda m: None, runner=fake_run)
            self.assertTrue(android_build._aidl_gen_ready(root))
            stamp = json.loads((root / "core" / "android" / "aidl-gen"
                                / ".stamp.json").read_text(encoding="utf-8"))
            self.assertIn("35.0.0", stamp["aidl"])
            # platform-src 变更后印章失效
            src = next((root / "core" / "android" / "platform-src")
                       .rglob("Sample.aidl"))
            src.write_text("package y;\n", encoding="utf-8")
            self.assertFalse(android_build._aidl_gen_ready(root))

    def test_aidl_gen_failure_preserves_previous(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            self._aidl_fixture(root)

            def ok_run(cmd, **kwargs):
                out = Path(cmd[cmd.index("-o") + 1])
                hdr = Path(cmd[cmd.index("-h") + 1])
                (out / "gen.cpp").write_text("// v1\n", encoding="utf-8")
                (hdr / "gen.h").write_text("// v1\n", encoding="utf-8")
                return SimpleNamespace(returncode=0)

            android_build.generate_aidl_gen(
                root=root, aidl_exe="/sdk/aidl", env={},
                log_fn=lambda m: None, runner=ok_run)
            with self.assertRaises(Exception):
                android_build.generate_aidl_gen(
                    root=root, aidl_exe="/sdk/aidl", env={},
                    log_fn=lambda m: None,
                    die_fn=lambda m: common.BuildError(m),
                    runner=lambda *a, **kw: SimpleNamespace(returncode=3))
            kept = (root / "core" / "android" / "aidl-gen" / "gen-src"
                    / "gen.cpp")
            self.assertEqual(kept.read_text(encoding="utf-8"), "// v1\n")
            self.assertTrue(android_build._aidl_gen_ready(root))
            leftovers = [p.name for p in (root / "core" / "android").iterdir()
                         if ".tmp" in p.name or ".old" in p.name]
            self.assertEqual(leftovers, [])

    def test_rename_dir_retries_transient_windows_permission(self):
        class _TransientPermissionError(PermissionError):
            winerror = 5

        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            src = root / "src"
            dst = root / "dst"
            src.mkdir()
            real_rename = Path.rename
            calls = {"n": 0}

            def flaky_rename(self_path, target):
                if self_path == src and target == dst and calls["n"] == 0:
                    calls["n"] += 1
                    raise _TransientPermissionError(13, "Access is denied")
                return real_rename(self_path, target)

            with mock.patch.object(Path, "rename", flaky_rename), \
                    mock.patch.object(android_build.time, "sleep"):
                android_build._rename_dir(src, dst)
            self.assertTrue(dst.is_dir())
            self.assertEqual(calls["n"], 1)

    def test_ksu_freshness_covers_engine_and_platform_src(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location(
            "ksu_build_module_rv27",
            ROOT / "core" / "android" / "ksu_module" / "build_module.py")
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            so = base / "libauradsp_effect.so"
            so.write_bytes(b"so")
            old = so.stat().st_mtime - 100
            os.utime(so, (old, old))
            for rel in ("engine/core.cpp", "platform-src/x.aidl",
                        "stubs/y.h", "aidl-gen/gen-src/z.cpp"):
                f = base / rel
                f.parent.mkdir(parents=True, exist_ok=True)
                f.write_text("x", encoding="utf-8")
                with mock.patch.object(mod, "ANDROID_DIR", str(base)):
                    self.assertIsNotNone(mod.check_freshness(str(so)), rel)
                f.unlink()
            with mock.patch.object(mod, "ANDROID_DIR", str(base)):
                self.assertIsNone(mod.check_freshness(str(so)))

    def test_watch_dex_tool_versions_declared(self):
        text = watch_dex.tool_versions(
            "/sdk/platforms/android-35/android.jar",
            "/sdk/build-tools/35.0.0/d8", "/usr/bin/javac")
        self.assertIn("android-35", text)
        self.assertIn("35.0.0", text)
        self.assertIn("javac", text)


if __name__ == "__main__":
    sys.exit(0 if unittest.main(exit=False).result.wasSuccessful() else 1)
