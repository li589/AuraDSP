#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""abx_bench.py — 空间音效 ABX 盲听工具（刺激渲染 / 终端 ABX / 统计报告）。

子命令：
  render  用两版引擎 DLL（A=旧参数、B=标定后）离线渲染 7.1 单声道声源的双耳 WAV
          刺激对（方向 × 素材），RMS 响度对齐，输出 manifest.json + cues/*.wav。
  test    终端 ABX 测试：随机均衡 A/B 为 X，强制二选一，记录反应时与正确性；
          --dry-run 不发声、随机作答（仅用于验证流程，结果标记 dry_run）。
  report  汇总一个或多个结果 JSON：二项检验（单侧 p）、Wilson 95% CI、d′，
          输出 Markdown 表（可写入文件）。

设计约束：
  - 仅标准库；Windows 播放用 winsound，按键用 msvcrt；其他平台请用 --dry-run 或
    在 Windows 上运行 test。
  - 引擎通过 ctypes 离线调用（与 smoke 相同的 auradsp_create/process/set_param），
    8 声道输入只激活一个声道，spatial.output=1 取前两声道双耳输出。
  - 刺激只体现「参数化直达声模型」差异：room=0、autogain=0、mix=1、width=1、
    center=1、motion=0、hrtf=0；A/B 各自只在渲染阶段使用对应 DLL。
  - 结果里的 A/B 映射只写在 manifest：A=旧参数引擎，B=标定后引擎；受试界面只见 A/B/X。

用法：
  python tools/run.py spatial-abx render
  python tools/run.py spatial-abx test --listener owner --trials 20
  python tools/run.py spatial-abx test --dry-run --trials 8 --out .tmp/abx_dry.json
  python tools/run.py spatial-abx report --results tools/data/spatial_audio/abx/results
"""
from __future__ import annotations

import argparse
import ctypes
import datetime
import hashlib
import json
import math
import os
import random
import sys
import time
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
if str(ROOT / "test") not in sys.path:
    sys.path.insert(0, str(ROOT / "test"))
import audio_common as ac  # noqa: E402
import engine_artifact as EA  # noqa: E402

DATA_DIR = ROOT / "tools" / "data" / "spatial_audio" / "abx"
DEFAULT_MANIFEST = DATA_DIR / "manifest.json"
DEFAULT_OLD_ENGINE = DATA_DIR / "engine_old" / "auradsp_engine.dll"
DEFAULT_RESULTS_DIR = DATA_DIR / "results"

SR = 48000
BLOCK = 512
PRE_S = 0.15
POST_S = 0.15
DURATION_S = 1.6
RMS_TARGET = 0.1

# 方向（7.1 默认布局，channels.count=8）：声道号 → 引擎方位（az<0=左）
DIRECTIONS = [
    {"key": "c0", "az": 0.0, "ch": 2, "channels": 8, "label": "正前 0°"},
    {"key": "fl30", "az": -30.0, "ch": 0, "channels": 8, "label": "左前 -30°"},
    {"key": "sl110", "az": -110.0, "ch": 4, "channels": 8, "label": "左环绕 -110°"},
    {"key": "bl150", "az": -150.0, "ch": 6, "channels": 8, "label": "左后 -150°"},
]
MATERIALS = [
    ("pink", "粉噪"),
    ("white", "白噪"),
    ("burst", "宽带短脉冲"),
]
DEFAULT_SESSION = ["fl30_pink", "sl110_pink", "bl150_pink"]


# --------------------------------------------------------------------------
# 引擎封装（离线渲染）
# --------------------------------------------------------------------------
class AbxEngine:
    def __init__(self, path):
        self.path = Path(path)
        if not self.path.is_file():
            raise FileNotFoundError(f"引擎 DLL 不存在: {self.path}")
        self.sha256 = ac.sha256_file(self.path)
        self.dll = ctypes.CDLL(str(self.path))
        self.dll.auradsp_create.restype = ctypes.c_void_p
        self.dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
        self.dll.auradsp_process.argtypes = [
            ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
            ctypes.POINTER(ctypes.c_float), ctypes.c_int]
        self.dll.auradsp_set_param.restype = ctypes.c_int
        self.dll.auradsp_set_param.argtypes = [
            ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]
        self.dll.auradsp_destroy.argtypes = [ctypes.c_void_p]

    def _set_int(self, h, name, value):
        v = ctypes.c_int32(int(value))
        rc = self.dll.auradsp_set_param(h, name, ctypes.byref(v), 4)
        if rc != 0:
            raise RuntimeError(f"set_param {name.decode()}={value} rc={rc}")

    def _set_float(self, h, name, value):
        v = ctypes.c_float(float(value))
        rc = self.dll.auradsp_set_param(h, name, ctypes.byref(v), 4)
        if rc != 0:
            raise RuntimeError(f"set_param {name.decode()}={value} rc={rc}")

    def render(self, mono, channel=0, channels=8, sample_rate=SR):
        """单声道 mono 送入 channel（其余声道置零）→ 双耳 (L,R,other_max)。"""
        h = self.dll.auradsp_create(float(sample_rate), BLOCK)
        if not h:
            raise RuntimeError("auradsp_create 失败")
        try:
            self._set_int(h, b"channels.count", channels)
            self._set_int(h, b"channels.mode", 0)
            self._set_int(h, b"spatial.enable", 1)
            self._set_int(h, b"spatial.binaural", 1)
            self._set_float(h, b"spatial.room", 0.0)
            self._set_float(h, b"spatial.mix", 1.0)
            self._set_float(h, b"spatial.width", 1.0)
            self._set_float(h, b"spatial.center", 1.0)
            self._set_float(h, b"spatial.outgain", 0.0)
            self._set_int(h, b"spatial.autogain", 0)
            self._set_int(h, b"spatial.motion", 0)
            self._set_int(h, b"spatial.output", 1)
            self._set_int(h, b"spatial.hrtf", 0)
            inbuf = (ctypes.c_float * (BLOCK * channels))()
            outbuf = (ctypes.c_float * (BLOCK * channels))()
            left, right = [], []
            other_max = 0.0
            total = len(mono)
            for off in range(0, total, BLOCK):
                n = min(BLOCK, total - off)
                ctypes.memset(inbuf, 0, ctypes.sizeof(inbuf))
                for i in range(n):
                    inbuf[i * channels + channel] = mono[off + i]
                self.dll.auradsp_process(h, inbuf, outbuf, n)
                for i in range(n):
                    base = i * channels
                    left.append(float(outbuf[base]))
                    right.append(float(outbuf[base + 1]))
                    for c in range(2, channels):
                        v = abs(float(outbuf[base + c]))
                        if v > other_max:
                            other_max = v
            return left, right, other_max
        finally:
            self.dll.auradsp_destroy(h)


# --------------------------------------------------------------------------
# 刺激生成（确定性）
# --------------------------------------------------------------------------
def gen_signal(material, frames, sr=SR, seed=1):
    """生成宽带单声道素材（返回峰值 0.25 的列表）。"""
    rng = random.Random(seed)
    if material == "white":
        x = [rng.uniform(-1.0, 1.0) for _ in range(frames)]
    elif material == "pink":
        b = [0.0] * 7
        x = []
        for _ in range(frames):
            w = rng.uniform(-1.0, 1.0)
            b[0] = 0.99886 * b[0] + w * 0.0555179
            b[1] = 0.99332 * b[1] + w * 0.0750759
            b[2] = 0.96900 * b[2] + w * 0.1538520
            b[3] = 0.86650 * b[3] + w * 0.3104856
            b[4] = 0.55000 * b[4] + w * 0.5329522
            b[5] = -0.7616 * b[5] - w * 0.0168980
            v = b[0] + b[1] + b[2] + b[3] + b[4] + b[5] + b[6] + w * 0.5362
            b[6] = w * 0.115926
            x.append(v)
    elif material == "burst":
        x = [0.0] * frames
        period = int(0.25 * sr)
        burst_n = int(0.06 * sr)
        ramp = max(1, int(0.005 * sr))
        t = int(0.03 * sr)
        while t + burst_n <= frames:
            for k in range(burst_n):
                g = 1.0
                if k < ramp:
                    g = k / ramp
                elif k >= burst_n - ramp:
                    g = (burst_n - k) / ramp
                x[t + k] = rng.uniform(-1.0, 1.0) * g
            t += period
    else:
        raise ValueError(f"未知素材类型: {material}")
    if material in ("white", "pink"):
        nf = max(1, int(0.010 * sr))
        for i in range(nf):
            w = 0.5 - 0.5 * math.cos(math.pi * i / nf)
            x[i] *= w
            x[-1 - i] *= w
    peak = max((abs(v) for v in x), default=0.0)
    if peak <= 0.0:
        raise RuntimeError(f"素材 {material} 为空")
    scale = 0.25 / peak
    return [v * scale for v in x]


def build_stimulus(material, duration_s=DURATION_S, sr=SR, seed=1):
    """返回 (带前后静音的单声道列表, 活动区起点, 活动区终点)。"""
    n = int(round(duration_s * sr))
    lead = int(round(PRE_S * sr))
    trail = int(round(POST_S * sr))
    core = gen_signal(material, n, sr, seed)
    return [0.0] * lead + core + [0.0] * trail, lead, lead + n


def _dual_rms(left, right, start=0, end=None):
    end = len(left) if end is None else end
    n = max(1, end - start)
    acc = 0.0
    for i in range(start, end):
        acc += left[i] * left[i] + right[i] * right[i]
    return math.sqrt(acc / (2.0 * n))


def _scale_channels(left, right, gain):
    return [v * gain for v in left], [v * gain for v in right]


def _fade_active(channel, start, end, sr=SR):
    """仅在活动区首尾加 5 ms 淡入淡出（防止参数化滤波后的瞬态 click）。"""
    out = list(channel)
    nf = min(int(0.005 * sr), max(1, (end - start) // 4))
    for i in range(nf):
        w = 0.5 - 0.5 * math.cos(math.pi * i / nf)
        out[start + i] *= w
        out[end - 1 - i] *= w
    return out


def condition_id(direction_key, material):
    return f"{direction_key}_{material}"


def list_conditions():
    out = []
    for d in DIRECTIONS:
        for mat, mat_label in MATERIALS:
            out.append({
                "id": condition_id(d["key"], mat),
                "direction": d["key"],
                "az": d["az"],
                "channel": d["ch"],
                "channels": d["channels"],
                "label": f"{d['label']} · {mat_label}",
                "material": mat,
            })
    return out


# --------------------------------------------------------------------------
# render：刺激渲染 + manifest
# --------------------------------------------------------------------------
def render_cues(out_dir, engine_a, engine_b, duration_s=DURATION_S, sample_rate=SR,
                seed=20261231, rms_target=RMS_TARGET, allow_identical=False,
                log=print):
    out_dir = Path(out_dir)
    cues_dir = out_dir / "cues"
    cues_dir.mkdir(parents=True, exist_ok=True)
    if engine_a.sha256 == engine_b.sha256 and not allow_identical:
        raise SystemExit("引擎 A/B 的 SHA-256 相同——ABX 无意义。请用 --engine-a 指定旧版 DLL，"
                         "或仅在流水线自检时加 --allow-identical。")
    conditions = []
    for c in list_conditions():
        cid = c["id"]
        stim_seed = seed + (int(hashlib.sha256(cid.encode("utf-8")).hexdigest()[:8], 16) % 100000)
        mono, s0, s1 = build_stimulus(c["material"], duration_s, sample_rate, stim_seed)
        entry = dict(c)
        entry["files"] = {}
        entry["rms"] = {}
        entry["peak"] = {}
        entry["sha256"] = {}
        for label, eng in (("A", engine_a), ("B", engine_b)):
            left, right, other_max = eng.render(
                mono, channel=c["channel"], channels=c["channels"], sample_rate=sample_rate)
            if len(left) != len(mono):
                raise RuntimeError(f"{cid}.{label}: 输出长度 {len(left)} != 输入 {len(mono)}")
            if other_max > 1e-5:
                raise RuntimeError(f"{cid}.{label}: 非前两声道输出非零 max={other_max:.3g}")
            rms_before = _dual_rms(left, right, s0, s1)
            if rms_before <= 1e-9:
                raise RuntimeError(f"{cid}.{label}: 输出静音")
            gain = rms_target / rms_before
            left, right = _scale_channels(left, right, gain)
            # 活动区首尾 5 ms 淡变（前后静音段不受影响）
            left = _fade_active(left, s0, s1, sample_rate)
            right = _fade_active(right, s0, s1, sample_rate)
            rms_after = _dual_rms(left, right, s0, s1)
            peak = max(max(abs(v) for v in left), max(abs(v) for v in right))
            rel = f"cues/{cid}.{label}.wav"
            ac.write_wav(out_dir / rel, [left, right], sample_rate, bits=16, fmt="pcm")
            entry["files"][label] = rel
            entry["rms"][label] = round(rms_after, 5)
            entry["peak"][label] = round(peak, 4)
            entry["sha256"][label] = ac.sha256_file(out_dir / rel)
        conditions.append(entry)
        log(f"  {cid:<14} az={c['az']:>6.1f}° rms A/B={entry['rms']['A']:.3f}/{entry['rms']['B']:.3f} "
            f"peak={max(entry['peak']['A'], entry['peak']['B']):.3f}")
    manifest = {
        "schema": 1,
        "generator": "tools/gen/spatial_audio/abx_bench.py render",
        "created": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "sample_rate": sample_rate,
        "duration_s": duration_s,
        "pre_s": PRE_S,
        "post_s": POST_S,
        "rms_target": rms_target,
        "seed": seed,
        "engines": {
            "A": {"variant": "old_params", "path": str(engine_a.path),
                  "sha256": engine_a.sha256},
            "B": {"variant": "calibrated_params", "path": str(engine_b.path),
                  "sha256": engine_b.sha256},
        },
        "engine_params": {
            "channels.count": 8, "spatial.binaural": 1, "spatial.room": 0.0,
            "spatial.mix": 1.0, "spatial.width": 1.0, "spatial.center": 1.0,
            "spatial.autogain": 0, "spatial.motion": 0, "spatial.output": 1,
            "spatial.hrtf": 0,
        },
        "directions": DIRECTIONS,
        "materials": [{"key": k, "label": v} for k, v in MATERIALS],
        "conditions": conditions,
        "default_session": [c for c in DEFAULT_SESSION if any(x["id"] == c for x in conditions)],
        "default_trials": 20,
    }
    ac.write_json(out_dir / "manifest.json", manifest)
    return manifest


# --------------------------------------------------------------------------
# 统计
# --------------------------------------------------------------------------
def binom_sf(k, n, p=0.5):
    """P(X >= k)，X ~ Binomial(n, p) 单侧精确检验。"""
    if n <= 0:
        return 1.0
    k = max(0, min(n, int(k)))
    total = 0.0
    for i in range(k, n + 1):
        total += math.comb(n, i) * (p ** i) * ((1.0 - p) ** (n - i))
    return min(1.0, max(0.0, total))


def wilson_ci(k, n, z=1.959963984540054):
    if n <= 0:
        return (0.0, 1.0)
    p = k / n
    denom = 1.0 + z * z / n
    centre = p + z * z / (2.0 * n)
    half = z * math.sqrt(p * (1.0 - p) / n + z * z / (4.0 * n * n))
    return (max(0.0, (centre - half) / denom), min(1.0, (centre + half) / denom))


def _norm_cdf(x):
    return 0.5 * (1.0 + math.erf(x / math.sqrt(2.0)))


def norm_ppf(p):
    lo, hi = -10.0, 10.0
    for _ in range(80):
        mid = 0.5 * (lo + hi)
        if _norm_cdf(mid) < p:
            lo = mid
        else:
            hi = mid
    return 0.5 * (lo + hi)


def abx_dprime(acc):
    """ABX 等方差模型：P(correct)=Φ(d′/√2) ⇒ d′=√2·Φ⁻¹(acc)。"""
    p = min(max(float(acc), 1e-6), 1.0 - 1e-6)
    return math.sqrt(2.0) * norm_ppf(p)


def stats_block(records):
    n = len(records)
    k = sum(1 for r in records if r.get("correct"))
    acc = k / n if n else 0.0
    p = binom_sf(k, n) if n else 1.0
    lo, hi = wilson_ci(k, n)
    rts = [r["rt_ms"] for r in records if r.get("rt_ms") is not None]
    return {
        "n": n, "correct": k,
        "accuracy": round(acc, 4),
        "p_value_one_sided": round(p, 5),
        "ci95": [round(lo, 4), round(hi, 4)],
        "d_prime": round(abx_dprime(acc), 3) if n else None,
        "mean_rt_ms": round(sum(rts) / len(rts), 1) if rts else None,
        "significant_0_05": bool(n > 0 and p < 0.05),
    }


def summarize_trials(trials):
    conds = {}
    for r in trials:
        conds.setdefault(r["condition"], []).append(r)
    return {
        "overall": stats_block(trials),
        "conditions": {cid: stats_block(recs) for cid, recs in sorted(conds.items())},
    }


# --------------------------------------------------------------------------
# test：ABX 会话
# --------------------------------------------------------------------------
def build_trials(condition_ids, trials_per_condition, seed):
    """按条件均衡（A/B 各半）并打乱顺序，返回 [{'condition','x'}]。"""
    rng = random.Random(seed)
    trials = []
    for cid in condition_ids:
        n = int(trials_per_condition)
        xs = ["A"] * (n // 2) + ["B"] * (n - n // 2)
        rng.shuffle(xs)
        for x in xs:
            trials.append({"condition": cid, "x": x})
    rng.shuffle(trials)
    return trials


def _play_winsound(path):
    import winsound
    winsound.PlaySound(str(path), winsound.SND_FILENAME)


class _KeyReader:
    def __init__(self):
        self._msvcrt = None
        if os.name == "nt":
            import msvcrt
            self._msvcrt = msvcrt
        elif not sys.stdin.isatty():
            raise RuntimeError("非交互终端无法按键；请在交互终端运行或用 --dry-run")

    def get(self):
        if self._msvcrt is not None:
            ch = self._msvcrt.getwch()
            if ch in ("\x00", "\xe0"):
                self._msvcrt.getwch()
                return ""
            return ch.lower()
        line = sys.stdin.readline()
        if not line:
            return "q"
        return line.strip()[:1].lower()


def run_session(manifest, manifest_path=None, condition_ids=None, trials_per_condition=None,
                listener="listener", seed=None, out_path=None, practice=0,
                dry_run=False, player=None, key_reader=None, auto_play=True,
                gap_s=0.25, log=print):
    """执行 ABX 会话并写结果 JSON；返回结果 dict。"""
    manifest = dict(manifest)
    base_dir = Path(manifest_path).resolve().parent if manifest_path else Path(".")
    cond_map = {c["id"]: c for c in manifest["conditions"]}
    if condition_ids is None:
        condition_ids = manifest.get("default_session") or list(cond_map)[:3]
    missing = [c for c in condition_ids if c not in cond_map]
    if missing:
        raise SystemExit(f"manifest 中不存在条件: {missing}")
    if trials_per_condition is None:
        trials_per_condition = int(manifest.get("default_trials", 20))
    if seed is None:
        seed = random.SystemRandom().randint(1, 2 ** 31 - 1)
    started = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")

    mode = "dry_run" if dry_run else "human"
    rng = random.Random(seed ^ 0x5A17)
    if dry_run:
        player = lambda p: None  # noqa: E731
        key_reader = None
    else:
        if player is None:
            if os.name != "nt":
                raise SystemExit("交互播放目前仅支持 Windows（winsound）；其他平台请用 --dry-run")
            player = _play_winsound
        if key_reader is None:
            key_reader = _KeyReader()

    def cue_path(cid, label):
        rel = cond_map[cid]["files"][label]
        return base_dir / rel

    # 练习轮（带反馈，不计入结果）
    if practice > 0 and not dry_run:
        first = condition_ids[0]
        log(f"\n=== 练习 {practice} 题（不记录；会提示正确答案） ===")
        for t in build_trials([first], practice, seed ^ 0x5EED):
            cid = t["condition"]
            c = cond_map[cid]
            x = t["x"]
            log(f"\n[练习] {c['label']}")
            for label in ("A", "B", "X"):
                player(cue_path(cid, x if label == "X" else label))
                time.sleep(gap_s)
            while True:
                k = key_reader.get()
                if k in ("1", "2"):
                    resp = "A" if k == "1" else "B"
                    log(("  正确！" if resp == x else "  错误。") + f" X 是 {x}")
                    break
                if k == "q":
                    log("练习中止。")
                    return None
                if k in ("a", "b"):
                    player(cue_path(cid, k.upper()))
                    time.sleep(gap_s)

    trials = build_trials(condition_ids, trials_per_condition, seed)
    total = len(trials)
    records = []
    aborted = False
    log(f"\n=== ABX 会话：{listener} · {total} 题 · 条件 {condition_ids} · seed={seed} ===")
    log("每題会依次播放 A、B、X；之后可按 a/b/x 重放，按 1 表示 X=A、2 表示 X=B，q 中止。")
    for idx, t in enumerate(trials, 1):
        cid = t["condition"]
        c = cond_map[cid]
        x = t["x"]
        if dry_run:
            resp = rng.choice(["A", "B"])
            records.append({"index": idx, "condition": cid, "x": x, "response": resp,
                            "correct": resp == x, "rt_ms": None})
            continue
        log(f"\n[{idx}/{total}] {c['label']}")
        t_x = None
        if auto_play:
            player(cue_path(cid, "A"))
            time.sleep(gap_s)
            player(cue_path(cid, "B"))
            time.sleep(gap_s)
            player(cue_path(cid, x))
            t_x = time.perf_counter()
        while True:
            k = key_reader.get()
            if not k:
                continue
            if k == "q":
                aborted = True
                break
            if k in ("a", "b", "x"):
                label = x if k == "x" else k.upper()
                player(cue_path(cid, label))
                time.sleep(gap_s)
                if k == "x":
                    t_x = time.perf_counter()
                continue
            if k in ("1", "2"):
                resp = "A" if k == "1" else "B"
                rt_ms = None if t_x is None else int(round((time.perf_counter() - t_x) * 1000.0))
                ok = resp == x
                records.append({"index": idx, "condition": cid, "x": x, "response": resp,
                                "correct": ok, "rt_ms": rt_ms})
                log(f"  → 选择 X={resp}（{'正确' if ok else '错误'}）")
                break
        if aborted:
            log(f"已中止：完成 {len(records)}/{total} 题。")
            break
    finished = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
    doc = {
        "schema": 1,
        "tool": "spatial-abx",
        "generator": "tools/gen/spatial_audio/abx_bench.py test",
        "mode": mode,
        "listener": listener,
        "started": started,
        "finished": finished,
        "manifest": str(manifest_path) if manifest_path else None,
        "manifest_sha256": ac.sha256_file(manifest_path) if manifest_path and Path(manifest_path).is_file() else None,
        "conditions": list(condition_ids),
        "trials_per_condition": int(trials_per_condition),
        "seed": seed,
        "practice": int(practice),
        "aborted": aborted,
        "trials": records,
        "summary": summarize_trials(records),
    }
    if out_path:
        out_path = Path(out_path)
        ac.write_json(out_path, doc)
        log(f"结果已保存: {out_path}")
    return doc


# --------------------------------------------------------------------------
# report：Markdown 汇总
# --------------------------------------------------------------------------
def _fmt_pct(x):
    return f"{100.0 * x:.1f}%"


def _verdict(st):
    if st["n"] == 0:
        return "—"
    return "可闻 (p<0.05)" if st["significant_0_05"] else "未达显著"


def _summary_row(name, mode, cond, st):
    lo, hi = st["ci95"]
    rt = "—" if st["mean_rt_ms"] is None else f"{st['mean_rt_ms']:.0f} ms"
    return (f"| {name} | {mode} | {cond} | {st['n']} | {st['correct']} | {_fmt_pct(st['accuracy'])} | "
            f"{_fmt_pct(lo)}–{_fmt_pct(hi)} | {st['p_value_one_sided']:.4f} | "
            f"{st['d_prime']:.2f} | {rt} | {_verdict(st)} |")


def render_report_md(result_docs, include_dry_run=False):
    lines = [
        "| 受试者 | 模式 | 条件 | n | 正确 | 正确率 | 95% CI | p(单侧) | d′ | 平均反应时 | 判定 |",
        "| :--- | :--- | :--- | ---: | ---: | ---: | :---: | ---: | ---: | ---: | :--- |",
    ]
    used = []
    skipped = 0
    for doc in result_docs:
        is_dry = doc.get("mode") == "dry_run"
        if is_dry and not include_dry_run:
            skipped += 1
            continue
        used.append(doc)
        name = doc.get("listener", "?")
        mode = "dry-run" if is_dry else "human"
        summ = doc.get("summary") or summarize_trials(doc.get("trials", []))
        lines.append(_summary_row(name, mode, "**总体**", summ["overall"]))
        for cid, st in summ.get("conditions", {}).items():
            lines.append(_summary_row(name, mode, cid, st))
    if not used:
        lines.append("| — | — | — | 0 | 0 | — | — | — | — | — | 无可用结果 |")
        return "\n".join(lines) + (f"\n\n（已跳过 {skipped} 个 dry-run 结果）" if skipped else "")
    # 跨受试者合并（仅 same manifest 有意义，这里按条件名直接合并）
    pooled = []
    for doc in used:
        pooled.extend(doc.get("trials", []))
    ps = summarize_trials(pooled)
    lines.append(_summary_row("**合并**", f"{len(used)} 份", "**总体**", ps["overall"]))
    for cid, st in ps["conditions"].items():
        lines.append(_summary_row("**合并**", f"{len(used)} 份", cid, st))
    if skipped:
        lines.append("")
        lines.append(f"（已跳过 {skipped} 个 dry-run 结果）")
    lines.append("")
    lines.append("判读：单侧精确二项检验 vs p=0.5；20 题需 ≥15 正确（p≈0.021）才达 p<0.05；"
                 "p≥0.05 只表示未达显著，不等于证明无差异。")
    return "\n".join(lines)


# --------------------------------------------------------------------------
# CLI
# --------------------------------------------------------------------------
def _resolve_engine_default_b():
    p = EA.engine_lib_path()
    return p


def cmd_render(args):
    out_dir = Path(args.out)
    engine_a = AbxEngine(args.engine_a or DEFAULT_OLD_ENGINE)
    b_path = args.engine_b or _resolve_engine_default_b()
    if not b_path:
        raise SystemExit("找不到当前引擎 DLL，请用 --engine-b 指定")
    engine_b = AbxEngine(b_path)
    print(f"引擎 A（旧参数）: {engine_a.path}\n  sha256 {engine_a.sha256}")
    print(f"引擎 B（标定后）: {engine_b.path}\n  sha256 {engine_b.sha256}")
    manifest = render_cues(out_dir, engine_a, engine_b, duration_s=args.duration,
                           sample_rate=args.rate, seed=args.seed, rms_target=args.rms,
                           allow_identical=args.allow_identical,
                           log=(lambda *a, **k: None) if args.quiet else print)
    print(json.dumps({"manifest": str(out_dir / "manifest.json"),
                      "conditions": len(manifest["conditions"]),
                      "default_session": manifest["default_session"]}, ensure_ascii=False))
    return 0


def cmd_test(args):
    manifest_path = Path(args.manifest)
    if not manifest_path.is_file():
        raise SystemExit(f"manifest 不存在: {manifest_path}\n请先运行 spatial-abx render")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    conds = args.conditions.split(",") if args.conditions else None
    if conds:
        conds = [c.strip() for c in conds if c.strip()]
    out_path = Path(args.out) if args.out else (
        DEFAULT_RESULTS_DIR /
        f"{args.listener}_{datetime.datetime.now().strftime('%Y%m%d_%H%M%S')}.json")
    doc = run_session(manifest, manifest_path=manifest_path, condition_ids=conds,
                      trials_per_condition=args.trials, listener=args.listener,
                      seed=args.seed, out_path=out_path, practice=args.practice,
                      dry_run=args.dry_run, auto_play=not args.no_auto_play, gap_s=args.gap)
    if doc is None:
        return 1
    print("\n" + render_report_md([doc], include_dry_run=args.dry_run))
    return 0


def _collect_result_files(items):
    files = []
    for item in items:
        p = Path(item)
        if p.is_dir():
            files.extend(sorted(p.glob("*.json")))
        elif p.is_file():
            files.append(p)
    return files


def cmd_report(args):
    items = args.results or [str(DEFAULT_RESULTS_DIR)]
    files = _collect_result_files(items)
    docs = []
    for f in files:
        try:
            d = json.loads(f.read_text(encoding="utf-8"))
        except Exception as exc:  # noqa: BLE001
            print(f"跳过无法解析的 {f}: {exc}", file=sys.stderr)
            continue
        if d.get("tool") != "spatial-abx":
            continue
        d["_file"] = str(f)
        docs.append(d)
    md = render_report_md(docs, include_dry_run=args.include_dry_run)
    print(md)
    if args.out:
        Path(args.out).parent.mkdir(parents=True, exist_ok=True)
        Path(args.out).write_text(md + "\n", encoding="utf-8")
        print(f"\n已写入 {args.out}")
    return 0


def main(argv=None):
    ap = argparse.ArgumentParser(description="空间音效 ABX 盲听：渲染 / 测试 / 报告")
    sub = ap.add_subparsers(dest="cmd", required=True)

    r = sub.add_parser("render", help="渲染 A/B 刺激对与 manifest")
    r.add_argument("--out", default=str(DATA_DIR))
    r.add_argument("--engine-a", default=None, help="旧参数引擎 DLL（默认 tools/data/.../engine_old/auradsp_engine.dll）")
    r.add_argument("--engine-b", default=None, help="标定后引擎 DLL（默认当前仓库引擎产物）")
    r.add_argument("--duration", type=float, default=DURATION_S)
    r.add_argument("--rate", type=int, default=SR)
    r.add_argument("--seed", type=int, default=20261231)
    r.add_argument("--rms", type=float, default=RMS_TARGET)
    r.add_argument("--allow-identical", action="store_true", help="允许 A/B 为同一 DLL（仅流水线自检）")
    r.add_argument("--quiet", action="store_true")

    t = sub.add_parser("test", help="终端 ABX 测试")
    t.add_argument("--manifest", default=str(DEFAULT_MANIFEST))
    t.add_argument("--listener", default="listener")
    t.add_argument("--conditions", default=None, help="逗号分隔的条件 id（默认 manifest.default_session）")
    t.add_argument("--trials", type=int, default=None, help="每条件题数（默认 manifest.default_trials=20）")
    t.add_argument("--seed", type=int, default=None)
    t.add_argument("--out", default=None)
    t.add_argument("--practice", type=int, default=0)
    t.add_argument("--gap", type=float, default=0.25)
    t.add_argument("--no-auto-play", action="store_true")
    t.add_argument("--dry-run", action="store_true", help="不发声、随机作答（仅验证流程，结果标 dry_run）")

    p = sub.add_parser("report", help="汇总结果 JSON 为 Markdown 表")
    p.add_argument("--results", nargs="*", default=None, help="结果 JSON 或目录（默认 results 目录）")
    p.add_argument("--out", default=None, help="写入 Markdown 文件")
    p.add_argument("--include-dry-run", action="store_true")

    args = ap.parse_args(argv)
    if args.cmd == "render":
        return cmd_render(args)
    if args.cmd == "test":
        return cmd_test(args)
    if args.cmd == "report":
        return cmd_report(args)
    return 1


if __name__ == "__main__":
    sys.exit(main())
