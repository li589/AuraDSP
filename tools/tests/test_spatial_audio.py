#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""test_spatial_audio.py — tools/gen/spatial_audio 套件回归测试。

python tools/tests/test_spatial_audio.py
或 python tools/run.py test tools
"""
import json
import math
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parents[1]
SA_DIR = TOOLS_DIR / "gen" / "spatial_audio"
if str(SA_DIR) not in sys.path:
    sys.path.insert(0, str(SA_DIR))

import audio_common as ac  # noqa: E402
import catalog_json as cat  # noqa: E402
import head3d_json as head3d  # noqa: E402
import hrir_tools as hrir  # noqa: E402
import package_dataset as pkg  # noqa: E402
import reverb_json as reverb  # noqa: E402
import wav_json as wavjson  # noqa: E402


def _sine(freq, rate, frames, amp=0.5):
    return [amp * math.sin(2 * math.pi * freq * i / rate) for i in range(frames)]


class WavIOTests(unittest.TestCase):
    def test_pcm16_roundtrip_and_probe(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "a.wav"
            left = _sine(440, 48000, 960)
            right = _sine(880, 48000, 960)
            ac.write_wav(p, [left, right], 48000, bits=16, fmt="pcm")
            m = ac.probe_wav(p)
            self.assertEqual((m["channels"], m["sample_rate"], m["bits"], m["frames"]), (2, 48000, 16, 960))
            self.assertEqual(m["format"], "pcm")
            r = ac.read_wav(p)
            self.assertEqual(len(r["samples"]), 2)
            self.assertAlmostEqual(max(abs(a - b) for a, b in zip(r["samples"][0], left)), 0, delta=1e-4)

    def test_pcm24_and_float32_roundtrip(self):
        with tempfile.TemporaryDirectory() as td:
            x = _sine(1000, 44100, 128, amp=0.4)
            for bits, fmt, tol in ((24, "pcm", 1e-5), (32, "float", 1e-6)):
                p = Path(td) / f"x_{bits}.wav"
                ac.write_wav(p, [x, x], 44100, bits=bits, fmt=fmt)
                m = ac.probe_wav(p)
                self.assertEqual((m["bits"], m["format"], m["channels"]), (bits, fmt, 2))
                y = ac.read_wav(p)["samples"][0]
                self.assertLess(max(abs(a - b) for a, b in zip(x, y)), tol)

    def test_bad_format_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "bad.wav"
            p.write_bytes(b"RIFF\x10\x00\x00\x00WAVEfmt ")
            with self.assertRaises(ac.WavError):
                ac.probe_wav(p)


class SignalTests(unittest.TestCase):
    def test_fft_and_magnitude_peak(self):
        rate = 48000
        x = _sine(3000, rate, 512)
        mags = ac.magnitude_response_db(x, nfft=512)
        # 512 点 FFT @48k → bin = 93.75Hz；3kHz 对应 bin 32
        self.assertEqual(len(mags), 257)
        self.assertEqual(max(range(len(mags)), key=lambda i: mags[i]), 32)

    def test_itd_ild_sign(self):
        rate = 48000
        n = 64
        left = [0.0] * n
        right = [0.0] * n
        left[4] = 1.0
        right[9] = 0.5  # 右耳延迟 5 采样且更弱 → 左耳领先且更响
        m = ac.estimate_itd_ild(left, right, rate)
        self.assertEqual(m["itd_samples"], 5)
        self.assertEqual(m["onset_itd_samples"], 5)
        self.assertGreater(m["ild_db"], 0.0)
        self.assertEqual(ac.azimuth_hint(m["itd_samples"], m["ild_db"]), -1)
        m2 = ac.estimate_itd_ild(right, left, rate)
        self.assertEqual(m2["itd_samples"], -5)
        self.assertEqual(ac.azimuth_hint(m2["itd_samples"], m2["ild_db"]), 1)


class ProfileTests(unittest.TestCase):
    def _make_profile(self, td, dirs):
        root = Path(td)
        directions = []
        for i, (az, el, shift) in enumerate(dirs):
            n = 32
            left = [0.0] * n
            right = [0.0] * n
            # shift>0：左耳领先（右耳延迟）
            if shift >= 0:
                left[2] = 1.0
                right[2 + shift] = 1.0
            else:
                right[2] = 1.0
                left[2 - shift] = 1.0
            fname = f"d{i}.wav"
            ac.write_wav(root / fname, [left, right], 48000, bits=16, fmt="pcm")
            directions.append({"az": az, "el": el, "file": fname})
        ac.write_json(root / "manifest.json",
                      {"version": 1, "name": "unit", "taps": 16, "directions": directions})
        return root

    def test_manifest_validate_and_ahr1_roundtrip(self):
        with tempfile.TemporaryDirectory() as td:
            root = self._make_profile(td, [(-90, 0, 3), (90, 0, -3), (0, 0, 0), (0, 30, 0)])
            prof = ac.load_profile_dir(root)
            self.assertEqual((prof["count"], prof["taps"], prof["sample_rate"]), (4, 16, 48000))
            blob = ac.ahr1_bytes(prof)
            self.assertEqual(blob[:4], b"AHR1")
            self.assertEqual(len(blob), 20 + 4 * 2 * 4 + 4 * 16 * 4 * 2)
            out = Path(td) / "p.ahr1"
            out.write_bytes(blob)
            back = ac.read_ahr1(out)
            self.assertEqual(back["count"], 4)
            self.assertEqual(back["dirs"], prof["dirs"])
            self.assertAlmostEqual(back["left"][2], prof["left"][2], places=6)

    def test_manifest_rejects_bad_inputs(self):
        with tempfile.TemporaryDirectory() as td:
            root = self._make_profile(td, [(0, 0, 0)])
            mf = root / "manifest.json"
            doc = json.loads(mf.read_text(encoding="utf-8"))
            doc["directions"][0]["az"] = 999
            ac.write_json(mf, doc)
            with self.assertRaises(ac.ProfileError):
                ac.load_profile_dir(root)
            doc["directions"][0]["az"] = 0
            doc["taps"] = 999
            ac.write_json(mf, doc)
            with self.assertRaises(ac.ProfileError):
                ac.load_profile_dir(root)
            doc["taps"] = 16
            doc["directions"][0]["file"] = "../escape.wav"
            ac.write_json(mf, doc)
            with self.assertRaises(ac.ProfileError):
                ac.load_profile_dir(root)

    def test_analyze_and_svg(self):
        with tempfile.TemporaryDirectory() as td:
            root = self._make_profile(td, [(-90, 0, 5), (90, 0, -5), (0, 0, 0), (-45, 0, 2), (45, 0, -2)])
            prof = ac.load_profile_dir(root)
            analysis = hrir.analyze_profile(prof)
            self.assertTrue(analysis["summary"]["side_check_all_ok"])
            rows = {(r["az"], r["el"]): r for r in analysis["directions"]}
            self.assertGreater(rows[(-90, 0)]["itd_ms"], 0)
            self.assertLess(rows[(90, 0)]["itd_ms"], 0)
            svg = hrir.render_report_svg(prof, analysis)
            self.assertTrue(svg.startswith("<svg"))
            self.assertIn("Impulse responses", svg)


class ReverbTests(unittest.TestCase):
    def test_t30_estimate_on_synthetic_decay(self):
        rate = 48000
        rt60 = 0.5
        n = int(rate * 1.0)
        # 确定性伪随机（LCG）+ 指数衰减
        seed = 12345
        samples = []
        for i in range(n):
            seed = (1103515245 * seed + 12345) & 0x7FFFFFFF
            noise = (seed / 0x3FFFFFFF) - 1.0
            t = i / rate
            samples.append(0.5 * noise * math.exp(-math.log(1000.0) * t / rt60))
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "ir.wav"
            ac.write_wav(p, [samples, samples], rate, bits=24, fmt="pcm")
            rec, edc = reverb.analyze_reverb_file(p)
            self.assertIsNotNone(rec["t30_s"])
            self.assertAlmostEqual(rec["t30_s"], rt60, delta=0.08)
            self.assertAlmostEqual(rec["edt_s"], rt60, delta=0.15)
            svg = Path(td) / "edc.svg"
            reverb.render_edc_svg(rec, edc, svg)
            self.assertIn("Schroeder EDC", svg.read_text(encoding="utf-8"))


class JsonGeneratorTests(unittest.TestCase):
    def test_wav_inventory(self):
        with tempfile.TemporaryDirectory() as td:
            p = Path(td) / "x.wav"
            ac.write_wav(p, [_sine(500, 44100, 441, 0.25)], 44100, bits=16, fmt="pcm")
            doc = wavjson.build_inventory([td], with_stats=True, with_hash=True)
            self.assertEqual(doc["summary"]["count"], 1)
            f = doc["files"][0]
            self.assertEqual(f["frames"], 441)
            self.assertIn("sha256", f)
            self.assertAlmostEqual(f["peak"], 0.25, delta=0.01)

    def test_catalog_and_junk_exclusion(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            ds = root / "01_SADIE_II_Apache-2.0"
            (ds / "sub").mkdir(parents=True)
            ac.write_wav(ds / "sub" / "a.wav", [_sine(100, 44100, 128)], 44100, bits=16)
            (ds / "x.sofa").write_bytes(b"not-hdf5")
            (ds / "__MACOSX").mkdir()
            (ds / "__MACOSX" / "._x.sofa").write_bytes(b"junk")
            doc = cat.build_catalog(root)
            self.assertEqual(doc["summary"]["datasets"], 1)
            d = doc["datasets"][0]
            self.assertEqual(d["wav_count"], 1)
            self.assertEqual(d["sofa_count"], 1)
            self.assertEqual(d["junk_files_excluded"], 1)
            self.assertEqual(d["license"], "Apache-2.0")

    def test_head3d_obj_and_anthropometry(self):
        with tempfile.TemporaryDirectory() as td:
            obj = Path(td) / "tetra.obj"
            obj.write_text(
                "v 0 0 0\nv 1 0 0\nv 0 1 0\nv 0 0 1\n"
                "f 1 2 3\nf 1 2 4\nf 1 3 4\nf 2 3 4\n", encoding="utf-8")
            doc, model = head3d.build_mesh_json(obj, preview=100)
            self.assertEqual(doc["vertices"], 4)
            self.assertEqual(doc["faces"], 4)
            self.assertAlmostEqual(doc["surface_area"], (3 + math.sqrt(3)) / 2, places=4)
            self.assertAlmostEqual(doc["volume_estimate"], 1 / 6, places=4)
            svg = Path(td) / "tetra.svg"
            head3d.render_mesh_svg(model, svg)
            self.assertIn("<svg", svg.read_text(encoding="utf-8"))
            csvp = Path(td) / "a.csv"
            csvp.write_text("SubjectID,x1,x2\ns1,1.5,2\ns2,2.5,4\n", encoding="utf-8")
            adoc = head3d.build_anthropometry_json(csvp)
            self.assertEqual(adoc["row_count"], 2)
            self.assertEqual(adoc["rows"][1]["x1"], 2.5)
            self.assertAlmostEqual(adoc["stats"]["x2"]["mean"], 3.0)

    def test_package_excludes_junk_and_is_reproducible(self):
        with tempfile.TemporaryDirectory() as td:
            src = Path(td) / "data"
            (src / "01_SADIE_II_Apache-2.0" / "__MACOSX").mkdir(parents=True)
            ac.write_wav(src / "01_SADIE_II_Apache-2.0" / "a.wav", [_sine(100, 44100, 64)], 44100)
            (src / "01_SADIE_II_Apache-2.0" / "__MACOSX" / "._a.wav").write_bytes(b"junk")
            z1 = Path(td) / "a" / "out.zip"
            z2 = Path(td) / "b" / "out.zip"
            r1 = pkg.package(src, z1, store=True)
            r2 = pkg.package(src, z2, store=True)
            self.assertEqual(r1["zip_sha256"], r2["zip_sha256"])
            self.assertEqual(r1["junk_excluded"], 1)
            with zipfile.ZipFile(z1) as zf:
                names = zf.namelist()
                self.assertIn("PACKAGE_MANIFEST.json", names)
                self.assertIn("01_SADIE_II_Apache-2.0/a.wav", names)
                self.assertFalse(any("__MACOSX" in n for n in names))
                manifest = json.loads(zf.read("PACKAGE_MANIFEST.json"))
                self.assertEqual(manifest["file_count"], 1)
            ext = json.loads(z1.with_suffix(".json").read_text(encoding="utf-8"))
            self.assertEqual(ext["zip"]["sha256"], r1["zip_sha256"])

    def test_sofa_dependency_gate(self):
        import sofa_convert as sofa
        rc = sofa.main(["--check"])
        self.assertIn(rc, (0, 2))


if __name__ == "__main__":
    unittest.main(verbosity=2)
