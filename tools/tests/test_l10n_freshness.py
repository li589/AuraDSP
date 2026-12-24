# -*- coding: utf-8 -*-
"""test_l10n_freshness — l10n 生成物新鲜度门禁（C14 / L-10，2026-12-20）。

check() 在隔离临时工程里重生 l10n 并与入库 gen 比对。这里用替身 runner 顶替
`flutter gen-l10n`（读隔离工程里的 arb 副本写出可预测的 .dart），钉住：
  - 一致 → ok；文案漂移 / arb 多了键 / gen 多文件 / gen 缺文件 → stale（带文件名与行号）
  - 重生失败 / 超时 / flutter 缺失 / 工程缺件 / 没产出 → error（不得冒充 ok，也不混同为 stale）
  - CRLF 检出与 LF 产物等价（autocrlf 不误报）
  - 工作区零写入；隔离工程拿到的是 pubspec.yaml / l10n.yaml / arb 的副本
  - Dart 门禁 main() 的接线：stale → 1 且不跑测试；error → 2；ok 才继续；可显式跳过
"""
import contextlib
import glob
import importlib.util
import io
import json
import os
import pathlib
import shutil
import subprocess
import tempfile
import types
import unittest
from unittest import mock

GATES = pathlib.Path(__file__).resolve().parents[1] / "gates"


def load(name):
    spec = importlib.util.spec_from_file_location(name, GATES / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


LF = load("l10n_freshness")

ARBS = {
    "app_zh.arb": {"@@locale": "zh", "appName": "AuraDSP", "navHome": "主页"},
    "app_en.arb": {"@@locale": "en", "appName": "AuraDSP", "navHome": "Home"},
}


def gen_text(lang):
    """替身生成器的「产物」：由 arb 内容决定——arb 变了产物就变。

    行序：1 注释 / 2 appName / 3 navHome / 4（文件尾空行）。
    """
    arb = ARBS["app_%s.arb" % lang]
    return "// generated for %s\nString get appName => '%s';\nString get navHome => '%s';\n" % (
        lang, arb["appName"], arb["navHome"])


def fake_run(log, rc=0, error=None, seen=None):
    """替身 `flutter gen-l10n`：在 cwd（隔离工程）里按 arb 副本写出 gen。"""
    def run(cmd, cwd, **kwargs):
        log.append((list(cmd), cwd, kwargs))
        if error is not None:
            raise error
        l10n = os.path.join(cwd, "lib", "l10n")
        if seen is not None:
            seen["files"] = sorted(
                os.path.relpath(os.path.join(dp, n), cwd).replace("\\", "/")
                for dp, _d, names in os.walk(cwd) for n in names)
        gen = os.path.join(l10n, "gen")
        os.makedirs(gen, exist_ok=True)
        for arb_path in sorted(glob.glob(os.path.join(l10n, "app_*.arb"))):
            with open(arb_path, encoding="utf-8") as fh:
                arb = json.load(fh)
            lang = os.path.basename(arb_path)[4:-4]
            with open(os.path.join(gen, "app_localizations_%s.dart" % lang),
                      "w", encoding="utf-8", newline="\n") as fh:
                fh.write("// generated for %s\n" % lang + "".join(
                    "String get %s => '%s';\n" % (k, arb[k])
                    for k in sorted(arb) if not k.startswith("@")))
        return types.SimpleNamespace(returncode=rc, stdout="", stderr="boom" if rc else "")
    return run


class Check(unittest.TestCase):
    def setUp(self):
        self.td = tempfile.TemporaryDirectory(prefix="aura_l10n_fresh_")
        self.addCleanup(self.td.cleanup)
        self.app = pathlib.Path(self.td.name)
        l10n = self.app / "lib" / "l10n"
        (l10n / "gen").mkdir(parents=True)
        (self.app / "pubspec.yaml").write_text("name: x\n", encoding="utf-8")
        (self.app / "l10n.yaml").write_text(
            "arb-dir: lib/l10n\ntemplate-arb-file: app_zh.arb\n"
            "output-dir: lib/l10n/gen\n", encoding="utf-8")
        for name, data in ARBS.items():
            (l10n / name).write_text(json.dumps(data), encoding="utf-8")
        for lang in ("zh", "en"):
            self.write_gen(lang)

    def write_gen(self, lang, text=None):
        (self.app / "lib" / "l10n" / "gen" / ("app_localizations_%s.dart" % lang)
         ).write_bytes(((text if text is not None else gen_text(lang))).encode("utf-8"))

    def snapshot(self):
        return {p.relative_to(self.app).as_posix(): p.read_bytes()
                for p in self.app.rglob("*") if p.is_file()}

    def check(self, run):
        return LF.check(str(self.app), "/fake/flutter", run=run)

    def test_fresh_is_ok_and_runs_in_isolated_copy(self):
        log, before = [], self.snapshot()
        status, lines = self.check(fake_run(log))
        self.assertEqual(status, "ok", lines)
        self.assertIn("PASS", lines[0])
        self.assertIn("2 个生成文件", lines[0])
        self.assertEqual(self.snapshot(), before, "工作区不得被写入")
        cmd, cwd, _kwargs = log[0]
        self.assertEqual(cmd, ["/fake/flutter", "gen-l10n"])
        self.assertNotEqual(os.path.normpath(cwd), os.path.normpath(str(self.app)),
                            "重生必须发生在隔离工程里")
        self.assertFalse(os.path.exists(cwd), "临时工程用完即删")

    def test_isolated_project_gets_only_the_inputs(self):
        seen = {}
        status, _ = self.check(fake_run([], seen=seen))
        self.assertEqual(status, "ok")
        self.assertEqual(seen["files"], [
            "l10n.yaml", "lib/l10n/app_en.arb", "lib/l10n/app_zh.arb", "pubspec.yaml"])

    def test_stale_text_reports_file_and_line(self):
        self.write_gen("en", gen_text("en").replace("'Home'", "'House'"))
        status, lines = self.check(fake_run([]))
        self.assertEqual(status, "stale")
        joined = "\n".join(lines)
        self.assertIn("app_localizations_en.dart：与 arb 重生结果不一致（首个差异在第 3 行）", joined)
        self.assertNotIn("app_localizations_zh.dart", joined, "一致的文件不得被点名")
        self.assertIn("flutter gen-l10n", joined, "要给出处置办法")

    def test_line_number_follows_the_drift(self):
        self.write_gen("en", "// drifted\n" + gen_text("en").split("\n", 1)[1])
        _, lines = self.check(fake_run([]))
        self.assertIn("第 1 行", "\n".join(lines))
        self.write_gen("en", gen_text("en") + "// leftover line\n")
        _, lines = self.check(fake_run([]))
        self.assertIn("第 4 行", "\n".join(lines))

    def test_arb_key_added_without_regen_is_stale(self):
        arb = dict(ARBS["app_en.arb"], navSettings="Settings")
        (self.app / "lib" / "l10n" / "app_en.arb").write_text(
            json.dumps(arb), encoding="utf-8")
        status, lines = self.check(fake_run([]))
        self.assertEqual(status, "stale")
        self.assertIn("app_localizations_en.dart", "\n".join(lines))

    def test_extra_and_missing_gen_files_are_stale(self):
        (self.app / "lib" / "l10n" / "gen" / "app_localizations_ja.dart").write_text(
            "// leftover\n", encoding="utf-8")
        (self.app / "lib" / "l10n" / "gen" / "app_localizations_zh.dart").unlink()
        status, lines = self.check(fake_run([]))
        self.assertEqual(status, "stale")
        joined = "\n".join(lines)
        self.assertIn("app_localizations_ja.dart：入库产物多余", joined)
        self.assertIn("app_localizations_zh.dart：入库产物缺失", joined)

    def test_crlf_checkout_equals_lf_output(self):
        p = self.app / "lib" / "l10n" / "gen" / "app_localizations_en.dart"
        p.write_bytes(p.read_bytes().replace(b"\n", b"\r\n"))
        status, lines = self.check(fake_run([]))
        self.assertEqual(status, "ok", lines)

    def test_generator_failure_is_error_not_stale(self):
        status, lines = self.check(fake_run([], rc=1))
        self.assertEqual(status, "error")
        self.assertIn("flutter gen-l10n 失败 rc=1", lines[0])
        self.assertIn("boom", "\n".join(lines), "要带上生成器的输出尾部")

    def test_timeout_and_launch_failure_are_error(self):
        for exc in (subprocess.TimeoutExpired(["flutter"], 300), OSError("nope")):
            status, lines = self.check(fake_run([], error=exc))
            self.assertEqual(status, "error", exc)
            self.assertIn("无法运行", lines[0])

    def test_missing_inputs_are_error_without_running_flutter(self):
        log = []
        (self.app / "l10n.yaml").unlink()
        status, lines = self.check(fake_run(log))
        self.assertEqual(status, "error")
        self.assertIn("l10n.yaml", lines[0])
        self.assertEqual(log, [], "缺件时不得去跑 flutter")

    def test_no_flutter_is_error(self):
        status, lines = LF.check(str(self.app), "", run=fake_run([]))
        self.assertEqual(status, "error")
        self.assertIn("没有 flutter", lines[0])

    def test_unexpected_exception_is_error_not_traceback(self):
        """RV22-TLS-13：copy2 等非 runner 异常兜底 ERROR 带原因。"""
        with mock.patch.object(LF.shutil, "copy2",
                               side_effect=OSError("disk gone")):
            status, lines = self.check(fake_run([]))
        self.assertEqual(status, "error")
        self.assertIn("校验本身异常", lines[0])
        self.assertIn("disk gone", lines[0])

    def test_output_dir_from_yaml_is_honoured(self):
        """RV22-TLS-13：output-dir 改址后按新址比对，不按写死 gen 误报。"""
        (self.app / "l10n.yaml").write_text(
            "arb-dir: lib/l10n\ntemplate-arb-file: app_zh.arb\n"
            "output-dir: lib/gen_out\n", encoding="utf-8")
        out = self.app / "lib" / "gen_out"
        out.mkdir()
        for lang in ("zh", "en"):
            (out / ("app_localizations_%s.dart" % lang)).write_text(
                gen_text(lang), encoding="utf-8")

        def run(cmd, cwd, **kwargs):
            gen = os.path.join(cwd, "lib", "gen_out")
            os.makedirs(gen, exist_ok=True)
            for lang in ("zh", "en"):
                with open(os.path.join(
                        gen, "app_localizations_%s.dart" % lang),
                        "w", encoding="utf-8", newline="\n") as fh:
                    fh.write(gen_text(lang))
            return types.SimpleNamespace(returncode=0, stdout="", stderr="")

        status, lines = self.check(run)
        self.assertEqual(status, "ok", lines)

    def test_absolute_output_dir_is_error_with_reason(self):
        (self.app / "l10n.yaml").write_text(
            "arb-dir: lib/l10n\noutput-dir: /tmp/elsewhere\n",
            encoding="utf-8")
        status, lines = self.check(fake_run([]))
        self.assertEqual(status, "error")
        self.assertIn("output-dir", lines[0])

    def test_generator_producing_nothing_is_error(self):
        def run(cmd, cwd, **kwargs):
            return types.SimpleNamespace(returncode=0, stdout="", stderr="")

        status, lines = self.check(run)
        self.assertEqual(status, "error")
        self.assertIn("没有产出", lines[0])


class FirstDiffLine(unittest.TestCase):
    def test_line_numbers(self):
        f = LF._first_diff_line
        self.assertEqual(f(b"a\nb\nc\n", b"a\nB\nc\n"), 2)
        self.assertEqual(f(b"", b"x"), 1)
        self.assertEqual(f(b"a\nb\n", b"a\nb\nc\n"), 3)
        # 完全相同的输入不会走到这里；此时返回「长度 + 1」，不越界也不报 0。
        self.assertEqual(f(b"a\nb\n", b"a\nb\n"), 4)


class DartGateWiring(unittest.TestCase):
    """run_dart_tests.main()：新鲜度结果如何转成退出码。"""

    def setUp(self):
        self.gate = load("run_dart_tests")

    def run_main(self, status, extra_args=()):
        calls, ran = [], []
        out = io.StringIO()

        def fake_check():
            calls.append(1)
            return status, ["[L10N-FRESH] %s-line" % status]

        def fake_run_one(rel, *_a, **_k):
            ran.append(rel)
            return 0, 0.1, "ok"

        argv = ["run_dart_tests.py", "--filter", "l10n_arb_consistency", *extra_args]
        with mock.patch.object(self.gate, "_check_l10n_freshness", fake_check), \
                mock.patch.object(self.gate, "run_one", fake_run_one), \
                mock.patch.object(self.gate, "FLUTTER", "/fake/flutter"), \
                mock.patch.object(self.gate.sys, "argv", argv), \
                contextlib.redirect_stdout(out):
            rc = self.gate.main()
        return rc, calls, ran, out.getvalue()

    def test_stale_fails_before_any_test_runs(self):
        rc, calls, ran, out = self.run_main("stale")
        self.assertEqual((rc, calls, ran), (1, [1], []))
        self.assertIn("stale-line", out)
        self.assertNotIn("ALL DART TESTS PASSED", out)

    def test_error_is_unverified_exit_2(self):
        rc, _calls, ran, out = self.run_main("error")
        self.assertEqual((rc, ran), (2, []))
        self.assertIn("未被验证", out)
        self.assertNotIn("ALL DART TESTS PASSED", out)

    def test_ok_then_tests_run(self):
        rc, _calls, ran, out = self.run_main("ok")
        self.assertEqual(rc, 0)
        self.assertEqual(ran, ["test/l10n_arb_consistency_test.dart"])
        self.assertIn("ALL DART TESTS PASSED", out)

    def test_opt_out_prints_skip_and_runs_tests(self):
        rc, calls, ran, out = self.run_main("stale", ("--no-l10n-fresh",))
        self.assertEqual((rc, calls), (0, []))
        self.assertEqual(len(ran), 1)
        self.assertIn("SKIP", out)
        self.assertIn("未验证", out)

    def test_module_load_exception_is_error(self):
        """RV22-TLS-13：exec_module 异常兜底 error，不 traceback。"""
        with mock.patch("importlib.util.spec_from_file_location",
                        side_effect=ValueError("boom")):
            status, lines = self.gate._check_l10n_freshness()
        self.assertEqual(status, "error")
        self.assertIn("boom", lines[0])

    def test_missing_module_is_error(self):
        with mock.patch.object(os.path, "isfile", return_value=False):
            status, lines = self.gate._check_l10n_freshness()
        self.assertEqual(status, "error")
        self.assertIn("不在位", lines[0])


class Cli(unittest.TestCase):
    def test_main_maps_status_to_exit_code(self):
        tmp = tempfile.mkdtemp(prefix="aura_l10n_cli_")
        self.addCleanup(shutil.rmtree, tmp, True)
        for status, want in (("ok", 0), ("stale", 1), ("error", 2)):
            with mock.patch.object(LF, "check", return_value=(status, ["x"])), \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(LF.main(["--app-dir", tmp, "--flutter", "/f"]), want)


if __name__ == "__main__":
    unittest.main()
