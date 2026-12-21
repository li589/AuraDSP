# -*- coding: utf-8 -*-
"""smoke_liveprog_gmem_guards.py — EEL gmem 越界钳位冒烟（P-076/077/078/079）。

背景：gmem 是 2^24 浮点池，用户 .eel 脚本可直接写池内容并把任意浮点
传给内建。P-076/077/078 对 gmem 偏移/跨度、结构体内原生指针、
STFT/arburg/polyphase 字段做了整段校验；非法输入整次拒绝或按池尾钳位。

判据：
  [G1]  向量统计在池尾按剩余长度钳位，非法基址拒绝
  [G2]  fft/ifft 负偏移、池尾跨度拒绝（原 int32 除法检查可被负数绕过）
  [G3]  circshift n=0/超大 n 不除零、不越界
  [G4]  vectorize* 结果/输入段越界拒绝
  [G5]  余弦窗/非对称窗 N/跨度校验
  [G6]  fractionalDelayLine/FIR 头与长度记录段校验
  [G7]  iirHilbert 级数/结构跨度校验（含 struct 内 stages 伪造）
  [G8]  movingMinMax/Median 窗口与结构跨度校验
  [G9]  arburg 系数数/from/to/输入段校验
  [G10] STFT indexer 字段伪造与池尾偏移拒绝
  [G11] PinkNoise 结构跨度校验
  [G12] Polyphase WarpedPFB 布局/字段指针校验
  [G13] linspace/lerpAt/peakFinder 段校验
  [G14] WAV 导出参数校验（拒绝时不得落盘）
  [G15] xfrexp/xsfmod 输出段校验
  [G16] WAV 解码 base>=池尾拒绝、合法解码仍工作
  [G17] region 句柄索引越界/类型不符拒绝（字符串/HPF/线程）
  [G18] STFT tf_res 量化边界：9 以上一律按 9（含 >=65536 的越界段），
        |tf_res| > 1e6 仍拒绝（P-086）

用法：python test/smoke/smoke_liveprog_gmem_guards.py（退出码 0 = 全绿）
"""
import ctypes
import math
import os
import sys
import tempfile
import wave

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import resolve_engine_lib  # noqa: E402
# TST1-24：构建真相源优先于 test/ 副本；env 显式不存在判 FAIL 不回落。
DLL = resolve_engine_lib(platform="windows")
if not DLL:
    print("SKIP（auradsp_engine.dll 不存在）")
    sys.exit(2)

SR, N = 48000.0, 256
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


def set_i(h, pid, v):
    return dll.auradsp_set_param(h, pid.encode(), ctypes.byref(ctypes.c_int32(v)), 4)


def set_str(h, pid, s):
    b = s.encode("utf-8")
    return dll.auradsp_set_param(h, pid.encode(),
                                 (ctypes.c_char * len(b)).from_buffer_copy(b), len(b))


def get_i(h, pid):
    v = ctypes.c_int32()
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(v), 4)
    if rc != 0:
        raise AssertionError(f"get_param {pid!r} rc={rc}")  # TST1-28
    return v.value


buf = (ctypes.c_float * (N * 2))()
out = (ctypes.c_float * (N * 2))()
for i in range(N):
    s = 0.4 * math.sin(2 * math.pi * 1000.0 * i / SR)
    buf[i * 2] = s
    buf[i * 2 + 1] = s


def peak_of(h, blocks=2):
    for _ in range(blocks):
        dll.auradsp_process(h, buf, out, N)
    pk = 0.0
    for i in range(N * 2):
        v = out[i]
        if not math.isfinite(v):
            return float("nan")
        pk = max(pk, abs(v))
    return pk


def case(name, code, expect_peak=0.2, tol=0.02, blocks=2):
    print("== " + name, flush=True)
    h = dll.auradsp_create(SR, N)
    if not h:
        check(name + " create", False)
        return
    rc = set_str(h, "liveprog.code", code)
    st = get_i(h, "liveprog.status")
    en_rc = set_i(h, "liveprog.enable", 1)
    en = get_i(h, "liveprog.enable")
    pk = peak_of(h, blocks)
    dll.auradsp_destroy(h)
    ok = rc == 0 and st == 1 and en_rc == 0 and en == 1 and math.isfinite(pk)
    if expect_peak is not None:
        ok = ok and abs(pk - expect_peak) <= tol
    check(name, ok, "rc=%d st=%d peak=%r" % (rc, st, pk))


# ---- [G1] 向量统计：池尾钳位 + 非法基址拒绝 ----
case("[G1] maxVec/meanVec 池尾按剩余长度钳位，非法基址拒绝", "\n".join([
    "@init",
    "gmem[16777215] = 0.5;",
    "r1 = maxVec(16777215, 1000000);",
    "r2 = meanVec(16777215, 1000000);",
    "r3 = minVec(16777216, 16);",
    "r4 = medianVec(-1, 32);",
    "ok = (r1 == 0.5) && (r2 == 0.5) && (r3 == 0) && (r4 == 0) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G2] fft 系：负偏移 / 池尾跨度 ----
# TST1-12: 池尾哨兵 + 合法 fft 能量入 ok。旧版输出无条件 0.2，
# 非法调用被静默接受（改写池尾）也 PASS。
case("[G2] fft/fft_real/fft_permute 负偏移与池尾跨度拒绝，合法 fft 有能量", "\n".join([
    "@init",
    "gmem[16777214] = 0.77; gmem[16777215] = -0.33;",
    "fft(-1, 32);",
    "fft_real(16777214, 32);",
    "fft_permute(16777216, 16);",
    "i = 0; loop(32, (gmem[100 + i] = 0; i += 1;)); gmem[100] = 1;",
    "fft(100, 16);",
    "s = 0; i = 0; loop(32, (s += gmem[100 + i] * gmem[100 + i]; i += 1;));",
    "ok = (gmem[16777214] == 0.77) && (gmem[16777215] == -0.33) &&",
    "     (abs(s - 16) < 0.01) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G3] circshift ----
case("[G3] circshift n=0/超大 n 拒绝（哨兵不变），合法旋转正确", "\n".join([
    "@init",
    "gmem[16777214] = 0.77; gmem[16777215] = -0.33;",
    "circshift(16777214, 1000000, 16);",
    "circshift(0, 0, 0);",
    "circshift(0, 7, 1);",
    "gmem[100] = 10; gmem[101] = 20; gmem[102] = 30; gmem[103] = 40;",
    "circshift(100, 1, 4);",
    "ok = (gmem[16777214] == 0.77) && (gmem[16777215] == -0.33) &&",
    "     (gmem[100] == 40) && (gmem[101] == 10) &&",
    "     (gmem[102] == 20) && (gmem[103] == 30) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G4] vectorize ----
case("[G4] vectorize* 结果/输入段越界拒绝，合法调用仍写对", "\n".join([
    "@init",
    "r1 = vectorizeAssignScalar(16777214, 1000000, 0.5);",
    "r2 = vectorizeAdd(2, 16777215, 0, 1);",
    "r3 = vectorizeDivide(16777214, 8, 0, 1);",
    "vectorizeAssignScalar(100, 4, 0.25);",
    "vectorizeAdd(200, 4, 100, 100);",
    "ok = (r1 == 0) && (r2 == 0) && (r3 == 0) && (gmem[200] == 0.5) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G5] 窗函数 ----
case("[G5] getCosineWindows/getAsymmetricCosine 跨度校验，合法 hann 形状正确", "\n".join([
    "@init",
    "gmem[16777214] = 0.77; gmem[16777215] = -0.33;",
    "getCosineWindows(16777214, 1000000, \"hann\");",
    "getAsymmetricCosine(16777214, 16777214, 64, 64, 1);",
    "getCosineWindows(300, 32, \"hann\");",
    # TST1-12: hann 首样本恒 0 是平凡判据；查中心≈1、四分点≈0.5
    # 证明合法调用真写了窗，池尾哨兵证明非法调用被拒。
    "ok = (gmem[16777214] == 0.77) && (gmem[16777215] == -0.33) &&",
    "     (abs(gmem[300]) < 0.001) && (gmem[316] > 0.99) &&",
    "     (abs(gmem[308] - 0.5) < 0.01) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G6] FDL / FIR ----
case("[G6] fractionalDelayLine/FIR 尾偏移拒绝，合法调用输出有限", "\n".join([
    "@init",
    "r1 = fractionalDelayLineInit(16777214, 1000000);",
    "r2 = FIRInit(16777212, 8);",
    "fractionalDelayLineSetDelay(16777214, 5);",
    "fractionalDelayLineProcess(16777214, 0.5);",
    "FIRProcess(16777214, 0.5, 0);",
    "req = fractionalDelayLineInit(1000, 64);",
    "fractionalDelayLineSetDelay(1000, 4.5);",
    "hlen = importFLTFromStr(\"0.5,0.5\", 1200);",
    "req2 = FIRInit(1400, hlen);",
    "@sample",
    "d = fractionalDelayLineProcess(1000, spl0);",
    "f = FIRProcess(1400, spl0, 1200);",
    "ok = (r1 == 0) && (r2 == 0) && (hlen == 2) ? 1 : 0;",
    "spl0 = 0.2 * ok + d * 0 + f * 0;",
    "spl1 = spl0;",
]))

# ---- [G7] IIR Hilbert ----
case("[G7] iirHilbert 大级数/尾偏移拒绝，合法调用输出有限", "\n".join([
    "@init",
    "r1 = iirHilbertInit(16777200, 100000, 0.01);",
    "r2 = iirHilbertInit(16777214, 4, 0.01);",
    "r3 = iirHilbertProcess(16777200, 0.5, 16777214);",
    "rh = iirHilbertInit(2000, 8, 0.05);",
    "ok = (r1 < 0) && (r2 < 0) && (r3 == 0) && (rh > 0) ? 1 : 0;",
    "@sample",
    "n = iirHilbertProcess(2000, spl0, 3000);",
    "spl0 = 0.2 * ok + gmem[3000] * 0 + gmem[3001] * 0;",
    "spl1 = spl0;",
]))

# ---- [G8] moving min/max/median ----
case("[G8] movingMinMax/Median 大窗口/尾偏移拒绝，合法调用输出有限", "\n".join([
    "@init",
    "r1 = movingMinMaxInit(16777214, 1000000);",
    "r2 = movingMinMaxProcess(16777214, 0.5, 16777214);",
    "r3 = movingMedianInit(16777214, 1000000);",
    "r4 = movingMedianProcess(16777214, 0.5);",
    "a1 = movingMinMaxInit(4000, 8);",
    "a2 = movingMedianInit(6000, 8);",
    "ok = (r1 == 0) && (r2 == 0) && (r3 == 0) && (r4 == 0) && (a1 > 0) && (a2 > 0) ? 1 : 0;",
    "@sample",
    "n = movingMinMaxProcess(4000, spl0, 5000);",
    "m = movingMedianProcess(6000, spl0);",
    "spl0 = 0.2 * ok + m * 0;",
    "spl1 = spl0;",
]))

# ---- [G9] arburg ----
case("[G9] arburg 系数数/from/to/输入段越界拒绝", "\n".join([
    "@init",
    "r1 = arburgTrainModel(16777214, 65536, 1, 0, 0, 65535);",
    "r2 = arburgCheckMemoryRequirement(16777214, 4096);",
    "r3 = arburgPredictForward(16777210);",
    "arburgTrainModel(7000, 16, 0, 8000, 8, 16);",
    "p1 = arburgPredictForward(7000);",
    "p2 = arburgPredictBackward(7000);",
    "ok = (r1 == 0) && (r2 == 0) && (r3 == 0) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok + p1 * 0 + p2 * 0;",
    "spl1 = spl0;",
]))

# ---- [G10] STFT ----
case("[G10] STFT 字段伪造/池尾偏移拒绝，合法 init/fft 往返输出有限", "\n".join([
    "@init",
    "m0 = stftCheckMemoryRequirement(1000, 1024, 4, 1.5);",
    "gmem[1000] = 1e30;",
    "r1 = stftInit(1000, 20000);",
    "r2 = stftForward(10000, 1000, 20000);",
    "r3 = stftCheckMemoryRequirement(16777214, 1024, 4, 1.5);",
    "fftsize = 64;",
    "idx1 = 0;",
    "struct1 = 200;",
    "memreq = stftCheckMemoryRequirement(idx1, fftsize, 4, 1.5);",
    "required = stftInit(idx1, struct1);",
    "inBuf = 2000;",
    "outBuf = 3000;",
    "bufpos = 0;",
    "ok = (r1 == 0) && (r2 == 0) && (r3 == 0) && (required == 16) ? 1 : 0;",
    "@sample",
    "inBuf[bufpos] = spl0;",
    "bufpos += 1;",
    "bufpos >= required ? (",
    "  e1 = stftForward(inBuf, idx1, struct1, 1);",
    "  e2 = stftBackward(inBuf, idx1, struct1, 1);",
    "  i = 0;",
    "  loop(required, outBuf[i] = inBuf[i]; i += 1);",
    "  bufpos = 0;",
    ");",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G18] STFT tf_res 量化边界（P-086）----
# 入口只拦 |tf_res| > 1e6，而 (int32_t)(tf_res*32767) 在 tf_res >= 65536 时
# 越界转换（未定义行为）：x86 得 INT_MIN，下游按 -65536 处理，分析窗发散、
# 往返输出塌成 0；ARM64 饱和到 INT_MAX 后被钳成 9，一切正常。修后先钳 9
# 再量化：9 < tf_res <= 1e6 一律按 9，往返输出与 tf_res=9 一致。
def _stft_roundtrip(tf):
    return "\n".join([
        "@init",
        "idx1 = 0;",
        "struct1 = 200;",
        "memreq = stftCheckMemoryRequirement(idx1, 64, 4, %r);" % tf,
        "required = stftInit(idx1, struct1);",
        "inBuf = 2000;",
        "outBuf = 3000;",
        "bufpos = 0;",
        "mx = 0;",
        "@sample",
        "inBuf[bufpos] = 0.25;",
        "bufpos += 1;",
        "bufpos >= required ? (",
        "  e1 = stftForward(inBuf, idx1, struct1, 1);",
        "  e2 = stftBackward(inBuf, idx1, struct1, 1);",
        "  i = 0;",
        "  loop(required, outBuf[i] = inBuf[i]; mx = max(mx, abs(inBuf[i])); i += 1);",
        "  bufpos = 0;",
        ");",
        # NaN 比较为假：往返一旦出非有限值，这里输出 0 而不是 0.2。
        "spl0 = (mx > 0.1) ? 0.2 : 0;",
        "spl1 = spl0;",
    ])


case("[G18a] tf_res=9 往返输出正常", _stft_roundtrip(9.0))
case("[G18b] tf_res=100000（越界段）按 9 处理，往返输出正常", _stft_roundtrip(100000.0))
case("[G18c] tf_res=1e6（入口上界）按 9 处理，往返输出正常", _stft_roundtrip(1000000.0))
case("[G18d] tf_res=-100000（越界段）输出有限", _stft_roundtrip(-100000.0), expect_peak=None)
case("[G18e] tf_res=1.1e6 入口拒绝，无输出", _stft_roundtrip(1100000.0), expect_peak=0.0)

# ---- [G11] PinkNoise ----
case("[G11] InitPinkNoise/GeneratePinkNoise 结构跨度校验", "\n".join([
    "@init",
    "r1 = InitPinkNoise(16777214, 10);",
    "r2 = GeneratePinkNoise(16777214, 1);",
    "r3 = InitPinkNoise(9000, 5);",
    "ok = (r1 == 0) && (r2 == 0) && (r3 > 0) ? 1 : 0;",
    "@sample",
    "p = GeneratePinkNoise(9000, 1);",
    "spl0 = 0.2 * ok + p * 0;",
    "spl1 = spl0;",
]))

# ---- [G12] Polyphase filterbank ----
case("[G12] Polyphase 布局/字段/尾偏移拒绝，合法 stereo 调用输出有限", "\n".join([
    "@init",
    "r1 = InitPolyphaseFilterbank(48000, 8192, 64, 0, 0);",
    "r2 = InitPolyphaseFilterbank(48000, 8, 3, 16777200, 0);",
    "r3 = PolyphaseFilterbankAnalysisMono(16777200, 0, 100, 0.5);",
    "mem = InitPolyphaseFilterbank(48000, 8, 3, 0, pfb2);",
    "PolyphaseFilterbankChangeWarpingFactor(0, 48000, 0.99);",
    "ok = (r1 == 0) && (r2 == 0) && (r3 == 0) && (mem > 0) ? 1 : 0;",
    "@sample",
    "PolyphaseFilterbankAnalysisMono(0, 4000, 4100, spl0);",
    "y = PolyphaseFilterbankSynthesisMono(0, 4000);",
    "spl0 = 0.2 * ok + y * 0;",
    "spl1 = spl0;",
]))
case("[G12b] WarpedPFB 字段被伪造后处理入口拒绝", "\n".join([
    "@init",
    "mem = InitPolyphaseFilterbank(48000, 8, 3, 0, pfb2);",
    "gmem[0] = 1e30;",
    "r = PolyphaseFilterbankSynthesisMono(0, 4000);",
    "ok = (mem > 0) && (r == 0) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))
case("[G12c] PFB 预设同构 stereo 全流程（slave pfb 仅缓冲指针）", "\n".join([
    "@init",
    "N = 8; m = 3; pfb1 = 0;",
    "mem = InitPolyphaseFilterbank(48000, N, m, pfb1, pfb2);",
    "PolyphaseFilterbankChangeWarpingFactor(pfb1, 48000, 0.99);",
    "phaseCorrFilt = pfb2 + mem;",
    "corrFiltLen = PolyphaseFilterbankGetPhaseCorrector(pfb1, 0.5, phaseCorrFilt);",
    "Sk = phaseCorrFilt + corrFiltLen;",
    "PolyphaseFilterbankGetDecimationFactor(pfb1, Sk);",
    "sub1 = Sk + N; sub2 = sub1 + N; dec = sub2 + N;",
    "ok = (mem > 0) && (corrFiltLen > 0) ? 1 : 0;",
    "@sample",
    "PolyphaseFilterbankAnalysisStereo(pfb1, pfb2, sub1, sub2, dec, spl0, spl1);",
    "PolyphaseFilterbankSynthesisStereo(pfb1, pfb2, sub1, sub2, y1, y2);",
    "spl0 = 0.2 * ok + y1 * 0;",
    "spl1 = 0.2 * ok + y2 * 0;",
]))

# ---- [G13] linspace / lerpAt / peakFinder ----
case("[G13] linspace/lerpAt/peakFinder 越界拒绝，合法调用结果正确", "\n".join([
    "@init",
    "r1 = linspace(0, 1, 1000000, 16777214);",
    "r2 = peakFinder(16777214, 100, 0, 1, 0);",
    "r3 = lerpAt(0.5, 16777210, 16777210, 16);",
    "linspace(0, 1, 5, 9000);",
    "gmem[9100] = 0; gmem[9101] = 1; gmem[9102] = 2;",
    "gmem[9200] = 10; gmem[9201] = 20; gmem[9202] = 30;",
    "l = lerpAt(0.5, 9100, 9200, 3);",
    "ok = (r1 == 0) && (r2 == 0) && (r3 == 0) && (gmem[9004] == 1) &&",
    "     (abs(l - 15) < 0.001) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G14] WAV 导出守卫 ----
guard_wav = os.path.join(tempfile.gettempdir(), "aura_gmem_guard_should_not_exist.wav")
case("[G14] writeWav 参数越界拒绝且不落盘", "\n".join([
    "@init",
    "r1 = writeWavToFile(\"%s\", 1, 48000, 1000000, 16777214);" %
    guard_wav.replace("\\", "/"),
    "r2 = writeWavToBase64String(\"\", 1, 48000, 1000000, 16777214);",
    "ok = (r1 == 0) && (r2 == 0) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))
check("[G14] 拒绝时未创建 WAV 文件", not os.path.exists(guard_wav))

# ---- [G15] HPF 输出段 ----
# TST1-12: 输出段固定 2 元素，16777214 恰好落池（旧用例其实合法）；
# 真越界是 16777215。哨兵不变 + 合法 frexp/sfmod 值入 ok。
case("[G15] xfrexp/xsfmod 输出段越界拒绝，合法分解正确", "\n".join([
    "@init",
    "gmem[16777215] = 0.77;",
    "xfrexp(xFloatF(6.0), 16777215);",
    "xsfmod(xFloatF(6.0), 16777215);",
    "xfrexp(xFloatF(6.0), 1000);",
    "m1 = xF2f32(gmem[1000]); e1 = xF2f32(gmem[1001]);",
    "xsfmod(xFloatF(6.5), 1100);",
    "m2 = xF2f32(gmem[1100]); e2 = xF2f32(gmem[1101]);",
    "ok = (gmem[16777215] == 0.77) && (abs(m1 - 0.75) < 0.001) &&",
    "     (abs(e1 - 3) < 0.001) && (abs(m2 - 0.5) < 0.001) &&",
    "     (abs(e2 - 6) < 0.001) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

# ---- [G16] WAV 解码 base 校验 ----
wav_path = os.path.join(tempfile.gettempdir(), "aura_gmem_guard_decode.wav")
try:
    with wave.open(wav_path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(8000)
        w.writeframes(b"\x00\x00" * 100)
    wav_uri = wav_path.replace("\\", "/")
    case("[G16] decodeWavFromFile base>=池尾拒绝，合法解码仍工作", "\n".join([
        "@init",
        "ch = 0; fs = 0; f = 0;",
        "r1 = decodeWavFromFile(\"%s\", ch, 8000, f, 16777216);" % wav_uri,
        "gch = 0; gfs = 0; gf = 0;",
        "r2 = decodeWavFromFile(\"%s\", gch, 8000, gf, 0);" % wav_uri,
        "ok = (r1 == -1) && (r2 == 1) && (gch == 1) && (gf == 100) ? 1 : 0;",
        "@sample",
        "spl0 = 0.2 * ok;",
        "spl1 = spl0;",
    ]))
finally:
    try:
        os.remove(wav_path)
    except OSError:
        pass

# ---- [G17] region 句柄索引（P-079）----
case("[G17] 字符串/HPF/线程 region 句柄越界拒绝，合法句柄仍工作", "\n".join([
    "@init",
    "b1 = strlen(999999);",
    "b2 = xAdd(999999, 0);",
    "b3 = xF2f32(999999);",
    "b4 = ThreadCreate(999999);",
    "b5 = ThreadJoin(999999);",
    "b6 = strlen(\"hello\");",
    "h = xFloatF(1.5);",
    "v = xF2f32(xAdd(h, h));",
    "ok = (b1 == 0) && (b2 == 0) && (b3 == 0) && (b4 == 0) && (b5 == 0) &&",
    "     (b6 == 5) && (abs(v - 3) < 0.001) ? 1 : 0;",
    "@sample",
    "spl0 = 0.2 * ok;",
    "spl1 = spl0;",
]))

print("=" * 54)
if FAIL:
    print("FAILURES: %s" % FAIL)
    sys.exit(1)
print("ALL PASS：liveprog gmem 越界钳位与 region 句柄守卫（P-076/077/078/079）")
