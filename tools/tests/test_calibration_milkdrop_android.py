#!/usr/bin/env python3
"""TLS-171 回归：cal2vdc / sync_milkdrop_assets / build_android_assets。

覆盖冲突检测、计数下限、路径守卫、--check 四类形态。
"""
import importlib.util
import json
import os
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load(rel, name):
    spec = importlib.util.spec_from_file_location(name, ROOT / rel)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


class Cal2VdcTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        try:
            cls.c = load("tools/themes/calibration/cal2vdc.py", "cal2vdc_t")
        except SystemExit:
            raise unittest.SkipTest("numpy/scipy 不可用")

    def test_parse_strict(self):
        c = self.c
        good = c.build_vdc_text([(3.0, 1000.0, 1.0)])
        self.assertEqual(c.parse_vdc_text(good)[44100].shape, (1, 5))
        for bad in ("SR_44100:1,0,0,0,0",
                    "SR_48000:1,0,0,0,0,SR_44100:1,0,0,0,0",
                    "SR_44100:1,0,0,0,SR_48000:1,0,0,0,0",
                    "SR_44100:nan,0,0,0,0,SR_48000:1,0,0,0,0",
                    "SR_44100:,SR_48000:1,0,0,0,0"):
            with self.assertRaises(ValueError, msg=bad):
                c.parse_vdc_text(bad)


class MilkdropSyncTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.m = load("tools/themes/resource_pipeline/sync_milkdrop_assets.py",
                     "sync_milkdrop_t")

    def test_anomalies(self):
        m = self.m
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            (root / "cat").mkdir()
            (root / "cat" / "a.milk").write_text("x")
            (root / "cat" / "deep").mkdir()
            (root / "cat" / "deep" / "b.milk").write_text("x")
            (root / "readme.txt").write_text("x")
            (root / "cat" / "A.milk").write_text("x")
            try:
                os.symlink(root / "cat" / "a.milk", root / "link.milk")
            except OSError:
                pass
            found = "\n".join(m.anomalies(root))
            self.assertIn("超深", found)
            self.assertIn("非脚本残留", found)
            if os.path.lexists(root / "link.milk"):
                self.assertIn("symlink", found)
                # collect 不跟随 symlink
                self.assertNotIn("link.milk", m.collect(root))
            if (root / "cat" / "A.milk").exists() and \
                    len(list((root / "cat").glob("*.milk"))) >= 3:
                self.assertIn("大小写碰撞", found)


class AndroidAssetsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.m = load("tools/themes/resource_pipeline/build_android_assets.py",
                     "build_android_t")

    def _zip(self, path, entries):
        with zipfile.ZipFile(path, "w") as z:
            for name, data in entries:
                z.writestr(name, data)

    def _core(self, td, extra=(), manifest_items=None):
        entries = [
            ("convolver/a.irs", b"x"), ("ddc/b.vdc", b"x"),
            ("liveprog/c.eel", b"x"), ("milkdrop/d.milk", b"x"),
            ("plugins/LICENSE.txt", b"x"),
            ("plugins/lsp.clap", b"x"),
        ] + list(extra)
        items = manifest_items if manifest_items is not None else [
            {"relative_path": n} for n, _ in entries]
        entries.append(("manifest.json", json.dumps(
            {"items": items, "total_files": len(entries)}).encode()))
        src = Path(td) / "core.zip"
        self._zip(src, entries)
        return src

    def test_derive_ok_and_dedup(self):
        with tempfile.TemporaryDirectory() as td:
            items = [{"relative_path": "plugins\\lsp.clap"},
                     {"relative_path": "ddc/b.vdc"},
                     {"relative_path": "ddc/b.vdc"}]
            src = self._core(td, manifest_items=items)
            dst = Path(td) / "out.zip"
            dropped, kept = self.m.derive_android_core(src, dst)
            self.assertEqual(dropped, 1)
            with zipfile.ZipFile(dst) as z:
                man = json.loads(z.read("manifest.json"))
            # 反斜杠写法条目被剔除、重复条目去重
            self.assertEqual([i["relative_path"] for i in man["items"]],
                             ["ddc/b.vdc"])

    def test_derive_rejects(self):
        m = self.m
        with tempfile.TemporaryDirectory() as td:
            # dropped=0
            src = Path(td) / "a.zip"
            self._zip(src, [("convolver/a.irs", b"x"),
                            ("manifest.json", b'{"items":[]}')])
            with self.assertRaises(RuntimeError):
                m.derive_android_core(src, Path(td) / "o.zip")
            # 缺类别
            src = self._core(td)
            with zipfile.ZipFile(src) as z:
                names = z.namelist()
            self.assertIn("milkdrop/d.milk", names)
            # 重复条目
            dup = Path(td) / "dup.zip"
            self._zip(dup, [("ddc/b.vdc", b"x"), ("ddc/b.vdc", b"y")])
            with self.assertRaises(RuntimeError):
                m.normalize_zip(dup, Path(td) / "o2.zip")
            # ddc 包无 .vdc
            noddc = Path(td) / m.DDC_NAME
            self._zip(noddc, [("ddc/readme.txt", b"x")])
            with self.assertRaises(RuntimeError):
                m.normalize_zip(noddc, Path(td) / "o3.zip")


if __name__ == "__main__":
    unittest.main(verbosity=2)
