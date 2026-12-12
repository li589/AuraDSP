"""smoke_mp3.py — MP3 解码链路验收（engine_audiofile.cpp + FFI + isolate 路由）。

验收标准：
  1. 不存在的文件 → null（不崩）。
  2. 手造静音 MP3（MPEG1-L3 128kbps/44.1kHz，全零主数据帧）→ rate=44100、
     帧数精确（4 帧与 8 帧差分 == 4×1152，容忍恒定 priming 截断）、
     全部样点逐个有限、近静音。临时文件走 TemporaryDirectory，
     不写仓库固定名。
  3. WAV 回归：decodeWav 路径不受影响（见 smoke_* 相关用例）。
"""
import ctypes
import math
import os
import sys
import tempfile

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = EA.resolve_engine_lib()

FAIL = []


def check(name, cond, detail=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('  ' + detail if detail and not cond else ''))
    if not cond:
        FAIL.append(name)


if not os.path.isfile(DLL):
    print('FAIL  engine DLL missing: %s' % DLL)
    sys.exit(1)
dll = ctypes.CDLL(DLL)
dll.auradsp_decode_audio_file.restype = ctypes.c_void_p
dll.auradsp_decode_audio_file.argtypes = [ctypes.c_char_p,
                                          ctypes.POINTER(ctypes.c_int32),
                                          ctypes.POINTER(ctypes.c_uint64)]
dll.auradsp_free_audio_buffer.argtypes = [ctypes.c_void_p]


def decode(path):
    rate = ctypes.c_int32(0)
    frames = ctypes.c_uint64(0)
    ptr = dll.auradsp_decode_audio_file(path.encode('utf-8'), ctypes.byref(rate),
                                        ctypes.byref(frames))
    return ptr, rate.value, frames.value


def make_silence_mp3(nframes=4):
    # MPEG1 Layer III，128kbps @44.1kHz，padding=1 → 418 字节/帧；
    # 边信息 + 主数据全零 → 解出静音（1152 样点/帧）。
    hdr = bytes([0xFF, 0xFB, 0x92, 0x00])
    return hdr + bytes(418 - 4) + (hdr + bytes(418 - 4)) * (nframes - 1) \
        if nframes > 1 else hdr + bytes(418 - 4)


SAMPLES_PER_FRAME = 1152


def decode_and_check(path, label):
    """解码并逐样点校验；返回 frames（失败记 FAIL 并返回 None）。"""
    ptr, rate, frames = decode(path)
    check(label + ' decodes', ptr is not None and rate == 44100,
          'rate=%d frames=%d' % (rate, frames))
    if ptr is None:
        return None
    try:
        n = frames * 2
        buf = (ctypes.c_float * n).from_address(ptr)
        peak = 0.0
        finite = True
        for i in range(n):  # 逐样点，不抽查漏峰
            v = buf[i]
            if not math.isfinite(v):
                finite = False
                break
            if abs(v) > peak:
                peak = abs(v)
        check(label + ' samples finite (all %d)' % n, finite)
        check(label + ' near silence', peak < 0.05, 'peak=%.5f' % peak)
        return frames
    finally:
        dll.auradsp_free_audio_buffer(ptr)


with tempfile.TemporaryDirectory(prefix='auradsp_mp3_') as tmp:
    # 1. 不存在的文件
    missing = os.path.join(tmp, 'no_such_file.mp3')
    p0, r0, f0 = decode(missing)
    check('missing file -> null', p0 is None and r0 == 0 and f0 == 0,
          'ptr=%s rate=%d frames=%d' % (p0, r0, f0))
    if p0 is not None:
        dll.auradsp_free_audio_buffer(p0)

    # 2. 手造静音 MP3：4 帧与 8 帧差分精确钉帧数
    frames_by_count = {}
    for nframes in (4, 8):
        mp3_path = os.path.join(tmp, 'silence_%d.mp3' % nframes)
        with open(mp3_path, 'wb') as f:
            f.write(make_silence_mp3(nframes))
        frames_by_count[nframes] = decode_and_check(
            mp3_path, 'silence x%d' % nframes)
    f4, f8 = frames_by_count[4], frames_by_count[8]
    if f4 is not None and f8 is not None:
        check('frame count differential exact (8-4 frames == 4x1152)',
              f8 - f4 == 4 * SAMPLES_PER_FRAME,
              'f4=%d f8=%d diff=%d' % (f4, f8, f8 - f4))
        check('frame count within priming tolerance (3..4 frames)',
              3 * SAMPLES_PER_FRAME <= f4 <= 4 * SAMPLES_PER_FRAME,
              'f4=%d' % f4)

print()
if FAIL:
    print('MP3 FAILURES:', FAIL)
    sys.exit(1)
print('mp3: all checks passed')
