#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""resource_pipeline 回归测试（TLS-153/154/155/158/160/162/166/168/169）。

python3 tools/tests/test_resource_pipeline.py
"""
import importlib.util
import json
import pathlib
import struct
import sys
import tempfile
import unittest
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1] / "themes" / "resource_pipeline"


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


bp = load("build_packages")
co = load("clean_and_organize")


def wav_bytes(fmt=True, data=True, channels=2, rate=44100, bits=16,
              odd_junk=False):
    chunks = b""
    if odd_junk:
        chunks += b"JUNK" + struct.pack("<I", 3) + b"abc\x00"  # 奇数+填充
    if fmt:
        chunks += b"fmt " + struct.pack("<IHHIIHH", 16, 1, channels, rate,
                                         rate * channels * bits // 8,
                                         channels * bits // 8, bits)
    if data:
        payload = b"\x00\x00" * 200
        chunks += b"data" + struct.pack("<I", len(payload)) + payload
    return b"RIFF" + struct.pack("<I", 4 + len(chunks)) + b"WAVE" + chunks


class BuildZipGuards(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.tmp.name) / "assets"
        self.root.mkdir()
        (self.root / "a.txt").write_text("hello", encoding="utf-8")
        self.out = pathlib.Path(self.tmp.name) / "dist" / "x.zip"

    def tearDown(self):
        self.tmp.cleanup()

    def test_traversal_rejected(self):
        outside = pathlib.Path(self.tmp.name) / "secret.txt"
        outside.write_text("s", encoding="utf-8")
        with self.assertRaises(bp.PackagingError):
            bp.build_zip(self.out, ["../secret.txt"], self.root)

    def test_absolute_rejected(self):
        with self.assertRaises(bp.PackagingError):
            bp.build_zip(self.out, ["/etc/hostname"], self.root)

    def test_symlink_escape_rejected(self):
        outside = pathlib.Path(self.tmp.name) / "secret.txt"
        outside.write_text("s", encoding="utf-8")
        try:
            (self.root / "link.txt").symlink_to(outside)
        except OSError:
            self.skipTest("no symlink")
        with self.assertRaises(bp.PackagingError):
            bp.build_zip(self.out, ["link.txt"], self.root)

    def test_case_collision_rejected(self):
        (self.root / "A.txt").write_text("x", encoding="utf-8")
        with self.assertRaises(bp.PackagingError):
            bp.build_zip(self.out, ["a.txt", "A.txt"], self.root)

    def test_empty_rejected(self):
        with self.assertRaises(bp.PackagingError):
            bp.build_zip(self.out, [], self.root)

    def test_atomic_no_partial_on_error(self):
        # 旧包存在时构建失败不得毁掉旧包（先 unlink 后写是 TLS-160）
        self.out.parent.mkdir(parents=True)
        self.out.write_bytes(b"OLD")
        with self.assertRaises(bp.PackagingError):
            bp.build_zip(self.out, ["a.txt", "missing.txt"], self.root)
        self.assertEqual(self.out.read_bytes(), b"OLD")

    def test_ok_zip_contents(self):
        bp.build_zip(self.out, ["a.txt"], self.root)
        with zipfile.ZipFile(self.out) as zf:
            self.assertEqual(zf.namelist(), ["a.txt"])


class InspectAudio(unittest.TestCase):
    def _write(self, data, name="x.wav"):
        tmp = tempfile.NamedTemporaryFile(delete=False, suffix=name)
        tmp.write(data)
        tmp.close()
        self.addCleanup(lambda: pathlib.Path(tmp.name).unlink(missing_ok=True))
        return pathlib.Path(tmp.name)

    def test_good_wav(self):
        meta = co.inspect_wav_header(self._write(wav_bytes()))
        self.assertIsNotNone(meta)
        self.assertEqual(meta["channels"], 2)

    def test_no_fmt_rejected(self):
        self.assertIsNone(co.inspect_wav_header(self._write(wav_bytes(fmt=False))))

    def test_no_data_rejected(self):
        self.assertIsNone(co.inspect_wav_header(self._write(wav_bytes(data=False))))

    def test_zero_channels_rejected(self):
        self.assertIsNone(co.inspect_wav_header(
            self._write(wav_bytes(channels=0))))

    def test_odd_chunk_padding(self):
        meta = co.inspect_wav_header(self._write(wav_bytes(odd_junk=True)))
        self.assertIsNotNone(meta)

    def test_flac_accepted(self):
        # fLaC + STREAMINFO(34B): min/max blocksize, framesize, 20bit rate...
        streaminfo = struct.pack(">HH", 4096, 4096) + b"\x00" * 6
        packed = (44100 << 44) | (1 << 41) | (15 << 36)  # rate, ch-1, bps-1
        streaminfo += packed.to_bytes(8, "big") + b"\x00" * 16
        data = b"fLaC" + bytes([0x80]) + len(streaminfo).to_bytes(3, "big") \
            + streaminfo + b"\xff\xf8" + b"\x00" * 200
        meta = co.inspect_wav_header(self._write(data, "x.flac"))
        self.assertIsNotNone(meta)
        self.assertEqual(meta["sample_rate"], 44100)
        self.assertEqual(meta["channels"], 2)


class VdcValidation(unittest.TestCase):
    def test_good_vdc(self):
        text = "SR_44100:1,0,0,0,0,SR_48000:1,0,0,0,0"
        self.assertTrue(co.is_valid_vdc_text(text))

    def test_arbitrary_text_rejected(self):
        self.assertFalse(co.is_valid_vdc_text("x" * 100))

    def test_bad_coeff_count_rejected(self):
        self.assertFalse(co.is_valid_vdc_text(
            "SR_44100:1,0,0,SR_48000:1,0,0,0,0"))


class ClassifyBoundary(unittest.TestCase):
    def test_car_not_cardioid(self):
        # 'car' 裸子串命中 Cardioid 是 TLS-155；词边界后不应归 03
        self.assertNotEqual(co.classify_ir("Cardioid Mic", "x/cardioid.irs"),
                            "03_acoustic_spaces")

    def test_car_word_still_matches(self):
        self.assertEqual(co.classify_ir("Car Interior", "x/car.irs"),
                         "03_acoustic_spaces")

    def test_brand_lg_not_algorithm(self):
        p = pathlib.Path("/tmp/algorithm/Demo.vdc")
        self.assertNotEqual(co.extract_brand_for_ddc(p), "LG")


class CollisionDisambiguation(unittest.TestCase):
    def test_same_path_diff_hash_disambiguated(self):
        items = [
            {"id": "ir-01-aaaaaaaa", "relative_path": "convolver/01/X.irs",
             "hash_md5": "a" * 32},
            {"id": "ir-01-aaaaaaaa", "relative_path": "convolver/01/X.irs",
             "hash_md5": "b" * 32},
        ]
        out = co.disambiguate_collisions(items)
        self.assertEqual(len(out), 2)
        self.assertEqual(len({i["relative_path"] for i in out}), 2)
        self.assertEqual(len({i["id"] for i in out}), 2)

    def test_same_path_same_hash_deduped(self):
        items = [
            {"id": "ir-01-aaaaaaaa", "relative_path": "convolver/01/X.irs",
             "hash_md5": "a" * 32},
            {"id": "ir-01-aaaaaaaa", "relative_path": "convolver/01/X.irs",
             "hash_md5": "a" * 32},
        ]
        self.assertEqual(len(co.disambiguate_collisions(items)), 1)


class ExecuteGuards(unittest.TestCase):
    """TLS-152：--execute 空源下限与 manifest 原子写。"""

    def test_empty_ir_rejected(self):
        with self.assertRaises(co.EmptySourceError):
            co.guard_execute_counts(0, 10, 10)

    def test_empty_liveprog_rejected(self):
        with self.assertRaises(co.EmptySourceError):
            co.guard_execute_counts(10, 10, 0)

    def test_counts_ok(self):
        co.guard_execute_counts(10, 10, 10)

    def test_allow_empty_opt_in(self):
        co.guard_execute_counts(0, 0, 0, allow_empty=True)

    def test_atomic_manifest_failure_keeps_old(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "manifest.json"
            path.write_text("OLD", encoding="utf-8")
            with self.assertRaises(TypeError):
                co.write_json_atomic(path, {"bad": object()})
            self.assertEqual(path.read_text(encoding="utf-8"), "OLD")

    def test_atomic_manifest_replaces(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "manifest.json"
            path.write_text("OLD", encoding="utf-8")
            co.write_json_atomic(path, {"ok": 1})
            self.assertIn('"ok"', path.read_text(encoding="utf-8"))


class ExecutePipelineAtomicity(unittest.TestCase):
    """TLS-152：空源/缺 liveprog 时任何落盘前中止，旧 manifest 不动。"""

    def _patch_dirs(self, src, out, liveprog):
        for name, value in (("SOURCE_IMPULSE_DIR", src),
                            ("RESOURCE_DIR", out),
                            ("LIVEPROG_SRC_DIR", liveprog)):
            # SOURCE_IMPULSE_DIR 惰性解析，未配置时 getattr 会 SystemExit；
            # 直接看模块 dict（RV22-TLS-17）
            old = co.__dict__.get(name)
            setattr(co, name, value)
            if old is None:
                self.addCleanup(lambda n=name: co.__dict__.pop(n, None))
            else:
                self.addCleanup(setattr, co, name, old)

    def _seed_source(self, root):
        (root / "imp.wav").write_bytes(wav_bytes())
        (root / "hp.vdc").write_text(
            "SR_44100:1,0,0,0,0,SR_48000:1,0,0,0,0", encoding="utf-8")

    def test_missing_liveprog_aborts_before_writes(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            src = tmp / "src"
            src.mkdir()
            self._seed_source(src)
            out = tmp / "assets"
            out.mkdir()
            (out / "manifest.json").write_text("OLD", encoding="utf-8")
            liveprog = tmp / "source"
            liveprog.mkdir()  # 无 .eel
            self._patch_dirs(src, out, liveprog)
            with self.assertRaises(co.EmptySourceError):
                co.run_pipeline(dry_run=False)
            self.assertEqual(
                (out / "manifest.json").read_text(encoding="utf-8"), "OLD")
            self.assertFalse((out / "convolver").exists())

    def test_happy_path_writes_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            src = tmp / "src"
            src.mkdir()
            self._seed_source(src)
            out = tmp / "assets"
            liveprog = tmp / "source"
            liveprog.mkdir()
            (liveprog / "demo.eel").write_text(
                "@init\nx = 0;\n@sample\nx = x;\n", encoding="utf-8")
            self._patch_dirs(src, out, liveprog)
            co.run_pipeline(dry_run=False)
            manifest = json.loads(
                (out / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(manifest["summary"]["total_convolver"], 1)
            self.assertEqual(manifest["summary"]["total_ddc"], 1)
            self.assertEqual(manifest["summary"]["total_liveprog"], 1)


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
