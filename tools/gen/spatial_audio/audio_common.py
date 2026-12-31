#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""audio_common.py — 空间音频工具套件共享库（纯标准库，无第三方依赖）。

提供：
- WAV 头探测 / 完整读取 / 写出（PCM 8/16/24/32、IEEE float 32/64）
- radix-2 FFT 与幅度谱
- HRTF profile（manifest.json 目录）校验与 AHR1 二进制读写
- ITD / ILD / 起始延迟等双耳测量
- 通用 JSON / SVG 小工具

不注册进 tools/registry.json：被 tools/gen/spatial_audio/ 下各 CLI import。
"""
from __future__ import annotations

import cmath
import hashlib
import json
import math
import struct
from pathlib import Path

AHR1_MAGIC = b"AHR1"
AHR1_VERSION = 1
MAX_DIRECTIONS = 32
MIN_TAPS = 8
MAX_TAPS = 128
WAV_READ_LIMIT_BYTES = 512 * 1024 * 1024  # 单文件 512MB 上限，防止误读巨型文件


# --------------------------------------------------------------------------
# WAV：探测（只读头）
# --------------------------------------------------------------------------
class WavError(ValueError):
    pass


def probe_wav(path):
    """只读 RIFF 头，返回格式元数据（不读 data 区）。

    返回 dict: path/bytes/channels/sample_rate/bits/format/frames/duration_ms/
    data_offset/data_bytes
    """
    path = Path(path)
    size = path.stat().st_size
    with path.open("rb") as f:
        riff = f.read(12)
        if len(riff) < 12 or riff[0:4] != b"RIFF" or riff[8:12] != b"WAVE":
            raise WavError(f"不是 RIFF/WAVE 文件: {path}")
        fmt = None
        data_size = None
        data_offset = None
        while True:
            hdr = f.read(8)
            if len(hdr) < 8:
                break
            cid = hdr[0:4]
            csz = struct.unpack("<I", hdr[4:8])[0]
            if cid == b"fmt ":
                body = f.read(csz)
                if len(body) < 16:
                    raise WavError(f"fmt 块过短: {path}")
                tag, ch, rate, _byte_rate, _align, bits = struct.unpack(
                    "<HHIIHH", body[:16])
                if tag == 0xFFFE and len(body) >= 40:
                    # WAVE_FORMAT_EXTENSIBLE：子格式 GUID 前 2 字节即真实 tag
                    tag = struct.unpack("<H", body[24:26])[0]
                fmt = (tag, ch, rate, bits)
                if csz & 1:
                    f.seek(1, 1)
            elif cid == b"data":
                data_offset = f.tell()
                data_size = min(csz, max(0, size - data_offset))
                break
            else:
                f.seek(csz + (csz & 1), 1)
    if fmt is None or data_offset is None:
        raise WavError(f"WAV 缺少 fmt/data 块: {path}")
    tag, ch, rate, bits = fmt
    if tag == 1:
        fmt_name = "pcm"
        if bits not in (8, 16, 24, 32):
            raise WavError(f"不支持的 PCM 位深 {bits}: {path}")
    elif tag == 3:
        fmt_name = "float"
        if bits not in (32, 64):
            raise WavError(f"不支持的 float 位深 {bits}: {path}")
    else:
        raise WavError(f"不支持的 WAV 编码 tag=0x{tag:04x}: {path}")
    if ch < 1 or rate < 1:
        raise WavError(f"非法声道/采样率: {path}")
    frame_bytes = (bits // 8) * ch
    frames = data_size // frame_bytes if frame_bytes else 0
    return {
        "path": str(path),
        "bytes": size,
        "channels": ch,
        "sample_rate": rate,
        "bits": bits,
        "format": fmt_name,
        "frames": frames,
        "duration_ms": round(frames * 1000.0 / rate, 3),
        "data_offset": data_offset,
        "data_bytes": data_size,
    }


def _decode_pcm(raw, bits, channels, frames, unsigned8=True):
    n = frames * channels
    if bits == 8:
        vals = struct.unpack("<%dB" % n, raw[:n])
        scale = 128.0
        if unsigned8:
            return [(v - 128) / scale for v in vals]
        return [v / scale for v in vals]
    if bits == 16:
        vals = struct.unpack("<%dh" % n, raw[: n * 2])
        return [v / 32768.0 for v in vals]
    if bits == 24:
        out = [0.0] * n
        for i in range(n):
            b0 = raw[i * 3]
            b1 = raw[i * 3 + 1]
            b2 = raw[i * 3 + 2]
            v = b0 | (b1 << 8) | ((b2 - 256 if b2 > 127 else b2) << 16)
            out[i] = v / 8388608.0
        return out
    if bits == 32:
        vals = struct.unpack("<%di" % n, raw[: n * 4])
        return [v / 2147483648.0 for v in vals]
    raise WavError(f"不支持的位深: {bits}")


def read_wav(path, max_frames=None):
    """完整读取 WAV。返回 dict：
    path/bytes/channels/sample_rate/bits/format/frames/duration_ms/samples
    samples: list[channel][frame]（float，-1..1 量级）；超过 max_frames 截断。
    """
    path = Path(path)
    meta = probe_wav(path)
    if meta["bytes"] > WAV_READ_LIMIT_BYTES:
        raise WavError(f"文件过大（{meta['bytes']}B）: {path}")
    channels = meta["channels"]
    bits = meta["bits"]
    frames = meta["frames"]
    if max_frames is not None:
        frames = min(frames, max(0, int(max_frames)))
    frame_bytes = (bits // 8) * channels
    need = frames * frame_bytes
    with path.open("rb") as f:
        f.seek(meta["data_offset"])
        raw = f.read(need)
    frames = len(raw) // frame_bytes if frame_bytes else 0
    need = frames * frame_bytes
    raw = raw[:need]
    if meta["format"] == "float":
        if bits == 32:
            vals = struct.unpack("<%df" % (frames * channels), raw)
        else:
            vals = struct.unpack("<%dd" % (frames * channels), raw)
        flat = list(vals)
    else:
        flat = _decode_pcm(raw, bits, channels, frames)
    samples = [flat[c::channels] for c in range(channels)]
    meta["samples"] = samples
    return meta


def encode_wav_bytes(samples, sample_rate, bits=16, fmt="pcm"):
    """samples: list[channel][frame] float；返回完整 WAV 字节串。"""
    if not samples:
        raise WavError("samples 为空")
    channels = len(samples)
    frames = len(samples[0])
    for ch in samples:
        if len(ch) != frames:
            raise WavError("各声道长度不一致")
    if fmt == "pcm":
        if bits == 16:
            data = bytearray()
            pack = struct.Struct("<h").pack
            for i in range(frames):
                for c in range(channels):
                    v = int(round(max(-1.0, min(1.0, samples[c][i])) * 32767.0))
                    data += pack(v)
        elif bits == 24:
            data = bytearray()
            for i in range(frames):
                for c in range(channels):
                    v = int(round(max(-1.0, min(1.0, samples[c][i])) * 8388607.0))
                    if v < 0:
                        v += 1 << 24
                    data += bytes((v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF))
        elif bits == 32:
            data = bytearray()
            for i in range(frames):
                for c in range(channels):
                    v = int(round(max(-1.0, min(1.0, samples[c][i])) * 2147483647.0))
                    data += struct.pack("<i", v)
        else:
            raise WavError(f"不支持的 PCM 位深 {bits}")
        tag = 1
        byte_rate = sample_rate * channels * (bits // 8)
        align = channels * (bits // 8)
    elif fmt == "float":
        if bits not in (32, 64):
            raise WavError("float WAV 仅支持 32/64")
        code = "f" if bits == 32 else "d"
        data = bytearray()
        pack = struct.Struct("<" + code).pack
        for i in range(frames):
            for c in range(channels):
                data += pack(samples[c][i])
        tag = 3
        byte_rate = sample_rate * channels * (bits // 8)
        align = channels * (bits // 8)
    else:
        raise WavError(f"未知格式 {fmt}")
    fmt_chunk = struct.pack("<HHIIHH", tag, channels, sample_rate, byte_rate,
                            align, bits)
    out = bytearray()
    out += b"RIFF"
    out += struct.pack("<I", 4 + (8 + len(fmt_chunk)) + (8 + len(data)))
    out += b"WAVE"
    out += b"fmt " + struct.pack("<I", len(fmt_chunk)) + fmt_chunk
    out += b"data" + struct.pack("<I", len(data)) + bytes(data)
    return bytes(out)


def write_wav(path, samples, sample_rate, bits=16, fmt="pcm"):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(encode_wav_bytes(samples, sample_rate, bits, fmt))
    return path


# --------------------------------------------------------------------------
# 数值/测量
# --------------------------------------------------------------------------
def db_amp(v, floor=1e-12):
    return 20.0 * math.log10(max(abs(v), floor))


def rms(x):
    if not x:
        return 0.0
    return math.sqrt(sum(v * v for v in x) / len(x))


def peak(x):
    return max((abs(v) for v in x), default=0.0)


def first_onset(x, ratio=0.2):
    """首个达到峰值 [ratio] 的采样索引；全零返回 -1。"""
    m = peak(x)
    if m <= 0.0:
        return -1
    thr = m * ratio
    for i, v in enumerate(x):
        if abs(v) >= thr:
            return i
    return -1


def estimate_itd_ild(left, right, sample_rate, max_itd_ms=1.2):
    """双耳线索测量。

    约定：ITD > 0（或 onset_itd > 0）表示**左耳领先**（声源偏左）；
    ILD > 0（dB）表示**左耳更响**。AuraDSP 方位约定 az<0 = 左侧，
    故 AuraDSP 侧线索符号与本处相反（见 azimuth_hint）。
    """
    n = min(len(left), len(right))
    if n == 0:
        return {"itd_samples": 0, "itd_ms": 0.0, "onset_itd_samples": 0,
                "onset_itd_ms": 0.0, "ild_db": 0.0, "left_onset": -1,
                "right_onset": -1}
    max_lag = min(n - 1, max(1, int(sample_rate * max_itd_ms / 1000.0)))
    # 归一化逐 lag 相关；为控制 O(n*lag)，先限参与长度（HRIR 一般 <=512）
    lim = min(n, 2048)
    L = left[:lim]
    R = right[:lim]
    best_lag = 0
    best_score = -1e300
    for lag in range(-max_lag, max_lag + 1):
        lo = max(0, -lag)
        hi = min(lim, lim - lag)
        if hi <= lo:
            continue
        s = 0.0
        if lag >= 0:
            # R 延迟 lag：L[t] 对齐 R[t+lag]
            for t in range(lo, hi):
                s += L[t] * R[t + lag]
        else:
            for t in range(lo, hi):
                s += L[t] * R[t + lag]
        if s > best_score:
            best_score = s
            best_lag = lag
    onset_l = first_onset(left)
    onset_r = first_onset(right)
    onset_itd = (onset_r - onset_l) if (onset_l >= 0 and onset_r >= 0) else 0
    rms_l = rms(left)
    rms_r = rms(right)
    ild = db_amp(rms_l) - db_amp(rms_r) if (rms_l > 0 and rms_r > 0) else 0.0
    return {
        "itd_samples": int(best_lag),
        "itd_ms": round(best_lag * 1000.0 / sample_rate, 4),
        "onset_itd_samples": int(onset_itd),
        "onset_itd_ms": round(onset_itd * 1000.0 / sample_rate, 4),
        "ild_db": round(ild, 3),
        "left_onset": onset_l,
        "right_onset": onset_r,
    }


def azimuth_hint(itd_samples, ild_db, tolerance=0.25):
    """把双耳线索归到 AuraDSP 方位提示（az<0 左 / az>0 右 / 0 中）。"""
    if itd_samples == 0 and abs(ild_db) < tolerance:
        # 允许弱线索：ITD 为 0 但 ILD 明显时仍按 ILD 定侧
        if abs(ild_db) < 1.0:
            return 0
    v = itd_samples if itd_samples != 0 else ild_db
    # 左耳领先（itd>0）→ 声源在左 → AuraDSP az<0
    return -1 if v > 0 else (1 if v < 0 else 0)


def rms_diff(profile_left, profile_right):
    """左右耳整体 RMS 差（dB，左-右）。"""
    return db_amp(rms(profile_left)) - db_amp(rms(profile_right))


# --------------------------------------------------------------------------
# FFT / 幅度谱
# --------------------------------------------------------------------------
def fft(x, inverse=False):
    """radix-2 迭代 FFT；x 长度必须为 2 的幂。返回 list[complex]。"""
    n = len(x)
    if n == 0 or (n & (n - 1)) != 0:
        raise ValueError("FFT 长度必须为 2 的幂")
    a = [complex(v) for v in x]
    j = 0
    for i in range(1, n):
        bit = n >> 1
        while j & bit:
            j ^= bit
            bit >>= 1
        j ^= bit
        if i < j:
            a[i], a[j] = a[j], a[i]
    length = 2
    sign = 1.0 if inverse else -1.0
    while length <= n:
        ang = sign * 2.0 * math.pi / length
        wlen = cmath.exp(1j * ang)
        for i in range(0, n, length):
            w = 1 + 0j
            half = length // 2
            for k in range(half):
                u = a[i + k]
                v = a[i + k + half] * w
                a[i + k] = u + v
                a[i + k + half] = u - v
                w *= wlen
        length <<= 1
    if inverse:
        a = [v / n for v in a]
    return a


def next_pow2(n):
    p = 1
    while p < n:
        p <<= 1
    return p


def magnitude_response_db(samples, nfft=512, eps=1e-9):
    """返回 (freqs_hz, db) 的 0..Nyquist 半谱（单位幅度归一化）。"""
    n = next_pow2(max(len(samples), 8))
    nfft = max(nfft, n)
    buf = list(samples[:n]) + [0.0] * (nfft - n)
    spec = fft(buf)
    half = nfft // 2 + 1
    mags = []
    for k in range(half):
        m = abs(spec[k]) / nfft
        if k not in (0, half - 1):
            m *= 2.0
        mags.append(20.0 * math.log10(max(m, eps)))
    return mags


def spectral_centroid_hz(samples, sample_rate):
    n = max(8, next_pow2(len(samples)))
    buf = list(samples) + [0.0] * (n - len(samples))
    spec = fft(buf)
    num = 0.0
    den = 0.0
    half = n // 2 + 1
    for k in range(half):
        m = abs(spec[k])
        f = k * sample_rate / n
        num += f * m
        den += m
    return round(num / den, 2) if den > 0 else 0.0


# --------------------------------------------------------------------------
# HRTF profile：manifest 目录 / AHR1
# --------------------------------------------------------------------------
class ProfileError(ValueError):
    pass


def _safe_child(root, rel):
    rel = str(rel)
    if not rel or rel.startswith("/") or rel.startswith("\\") or ":" in rel:
        raise ProfileError(f"非法相对路径: {rel}")
    if any(seg == ".." for seg in rel.replace("\\", "/").split("/")):
        raise ProfileError(f"路径越出 profile 目录: {rel}")
    target = (Path(root) / rel).resolve()
    root_real = Path(root).resolve()
    try:
        target.relative_to(root_real)
    except ValueError:
        raise ProfileError(f"路径越出 profile 目录: {rel}")
    if not target.is_file():
        raise ProfileError(f"WAV 不存在: {rel}")
    return target


def load_profile_dir(directory, max_directions=MAX_DIRECTIONS):
    """按 app/auradsp_app/lib/core/hrtf_profile.dart 的契约读取 manifest.json。"""
    directory = Path(directory)
    mf = directory / "manifest.json"
    if not mf.is_file():
        raise ProfileError(f"缺少 manifest.json: {directory}")
    if mf.stat().st_size > 64 * 1024:
        raise ProfileError("manifest.json 过大")
    try:
        manifest = json.loads(mf.read_text(encoding="utf-8"))
    except Exception as exc:  # noqa: BLE001
        raise ProfileError(f"manifest.json 解析失败: {exc}")
    if not isinstance(manifest, dict):
        raise ProfileError("manifest.json 必须是对象")
    if manifest.get("version") != 1:
        raise ProfileError("manifest.version 必须为 1")
    raw_name = manifest.get("name")
    name = raw_name.strip() if isinstance(raw_name, str) and raw_name.strip() else directory.name
    directions = manifest.get("directions")
    if not isinstance(directions, list) or not directions:
        raise ProfileError("directions 不能为空")
    if len(directions) > max_directions:
        raise ProfileError(f"方向数 {len(directions)} 超过上限 {max_directions}")

    loaded = []
    common_rate = None
    max_len = 0
    for i, item in enumerate(directions):
        if not isinstance(item, dict):
            raise ProfileError(f"directions[{i}] 不是对象")
        az = item.get("az")
        el = item.get("el")
        if not isinstance(az, (int, float)) or isinstance(az, bool) or \
                not isinstance(el, (int, float)) or isinstance(el, bool):
            raise ProfileError(f"directions[{i}].az/el 必须是数字")
        if not (math.isfinite(az) and math.isfinite(el)) or \
                az < -180 or az > 180 or el < -90 or el > 90:
            raise ProfileError(f"directions[{i}] 角度越界")
        file_ref = item.get("file")
        if isinstance(file_ref, str) and file_ref:
            wav = read_wav(_safe_child(directory, file_ref), max_frames=MAX_TAPS)
            if wav["channels"] != 2:
                raise ProfileError(f"directions[{i}].file 必须是双声道 WAV")
            left, right = wav["samples"][0], wav["samples"][1]
            rate = wav["sample_rate"]
        else:
            lf, rf = item.get("left"), item.get("right")
            if not (isinstance(lf, str) and lf and isinstance(rf, str) and rf):
                raise ProfileError(f"directions[{i}] 需要 file 或 left+right")
            lw = read_wav(_safe_child(directory, lf), max_frames=MAX_TAPS)
            rw = read_wav(_safe_child(directory, rf), max_frames=MAX_TAPS)
            if lw["sample_rate"] != rw["sample_rate"]:
                raise ProfileError(f"directions[{i}] L/R 采样率不一致")
            left, right = lw["samples"][0], rw["samples"][0]
            rate = lw["sample_rate"]
        if rate < 8000 or rate > 192000:
            raise ProfileError(f"directions[{i}] 采样率非法: {rate}")
        if common_rate is None:
            common_rate = rate
        elif common_rate != rate:
            raise ProfileError(f"各方向 WAV 采样率必须一致（{common_rate} vs {rate}）")
        max_len = max(max_len, len(left), len(right))
        loaded.append({"az": float(az), "el": float(el), "left": left, "right": right})

    taps = manifest.get("taps")
    if isinstance(taps, bool):
        raise ProfileError("taps 非法")
    if isinstance(taps, (int, float)):
        if isinstance(taps, float) and not math.isfinite(taps):
            raise ProfileError("taps 非法")
        taps = int(taps)
    else:
        taps = min(max_len, MAX_TAPS)
    if taps < MIN_TAPS:
        taps = MIN_TAPS
    if taps > MAX_TAPS:
        raise ProfileError(f"taps 必须 ≤ {MAX_TAPS}")
    count = len(loaded)
    dirs = []
    left_all = []
    right_all = []
    for d in loaded:
        dirs.extend((d["az"], d["el"]))
        left_all.extend((d["left"] + [0.0] * (taps - len(d["left"])))[:taps] if len(d["left"]) < taps
                        else d["left"][:taps])
        right_all.extend((d["right"] + [0.0] * (taps - len(d["right"])))[:taps] if len(d["right"]) < taps
                         else d["right"][:taps])
    return {
        "name": name,
        "sample_rate": common_rate,
        "taps": taps,
        "count": count,
        "directions": loaded,
        "dirs": dirs,
        "left": left_all,
        "right": right_all,
    }


def ahr1_bytes(profile):
    """按 Dart HrtfProfile.toBytes() 编码：AHR1 + LE u32 字段 + f32 数组。"""
    count = profile["count"]
    taps = profile["taps"]
    rate = profile["sample_rate"]
    out = bytearray()
    out += AHR1_MAGIC
    out += struct.pack("<IIII", AHR1_VERSION, count, taps, rate)
    out += struct.pack("<%df" % len(profile["dirs"]), *profile["dirs"])
    out += struct.pack("<%df" % len(profile["left"]), *profile["left"])
    out += struct.pack("<%df" % len(profile["right"]), *profile["right"])
    return bytes(out)


def write_ahr1(path, profile):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    data = ahr1_bytes(profile)
    path.write_bytes(data)
    return data


def read_ahr1(path):
    data = Path(path).read_bytes()
    if len(data) < 20:
        raise ProfileError("AHR1 文件过短")
    if data[:4] != AHR1_MAGIC:
        raise ProfileError("AHR1 magic 不匹配")
    version, count, taps, rate = struct.unpack("<IIII", data[4:20])
    if version != AHR1_VERSION:
        raise ProfileError(f"不支持的 AHR1 版本 {version}")
    if not (1 <= count <= MAX_DIRECTIONS):
        raise ProfileError(f"方向数非法: {count}")
    if not (MIN_TAPS <= taps <= MAX_TAPS):
        raise ProfileError(f"taps 非法: {taps}")
    need = 20 + count * 2 * 4 + count * taps * 4 * 2
    if len(data) < need:
        raise ProfileError("AHR1 数据不完整")
    off = 20
    dirs = list(struct.unpack_from("<%df" % (count * 2), data, off))
    off += count * 2 * 4
    left = list(struct.unpack_from("<%df" % (count * taps), data, off))
    off += count * taps * 4
    right = list(struct.unpack_from("<%df" % (count * taps), data, off))
    for i in range(count):
        az, el = dirs[i * 2], dirs[i * 2 + 1]
        if not (math.isfinite(az) and math.isfinite(el)) or \
                az < -180 or az > 180 or el < -90 or el > 90:
            raise ProfileError(f"第 {i} 个方向越界")
    directions = []
    for i in range(count):
        directions.append({
            "az": dirs[i * 2], "el": dirs[i * 2 + 1],
            "left": left[i * taps:(i + 1) * taps],
            "right": right[i * taps:(i + 1) * taps],
        })
    return {"name": Path(path).stem, "sample_rate": rate, "taps": taps,
            "count": count, "directions": directions, "dirs": dirs,
            "left": left, "right": right}


# --------------------------------------------------------------------------
# 杂项
# --------------------------------------------------------------------------
def sha256_file(path, chunk=1 << 20):
    h = hashlib.sha256()
    with Path(path).open("rb") as f:
        while True:
            b = f.read(chunk)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


def write_json(path, obj, indent=1):
    path = Path(path)
    if path.parent:
        path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(obj, ensure_ascii=False, indent=indent) + "\n",
                    encoding="utf-8")
    return path


def rel_posix(path, root):
    try:
        return Path(path).resolve().relative_to(Path(root).resolve()).as_posix()
    except ValueError:
        return Path(path).as_posix()


def xml_escape(text):
    return (str(text).replace("&", "&amp;").replace("<", "&lt;")
            .replace(">", "&gt;").replace('"', "&quot;"))
