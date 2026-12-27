#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""两条路径门禁的回归测试（doc_path_scan / hardcoded_path_scan）。

钉住的行为
----------
Gate A（文档内脚本路径存在性）：
  · 行内代码 / 围栏代码块 / 正文散文里的仓内脚本路径必须能定位；
  · 豁免表命中不判红；占位符 / 裸文件名 / 机器绝对路径 / pub 包名不判红；
  · 前缀、后缀（仓内简称）匹配都算存在；
  · **反向验证**：豁免表一旦被摘掉，同一文本必须重新判红（否则门禁形同虚设）。

Gate B（全仓禁写死工具链/仓库绝对路径）：
  · R1：配置派生标记（前缀）与静态标记表（子串）都判红；
  · R2a：仓库根开头判红；R2b：路径后缀落在已入库目录树上判红；
  · 相对路径 / URL / 平台约定目录（Program Files 下的插件目录）不判红；
  · **反向验证**：规则被削弱后对应样本必须不再被咬住（说明断言有牙）。

注：本文件含**故意的反例绝对路径**，因此被 Gate B 自身显式排除
（tools/gates/hardcoded_path_scan.py 的 EXCLUDE_EXACT）。

python3 tools/tests/test_path_gates.py
"""
import importlib.util
import pathlib
import sys
import unittest

BIN = pathlib.Path(__file__).resolve().parents[1] / "gates"


def load(name):
    spec = importlib.util.spec_from_file_location(name, BIN / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


dp = load("doc_path_scan")
hc = load("hardcoded_path_scan")
dl = load("check_doc_links")

BT = chr(96)

REPO = dp.Repo([
    "tools/run.py",
    "tools/gates/check_doc_links.py",
    "tools/tests/test_toolchain.py",
    "tools/themes/resource_pipeline/clean_and_organize.py",
    "app/auradsp_app/test/preset_defaults_contract_test.dart",
    "engine/dsp/dsp_mc_reverb.cpp",
    "docs/00-总览/项目架构与开发规范.md",
    "docs/10-架构/产品架构总览.md",
], root="D:/fake/repo")


class DocPathScan(unittest.TestCase):
    def _viol(self, text, doc="AGENT.md"):
        return dp.analyze_text(text, doc, REPO)

    def test_existing_path_ok(self):
        self.assertEqual(
            self._viol("命令 " + BT + "python tools/run.py gate all" + BT), [])

    def test_missing_script_flagged(self):
        v = self._viol("脚本 " + BT + "tools/gates/does_not_exist.py" + BT)
        self.assertEqual(len(v), 1)

    def test_missing_dir_under_tools_flagged(self):
        v = self._viol("走 " + BT + "tools/resource_pipeline/" + BT)
        self.assertEqual(len(v), 1)

    def test_placeholder_not_flagged(self):
        self.assertEqual(
            self._viol("模板 " + BT + "engine/dsp/dsp_xxx.cpp" + BT), [])

    def test_exemption_not_flagged(self):
        self.assertEqual(self._viol("旧目录 " + BT + "tools/bin/" + BT), [])
        self.assertEqual(
            self._viol("已删 " + BT + "tools/probe/prefix_toggle.py" + BT), [])

    def test_line_ref_stripped(self):
        self.assertEqual(
            self._viol("见 " + BT + "engine/dsp/dsp_mc_reverb.cpp:110-112" + BT),
            [])

    def test_bare_filename_not_flagged(self):
        self.assertEqual(self._viol("见 " + BT + "dsp_mc_reverb.cpp" + BT), [])

    def test_machine_absolute_path_not_flagged(self):
        self.assertEqual(self._viol("见 C:\\some\\where\\x.py"), [])

    def test_pub_package_not_flagged(self):
        self.assertEqual(
            self._viol("import 'package:flutter/material.dart'"), [])

    def test_suffix_alias_resolves(self):
        self.assertEqual(
            self._viol("简称 " + BT
                       + "test/preset_defaults_contract_test.dart" + BT), [])

    def test_prefix_alias_resolves(self):
        self.assertEqual(
            self._viol("前缀 " + BT + "tools/tests/test_" + BT), [])

    def test_prose_reference_flagged(self):
        # 正文散文（不在行内代码里）也要查——MEMORY.md 的真相源路径就是这么漂的
        v = self._viol("产品真相源：docs/产品架构总览.md")
        self.assertEqual(len(v), 1)

    def test_generated_dir_not_flagged(self):
        self.assertEqual(self._viol("产物落 " + BT + "tools/logs/" + BT), [])

    def test_mutation_exemption_removed_would_go_red(self):
        """反向验证：豁免表若被删，同一文本必须重新判红。"""
        text = "旧目录 " + BT + "tools/bin/" + BT
        saved = dict(dp.EXEMPTIONS)
        try:
            dp.EXEMPTIONS.clear()
            self.assertEqual(len(self._viol(text)), 1,
                             "豁免表删掉后必须判红（否则门禁会被悄悄放宽）")
        finally:
            dp.EXEMPTIONS.clear()
            dp.EXEMPTIONS.update(saved)


    # RV22-TLS-06/07/08
    def test_anchor_link_and_key_value_flagged(self):
        self.assertEqual(len(self._viol("[x](docs/missing.md#anchor)")), 1)
        self.assertEqual(
            len(self._viol(BT + "--config=tools/gates/missing.py" + BT)), 1)
        self.assertEqual(len(self._viol(BT + "FOO=tools/run.py" + BT)), 0)

    def test_exempt_hits_counted_per_prefix(self):
        """RV22-TLS-10：整前缀豁免命中须可计数点名（同行重复只计一次）。"""
        hits = {}
        text = ("旧 " + BT + "tools/bin/anything.py" + BT + " 与 "
                + BT + "tools/logs/x.py" + BT + "\n"
                "再提 " + BT + "tools/bin/other.py" + BT)
        self.assertEqual(dp.analyze_text(text, "AGENT.md", REPO, hits), [])
        self.assertEqual(hits, {"tools/bin/": 2, "tools/logs/": 1})

    def test_unknown_top_and_truncated_and_case_flagged(self):
        self.assertEqual(len(self._viol(BT + "scripts/missing.py" + BT)), 1)
        self.assertEqual(len(self._viol(BT + "tools/run.p" + BT)), 1)
        self.assertEqual(len(self._viol(BT + "tools/RUN.py" + BT)), 1)
        self.assertEqual(
            len(self._viol(BT + ".github/workflows/missing.yml" + BT)), 1)


class CheckDocLinks(unittest.TestCase):
    def test_inline_code_examples_ignored(self):
        """行内代码里的 markdown 反例不是真链接（review 文档常见）。"""
        text = ("反例 " + BT + "[x](docs/missing.md#anchor)" + BT
                + " 与 " + BT * 2 + " " + BT + "docs/missing.md#anchor" + BT
                + " " + BT * 2 + "\n见 [ok](docs/ok.md)")
        stripped = dl.strip_code_fences(text)
        self.assertNotIn("missing.md", stripped)
        self.assertIn("[ok](docs/ok.md)", stripped)

    def test_historical_doc_classification(self):
        """RV27-F-02：dated/归档文档判历史，活文档不判。"""
        for rel in (
            "docs/30-审查/code_review_2026_12_05.md",
            "docs/30-审查/引擎层全面审查与架构评估报告-2026-11-28.md",
            "docs/30-审查/review-2026-12-27/C-tools-installer.md",
            "docs/10-架构/Android开发路线方案-2026-12-02.md",
            "docs/90-归档/00-总览/全平台发行业务的深度调研与方案设计.md",
        ):
            self.assertTrue(dl.is_historical_doc(rel), rel)
        for rel in (
            "docs/README.md",
            "README.md",
            "AGENT.md",
            "docs/00-总览/项目架构与开发规范.md",
            "docs/30-审查/无日期的审查记录.md",
            "engine/AGENT.md",
        ):
            self.assertFalse(dl.is_historical_doc(rel), rel)

    def _scan_tree(self, files):
        """在临时仓里造 docs 树，跑 scan 并返回 (checked, live, hist)。"""
        import os
        import tempfile
        td = tempfile.TemporaryDirectory()
        self.addCleanup(td.cleanup)
        root = pathlib.Path(td.name)
        for rel, text in files.items():
            p = root / rel
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text, encoding="utf-8")
        paths = [str(root / rel) for rel in files if rel.endswith(".md")]
        return dl.scan_markdown(paths, str(root))

    def test_live_missing_still_red_historical_classified(self):
        """RV27-F-02：活文档 missing 判红类；dated 内 file:/// 与
        未跟踪 source/ 链接单列历史类，不判红。"""
        checked, live, hist = self._scan_tree({
            "docs/README.md": "[ok](ok.md) [bad](gone.md) "
                              "[abs](file:///d:/temp_desktop/x.md)\n",
            "docs/ok.md": "ok\n",
            "docs/30-审查/report-2026-12-05.md":
                "[abs](file:///d:/temp_desktop/Proj/JamesDSP/a.md) "
                "[src](../../source/RootlessJamesDSP/A.kt)\n",
            "docs/90-归档/old.md": "[dist](../../../dist)\n",
        })
        self.assertEqual(checked, 6)
        self.assertEqual({src for src, _raw, _dst in live},
                         {"docs/README.md"})
        self.assertEqual(len(live), 2)  # 相对断链 + 活文档 file:///
        self.assertEqual(len(hist), 3)  # dated file:/// + source/ + 归档 dist
        self.assertEqual({src for src, _raw, _dst in hist},
                         {"docs/30-审查/report-2026-12-05.md",
                          "docs/90-归档/old.md"})

    def test_main_exit_codes_clean_clone_vs_strict(self):
        """RV27-F-02：只有历史 missing 时干净克隆口径 rc=0；
        --strict 时历史 missing 也判红；活文档 missing 恒判红。"""
        import tempfile
        with tempfile.TemporaryDirectory() as td:
            root = pathlib.Path(td)
            (root / "docs" / "30-审查").mkdir(parents=True)
            (root / "docs" / "README.md").write_text(
                "[ok](ok.md)\n", encoding="utf-8")
            (root / "docs" / "ok.md").write_text("ok\n", encoding="utf-8")
            (root / "docs" / "30-审查" / "report-2026-12-05.md").write_text(
                "[abs](file:///d:/temp_desktop/a.md)\n", encoding="utf-8")
            saved = (dl.ROOT, dl.DOCS, dl.EXTRA)
            dl.ROOT = str(root)
            dl.DOCS = str(root / "docs")
            dl.EXTRA = []
            try:
                self.assertEqual(dl.main([]), 0)
                self.assertEqual(dl.main(["--strict"]), 1)
                (root / "docs" / "README.md").write_text(
                    "[bad](gone.md)\n", encoding="utf-8")
                self.assertEqual(dl.main([]), 1)
            finally:
                dl.ROOT, dl.DOCS, dl.EXTRA = saved


class HardcodedPathScan(unittest.TestCase):
    def setUp(self):
        self.ctx = hc.Ctx(
            tracked=["core/desktop/windows/x.cpp", "tools/run.py",
                     "app/auradsp_app/lib/main.dart"],
            markers=[r"C:\FreeRulesPrograms\BasicToolkits",
                     r"C:\Program Files (x86)\Windows Kits\10"],
            root=r"D:\some\repo")

    def _rules(self, text):
        return [h["rule"] for h in hc.analyze_line(text, self.ctx)]

    def test_config_marker_prefix(self):
        self.assertEqual(
            self._rules(r'x = r"C:\FreeRulesPrograms\BasicToolkits\msys64\bin\gcc.exe"'),
            ["R1-config"])

    def test_config_marker_path_with_parens(self):
        self.assertEqual(
            self._rules(r'x = "C:\Program Files (x86)\Windows Kits\10\bin\a.exe"'),
            ["R1-config"])

    def test_doubled_backslash_source_form_flagged(self):
        """源码里的 "C:\\Program Files\\…"（非 raw 字符串）同样必须判红。

        文本上是两个反斜杠，不做折叠就会从标记匹配里溜过去。
        """
        self.assertEqual(
            self._rules(r'x = "C:\\Program Files\\Python\\Python312\\python.exe"'),
            ["R1-static"])

    def test_static_marker_substring(self):
        self.assertEqual(
            self._rules(r'x = "D:/myPrograms/AndroidDevelop/Android-SDK/ndk/30.0"'),
            ["R1-static"])

    def test_repo_root_flagged(self):
        self.assertEqual(self._rules(r'cd /d D:\some\repo\core\desktop'), ["R2a"])

    def test_in_tree_suffix_flagged(self):
        self.assertEqual(
            self._rules(r'lib = r"D:\other\machine\core\desktop\windows\out\a.dll"'),
            ["R2b"])

    def test_relative_path_ok(self):
        self.assertEqual(
            self._rules(r'p = "../../core/desktop/windows/x.cpp"'), [])

    def test_url_ok(self):
        self.assertEqual(
            self._rules(r'url = "https://example.com/core/desktop/x.cpp"'), [])

    def test_platform_convention_ok(self):
        self.assertEqual(
            self._rules(r'p = r"C:\Program Files\Common Files\VST3\X.vst3"'), [])

    def test_posix_repo_style_is_not_machine_path(self):
        self.assertEqual(self._rules(r'p = "/core/desktop/windows/x.cpp"'), [])

    def test_posix_machine_path_outside_tree_ok(self):
        self.assertEqual(self._rules(r'p = "/usr/include/foo.h"'), [])

    # RV22-TLS-01/03/04
    def test_shallow_and_generic_toolchain_flagged(self):
        self.assertEqual(
            self._rules(r'p = r"D:\other\repo\tools\run.py"'), ["R2b"])
        self.assertEqual(
            self._rules(r'p = "/home/alice/repo/tools/run.py"'), ["R2b"])
        self.assertEqual(
            self._rules(r'p = r"C:\Users\alice\flutter\bin\flutter.bat"'),
            ["R1-static"])
        self.assertEqual(
            self._rules(r'p = "file:///C:/FreeRulesPrograms/x.exe"'),
            ["R1-static"])
        self.assertEqual(
            self._rules(r'p = "~/flutter/bin/flutter"'), ["R1-static"])
        self.assertEqual(
            self._rules(r'p = "C:" + r"\FreeRulesPrograms\x.exe"'),
            ["R1-static"])

    def test_config_marker_segment_boundary(self):
        """RV22-TLS-05：标记 C:\\sdk 不得误报 C:\\sdkfoo。"""
        ctx = hc.Ctx(tracked=["tools/run.py"], markers=[r"C:\sdk"],
                     root=r"D:\some\repo")
        self.assertEqual(
            [h["rule"] for h in hc.analyze_line(r'x = r"C:\sdkfoo\bar.exe"', ctx)],
            [])
        self.assertEqual(
            [h["rule"] for h in hc.analyze_line(r'x = r"C:\sdk\bar.exe"', ctx)],
            ["R1-config"])

    def test_config_markers_broken_config_raises(self):
        """RV22-TLS-05：toolchain 配置损坏不得静默降级为空标记表。"""
        class Broken:
            @staticmethod
            def load():
                raise ValueError("bad json")
        with self.assertRaises(ValueError):
            hc.config_markers(Broken)

    def test_mutation_static_marker_shrunk_loses_detection(self):
        """反向验证：静态标记表若摘掉命中该样本的标记，样本必须不再被判红。

        样本里同时含 myPrograms / AndroidDevelop / Android-SDK 三个标记，
        必须**全部**摘掉才说明 R1 确实靠这张表在咬。
        """
        text = r'x = "D:/myPrograms/AndroidDevelop/Android-SDK/ndk/30.0"'
        drop = ("myPrograms", "AndroidDevelop", "Android-SDK")
        saved = hc.STATIC_MARKERS
        try:
            hc.STATIC_MARKERS = tuple(m for m in saved if m not in drop)
            self.assertEqual(self._rules(text), [],
                             "标记表摘掉后不应再判红（说明断言有牙）")
        finally:
            hc.STATIC_MARKERS = saved


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
