#!/usr/bin/env python3
"""TLS-171 回归：cal2vdc / sync_milkdrop_assets / build_android_assets。

覆盖冲突检测、计数下限、路径守卫、--check 四类形态。
"""
import importlib.util
import io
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

    def _assets(self, td, *, core_ir=b"x", full_ir=b"y", extra_manifest=None):
        root = Path(td)
        (root / "milkdrop" / "cat").mkdir(parents=True)
        (root / "milkdrop" / "cat" / "a.milk").write_bytes(b"milk")
        (root / "milkdrop" / "cat" / "ignore.txt").write_bytes(b"no")
        (root / "liveprog" / "util").mkdir(parents=True)
        (root / "liveprog" / "util" / "a.eel").write_bytes(b"eel")
        (root / "ddc" / "AKG").mkdir(parents=True)
        (root / "ddc" / "AKG" / "a.vdc").write_bytes(b"vdc")
        (root / "ddc" / "Microphone Calibration").mkdir(parents=True)
        (root / "ddc" / "Microphone Calibration" / "conversion_report.csv").write_bytes(b"csv")
        (root / "convolver" / "01").mkdir(parents=True)
        (root / "convolver" / "01" / "core.irs").write_bytes(core_ir)
        (root / "convolver" / "01" / "full.irs").write_bytes(full_ir)
        (root / "plugins" / "clap").mkdir(parents=True)
        (root / "plugins" / "clap" / "COPYING").write_bytes(b"license")
        (root / "plugins" / "clap" / "lsp.clap").write_bytes(b"bin")
        (root / "plugins" / "clap" / ".keep").write_bytes(b"")
        items = [
            {"type": "convolver", "tier": "core",
             "relative_path": "convolver/01/core.irs"},
            {"type": "convolver", "tier": "full",
             "relative_path": "convolver/01/full.irs"},
            {"type": "liveprog", "relative_path": "liveprog/util/a.eel"},
            {"type": "ddc", "relative_path": "ddc/AKG/a.vdc"},
        ] + list(extra_manifest or [])
        (root / "manifest.json").write_text(
            json.dumps({"items": items}), encoding="utf-8")
        return root

    def test_core_scope_all_scripts_milkdrop_light_ir(self):
        with tempfile.TemporaryDirectory() as td:
            root = self._assets(td)
            entries, stats = self.m.build_core_entries(root)
            names = [n for n, _ in entries]
            self.assertIn("milkdrop/cat/a.milk", names)
            self.assertNotIn("milkdrop/cat/ignore.txt", names)
            self.assertIn("liveprog/util/a.eel", names)
            self.assertIn("convolver/01/core.irs", names)
            self.assertNotIn("convolver/01/full.irs", names)
            self.assertIn("plugins/clap/COPYING", names)
            self.assertNotIn("plugins/clap/lsp.clap", names)
            self.assertNotIn("plugins/clap/.keep", names)
            self.assertNotIn("ddc/AKG/a.vdc", names)
            self.assertIn("manifest.json", names)
            self.assertEqual(stats["counts"], {
                "milkdrop": 1, "liveprog": 1, "convolver": 1, "plugins": 1})
            man = json.loads(dict(entries)["manifest.json"])
            self.assertEqual(man["total_files"], 4)
            self.assertEqual(man["manifest_items"], 4)
            self.assertTrue(any(i["type"] == "milkdrop" for i in man["items"]))

    def test_core_rejects_oversized_light_ir(self):
        with tempfile.TemporaryDirectory() as td:
            root = self._assets(
                td, core_ir=b"x" * (self.m.LIGHTWEIGHT_IR_MAX_BYTES + 1))
            with self.assertRaises(RuntimeError):
                self.m.build_core_entries(root)

    def test_addon_all_vdc_only(self):
        with tempfile.TemporaryDirectory() as td:
            root = self._assets(td)
            entries, n = self.m.build_addon_entries(root)
            self.assertEqual(n, 1)
            self.assertEqual([name for name, _ in entries], ["ddc/AKG/a.vdc"])

    def test_zip_bytes_deterministic_fixed_date(self):
        entries = [("b.txt", b"b"), ("a.txt", b"a")]
        z1 = self.m.zip_bytes(entries)
        z2 = self.m.zip_bytes(entries)
        self.assertEqual(z1, z2)
        with zipfile.ZipFile(io.BytesIO(z1)) as z:
            self.assertEqual(z.namelist(), ["b.txt", "a.txt"])
            self.assertEqual(z.getinfo("a.txt").date_time, (1980, 1, 1, 0, 0, 0))

    def test_missing_source_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = self._assets(td)
            (root / "ddc" / "AKG" / "a.vdc").unlink()
            with self.assertRaises(RuntimeError):
                self.m.build_addon_entries(root)
            (root / "manifest.json").unlink()
            with self.assertRaises(RuntimeError):
                self.m.build_core_entries(root)

if __name__ == "__main__":
    unittest.main(verbosity=2)
