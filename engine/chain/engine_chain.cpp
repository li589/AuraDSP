/* P2 split from auradsp_engine.cpp; Phase 3 routes plugin stages through PluginChainComponent. */
#include "engine_internal.h"
#include "platform/port/time.h"
#include "plugins/integration/plugin_chain_adapter.h"
#include <chrono>
#include <thread>



/* 2026-12-21（A 路线）：单组件延迟 —— 与 compute_latency 同一组常量/条件。
 * 供 auradsp_get_component_latency_ms 与音频 isolate 的组件表使用；总延迟仍由
 * compute_latency 汇总。compute_latency 保持原有顺序，二者由测试交叉校验。 */
/* 该拓扑下 comp 是否在设备率上消费（comp_process_mc / 设备率频段表）：
 *   - 离散多声道（mode=1, ch>2）或矩阵模式下流级粘滞判定为真多声道
 *     （mode=0, ch>2, mx_true_mc_latched）且非双耳折叠；
 *   - 其余（2ch 任意模式、矩阵立体声源、双耳折叠）走立体声链工作率。 */
static inline bool comp_runs_device_rate(auradsp_handle h, bool binaural_fold) {
    if (!h || binaural_fold) return false;
    if (h->pending_channels.load(std::memory_order_relaxed) <= 2) return false;
    const int32_t mode = h->pending_mode.load(std::memory_order_relaxed);
    if (mode == 1) return true;
    return mode == 0 &&
           h->mx_true_mc_latched.load(std::memory_order_relaxed) != 0;
}

namespace {
struct ComponentLatencyCtx {
    double sr;
    double lat_sr;
    double comp_lat_sr;
    double comp_block_ratio;
    bool mc_independent;
};

ComponentLatencyCtx component_latency_ctx(auradsp_handle h) {
    ComponentLatencyCtx c{};
    c.sr = (double)h->sample_rate;
    const double wsr = (double)h->jdsp.fs;
    c.lat_sr = (wsr > 0.0) ? wsr : c.sr;
    const bool binaural_fold =
        h->p.spatial_binaural.load(std::memory_order_relaxed) != 0 &&
        h->p.spatial_enable.load(std::memory_order_relaxed) != 0 &&
        h->p.spatial_output.load(std::memory_order_relaxed) != 2 &&
        h->pending_channels.load(std::memory_order_relaxed) >= 4;
    c.mc_independent = comp_runs_device_rate(h, binaural_fold);
    c.comp_lat_sr = c.mc_independent ? c.sr : c.lat_sr;
    c.comp_block_ratio = c.mc_independent
        ? 1.0
        : (c.sr > 0.0 ? c.lat_sr / c.sr : 1.0);
    return c;
}
}  // namespace

bool latency_component_known(const char* comp) {
    static const char* kIds[] = {
        "bass", "limiter", "reverb", "convolver", "crossfeed", "ddc",
        "comp", "arbmag", "haas", "spatial", "exciter", "tube",
        "filter", "deesser", "gate", "bassmono", "shelf", "dyneq",
        "eq", "stereo", "loudness", "liveprog", "output"
    };
    if (!comp) return false;
    for (const char* id : kIds)
        if (strcmp(comp, id) == 0) return true;
    return false;
}

double component_latency_ms(auradsp_handle h, const char* comp) {
    if (!h || !comp) return 0.0;
    if (!latency_component_known(comp)) return 0.0;
    const ComponentLatencyCtx c = component_latency_ctx(h);
    double ms = 0.0;

    if (strcmp(comp, "bass") == 0) {
        if (h->p.bass_enable.load(std::memory_order_relaxed))
            ms += LatencyMs(kLatBass, c.lat_sr);
        if (h->p.bass_enable.load(std::memory_order_relaxed) &&
            h->p.bass_oversample.load(std::memory_order_relaxed) &&
            h->p.bass_harmonics.load(std::memory_order_relaxed) > 0.0f &&
            h->p.bass_harmonicblend.load(std::memory_order_relaxed) > 0.0f) {
            ms += FramesToMs(
                (double)auradsp::HalfbandOversampler2x::kLatencySamples, c.sr);
        }
        return ms;
    }
    if (strcmp(comp, "limiter") == 0) {
        if (!h->p.limiter_enable.load(std::memory_order_relaxed)) return 0.0;
        if (h->p.limiter_lookahead.load(std::memory_order_relaxed) == 0) return 0.0;
        int la_len = (int)(0.0015 * c.sr + 0.5);
        if (la_len < 1) la_len = 1;
        if (la_len > auradsp_handle_s::kLimLookaheadMax)
            la_len = auradsp_handle_s::kLimLookaheadMax;
        return FramesToMs((double)(la_len - 1), c.sr);
    }
    if (strcmp(comp, "reverb") == 0) {
        if (h->p.reverb_preset.load(std::memory_order_relaxed) == -1 ||
            reverb_path_kind(h) != 0) return 0.0;
        return LatencyMs(kLatReverb, c.lat_sr);
    }
    if (strcmp(comp, "convolver") == 0) {
        if (!h->p.conv_enable.load(std::memory_order_relaxed) ||
            !h->ir_ready.load(std::memory_order_relaxed)) return 0.0;
        return LatencyMs(kLatConvolver, c.lat_sr);
    }
    if (strcmp(comp, "crossfeed") == 0) {
        if (!h->p.xfeed_enable.load(std::memory_order_relaxed)) return 0.0;
        return LatencyMs(kLatCrossfeed, c.lat_sr);
    }
    if (strcmp(comp, "ddc") == 0) {
        if (!h->p.ddc_enable.load(std::memory_order_relaxed) ||
            !h->p.ddc_ready.load(std::memory_order_relaxed)) return 0.0;
        return LatencyMs(kLatDdc, c.lat_sr);
    }
    if (strcmp(comp, "comp") == 0) {
        if (!h->p.comp_enable.load(std::memory_order_relaxed)) return 0.0;
        const int lat_ch = h->pending_channels.load(std::memory_order_relaxed); /* [RV22 A-10] 与路径判读同 pending 口径 */
        const uint32_t cmask =
            (uint32_t)h->p.comp_channels.load(std::memory_order_relaxed);
        if (c.mc_independent &&
            (lat_ch <= 0 || lat_ch > 8 ||
             (cmask & ((1u << lat_ch) - 1u)) == 0))
            return 0.0;
        const int tf = h->p.comp_tfresolution.load(std::memory_order_relaxed);
        const CompLatencyProfile& cp =
            kCompLatProfile[(tf >= 0 && tf <= 3) ? tf : 1];
        if (cp.frames <= 0 || cp.ovpLen <= 0) return 0.0;
        size_t devBlk =
            (size_t)h->lat_block_frames.load(std::memory_order_relaxed);
        if (devBlk == 0) devBlk = (size_t)(h->max_block > 0 ? h->max_block : 0);
        const size_t workBlk =
            (size_t)((double)devBlk * c.comp_block_ratio + 0.5);
        const unsigned int deficit = CompressorStartupDeficit(
            (unsigned int)cp.ovpLen, (unsigned int)workBlk);
        return FramesToMs((double)(cp.frames + (int)deficit), c.comp_lat_sr);
    }
    if (strcmp(comp, "arbmag") == 0) {
        if (!h->p.arbmag_enable.load(std::memory_order_relaxed) ||
            !h->p.arbmag_ready.load(std::memory_order_relaxed)) return 0.0;
        size_t devBlk =
            (size_t)h->lat_block_frames.load(std::memory_order_relaxed);
        if (devBlk == 0) devBlk = (size_t)(h->max_block > 0 ? h->max_block : 0);
        const size_t workBlk =
            (size_t)((double)devBlk * c.comp_block_ratio + 0.5);
        return FramesToMs((double)workBlk, c.comp_lat_sr);
    }
    if (strcmp(comp, "haas") == 0) {
        if (!h->p.haas_enable.load(std::memory_order_relaxed)) return 0.0;
        float dms = h->p.haas_delay_ms.load(std::memory_order_relaxed);
        if (dms < 0.0f) dms = 0.0f;
        if (dms > 25.0f) dms = 25.0f;
        return (double)dms;
    }
    if (strcmp(comp, "spatial") == 0) {
        if (!h->p.spatial_enable.load(std::memory_order_relaxed)) return 0.0;
        return LatencyMs(kLatSpatial, c.lat_sr);
    }
    if (strcmp(comp, "exciter") == 0) {
        if (!h->p.exciter_enable.load(std::memory_order_relaxed) ||
            !h->p.exciter_oversample.load(std::memory_order_relaxed) ||
            h->p.exciter_amount.load(std::memory_order_relaxed) <= 0.0f) return 0.0;
        return FramesToMs(
            (double)auradsp::HalfbandOversampler2x::kLatencySamples, c.sr);
    }
    if (strcmp(comp, "tube") == 0) {
        if (!c.mc_independent) return 0.0;
        if (h->p.spatial_enable.load(std::memory_order_relaxed) &&
            h->p.spatial_binaural.load(std::memory_order_relaxed) &&
            h->p.spatial_output.load(std::memory_order_relaxed) != 2 &&
            h->pending_channels.load(std::memory_order_relaxed) >= 4) return 0.0;
        if (!h->p.tube_enable.load(std::memory_order_relaxed) ||
            !h->p.tube_oversample.load(std::memory_order_relaxed) ||
            h->p.tube_mix.load(std::memory_order_relaxed) <= 0.0f) return 0.0;
        const int lat_ch = h->pending_channels.load(std::memory_order_relaxed); /* [RV22 A-10] 与路径判读同 pending 口径 */
        const uint32_t tmask =
            (uint32_t)h->p.tube_channels.load(std::memory_order_relaxed);
        if (lat_ch > 0 && lat_ch <= 8 &&
            (tmask & ((1u << lat_ch) - 1u)) != 0) {
            return FramesToMs(
                (double)auradsp::HalfbandOversampler2x::kLatencySamples, c.sr);
        }
        return 0.0;
    }
    return 0.0;
}


/* 计算当前启用组合的附加延迟（ms）——纯测量。
 * ADR-006：延迟档硬约束已撤销，此函数只累加并上报，
 * 永远不返回「超档」，也不再导致任何使能请求被拒绝。
 *
 * D1：所有项走 LatencyMs()，不再直接累加 `.ms`。
 * D7：结构性帧数一律按**工作采样率**（jdsp.fs）换算——ASRC 启用时 DSP 跑在
 * 48k/44.1k 域，帧数属于那个域；拿设备率（h->sample_rate）换算会低估
 * inFs/fs 倍（96k 下 2 倍）。名义值（frames==0）本就与采样率无关，照旧。 */
void compute_latency(auradsp_handle h, double* out_ms) {
    double ms = 0.0;
    const double sr = (double)h->sample_rate;          /* 设备/流采样率 */
    const double wsr = (double)h->jdsp.fs;             /* 工作采样率（=sr 除非 ASRC） */
    const double lat_sr = (wsr > 0.0) ? wsr : sr;      /* 结构性帧数的换算基准 */
    /* ENG-11: same binaural-fold reading as apply_comp (R-C04-A).
     * Discrete + binaural folds into the stereo chain and consumes
     * comp/arbmag at the work rate, so pricing them at the device
     * rate under-reported latency ~2x at 96k. */
    const bool binaural_fold =
        h->p.spatial_binaural.load(std::memory_order_relaxed) != 0 &&
        h->p.spatial_enable.load(std::memory_order_relaxed) != 0 &&
        h->p.spatial_output.load(std::memory_order_relaxed) != 2 &&
        h->pending_channels.load(std::memory_order_relaxed) >= 4;
    const bool mcIndependent = comp_runs_device_rate(h, binaural_fold);
    const double compLatSr = mcIndependent ? sr : lat_sr;
    const double compBlockRatio = mcIndependent ? 1.0 : (sr > 0.0 ? lat_sr / sr : 1.0);
    /* 心理声学低音：vendor basspsycho 使用 192 帧（48k 下 4ms）线性相位
     * FIR，实测 onset 在 44.1/48/96/192k 均为 4.0ms（帧数随工作采样率缩放）。
     * 该模块此前从未计入总延迟，导致开着低音增强时上报值偏小 4ms。 */
    if (h->p.bass_enable.load(std::memory_order_relaxed)) {
        ms += LatencyMs(kLatBass, lat_sr);
    }
    if (h->p.limiter_enable.load(std::memory_order_relaxed)) {
        /* D7：limiter 的延迟取决于模式，且默认模式是 0ms（原表写死 2.0ms
         * 名义值，默认配置下平白高估 2ms）。见 engine_internal.h kLatDdc 后注释。 */
        if (h->p.limiter_lookahead.load(std::memory_order_relaxed) != 0) {
            /* 前瞻环形缓冲：写入 pos 后从 (pos+1)%la_len 读 → 实占 la_len-1 帧。
             * la_len 按 fs 缩放，故时间恒定 ~1.5ms；延迟线在 wrapper 层（ASRC
             * 之外），用设备采样率换算。上限与 limiter_process_mc 一致。 */
            int la_len = (int)(0.0015 * sr + 0.5);
            if (la_len < 1) la_len = 1;
            if (la_len > auradsp_handle_s::kLimLookaheadMax)
                la_len = auradsp_handle_s::kLimLookaheadMax;
            ms += FramesToMs((double)(la_len - 1), sr);
        }
    }
    if (h->p.reverb_preset.load(std::memory_order_relaxed) != -1 &&
        reverb_path_kind(h) == 0) {
        /* 只有 vendor Progenitor2 路径有 30ms 结构延迟；MC FDN 在链内
         * 直接处理，报告 0ms。 */
        ms += LatencyMs(kLatReverb, lat_sr);
    }
    /* 卷积：IR 已加载且使能时计入 */
    if (h->p.conv_enable.load(std::memory_order_relaxed) &&
        h->ir_ready.load(std::memory_order_relaxed)) {
        ms += LatencyMs(kLatConvolver, lat_sr);
    }
    if (h->p.xfeed_enable.load(std::memory_order_relaxed)) ms += LatencyMs(kLatCrossfeed, lat_sr);
    /* VDC = 动态范围均衡器，延迟极低。此前 kLatDdc 定义了却从未计入，
     * 导致 VDC 开启时总延迟被低估。 */
    if (h->p.ddc_enable.load(std::memory_order_relaxed) &&
        h->p.ddc_ready.load(std::memory_order_relaxed)) {
        ms += LatencyMs(kLatDdc, lat_sr);
    }
    if (h->p.comp_enable.load(std::memory_order_relaxed)) {
        /* 离散 MC 的 comp_process_mc 只处理掩码命中的声道；掩码为 0
         * （或只含当前声道数之外的位）时整级直通，不产生 latency。 */
        const int lat_ch = h->pending_channels.load(std::memory_order_relaxed); /* [RV22 A-10] 与路径判读同 pending 口径 */
        const uint32_t cmask =
            (uint32_t)h->p.comp_channels.load(std::memory_order_relaxed);
        const bool comp_selected =
            !mcIndependent ||
            (lat_ch > 0 && lat_ch <= 8 &&
             (cmask & ((1u << lat_ch) - 1u)) != 0);
        if (comp_selected) {
        /* D7 + B1-d：comp 的延迟 = (fftLen - ovpLen) 帧（随 tfresolution 变）+ 启动
         * 缺额 D。D 与「块长是否整除 hop」有关，不是 0/全有 的二值门槛：
         *   · 块长 >= ovpLen 或整除 ovpLen → D = 0，延迟 = fftLen-ovpLen；
         *   · 否则 D = ovpLen - gcd(ovpLen, 完整工作块长)，最多 ovpLen-1 帧。
         * 详见 engine_internal.h 的 kCompLatProfile 注释与 B1-d 实测数据。 */
        const int tf = h->p.comp_tfresolution.load(std::memory_order_relaxed);
        const CompLatencyProfile& cp = kCompLatProfile[(tf >= 0 && tf <= 3) ? tf : 1];
        if (cp.frames > 0 && cp.ovpLen > 0) {
            /* jdsp.blockSize 是**设备域**块长（pint16 等入口写入 n），
             * 换算成工作域帧数后才能和 ovpLen 比。首次处理前为 0 时回落
             * 创建时的 max_block（一块的上界）。E-03：读 RT 侧维护的原子
             * 快照，避免直接读 vendor 结构里的非原子字段。 */
            size_t devBlk = (size_t)h->lat_block_frames.load(std::memory_order_relaxed);
            if (devBlk == 0) devBlk = (size_t)(h->max_block > 0 ? h->max_block : 0);
            const size_t workBlk = (size_t)((double)devBlk * compBlockRatio + 0.5);
            const unsigned int deficit = CompressorStartupDeficit(
                (unsigned int)cp.ovpLen, (unsigned int)workBlk);
            ms += FramesToMs((double)(cp.frames + (int)deficit), compLatSr);
        }
        }
    }
    if (h->p.arbmag_enable.load(std::memory_order_relaxed) &&
        h->p.arbmag_ready.load(std::memory_order_relaxed)) {
        /* D1/D7：arbmag 用分块 FFT 卷积，附加延迟就是**单块帧数**（卷积器按
         * 块长加载 IR）。块长存的是设备域帧数，先折到工作域，
         * 再按工作域采样率换算——两者相除即真实时长。为 0（尚未处理过任何
         * 块）时回落引擎创建时给的 max_block，它正是一块的上界。 */
        size_t devBlk = (size_t)h->lat_block_frames.load(std::memory_order_relaxed);
        if (devBlk == 0) devBlk = (size_t)(h->max_block > 0 ? h->max_block : 0);
        const size_t workBlk = (size_t)((double)devBlk * compBlockRatio + 0.5);
        ms += FramesToMs((double)workBlk, compLatSr);
    }
    /* Haas = 纯延迟线，按当前设定值动态上报（0..25ms，Viper 差分环绕同量级）。
     * 这是**用户设的毫秒值**（延迟线内部按 ms*sr 折算样本），不做采样率换算。 */
    if (h->p.haas_enable.load(std::memory_order_relaxed)) {
        float dms = h->p.haas_delay_ms.load(std::memory_order_relaxed);
        if (dms < 0.0f) dms = 0.0f; if (dms > 25.0f) dms = 25.0f;
        ms += (double)dms;
    }
    /* 空间音效：直达径 ITD 名义 1ms（早期反射/混响尾是并行能量，不计入；
     * 与 reverb 30ms 名义口径一致）。 */
    if (h->p.spatial_enable.load(std::memory_order_relaxed)) {
        ms += LatencyMs(kLatSpatial, lat_sr);
    }
    /* R-M03：自研过采样级（激励器 / 心理声学低音）的半带 FIR 群延迟
     * kLatencySamples=21 样本——过采样湿声滞后 21 样本、干声被同长度
     * 延迟对齐，故整级附加延迟恰为 21 样本。两级都在 ASRC 之外处理
     * **设备率**样本（P-029），按设备采样率 sr 换算，不用工作率。
     * 门控与处理函数的零量早退口径一致：量为 0 时恒等直通、无延迟，
     * 不得计费；过采样关时同样不计。 */
    if (h->p.exciter_enable.load(std::memory_order_relaxed) &&
        h->p.exciter_oversample.load(std::memory_order_relaxed) &&
        h->p.exciter_amount.load(std::memory_order_relaxed) > 0.0f) {
        ms += FramesToMs((double)auradsp::HalfbandOversampler2x::kLatencySamples, sr);
    }
    if (h->p.bass_enable.load(std::memory_order_relaxed) &&
        h->p.bass_oversample.load(std::memory_order_relaxed) &&
        h->p.bass_harmonics.load(std::memory_order_relaxed) > 0.0f &&
        h->p.bass_harmonicblend.load(std::memory_order_relaxed) > 0.0f) {
        ms += FramesToMs((double)auradsp::HalfbandOversampler2x::kLatencySamples, sr);
    }
    /* R-M03 同类项（2026-12-01 晚，user 裁定修复）：离散 MC 路径的
     * tube_process_mc 在 tube.oversample 开时湿声走同一过采样器，
     * 整级附加延迟 21 样本（设备率域）：mix∈(0,1) 时干声被同长
     * 延迟对齐、mix=1 时湿声本身滞后 21；mix=0 时干声直通不计。
     * 门控与分发/处理函数的早退口径一致：仅离散模式（矩阵走立体
     * 声链 vendor tube、双耳折叠同）、掩码须与当前声道数相交。 */
    if (mcIndependent &&
        !(h->p.spatial_enable.load(std::memory_order_relaxed) &&
          h->p.spatial_binaural.load(std::memory_order_relaxed) &&
          h->p.spatial_output.load(std::memory_order_relaxed) != 2 &&
          h->pending_channels.load(std::memory_order_relaxed) >= 4) &&
        h->p.tube_enable.load(std::memory_order_relaxed) &&
        h->p.tube_oversample.load(std::memory_order_relaxed) &&
        h->p.tube_mix.load(std::memory_order_relaxed) > 0.0f) {
        const int lat_ch = h->pending_channels.load(std::memory_order_relaxed); /* [RV22 A-10] 与路径判读同 pending 口径 */
        const uint32_t tmask =
            (uint32_t)h->p.tube_channels.load(std::memory_order_relaxed);
        if (lat_ch > 0 && lat_ch <= 8 &&
            (tmask & ((1u << lat_ch) - 1u)) != 0) {
            ms += FramesToMs(
                (double)auradsp::HalfbandOversampler2x::kLatencySamples, sr);
        }
    }
    /* D7：ASRC 中转环形缓冲的结构延迟（实测其它部分落在噪声内，见头注释）。
     * 只在 ASRC 真正启用时计入，否则 inFs==fs、该式为 0 也无意义。 */
    if (h->jdsp.enableASRC) {
        ms += AsrcRingLatencyMs(sr, lat_sr);
    }
    *out_ms = ms;
}


/* ---- 精准应用：只动被改的那条链 ----
 *
 * 教训：旧实现把 5 条链全量重放（ReverbDisable→Reverb_SetParam→ReverbEnable…）。
 * 其中 Reverb_SetParam = sf_presetreverb() 会重建整套混响状态，EQ 的
 * equalizerForceRefresh 会重算最小相位 IR 并重载 FFT 卷积器。
 * 由于 set_param 与 process 跑在同一音频 isolate 线程，全量重放会让音频泵
 * 停摆数十~数百毫秒 → 表现为"点任何开关都要等一会儿才生效"。
 * 因此每条参数只碰自己那一条链；全量重放仅在 create 时做一次。
 */
void apply_bass(auradsp_handle h) {
    JamesDSPLib* j = &h->jdsp;
    if (h->p.bass_enable.load(std::memory_order_relaxed)) {
        BassBoostSetParam(j, h->p.bass_gain.load(std::memory_order_relaxed));
        BassBoostEnable(j);
    } else {
        BassBoostDisable(j);
    }
}


void apply_reverb(auradsp_handle h) {
    JamesDSPLib* j = &h->jdsp;
    const int rv = h->p.reverb_preset.load(std::memory_order_relaxed);
    /* WP1 混响边界（工程文档 §3.2）：同一时刻只允许一套混响运行。
     *   立体声/矩阵/双耳路径 → vendor Progenitor2；
     *   离散多声道路径       → MC FDN（dsp_mc_reverb.cpp）。
     * -1 关；-2 自定义（WP2：立体声路径走 vendor 原生参数；MC 路径走 FDN 自定义映射）。 */
    if (reverb_path_kind(h) == 0 && rv != -1) {
        if (rv >= 0) {
            Reverb_SetParam(j, rv);   /* 重建混响（仅预设真正变化时调用） */
            j->auraFvWidth = 1.0f;    /* P-071：预设路径无 width 语义，关真加宽 */
        } else if (rv == -2) {
            /* [PATCHED-AuraDSP P-033] 立体声自定义混响：将 freeverb.* 与 reverb.predelay
             * 映射为 vendor Progenitor2 原生参数（文档 §3.4）。 */
            auto clamp_f = [](float v, float lo, float hi) -> float {
                return v < lo ? lo : (v > hi ? hi : v);
            };
            AuraReverbNativeParams np;
            const float decay = clamp_f(h->p.fv_decay.load(std::memory_order_relaxed), 0.0f, 1.0f);
            const float damp = clamp_f(h->p.fv_damp.load(std::memory_order_relaxed), 0.0f, 1.0f);
            const float wet = clamp_f(h->p.fv_wet.load(std::memory_order_relaxed), 0.0f, 1.0f);
            const float dry = clamp_f(h->p.fv_dry.load(std::memory_order_relaxed), 0.0f, 1.0f);
            const float room = clamp_f(h->p.fv_roomsize.load(std::memory_order_relaxed), 0.5f, 2.5f);
            // fv_width 语义 0.2..2.0（与 MC 混响路径一致）；vendor 只接受 0..1，
            // 下限对齐 0.2（旧实现 0..1 会把 0.2 以下也放行，且 >1 静默饱和）。
            const float width = clamp_f(h->p.fv_width.load(std::memory_order_relaxed), 0.2f, 2.0f);
            const float predelay = clamp_f(h->p.reverb_predelay.load(std::memory_order_relaxed), 0.0f, 100.0f);
            /* P-071（ENG-2）：真实宽度交给 stage_reverb 的差值加宽（vendor
             * np.width 仍饱和 1.0 渲染，>1 部分由侧分量补放大兑现）。 */
            j->auraFvWidth = width;

            np.oversamplefactor = 1;
            np.ertolate = (wet < 0.001f) ? 0.0f : 0.3f;
            np.dry_db = (dry < 0.001f) ? -100.0f : clamp_f(20.0f * log10f(dry), -100.0f, 0.0f);
            np.wet_db = (wet < 0.001f) ? -100.0f : clamp_f(20.0f * log10f(wet), -100.0f, 0.0f);
            np.erefwet_db = (wet < 0.001f) ? -100.0f : clamp_f(np.wet_db - 9.0f, -100.0f, 0.0f);
            np.ereffactor = room;
            np.erefwidth = width > 1.0f ? 0.7f + 0.3f * (width - 1.0f) : 0.7f;
            // vendor width 域是 0..1：>1 的加宽在 Progenitor2 上饱和为 1.0
            np.width = width > 1.0f ? 1.0f : width;
            np.wander = 0.2f;
            np.bassb = 0.15f;
            np.spin = 0.7f;
            np.inputlpf_hz = 18000.0f;
            np.basslpf_hz = 500.0f;
            np.damplpf_hz = 18000.0f * powf(1000.0f / 18000.0f, damp);
            np.outputlpf_hz = 12000.0f;
            np.rt60_s = 0.5f + 9.5f * decay;
            np.delay_s = predelay / 1000.0f;

            Reverb_SetNative(j, &np);
        }
        ReverbEnable(j);
    } else {
        ReverbDisable(j);
    }
}

/* WP0 脚手架：混响路径判定（工程文档 §2）。
 *   0 = vendor Progenitor2 立体声路径：2ch（任意模式，process_impl 对
 *       ch<=2 一律走立体声链）、矩阵模式立体声源（mode=0 且未触发
 *       真多声道粘滞）、或双耳路径（spatial.binaural && spatial.enable
 *       && count>=4）。
 *   1 = 离散多声道 MC FDN 路径：mode=1 && count>2，或 mode=0 && count>2
 *       且本流已粘滞为真多声道（与 process_impl 的自动离散路由同源）。
 * 注意：mode=1 + count=2 实际仍走立体声链（multichannel = ch>2），故按
 * vendor 路径计 30ms，与真实活跃的混响引擎一致。
 * reverb.engine 只读参数与 WP1 的 apply_reverb 必须共用本判定。 */
int reverb_path_kind(auradsp_handle h) {
    if (!h) return 1;
    if (h->pending_channels.load(std::memory_order_relaxed) <= 2) return 0;
    const bool binaural =
        h->p.spatial_binaural.load(std::memory_order_relaxed) != 0 &&
        h->p.spatial_enable.load(std::memory_order_relaxed) != 0 &&
        h->p.spatial_output.load(std::memory_order_relaxed) != 2 &&
        h->pending_channels.load(std::memory_order_relaxed) >= 4;
    if (binaural) return 0;
    if (h->pending_mode.load(std::memory_order_relaxed) == 1) return 1;
    return h->mx_true_mc_latched.load(std::memory_order_relaxed) != 0 ? 1 : 0;
}

/* WP0 脚手架：拓扑变化（channels.mode/count、binaural、spatial.enable）
 * 的统一状态清理入口。WP6 落地。
 *
 * [PATCHED-AuraDSP P-047] 拆成「控制侧」+「RT 侧」两段（L-02）：
 *   - 控制侧（reset_channel_state，控制线程）：只做控制线程自己的事
 *     （池重载、vendor 段重建、liveprog 声道数）+ 写入目标代 reset_req；
 *   - RT 侧（reset_channel_state_rt，音频线程）：真正清理 RT 独占状态。
 * 原实现在控制线程直清 gate / filter / dyneq / tube / limiter / haas /
 * spatial 等 RT 正在使用的非原子状态 ⇒ 数据竞争（切通道数或空间开关时可能
 * 撕裂出 NaN / 爆音）。同范式见 McReverbState::reset_req（dsp_mc_reverb.cpp）。
 *
 * 逐模块清理：
 *   gate            gate_gain/state/hold/env/ds_lp/ds_env      [RT 侧]
 *   filter / shelf  z1/z2[8]                                   [RT 侧]
 *   dyneq           3 段 det_z1/det_z2/env/z1/z2               [RT 侧]
 *   tube            tube_process_mc 内部逐声道状态             [RT 侧]
 *   exciter/loudness 逐声道 one-pole / 包络                    [RT 侧]
 *   limiter         mc_limiter_* 环/包络/deque                  [RT 侧]
 *   bassmono/basspsycho  bm_lp[8] / psy_*                     [RT 侧]
 *   haas            haas_ring                                   [RT 侧]
 *   spatial         spatial_reset(h)                           [RT 侧]
 *   post_gain       post_gain_sm[8]                            [RT 侧]
 *   MC reverb       mc_reverb_reset(h)（本身即请求式）         [控制侧]
 *   comp/eq/arbmag 池  逐声道实例重载（P-047 双槽化后与 RT 零交集）[控制侧]
 *   vendor 段       apply_reverb(h) + 必要的 vendor refresh（P-036 预留）[控制侧]
 *   liveprog 声道数 LiveProgSetChannels                       [控制侧]
 *
 * 调用点：set_channels_mode/count、hook_spatial_binaural、
 * hook_spatial_enable；set_reverb_preset 只重置混响状态，不全量 reset。
 * 控制线程调用；不得在音频线程执行。 */
void reset_channel_state(auradsp_handle h, uint64_t target_generation) {
    if (!h) return;

    /* 0. 拓扑变更/重置：流级真多声道粘滞判定从头再判（控制侧先清，
     * RT 侧在 reset_channel_state_rt 同样清零，防旧流判定泄入新流）。 */
    h->mx_true_mc_latched.store(0, std::memory_order_relaxed);
    h->latch_reconfig_req.store(0, std::memory_order_relaxed);

    /* 1. 池重载（控制线程；P-047 双槽化后与 RT 零交集） */
    if (h->arbmag_pool.bank[h->arbmag_pool.active.load(std::memory_order_acquire)].loaded) {
        arbmag_pool_reload(h);
    }
    if (h->eq_pool.bank[h->eq_pool.active.load(std::memory_order_acquire)].loaded) {
        eq_pool_reload(h);
    }

    /* 2. MC reverb（请求式：淡出后由 RT 清） */
    mc_reverb_reset(h);

    /* 3. vendor 段 */
    if (h->open.load()) {
        apply_reverb(h);
    }

    /* 4. liveprog 环境感知 [PATCHED-AuraDSP P-038] */
    const int cur_ch = h->pending_channels.load(std::memory_order_relaxed);
    LiveProgSetChannels(&h->jdsp, cur_ch > 0 ? cur_ch : 2);
    if (h->mc_lp) mc_liveprog_set_channels(h->mc_lp, cur_ch > 0 ? cur_ch : 2);

    /* 5. 请求 RT 侧清理独占状态。几何请求显式携带下一代；非几何重置
     * 绑定当前 pending（准备期间则绑定仍在本 RT 生效的 active）。
     * 后果（ENG-24 契约）：pending 已发布而宿主仍按旧代处理时，这里的
     * 非几何重置不会执行——RT 只消费 active 代，claim 会把它原样放回。
     * 上面 1–4 步不受影响；RT 独占状态要等宿主采纳新代才清理。 */
    if (target_generation == 0) {
        target_generation = h->pending_generation.load(std::memory_order_seq_cst);
        if (target_generation == 0)
            target_generation = h->active_generation.load(std::memory_order_seq_cst);
    }
    h->reset_req.store(target_generation, std::memory_order_release);
}

/* RT 侧：清理全部 RT 独占的逐声道 / 逐块状态。
 * 只在音频线程调用（auradsp_process 入口消费 reset_req 时）。 */
void reset_channel_state_rt(auradsp_handle h) {
    if (!h) return;

    /* 0. 流级真多声道粘滞判定清零（新拓扑从首块重新判定） */
    h->mx_true_mc_latched.store(0, std::memory_order_relaxed);

    /* 1. gate + deesser（2026-12-18 拆出独立 deesser，状态一并清理） */
    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->gate_gain[c] = 1.0f;
        h->gate_state[c] = 1.0f;
        h->gate_hold_cnt[c] = 0;
        h->gate_env[c] = 0.0f;
        h->deesser_lp[c] = 0.0f;
        h->deesser_env[c] = 0.0f;
    }
    h->gate_ag_in = 0.0;
    h->gate_ag_out = 0.0;
    h->gate_ag_comp = 1.0;
    h->gate_ag_g_sm = 1.0f;

    /* 2. filter / shelf */
    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->shelf.z1[c] = 0.0;
        h->shelf.z2[c] = 0.0;
        h->filter.z1[c] = 0.0;
        h->filter.z2[c] = 0.0;
    }

    /* 3. dyneq */
    for (int b = 0; b < 3; ++b) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            h->dyneq_b[b].det_z1[c] = 0.0;
            h->dyneq_b[b].det_z2[c] = 0.0;
            h->dyneq_b[b].env[c] = 0.0;
            h->dyneq_b[b].z1[c] = 0.0;
            h->dyneq_b[b].z2[c] = 0.0;
            h->dyneq_b[b].dyn_z1[c] = 0.0;
            h->dyneq_b[b].dyn_z2[c] = 0.0;
        }
    }

    /* 4. tube */
    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->tube_os[c].reset();
        for (int i = 0; i < 32; ++i) h->tube_dry[c][i] = 0.0f;
        h->tube_dry_pos[c] = 0;
    }

    /* 5. exciter / loudness */
    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->exc_lp[c] = 0.0f;
        h->exc_os[c].reset();
        for (int i = 0; i < 32; ++i) h->exc_dry[c][i] = 0.0f;
        h->exc_dry_pos[c] = 0;
        /* 复核（2026-12-17）：偶次谐波 DC 跟踪也是 exciter 的 RT 独占状态，
         * 此前漏清——拓扑切换后首块会用陈旧 DC 去直流，产生低频瞬态。 */
        h->exc_even_dc[c] = 0.0f;
        h->loud_lp[c] = 0.0f;
        h->loud_hp[c] = 0.0f;
    }
    h->exc_zero_active = false;
    h->loud_level = 0.0;

    /* 6. limiter */
    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->mc_limiter_env[c] = 1.0f;
        h->mc_limiter_la_env[c] = 1.0f;
        h->mc_limiter_la_pos[c] = 0;
        h->mc_limiter_dq_head[c] = 0;
        h->mc_limiter_dq_count[c] = 0;
        h->mc_limiter_prev[c][0] = 0.0f;
        h->mc_limiter_prev[c][1] = 0.0f;
        for (int k = 0; k < auradsp_handle_s::kLimLookaheadMax; ++k) {
            h->mc_limiter_la_buf[c][k] = 0.0f;
            h->mc_limiter_gain_buf[c][k] = 1.0f;
        }
    }
    for (int c = 0; c < kMxMaxChannels; ++c)
        h->mc_limiter_dq_len[c] = 0;
    h->mc_limiter_la_active = false;   /* T1：拓扑复位后重新开始上升沿检测 */

    /* 7. bassmono / basspsycho */
    for (int c = 0; c < 8; ++c) {
        h->bm_lp[c] = 0.0f;
    }
    h->bm_reinit.store(0, std::memory_order_relaxed);
    /* R-G04-2：psycho 状态逐声道化，复位覆盖全部 8 声道。 */
    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->psy_lp[c] = 0.0f;
        h->psy_sub[c] = 0.0f;
        h->psycho_os[c].reset();
        for (int i = 0; i < 32; ++i) h->psycho_dry[c][i] = 0.0f;
        h->psycho_dry_pos[c] = 0;
    }
    h->psycho_zero_active = false;

    /* 8. haas */
    if (h->haas_ring && h->haas_ring_len > 0) {
        memset(h->haas_ring, 0, sizeof(float) * (size_t)h->haas_ring_len * 2);
        h->haas_pos = 0;
        h->haas_delay_sm = 0.0f;
        h->haas_delay_init = false;
    }

    /* 9. spatial（RT 独占状态：环形缓冲 / 历史 / one-pole） */
    spatial_reset(h);

    /* 10. MC 混响自动增益补偿平滑状态（RT 独占；混响本体由 mc_rev.reset_req
     * 走「淡出后清」路径，见 reset_channel_state 控制侧） */
    h->rev_ag_in = 0.0;
    h->rev_ag_out = 0.0;
    h->rev_ag_comp = 1.0;
    h->rev_g_sm = 1.0f;

    /* 11. post_gain 平滑状态 (WP5) */
    for (int c = 0; c < 8; ++c) {
        h->post_gain_sm[c] = 1.0f;
    }

    /* 12. [channels.upmix_fill] 源活动保持窗（拓扑变化后不得跨块残留） */
    for (int c = 0; c < kMxMaxChannels; ++c) {
        h->upmix_hold[c] = 0;
    }
    /* RV18-ENG-09：exchange 而非 store(0)，并发 fetch_or 的位不被吞。 */
    h->front_state_reset_req.exchange(0, std::memory_order_acq_rel);
}

/* 2026-12-18（F-03/H-3）：RT 独占状态清理（RT 块首消费）。
 * 控制线程在 enable/声道掩码变化时 fetch_or 请求位；这里只清被请求节点的
 * 历史状态，避免整链重置给其他效果带来额外瞬态。空间组件（late_send 归零、
 * motion 切换）同样只经请求位清理，控制线程不得直写其 RT 独占状态。 */
void front_state_reset_rt(auradsp_handle h) {
    const uint32_t bits = h->front_state_reset_req.exchange(0, std::memory_order_acq_rel);
    if (!bits) return;
    if (bits & kResetFrontGate) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            h->gate_gain[c] = 1.0f;
            h->gate_state[c] = 1.0f;
            h->gate_hold_cnt[c] = 0;
            h->gate_env[c] = 0.0f;
        }
        h->gr_gate.store(0.0f, std::memory_order_relaxed);
        /* RV18-ENG-26（2026-12-21）：门控自动增益状态一并清——拓扑复位
         * reset_channel_state_rt 与 gate_ag_reset_req 两条路径都清这四个量，
         * 唯独这里漏了：重开/换掩码后自动增益带着旧块的 rin/rout/补偿
         * 继续平滑。 */
        h->gate_ag_in = 0.0;
        h->gate_ag_out = 0.0;
        h->gate_ag_comp = 1.0;
        h->gate_ag_g_sm = 1.0f;
    }
    if (bits & kResetFrontFilter) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            h->filter.z1[c] = 0.0;
            h->filter.z2[c] = 0.0;
        }
    }
    if (bits & kResetFrontShelf) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            h->shelf.z1[c] = 0.0;
            h->shelf.z2[c] = 0.0;
        }
    }
    if (bits & kResetFrontDeesser) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            h->deesser_lp[c] = 0.0f;
            h->deesser_env[c] = 0.0f;
        }
    }
    if (bits & kResetFrontPsycho) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            h->psy_lp[c] = 0.0f;
            h->psy_sub[c] = 0.0f;
            h->psycho_os[c].reset();
            for (int i = 0; i < 32; ++i) h->psycho_dry[c][i] = 0.0f;
            h->psycho_dry_pos[c] = 0;
        }
        h->psycho_zero_active = false;
    }
    /* 2026-12-18（H-3）：空间组件的 RT 独占状态只在这里清理。 */
    if (bits & kResetSpatLate) {
        spatial_late_reset(h);
    }
    if (bits & kResetSpatMotion) {
        h->spat_motion_phase = 0.0;
    }
}


void apply_stereo(auradsp_handle h) {
    JamesDSPLib* j = &h->jdsp;
    const float sm = h->p.stereo_mix.load(std::memory_order_relaxed);
    const bool en = h->p.stereo_enable.load(std::memory_order_relaxed) != 0;
    if (en && sm > 0.0f) {
        StereoEnhancementSetParam(j, sm);
        StereoEnhancementEnable(j);
        /* P-002：分带状态在 Refresh 时被清，apply 后重放宿主值 */
        if (h->p.stereo_band_used.load(std::memory_order_relaxed)) {
            for (int i = 0; i < 5; ++i)
                StereoEnhancementSetBandMix(j, i,
                    h->p.stereo_band[i].load(std::memory_order_relaxed));
        }
    } else {
        StereoEnhancementDisable(j);
    }
}


void apply_eq(auradsp_handle h) {
    /* [PATCHED-AuraDSP P-030] eq.enable=0 必须真的关掉 vendor EQ。
     * 上游 MultimodalEqualizerEnable 只有 `if (enable) equalizerEnabled = 1;`
     * ——**没有 else 分支**，标志位一旦置 1 就永不归零；上游另有一个
     * MultimodalEqualizerDisable 才做归零，但宿主从不调它。结果：用户把
     * eq.enable 关掉后 EQ 仍在处理音频（实测 96k：enable=1 → -6.01dB，
     * enable=0 → -6.01dB，完全不变）。
     * 修法（改宿主而非上游，降低同步冲突风险）：关态显式调 Disable。
     * equalizerForceRefresh 的消费留在 Enable 分支内——关态不消费，
     * 下次打开时会重建一次 IR（这正是想要的语义）。 */
    if (h->p.eq_enable.load(std::memory_order_relaxed)) {
        MultimodalEqualizerEnable(&h->jdsp, 1);
        eq_pool_reload(h);
    } else {
        MultimodalEqualizerDisable(&h->jdsp);
    }
}


void apply_post(auradsp_handle h) {
    JamesDSPSetPostGain(&h->jdsp, h->p.post_gain.load(std::memory_order_relaxed));
    JamesDSPSetPostGainCh(&h->jdsp, 0, h->p.post_gain_ch[0].load(std::memory_order_relaxed));
    JamesDSPSetPostGainCh(&h->jdsp, 1, h->p.post_gain_ch[1].load(std::memory_order_relaxed));
}

/* 多声道输出增益与逐声道 trim (Category A, Step 15)
 *
 * [ADR-010 不变量] 限幅器是内置信号链的最后一道门。
 * 本函数（总输出增益 + 逐声道 trim）**必须**排在 limiter_process_mc 之前：
 * 限幅器开启时，post.gain 上推只会表现为 GR 上升，最终输出仍被门限兜住；
 * 限幅器关闭时 post.gain 才是纯输出增益。
 * 反向（post gain 排到限幅器之后）会架空限幅器的保护——禁止这样改。
 * 门禁：test/smoke/smoke_limiter_final_gate.py（立体声 / 矩阵 / 双耳 / 离散多声道
 * 四路径 × 「限幅开 → 峰值 ≤ 门限」×「限幅关 → 峰值超门限」反向对照）。 */
void post_gain_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || !io || frames <= 0 || ch <= 0) return;

    const float master_db = h->p.post_gain.load(std::memory_order_relaxed);
    const float fs = (h->sample_rate > 0.0f) ? (float)h->sample_rate : 48000.0f;
    const float alpha = expf(-(float)frames / (0.010f * fs));

    bool all_unity = (fabsf(master_db) < 1e-5f);
    float target_g[8];
    const int max_c = (ch > 8) ? 8 : ch;
    for (int c = 0; c < max_c; ++c) {
        const float ch_db = h->p.post_gain_ch[c].load(std::memory_order_relaxed);
        if (fabsf(ch_db) >= 1e-5f) all_unity = false;
        target_g[c] = powf(10.0f, (master_db + ch_db) * 0.05f);
    }

    if (all_unity) {
        bool fully_settled = true;
        for (int c = 0; c < max_c; ++c) {
            if (fabsf(h->post_gain_sm[c] - 1.0f) >= 1e-5f) {
                fully_settled = false;
                break;
            }
        }
        if (fully_settled) return; /* 全 0dB 时逐样本 bit-exact 直通 */
    }

    float g[8];
    for (int c = 0; c < max_c; ++c) {
        h->post_gain_sm[c] = alpha * h->post_gain_sm[c] + (1.0f - alpha) * target_g[c];
        if (fabsf(h->post_gain_sm[c] - target_g[c]) < 1e-5f) {
            h->post_gain_sm[c] = target_g[c];
        }
        g[c] = h->post_gain_sm[c];
    }

    for (int i = 0; i < frames; ++i) {
        for (int c = 0; c < max_c; ++c) {
            io[i * ch + c] *= g[c];
        }
    }
}


/* P-010：bass/eq/tube/comp 输出增益门 + 自动补偿落地 vendor stage。
 * P-033（WP1）：reverb 扩展为 fx 槽 5，Freeverb 退役后 vendor 路径不丢功能。
 * 每项独立下推，无 vendor 锁（对齐 float 写，x86 原子；切态重置在 vendor 内）。 */
void apply_fx_gains(auradsp_handle h) {
    static constexpr struct { std::atomic<float> Params::*db;
                              std::atomic<int32_t> Params::*on; int fx; } kFx[] = {
        { &Params::tube_outgain, &Params::tube_autogain, 0 },
        { &Params::comp_outgain, &Params::comp_autogain, 1 },
        { &Params::bass_outgain, &Params::bass_autogain, 2 },
        { &Params::eq_outgain,     &Params::eq_autogain,     3 },
        { &Params::arbmag_outgain, &Params::arbmag_autogain, 4 },
        { &Params::reverb_outgain, &Params::reverb_autogain, 5 },
    };
    for (const auto& f : kFx) {
        const float db = (h->p.*(f.db)).load(std::memory_order_relaxed);
        JamesDSPSetFxOutGain(&h->jdsp, f.fx, powf(10.0f, db * 0.05f));
        JamesDSPSetFxAutoGain(&h->jdsp, f.fx,
            (h->p.*(f.on)).load(std::memory_order_relaxed) ? 1 : 0);
    }
}


void apply_liveprog(auradsp_handle h) {
    if (h->p.lp_enable.load(std::memory_order_relaxed))
        LiveProgEnable(&h->jdsp);
    else
        LiveProgDisable(&h->jdsp);
}


/* 多声道 Liveprog（方案 B）：同步环境（采样率/声道数）并下发使能。 */
void apply_liveprogmc(auradsp_handle h) {
    if (!h->mc_lp) return;
    mc_liveprog_set_sample_rate(h->mc_lp,
        (h->jdsp.trueSampleRate > 0.0f) ? h->jdsp.trueSampleRate : h->jdsp.fs);
    const int cur_ch = h->pending_channels.load(std::memory_order_relaxed);
    mc_liveprog_set_channels(h->mc_lp, cur_ch > 0 ? cur_ch : 2);
    mc_liveprog_set_enabled(h->mc_lp,
        h->p.lp_mc_enable.load(std::memory_order_relaxed) ? 1 : 0);
}


/* MC 代码加载成功后把宿主显式设置过的滑块发布到 LiveProg 影子槽。 */
void mc_lp_refresh_sliders(auradsp_handle h) {
    if (!h->mc_lp) return;
    for (int i = 0; i < 64; ++i) {
        if (h->lp_mc_param_set[i]) {
            mc_liveprog_set_slider(h->mc_lp, i + 1,
                h->p.lp_mc_param[i].load(std::memory_order_relaxed));
        }
    }
    /* [审查 M11 2026-11-24] 同 lp_refresh_sliders：不在控制线程对
     * 活动槽 execute @slider；MC 处理路径每块开头在 RT 线程执行
     * slider 段，新值下一块生效。 */
}


void apply_tube(auradsp_handle h) {
    if (h->p.tube_enable.load(std::memory_order_relaxed)) {
        VacuumTubeSetGain(&h->jdsp, (double)h->p.tube_gain.load(std::memory_order_relaxed));
        /* P-011：音色/混合/补偿每次推送（create 即默认全湿 0dB；VTInit 不重置这三个值） */
        VacuumTubeSetCharacter(&h->jdsp, (int)h->p.tube_style.load(std::memory_order_relaxed));
        VacuumTubeSetDryWet(&h->jdsp, h->p.tube_mix.load(std::memory_order_relaxed));
        VacuumTubeSetOutComp(&h->jdsp, (double)h->p.tube_compensation.load(std::memory_order_relaxed));
        VacuumTubeEnable(&h->jdsp);
    } else {
        VacuumTubeDisable(&h->jdsp);
    }
}


void apply_crossfeed(auradsp_handle h) {
    const int en = h->p.xfeed_enable.load(std::memory_order_relaxed) ? 1 : 0;
    if (en) {
        CrossfeedEnable(&h->jdsp, 1);
        const int mode = h->p.xfeed_mode.load(std::memory_order_relaxed);
        const unsigned int fs = (unsigned int)h->jdsp.fs;
        float fcut = 0.0f, feed = 0.0f;
        if (mode == 3) {
            fcut = h->p.xfeed_fcut.load(std::memory_order_relaxed);
            if (fcut < 300.0f) fcut = 300.0f;
            if (fcut > 2000.0f) fcut = 2000.0f;
            feed = h->p.xfeed_feed.load(std::memory_order_relaxed);
            if (feed < 1.0f) feed = 1.0f;
            if (feed > 15.0f) feed = 15.0f;
        }
        /* 2026-10-31 审查修复：BS2BInit 会 memset 整块 bs2b 状态。旧实现
         * 每次参数变更都重建 → 拖 fcut/feed 滑块时滤波器历史被反复清空，
         * 表现为咔哒声与瞬态失真。只在档位/采样率（自定义模式含系数）
         * 真正变化时重建；纯开关切换不丢历史。 */
        const bool sameModeAndFs =
            h->xfeed_state_mode == mode && h->xfeed_state_fs == fs;
        const bool sameCoefficients = mode != 3 ||
            (fabsf(h->xfeed_state_fcut - fcut) < 1.0f &&
             fabsf(h->xfeed_state_feed - feed) < 0.05f);
        if (sameModeAndFs && sameCoefficients) return;

        if (mode == 1) {
            /* Chu Moy: 700 Hz, 6.0 dB */
            h->jdsp.advXF.mode = 0;
            BS2BInit(&h->jdsp.advXF.bs2b[0], fs, BS2B_CMOY_CLEVEL);
        } else if (mode == 2) {
            /* Jan Meier: 650 Hz, 9.5 dB */
            h->jdsp.advXF.mode = 1;
            BS2BInit(&h->jdsp.advXF.bs2b[1], fs, BS2B_JMEIER_CLEVEL);
        } else if (mode == 3) {
            /* Custom: fcut & feed */
            int flevel = BS2BCalculateflevel((unsigned int)fcut, (unsigned int)(feed * 10.0f));
            h->jdsp.advXF.mode = 0;
            BS2BInit(&h->jdsp.advXF.bs2b[0], fs, flevel);
        } else {
            /* Mode 0: Default (BS2B standard / EasyEffects default: 700 Hz, 4.5 dB) */
            h->jdsp.advXF.mode = 0;
            BS2BInit(&h->jdsp.advXF.bs2b[0], fs, BS2B_DEFAULT_CLEVEL);
        }
        h->xfeed_state_mode = mode;
        h->xfeed_state_fs = fs;
        h->xfeed_state_fcut = fcut;
        h->xfeed_state_feed = feed;
    } else {
        CrossfeedDisable(&h->jdsp);
        // 关闭后清镜像：再次开启（尤其 fs 已变）必须重新初始化
        h->xfeed_state_mode = -1;
        h->xfeed_state_fs = 0;
        h->xfeed_state_fcut = -1.0f;
        h->xfeed_state_feed = -1.0f;
    }
}


void apply_convolver(auradsp_handle h) {
    if (h->p.conv_enable.load(std::memory_order_relaxed) &&
        h->ir_ready.load(std::memory_order_relaxed))
        Convolver1DEnable(&h->jdsp);
    else
        Convolver1DDisable(&h->jdsp);
}


/* E-01：7 个频带按索引保持并强制严格递增（最小间隔 1Hz）。
 * 参数表对 comp.freqN 各自只做 [20,20000] 钳制；外部预设/会话可能给出
 * 非单调频点。这里只调整频率，不交换 gainN，确保 UI、预设与引擎的
 * band 索引身份一致；等值频点按最小间隔拉开，避免插值分母为 0。 */
static void clamp_comp_bands(double* freqs) {
    const double kMinGap = 1.0;
    for (int i = 1; i < 7; ++i) {
        if (freqs[i] < freqs[i - 1] + kMinGap) freqs[i] = freqs[i - 1] + kMinGap;
    }
    /* 上限侧回压：最坏（全 20000）从 19994 起排，仍在 [20,20000] 内。 */
    if (freqs[6] > 20000.0) freqs[6] = 20000.0;
    for (int i = 5; i >= 0; --i) {
        if (freqs[i] > freqs[i + 1] - kMinGap) freqs[i] = freqs[i + 1] - kMinGap;
    }
}

void apply_comp(auradsp_handle h) {
    if (h->p.comp_enable.load(std::memory_order_relaxed)) {
        /* [PATCHED-AuraDSP P-018 B1-c] compander 控制侧重置改影子构建 + 原子换
         * 指针（CompressorCommit，同 B1-a liveprog / B1-b ddc 范式），
         * 替代 Z13 的「RT stage_comp 持 jdsp_lock + 此处同锁」全程互斥。
         * 背景：CompressorSetParam(forceRefresh=1) 做 FFTCompanderInit
         * 全量重算（2026-10-23 minidump：拖 comp.gain 滑块即崩，根因是
         * 重置与 RT 消耗无互斥致 mOutputBufferCount 减成 -1 越界空写）；
         * Z13 用互斥关闭了竞争，但持锁时长即重建时长——参数频调时 RT
         * 反复卡死。影子方案下 RT 块首只读一次 compActive 快照，控制
         * 线程在非活动槽重建后原子换指针，两侧零交集。
         * -4（引擎忙：RT 卡在 comp 内 >500ms 的极端场景）时提交可能已
         * 逐声道发布部分新快照；p-struct 已存新值，compForceRefresh 保持 1，
         * 下一次任意 comp.* 变更会重试收敛——不静音、不退化到活动槽原地
         * 重建（UAF），失败时也不新启用压限器。 */
        double freqs[7];
        double gains[7];
        for (int i = 0; i < 7; ++i) {
            freqs[i] = (double)h->p.comp_freq[i].load(std::memory_order_relaxed);
            /* RV27-F-04：逐段权重功能取消，经典模式与多段一致按标准压制
             * （-1.0）处理；comp.gain1..7 仅保留参数兼容，不再参与增益律。 */
            gains[i] = -1.0;
        }
        clamp_comp_bands(freqs);
        /* 仅在初次启用或挂起全量刷新（如采样率变更）时触发 forceRefresh；
         * 正常调参（阈值/增益/频率变动）走影子更新增益曲线，不触发 FFTCompanderInit
         * 重置环形缓冲区，杜绝拖动滑块时音频断续。
         * 若 granularity/tfresolution 变更，CompressorCommit 内部
         * initWillRun 仍会自动识别并安全重建。 */
        /* ENG-1（P-070）：频段表必须按消费路径的采样率构建——离散 MC 在
         * 设备率上直跑 compander（comp_process_mc），立体声经 ASRC 跑在
         * jdsp.fs 工作率。路径率与已提交表率（jdsp.compTableFs）不一致
         * 时同样强制全量刷新，使模式/设备率切换后表自动收敛到当前路径
         * （与 eq/arbmag 在 a879ed8c 的设备率口径对齐）。
         * 路径判读用 pending 拓扑而非 active（p.channels_mode）：提交
         * 发生在控制线程，而 active 模式要等 RT 在下一块消费 pending
         * 几何后才更新——按 active 判读则「先设几何、再设 comp 参数」
         * 的宿主序列永远在旧模式下建表，且此后无任何重提交触发点。
         * pending 是宿主已提交的拓扑意图，RT 首块即收敛到它；过渡的
         * 几个块沿用旧表，与模式切换本身的通道状态复位同量级。
         * R-C04-A（2026-12-01）补漏：双耳折叠是第三条消费路径——
         * auradsp_process 的派发在 spatial.binaural && spatial.enable
         * && 声道数>=4 时（与 channels.mode 无关）把全流折成双耳立体
         * 声对并复用完整立体声链，comp 随之在 jdsp.fs 工作率消费，
         * 而非 comp_process_mc 的设备率。旧判读只看 pending_mode，
         * 离散+双耳时按设备率建表、按工作率消费，96k 实测压缩深度
         * 由 ~0.08 塌到 0.28（smoke_mc_comp_binaural_rate 钉住）。
         * 折叠判读与 RT 派发同式，声道数取 pending（同上纪律）；
         * 双耳/空间开关变化时由 hook_spatial_* 重提交使表率收敛。 */
        const bool binaural_fold =
            h->p.spatial_binaural.load(std::memory_order_relaxed) != 0 &&
            h->p.spatial_enable.load(std::memory_order_relaxed) != 0 &&
            h->p.spatial_output.load(std::memory_order_relaxed) != 2 &&
            h->pending_channels.load(std::memory_order_relaxed) >= 4;
        /* mode=1 且 ch>2 或 矩阵模式真多声道粘滞（auto-MC）走
         * comp_process_mc（设备率）；矩阵立体声源 / 双耳折叠 / 2ch 走
         * 立体声链（工作率）。 */
        const bool multichannel_comp =
            comp_runs_device_rate(h, binaural_fold);
        /* [ENG-02 双表 P-123] 两率集恒双建：工作率集 @jdsp.fs（立体声
         * 链 ASRC 域）+ 设备率集 @sample_rate（离散 MC 直跑域），RT
         * 按路由选集，粘滞翻转当块即对率，不再等 drain 重建。当前
         * 消费集先提交（失败时先保可闻路径）。同率短路单提交+别名。 */
        const float rate_fs[2] = {
            (float)h->jdsp.fs,
            (h->sample_rate > 0.0f) ? (float)h->sample_rate : 48000.0f};
        CompBandParams bands[7];
        for (int b = 0; b < 7; ++b) {
            bands[b].thresholdDb = h->p.comp_band_thr[b].load(std::memory_order_relaxed);
            bands[b].ratio = h->p.comp_band_ratio[b].load(std::memory_order_relaxed);
            bands[b].kneeDb = h->p.comp_band_knee[b].load(std::memory_order_relaxed);
            bands[b].attackT = h->p.comp_band_attack[b].load(std::memory_order_relaxed);
            bands[b].releaseT = h->p.comp_band_release[b].load(std::memory_order_relaxed);
            bands[b].enable = (unsigned char)h->p.comp_band_enable[b].load(std::memory_order_relaxed);
            bands[b].solo = (unsigned char)h->p.comp_band_solo[b].load(std::memory_order_relaxed);
            bands[b].mute = (unsigned char)h->p.comp_band_mute[b].load(std::memory_order_relaxed);
            bands[b].attackFac = 0.0f;
            bands[b].releaseFac = 0.0f;
        }
        /* 标量参数先 hoist：双提交读同一代参数。 */
        const int granularity = h->p.comp_granularity.load(std::memory_order_relaxed);
        const int tfresolution = h->p.comp_tfresolution.load(std::memory_order_relaxed);
        const float threshold = h->p.comp_threshold.load(std::memory_order_relaxed);
        const float ratio = h->p.comp_ratio.load(std::memory_order_relaxed);
        const float knee = h->p.comp_knee.load(std::memory_order_relaxed);
        const float mix = h->p.comp_mix.load(std::memory_order_relaxed);
        const float attack = h->p.comp_attack.load(std::memory_order_relaxed);
        const float release = h->p.comp_release.load(std::memory_order_relaxed);
        const float sc_hpf = h->p.comp_sc_hpf.load(std::memory_order_relaxed);
        const unsigned char mb_enable =
            (unsigned char)h->p.comp_mb_enable.load(std::memory_order_relaxed);
        auto commit_set = [&](int rateIdx, float fs) {
            const char force = h->jdsp.compForceRefresh ||
                               !h->jdsp.compEnabled ||
                               h->jdsp.compTableFs[rateIdx] != fs;
            const int rc = CompressorCommit(
                &h->jdsp, rateIdx, fs, granularity, tfresolution,
                threshold, ratio, knee, mix, attack, release, sc_hpf,
                mb_enable, bands, force, freqs, gains, 1, 1);
            if (rc == 1) h->jdsp.compTableFs[rateIdx] = fs;
            return rc;
        };
        int commitResult;
#if AURA_COMP_DUAL_TABLE
        if (rate_fs[0] == rate_fs[1]) {
            commitResult = commit_set(0, rate_fs[0]);
            if (commitResult == 1) {
                CompressorAliasDeviceSet(&h->jdsp);
                h->jdsp.compTableFs[1] = rate_fs[1];
            }
        } else {
            const int cur = multichannel_comp ? 1 : 0;
            commitResult = commit_set(cur, rate_fs[cur]);
            if (commitResult == 1) commitResult = commit_set(1 - cur, rate_fs[1 - cur]);
        }
#else
        /* 单表回滚：按当前消费率建表（旧行为），表率记两格同值。 */
        commitResult = commit_set(0, rate_fs[multichannel_comp ? 1 : 0]);
        if (commitResult == 1) h->jdsp.compTableFs[1] = h->jdsp.compTableFs[0];
#endif
        if (commitResult == 1) {
            h->jdsp.compForceRefresh = 0;
            h->jdsp.compEnabled = 1;
        } else {
            /* P-069：提交逐声道立即发布，失败时先前声道可能已换入新快照，
             * 后续声道仍为旧快照；保留刷新请求，绝不在失败时新启用压限器。 */
            h->jdsp.compForceRefresh = 1;
        }
    } else {
        /* 关闭只写 enabled 标志（x86 对齐 int 原子；RT 最多少停用一块），
         * 无结构变更，无需任何互斥。 */
        CompressorDisable(&h->jdsp);
    }
}

void drain_latch_reconfigure(auradsp_handle h) {
    if (!h) return;
    if (h->latch_reconfig_req.load(std::memory_order_acquire) == 0) return;
    h->latch_reconfig_req.store(0, std::memory_order_release);
    if (!h->open.load(std::memory_order_acquire)) return;
    /* [ENG-02/03 收口 2026-12-22] 粘滞翻转/流边界后 drain 只收敛
     * reverb 归属与延迟：comp 双表预置（P-123）使表率翻转当块即对，
     * 不再靠 drain 重建；流边界清粘滞由 auradsp_stream_boundary
     * 请求位在 RT 块首消费（同几何切歌/切源恢复上混），几何变化
     * 由拓扑重置兜底。reverb/延迟零窗口化明确不做（设计 §5）。 */
    apply_reverb(h);
    if (h->p.comp_enable.load(std::memory_order_relaxed)) apply_comp(h);
    compute_latency(h, &h->latency_ms);
}


void apply_arbmag(auradsp_handle h) {
    if (h->p.arbmag_enable.load(std::memory_order_relaxed) &&
        h->p.arbmag_ready.load(std::memory_order_relaxed)) {
        ArbitraryResponseEqualizerEnable(&h->jdsp, 1);
        /* B5 后续：主 conv 就绪的同时把逐声道池同步到同一 IR（控制线程）。 */
        arbmag_pool_reload(h);
    } else {
        ArbitraryResponseEqualizerDisable(&h->jdsp);
    }
}


/* ======================================================================
 * [PATCHED-AuraDSP P-047] 逐声道卷积池的双槽（影子槽）基础设施
 *
 * 与 legacy 侧 comp（B1-c）/ liveprog（B1）/ ddc（B1-b）影子槽范式同式：
 *   控制侧在非活动影子槽重建 → 原子发布活动槽 → 旧槽退役并延迟回收。
 * 完整设计说明见 engine_internal.h 的 PoolBank 注释。
 * ====================================================================== */

/* 墙钟上界与自旋预算：照抄 comp B1-c 的 kCompSlotWaitMs / kCompSlotSpinCount。
 * 自旋优先的原因：RT 块间隙通常在百微秒级，纯 sleep 的毫秒级实际粒度会把
 * 控制线程拖垮；超预算后回落 sleep，总墙钟仍受 kPoolSlotWaitMs 收敛。 */
static constexpr double kPoolSlotWaitMs = 500.0;
static constexpr unsigned int kPoolSlotSpinCount = 60000;

/* S4（2026-11-01）：时间/睡眠统一走 platform/port/time.h（CP-12 端口），
 * 不再在本文件手抄 std::chrono 实现 —— 与 plugin_host_manager 同口径。
 * 端口语义对齐：now_ms 为单调毫秒（转 double 供 deadline 运算）、
 * sleep_ms(0) 即 yield、sleep_ms(ms) 即 sleep_for。调用点都在控制线程
 * （影子槽重建/等待），不进 RT 音频路径，符合端口的线程契约。 */
static double pool_now_ms() {
    return static_cast<double>(auradsp::platform::now_ms());
}
static void pool_yield() { auradsp::platform::sleep_ms(0); }
static void pool_sleep_ms(unsigned int ms) {
    auradsp::platform::sleep_ms(ms);
}

/* 选影子槽：活动槽的对偶（act ^ 1）。
 * 在途守卫双条件任一满足即可复用该槽：
 *   (a) in_flight == 0 —— 无 RT 块在途（覆盖音频停流时 proc_count 冻结）；
 *   (b) proc_count >= retired_at —— 换出后已跑满一个音频块。
 * 返回影子槽下标；-1 = 墙钟超限仍不可用（放弃本次重载，旧 IR 继续生效）。 */
static int pool_pick_shadow(auradsp_handle_s::PoolBank* banks,
                            std::atomic<int>& active,
                            std::atomic<uint64_t>& proc_count,
                            std::atomic<int>& in_flight,
                            double deadline) {
    for (unsigned int spin = 0;; ++spin) {
        const int act = active.load(std::memory_order_acquire);
        const int shadow = act ^ 1;
        const uint64_t ra = banks[shadow].retired_at;
        if (ra == 0) return shadow;   /* 从未当活动槽 → 立即可用 */
        const uint64_t pc = proc_count.load(std::memory_order_acquire);
        const int inf = in_flight.load(std::memory_order_acquire);
        if (inf == 0 || pc >= ra) return shadow;   /* 在途守卫通过 */
        if (pool_now_ms() >= deadline) return -1;
        if (spin < kPoolSlotSpinCount) { pool_yield(); continue; }
        pool_sleep_ms(1);
    }
}

/* 发布影子槽为新的活动槽，并把旧活动槽标记退役。
 * retired_at = 换出时刻的 proc_count 快照 + 1（与 comp B1-c 同序：换指针后读）。
 * 正确性：proc_count 在 RT 块首递增，retired_at = q+1 意味着「换出后至少又开过
 * 一个块」；该块快照到的是新活动槽，而快照到旧槽的那一块必然已结束 ⇒ 旧槽可写。 */
static void pool_publish(auradsp_handle_s::PoolBank* banks,
                         std::atomic<int>& active,
                         std::atomic<uint64_t>& proc_count,
                         int shadow) {
    banks[shadow].retired_at = 0;   /* 影子槽复位（即将成为活动槽） */
    const int prev = active.exchange(shadow, std::memory_order_release);
    const uint64_t q = proc_count.load(std::memory_order_acquire);
    if (prev != shadow) banks[prev].retired_at = q + 1;   /* 旧活动槽退役 */
}

/* B5 后续：arbmag 逐声道池（8×FFTConvolver1x1，IR 与主 arbMag.conv 同源）。
 * 线程契约：alloc/free/reload 全部控制线程；RT 线程只读池指针与 loaded 标志。
 * 内容等价性：同一 eqFil、同一 blockSize 下，1x1 输出 == 2x2 对应声道输出
 * （独立 inputBuffer/segments，无跨声道状态）。
 * [PATCHED-AuraDSP P-047] 双槽化（L-03）：每池 2 个 bank，控制侧在影子 bank
 * 上重建 IR 后原子发布，RT 块首只读一次活动 bank。 */
void arbmag_pool_alloc(auradsp_handle h) {
    if (!h) return;
    for (int b = 0; b < 2; ++b) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            if (!h->arbmag_pool.bank[b].conv[c]) {
                auto* conv = new (std::nothrow) FFTConvolver1x1();
                if (!conv) return; /* OOM：保持空位，process 侧直通 */
                FFTConvolver1x1Init(conv);
                h->arbmag_pool.bank[b].conv[c] = conv;
            }
        }
    }
}

void arbmag_pool_free(auradsp_handle h) {
    if (!h) return;
    for (int b = 0; b < 2; ++b) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            if (h->arbmag_pool.bank[b].conv[c]) {
                FFTConvolver1x1Free(h->arbmag_pool.bank[b].conv[c]);
                delete h->arbmag_pool.bank[b].conv[c];
                h->arbmag_pool.bank[b].conv[c] = nullptr;
            }
        }
        h->arbmag_pool.bank[b].loaded = 0;
        h->arbmag_pool.bank[b].retired_at = 0;
    }
    h->arbmag_pool.active.store(0, std::memory_order_release);
    h->arbmag_pool.proc_count.store(0, std::memory_order_relaxed);
    h->arbmag_pool.in_flight.store(0, std::memory_order_relaxed);
}

/* 控制线程：用当前 GetFilter(eqFil) 同步重载全池。IR 源与主 conv 完全相同
 * （同一 coeffGen.GetFilter(fs) 调用——注意主链 StringParser/Enable 的
 * ForceRefresh 路径也会重算 eqFil；池与主 conv 共用同一份，不存在漂移）。
 * [PATCHED-AuraDSP P-047] 改为「影子 bank 重建 + 原子发布」：原实现直接在
 * 活动卷积器上 LoadImpulseResponse（内部 free + 重分配），与 RT 的 Process
 * 竞争 ⇒ 释放后使用（UAF）。 */
static unsigned mc_pool_block_frames(auradsp_handle h) {
    const int frames = h->lat_block_frames.load(std::memory_order_relaxed);
    return (unsigned)(frames > 0 ? frames : (h->max_block > 0 ? h->max_block : 0));
}

void arbmag_pool_reload(auradsp_handle h) {
    if (!h) return;
    /* 曲线已清空（ready=0）时不重建：此时 coeffGen 的节点已被 EqNodesFree
     * 释放，重建只会得到一条平坦 IR，与「曲线已清空 ⇒ 直通」的语义不符。 */
    if (!h->p.arbmag_ready.load(std::memory_order_relaxed)) return;
    const unsigned block = mc_pool_block_frames(h);
    const unsigned irLen = h->jdsp.arbMag.instance.filterLen;
    float* eqFil = nullptr;
    if (block != 0 && irLen != 0) {
        eqFil = h->jdsp.arbMag.instance.coeffGen.GetFilter(
            &h->jdsp.arbMag.instance.coeffGen, (float)h->sample_rate);
    }

    /* 选影子槽（在途守卫 + 有界等待）。守卫不通过则放弃本次重载：旧 IR 继续
     * 生效 —— 绝不原地重建活动槽（那会与 RT 竞争 → UAF）。 */
    const double deadline = pool_now_ms() + kPoolSlotWaitMs;
    const int shadow = pool_pick_shadow(h->arbmag_pool.bank, h->arbmag_pool.active,
                                        h->arbmag_pool.proc_count, h->arbmag_pool.in_flight,
                                        deadline);
    if (shadow < 0) return;

    /* 在影子槽上装载（与 RT 零交集） */
    auradsp_handle_s::PoolBank& sb = h->arbmag_pool.bank[shadow];
    int ok = 0;
    if (eqFil && block != 0 && irLen != 0) {
        ok = 1;
        for (int c = 0; c < kMxMaxChannels; ++c) {
            auto* conv = sb.conv[c];
            if (!conv) { ok = 0; break; }
            if (!FFTConvolver1x1LoadImpulseResponse(conv, block, eqFil, irLen)) {
                ok = 0;
                break;
            }
        }
    }
    sb.loaded = ok;   /* 0 = 未装载 → RT 直通（与旧语义一致） */
    pool_publish(h->arbmag_pool.bank, h->arbmag_pool.active,
                 h->arbmag_pool.proc_count, shadow);
}

/* 发布一个「未装载」的活动槽（等效旧语义的 loaded = 0 → RT 直通）。
 * 走影子槽 + 在途守卫，不直写活动槽（直写会与 RT 读 loaded 竞争）。
 * 守卫不通过时放弃：此时 arbmag_ready=0 已让 RT 直通，池内残留 IR 不会被使用。 */
void arbmag_pool_disable(auradsp_handle h) {
    if (!h) return;
    const int shadow = pool_pick_shadow(h->arbmag_pool.bank, h->arbmag_pool.active,
                                        h->arbmag_pool.proc_count, h->arbmag_pool.in_flight,
                                        pool_now_ms());   /* 已过期的墙钟 ⇒ 不等待 */
    if (shadow < 0) return;
    h->arbmag_pool.bank[shadow].loaded = 0;
    pool_publish(h->arbmag_pool.bank, h->arbmag_pool.active,
                 h->arbmag_pool.proc_count, shadow);
}

/* RT 线程：交织缓冲单声道处理（无分配、无锁）。
 * 选中（mask 位 && enable && ready && 活动 bank 已装载）→ 抽 mono 进 shelf_scratch、
 * 1x1 卷积、应用输出增益门 fxOutGain[4]（静态线性增益；autogain 为逐块平滑，
 * 多声道逐声道路径不重复应用共享平滑状态——保持与单声道场景一致的确定性），
 * 写回交织缓冲。未选中 → 原样直通。
 * [PATCHED-AuraDSP P-047] 只读本块快照的活动 bank（块首取一次）。 */
static inline float* arbmag_pool_get_scratch(auradsp_handle h) {
    return h && h->shelf_scratch ? h->shelf_scratch : nullptr;
}
void arbmag_pool_process_strided(auradsp_handle h, float* io, int frames,
                                 int nch, int ch_idx) {
    if (!h || !io || frames <= 0 || nch <= 0 || ch_idx < 0 || ch_idx >= nch)
        return;
    if (!(h->p.arbmag_channels.load(std::memory_order_relaxed) & (1u << ch_idx)))
        return;
    if (!h->p.arbmag_enable.load(std::memory_order_relaxed) ||
        !h->p.arbmag_ready.load(std::memory_order_relaxed))
        return;
    const auradsp_handle_s::PoolBank& bk = h->arbmag_pool.bank[h->arbmag_pool_bank];
    if (!bk.loaded) return;
    auto* conv = bk.conv[ch_idx];
    if (!conv) return;
    float* scratch = arbmag_pool_get_scratch(h);
    if (!scratch) return;
    float* in = io + ch_idx;
    for (int i = 0; i < frames; ++i) scratch[i] = in[(size_t)i * nch];

    FFTConvolver1x1Process(conv, scratch, scratch, (unsigned)frames);

    const float g = h->jdsp.fxOutGain[4]; /* 线性输出增益门（apply_fx_gains 下推） */
    if (g == 1.0f) {
        for (int i = 0; i < frames; ++i) in[(size_t)i * nch] = scratch[i];
    } else {
        for (int i = 0; i < frames; ++i) in[(size_t)i * nch] = scratch[i] * g;
    }
}


/* [Phase B 多声道电平] MC 版 stage 峰值采样：按 stride ch 逐声道扫描，
 * 同写 stage_peak_ch[stage][0..ch-1] 与 stage_peak_l/r（取 ch0/ch1）。
 *
 * l/r 列同步写是为了修复 MC 模式下 stage_levels_* 遥测 stale：MC 链不走
 * process_stereo_chain，旧实现里这些槽位停留在上次 stereo 块的值。
 * stereo 路径不调本函数（继续走 sample_stage_peak，逐位不变）。
 * [ch..7] 置 0：emit_viz 对 0 峰值转 -120，诚实表达「该声道不过此效果」。
 * 定义置于 MC 链之前：调用点在定义前，static inline 亦须先声明后使用。 */
static inline void sample_stage_peak_mc(auradsp_handle h, int stage_idx,
                                        const float* interleaved, int frames, int ch) {
    /* ENG-16: keep the caller's row stride; only the sampled column
     * count clamps. Clamping ch itself read interleaved rows at the
     * wrong stride whenever ch > AURADSP_CH_MAX. */
    if (ch <= 0 || frames <= 0) return;
    const int cols = ch > AURADSP_CH_MAX ? AURADSP_CH_MAX : ch;
    float pk[AURADSP_CH_MAX] = {};
    for (int i = 0; i < frames; ++i) {
        const float* row = interleaved + (size_t)i * ch;
        for (int c = 0; c < cols; ++c) {
            const float a = fabsf(row[c]);
            if (a > pk[c]) pk[c] = a;
        }
    }
    for (int c = 0; c < cols; ++c) h->stage_peak_ch[stage_idx][c] = pk[c];
    for (int c = cols; c < AURADSP_CH_MAX; ++c) h->stage_peak_ch[stage_idx][c] = 0.0f;
    h->stage_peak_l[stage_idx] = pk[0];
    h->stage_peak_r[stage_idx] = cols > 1 ? pk[1] : pk[0];
}


/* [第四十九轮 S1] MC 链 vendor 索引级（0..11）采样：emit_viz 对
 * i<12 的 L/R 只读 jdsp.stagePeakL/R（vendor 内部采样口），而 MC
 * 模式下 tube/comp/eq/arbmag/reverb/output 走自研 *_process_mc、
 * 不过 vendor，其 jdsp 峰值槽永不更新（陈旧/恒零——D1 离散下这
 * 些效果器「无显示/只显假立体声」的根因）。本 helper 在自研处理
 * 后采样并把 L/R 镜像进 jdsp 槽，与 stage_peak_ch 网格同源同值；
 * 立体声链不走此口（vendor 自采样，逐位不变）。 */
static inline void sample_stage_mc_vendor(auradsp_handle h, int sidx,
                                          const float* interleaved, int frames, int ch) {
    sample_stage_peak_mc(h, sidx, interleaved, frames, ch);
    h->jdsp.stagePeakL[sidx] = h->stage_peak_l[sidx];
    h->jdsp.stagePeakR[sidx] = h->stage_peak_r[sidx];
}


/* [PATCHED-AuraDSP P-035] eq 逐声道池（8×FFTConvolver1x1，IR 与主 mEQ.instance.coeffGen 同源但按设备采样率生成）。
 * 线程契约：alloc/free/reload 全部控制线程；RT 线程只读池指针与 loaded 标志。
 * [PATCHED-AuraDSP P-047] 双槽化（L-01）：见上方 PoolBank 注释。 */
void eq_pool_alloc(auradsp_handle h) {
    if (!h) return;
    for (int b = 0; b < 2; ++b) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            if (!h->eq_pool.bank[b].conv[c]) {
                auto* conv = new (std::nothrow) FFTConvolver1x1();
                if (!conv) return;
                FFTConvolver1x1Init(conv);
                h->eq_pool.bank[b].conv[c] = conv;
            }
        }
    }
}

void eq_pool_free(auradsp_handle h) {
    if (!h) return;
    for (int b = 0; b < 2; ++b) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            if (h->eq_pool.bank[b].conv[c]) {
                FFTConvolver1x1Free(h->eq_pool.bank[b].conv[c]);
                delete h->eq_pool.bank[b].conv[c];
                h->eq_pool.bank[b].conv[c] = nullptr;
            }
        }
        h->eq_pool.bank[b].loaded = 0;
        h->eq_pool.bank[b].retired_at = 0;
    }
    h->eq_pool.active.store(0, std::memory_order_release);
    h->eq_pool.proc_count.store(0, std::memory_order_relaxed);
    h->eq_pool.in_flight.store(0, std::memory_order_relaxed);
    h->eq_pool.ir_rate = 0.0f;
}

void eq_pool_reload(auradsp_handle h) {
    if (!h) return;
    const unsigned block = mc_pool_block_frames(h);
    const float dev_sr = (h->sample_rate > 0.0) ? (float)h->sample_rate : 48000.0f;
    const unsigned irLen = h->jdsp.mEQ.instance.filterLen ? h->jdsp.mEQ.instance.filterLen : 8192;

    float* eqFil = nullptr;
    if (block != 0) {
        double dev_freq[NUMPTS + 2];
        double dev_gain[NUMPTS + 2];
        memcpy(dev_freq, h->jdsp.mEQ.freq, sizeof(dev_freq));
        memcpy(dev_gain, h->jdsp.mEQ.gain, sizeof(dev_gain));
        const double nyq = (double)dev_sr * 0.5;
        for (int i = 1; i <= NUMPTS; ++i) {
            if (dev_freq[i] >= nyq) {
                dev_freq[i] = nyq * (1.0 - 1e-4 * (NUMPTS + 1 - i));
            }
        }
        dev_freq[NUMPTS + 1] = nyq;
        dev_gain[NUMPTS + 1] = dev_gain[NUMPTS];

        ierper pch;
        initIerper(&pch, NUMPTS + 2);
        if (!h->jdsp.mEQ.currentInterpolationMode) {
            pchip(&pch, dev_freq, dev_gain, NUMPTS + 2, 1, 1);
        } else {
            makima(&pch, dev_freq, dev_gain, NUMPTS + 2, 1, 1);
        }
        eqFil = InterpolatingEqMinimumPhase(&h->jdsp.mEQ.instance.coeffGen, dev_sr, (void*)(&pch));
        freeIerper(&pch);
    }

    /* [PATCHED-AuraDSP P-047] 影子槽重建 + 原子发布（原实现在活动卷积器上直接
     * LoadImpulseResponse，与 RT 的 Process 竞争 ⇒ UAF）。守卫不通过则放弃本次
     * 重载：旧 IR 继续生效 —— 绝不原地重建活动槽。 */
    const double deadline = pool_now_ms() + kPoolSlotWaitMs;
    const int shadow = pool_pick_shadow(h->eq_pool.bank, h->eq_pool.active,
                                        h->eq_pool.proc_count, h->eq_pool.in_flight,
                                        deadline);
    if (shadow < 0) return;

    auradsp_handle_s::PoolBank& sb = h->eq_pool.bank[shadow];
    int ok = 0;
    if (eqFil && block != 0) {
        ok = 1;
        for (int c = 0; c < kMxMaxChannels; ++c) {
            auto* conv = sb.conv[c];
            if (!conv) { ok = 0; break; }
            if (!FFTConvolver1x1LoadImpulseResponse(conv, block, eqFil, irLen)) {
                ok = 0;
                break;
            }
        }
    }
    sb.loaded = ok;
    if (ok) h->eq_pool.ir_rate = dev_sr;
    pool_publish(h->eq_pool.bank, h->eq_pool.active,
                 h->eq_pool.proc_count, shadow);
}

void eq_pool_process_strided(auradsp_handle h, float* io, int frames,
                             int nch, int ch_idx) {
    if (!h || !io || frames <= 0 || nch <= 0 || ch_idx < 0 || ch_idx >= nch)
        return;
    if (!(h->p.eq_channels.load(std::memory_order_relaxed) & (1u << ch_idx)))
        return;
    if (!h->p.eq_enable.load(std::memory_order_relaxed))
        return;
    const auradsp_handle_s::PoolBank& bk = h->eq_pool.bank[h->eq_pool_bank];
    if (!bk.loaded) return;
    auto* conv = bk.conv[ch_idx];
    if (!conv) return;
    float* scratch = arbmag_pool_get_scratch(h);
    if (!scratch) return;
    float* in = io + ch_idx;
    for (int i = 0; i < frames; ++i) scratch[i] = in[(size_t)i * nch];

    FFTConvolver1x1Process(conv, scratch, scratch, (unsigned)frames);

    const float g = h->jdsp.fxOutGain[3]; /* 线性输出增益门（eq） */
    if (g == 1.0f) {
        for (int i = 0; i < frames; ++i) in[(size_t)i * nch] = scratch[i];
    } else {
        for (int i = 0; i < frames; ++i) in[(size_t)i * nch] = scratch[i] * g;
    }
}

void eq_process_mc(auradsp_handle h, float* dst, int frames, int ch) {
    if (!h || !dst || frames <= 0 || ch <= 0) return;
    const auradsp_handle_s::PoolBank& bk = h->eq_pool.bank[h->eq_pool_bank];
    if (h->p.eq_enable.load(std::memory_order_relaxed) && bk.loaded) {
        for (int c = 0; c < ch; ++c) {
            eq_pool_process_strided(h, dst, frames, ch, c);
        }
    }
}

static double mc_comp_selected_rms(const float* dst, int frames, int ch,
                                   uint32_t mask) {
    if (!dst || frames <= 0 || ch <= 0 || mask == 0) return 0.0;
    double acc = 0.0;
    int selected = 0;
    for (int c = 0; c < ch; ++c) {
        if (!(mask & (1u << c))) continue;
        selected++;
        for (int i = 0; i < frames; ++i) {
            const double v = dst[i * ch + c];
            if (std::isfinite(v)) acc += v * v; /* [RV22 A-08] NaN 不毒化 AG */
        }
    }
    return selected > 0 ? sqrt(acc / ((double)selected * frames)) : 0.0;
}

/* [PATCHED-AuraDSP P-034] 动态范围压缩器离散多声道处理（支持 8 声道独立与成对模式） */
void comp_process_mc(auradsp_handle h, float* dst, int frames, int ch) {
    if (!h || !dst || frames <= 0 || ch <= 0) return;
    CompressorProcessBlockStart(&h->jdsp);
    if (h->p.comp_enable.load(std::memory_order_relaxed)) {
        const int mode = h->p.comp_mode.load(std::memory_order_relaxed);
        const uint32_t mask = (uint32_t)h->p.comp_channels.load(std::memory_order_relaxed);
        float* scratch = h->shelf_scratch;
        /* [RV22 A-08] autogain 关时不全扫 rin。 */
        const double rin = (h->jdsp.fxAutoGain[1] && mask != 0)
                               ? mc_comp_selected_rms(dst, frames, ch, mask)
                               : 0.0;
        if (mode == 0) {
            for (int c = 0; c < ch; ++c) {
                if (mask & (1u << c)) {
                    for (int i = 0; i < frames; ++i) scratch[i] = dst[i * ch + c];
                    CompressorProcessChannel(&h->jdsp, AURA_COMP_DEVICE_RATE_IDX, c, scratch, scratch, (size_t)frames, 1);
                    for (int i = 0; i < frames; ++i) dst[i * ch + c] = scratch[i];
                }
            }
        } else {
            auto processMono = [&](int c) {
                for (int i = 0; i < frames; ++i) scratch[i] = dst[i * ch + c];
                CompressorProcessChannel(&h->jdsp, AURA_COMP_DEVICE_RATE_IDX, c, scratch, scratch, (size_t)frames, 1);
                for (int i = 0; i < frames; ++i) dst[i * ch + c] = scratch[i];
            };
            for (int p = 0; p < 4; ++p) {
                const int p0 = kChPairFirst[p];
                if (p0 >= ch) break;
                const uint32_t bit0 = 1u << p0;
                const uint32_t bit1 = (p0 + 1 < ch) ? (1u << (p0 + 1)) : 0u;
                const bool first = (mask & bit0) != 0;
                const bool second = bit1 && (mask & bit1) != 0;
                if (first && second) {
                    float* right = scratch + frames;
                    for (int i = 0; i < frames; ++i) {
                        scratch[i] = dst[i * ch + p0];
                        right[i] = dst[i * ch + p0 + 1];
                    }
                    CompressorProcessChannelPair(&h->jdsp, AURA_COMP_DEVICE_RATE_IDX, p0, p0 + 1,
                                                 scratch, right, scratch, right,
                                                 (size_t)frames, 1);
                    for (int i = 0; i < frames; ++i) {
                        dst[i * ch + p0] = scratch[i];
                        dst[i * ch + p0 + 1] = right[i];
                    }
                } else if (first) {
                    processMono(p0);
                } else if (second) {
                    processMono(p0 + 1);
                }
            }
        }

        /* 立体声路径的 stage_apply_fx_gain 在 MC 没有等价调用点；
         * 这里按选中声道的块 RMS 复刻同一自动增益状态机。 */
        float g = h->jdsp.fxOutGain[1];
        if (h->jdsp.fxAutoGain[1] && mask != 0) {
            /* [RV22 A-08] 存量毒化自愈：非有限状态清零重学。 */
            if (!std::isfinite(h->jdsp.fxAGIn[1])) h->jdsp.fxAGIn[1] = 0.0f;
            if (!std::isfinite(h->jdsp.fxAGOut[1])) h->jdsp.fxAGOut[1] = 0.0f;
            if (!std::isfinite(h->jdsp.fxAGComp[1])) h->jdsp.fxAGComp[1] = 1.0f;
            const double rout = mc_comp_selected_rms(dst, frames, ch, mask);
            h->jdsp.fxAGIn[1] =
                (float)(h->jdsp.fxAGIn[1] + (rin - h->jdsp.fxAGIn[1]) * 0.05);
            h->jdsp.fxAGOut[1] =
                (float)(h->jdsp.fxAGOut[1] + (rout - h->jdsp.fxAGOut[1]) * 0.05);
            double desired = 1.0;
            if (h->jdsp.fxAGIn[1] > 1e-6 && h->jdsp.fxAGOut[1] > 1e-6)
                desired = (double)h->jdsp.fxAGIn[1] / h->jdsp.fxAGOut[1];
            if (desired < 0.25) desired = 0.25;
            if (desired > 4.0) desired = 4.0;
            h->jdsp.fxAGComp[1] =
                (float)(h->jdsp.fxAGComp[1] + (desired - h->jdsp.fxAGComp[1]) * 0.1);
            g *= h->jdsp.fxAGComp[1];
        }
        if (g != 1.0f) {
            for (int c = 0; c < ch; ++c) {
                if (!(mask & (1u << c))) continue;
                for (int i = 0; i < frames; ++i) dst[i * ch + c] *= g;
            }
        }
    }
    CompressorProcessBlockEnd(&h->jdsp);
    /* R-H02 计量口径：gr.comp = 本块**所选声道的最大 GR**（vendor
     * jdsp.comp_gr 是块内最大值累加器，逐声道/逐对处理后取 max、
     * 块首清零），与 FL/FR 无关；UI 输入球是 FL/FR 电平，两者口径
     * 已在 comp 卡脚注文案中明示。契约：smoke_mc_comp_gr.py。 */
        const bool compOn = h->p.comp_enable.load(std::memory_order_relaxed);
        h->gr_comp.store(compOn ? h->jdsp.comp_gr : 0.0f,
                         std::memory_order_relaxed);
        for (int b = 0; b < 7; ++b) {
            h->gr_comp_band[b].store(compOn ? h->jdsp.comp_gr_band[b] : 0.0f,
                                     std::memory_order_relaxed);
        }
}



/* 仅 create / 需要整体重建时使用 */
void apply_params_locked(auradsp_handle h) {
    apply_bass(h);
    apply_reverb(h);
    apply_stereo(h);
    apply_eq(h);
    apply_post(h);
    apply_liveprog(h);
    apply_convolver(h);
    apply_tube(h);
    apply_crossfeed(h);
    apply_comp(h);
    apply_arbmag(h);
    apply_fx_gains(h);
}


/* Liveprog 代码加载成功后刷新滑块指针并写回宿主存储值。
 * 注意：NSEEL_VM_regvar 对同名变量幂等返回同一指针（P-001 已在编译前注册）。
 * B1：eel 为活动快照指针——编译成功后已被 LiveProgCompileAndSwap 换到
 * 新槽，此处自然取到新 VM 的 slider 寄存器。 */
void lp_refresh_sliders(auradsp_handle h) {
    /* PLT-01/P-085: acquire-load the published snapshot pointer. */
    LiveProg* eel =
        (LiveProg*)aura_ptr_load_acquire((void**)&h->jdsp.eel);
    if (!eel || !eel->vm) return;
    for (int i = 0; i < 64; ++i) {
        char nm[16];
        snprintf(nm, sizeof(nm), "slider%d", i + 1);
        /* ENG-09: publish the register pointer atomically and bump
         * the generation; the RT thread writes the host value into
         * the (possibly new) VM at the next block start. The control
         * thread never dereferences VM registers — after a slot swap
         * the active VM may already be executing on the RT thread. */
        h->lp_slider_ptr[i].store(NSEEL_VM_regvar(eel->vm, nm),
                                  std::memory_order_release);
        h->lp_param_gen[i].fetch_add(1, std::memory_order_release);
    }
    /* [审查 M11 2026-11-24] 此处不再由控制线程直接 execute @slider：
     * 换槽后活动 VM 可能正被 RT 块使用，并发执行同一 VM 会撕裂
     * @slider 结果。立体声处理路径每块开头在 RT 线程先同步滑块
     * 寄存器（lp_sync_sliders_rt）、再执行 slider 段
     * （liveprogWrapper 块首），新值下一块即生效；加载期影子槽上
     * 的一次执行在编译路径内已完成。 */
}

/* ENG-09: RT-thread slider sync. Writes only registers whose
 * generation advanced since the last block; steady state is 64
 * relaxed-ish atomic loads and no writes. */
void lp_sync_sliders_rt(auradsp_handle h) {
    for (int i = 0; i < 64; ++i) {
        const uint64_t gen =
            h->lp_param_gen[i].load(std::memory_order_acquire);
        if (gen == h->lp_applied_gen[i]) continue;
        float* reg = h->lp_slider_ptr[i].load(std::memory_order_acquire);
        if (reg)
            *reg = h->p.lp_param[i].load(std::memory_order_relaxed);
        h->lp_applied_gen[i] = gen;
    }
}


/* ---------------------------------------------------------------------------
 * 多声道矩阵混音（ADR-003 Phase A）
 *
 * Phase A 不逐声道实例化 DSP，而是在引擎外层做 M→2 下混 / 2→M 上混：
 *   下混：L = FL + k·C + k·SL[+k·BL]，R = FR + k·C + k·SR[+k·BR]
 *   LFE **直通**，完全不进 DSP（保护低频主干与超低音相位）
 *   上混：FL/FR 写处理后的 L/R；C/环绕一律由立体声对合成
 *         C=(L+R)*k、SL=L*k、SR=R*k、BL=(L-R)*0.5、BR=(R-L)*0.5
 *         全部上混输出再乘固定能量归一 1/sqrt(2.5)（RV27 ENG-08）
 *         （RV22-ENG-04：源保留分支已删，理由见 mx_upmix 头注）
 *
 * 已知局限（ADR-003 已载明）：Phase A 下"立体声增强/Crossfeed"对 C/SL/SR
 * 的作用是间接的（经并入矩阵），UI 效果说明中如实标注。
 * 声道序遵循 WAVEFORMATEX 的标准顺序：FL FR C LFE SL SR [BL BR]。
 * ------------------------------------------------------------------------- */

/* 各声道的标准 -3dB 下混/上混系数 (1 / sqrt(2) ≈ 0.70710678) */
constexpr float kMxSqrtHalf = 0.70710678f;

/* [RV27 ENG-08] 上混固定能量归一：2→M 合成矩阵的列范数为 sqrt(2.5)，
 * 全部上混输出统一乘 1/sqrt(2.5) ≈ 0.63245553，使单声道/立体声内容的
 * 总输出功率与下混立体声对一致（此前 L=R 时 C=1.414×、总功率 2.5×）。
 * 固定系数不随布局变化；LFE 直通不缩放。 */
constexpr float kMxEnergyNorm = 0.63245553f;
/* 上混中置/侧环绕系数 = k × 归一（0.4472136），限幅器上混感知检波与硬钳共用。 */
constexpr float kMxCenterCoeff = kMxSqrtHalf * kMxEnergyNorm;

/* [channels.upmix_fill] 源活动门控的活动阈值（约 -80 dBFS）。严格判零
 * 会被 int16 链路的量化抖动击穿：Windows 混音器向 int16 端点（如 VAIO
 * 渲染端点）输出时带 ±1~2 LSB 的 dither（≈3~6e-5），「无声」声道不再
 * 是严格 0、被误判为有源，门控随之退化成无条件铺满（2026-11-16
 * 第三十九轮定罪；APO/VB 为 float 链路、静音严格为 0，故不受影响）。
 * 1e-4 高于 int16 抖动上限、远低于任何可闻信号；阈值只决定回填开/关，
 * 不影响声道本音的下混折入。 */
constexpr float kMxActivityEps = 1.0e-4f;

/* mx_upmix 源活动门控的只读预测：本块上混时中置是否会被回填。
 *
 * 判定必须与 mx_upmix 的实际门控逐项一致（无门控 → 恒回填；门控 → 本块
 * 有活动，或上一块留下的保持窗扣掉本块帧数后仍 > 0）。mx_upmix 在立体声
 * 链**之后**才推进保持窗，而限幅器在链尾、要先知道答案，所以这里不改任何
 * 状态，只做同口径推演。供矩阵路径的限幅器做上混感知检波。 */
bool mx_center_will_refill(auradsp_handle h, const float* keep, int frames, int ch) {
    if (!h || !keep || frames <= 0 || ch <= 2) return false;
    const SpeakerLayout ly = layout_for(ch);
    if (ly.c < 0 || ly.c >= kMxMaxChannels) return false;
    if (h->p.upmix_fill.load(std::memory_order_relaxed) != 0) return true;
    for (int i = 0; i < frames; ++i) {
        if (fabsf(keep[(size_t)i * ch + ly.c]) > kMxActivityEps) return true;
    }
    return h->upmix_hold[ly.c] - frames > 0;
}


/* M→2 下混 + 旁路声道留存。返回 false 表示 scratch 不可用（应直通）。
 * 彻底修复原实现中左右环绕串扰混入 L/R 的严重 Bug。 */
bool mx_downmix(auradsp_handle h, const float* in, float* stereo,
                              int frames, int ch) {
    float* keep = h->mx_scratch;                 /* frames*ch，用于存 LFE 等直通声道 */
    if (!keep || !stereo || !in) return false;

    const SpeakerLayout ly = layout_for(ch);

    for (int i = 0; i < frames; ++i) {
        const float* sp = in + (size_t)i * ch;
        float* kp = keep + (size_t)i * ch;

        // 全量完整留存源输入至 keep
        for (int k = 0; k < ch; ++k) {
            kp[k] = sp[k];
        }

        if (ch == 2) {
            stereo[i * 2]     = sp[0];
            stereo[i * 2 + 1] = sp[1];
            continue;
        }

        float l = sp[ly.fl];
        float r = sp[ly.fr];
        if (ly.c >= 0) {
            const float c = sp[ly.c] * kMxSqrtHalf;
            l += c;
            r += c;
        }
        if (ly.sl >= 0) l += sp[ly.sl] * kMxSqrtHalf;
        if (ly.sr >= 0) r += sp[ly.sr] * kMxSqrtHalf;
        if (ly.bl >= 0) l += sp[ly.bl] * kMxSqrtHalf;
        if (ly.br >= 0) r += sp[ly.br] * kMxSqrtHalf;
        if (ly.bc >= 0) { /* [RV22 B-10] 6.1 BC 折入，与 channel_map 同口径 */
            const float bc = sp[ly.bc] * kMxSqrtHalf;
            l += bc;
            r += bc;
        }

        stereo[i * 2]     = l;
        stereo[i * 2 + 1] = r;
    }
    return true;
}


/* [L-9 2026-12-22 / BUG-S02 Phase 0] 真多声道源判定：FL/FR 之外任一
 * 声道本块有活动（约 -80 dBFS）即视为真多声道，矩阵路径不再 fold/unfold，
 * 改走离散链，避免环绕减半、SL≡BL、纯环绕串入前置。 */
bool mx_has_true_multichannel(const float* in, int frames, int ch) {
    if (!in || frames <= 0 || ch <= 2) return false;
    constexpr float kSourceActivityEps = 1.0e-4f;
    for (int i = 0; i < frames; ++i) {
        const float* p = in + (size_t)i * ch;
        for (int c = 2; c < ch; ++c) {
            if (fabsf(p[c]) > kSourceActivityEps) return true;
        }
    }
    return false;
}


/* 2→M 上混：前置写处理后 L/R，中置取和，LFE 原样还原。
 * [L-9 2026-12-22 / BUG-S02 系数 Phase]
 * - 立体声上混：SL/SR 取 0.7071×；7.1 后环绕取侧向差信号
 *   BL=(L-R)*0.5、BR=(R-L)*0.5，避免两对环绕完全相同（不做延迟/自适应
 *   去相关，属 Phase 1）；C=(L+R)*0.7071 保持居中。
 * [RV27 ENG-08] 全部上混输出（FL/FR/C/SL/SR/BL/BR/BC）统一乘
 *   kMxEnergyNorm=1/sqrt(2.5)，把 L=R 单声道内容的总功率从 2.5×
 *   归一到 1×；LFE 直通不缩放。
 * [RV22-ENG-04 2026-12-22] 删除「有源 C/SL/SR/BL/BR 保留源信号」分支：
 * 生产唯一调用点（auradsp_engine.cpp 矩阵路径）在本函数之前已用同一
 * mx_scratch、同一 1e-4 阈值做 mx_has_true_multichannel 粘滞判定——
 * C/环绕任一活动（下标恒 >=2）必先翻转走离散链，源保留在生产恒不可达；
 * 且其语义双计（纯 SL：下混已把 k×SL 折入 FL，上混再原量写回 SL，
 * 总功率 1.5×），路由一旦放宽即变活。删除后 C/环绕恒由立体声对合成，
 * 生产行为逐字节不变。LFE 直通保留：LFE 不折入下混、无双计，阈值下
 * 的 LFE 仍经此原样还原。 */
void mx_upmix(auradsp_handle h, float* out, const float* stereo,
                            int frames, int ch) {
    const float* keep = h->mx_scratch;
    if (!keep || !out || !stereo) return;

    const SpeakerLayout ly = layout_for(ch);

    /* [channels.upmix_fill] 0 = 源活动门控：只有「对应下混输入声道本块
     * 活动量越过 kMxActivityEps」（或仍在 ~250ms 保持窗内）才回填；无源
     * 声道写 0，避免把立体声源铺成 C/SL/SR/BL/BR 幻象环绕。1 = 历史行为
     * （无条件铺满）。活动判定不用严格 0：int16 链路的量化抖动会让无声
     * 道恒带 ±1~2 LSB 噪声、严格判零等于恒有源（见 kMxActivityEps 注释，
     * 第三十九轮定罪）。LFE 直通、FL/FR 恒写。只访问 RT 独占的
     * h->upmix_hold，无锁无分配。 */
    const bool gated =
        h->p.upmix_fill.load(std::memory_order_relaxed) == 0 && ch > 2;
    bool fill[kMxMaxChannels] = {};
    uint32_t active = 0;
    for (int i = 0; i < frames; ++i) {
        const float* sp = keep + (size_t)i * ch;
        for (int c = 0; c < ch && c < kMxMaxChannels; ++c) {
            if (fabsf(sp[c]) > kMxActivityEps) active |= (1u << c);
        }
    }
    if (gated) {
        int hold_frames = (int)(h->sample_rate * 0.25f);
        if (hold_frames < 1) hold_frames = 1;
        for (int c = 0; c < ch && c < kMxMaxChannels; ++c) {
            if (active & (1u << c)) {
                h->upmix_hold[c] = hold_frames;
            } else {
                const int next = h->upmix_hold[c] - frames;
                h->upmix_hold[c] = next > 0 ? next : 0;
            }
            fill[c] = h->upmix_hold[c] > 0;
        }
    }

    for (int i = 0; i < frames; ++i) {
        const float* sp = keep + (size_t)i * ch;
        float* dp = out + (size_t)i * ch;
        const float l = stereo[i * 2];
        const float r = stereo[i * 2 + 1];

        if (ch == 2) {
            dp[0] = l;
            dp[1] = r;
            continue;
        }

        dp[ly.fl] = l * kMxEnergyNorm;
        dp[ly.fr] = r * kMxEnergyNorm;
        if (ly.c >= 0) {
            const bool emit = !gated || fill[ly.c];
            dp[ly.c] = emit ? (l + r) * kMxCenterCoeff : 0.0f;
        }
        if (ly.lfe >= 0) {
            dp[ly.lfe] = std::isfinite(sp[ly.lfe]) ? sp[ly.lfe] : 0.0f;
        }
        const float side = (l - r) * 0.5f;
        if (ly.sl >= 0) {
            const bool emit = !gated || fill[ly.sl];
            dp[ly.sl] = emit ? l * kMxCenterCoeff : 0.0f;
        }
        if (ly.sr >= 0) {
            const bool emit = !gated || fill[ly.sr];
            dp[ly.sr] = emit ? r * kMxCenterCoeff : 0.0f;
        }
        if (ly.bl >= 0) {
            const bool emit = !gated || fill[ly.bl];
            dp[ly.bl] = emit ? side * kMxEnergyNorm : 0.0f;
        }
        if (ly.br >= 0) {
            const bool emit = !gated || fill[ly.br];
            dp[ly.br] = emit ? -side * kMxEnergyNorm : 0.0f;
        }
        if (ly.bc >= 0) { /* [RV22 B-10] BC 必写出，不留宿主缓冲残留；
                           * fill=0 时按源活动门控，与 C/环绕同口径。 */
            const bool emit = !gated || fill[ly.bc];
            dp[ly.bc] = emit ? (l + r) * 0.5f * kMxCenterCoeff : 0.0f;
        }
    }
}


/* 多声道电子管模拟 (Category A: 按 tube_channels 独立 waveshaper) */
void tube_process_mc(auradsp_handle h, float* io, int frames, int ch) {
    if (!h || ch <= 0 || frames <= 0) return;
    if (!h->p.tube_enable.load(std::memory_order_relaxed)) return;
    const uint32_t mask = (uint32_t)h->p.tube_channels.load(std::memory_order_relaxed);
    /* ENG-16: clamp before shifting; (1u << ch) is UB for ch >= 32.
     * Channels past the mask width have no mask bit and stay untouched
     * (row stride remains the caller's ch). */
    const int mask_ch = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    if ((mask & ((1u << mask_ch) - 1u)) == 0) return;

    const float gain_db = h->p.tube_gain.load(std::memory_order_relaxed);
    const float pregain = powf(10.0f, gain_db * 0.05f);
    const float postgain = 1.0f / (pregain > 1e-4f ? pregain : 1.0f);
    const float mix = h->p.tube_mix.load(std::memory_order_relaxed);
    const float comp_db = h->p.tube_compensation.load(std::memory_order_relaxed);
    const float comp = powf(10.0f, comp_db * 0.05f);
    const int style = (int)h->p.tube_style.load(std::memory_order_relaxed);
    const bool os = h->p.tube_oversample.load(std::memory_order_relaxed) != 0;

    const int max_c = ch > kMxMaxChannels ? kMxMaxChannels : ch;
    for (int c = 0; c < max_c; ++c) {
        if (!(mask & (1u << c))) continue;
        for (int i = 0; i < frames; ++i) {
            const float x = io[i * ch + c];
            /* [A-12] 干声与过采样湿声对齐：半带 FIR 群延迟 21 样本。
             * 只在 os 路径且 mix<1 时启用；mix=1 时干声不参与，避免无谓延迟。 */
            float dry = x;
            if (os && mix > 0.0f && mix < 1.0f) {
                const int pos = h->tube_dry_pos[c] & 31;
                const int rd = (pos + 32 - auradsp::HalfbandOversampler2x::kLatencySamples) & 31;
                dry = h->tube_dry[c][rd];
                h->tube_dry[c][pos] = x;
                h->tube_dry_pos[c] = (pos + 1) & 31;
            }
            float drive = x * pregain;
            float sat;
            if (os) {
                sat = h->tube_os[c].process_sample(drive, [style](float d) {
                    if (style == 0) {
                        return d > 0.0f ? tanhf(d) : (d / (1.0f - d * 0.5f));
                    } else if (style == 1) {
                        return tanhf(d * 1.2f) * 0.833f;
                    } else {
                        float s = d - (d * d * d) / 3.0f;
                        if (s > 1.0f) return 1.0f;
                        if (s < -1.0f) return -1.0f;
                        return s;
                    }
                });
            } else {
                if (style == 0) {
                    sat = drive > 0.0f ? tanhf(drive) : (drive / (1.0f - drive * 0.5f));
                } else if (style == 1) {
                    sat = tanhf(drive * 1.2f) * 0.833f;
                } else {
                    sat = drive - (drive * drive * drive) / 3.0f;
                    if (sat > 1.0f) sat = 1.0f;
                    else if (sat < -1.0f) sat = -1.0f;
                }
            }
            float wet = sat * postgain * comp;
            io[i * ch + c] = dry * (1.0f - mix) + wet * mix;
        }
    }
}


/* Modern Lookahead Limiter (P2.3 / P2.4)
 * - 1.5ms 前瞻环形延迟队列
 * - 4x ISP (Inter-Sample Peak) 三次埃尔米特插值真峰检测
 * - 前瞻增益窗口最小检波与平滑起音/单极点释放跟踪
 * - 声道独立 / 立体声增益联动支持 (limiter.link)
 * - GR (Gain Reduction) 实时分贝计量写入原子变量
 * - 绝对安全硬防护 (NaN/Inf 拦截与 10.0f 钳位)
 */
void limiter_process_mc(auradsp_handle h, float* io, int frames, int ch,
                        bool upmix_follows) {
    if (!h || ch <= 0 || frames <= 0) return;
    if (!h->p.limiter_enable.load(std::memory_order_relaxed)) {
        /* RV18-ENG-10：disable 期间 la_active 必须落回 false，否则
         * disable→enable 不走上升沿清理、旧延迟线样本被重放。 */
        h->mc_limiter_la_active = false;
        return;
    }

    const uint32_t mask = (uint32_t)h->p.limiter_channels.load(std::memory_order_relaxed);
    const int max_c = ch > kMxMaxChannels ? kMxMaxChannels : ch;

    const float thresh_db = h->p.limiter_threshold.load(std::memory_order_relaxed);
    const float threshold = std::pow(10.0f, (std::min)(0.0f, (std::max)(-24.0f, thresh_db)) / 20.0f);

    const float rel_ms = (std::min)(500.0f, (std::max)(10.0f, h->p.limiter_release_ms.load(std::memory_order_relaxed)));
    const float relCoef = (float)std::exp(-1.0 / ((double)rel_ms * 0.001 * (double)h->sample_rate));
    const float attCoef = (float)(1.0 - std::exp(-1.0 / (0.00035 * (double)h->sample_rate)));

    const int la_len = (h->mc_limiter_la_len > 0) ? (std::min)(h->mc_limiter_la_len, (int)auradsp_handle_s::kLimLookaheadMax) : 72;
    const bool link_mode = (h->p.limiter_link.load(std::memory_order_relaxed) != 0);

    float min_block_gain = 1.0f;

    const bool use_la = (h->p.limiter_lookahead.load(std::memory_order_relaxed) != 0);

    /* T1（2026-12-17，owner 裁定 A）：前瞻模式上升沿清延迟线/增益队列。
     * 此前 关→开 会把上次会话写进 la_buf 的旧样本原样重放，旧 dq 增益还会
     * 瞬时过压；清零后首次开启的前 la_len-1 帧为如实静音（1.5ms）。 */
    if (use_la && !h->mc_limiter_la_active) {
        for (int c = 0; c < kMxMaxChannels; ++c) {
            for (int k = 0; k < auradsp_handle_s::kLimLookaheadMax; ++k) {
                h->mc_limiter_la_buf[c][k] = 0.0f;
                h->mc_limiter_gain_buf[c][k] = 1.0f;
            }
            h->mc_limiter_la_pos[c] = 0;
            h->mc_limiter_dq_head[c] = 0;
            h->mc_limiter_dq_count[c] = 0;
            h->mc_limiter_dq_len[c] = 0;
            /* RV18-ENG-10：包络/真峰历史一并复位，陈旧 env 会让重开
             * 首块增益与延迟线内容不一致。 */
            h->mc_limiter_env[c] = 1.0f;
            h->mc_limiter_la_env[c] = 1.0f;
            h->mc_limiter_prev[c][0] = 0.0f;
            h->mc_limiter_prev[c][1] = 0.0f;
        }
    }
    h->mc_limiter_la_active = use_la;

    /* [ADR-010] 矩阵路径上混感知检波：本对立体声随后被 mx_upmix 上混，中置
     * 按归一后系数 C = 0.4472*(L+R) 回填（RV27 ENG-08；旧 0.7071 系数下
     * L/R 各自压到门限后中置仍可到 1.414× 门限）。把中置真峰（按各路真峰
     * 之和的上界估）一并算进检波：联动模式直接进联动目标；独立增益模式下
     * 中置 = 0.4472*(gL*|L|+gR*|R|)，超门限时两路同乘一个补偿增益。全掩码
     * 下 L/R 压到门限后中置为 0.894× 门限，检波不再额外压；部分掩码未选侧
     * 真直通时中置仍可越限，故仍只在本块确实回填中置时启用
     * （mx_center_will_refill），立体声内容走矩阵不因此多压。 */
    /* [RV22 A-07 / RV27 B-03] 单侧掩码时中置仍含未限幅侧，同样须检波：
     * 任一前置入掩码即启用；中置是 L/R 的联合派生量，补偿增益与联合硬钳
     * 只作用于已选侧（mask 内），未选侧按 R-02 裁定保持真直通、绝不缩放。
     * 因此单侧掩码且未选侧单独超限时，中置仍可能越限——这是 R-02 真直通
     * 的已知边界，不再用缩放未选侧来掩盖。前瞻平滑可能让实际增益滞后于
     * 目标，第二遍后再做一次中置联合硬钳（仅已选侧），保证已选侧贡献下
     * 上混中置样本值不超过门限（RV27-B-04：硬钳按样本值 0.4472*(L+R)
     * 缩放，只保证样本域；检波侧 4x ISP 真峰平滑滞后时，样本间中置真峰
     * 仍可越限，不在此保证内）。 */
    const bool center_follows =
        upmix_follows && max_c == 2 && (mask & 3u) != 0u;

    for (int i = 0; i < frames; ++i) {
        float step_targets[kMxMaxChannels];
        for (int c = 0; c < kMxMaxChannels; ++c) step_targets[c] = 1.0f;
        float step_peaks[kMxMaxChannels] = {};
        float linked_target = 1.0f;

        // 第一遍：选定声道真峰检波 (4x ISP)
        for (int c = 0; c < max_c; ++c) {
            const bool in_mask = (mask & (1u << c)) != 0;
            const bool center_front = center_follows && c < 2;
            if (!in_mask && !center_front) {
                if (c < 2) {
                    // 前置真峰历史保持连续，center_follows 开关切换时不产生陈旧峰
                    h->mc_limiter_prev[c][0] = h->mc_limiter_prev[c][1];
                    h->mc_limiter_prev[c][1] = io[i * ch + c];
                }
                continue;
            }
            float s = io[i * ch + c];
            float s_next = (i + 1 < frames) ? io[(i + 1) * ch + c] : s;
            float p = auradsp::cubic_hermite_true_peak(
                h->mc_limiter_prev[c][0],
                h->mc_limiter_prev[c][1],
                s,
                s_next
            );
            h->mc_limiter_prev[c][0] = h->mc_limiter_prev[c][1];
            h->mc_limiter_prev[c][1] = s;

            float g = (p > threshold && p > 1e-9f) ? (threshold / p) : 1.0f;
            if (in_mask) {
                step_targets[c] = g;
                if (g < linked_target) linked_target = g;
            }
            step_peaks[c] = p;
        }

        float front_gain[2] = {1.0f, 1.0f};
        if (center_follows) {
            for (int c = 0; c < 2; ++c) {
                const bool in_mask = (mask & (1u << c)) != 0;
                front_gain[c] = in_mask
                    ? (link_mode ? linked_target : step_targets[c])
                    : 1.0f;
            }
            const float center_after = kMxCenterCoeff *
                (front_gain[0] * step_peaks[0] + front_gain[1] * step_peaks[1]);
            if (center_after > threshold && center_after > 1e-9f) {
                const float extra = threshold / center_after;
                for (int c = 0; c < 2; ++c) {
                    if (mask & (1u << c)) front_gain[c] *= extra;
                }
                if (link_mode) linked_target *= extra;
            }
        }

        // 第二遍：增益施加 (分支：1.5ms 高精母带前瞻模式 vs 0ms 零延迟实时模式)
        for (int c = 0; c < max_c; ++c) {
            const bool in_mask = (mask & (1u << c)) != 0;
            if (!in_mask && !use_la) {
                // 零延迟模式下未入掩码的声道直接保持原样直通
                continue;
            }

            float g_target;
            if (in_mask) {
                g_target = center_follows
                    ? front_gain[c]
                    : (link_mode ? linked_target : step_targets[c]);
            } else {
                g_target = 1.0f;
            }
            float final_s = 0.0f;
            float current_gain = 1.0f;

            if (use_la) {
                // 直通声道时间对齐：未在 mask 中的声道同样经过延迟环，确保多声道采样严格无相位时差
                int pos = h->mc_limiter_la_pos[c];
                h->mc_limiter_la_buf[c][pos] = io[i * ch + c];
                h->mc_limiter_gain_buf[c][pos] = g_target;

                int read_pos = (pos + 1) % la_len;
                float delayed_s = h->mc_limiter_la_buf[c][read_pos];

                if (!in_mask) {
                    h->mc_limiter_la_pos[c] = read_pos;
                    io[i * ch + c] = delayed_s;
                    continue;
                } else {
                    const int dqCap = (int)auradsp_handle_s::kLimLookaheadMax;
                    int* dq = h->mc_limiter_dq[c];
                    int& dq_head = h->mc_limiter_dq_head[c];
                    int& dq_count = h->mc_limiter_dq_count[c];
                    const float* gb = h->mc_limiter_gain_buf[c];
                    if (h->mc_limiter_dq_len[c] != la_len) {
                        dq_head = 0;
                        dq_count = 0;
                        h->mc_limiter_dq_len[c] = la_len;
                    } else if (dq_count > 0 && dq[dq_head] == pos) {
                        dq_head = (dq_head + 1 >= dqCap) ? 0 : dq_head + 1;
                        --dq_count;
                    }
                    while (dq_count > 0) {
                        const int tail = (dq_head + dq_count - 1) % dqCap;
                        if (gb[dq[tail]] >= g_target) --dq_count; else break;
                    }
                    dq[(dq_head + dq_count) % dqCap] = pos;
                    ++dq_count;

                    float win_min_g = (dq_count > 0) ? gb[dq[dq_head]] : 1.0f;

                    float env_rel = h->mc_limiter_env[c];
                    if (win_min_g < env_rel) {
                        env_rel = win_min_g;
                    } else {
                        env_rel += (1.0f - relCoef) * (win_min_g - env_rel);
                    }
                    h->mc_limiter_env[c] = env_rel;

                    float env_la = h->mc_limiter_la_env[c];
                    if (env_rel < env_la) {
                        env_la += attCoef * (env_rel - env_la);
                    } else {
                        env_la = env_rel;
                    }
                    h->mc_limiter_la_env[c] = env_la;
                    current_gain = env_la;
                    final_s = delayed_s * current_gain;
                }

                h->mc_limiter_la_pos[c] = read_pos;
            } else {
                // 0ms 实时零延迟模式：瞬时检波 + 平滑释放跟踪，输入未超载时 100% 逐样本零相移直通
                float env = h->mc_limiter_env[c];
                if (g_target < env) {
                    env = g_target;
                } else {
                    env += (1.0f - relCoef) * (g_target - env);
                }
                h->mc_limiter_env[c] = env;
                current_gain = env;
                final_s = io[i * ch + c] * current_gain;
            }

            // 门限硬防护（仅入掩码声道；mask 外声道按 R-02 保持直通）
            if (in_mask && std::fabs(final_s) > threshold) {
                final_s = (final_s > 0.0f) ? threshold : -threshold;
            }

            // 安全防护
            if (std::isnan(final_s) || std::isinf(final_s)) {
                final_s = 0.0f;
            } else if (final_s > 10.0f) {
                final_s = 10.0f;
            } else if (final_s < -10.0f) {
                final_s = -10.0f;
            }

            io[i * ch + c] = final_s;

            if (current_gain < min_block_gain) {
                min_block_gain = current_gain;
            }
        }

        // 中置联合硬钳：前瞻平滑/部分掩码下，上混中置 = 0.4472*(L+R)
        // 仍可能越过门限；只缩放已选侧（mask 内），未选侧按 R-02 真直通。
        // 单侧掩码且未选侧单独超限时中置仍可越限，属 R-02 已知边界。
        if (center_follows) {
            float l = io[i * ch + 0];
            float r = io[i * ch + 1];
            const float center = (l + r) * kMxCenterCoeff;
            if (std::fabs(center) > threshold) {
                const float scale = threshold / std::fabs(center);
                if (mask & 1u) io[i * ch + 0] = l * scale;
                if (mask & 2u) io[i * ch + 1] = r * scale;
            }
        }
    }

    // 块末原子写入增益衰减分贝 (GR >= 0 dB)
    float gr_db = 0.0f;
    if (min_block_gain < 0.9999f && min_block_gain > 1e-6f) {
        gr_db = -20.0f * (float)std::log10((double)min_block_gain);
    }
    h->gr_limiter.store(gr_db, std::memory_order_relaxed);
}


void process_stereo_chain(auradsp_handle h, float* src, float* dst,
                          int frames, bool skip_spatial, bool upmix_follows);



/* [审查 M1 2026-11-24] 链尾样本安全卫士：NaN/Inf 归零、±10 钳位。
 * 两条链共用；每链在 Stage 4 插件链前后各调一次，Stage 4 之后那道
 * 保证卫士是链上最后一个写者。 */
static inline void final_sample_guard(float* dst, int total_samples) {
    for (int i = 0; i < total_samples; ++i) {
        float s = dst[i];
        if (std::isnan(s) || std::isinf(s)) {
            dst[i] = 0.0f;
        } else if (s > 10.0f) {
            dst[i] = 10.0f;
        } else if (s < -10.0f) {
            dst[i] = -10.0f;
        }
    }
}

/* 供矩阵模式在 mx_upmix 之后调用：LFE/环绕不经过立体声链末级，
 * 必须在出口再做一次全声道安全卫士（BUG-S03 最小安全加固）。 */
void output_safety_guard(float* dst, int total_samples) {
    final_sample_guard(dst, total_samples);
}


/* 离散 MC 里所有只作用于前置 FL/FR 对的 vendor 级，合成一次调用。
 *
 * [B2-R1] 旧实现分成两段：bass 在 EQ 前一次、尾链在 EQ 后一次，各走一次
 * `JamesDSPProcessMultiplexedStageSet` → 高采样率下 FL/FR 每块过两趟 ASRC
 * （64 抽头 FIR，半长 32 工作样本 ≈ 0.67ms/次），比 C/LFE/SL/SR 多约 1.3ms，
 * 且第二次转换的滤波历史里混着 bass 之前的样本（块率污染）。
 * 现在合成一次转换：bass 随尾链落到 EQ/arbmag 之后（与立体声的低音顺序
 * 不再一致——这是本轮明确接受的取舍，换取声道间不再错拍）。
 * 增删任一级都要同步 kMcVendorTailStages 与 kMcVendorTailIds。 */
/* kAuraStages[] 索引口径：2=bass, 5=convolver, 6=ddc, 7=liveprog,
 * 8=crossfeed, 9=stereo（10=reverb、11=output 属自研 MC / 链尾门控）。 */
static constexpr int kMcVendorTailStages[] = {2, 5, 6, 7, 8, 9};
static constexpr const char* kMcVendorTailIds =
    "bass,convolver,ddc,liveprog,crossfeed,stereo";

static bool mc_vendor_flfr_active(auradsp_handle h) {
    return h->jdsp.bassBoostEnabled || h->jdsp.convolverEnabled ||
           h->jdsp.ddcEnabled || h->jdsp.liveprogEnabled ||
           h->jdsp.crossfeedEnabled || h->jdsp.sterEnhEnabled;
}

/* 合成调用真处理后采样：这些 stage 只作用于 FL/FR（Category B），其余声道
 * 本轮根本没被碰过，按直通采样即可；FL/FR 必须取 StageSet 内部逐 stage 采到
 * 的真峰值（jdsp.stagePeakL/R），否则整组会全部显示同一个"组输出"电平，
 * 看起来像六级一模一样的效果器。 */
static inline void sample_vendor_tail_grid(auradsp_handle h, const float* dst,
                                           int frames, int ch) {
    for (const int stage : kMcVendorTailStages) {
        sample_stage_peak_mc(h, stage, dst, frames, ch);
        if (ch > 0) {
            h->stage_peak_ch[stage][0] = h->jdsp.stagePeakL[stage];
            h->stage_peak_l[stage] = h->jdsp.stagePeakL[stage];
        }
        if (ch > 1) {
            h->stage_peak_ch[stage][1] = h->jdsp.stagePeakR[stage];
            h->stage_peak_r[stage] = h->jdsp.stagePeakR[stage];
        }
    }
}

/* 离散多声道处理链本体 (Phase B: Category A 独立单声道滤波 + Category B 声场保持) */
void process_multichannel_chain(auradsp_handle h, const float* src, float* dst, int frames, int ch) {
    if (!h || !src || !dst || frames <= 0 || ch <= 0) return;
    front_state_reset_rt(h);
    h->stage_ch_active = ch;   /* [Phase B] stage 级 per-channel 数据全声道有效 */

    /* [PATCHED-AuraDSP P-047] 池在途守卫的块级计数 + 活动 bank 快照。
     * 顺序与 legacy comp（B1-c CompressorProcessBlockStart）同式：先递增
     * proc_count / in_flight，再取快照。含义：
     *   proc_count —— 已开始的 MC 块数（换出快照的基准，单调递增）；
     *   in_flight —— 当前在途的 MC 块数（0 = 此刻无 RT 在用池）。
     * 控制侧复用已退役 bank 前须过守卫双条件任一（见 pool_pick_shadow）：
     * in_flight == 0，或 proc_count >= retired_at。 */
    h->eq_pool.proc_count.fetch_add(1, std::memory_order_relaxed);
    h->arbmag_pool.proc_count.fetch_add(1, std::memory_order_relaxed);
    h->eq_pool.in_flight.fetch_add(1, std::memory_order_relaxed);
    h->arbmag_pool.in_flight.fetch_add(1, std::memory_order_relaxed);
    /* 块首只读一次活动 bank：控制线程此后换指针不影响本块后续样本。 */
    h->eq_pool_bank = h->eq_pool.active.load(std::memory_order_acquire);
    h->arbmag_pool_bank = h->arbmag_pool.active.load(std::memory_order_acquire);

    // 1. 全量拷贝至目标工作区，就地推进
    memcpy(dst, src, (size_t)frames * ch * sizeof(float));

    // 2. 前级 Category A 效果器（支持 8 声道独立按掩码处理）
    /* 2026-12-18 链序：filter → deesser → gate（滤波器先去除隆隆声，
     * 齿音消除独立后紧跟滤波器，噪声门最后看已被整形/去齿音的侧链）。 */
    if (h->p.filter_enable.load(std::memory_order_relaxed)) {
        filter_process_mc(h, dst, frames, ch);
    }
    sample_stage_peak_mc(h, 15, dst, frames, ch);   /* Stage 15: Filter output */
    if (h->p.deesser_enable.load(std::memory_order_relaxed)) {
        deesser_process_mc(h, dst, frames, ch);
    }
    sample_stage_peak_mc(h, 21, dst, frames, ch);   /* Stage 21: Deesser output */
    if (h->p.gate_enable.load(std::memory_order_relaxed)) {
        gate_process_mc(h, dst, frames, ch);
    }
    sample_stage_peak_mc(h, 13, dst, frames, ch);   /* Stage 13: Gate stage output */

    /* F-04（2026-12-24 owner 裁定：统一到 stereo 位置）：bassmono / basspsycho
     * 与立体声链同序，排在 gate 之后、Stage 0 插件/shelf/dyneq/tube/comp 之前。
     * 此前 MC 链把它们放在 tube/comp 之后，同一张低音卡的谐波经过的后级与
     * 2ch 链不同；统一后两条链的谐波都经过 shelf/dyneq/tube/comp/eq/arbmag。 */
    /* [PATCHED-AuraDSP P-026 E4] Stage 16: BassMono 采样点跨模式同语义（采在 basspsycho 之前）；
     * WP4 升级为全声道处理（支持标准四对与 merge 模式） */
    if (h->p.bassmono_enable.load(std::memory_order_relaxed)) {
        bassmono_process_mc(h, dst, frames, ch);
    }
    sample_stage_peak_mc(h, 16, dst, frames, ch); /* Stage 16: BassMono 全声道 */

    /* 心理声学低音：与立体声链同序（bassmono 之后、Stage 0 插件之前）。
     * R-G04-2：逐声道 MC 版（全部声道独立合成），不再只抽 FL/FR 过立体声版；
     * 门控与立体声路径同口径（bass_enable）。 */
    if (h->p.bass_enable.load(std::memory_order_relaxed)) {
        basspsycho_process_mc(h, dst, frames, ch);
    }

    auradsp::plugin_chain_process_n(h, 0, dst, (uint32_t)frames, (uint32_t)ch);

    /* 2026-12-18：shelf 就算 gain==0 也恒处理（单位滤波），保持 IIR 状态
     * 与输入同步——避免 gain 0→非 0 时用陈旧状态产生首块瞬态。 */
    if (h->p.shelf_enable.load(std::memory_order_relaxed)) {
        shelf_process_mc(h, dst, frames, ch);
    }
    if (h->p.dyneq_enable.load(std::memory_order_relaxed)) {
        dyneq_process_mc(h, dst, frames, ch);
    }
    sample_stage_peak_mc(h, 14, dst, frames, ch);   /* Stage 14: Dynamic EQ output */
    if (h->p.tube_enable.load(std::memory_order_relaxed)) {
        tube_process_mc(h, dst, frames, ch);
    }
    sample_stage_mc_vendor(h, 0, dst, frames, ch);   /* Stage 0: Tube (S1 补接) */

    auradsp::plugin_chain_process_n(h, 1, dst, (uint32_t)frames, (uint32_t)ch);

    /* [PATCHED-AuraDSP P-034] Step 10: comp_process_mc (全声道逐声道/成对独立压缩) */
    comp_process_mc(h, dst, frames, ch);
    /* [第四十九轮 S1] comp 逐声道采样补接：mode=0 逐声道独立，
     * mode=1 声道对共享检测器，未选声道保持直通。 */
    sample_stage_mc_vendor(h, 1, dst, frames, ch);   /* Stage 1: Comp (S1 补接) */

    // 3. Category B 跨声道/声场效果器与前置 FL/FR vendor 核心（仅作用于前置立体声对，保持环绕声场完整性）
    /* EQ 输入 tap：MC 全声道均值，与输出 viz_write 的同口径合成关系一致。 */
    viz_write_eq_in(h, dst, frames, ch);

    /* [PATCHED-AuraDSP P-035] Step 12: eq_process_mc (全声道逐声道独立 EQ，设备采样率 IR) */
    eq_process_mc(h, dst, frames, ch);
    sample_stage_mc_vendor(h, 3, dst, frames, ch);   /* Stage 3: EQ (S1 补接) */

    // Step 13: arbmag 逐声道池统一全声道处理
    /* [PATCHED-AuraDSP P-047] loaded 改读「本块快照的活动 bank」。 */
    if (h->p.arbmag_enable.load(std::memory_order_relaxed) &&
        h->p.arbmag_ready.load(std::memory_order_relaxed) &&
        h->arbmag_pool.bank[h->arbmag_pool_bank].loaded) {
        for (int c = 0; c < ch; ++c) {
            arbmag_pool_process_strided(h, dst, frames, ch, c);
        }
    }
    sample_stage_mc_vendor(h, 4, dst, frames, ch);   /* Stage 4: Arbmag 输出（S1 改镜像口：网格+L/R 同源） */

    /* Step 14: Category B 全部 FL/FR vendor 核心（含 bass）合成一次调用。
     * 只在这里做一次 ASRC——bass 从 EQ 前移到本组之后（B2-R1 的取舍）。 */
    if (h->shelf_scratch && h->mx_stereo) {
        AuraStageGates g;
        g.tube = 0;
        g.comp = 0;
        g.bass = -1;   /* bass 只看全局 bassBoostEnabled（控制线程不写） */
        g.eq = 0;
        g.arbmag = 0;
        g.limiter = 0;

        if (mc_vendor_flfr_active(h)) {
            for (int i = 0; i < frames; ++i) {
                h->mx_stereo[i * 2]     = dst[i * ch + 0];
                h->mx_stereo[i * 2 + 1] = dst[i * ch + 1];
            }

            JamesDSPProcessMultiplexedStageSet(&h->jdsp, h->mx_stereo,
                                               h->mx_stereo, (size_t)frames,
                                               kMcVendorTailIds, 1,
                                               &g);

            for (int i = 0; i < frames; ++i) {
                dst[i * ch + 0] = h->mx_stereo[i * 2];
                dst[i * ch + 1] = h->mx_stereo[i * 2 + 1];
            }
            sample_vendor_tail_grid(h, dst, frames, ch);
        } else {
            /* 尾链关：这六级全部直通，逐声道网格按直通电平写实，
             * 不再只更新 L/R 而把 8 声道条留在上一块的陈旧值上。 */
            for (const int stage : kMcVendorTailStages) {
                sample_stage_mc_vendor(h, stage, dst, frames, ch);
            }
        }

        /* 15. post_gain_process_mc：全声道输出增益与逐声道 trim（D13 / M-4）
         * [ADR-010] 必须早于本链末尾的 limiter_process_mc——限幅器是最后一道门。 */
        post_gain_process_mc(h, dst, frames, ch);

        auradsp::plugin_chain_process_n(h, 2, dst, (uint32_t)frames, (uint32_t)ch);

        for (int i = 0; i < frames; ++i) {
            h->mx_stereo[i * 2]     = dst[i * ch + 0];
            h->mx_stereo[i * 2 + 1] = dst[i * ch + 1];
        }

        if (h->p.haas_enable.load(std::memory_order_relaxed)) {
            haas_process(h, h->mx_stereo, frames);
        }
        sample_stage_peak_mc(h, 17, h->mx_stereo, frames, 2); /* Stage 17: Haas（仅 FL/FR 对） */
        if (h->p.spatial_enable.load(std::memory_order_relaxed)) {
            spatial_process(h, h->mx_stereo, frames);
        }
        sample_stage_peak_mc(h, 20, h->mx_stereo, frames, 2); /* Stage 20: Spatial（仅 FL/FR 对） */

        for (int i = 0; i < frames; ++i) {
            dst[i * ch + 0] = h->mx_stereo[i * 2];
            dst[i * ch + 1] = h->mx_stereo[i * 2 + 1];
        }
    }

    // 4. 后级 Category A 效果器（支持 8 声道独立按掩码处理）
    if (h->p.exciter_enable.load(std::memory_order_relaxed)) {
        exciter_process_mc(h, dst, frames, ch);
    }
    sample_stage_peak_mc(h, 18, dst, frames, ch);   /* Stage 18: Exciter output */

    /* WP1 混响边界：离散多声道路径使用 MC FDN（全声道，N 进 N 出）。
     * 位置在 exciter 之后、plugin stage 3/loudness 之前——尾音不再经过
     * spatial/exciter；vendor 段已移除 reverb，两套混响不会同时运行。 */
    if (h->p.reverb_preset.load(std::memory_order_relaxed) != -1) {
        mc_reverb_process_mc(h, dst, frames, ch);
    }
    sample_stage_mc_vendor(h, 10, dst, frames, ch);  /* Stage 10: MC Reverb (S1 补接) */

    auradsp::plugin_chain_process_n(h, 3, dst, (uint32_t)frames, (uint32_t)ch);

    if (h->p.loudness_enable.load(std::memory_order_relaxed)) {
        loudness_process_mc(h, dst, frames, ch);
    }
    sample_stage_peak_mc(h, 19, dst, frames, ch);   /* Stage 19: Loudness output */
    /* [ADR-010] 限幅器 = 本链最后一道门：post gain / trim / loudness 全部在其之前，
     * 链内不得再有任何会抬电平的环节排到它后面。 */
    limiter_process_mc(h, dst, frames, ch);
    sample_stage_mc_vendor(h, 11, dst, frames, ch);  /* Stage 11: Output/限幅后 (S1 补接) */

    // 5. 全局多声道输出样本安全卫士：过滤 NaN / Inf 异常浮点并实施 [-10.0, +10.0] 极限钳位
    final_sample_guard(dst, frames * ch);

    auradsp::plugin_chain_process_n(h, 4, dst, (uint32_t)frames, (uint32_t)ch);

    /* [审查 M1 2026-11-24] Stage 4（Post-Limiter）插件链排在卫士之后，
     * 其输出原先直达出口：插件产 NaN/Inf/>10 无人拦截。卫士须为链上
     * 最后一个写者——Stage 4 之后再补一道（前道保留，兼作插件输入
     * 卫生）。矩阵/双耳复用立体声链、离散复用本链，四出口同口径。 */
    final_sample_guard(dst, frames * ch);

    /* [PATCHED-AuraDSP P-047] MC 块结束：释放在途守卫计数。
     * 顺序：先递减 in_flight（表示「此刻无 RT 在用池」），proc_count 保持单调
     * 递增作为换出快照基准。本函数无提前返回，故计数必然配平。 */
    h->eq_pool.in_flight.fetch_sub(1, std::memory_order_relaxed);
    h->arbmag_pool.in_flight.fetch_sub(1, std::memory_order_relaxed);
}


static inline void sample_stage_peak(auradsp_handle h, int stage_idx, const float* interleaved, int frames) {
    float ml = 0.0f, mr = 0.0f;
    for (int i = 0; i < frames; ++i) {
        const float al = fabsf(interleaved[i * 2]);
        const float ar = fabsf(interleaved[i * 2 + 1]);
        if (al > ml) ml = al;
        if (ar > mr) mr = ar;
    }
    h->stage_peak_l[stage_idx] = ml;
    h->stage_peak_r[stage_idx] = mr;
}

/* 立体声处理链本体（RT 线程；src != dst 恒成立）。
 *
 * 抽成独立函数是为了让多声道路径复用同一条链：多声道场景先把 M 声道下混成
 * src，再走这条链得到 dst，最后上混回 M —— 保证"多声道 = 立体声 + 矩阵"
 * 这一不变式，不会出现两套效果逻辑各自漂移。
 * F-14：src 是**就地处理的工作区（in-out）**——前置级（filter/deesser/gate/
 * bassmono/basspsycho/shelf/dyneq/插件 Stage0/1）直接改写它；调用方必须传
 * 可写 scratch（当前三处调用均传 mx_stereo / shelf_scratch）。dst 为输出。
 * 旧签名写 const float* 再 const_cast 写回，自述契约与实现相反。
 */
void process_stereo_chain(auradsp_handle h, float* src, float* dst,
                                 int frames, bool skip_spatial, bool upmix_follows) {
    front_state_reset_rt(h);
    /* ENG-09: publish pending slider values into the VM registers
     * on the RT thread before the vendor chain executes the script. */
    lp_sync_sliders_rt(h);
    /* [Phase B] 立体声链只产生 L/R 两列 stage 数据——把有效列数钉回 2，
     * 阻断矩阵/双耳模式下读到上一次 MC 模式的陈旧 stage_peak_ch。 */
    h->stage_ch_active = 2;
    /* 低音参数：系数重算必须在本线程做。
     * 旧实现在 auradsp_set_param("bass.gain") 里直接调 BassBoostSetParam，
     * 与此处的 processFloatMultiplexd 并发访问同一个 JamesDSPLib —— 与
     * EQ 卷积器同型的数据竞争。且拖动时目标值每秒跳数十次，每次都是阶跃，
     * 连成「叫叫叫」。此处改为每块按 kBassSlewPerBlock 向目标渐变，
     * 变化足够小时才真正下发，兼顾连续性与 vendor 调用频率。*/
    /* 2026-12-18 链序：filter → deesser → gate（owner 裁定）。
     * 滤波器前移到链头：HP 先去隆隆声，避免次声误开噪声门；LP/BP 按需。
     * 齿音消除独立后紧跟滤波器（只处理高频，低频不动）。 */
    if (h->p.filter_enable.load(std::memory_order_relaxed)) {
        filter_process(h, src, frames);
    }
    sample_stage_peak(h, 15, src, frames);   /* Stage 15: Filter output */
    if (h->p.deesser_enable.load(std::memory_order_relaxed)) {
        deesser_process(h, src, frames);
    }
    sample_stage_peak(h, 21, src, frames);   /* Stage 21: Deesser output */
    /* 噪声门：前置整形段最后一道（input 增益之后、bassmono 之前）——
     * 先降噪再单声道化，避免低频打架放大被门控的噪声。 */
    if (h->p.gate_enable.load(std::memory_order_relaxed)) {
        gate_process(h, src, frames);
    }
    sample_stage_peak(h, 13, src, frames);   /* Stage 13: Gate stage output */

    /* BassMono：在一切之前（Stage 0 插件/搁架/vendor 之前）——
     * 单声道化后再做后续处理，否则低频相位差会被后级放大。
     * 随 shelf precedent 就地改 src（调用方传的本就是可写 scratch）。 */
    if (h->p.bassmono_enable.load(std::memory_order_relaxed)) {
        bassmono_process(h, src, frames);
    }
    sample_stage_peak(h, 16, src, frames);   /* Stage 16: BassMono output */

    /* 心理声学低音：跟 bass 卡开关走。dsp_psycho 在 amount/blend=0 时
     * 清零自身状态并直通（重开首 21 样本是 ramp，不是旧音频）；bass.enable
     * 关闭→重开时由 kResetFrontPsycho 再清一次干声环/过采样器。 */
    if (h->p.bass_enable.load(std::memory_order_relaxed)) {
        basspsycho_process(h, src, frames);
    }
    /* Stage 0: Pre-DSP（链头，最前置） */
    auradsp::plugin_chain_process(h, 0, src, (uint32_t)frames);

    /* M5-b：低频搁架在 vendor 链前（就地改 src）。
     * 2026-12-18：gain==0 不再跳过，保持 IIR 状态与输入同步。 */
    if (h->p.shelf_enable.load(std::memory_order_relaxed)) {
        shelf_process(h, src, frames);
    }

    /* 全参数动态EQ：shelf 之后、vendor 之前（pre-vendor 音色修整成组）。 */
    if (h->p.dyneq_enable.load(std::memory_order_relaxed)) {
        dyneq_process(h, src, frames);
    }
    sample_stage_peak(h, 14, src, frames);   /* Stage 14: Dynamic EQ output */

    /* Stage 1: Pre-Vendor（主效果前） */
    auradsp::plugin_chain_process(h, 1, src, (uint32_t)frames);

    /* [EQ tap] EQ 输入 = vendor 链入口。EQ 在库的单体链内部，拆不出后级，
     * 只能取前级；此处已过 pre-DSP / 前置插件 / 低架，尚未进 EQ。 */
    viz_write_eq_in(h, src, frames);
    /* [ADR-010] vendor 链的 stage_output 内置一套 legacy limiter；立体声路径
     * 此前直接走 processFloatMultiplexd（无调用级门控），legacy limiter 与
     * 链尾 limiter_process_mc 形成**双限幅器串联**：
     *   · legacy 门限固定为 vendor 默认 1.0（0dBFS），不跟随 limiter.threshold；
     *   · 现代限幅器只看到 legacy 已压过的信号，GR 计量系统性偏低；
     *   · 同一套 limiter.enable 在立体声与离散多声道下行为不同。
     * 这里改走 StageSet 全链并显式 gates.limiter=0，让 post gain 仍在
     * stage_output 内施加，而限幅只由链尾 limiter_process_mc 做一次。
     * 其余 gates 置 -1 = 沿用全局开关，保持原有音色链不变。 */
    {
        AuraStageGates gates;
        gates.tube = -1;
        gates.comp = -1;
        gates.bass = -1;
        gates.eq = -1;
        gates.arbmag = -1;
        gates.limiter = 0;
        JamesDSPProcessMultiplexedStageSet(
            &h->jdsp, src, dst, (size_t)frames,
            "tube,comp,bass,eq,arbmag,convolver,ddc,reverb,stereo,crossfeed,liveprog,output",
            1, &gates);
    }
    /* P2.4: 提取 Compressor GR 实时计量 */
        const bool compOn2 = h->p.comp_enable.load(std::memory_order_relaxed);
        h->gr_comp.store(compOn2 ? h->jdsp.comp_gr : 0.0f,
                         std::memory_order_relaxed);
        for (int b = 0; b < 7; ++b) {
            h->gr_comp_band[b].store(compOn2 ? h->jdsp.comp_gr_band[b] : 0.0f,
                                     std::memory_order_relaxed);
        }

    /* Stage 2: Post-Vendor（主效果后 / 混响前） */
    auradsp::plugin_chain_process(h, 2, dst, (uint32_t)frames);

    /* Haas 差分环绕（Stage 2 后 / 离散 MC 混响前；
     * 立体声路径的混响已在 vendor 段内完成）。 */
    if (h->p.haas_enable.load(std::memory_order_relaxed)) {
        haas_process(h, dst, frames);
    }
    sample_stage_peak(h, 17, dst, frames);   /* Stage 17: Haas output */

    /* 空间音效 L1（haas 后 / exciter 前：空间族抱团，最后一道音色工序之前）。
     * B1 多声道双耳模式已在上游渲染，skip_spatial 避免二次空间化。 */
    if (!skip_spatial && h->p.spatial_enable.load(std::memory_order_relaxed)) {
        spatial_process(h, dst, frames);
    }
    sample_stage_peak(h, 20, dst, frames);   /* Stage 20: Spatial output */

    /* 激励器（Haas 后 / 离散 MC 混响前：最后一道音色工序，再进房间；
     * 立体声路径的混响已在 vendor 段内完成）。 */
    if (h->p.exciter_enable.load(std::memory_order_relaxed)) {
        exciter_process(h, dst, frames);
    }
    sample_stage_peak(h, 18, dst, frames);   /* Stage 18: Exciter output */

    /* WP1：立体声/矩阵/双耳路径的混响由 vendor Progenitor2 承担
     * （vendor 段内 stage_reverb）。自研 Freeverb 已退役；spatial.fdn
     * 晚期混响也已移除，不再有第二套房间。 */

    /* Stage 3: Post-Reverb（混响后，默认阶段） */
    auradsp::plugin_chain_process(h, 3, dst, (uint32_t)frames);

    /* 响度补偿（Stage 3 后 / 安全钳位前：最后一道音色工序） */
    if (h->p.loudness_enable.load(std::memory_order_relaxed)) {
        loudness_process(h, dst, frames);
    }
    sample_stage_peak(h, 19, dst, frames);   /* Stage 19: Loudness output */

    /* Modern Lookahead Limiter (P2.3 立体声母带限幅)
     * [ADR-010] 限幅器 = 立体声链最后一道门。本链的 post gain / 逐声道 trim
     * 在 vendor stage_output 内施加（早于此处），故限幅器看到的是最终电平。
     * 矩阵路径随后还要上混：upmix_follows 让检波把中置回填算进来，否则
     * 门只管住 L/R、管不住上混后的中置。 */
    limiter_process_mc(h, dst, frames, 2, upmix_follows);

    /* 全局输出样本安全卫士：过滤 NaN / Inf 异常浮点并实施 [-10.0, +10.0] 极限钳位 */
    final_sample_guard(dst, frames * 2);

    /* Stage 4: Post-Limiter（链尾，最终安全输出后） */
    auradsp::plugin_chain_process(h, 4, dst, (uint32_t)frames);

    /* [审查 M1 2026-11-24] 同 MC 链：卫士补到 Stage 4 之后作最后写者。 */
    final_sample_guard(dst, frames * 2);
}
