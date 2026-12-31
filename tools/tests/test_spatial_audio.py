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
import spatial_bench as bench  # noqa: E402
import wav_json as wavjson  # noqa: E402

try:
    import h5py  # type: ignore
    import numpy as np  # type: ignore
    _HAS_H5PY = True
except Exception:  # noqa: BLE001
    _HAS_H5PY = False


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

    def test_ply_mesh_parse(self):
        import struct as st
        with tempfile.TemporaryDirectory() as td:
            ply = Path(td) / "tetra.ply"
            header = (
                "ply\nformat binary_little_endian 1.0\n"
                "element vertex 4\nproperty float x\nproperty float y\nproperty float z\n"
                "element face 4\nproperty list uchar int vertex_indices\nend_header\n"
            ).encode("ascii")
            verts = [(0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1)]
            body = b"".join(st.pack("<3f", *v) for v in verts)
            faces = [(0, 1, 2), (0, 1, 3), (0, 2, 3), (1, 2, 3)]
            for f in faces:
                body += st.pack("<B3i", 3, *f)
            ply.write_bytes(header + body)
            doc, model = head3d.build_mesh_json(ply, preview=100)
            self.assertEqual(doc["mesh_format"], "ply")
            self.assertEqual(doc["vertices"], 4)
            self.assertEqual(doc["faces"], 4)
            self.assertAlmostEqual(doc["surface_area"], (3 + math.sqrt(3)) / 2, places=4)
            self.assertAlmostEqual(doc["volume_estimate"], 1 / 6, places=4)
            svg = Path(td) / "tetra_ply.svg"
            head3d.render_mesh_svg(model, svg)
            self.assertIn("<svg", svg.read_text(encoding="utf-8"))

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
        # 无论依赖是否可用：不存在的 SOFA 不得误报成功
        if rc == 2:
            self.assertEqual(sofa.convert_sofa("x.sofa", "out"), 2)


class LayoutAndBenchTests(unittest.TestCase):
    def test_farthest_selection_and_coverage(self):
        # 8 个立方体角方向 → 选 4 个尾部应覆盖全向、角度稳定
        cands = []
        for az in (45, 135, -135, -45):
            for el in (35.264, -35.264):
                cands.append((az, el))
        picked = hrir.select_farthest_dirs(cands, 4)
        self.assertEqual(len(picked), 4)
        cov = hrir.coverage_stats([(a, e) for a, e in picked], step=10)
        self.assertGreater(cov["mean_deg"], 0)
        self.assertLess(cov["max_deg"], 120)
        self.assertIn("worst_at", cov)
        # 极点重复方位应去重（同一向量只算一个方向）
        pole_dups = [(0, 90, 1), (90, 90, 2), (-90, 90, 3), (0, 90, 4)]
        uniq = hrir.select_farthest_dirs(pole_dups, 32)
        self.assertEqual(len(uniq), 1)

    def test_engine_parametric_helpers(self):
        self.assertAlmostEqual(bench.engine_itd_ms(90.0), 0.6558, places=3)
        self.assertAlmostEqual(bench.engine_itd_ms(0.0), 0.0, places=6)
        self.assertAlmostEqual(bench.engine_itd_ms(180.0), 0.0, places=6)
        ild90 = bench.engine_ild_db(90.0, 48000)
        self.assertGreater(ild90, 8.0)
        self.assertLess(ild90, 16.0)
        self.assertAlmostEqual(bench.engine_ild_db(0.0, 48000), 0.0, places=6)
        freqs = bench._freqs_log()
        fl, fr = bench.engine_direct_mag(freqs, 48000, 0.0, 0.0)
        self.assertEqual(len(fl), len(freqs))
        self.assertLess(max(abs(a - b) for a, b in zip(fl, fr)), 1e-9)
        # 源在右（az=+90）→ 左耳更弱
        l90, r90 = bench.engine_direct_mag(freqs, 48000, 90.0, 0.0)
        self.assertLess(sum(l90), sum(r90))
        # 2026-12-31 标定后的默认参数：远耳 10 dB、低通下限 5000 Hz、后向衰减 0 dB
        self.assertAlmostEqual(bench.engine_far_ear_fc(0.0), 8000.0, places=6)
        self.assertAlmostEqual(bench.engine_far_ear_fc(110.0), 5000.0, places=6)
        self.assertAlmostEqual(bench.engine_far_gain(90.0), 10.0 ** (-10.0 / 20.0), places=6)
        self.assertAlmostEqual(
            bench.engine_far_gain(90.0, {"far_gain_db": 6.0206}), 0.5, places=3)
        fc_p, g_p = bench._pinna_params(90.0, 0.0)
        self.assertAlmostEqual(g_p, 2.2, places=6)

    def test_calibration_evaluator_matches_reference_model(self):
        """无 h5py 闭环：用参考模型自身当实测，标定评估器应给出 0 误差。"""
        freqs = bench._freqs_log()
        fs = 48000
        horiz, spec = [], []
        for az in (-120.0, -60.0, -20.0, 20.0, 60.0, 120.0):
            horiz.append({"az_abs": abs(az), "itd_m": bench.engine_itd_ms(abs(az)),
                          "ild_m": bench.engine_ild_db(az, fs)})
            l_mag, r_mag = bench.engine_direct_mag(freqs, fs, az, 0.0)
            spec.append({"az": az, "el": 0.0,
                         "ml": [20.0 * math.log10(max(v, 1e-12)) for v in l_mag],
                         "mr": [20.0 * math.log10(max(v, 1e-12)) for v in r_mag]})
        sel = [k for k, f in enumerate(freqs) if 4000.0 <= f <= 12000.0]
        caches = {"elev": {}, "pinna": {}, "lp": {}}
        # 幅频分解 _model_spec_db 必须与 engine_direct_mag 一致
        ml, mr = bench._model_spec_db(freqs, fs, 60.0, 10.0, None, caches)
        dl, dr = bench.engine_direct_mag(freqs, fs, 60.0, 10.0)
        self.assertLess(max(abs(a - 20.0 * math.log10(max(v, 1e-12)))
                            for a, v in zip(ml, dl)), 1e-6)
        self.assertLess(max(abs(a - 20.0 * math.log10(max(v, 1e-12)))
                            for a, v in zip(mr, dr)), 1e-6)

        def band(az):
            l_mag, r_mag = bench.engine_direct_mag(freqs, fs, az, 0.0)
            return bench._band_db(
                [20.0 * math.log10(max(l_mag[k], 1e-12)) for k in sel] +
                [20.0 * math.log10(max(r_mag[k], 1e-12)) for k in sel])

        meas = {"fs": fs, "freqs": freqs, "sel_band": sel, "horiz": horiz, "spec": spec,
                "fb_measured": band(0.0) - band(180.0),
                "caches": {"elev": {}, "pinna": {}, "lp": {}}}
        res = bench._eval_dataset(meas, None)
        self.assertLess(res["itd_mae_ms"], 1e-9)
        self.assertLess(res["ild_mae_db"], 1e-9)
        self.assertLess(res["lsd_db"], 1e-6)
        self.assertLess(res["fb_err_db"], 1e-6)

    @unittest.skipUnless(_HAS_H5PY and (bench.DEFAULT_SOURCE / "01_SADIE_II_Apache-2.0").is_dir(),
                         "需要 h5py+numpy 与本地 SADIE 数据")
    def test_oracle_and_param_gap_on_real_data(self):
        with tempfile.TemporaryDirectory() as td:
            out = Path(td) / "oracle.json"
            rc = bench.run_oracle(bench.DEFAULT_SOURCE, out)
            self.assertEqual(rc, 0)
            doc = json.loads(out.read_text(encoding="utf-8"))
            self.assertTrue(doc["pass"])
            self.assertEqual(doc["directions_checked"], 32)
            self.assertLessEqual(doc["max_abs_diff"], 1e-3)
            sofa = (bench.DEFAULT_SOURCE
                    / "01_SADIE_II_Apache-2.0/SOFA_Human_Subjects/H4_HRIR_SOFA/H4_44K_16bit_256tap_FIR_SOFA.sofa")
            if sofa.is_file():
                res = bench.analyze_dataset_param_gap(sofa, bench._freqs_log(), max_lsd_dirs=8)
                self.assertGreater(res["ild"]["mae_db"], 0)
                self.assertIsNotNone(res["spectral_lsd_db"])
                self.assertIsNotNone(res["front_back_4_12k"]["measured_front_minus_rear_db"])


@unittest.skipUnless(_HAS_H5PY, "需要 h5py+numpy 才执行 SOFA 转换回归")
class SofaConvertTests(unittest.TestCase):
    def _make_sofa(self, path, conv="SimpleFreeFieldHRIR", sp_type="spherical", base=12):
        with h5py.File(path, "w") as f:
            f.attrs["SOFAConventions"] = conv
            f.attrs["Title"] = "unit sofa"
            f.attrs["License"] = "unit-test license"
            if sp_type == "spherical":
                sp = np.array([[0, 0, 1.5], [90, 0, 1.5], [270, 0, 1.5], [180, 0, 1.5]], dtype=float)
            else:
                sp = np.array([[1, 0, 0], [0, 1, 0], [0, -1, 0], [-1, 0, 0]], dtype=float)
            ds = f.create_dataset("SourcePosition", data=sp)
            ds.attrs["Type"] = sp_type
            ir = np.zeros((4, 2, 64), dtype=float)
            ir[0, 0, base] = 0.5
            ir[0, 1, base] = 0.5
            ir[1, 0, base] = 1.0   # 源在左（SOFA az=90）：左耳领先
            ir[1, 1, base + 4] = 1.0
            ir[2, 1, base] = 1.0   # 源在右（SOFA az=270）：右耳领先
            ir[2, 0, base + 4] = 1.0
            ir[3, 0, base] = 0.5
            ir[3, 1, base] = 0.5
            f.create_dataset("Data.IR", data=ir)
            f.create_dataset("Data.SamplingRate", data=np.array([48000.0]))

    def test_spherical_conversion_negates_azimuth_and_can_trim(self):
        import sofa_convert as sofa
        with tempfile.TemporaryDirectory() as td:
            sofa_path = Path(td) / "u.sofa"
            out = Path(td) / "prof"
            self._make_sofa(sofa_path)
            res = sofa.convert_sofa(sofa_path, out, taps=32, max_dirs=4, trim_onset=True)
            self.assertIsInstance(res, dict)
            self.assertEqual(res["trim_offset"], 4)
            self.assertEqual(res["source_position_type"], "spherical")
            man = json.loads((out / "manifest.json").read_text(encoding="utf-8"))
            self.assertEqual(man["taps"], 32)
            by_az = {round(d["az"], 1): d for d in man["directions"]}
            self.assertIn(-90.0, by_az)   # SOFA +90（左）→ AuraDSP -90
            self.assertIn(90.0, by_az)
            w = ac.read_wav(out / by_az[-90.0]["file"])
            # base 12 - trim 4 = 8：左耳先到；右耳晚 4 采样
            self.assertAlmostEqual(w["samples"][0][8], 1.0, places=3)
            self.assertAlmostEqual(w["samples"][1][12], 1.0, places=3)
            txt = (out / "README.txt").read_text(encoding="utf-8")
            self.assertIn("unit-test license", txt)
            prof = ac.load_profile_dir(out)
            analysis = hrir.analyze_profile(prof)
            self.assertTrue(analysis["summary"]["side_check_all_ok"])

    def test_cartesian_positions_and_bir_refusal(self):
        import sofa_convert as sofa
        with tempfile.TemporaryDirectory() as td:
            sofa_path = Path(td) / "cart.sofa"
            self._make_sofa(sofa_path, sp_type="cartesian", base=0)
            res = sofa.convert_sofa(sofa_path, Path(td) / "p1", taps=16, max_dirs=4)
            self.assertEqual(res["source_position_type"], "cartesian")
            prof = ac.load_profile_dir(Path(td) / "p1")
            self.assertEqual(prof["count"], 4)
            # 左源（SOFA az=90）应映射成 AuraDSP az=-90
            self.assertIn(-90.0, [round(d["az"], 1) for d in prof["directions"]])

            brir = Path(td) / "brir.sofa"
            self._make_sofa(brir, conv="SingleRoomSRIR", base=0)
            self.assertEqual(sofa.convert_sofa(brir, Path(td) / "p2"), 3)
            forced = sofa.convert_sofa(brir, Path(td) / "p3", taps=16, max_dirs=4, allow_bir=True)
            self.assertIsInstance(forced, dict)


if __name__ == "__main__":
    unittest.main(verbosity=2)
