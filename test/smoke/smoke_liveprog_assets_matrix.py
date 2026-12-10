# -*- coding: utf-8 -*-
"""smoke_liveprog_assets_matrix.py — 资产/采样率/声道矩阵冒烟（2026-12-10，P-080 随附）。

覆盖：
  [R]    srate/dev_srate 绑定：44.1/48/96/192 kHz 直读回放。
  [A]    assets/liveprog 全部 .eel：每个采样率下编译成功（status=1）、
         多块处理输出有限、停用后逐样本旁路一致。
  [C]    声道：立体声左右隔离、1ch 单声道、6ch 离散（liveprogmc）。
  [S]    流处理：@block 计数随调用推进、滑块参数实时生效。
  [W]    WAV 写→读回环（gmem→文件→gmem），以及 48k→96k 解码重采样。
  [X]    自写复杂脚本（嵌套/循环/位运算/gmem/字符串/HPF）有限输出。
  [Y]    诡异脚本（除零/超大常数/fft 误用）不崩溃、编译器状态诚实。
  [Z]    非法脚本（语法/未知函数/sleep/括号）被拒绝且随后可恢复。

用法：python test/smoke/smoke_liveprog_assets_matrix.py（退出码 0 = 全绿）
"""
import ctypes
import glob
import math
import os
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CANDS = [
    os.environ.get("AURADSP_ENGINE_DLL", ""),
    os.path.join(ROOT, "test", "auradsp_engine.dll"),
    os.path.join(ROOT, "core", "desktop", "windows", "out", "Release",
                 "auradsp_engine.dll"),
]
DLL = next((p for p in CANDS if p and os.path.exists(p)), None)
if not DLL:
    print("SKIP（auradsp_engine.dll 不存在）")
    sys.exit(0)

N = 480
RATES = [44100.0, 48000.0, 96000.0, 192000.0]
ASSET_DIR = os.path.join(ROOT, "assets", "liveprog")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""), flush=True)
    if not cond:
        FAIL.append(name)


dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
dll.auradsp_last_error.restype = ctypes.c_char_p
dll.auradsp_last_error.argtypes = [ctypes.c_void_p]


def set_i(h, pid, v):
    return dll.auradsp_set_param(h, pid.encode(),
                                 ctypes.byref(ctypes.c_int32(v)), 4)


def set_f(h, pid, v):
    return dll.auradsp_set_param(h, pid.encode(),
                                 ctypes.byref(ctypes.c_float(v)), 4)


def set_code(h, code):
    b = code.encode("utf-8") if isinstance(code, str) else code
    return dll.auradsp_set_param(h, b"liveprog.code",
                                 (ctypes.c_char * len(b)).from_buffer_copy(b),
                                 len(b))


def set_code_mc(h, code):
    b = code.encode("utf-8") if isinstance(code, str) else code
    return dll.auradsp_set_param(h, b"liveprogmc.code",
                                 (ctypes.c_char * len(b)).from_buffer_copy(b),
                                 len(b))


def get_i(h, pid):
    v = ctypes.c_int32()
    dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    return v.value


def last_err(h):
    return (dll.auradsp_last_error(h) or b"").decode("utf-8", "replace")


def make_input(fs, frames=N, ch=2, amp=0.25):
    buf = (ctypes.c_float * (frames * ch))()
    for n in range(frames):
        s = amp * math.sin(2.0 * math.pi * 440.0 * n / fs)
        for c in range(ch):
            buf[n * ch + c] = s if (c % 2) == 0 else 0.5 * s
    return buf


def run_blocks(h, k, fs, ch=2, frames=N):
    src = make_input(fs, frames, ch)
    dst = (ctypes.c_float * (frames * ch))()
    stats = []
    for _ in range(k):
        dll.auradsp_process(h, src, dst, frames)
        vals = [dst[i] for i in range(frames * ch)]
        stats.append(vals)
    return src, dst, stats


def stats_ok(vals, bound=1e6):
    return all(math.isfinite(v) and abs(v) <= bound for v in vals)


# ---------------------------------------------------------------- [R] srate
def rate_probe():
    for fs in RATES:
        h = dll.auradsp_create(fs, N)
        if not h:
            check("[R] create @%g Hz" % fs, False)
            continue
        # 大数（如 192000）不能直接当输出样本：链路输出级会钳位/校准。
        # 引擎在非 44.1k/48k 时走 ASRC：srate=内部工作率（44.1k/48k），
        # dev_srate=设备率。在脚本内比较后以 0.2 标记放回音频。
        work = fs if fs in (44100.0, 48000.0) else 48000.0
        code = ("@init\n@sample\n"
                "ok = (abs(srate - %d) < 0.5) && (abs(dev_srate - %d) < 0.5);\n"
                "spl0 = 0.2 * ok;\nspl1 = spl0;\n") % (int(work), int(fs))
        rc = set_code(h, code)
        st = get_i(h, "liveprog.status")
        set_i(h, "liveprog.enable", 1)
        src, dst, stats = run_blocks(h, 2, fs)
        v = stats[-1][100]  # 稳态样本，避开首块淡入
        ok = rc == 0 and st == 1 and abs(v - 0.2) < 0.01
        check("[R] srate/dev_srate @%g Hz（work=%g）" % (fs, work), ok,
              "rc=%d st=%d out=%g err=%s" % (rc, st, v, last_err(h)))
        dll.auradsp_destroy(h)


# ---------------------------------------------------------------- [A] assets
def steady_baseline(h, fs, blocks=4):
    """无脚本稳态旁路基准：引擎本身含常开级（去直流/音量微调），
    停用脚本后的输出应与同速率新句柄稳态一致，而不是与输入逐样本相等。"""
    src = (ctypes.c_float * (N * 2))()
    dst = (ctypes.c_float * (N * 2))()
    for i in range(N * 2):
        src[i] = 0.1
    for _ in range(blocks):
        dll.auradsp_process(h, src, dst, N)
    return [dst[i] for i in range(N * 2)]


def assets_matrix():
    paths = sorted(glob.glob(os.path.join(ASSET_DIR, "*", "*.eel")))
    if not paths:
        check("[A] assets/liveprog/*/*.eel 存在", False)
        return
    n_fail_before = len(FAIL)
    for fs in RATES:
        h_ref = dll.auradsp_create(fs, N)
        ref = steady_baseline(h_ref, fs)
        dll.auradsp_destroy(h_ref)
        h = dll.auradsp_create(fs, N)
        if not h:
            check("[A] create @%g Hz" % fs, False)
            continue
        for path in paths:
            name = os.path.relpath(path, ASSET_DIR).replace("\\", "/")
            with open(path, "rb") as fp:
                raw = fp.read()
            rc = set_code(h, raw)
            st = get_i(h, "liveprog.status")
            if not (rc == 0 and st == 1):
                check("[A] compile %s @%g" % (name, fs), False,
                      "rc=%d st=%d err=%s" % (rc, st, last_err(h)))
                continue
            set_i(h, "liveprog.enable", 1)
            src, dst, stats = run_blocks(h, 3, fs)
            bad = [v for v in stats[-1] if not math.isfinite(v)]
            if bad:
                check("[A] process %s @%g" % (name, fs), False,
                      "non-finite: %r" % bad[:4])
            else:
                check("[A] process %s @%g" % (name, fs), True)
            set_i(h, "liveprog.enable", 0)
            dis = steady_baseline(h, fs)
            diff = max(abs(dis[i] - ref[i]) for i in range(N * 2))
            if diff > 1e-6:
                check("[A] bypass %s @%g" % (name, fs), False,
                      "maxdiff=%.3g" % diff)
        dll.auradsp_destroy(h)
        print("--- assets @ %g Hz done" % fs, flush=True)
    n_new = len(FAIL) - n_fail_before
    check("[A] 全资产矩阵（%d 脚本 × %d 采样率）" % (len(paths), len(RATES)),
          n_new == 0, "%d 项失败" % n_new)


# ---------------------------------------------------------------- [C] channels
def channel_probes():
    # 立体声隔离
    h = dll.auradsp_create(48000.0, N)
    set_code(h, "@init\n@sample\nspl1 = 0;\nspl0 = spl0 * 0.5;\n")
    set_i(h, "liveprog.enable", 1)
    src = (ctypes.c_float * (N * 2))()
    dst = (ctypes.c_float * (N * 2))()
    for n in range(N):
        src[2 * n] = 0.3
        src[2 * n + 1] = -0.2
    dll.auradsp_process(h, src, dst, N)
    ok = abs(dst[0] - 0.15) < 1e-6 and abs(dst[1]) < 1e-7
    check("[C] 立体声左右隔离（L×0.5, R=0）", ok,
          "L=%g R=%g" % (dst[0], dst[1]))
    dll.auradsp_destroy(h)

    # 1ch：引擎几何只支持 2/4/6/8，越界必须显式拒绝
    h = dll.auradsp_create(48000.0, N)
    rc1 = set_i(h, "channels.count", 1)
    check("[C] 非法 1ch 几何被拒绝（2/4/6/8 only）", rc1 != 0)
    dll.auradsp_destroy(h)

    # 6ch 离散多声道
    CH = 6
    h = dll.auradsp_create(48000.0, N)
    set_i(h, "channels.count", CH)
    set_i(h, "channels.mode", 1)
    script = "@init\n@sample\nspl5 = spl0 * 0.25;\nspl0 = spl0 * -1;\n"
    rc = set_code_mc(h, script)
    st = get_i(h, "liveprogmc.status")
    set_i(h, "liveprogmc.enable", 1)
    src = (ctypes.c_float * (N * CH))()
    dst = (ctypes.c_float * (N * CH))()
    vals = [0.06 * (c + 1) for c in range(CH)]
    for n in range(N):
        for c in range(CH):
            src[n * CH + c] = vals[c]
    dll.auradsp_process(h, src, dst, N)
    ok = (rc == 0 and st == 1 and
          abs(dst[4 * CH + 0] + vals[0]) < 1e-6 and
          abs(dst[4 * CH + 5] - vals[0] * 0.25) < 1e-6 and
          all(abs(dst[4 * CH + c] - vals[c]) < 1e-6 for c in (1, 2, 3, 4)))
    check("[C] 6ch 离散：ch0 取反、ch5=ch0×0.25、其余不动", ok,
          "rc=%d st=%d row=%r" % (rc, st, [dst[4 * CH + c] for c in range(CH)]))
    dll.auradsp_destroy(h)


# ---------------------------------------------------------------- [S] stream
def stream_probe():
    h = dll.auradsp_create(48000.0, N)
    # @block 合并进 slider 前置段：编译路径额外初跑一次，故装载后 cnt=1。
    # cnt==5 应出现在第 4 次 process（1 + 4 = 5）。
    set_code(h, "@init\ncnt = 0;\n@block\ncnt += 1;\n"
                "@sample\nspl0 = (cnt == 5) ? 0.2 : 0;\nspl1 = spl0;\n")
    st = get_i(h, "liveprog.status")
    set_i(h, "liveprog.enable", 1)
    src, dst, stats = run_blocks(h, 3, 48000.0)
    early = max(stats[-1])
    src, dst, stats = run_blocks(h, 1, 48000.0)
    at5 = stats[-1][100]
    src, dst, stats = run_blocks(h, 1, 48000.0)
    at6 = stats[-1][100]
    ok = (st == 1 and abs(early) < 1e-6 and abs(at5 - 0.2) < 0.01 and
          abs(at6) < 1e-6)
    check("[S] @block 每次 process 推进一次（编译初跑 1 次 + 4 块）", ok,
          "st=%d early=%g at5=%g at6=%g" % (st, early, at5, at6))
    # 滑块实时生效：@sample 读 slider1
    set_code(h, "@init\n@sample\nspl0 = spl0 * slider1;\nspl1 = spl1 * slider1;\n")
    set_f(h, "liveprog.param1", 0.5)
    src = (ctypes.c_float * (N * 2))()
    dst = (ctypes.c_float * (N * 2))()
    for i in range(N * 2):
        src[i] = 0.2
    for _ in range(3):
        dll.auradsp_process(h, src, dst, N)
    g1 = dst[100]
    set_f(h, "liveprog.param1", 2.0)
    dll.auradsp_process(h, src, dst, N)
    dll.auradsp_process(h, src, dst, N)
    g2 = dst[100]
    ok = abs(g1 - 0.1) < 0.01 and abs(g2 - 0.4) < 0.01
    check("[S] slider 参数实时生效（0.5→0.1, 2.0→0.4）", ok,
          "g1=%g g2=%g" % (g1, g2))
    dll.auradsp_destroy(h)


# ---------------------------------------------------------------- [W] WAV 回环
def wav_roundtrip():
    wav_path = os.path.join(tempfile.gettempdir(),
                            "aura_assets_matrix_roundtrip.wav")
    uri = wav_path.replace("\\", "/")
    h = dll.auradsp_create(48000.0, N)
    code = "\n".join([
        "@init",
        "i = 0;",
        "loop(480, (",
        "  gmem[1000 + i] = sin(i * 0.05) * 0.25;",
        "  i += 1;",
        "));",
        "r1 = writeWavToFile(\"%s\", 1, srate, 480, 1000);" % uri,
        "ch = 0; fs = 0; f = 0;",
        "r2 = decodeWavFromFile(\"%s\", ch, 0, f, 2000);" % uri,
        "i = 0; err = 0;",
        "loop(480, (",
        "  err = max(err, abs(gmem[1000 + i] - gmem[2000 + i]));",
        "  i += 1;",
        "));",
        "ch2 = 0; fs2 = 0; f2 = 0;",
        "r3 = decodeWavFromFile(\"%s\", ch2, 96000, f2, 4000);" % uri,
        "ok = (r1 == 1) && (r2 == 1) && (ch == 1) && (f == 480) &&",
        "     (err < 0.000001) && (r3 == 1) && (f2 == 960) ? 1 : 0;",
        "@sample",
        "spl0 = 0.2 * ok;",
        "spl1 = spl0;",
    ])
    rc = set_code(h, code)
    st = get_i(h, "liveprog.status")
    set_i(h, "liveprog.enable", 1)
    src = (ctypes.c_float * (N * 2))()
    dst = (ctypes.c_float * (N * 2))()
    dll.auradsp_process(h, src, dst, N)
    ok = rc == 0 and st == 1 and abs(dst[0] - 0.2) < 1e-6
    check("[W] WAV 写→读回环 + 48k→96k 解码重采样（480→960 帧）", ok,
          "rc=%d st=%d out=%g err=%s" % (rc, st, dst[0], last_err(h)))
    dll.auradsp_destroy(h)
    try:
        os.remove(wav_path)
    except OSError:
        pass


# ---------------------------------------------------------------- [X] 复杂合法脚本
COMPLEX_OK = {
    "deep-nesting": (
        "@init\n@sample\n"
        "spl0 = (0.5 * (0.5 * (0.5 * (0.5 * (0.5 * (0.5 * (0.5 * "
        "(0.5 * (0.5 * (0.5 * (0.5 * (0.5 * (0.5 * (0.5 * (0.5 * (0.5 * "
        "(0.5 * (0.5 * (0.5 * (spl0 * 2 + 2) + 2) + 2) + 2) + 2) + 2) + 2) "
        "+ 2) + 2) + 2) + 2) + 2) + 2) + 2) + 2) + 2) + 2) + 2) + 2));\n"
        "spl1 = spl0;\n"),
    "trig-ternary": (
        "@init\n@sample\nspl0 = (spl0 >= 0) ? sin(spl0 * $PI) : cos(spl0);\n"
        "spl1 = (abs(spl0) < 1) ? sqrt(abs(spl0)) : 0;\n"),
    "loop-while": (
        "@init\ni = 0; acc = 0;\n"
        "@sample\nloop(8, (acc += 1; i += 1;));\n"
        "while (i > 400)\n (i -= 100;);\n"
        "spl0 = 0.01 * acc;\nspl1 = -0.01 * acc;\n"),
    "gmem-legal": (
        "@init\n@sample\ngmem[1000] = spl0;\n"
        "spl0 = gmem[1000] * 0.5;\n"
        "spl1 = gmem[16777215];\n"),
    "strings-hpf": (
        "@init\nn = strlen(\"hello\");\nh = xFloatF(1.5);\n"
        "v = xF2f32(xAdd(h, h));\n"
        "@sample\nspl0 = (n == 5 && abs(v - 3) < 0.001) ? spl0 : 0;\n"
        "spl1 = spl0;\n"),
    "bitwise": (
        "@init\n@sample\nt = (spl0 > 0) ? 1 : 0;\n"
        "t = t & 1;\nspl0 = ((t | 0) == 0) ? spl0 : 0;\nspl1 = spl0;\n"),
}


def complex_scripts():
    h = dll.auradsp_create(48000.0, N)
    for name, code in COMPLEX_OK.items():
        rc = set_code(h, code)
        st = get_i(h, "liveprog.status")
        set_i(h, "liveprog.enable", 1)
        src, dst, stats = run_blocks(h, 2, 48000.0)
        ok = rc == 0 and st == 1 and stats_ok(stats[-1], 1e4)
        check("[X] 复杂脚本 %s" % name, ok,
              "rc=%d st=%d err=%s" % (rc, st, last_err(h)))
        set_i(h, "liveprog.enable", 0)
    dll.auradsp_destroy(h)


# ---------------------------------------------------------------- [Y] 诡异脚本
WEIRD_NO_CRASH = {
    "div-by-zero": "@init\n@sample\nspl0 = spl0 / 0;\nspl1 = spl1 / 0;\n",
    "huge-const": "@init\n@sample\nspl0 = pow(10, 18) * spl0;\n",
    "fft-misuse": "@init\n@sample\nfft(1, 32);\nifft(1, 32);\nspl0 = gmem[1];\nspl1 = 0;\n",
    "neg-roots": "@init\n@sample\nspl0 = sqrt(-1);\nspl1 = log(0);\n",
}


def weird_scripts():
    h = dll.auradsp_create(48000.0, N)
    h_ref = dll.auradsp_create(48000.0, N)
    ref = steady_baseline(h_ref, 48000.0)
    dll.auradsp_destroy(h_ref)
    for name, code in WEIRD_NO_CRASH.items():
        rc = set_code(h, code)
        st = get_i(h, "liveprog.status")
        set_i(h, "liveprog.enable", 1)
        src, dst, stats = run_blocks(h, 2, 48000.0)
        # 只要求编译成功、处理不死；输出允许 inf/nan（EEL 语义）
        check("[Y] 诡异脚本 %s 不崩溃" % name, rc == 0 and st == 1,
              "rc=%d st=%d err=%s" % (rc, st, last_err(h)))
        set_i(h, "liveprog.enable", 0)
        # 有限大值（1e18→钳 10）会给常开级的去直流/平滑留下有界瞬态，
        # 96 块（约 0.96 s）后回到稳态（实测 maxdiff ~1.4e-5）。
        dis = steady_baseline(h, 48000.0, blocks=96)
        diff = max(abs(dis[i] - ref[i]) for i in range(N * 2))
        check("[Y] %s 停用后回到稳态旁路" % name, diff <= 1e-3,
              "maxdiff=%.3g" % diff)
    dll.auradsp_destroy(h)


# ---------------------------------------------------------------- [Z] 非法脚本
BAD_SCRIPTS = {
    "syntax": "@init\nthis is not eel (((\n@sample\nspl0 *= 2;\n",
    "unknown-fn": "@init\n@sample\nfoo(1);\n",
    "sleep": "@init\n@sample\nsleep(100);\n",
    "unbalanced": "@init\nx = (1 + ;\n@sample\nspl0 = 1;\n",
}


def bad_scripts():
    h = dll.auradsp_create(48000.0, N)
    for name, code in BAD_SCRIPTS.items():
        rc = set_code(h, code)
        st = get_i(h, "liveprog.status")
        err = last_err(h)
        check("[Z] 非法脚本 %s 被拒绝" % name,
              rc != 0 and st != 1 and len(err) > 0,
              "rc=%d st=%d err=%r" % (rc, st, err))
    # 拒绝后可恢复：重载合法脚本
    rc = set_code(h, "@init\n@sample\nspl0 = spl0;\n")
    st = get_i(h, "liveprog.status")
    check("[Z] 拒绝后重载合法脚本恢复 status=1", rc == 0 and st == 1,
          "rc=%d st=%d err=%s" % (rc, st, last_err(h)))
    dll.auradsp_destroy(h)


rate_probe()
assets_matrix()
channel_probes()
stream_probe()
wav_roundtrip()
complex_scripts()
weird_scripts()
bad_scripts()

print("=" * 56)
if FAIL:
    print("FAILURES (%d):" % len(FAIL))
    for name in FAIL:
        print("  - " + name)
    sys.exit(1)
print("ALL PASS：liveprog 资产/采样率/声道/流处理矩阵（P-080 随附）")
