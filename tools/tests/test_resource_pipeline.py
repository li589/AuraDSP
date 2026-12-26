#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""resource_pipeline 回归测试（TLS-153/154/155/158/160/162/166/168/169）。

python3 tools/tests/test_resource_pipeline.py
"""
import contextlib
import importlib.util
import io
import json
import pathlib
import struct
import sys
import tempfile
import unittest
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1] / "themes" / "resource_pipeline"
BP_PATH = (pathlib.Path(__file__).resolve().parents[2]
           / "installer" / "build" / "resources" / "build_packages.py")


def load_path(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def load(name):
    return load_path(name, ROOT / (name + ".py"))


bp = load_path("build_packages", BP_PATH)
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

    def test_below_half_baseline_rejected(self):
        with self.assertRaises(co.EmptySourceError):
            co.guard_execute_counts(
                1, 1, 1,
                baseline_counts={"convolver": 10, "ddc": 10, "liveprog": 10})

    def test_half_baseline_allowed(self):
        co.guard_execute_counts(
            5, 5, 5,
            baseline_counts={"convolver": 10, "ddc": 10, "liveprog": 10})

    def test_force_bypasses_threshold(self):
        co.guard_execute_counts(
            1, 1, 1, force=True,
            baseline_counts={"convolver": 10, "ddc": 10, "liveprog": 10})

    def test_allow_empty_bypasses_threshold(self):
        co.guard_execute_counts(
            0, 0, 0, allow_empty=True,
            baseline_counts={"convolver": 10, "ddc": 10, "liveprog": 10})

    def test_manifest_type_counts(self):
        counts = co.manifest_type_counts([
            {"type": "convolver"}, {"type": "convolver"},
            {"type": "ddc"}, {"type": "liveprog"}, {"type": "other"}, 42,
        ])
        self.assertEqual(counts, {"convolver": 2, "ddc": 1, "liveprog": 1})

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


class _PipelineDirsMixin:
    """管线集成测试共用：临时源/目标/liveprog 目录接线。"""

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

class ExecutePipelineAtomicity(_PipelineDirsMixin, unittest.TestCase):
    """TLS-152：空源/缺 liveprog 时任何落盘前中止，旧 manifest 不动。"""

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

    def test_shrunken_source_aborts_before_writes(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            src = tmp / "src"
            src.mkdir()
            self._seed_source(src)
            out = tmp / "assets"
            out.mkdir()
            old_items = [
                {"id": "ir-old-%d" % i, "type": "convolver",
                 "relative_path": "convolver/08_community_classic/Old%d.irs" % i}
                for i in range(10)
            ]
            (out / "manifest.json").write_text(
                json.dumps({"items": old_items}), encoding="utf-8")
            liveprog = tmp / "source"
            liveprog.mkdir()
            (liveprog / "demo.eel").write_text(
                "@init\nx = 0;\n@sample\nx = x;\n", encoding="utf-8")
            self._patch_dirs(src, out, liveprog)
            with self.assertRaises(co.EmptySourceError):
                co.run_pipeline(dry_run=False)
            self.assertEqual(
                json.loads((out / "manifest.json").read_text(
                    encoding="utf-8"))["items"], old_items)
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


class AtomicCopyAndStaleCleanup(unittest.TestCase):
    """TLS-152 残余：copy 原子写、陈旧清理围栏、旧清单读取。"""

    def test_copy_atomic_replaces_and_leaves_no_tmp(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            src = tmp / "src.irs"
            src.write_bytes(b"NEW")
            dest = tmp / "out" / "x.irs"
            dest.parent.mkdir()
            dest.write_bytes(b"OLD")
            co.copy_file_atomic(src, dest)
            self.assertEqual(dest.read_bytes(), b"NEW")
            self.assertEqual(
                [p.name for p in dest.parent.iterdir()], ["x.irs"])

    def test_copy_atomic_failure_keeps_old(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            dest = tmp / "x.irs"
            dest.write_bytes(b"OLD")
            with self.assertRaises(OSError):
                co.copy_file_atomic(tmp / "missing.irs", dest)
            self.assertEqual(dest.read_bytes(), b"OLD")
            self.assertEqual([p.name for p in tmp.iterdir()], ["x.irs"])

    def test_read_old_manifest_states(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "manifest.json"
            self.assertEqual(co.read_old_manifest_items(path), ([], None))
            path.write_text("{bad json", encoding="utf-8")
            items, err = co.read_old_manifest_items(path)
            self.assertEqual(items, [])
            self.assertIsNotNone(err)
            path.write_text('{"items": {}}', encoding="utf-8")
            items, err = co.read_old_manifest_items(path)
            self.assertEqual(items, [])
            self.assertIsNotNone(err)
            path.write_text('{"items": [{"id": "a"}, 42]}',
                            encoding="utf-8")
            items, err = co.read_old_manifest_items(path)
            self.assertEqual(items, [{"id": "a"}])
            self.assertIsNone(err)

    def test_dropped_items_case_variant_and_dedup(self):
        old = [
            {"id": "keep", "relative_path": "convolver/A.irs"},
            {"id": "stale", "relative_path": "convolver/old.irs"},
            {"id": "stale2", "relative_path": "Convolver/OLD.irs"},
            {"id": "norel"},
        ]
        # keep 是大小写变体不算陈旧；stale/stale2 同路径不同 id
        # 两条都将被抹掉、都警告
        dropped = co.dropped_manifest_items(old, ["convolver/a.irs"])
        self.assertEqual([d["id"] for d in dropped],
                         ["stale", "stale2"])

    def test_dropped_manual_same_path_diff_id_warned(self):
        # 手工条目与生成条目同路径：条目被顶替须警告（文件不删，
        # 由 remove_stale_files 围栏保证，见下个用例）
        old = [
            {"id": "ir-gen", "relative_path": "convolver/A.irs"},
            {"id": "manual-x", "relative_path": "convolver/A.irs"},
        ]
        dropped = co.dropped_manifest_items(
            old, ["convolver/A.irs"], {"ir-gen"})
        self.assertEqual([d["id"] for d in dropped], ["manual-x"])

    def test_remove_stale_fence(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            root = tmp / "assets"
            (root / "convolver" / "cat").mkdir(parents=True)
            stale = root / "convolver" / "cat" / "old.irs"
            stale.write_bytes(b"old")
            outside = tmp / "outside.txt"
            outside.write_text("keep", encoding="utf-8")
            (root / "manifest.json").write_text("{}", encoding="utf-8")
            dropped = [
                {"relative_path": "convolver/cat/old.irs"},
                {"relative_path": "../outside.txt"},
                {"relative_path": str(outside)},
                {"relative_path": "manifest.json"},
                {"relative_path": "convolver"},
                {"relative_path": "gone/missing.irs"},
            ]
            removed, skipped = co.remove_stale_files(root, dropped)
            self.assertEqual(removed, ["convolver/cat/old.irs"])
            self.assertEqual(len(skipped), 5)
            self.assertFalse(stale.exists())
            self.assertTrue(outside.exists())
            self.assertTrue((root / "manifest.json").exists())
            # 空父目录链被顺带清掉，目标目录本身保留
            self.assertFalse((root / "convolver").exists())
            self.assertTrue(root.exists())

    def test_remove_stale_symlink_link_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            root = tmp / "assets"
            root.mkdir()
            outside = tmp / "outside.txt"
            outside.write_text("keep", encoding="utf-8")
            link = root / "link.irs"
            try:
                link.symlink_to(outside)
            except OSError:
                self.skipTest("no symlink")
            removed, skipped = co.remove_stale_files(
                root, [{"relative_path": "link.irs"}])
            self.assertEqual(removed, ["link.irs"])
            self.assertFalse(link.is_symlink())
            self.assertEqual(outside.read_text(encoding="utf-8"), "keep")

    def test_remove_stale_parent_symlink_escape_skipped(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            root = tmp / "assets"
            root.mkdir()
            outside_dir = tmp / "outside"
            outside_dir.mkdir()
            victim = outside_dir / "victim.irs"
            victim.write_bytes(b"keep")
            try:
                (root / "escape").symlink_to(outside_dir,
                                             target_is_directory=True)
            except OSError:
                self.skipTest("no symlink")
            removed, skipped = co.remove_stale_files(
                root, [{"relative_path": "escape/victim.irs"}])
            self.assertEqual(removed, [])
            self.assertEqual(len(skipped), 1)
            self.assertTrue(victim.exists())

    def test_remove_stale_never_deletes_new_case_variant(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = pathlib.Path(tmp) / "assets"
            root.mkdir()
            new_file = root / "A.irs"
            new_file.write_bytes(b"new")
            removed, skipped = co.remove_stale_files(
                root, [{"relative_path": "a.irs"}], ["A.irs"])
            self.assertEqual(removed, [])
            self.assertTrue(new_file.exists())


class StaleCleanupPipeline(_PipelineDirsMixin, unittest.TestCase):
    """TLS-152：execute 删陈旧文件并警告将被抹掉的旧条目。"""

    def test_execute_removes_stale_and_warns_manual(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            src = tmp / "src"
            src.mkdir()
            self._seed_source(src)
            out = tmp / "assets"
            (out / "convolver" / "08_community_classic").mkdir(
                parents=True)
            stale_file = (out / "convolver" / "08_community_classic"
                          / "Stale.irs")
            stale_file.write_bytes(b"stale")
            manual_file = out / "manual" / "Hand.irs"
            manual_file.parent.mkdir()
            manual_file.write_bytes(b"manual")
            (out / "manifest.json").write_text(json.dumps({"items": [
                {"id": "ir-stale",
                 "relative_path":
                     "convolver/08_community_classic/Stale.irs"},
                {"id": "manual-hand",
                 "relative_path": "manual/Hand.irs"},
            ]}), encoding="utf-8")
            liveprog = tmp / "source"
            liveprog.mkdir()
            (liveprog / "demo.eel").write_text(
                "@init\nx = 0;\n@sample\nx = x;\n", encoding="utf-8")
            self._patch_dirs(src, out, liveprog)
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                co.run_pipeline(dry_run=False)
            output = buf.getvalue()
            # 手工条目无法判定：警告清单必须点名
            self.assertIn("manual-hand", output)
            self.assertIn("ir-stale", output)
            self.assertFalse(stale_file.exists())
            self.assertFalse(manual_file.exists())
            manifest = json.loads(
                (out / "manifest.json").read_text(encoding="utf-8"))
            ids = {i["id"] for i in manifest["items"]}
            self.assertNotIn("manual-hand", ids)
            self.assertNotIn("ir-stale", ids)
            self.assertEqual(manifest["summary"]["total_convolver"], 1)

    def test_corrupt_old_manifest_skips_cleanup(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = pathlib.Path(tmp)
            src = tmp / "src"
            src.mkdir()
            self._seed_source(src)
            out = tmp / "assets"
            out.mkdir()
            keep = out / "keep.irs"
            keep.write_bytes(b"keep")
            (out / "manifest.json").write_text("{bad", encoding="utf-8")
            liveprog = tmp / "source"
            liveprog.mkdir()
            (liveprog / "demo.eel").write_text(
                "@init\nx = 0;\n@sample\nx = x;\n", encoding="utf-8")
            self._patch_dirs(src, out, liveprog)
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                co.run_pipeline(dry_run=False)
            self.assertIn("跳过陈旧", buf.getvalue())
            self.assertTrue(keep.exists())


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8")
        except Exception:
            pass
    unittest.main(verbosity=2)
