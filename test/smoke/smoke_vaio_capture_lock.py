# smoke_vaio_capture_lock.py — VAIO 捕获格式锁 + 读端换算门（WIN-21）。
#
# 背景（docs/20-执行/VAIO捕获格式锁与麦克风音质修复-实施计划-2026-12-13.md）：
# 捕获 pin 旧实现与渲染 pin 共用一张宽范围表，Windows 于是把捕获端点协商到
# 44.1 kHz/16 bit；环却按渲染端点（48 kHz）写入，读端再按捕获流字节率逐字节
# 直拷 —— 麦克风整体降调 -8.1%，且每秒净积压 3900 帧，约 33.7 s 填满 1 MiB
# 环后整段前跳 2.74 s。
#
# 修复后的契约：
#   ① 捕获 pin 只发布 48k/2ch 的 PCM16/24/32 与 float32 范围（AuraVaoTables.h）；
#   ② DataRangeIntersection 对捕获 pin 的具体格式提案严格校验，不一致返回
#      STATUS_NO_MATCH，绝不改写提案后返回（MiniportWaveRT.cpp）；
#   ③ Init/SetFormat 捕获方向走 AuraControlDevice_SetCaptureFormat 再校验一次
#      （MiniportWaveRTStream.cpp，fail-closed）；
#   ④ 读端无论在环里遇到什么几何，都由 AuraCaptureConvert.h 换算到捕获流
#      几何：速率线性插值 + 声道映射 + 位深/子格式编解码；几何一致才走直拷。
#
# 本门：① 源码断言钉住 ①②③④ 的接线；② 把真实 AuraCaptureConvert.h 宿主编译
# 实跑数值断言（音高守恒、长度/相位不变量、声道映射、24-in-32/16 位解码、
# 回绕、几何一致快路）。无宿主编译器时数值部分 SKIP（与 smoke_vaio_formats
# 同口径），源码断言恒跑。
import os
import re
import shutil
import subprocess
import sys

try:
    sys.stdout.reconfigure(errors='replace')
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DRV = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
                   '01_vaio_driver', 'src')
COMMON = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers', 'common')
IPC = os.path.join(COMMON, 'AuraVaioIpc.h')
BUILD = os.path.join(ROOT, 'test', 'build', 'vaio-capture-lock')

MAIN = r'''
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include "AuraCaptureConvert.h"

static int failures = 0;
static const double kPi = 3.14159265358979323846;

static void chk(bool cond, const char* msg) {
    if (!cond) { std::printf("FAIL: %s\n", msg); ++failures; }
}
static void chkNear(double got, double want, double eps, const char* msg) {
    if (std::fabs(got - want) > eps) {
        std::printf("FAIL: %s (got %.9g want %.9g +/- %.3g)\n", msg, got, want, eps);
        ++failures;
    }
}
static AURA_CAP_GEOMETRY G(unsigned long rate, unsigned long ch,
                           unsigned long cont, unsigned long valid,
                           unsigned long kind) {
    AURA_CAP_GEOMETRY g;
    g.SampleRate = rate; g.Channels = ch; g.ContainerBits = cont;
    g.ValidBits = valid; g.FormatKind = kind;
    return g;
}
static void putConst(std::vector<unsigned char>& buf,
                     const AURA_CAP_GEOMETRY& g, unsigned long frames,
                     const float* vals) {
    const unsigned long fb = AuraCapFrameBytes(&g);
    for (unsigned long i = 0; i < frames; ++i)
        AuraCapEncodeFrame(vals, buf.data() + i * fb, &g);
}
static void putSine(std::vector<unsigned char>& buf,
                    const AURA_CAP_GEOMETRY& g, unsigned long frames,
                    double freq, float amp) {
    const unsigned long fb = AuraCapFrameBytes(&g);
    std::vector<float> f(g.Channels);
    for (unsigned long i = 0; i < frames; ++i) {
        const float v = (float)(amp * std::sin(
            2.0 * kPi * freq * (double)i / (double)g.SampleRate));
        for (unsigned long c = 0; c < g.Channels; ++c)
            f[c] = (c == 1) ? -v : v;   /* 右声道反相，声道互换会立即显形 */
        AuraCapEncodeFrame(f.data(), buf.data() + i * fb, &g);
    }
}
static void decodeAll(const unsigned char* raw, unsigned long frames,
                      const AURA_CAP_GEOMETRY& g, std::vector<float>& out) {
    const unsigned long fb = AuraCapFrameBytes(&g);
    out.resize((size_t)frames * g.Channels);
    for (unsigned long i = 0; i < frames; ++i)
        AuraCapDecodeFrame(raw + i * fb, &g, out.data() + i * g.Channels);
}
static double pitchHz(const std::vector<float>& x, unsigned long ch,
                      unsigned long rate) {
    const unsigned long n = (unsigned long)(x.size() / ch);
    unsigned long cross = 0;
    for (unsigned long i = 1; i < n; ++i)
        if (x[(i - 1) * ch] < 0.0f && x[i * ch] >= 0.0f) ++cross;
    if (n < 2) return 0.0;
    return (double)cross * (double)rate / (double)(n - 1);
}

int main() {
    /* ---------- 1. 格式/几何基础 ---------- */
    {
        AURA_CAP_GEOMETRY f32 = G(48000, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY in32 = G(44100, 8, 32, 24, 1);
        chk(AuraCapFrameBytes(&f32) == 8, "frame bytes f32 2ch");
        chk(AuraCapFrameBytes(&in32) == 32, "frame bytes 24-in-32 8ch");
        chk(AuraCapFormatSupported(&f32), "f32 2ch supported");
        chk(AuraCapFormatSupported(&in32), "24-in-32 8ch supported");
        AURA_CAP_GEOMETRY bad1 = G(48000, 2, 16, 16, 2);
        AURA_CAP_GEOMETRY bad2 = G(48000, 0, 32, 32, 2);
        AURA_CAP_GEOMETRY bad3 = G(4000, 2, 16, 16, 1);
        AURA_CAP_GEOMETRY bad4 = G(48000, 2, 32, 40, 1);
        AURA_CAP_GEOMETRY lg1 = G(48000, 2, 32, 32, 0);
        AURA_CAP_GEOMETRY lg2 = G(48000, 2, 16, 16, 0);
        chk(!AuraCapFormatSupported(&bad1),
            "float/16-bit nonsense rejected");
        chk(!AuraCapFormatSupported(&bad2),
            "0 channel rejected");
        chk(!AuraCapFormatSupported(&bad3),
            "rate below 8 kHz rejected");
        chk(AuraCapFormatSupported(&bad4),
            "valid bits > container normalizes to container");
        chk(AuraCapNormalizeValidBits(32, 40) == 32,
            "normalize clamps valid bits above container");
        chk(AuraCapEffectiveKind(&lg1) == 2,
            "legacy 32-bit container infers float");
        chk(AuraCapEffectiveKind(&lg2) == 1,
            "legacy 16-bit container infers PCM");

        AURA_CAP_GEOMETRY a = G(48000, 2, 32, 0, 2);
        AURA_CAP_GEOMETRY b = G(48000, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY c = G(48000, 2, 32, 32, 0);
        chk(AuraCapGeometryEqual(&a, &b), "valid=0 equals container");
        chk(AuraCapGeometryEqual(&b, &c), "kind=0 infers equal float geometry");
        AURA_CAP_GEOMETRY d24 = G(48000, 2, 32, 24, 1);
        chk(!AuraCapGeometryEqual(&b, &d24),
            "24-in-32 differs from float32");
    }

    /* ---------- 2. 速率换算的精确边界 ---------- */
    {
        AURA_CAP_GEOMETRY ring44 = G(44100, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY cap48 = G(48000, 2, 32, 32, 2);
        AURA_CAP_XFORM x;
        AuraCapXformReset(&x, &ring44, &cap48);
        chk(x.Convert == 1, "44.1k ring -> 48k cap needs conversion");
        chkNear(AuraCapRatio(&x), 0.91875, 1e-12, "ratio 44.1/48");
        chk(AuraCapInputFrames(&x, 480) == 442,
            "480 out frames need 442 ring frames (incl. lookahead)");
        chk(AuraCapMaxOutputFrames(&x, 442) == 480,
            "442 ring frames yield exactly 480 out frames");

        AURA_CAP_GEOMETRY ring48 = G(48000, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY cap44 = G(44100, 2, 32, 32, 2);
        AuraCapXformReset(&x, &ring48, &cap44);
        chkNear(AuraCapRatio(&x), 48000.0 / 44100.0, 1e-12, "ratio 48/44.1");
        chk(AuraCapInputFrames(&x, 44100) == 48000,
            "44100 out frames need 48000 ring frames");
        chk(AuraCapMaxOutputFrames(&x, 48000) == 44100,
            "48000 ring frames yield exactly 44100 out frames");
        chk(AuraCapMaxOutputFrames(&x, 1) == 0,
            "single input frame cannot interpolate");
    }

    /* ---------- 3. 音高守恒：48k 环 -> 44.1k 捕获（旧故障 919 Hz） ---------- */
    {
        AURA_CAP_GEOMETRY rg = G(48000, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY cg = G(44100, 2, 32, 32, 2);
        const unsigned long frames = 48000;          /* 1.0 s */
        const unsigned long rfb = AuraCapFrameBytes(&rg);
        const unsigned long cfb = AuraCapFrameBytes(&cg);
        std::vector<unsigned char> ring(frames * rfb);
        putSine(ring, rg, frames, 1000.0, 0.5f);

        AURA_CAP_XFORM x;
        AuraCapXformReset(&x, &rg, &cg);
        std::vector<unsigned char> out(4096 * cfb);
        std::vector<unsigned char> all;
        unsigned long readOff = 0;
        unsigned long avail = frames;
        while (avail >= 2) {
            unsigned long consumed = 0;
            unsigned long produced = AuraCapProduceRing(
                &x, ring.data(), (unsigned long)ring.size(), readOff, avail,
                out.data(), 4096, &consumed);
            chk(consumed <= avail, "consumed <= available");
            chk(x.Phase >= 0.0 && x.Phase < 1.0, "phase stays in [0,1)");
            if (produced == 0) break;
            chk(produced <= 4096, "produced <= requested");
            all.insert(all.end(), out.begin(), out.begin() + produced * cfb);
            if (consumed == 0) break;
            readOff = (readOff + consumed * rfb) % (unsigned long)ring.size();
            avail -= consumed;
        }
        std::vector<float> f;
        decodeAll(all.data(), (unsigned long)(all.size() / cfb), cg, f);
        const double hz = pitchHz(f, cg.Channels, cg.SampleRate);
        chkNear(hz, 1000.0, 3.0, "1 kHz survives 48k->44.1k resample");
        chk(hz > 950.0, "byte-copy 919 Hz artifact is gone");
        chkNear((double)(f.size() / cg.Channels), 44100.0, 64.0,
                "converted length follows 44.1 kHz capture rate");
    }

    /* ---------- 4. 音高守恒：44.1k 环 -> 48k 捕获（反方向） ---------- */
    {
        AURA_CAP_GEOMETRY rg = G(44100, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY cg = G(48000, 2, 32, 32, 2);
        const unsigned long frames = 44101;          /* 1.0 s + 1 lookahead frame */
        const unsigned long rfb = AuraCapFrameBytes(&rg);
        const unsigned long cfb = AuraCapFrameBytes(&cg);
        std::vector<unsigned char> ring(frames * rfb);
        putSine(ring, rg, frames, 1000.0, 0.5f);
        AURA_CAP_XFORM x;
        AuraCapXformReset(&x, &rg, &cg);
        std::vector<unsigned char> out(48000 * cfb);
        unsigned long consumed = 0;
        const unsigned long produced = AuraCapProduceRing(
            &x, ring.data(), (unsigned long)ring.size(), 0, frames,
            out.data(), 48000, &consumed);
        chk(produced == 48000, "44101 ring frames produce 48000 out frames");
        chk(consumed == 44100, "exactly one second of ring frames consumed");
        chk(x.Phase == 0.0, "phase returns to zero after an exact second");
        std::vector<float> f;
        decodeAll(out.data(), produced, cg, f);
        chkNear(pitchHz(f, cg.Channels, cg.SampleRate), 1000.0, 3.0,
                "1 kHz survives 44.1k->48k resample");
    }

    /* ---------- 5. 声道映射 ---------- */
    {
        /* 8 -> 2：只取前两声道，其余丢弃 */
        AURA_CAP_GEOMETRY rg = G(48000, 8, 32, 32, 2);
        AURA_CAP_GEOMETRY cg = G(48000, 2, 32, 32, 2);
        const unsigned long rfb = AuraCapFrameBytes(&rg);
        const unsigned long cfb = AuraCapFrameBytes(&cg);
        std::vector<unsigned char> ring(16 * rfb);
        float v[8];
        for (unsigned long c = 0; c < 8; ++c) v[c] = 0.05f * (float)(c + 1);
        putConst(ring, rg, 16, v);
        AURA_CAP_XFORM x;
        AuraCapXformReset(&x, &rg, &cg);
        std::vector<unsigned char> out(16 * cfb);
        unsigned long consumed = 0;
        const unsigned long produced = AuraCapProduceRing(
            &x, ring.data(), (unsigned long)ring.size(), 0, 16,
            out.data(), 16, &consumed);
        std::vector<float> f;
        decodeAll(out.data(), produced, cg, f);
        chkNear(f[0], 0.05, 1e-6, "8->2 keeps ch0");
        chkNear(f[1], 0.10, 1e-6, "8->2 keeps ch1");
        chk(f[0] != f[1], "8->2 does not average channels");
        chk(f[2 * 1] == f[0] && f[2 * 1 + 1] == f[1],
            "8->2 mapping is stable frame to frame");

        /* mono -> stereo：复制 */
        AURA_CAP_GEOMETRY mg = G(48000, 1, 32, 32, 2);
        std::vector<unsigned char> mono(8 * AuraCapFrameBytes(&mg));
        float m = 0.3f;
        putConst(mono, mg, 8, &m);
        AuraCapXformReset(&x, &mg, &cg);
        unsigned long c2 = 0;
        const unsigned long p2 = AuraCapProduceRing(
            &x, mono.data(), (unsigned long)mono.size(), 0, 8,
            out.data(), 8, &c2);
        decodeAll(out.data(), p2, cg, f);
        chkNear(f[0], 0.3, 1e-6, "mono->stereo ch0");
        chkNear(f[1], 0.3, 1e-6, "mono->stereo ch1");

        /* 2 -> 6：超宽声道补零（捕获 pin 实际只有 2ch，防御未来放宽） */
        AURA_CAP_GEOMETRY sg = G(48000, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY x6 = G(48000, 6, 32, 32, 2);
        std::vector<unsigned char> st(8 * AuraCapFrameBytes(&sg));
        float sv[2] = {0.1f, 0.2f};
        putConst(st, sg, 8, sv);
        AuraCapXformReset(&x, &sg, &x6);
        std::vector<unsigned char> out6(8 * AuraCapFrameBytes(&x6));
        unsigned long c3 = 0;
        const unsigned long p3 = AuraCapProduceRing(
            &x, st.data(), (unsigned long)st.size(), 0, 8,
            out6.data(), 8, &c3);
        std::vector<float> f6;
        decodeAll(out6.data(), p3, x6, f6);
        chkNear(f6[0], 0.1, 1e-6, "2->6 ch0");
        chkNear(f6[1], 0.2, 1e-6, "2->6 ch1");
        for (unsigned long c = 2; c < 6; ++c)
            chk(f6[c] == 0.0f, "2->6 missing channels are zero");
    }

    /* ---------- 6. 位深/子格式解码 ---------- */
    {
        AURA_CAP_GEOMETRY cg = G(48000, 2, 32, 32, 2);
        AURA_CAP_XFORM x;

        /* PCM16：-32768 -> -1.0, 0x4000 -> +0.5 */
        AURA_CAP_GEOMETRY r16 = G(48000, 2, 16, 16, 1);
        std::vector<unsigned char> ring16(4 * AuraCapFrameBytes(&r16));
        float v16[2] = {-1.0f, 0.5f};
        putConst(ring16, r16, 4, v16);
        AuraCapXformReset(&x, &r16, &cg);
        std::vector<unsigned char> out16(4 * AuraCapFrameBytes(&cg));
        unsigned long c16 = 0;
        const unsigned long p16 = AuraCapProduceRing(
            &x, ring16.data(), (unsigned long)ring16.size(), 0, 4,
            out16.data(), 4, &c16);
        std::vector<float> f16;
        decodeAll(out16.data(), p16, cg, f16);
        chkNear(f16[0], -1.0, 1e-7, "pcm16 -1.0");
        chkNear(f16[1], 0.5, 1e-7, "pcm16 +0.5");

        /* 24-in-32：有效 24 位在容器高位 */
        AURA_CAP_GEOMETRY r24i = G(48000, 2, 32, 24, 1);
        std::vector<unsigned char> ring24(4 * AuraCapFrameBytes(&r24i));
        float v24[2] = {0.5f, -1.0f};
        putConst(ring24, r24i, 4, v24);
        AuraCapXformReset(&x, &r24i, &cg);
        std::vector<unsigned char> out24(4 * AuraCapFrameBytes(&cg));
        unsigned long c24 = 0;
        const unsigned long p24 = AuraCapProduceRing(
            &x, ring24.data(), (unsigned long)ring24.size(), 0, 4,
            out24.data(), 4, &c24);
        std::vector<float> f24;
        decodeAll(out24.data(), p24, cg, f24);
        chkNear(f24[0], 0.5, 1e-7, "24-in-32 +0.5");
        chkNear(f24[1], -1.0, 1e-7, "24-in-32 -1.0");

        /* 24 位紧密（3 字节） */
        AURA_CAP_GEOMETRY r24p = G(48000, 1, 24, 24, 1);
        std::vector<unsigned char> ringp(4 * AuraCapFrameBytes(&r24p));
        float vp = -0.5f;
        putConst(ringp, r24p, 4, &vp);
        AURA_CAP_XFORM xp;
        AuraCapXformReset(&xp, &r24p, &cg);
        std::vector<unsigned char> outp(4 * AuraCapFrameBytes(&cg));
        unsigned long cp = 0;
        const unsigned long pp = AuraCapProduceRing(
            &xp, ringp.data(), (unsigned long)ringp.size(), 0, 4,
            outp.data(), 4, &cp);
        std::vector<float> fp;
        decodeAll(outp.data(), pp, cg, fp);
        chkNear(fp[0], -0.5, 1e-7, "packed pcm24 -0.5");

        /* f32 环 -> PCM16 捕获：端点构建器可能选 16 位设备格式 */
        {
            AURA_CAP_GEOMETRY rf = G(48000, 2, 32, 32, 2);
            AURA_CAP_GEOMETRY cp16 = G(48000, 2, 16, 16, 1);
            std::vector<unsigned char> r(4 * AuraCapFrameBytes(&rf));
            float v[2] = {0.5f, -0.5f};
            putConst(r, rf, 4, v);
            AURA_CAP_XFORM xf;
            AuraCapXformReset(&xf, &rf, &cp16);
            std::vector<unsigned char> o(4 * AuraCapFrameBytes(&cp16));
            unsigned long cc = 0;
            const unsigned long p = AuraCapProduceRing(
                &xf, r.data(), (unsigned long)r.size(), 0, 4,
                o.data(), 4, &cc);
            std::vector<float> ff;
            decodeAll(o.data(), p, cp16, ff);
            chkNear(ff[0], 0.5, 1e-4, "f32 ring -> pcm16 cap +0.5");
            chkNear(ff[1], -0.5, 1e-4, "f32 ring -> pcm16 cap -0.5");
        }

        /* f32 环 -> PCM24 紧密捕获 */
        {
            AURA_CAP_GEOMETRY rf = G(48000, 2, 32, 32, 2);
            AURA_CAP_GEOMETRY cp24 = G(48000, 2, 24, 24, 1);
            std::vector<unsigned char> r(4 * AuraCapFrameBytes(&rf));
            float v[2] = {0.25f, -0.25f};
            putConst(r, rf, 4, v);
            AURA_CAP_XFORM xf;
            AuraCapXformReset(&xf, &rf, &cp24);
            std::vector<unsigned char> o(4 * AuraCapFrameBytes(&cp24));
            unsigned long cc = 0;
            const unsigned long p = AuraCapProduceRing(
                &xf, r.data(), (unsigned long)r.size(), 0, 4,
                o.data(), 4, &cc);
            std::vector<float> ff;
            decodeAll(o.data(), p, cp24, ff);
            chkNear(ff[0], 0.25, 1e-5, "f32 ring -> pcm24 cap +0.25");
            chkNear(ff[1], -0.25, 1e-5, "f32 ring -> pcm24 cap -0.25");
        }
    }

    /* ---------- 7. 几何一致快路与回绕 ---------- */
    {
        AURA_CAP_GEOMETRY g = G(48000, 2, 32, 32, 2);
        const unsigned long fb = AuraCapFrameBytes(&g);
        std::vector<unsigned char> ring(32 * fb);
        std::vector<float> ramp(g.Channels);
        for (unsigned long i = 0; i < 32; ++i) {
            ramp[0] = (float)(i + 1) / 64.0f;
            ramp[1] = -(float)(i + 1) / 64.0f;
            AuraCapEncodeFrame(ramp.data(), ring.data() + i * fb, &g);
        }
        AURA_CAP_XFORM x;
        AuraCapXformReset(&x, &g, &g);
        chk(x.Convert == 0, "identical geometry takes the byte-copy fast path");

        std::vector<unsigned char> out(32 * fb);
        unsigned long c = 0;
        const unsigned long p = AuraCapProduceRing(
            &x, ring.data(), (unsigned long)ring.size(), 0, 32,
            out.data(), 32, &c);
        chk(p == 31, "N input frames + lookahead yield N-1 output frames");
        chk(std::memcmp(out.data(), ring.data(), p * fb) == 0,
            "fast path is bit exact for float32");

        /* ReadOffset 落在末尾、帧跨回绕边界 */
        AuraCapXformReset(&x, &g, &g);
        c = 0;
        const unsigned long p2 = AuraCapProduceRing(
            &x, ring.data(), (unsigned long)ring.size(), 28 * fb, 10,
            out.data(), 10, &c);
        chk(p2 == 9, "wrapped read produces lookahead-limited frames");
        std::vector<float> f;
        decodeAll(out.data(), p2, g, f);
        chkNear(f[0], 29.0 / 64.0, 1e-6, "wrap frame 28");
        chkNear(f[3 * 2], 32.0 / 64.0, 1e-6, "wrap frame 31");
        chkNear(f[4 * 2], 1.0 / 64.0, 1e-6, "wrap continues at frame 0");
        chkNear(f[5 * 2], 2.0 / 64.0, 1e-6, "wrap continues at frame 1");
    }

    /* ---------- 8. 短输入不越界 ---------- */
    {
        AURA_CAP_GEOMETRY rg = G(48000, 2, 32, 32, 2);
        AURA_CAP_GEOMETRY cg = G(44100, 2, 32, 32, 2);
        std::vector<unsigned char> ring(8 * AuraCapFrameBytes(&rg));
        float z[2] = {0.0f, 0.0f};
        putConst(ring, rg, 8, z);
        AURA_CAP_XFORM x;
        AuraCapXformReset(&x, &rg, &cg);
        std::vector<unsigned char> out(8 * AuraCapFrameBytes(&cg));
        unsigned long c = 0;
        const unsigned long p = AuraCapProduceRing(
            &x, ring.data(), (unsigned long)ring.size(), 0, 1,
            out.data(), 8, &c);
        chk(p == 0 && c == 0, "one input frame produces nothing, consumes nothing");
        chk(AuraCapProduceRing(&x, ring.data(), (unsigned long)ring.size(), 0, 8,
                               out.data(), 0, &c) == 0,
            "zero out capacity produces nothing");
    }

    std::printf(failures ? "VAIO CAPTURE LOCK: FAIL (%d)\n"
                         : "VAIO CAPTURE LOCK: ALL PASS\n", failures);
    return failures ? 1 : 0;
}
'''


def check(cond, detail):
    print(('PASS  ' if cond else 'FAIL  ') + detail)
    return cond


def strip_cpp_comments(text):
    out = []
    i, n = 0, len(text)
    while i < n:
        if text.startswith('//', i):
            j = text.find('\n', i)
            i = n if j < 0 else j
        elif text.startswith('/*', i):
            j = text.find('*/', i + 2)
            i = n if j < 0 else j + 2
            out.append(' ')
        elif text[i] in '"\'':
            quote = text[i]
            out.append(quote)
            i += 1
            while i < n:
                out.append(text[i])
                if text[i] == '\\' and i + 1 < n:
                    out.append(text[i + 1])
                    i += 2
                    continue
                if text[i] == quote:
                    i += 1
                    break
                i += 1
        else:
            out.append(text[i])
            i += 1
    return ''.join(out)


def read(path):
    return strip_cpp_comments(
        open(path, encoding='utf-8', errors='replace').read())


def main():
    ok = True

    tables = read(os.path.join(DRV, 'AuraVaoTables.h'))
    i = tables.find('KSDATARANGE_AUDIO AuraWaveCaptureDataRangesStream[]')
    j = tables.find('AuraWaveCaptureDataRangePointersStream[]')
    cap = tables[i:j] if i >= 0 and j > i else ''
    ok &= check(i >= 0 and j > i, '捕获范围表存在')
    ok &= check(cap.count('AURA_CAPTURE_RANGE(') == 24,
                '捕获范围表 24 条（3 速率 x 2/8ch x 4 位深）')
    ok &= check(cap.count('AURA_CAPTURE_RANGE(2,') == 12 and
                cap.count('AURA_CAPTURE_RANGE(8,') == 12 and
                cap.count('48000') == 8 and cap.count('44100') == 8 and
                cap.count('96000') == 8 and
                'PCM' in cap and 'IEEE_FLOAT' in cap,
                '捕获范围表覆盖 44.1/48/96k、2/8ch、PCM/float')
    ok &= check('192000' not in cap,
                '捕获范围表不再含 192k 宽范围残留')
    ok &= check(tables.count(
                'SIZEOF_ARRAY(AuraWaveCaptureDataRangePointersStream)') == 1,
                '捕获 pin 的 DataRange 指针表指向唯一范围')

    inter = read(os.path.join(DRV, 'MiniportWaveRT.cpp'))
    gate_at = inter.find('PinId == KSPIN_WAVE_CAPTURE_SINK && isConcrete')
    gate = inter[gate_at:gate_at + 1400] if gate_at >= 0 else ''
    ok &= check(gate_at >= 0,
                '交集：捕获 pin 区分具体格式提案与范围探询')
    ok &= check('AURA_CAPTURE_RATE_ALLOWED(reqSampleRate)' in gate and
                'AURA_CAPTURE_CHANNELS_ALLOWED(reqChannels)' in gate and
                'AuraCaptureFormatAllowed(clientSubFormat, reqBits, reqValidBits)' in gate,
                '交集：捕获具体提案校验速率/声道白名单 + 受支持位深')
    ok &= check('STATUS_NO_MATCH' in gate,
                '交集：不一致提案返回 STATUS_NO_MATCH（不改写提案）')
    ok &= check(re.search(r'reqSampleRate\s*=', gate) is None and
                re.search(r'reqChannels\s*=', gate) is None,
                '交集：捕获闸内不回写请求几何（绝不把别的格式改写后返回）')
    ok &= check('clientSubFormat = KSDATAFORMAT_SUBTYPE_PCM;' in gate,
                '交集：wildcard 子格式归一到 PCM 族（位深由范围决定）')

    stream = read(os.path.join(DRV, 'MiniportWaveRTStream.cpp'))
    ok &= check(stream.count('AuraControlDevice_SetCaptureFormat(') == 2,
                '流：Init 与 SetFormat 两个捕获建流入口都走校验入口')
    ok &= check('if (Capture)' in stream and 'if (m_bCapture)' in stream,
                '流：Init 用参数 Capture、SetFormat 用成员 m_bCapture 分流')
    ok &= check(stream.count('return captureStatus;') == 2,
                '流：捕获格式校验失败时早退（fail-closed）')

    ctrl = read(os.path.join(DRV, 'ControlDevice.cpp'))
    ok &= check('AuraCaptureConvert.h' in ctrl and
                'AuraCapFormatSupported(' in ctrl and
                'AuraCapXformReset(' in ctrl and
                'AuraCapProduceRing(' in ctrl,
                '读端：几何换算经 AuraCaptureConvert.h 真实实现')
    ok &= check('AuraCaptureResyncLocked(pHeader, DataSize, ringFrameBytes)' in ctrl,
                '读端：积压超过阈值时把游标贴到目标延迟')
    ok &= check('AURA_CAPTURE_LAG_SNAP_MS' in ctrl and
                'AURA_CAPTURE_LAG_TARGET_MS' in ctrl,
                '读端：滞后阈值/目标常量化')
    ok &= check('if (g_CaptureXform.Convert == 0)' in ctrl,
                '读端：几何一致才走字节直拷快路')
    ok &= check('RtlZeroMemory(Buffer + bytesCopied, ByteCount - bytesCopied)' in ctrl,
                '读端：换算产出不足时尾部补零（不越界、不跳读）')
    ok &= check(ctrl.count('ReadCaptureFromRing(') >= 3,
                '读端：原始环与处理后环共用同一换算实现')
    ok &= check('AURA_CAPTURE_RATE_ALLOWED(SampleRate)' in ctrl and
                'AURA_CAPTURE_CHANNELS_ALLOWED(Channels)' in ctrl and
                'FormatKind == AURA_VAIO_FMT_FLOAT' in ctrl and
                'FormatKind == AURA_VAIO_FMT_PCM' in ctrl and
                'valid >= 8 && valid <= 32' in ctrl and
                'return STATUS_INVALID_PARAMETER' in ctrl,
                'SetCaptureFormat：速率/声道不在发布集或位深不支持一律拒绝')
    vaio = read(os.path.join(DRV, 'AuraVaio.h'))
    ok &= check('AURA_CAPTURE_RATE_ALLOWED' in vaio and
                'AURA_CAPTURE_CHANNELS_ALLOWED' in vaio and
                '44100' in vaio and '96000' in vaio,
                'AuraVaio.h：速率/声道白名单与捕获表同源')

    ctrlh = read(os.path.join(DRV, 'ControlDevice.h'))
    ok &= check('AuraControlDevice_SetCaptureFormat(' in ctrlh and
                'AuraControlDevice_GetRingGeometry(' in ctrlh,
                '头文件：捕获格式入口与环几何查询已声明')

    ipc = read(IPC)
    pcm = re.search(r'(?m)^#define\s+AURA_VAIO_FMT_PCM\s+(\d+)\s*$', ipc)
    flt = re.search(r'(?m)^#define\s+AURA_VAIO_FMT_FLOAT\s+(\d+)\s*$', ipc)
    ok &= check(pcm is not None and flt is not None and
                int(pcm.group(1)) == 1 and int(flt.group(1)) == 2,
                'IPC：FMT_PCM=1 / FMT_FLOAT=2 与换算层字面量一致')

    cxx = None
    for cand in ('g++', 'clang++', 'c++'):
        if shutil.which(cand):
            cxx = cand
            break
    if cxx is None:
        print('smoke_vaio_capture_lock: SKIP numeric part (no host C++ compiler)')
    else:
        os.makedirs(BUILD, exist_ok=True)
        shutil.copy(os.path.join(COMMON, 'AuraCaptureConvert.h'),
                    os.path.join(BUILD, 'AuraCaptureConvert.h'))
        with open(os.path.join(BUILD, 'main.cpp'), 'w', encoding='utf-8') as fh:
            fh.write(MAIN)
        exe = os.path.join(BUILD, 'vaio_capture_lock_test')
        r = subprocess.run([cxx, '-std=c++17', '-O1', '-o', exe,
                            os.path.join(BUILD, 'main.cpp')],
                           capture_output=True, text=True, errors='replace',
                           timeout=300)
        if r.returncode != 0:
            print(r.stdout)
            print(r.stderr)
            ok &= check(False, '宿主编译失败')
        else:
            r = subprocess.run([exe], capture_output=True, text=True,
                               errors='replace', timeout=120)
            sys.stdout.write(r.stdout)
            if r.stderr:
                sys.stderr.write(r.stderr)
            ok &= check(r.returncode == 0, '捕获换算数值实跑')

    print('smoke_vaio_capture_lock: ' + ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
