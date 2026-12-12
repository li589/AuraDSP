# -*- coding: utf-8 -*-
# M4 卷积/IR + FileGate 引擎级验证
import ctypes, math, struct, os, sys, tempfile

# S1 迁移（2026-11-01）：路径统一走 test/engine_artifact 解析
import os as _os, sys as _sys
_sys.path.insert(0, _os.path.dirname(_os.path.dirname(_os.path.abspath(__file__))))
from engine_artifact import engine_lib_path as _elp, REPO_ROOT as _RR  # noqa: E402

def write_wav16(path, frames_l, frames_r, rate):
    n = len(frames_l)
    data = b"".join(struct.pack("<hh", int(max(-1, min(1, l)) * 32767),
                                      int(max(-1, min(1, r)) * 32767))
                    for l, r in zip(frames_l, frames_r))
    hdr = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE"
    hdr += b"fmt " + struct.pack("<IHHIIHH", 16, 1, 2, rate, rate * 4, 4, 16)
    hdr += b"data" + struct.pack("<I", len(data))
    with open(path, "wb") as f:
        f.write(hdr + data)

def write_wavf32(path, ch_data, rate, float32=True):
    nch = len(ch_data); n = len(ch_data[0])
    fmt_tag = 3 if float32 else 1
    bps = 4 if float32 else 2
    data = b"".join(struct.pack("<" + "f" * nch, *[ch_data[c][i] for c in range(nch)])
                    for i in range(n))
    hdr = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE"
    hdr += b"fmt " + struct.pack("<IHHIIHH", 16, fmt_tag, nch, rate, rate * nch * bps, nch * bps, bps * 8)
    hdr += b"data" + struct.pack("<I", len(data))
    with open(path, "wb") as f:
        f.write(hdr + data)

def main():
    # 临时 IR 文件走 TemporaryDirectory（不写仓库 .tmp 固定目录，
    # 并行运行不互踩）；引擎句柄 finally destroy。
    with tempfile.TemporaryDirectory(prefix="auradsp_irtest_",
                                     ignore_cleanup_errors=True) as DIR:
        # --- 测试文件 ---
        # 1) 48k 立体声 delta IR（左右都在 0 点 = 单位冲激 → 直通）
        N = 64
        write_wav16(os.path.join(DIR, "delta48.wav"),
                    [1.0] + [0.0] * (N - 1), [1.0] + [0.0] * (N - 1), 48000)
        # 2) 44.1k delta（重采样路径）
        write_wav16(os.path.join(DIR, "delta44.wav"),
                    [1.0] + [0.0] * (N - 1), [1.0] + [0.0] * (N - 1), 44100)
        # 3) 纯乱字节（未知格式）
        with open(os.path.join(DIR, "garbage.bin"), "wb") as f:
            f.write(os.urandom(1024))
        # 4) 假 WAV（RIFF 头 + 垃圾）
        with open(os.path.join(DIR, "fake.wav"), "wb") as f:
            f.write(b"RIFF" + struct.pack("<I", 1000) + b"WAVE" + os.urandom(512))
        # 5) 含 NaN 的 float32 WAV
        nan_l = [float("nan")] * 16
        nan_r = [0.0] * 16
        write_wavf32(os.path.join(DIR, "nan.wav"), [nan_l, nan_r], 48000)
        # 6) 截断 WAV（头声明 64 帧，实际只写 10 帧）
        half = [1.0] + [0.0] * 9
        data = b"".join(struct.pack("<hh", int(l * 32767), int(r * 32767)) for l, r in zip(half, half))
        hdr = b"RIFF" + struct.pack("<I", 36 + N * 4) + b"WAVE"
        hdr += b"fmt " + struct.pack("<IHHIIHH", 16, 1, 2, 48000, 48000 * 4, 4, 16)
        hdr += b"data" + struct.pack("<I", N * 4)
        with open(os.path.join(DIR, "trunc.wav"), "wb") as f:
            f.write(hdr + data)

        if not os.path.isfile(_elp()):
            print("FAIL: engine artifact missing: %s" % _elp())
            return 1
        dll = ctypes.CDLL(_elp())
        dll.auradsp_create.restype = ctypes.c_void_p
        dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
        dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.POINTER(ctypes.c_float), ctypes.c_int]
        dll.auradsp_set_param.restype = ctypes.c_int
        dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]
        dll.auradsp_get_param.restype = ctypes.c_int
        dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_void_p, ctypes.c_uint32]
        dll.auradsp_last_error.restype = ctypes.c_char_p
        dll.auradsp_last_error.argtypes = [ctypes.c_void_p]
        h = dll.auradsp_create(48000.0, 480)
        if not h:
            print("FAIL: auradsp_create returned null")
            return 1
        dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
        try:
            i32 = lambda v: ctypes.c_int32(v)
            f32 = lambda v: ctypes.c_float(v)
            def set_i(pid, v): return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(i32(v)), 4)
            def set_str(pid, s):
                b = s.encode("utf-8")
                buf = (ctypes.c_char * len(b)).from_buffer_copy(b)
                return dll.auradsp_set_param(h, pid.encode(), buf, len(b))
            def get_i(pid):
                v = ctypes.c_int32()
                rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
                if rc != 0:
                    raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
                return v.value
            def get_f(pid):
                v = ctypes.c_float()
                rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
                if rc != 0:
                    raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
                return v.value
            def err(): return dll.auradsp_last_error(h).decode()

            N = 480
            buf = (ctypes.c_float * (N * 2))()
            out = (ctypes.c_float * (N * 2))()

            def run(k=3):
                ph = 0.0
                for _ in range(k):
                    for n in range(N):
                        s = 0.3 * math.sin(ph)
                        ph += 2 * math.pi * 220.0 / 48000.0
                        buf[2 * n] = s; buf[2 * n + 1] = s
                    dll.auradsp_process(h, buf, out, N)

            def snapshot():
                return [out[i] for i in range(N * 2)]

            # 1) 门卫：未知格式 / 假 WAV / NaN / 截断
            for fn, want in [("garbage.bin", "unknown format"), ("fake.wav", "corrupt|truncated|invalid"),
                             ("nan.wav", "NaN/Inf"), ("trunc.wav", "truncated")]:
                rc = set_str("convolver.ir.path", os.path.join(DIR, fn))
                e = err()
                print("1) %-12s rc=%d err=%r" % (fn, rc, e))
                assert rc != 0
            # 2) 48k delta 加载 + 元数据
            rc = set_str("convolver.ir.path", os.path.join(DIR, "delta48.wav"))
            print("2) delta48 load rc=%d ready=%d frames=%d ch=%d src=%d peak=%.2f" % (
                rc, get_i("convolver.ready"), get_i("convolver.ir.frames"),
                get_i("convolver.ir.channels"), get_i("convolver.ir.srcRate"), get_f("convolver.ir.peak")))
            assert rc == 0 and get_i("convolver.ready") == 1 and get_i("convolver.ir.channels") == 2
            assert get_i("convolver.ir.srcRate") == 48000 and abs(get_f("convolver.ir.peak") - 1.0) < 0.01
            # 3) ADR-006：卷积一律自由使能（不再有 T2 守卫），延迟仍如实上报
            # 10ms 卷积。D7（2026-10-24）修正：旧断言按"10 卷积 + 2 limiter 默认"算 12ms，
            # 但 limiter 的 2.0ms 是名义值虚报 —— lookahead 默认 0（0ms 实时模式），
            # 只有 lookahead=1 才有 ~1.5ms 前瞻缓冲。默认配置下正确值就是 10ms。
            rc = set_i("convolver.enable", 1)
            print("3) enable rc=%d err=%r" % (rc, err()))
            assert rc == 0, "ADR-006: convolver must be freely enableable"
            lat = ctypes.c_double()
            dll.auradsp_get_latency_ms.restype = ctypes.c_double
            dll.auradsp_get_latency_ms.argtypes = [ctypes.c_void_p]
            print("3) enable ok, latency=%.1f ms" % dll.auradsp_get_latency_ms(h))
            _lat = dll.auradsp_get_latency_ms(h)
            assert abs(_lat - 10.0) < 0.05, (
                "convolver latency must be 10ms (limiter default lookahead=0), got %.3f" % _lat)
            # 4) delta 卷积 = 直通
            run(40); run(2)
            sig = snapshot()
            p = max(abs(v) for v in sig)
            ref = max(abs(buf[i]) for i in range(N * 2))
            diff = max(abs(sig[i] - buf[i]) for i in range(N * 2))
            print("4) passthrough: out_peak=%.4f max_diff=%.2e" % (p, diff))
            assert abs(p - 0.3) < 0.01 and diff < 1e-3
            # 5) 44.1k delta 重采样加载
            rc = set_str("convolver.ir.path", os.path.join(DIR, "delta44.wav"))
            print("5) delta44 rc=%d src=%d frames=%d ready=%d" % (
                rc, get_i("convolver.ir.srcRate"), get_i("convolver.ir.frames"), get_i("convolver.ready")))
            assert rc == 0 and get_i("convolver.ir.srcRate") == 44100 and get_i("convolver.ready") == 1
            # 6) 停用 → 直通恢复
            set_i("convolver.enable", 0)
            run(40); run(2)
            diff2 = max(abs(snapshot()[i] - buf[i]) for i in range(N * 2))
            print("6) disabled diff=%.2e" % diff2)
            assert diff2 < 1e-3
            # 7) clear
            assert set_i("convolver.clear", 0) == 0
            print("7) clear: ready=%d enable=%d" % (get_i("convolver.ready"), get_i("convolver.enable")))
            assert get_i("convolver.ready") == 0 and get_i("convolver.enable") == 0
            # 8) mix 干湿比（P-005）：2.0 增益冲激 IR 下 mix=0/0.5/1 → 1.0x/1.5x/2.0x
            write_wavf32(os.path.join(DIR, "delta2.wav"),
                         [[2.0] + [0.0] * (N - 1), [2.0] + [0.0] * (N - 1)], 48000)
            assert set_str("convolver.ir.path", os.path.join(DIR, "delta2.wav")) == 0
            assert set_i("convolver.enable", 1) == 0
            f = ctypes.c_float
            gv = lambda pid: (lambda v: (dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4), v.value))(f(0))
            sf = lambda pid, v: dll.auradsp_set_param(h, pid.encode(), ctypes.byref(f(v)), 4)
            assert sf("convolver.mix", 0.5) == 0 and abs(gv("convolver.mix")[1] - 0.5) < 1e-6
            assert sf("convolver.mix", 9.0) == 0 and abs(gv("convolver.mix")[1] - 1.0) < 1e-6
            assert sf("convolver.mix", -9.0) == 0 and abs(gv("convolver.mix")[1] - 0.0) < 1e-6
            print("8) mix set/get+clamp ok")


            def mix_rms(mix, blocks=10):
                sf("convolver.mix", mix)
                acc = 0.0
                for _ in range(blocks):
                    for n in range(N):
                        s = 0.2 * math.sin(n * 0.05)
                        buf[2 * n] = s
                        buf[2 * n + 1] = s
                    dll.auradsp_process(h, buf, out, N)
                    acc += sum(out[i * 2] ** 2 for i in range(N)) / N
                return math.sqrt(acc / blocks)


            r0 = mix_rms(0.0)
            r5 = mix_rms(0.5)
            r1 = mix_rms(1.0)
            print("8) mix 0/0.5/1 rms=%.5f/%.5f/%.5f" % (r0, r5, r1))
            ref = 0.2 / math.sqrt(2)
            assert abs(r0 - ref) / ref < 0.05, r0
            assert abs(r5 / ref - 1.5) / 1.5 < 0.05, (r5, ref)
            assert abs(r1 / ref - 2.0) / 2.0 < 0.05, (r1, ref)
            print("PASS: convolver + FileGate engine flow all OK")
            return 0
        finally:
            dll.auradsp_destroy(h)


if __name__ == "__main__":
    sys.exit(main())
