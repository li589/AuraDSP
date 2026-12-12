/*++

Module Name:

    AuraCaptureConvert.h

Abstract:

    AuraVAIO 捕获读端的格式换算（环几何 → 捕获流几何）：采样率线性插值、
    声道映射、位深/子格式编解码。纯函数、无 CRT、无分配，内核与宿主编译
    共用同一实现（同 VaioSampleConvert.h 的先例：实跑真代码，不测复刻品）。

    背景（WIN-21 / 2026-12-13）：

      VAIO 的渲染 pin 与捕获 pin 是两个独立的 KS pin。渲染端点协商出的
      几何（速率/声道/位深）就是共享环的几何；捕获端点只发布规范格式
      （48000/2ch/float32，见 AuraVaoTables.h）。旧读端按捕获流的字节率
      直接从环里逐字节拷贝，等于用 44.1k 时钟消费 48k 流 —— 变调 -8.1%，
      每秒净积压 3900 帧，每 ~33.7 s 填满 1 MiB 环后整段前跳 2.74 s。

      本模块把"环是唯一真源"作为前提：消费游标严格按环速率推进，捕获流
      要什么格式就在这里换算，绝不让读端按捕获端点的时钟拖环。

    相位模型：

      Phase 是"下一个输出帧"在【当前读窗口】中的分数位置，恒在 [0,1)。
      第 i 个输出帧取环帧 i0=floor(Phase+i*ratio) 与 i0+1 做线性插值，
      ratio = 环率/捕获率。本块产出 out 帧后把 Phase 推进 out*ratio，
      整数部分 consumed=floor(...) 由调用方推进环读游标，小数留在 Phase。

      两个不变量（宿主测试逐组合断言）：

        consumed <= InputFrames          （绝不越过写者）
        Phase' ∈ [0,1)                   （帧格不漂移）

      环数据不足时本块少产出、调用方尾部补零，相位只按已产出帧推进 ——
      等价于欠载补静音，不产生跳读。

--*/

#ifndef _AURA_CAPTURE_CONVERT_H_
#define _AURA_CAPTURE_CONVERT_H_

#define AURA_CAP_MAX_CHANNELS    8
#define AURA_CAP_MAX_FRAME_BYTES (AURA_CAP_MAX_CHANNELS * 4)

// 几何：环（源）与捕获流（目标）各一份。
//   ContainerBits 每样本容器位深 16 / 24（紧密 3 字节）/ 32
//   ValidBits     有效位深，0 = 与容器相同（仅 / 32 位容器有 24-in-32 形态）
//   FormatKind    AURA_VAIO_FMT_PCM(1) / FLOAT(2)；0 = 旧驱动未填，按容器推断
typedef struct _AURA_CAP_GEOMETRY
{
    unsigned long SampleRate;
    unsigned long Channels;
    unsigned long ContainerBits;
    unsigned long ValidBits;
    unsigned long FormatKind;
} AURA_CAP_GEOMETRY;

typedef struct _AURA_CAP_XFORM
{
    AURA_CAP_GEOMETRY Ring;
    AURA_CAP_GEOMETRY Cap;
    double            Phase;
    int               Convert;      // 0 = 几何一致（调用方可走直拷快路）
} AURA_CAP_XFORM;

static unsigned long
AuraCapNormalizeValidBits(
    unsigned long ContainerBits,
    unsigned long ValidBits
    )
{
    if (ValidBits == 0 || ValidBits > ContainerBits) return ContainerBits;
    return ValidBits;
}

static unsigned long
AuraCapEffectiveKind(
    const AURA_CAP_GEOMETRY * g
    )
{
    // 与 VaioSampleConvert.h 的旧驱动推断同式：32 位容器按 float，其余 PCM。
    if (g->FormatKind == 0) return (g->ContainerBits == 32) ? 2 : 1;
    return g->FormatKind;
}

static int
AuraCapFormatSupported(
    const AURA_CAP_GEOMETRY * g
    )
{
    unsigned long kind;
    unsigned long container;
    unsigned long valid;

    if (g == 0) return 0;
    if (g->Channels < 1 || g->Channels > AURA_CAP_MAX_CHANNELS) return 0;
    if (g->SampleRate < 8000 || g->SampleRate > 384000) return 0;

    container = g->ContainerBits;
    valid = AuraCapNormalizeValidBits(container, g->ValidBits);
    kind = AuraCapEffectiveKind(g);

    if (kind == 2) return container == 32;
    if (kind != 1) return 0;
    if (container == 16) return valid == 16;
    if (container == 24) return valid == 24;
    if (container == 32) return valid >= 8 && valid <= 32;
    return 0;
}

static unsigned long
AuraCapFrameBytes(
    const AURA_CAP_GEOMETRY * g
    )
{
    return g->Channels * (g->ContainerBits / 8);
}

static int
AuraCapGeometryEqual(
    const AURA_CAP_GEOMETRY * a,
    const AURA_CAP_GEOMETRY * b
    )
{
    return a->SampleRate == b->SampleRate &&
           a->Channels == b->Channels &&
           a->ContainerBits == b->ContainerBits &&
           AuraCapNormalizeValidBits(a->ContainerBits, a->ValidBits) ==
               AuraCapNormalizeValidBits(b->ContainerBits, b->ValidBits) &&
           AuraCapEffectiveKind(a) == AuraCapEffectiveKind(b);
}

static void
AuraCapXformReset(
    AURA_CAP_XFORM *          Xform,
    const AURA_CAP_GEOMETRY * Ring,
    const AURA_CAP_GEOMETRY * Cap
    )
{
    Xform->Ring = *Ring;
    Xform->Cap = *Cap;
    Xform->Phase = 0.0;
    Xform->Convert = AuraCapGeometryEqual(Ring, Cap) ? 0 : 1;
}

static double
AuraCapRatio(
    const AURA_CAP_XFORM * Xform
    )
{
    if (Xform->Cap.SampleRate == 0) return 1.0;
    return (double)Xform->Ring.SampleRate / (double)Xform->Cap.SampleRate;
}

// 产出 OutFrames 个输出帧需要多少环帧（含插值前视帧）。
static inline unsigned long
AuraCapInputFrames(
    const AURA_CAP_XFORM * Xform,
    unsigned long          OutFrames
    )
{
    double last;
    unsigned long i0;

    if (OutFrames == 0) return 0;
    last = Xform->Phase + (double)(OutFrames - 1) * AuraCapRatio(Xform);
    if (last < 0.0) return 0;
    i0 = (unsigned long)last;
    return i0 + 2;
}

// 给定可用环帧数，本块最多能产出多少输出帧（同时守住两个不变量）。
static unsigned long
AuraCapMaxOutputFrames(
    const AURA_CAP_XFORM * Xform,
    unsigned long          InputFrames
    )
{
    double        ratio;
    double        q;
    unsigned long outLookahead;
    unsigned long outConsume;

    if (InputFrames < 2) return 0;
    ratio = AuraCapRatio(Xform);
    if (!(ratio > 0.0)) return 0;

    // 前视界：floor(Phase + (out-1)*ratio) + 1 <= InputFrames - 1，
    // 即 Phase + (out-1)*ratio < InputFrames - 1（严格小于：插值右邻
    // 必须落在最后一条有效帧上）。整数 q 时 floor(q)+1 会多算一帧，
    // 必须用严格比较回退，否则 b=a+ringCh 会越界读一帧。
    q = ((double)InputFrames - 1.0 - Xform->Phase) / ratio;
    if (q < 0.0) return 0;
    outLookahead = (unsigned long)q + 1;
    while (outLookahead > 0 &&
           !(Xform->Phase + (double)(outLookahead - 1) * ratio <
             (double)InputFrames - 1.0))
    {
        outLookahead--;
    }

    // 消费界：floor(Phase + out*ratio) <= InputFrames（不越过写者）。
    q = ((double)InputFrames + 1.0 - Xform->Phase) / ratio;
    if (q < 0.0) return 0;
    outConsume = (unsigned long)q;
    while (outConsume > 0 &&
           Xform->Phase + (double)outConsume * ratio >= (double)InputFrames + 1.0)
    {
        outConsume--;
    }

    return (outLookahead < outConsume) ? outLookahead : outConsume;
}

// 目标声道 c 取源声道几号：mono 复制到全部；超出源宽度的声道补零（返回
// 源宽度表示"无对应声道"）。
static unsigned long
AuraCapChannelMap(
    unsigned long c,
    unsigned long RingChannels
    )
{
    if (RingChannels == 1) return 0;
    if (c < RingChannels) return c;
    return RingChannels;
}

// 环里按 offset 取一帧原始字节（自动处理回绕）。FrameBytes 必须 <= 32。
static void
AuraCapCopyRingFrame(
    const unsigned char * Payload,
    unsigned long         DataSize,
    unsigned long         Offset,
    unsigned long         FrameBytes,
    unsigned char *       Out
    )
{
    unsigned long i;
    unsigned long first;

    if (Payload == 0 || Out == 0 || DataSize == 0 || FrameBytes == 0) return;

    Offset %= DataSize;
    first = DataSize - Offset;
    if (first >= FrameBytes)
    {
        for (i = 0; i < FrameBytes; i++) Out[i] = Payload[Offset + i];
    }
    else
    {
        for (i = 0; i < first; i++) Out[i] = Payload[Offset + i];
        for (i = 0; i < FrameBytes - first; i++) Out[first + i] = Payload[i];
    }
}

static float
AuraCapClampUnit(
    float v
    )
{
    // NaN 比较全 false：先归 0；±Inf 归 ±1（与 VaioSampleConvert 同口径）。
    if (!(v >= -1.0f)) return (v < -1.0f) ? -1.0f : 0.0f;
    if (v > 1.0f) return 1.0f;
    return v;
}

static void
AuraCapDecodeFrame(
    const unsigned char *    Raw,
    const AURA_CAP_GEOMETRY * Geom,
    float *                  Out
    )
{
    unsigned long c;
    unsigned long kind = AuraCapEffectiveKind(Geom);
    unsigned long valid = AuraCapNormalizeValidBits(Geom->ContainerBits, Geom->ValidBits);

    if (kind == 2)
    {
        const float * s = (const float *)Raw;
        for (c = 0; c < Geom->Channels; c++) Out[c] = s[c];
        return;
    }

    if (Geom->ContainerBits == 16)
    {
        const short * s = (const short *)Raw;
        for (c = 0; c < Geom->Channels; c++) Out[c] = (float)s[c] * (1.0f / 32768.0f);
        return;
    }

    if (Geom->ContainerBits == 24)
    {
        for (c = 0; c < Geom->Channels; c++)
        {
            const unsigned char * p = Raw + c * 3;
            unsigned int u = (unsigned int)p[0] |
                             ((unsigned int)p[1] << 8) |
                             ((unsigned int)p[2] << 16);
            int v = (int)u;
            if (v & 0x800000) v -= 0x1000000;
            Out[c] = (float)v * (1.0f / 8388608.0f);
        }
        return;
    }

    {
        const int * s = (const int *)Raw;
        const int shift = (int)(32 - valid);
        const float scale = 1.0f / (float)(1u << (valid - 1));
        for (c = 0; c < Geom->Channels; c++) Out[c] = (float)(s[c] >> shift) * scale;
    }
}

static void
AuraCapEncodeFrame(
    const float *            Src,
    unsigned char *          Raw,
    const AURA_CAP_GEOMETRY * Geom
    )
{
    unsigned long c;
    unsigned long kind = AuraCapEffectiveKind(Geom);
    unsigned long valid = AuraCapNormalizeValidBits(Geom->ContainerBits, Geom->ValidBits);

    if (kind == 2)
    {
        float * d = (float *)Raw;
        for (c = 0; c < Geom->Channels; c++) d[c] = AuraCapClampUnit(Src[c]);
        return;
    }

    if (Geom->ContainerBits == 16)
    {
        short * d = (short *)Raw;
        for (c = 0; c < Geom->Channels; c++)
        {
            long v = (long)(AuraCapClampUnit(Src[c]) * 32768.0f);
            if (v > 32767) v = 32767;
            if (v < -32768) v = -32768;
            d[c] = (short)v;
        }
        return;
    }

    if (Geom->ContainerBits == 24)
    {
        for (c = 0; c < Geom->Channels; c++)
        {
            long v = (long)(AuraCapClampUnit(Src[c]) * 8388608.0f);
            unsigned int u;
            unsigned char * p = Raw + c * 3;
            if (v > 8388607) v = 8388607;
            if (v < -8388608) v = -8388608;
            u = (unsigned int)(v & 0xFFFFFF);
            p[0] = (unsigned char)(u & 0xFF);
            p[1] = (unsigned char)((u >> 8) & 0xFF);
            p[2] = (unsigned char)((u >> 16) & 0xFF);
        }
        return;
    }

    {
        int * d = (int *)Raw;
        const int shift = (int)(32 - valid);
        const double scale = (double)(1ull << (valid - 1));
        const long long hi = (long long)((1ull << (valid - 1)) - 1);
        for (c = 0; c < Geom->Channels; c++)
        {
            long long v = (long long)((double)AuraCapClampUnit(Src[c]) * scale);
            if (v > hi) v = hi;
            if (v < -hi - 1) v = -hi - 1;
            d[c] = (int)(v << shift);
        }
    }
}

// 把环里的 InputFrames 帧（从 ReadOffset 起）换算成最多 OutFrames 个捕获帧。
// 返回实际产出的输出帧数；*ConsumedInputFrames 返回消耗的环帧数。
// 本函数不改游标、不做零填充，全部由调用方处理（便于在自旋锁内一次完成）。
static unsigned long
AuraCapProduceRing(
    AURA_CAP_XFORM *      Xform,
    const unsigned char * Payload,
    unsigned long         DataSize,
    unsigned long         ReadOffset,
    unsigned long         InputFrames,
    unsigned char *       Dst,
    unsigned long         OutFrames,
    unsigned long *       ConsumedInputFrames
    )
{
    unsigned long produced;
    unsigned long i;
    unsigned long c;
    unsigned long consumed;
    unsigned long ringFrameBytes;
    unsigned long capFrameBytes;
    unsigned long capCh;
    unsigned long ringCh;
    double        phase;
    double        ratio;
    union
    {
        float         f[AURA_CAP_MAX_CHANNELS];
        unsigned char b[AURA_CAP_MAX_FRAME_BYTES];
    } rawA;
    union
    {
        float         f[AURA_CAP_MAX_CHANNELS];
        unsigned char b[AURA_CAP_MAX_FRAME_BYTES];
    } rawB;
    float a[AURA_CAP_MAX_CHANNELS];
    float b[AURA_CAP_MAX_CHANNELS];
    float frame[AURA_CAP_MAX_CHANNELS];

    if (ConsumedInputFrames != 0) *ConsumedInputFrames = 0;
    if (Xform == 0 || Payload == 0 || Dst == 0 || OutFrames == 0) return 0;

    ringFrameBytes = AuraCapFrameBytes(&Xform->Ring);
    capFrameBytes = AuraCapFrameBytes(&Xform->Cap);
    if (ringFrameBytes == 0 || ringFrameBytes > AURA_CAP_MAX_FRAME_BYTES ||
        capFrameBytes == 0 || capFrameBytes > AURA_CAP_MAX_FRAME_BYTES)
    {
        return 0;
    }

    produced = AuraCapMaxOutputFrames(Xform, InputFrames);
    if (produced > OutFrames) produced = OutFrames;
    if (produced == 0) return 0;

    capCh = Xform->Cap.Channels;
    ringCh = Xform->Ring.Channels;
    ratio = AuraCapRatio(Xform);
    phase = Xform->Phase;

    for (i = 0; i < produced; i++)
    {
        const double pos = phase + (double)i * ratio;
        const unsigned long i0 = (unsigned long)pos;
        const float frac = (float)(pos - (double)i0);
        const unsigned long offA =
            (unsigned long)(((unsigned long long)ReadOffset +
                             (unsigned long long)i0 * ringFrameBytes) % DataSize);

        AuraCapCopyRingFrame(Payload, DataSize, offA, ringFrameBytes, rawA.b);
        AuraCapDecodeFrame(rawA.b, &Xform->Ring, a);

        if (frac != 0.0f)
        {
            unsigned long offB = offA + ringFrameBytes;
            if (offB >= DataSize) offB -= DataSize;
            AuraCapCopyRingFrame(Payload, DataSize, offB, ringFrameBytes, rawB.b);
            AuraCapDecodeFrame(rawB.b, &Xform->Ring, b);
        }
        else
        {
            for (c = 0; c < ringCh; c++) b[c] = a[c];
        }

        for (c = 0; c < capCh; c++)
        {
            const unsigned long sc = AuraCapChannelMap(c, ringCh);
            frame[c] = (sc < ringCh) ? (a[sc] + (b[sc] - a[sc]) * frac) : 0.0f;
        }

        AuraCapEncodeFrame(frame,
                           Dst + (unsigned long long)i * capFrameBytes,
                           &Xform->Cap);
    }

    consumed = (unsigned long)(phase + (double)produced * ratio);
    if (consumed > InputFrames) consumed = InputFrames;

    phase = phase + (double)produced * ratio - (double)consumed;
    if (!(phase >= 0.0) || phase >= 1.0) phase = 0.0;
    Xform->Phase = phase;

    if (ConsumedInputFrames != 0) *ConsumedInputFrames = consumed;
    return produced;
}

#endif // _AURA_CAPTURE_CONVERT_H_
