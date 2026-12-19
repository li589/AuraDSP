/* P2 split: moved verbatim from auradsp_engine.cpp (pure move, no logic change). */
#include "engine_internal.h"
#include "platform/port/fs.h"
#include <cstdint> /* INT32_MAX（S-11 钳位） */
#include "legacy/jdsp/Effects/eel2/dr_wav.h"
#include "legacy/jdsp/Effects/eel2/dr_flac.h"


/* R-E02 故障注入缝：见 engine_internal.h 的声明口径。 */
std::atomic<int> g_conv_alloc_fail_countdown{0};

void* conv_path_alloc(size_t bytes) {
    int n = g_conv_alloc_fail_countdown.load(std::memory_order_relaxed);
    while (n > 0) {
        if (g_conv_alloc_fail_countdown.compare_exchange_weak(
                n, n - 1, std::memory_order_relaxed)) {
            if (n == 1) return nullptr; /* 命中：本次分配模拟失败 */
            break;
        }
    }
    return malloc(bytes);
}

/* ---- IR 文件加载 + 统一文件门卫（M4，规划 §5.2）----
 * 防线：L1 magic 嗅探（不信任扩展名）→ L2 尺寸限额 → L3 本函数在控制线程
 * （调用方不持锁，解码失败不连坐音频）→ L4 解码后健全性（NaN/Inf/声道/长度）。
 * 采样率不匹配 → JamesDSPOfflineResampling 重采样到引擎 fs（44.1↔48 等）。
 * 成功 → Convolver1DLoadImpulseResponse(updateOld=1) 持久化到 vendor 存储。 */
/* 通用 UTF-8 路径文本读入（R-1：Windows 内部转 wide，避免 ANSI 代码页）。
 * 成功返回 malloc 的 NUL 结尾内容，失败置 error 返回 nullptr。
 * 路径打开已收敛到 port/fs.h（平台隔离 M1）。 */
char* read_text_file(auradsp_handle h, const char* path, long max_bytes,
                     auradsp_status* st) {
    *st = AURADSP_OK;
    if (!path || !path[0]) { set_error(h, "convolver.ir.path: invalid path (empty)"); *st = AURADSP_E_PARAM; return nullptr; }
    /* R2（M6 审查遗留）：区分打开失败原因——UTF-8 非法 → E_PARAM（与 M1 前一致），
     * OOM / 文件打不开 → E_IO。 */
    auradsp::platform::FsOpenError fs_err = auradsp::platform::FsOpenError::none;
    FILE* fp = auradsp::platform::fopen_utf8(path, "rb", &fs_err);
    if (!fp) {
        using auradsp::platform::FsOpenError;
        if (fs_err == FsOpenError::invalid_encoding) {
            set_error(h, "convolver.ir.path: invalid encoding");
            *st = AURADSP_E_PARAM;
        } else if (fs_err == FsOpenError::out_of_memory) {
            set_error(h, "convolver.ir.path: out of memory");
            *st = AURADSP_E_IO;
        } else {
            set_error(h, "convolver.ir: io failed (cannot open)");
            *st = AURADSP_E_IO;
        }
        return nullptr;
    }
    /* ENG-14: 64-bit size (Windows long/ftell overflow past 2 GiB);
     * seek failure is an I/O error, distinct from empty/too large. */
    const long long sz = auradsp::platform::file_size_64(fp);
    if (sz < 0) {
        fclose(fp);
        set_error(h, "convolver.ir: io failed (seek failed)");
        *st = AURADSP_E_IO;
        return nullptr;
    }
    if (sz == 0 || sz > (long long)max_bytes) {
        fclose(fp);
        set_error(h, "convolver.ir: parse failed (empty or too large)");
        *st = AURADSP_E_PARAM;
        return nullptr;
    }
    char* buf = (char*)malloc((size_t)sz + 1);
    if (!buf) { fclose(fp); set_error(h, "convolver.ir: out of memory"); *st = AURADSP_E_IO; return nullptr; }
    const size_t got = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);
    if (got != (size_t)sz) {
        free(buf);
        set_error(h, "convolver.ir: io failed (read failed)");
        *st = AURADSP_E_IO;
        return nullptr;
    }
    buf[sz] = 0;
    return buf;
}


/* 离线计算 IR 多声道频谱包络（复用 viz FFT 基建：WDL_real_fft + 32 对数带） */
void compute_ir_spectrum(auradsp_handle h, const float* data, size_t frames, int ch) {
    if (!h || !data || frames == 0 || ch <= 0) return;
    const int safe_ch = ch > 8 ? 8 : ch;
    memset(h->ir_spectrum, 0, sizeof(h->ir_spectrum));

    const int kN = kVizFftDefault;
    const int half = kN / 2;
    const int nmag = half < 2048 ? half : 2048;
    const int32_t* perm = WDL_fft_permute_tab(half);
    const float bin_hz = h->sample_rate / (float)kN;

    float* buf = (float*)malloc(kN * sizeof(float));
    if (!buf) return;

    for (int c = 0; c < safe_ch; ++c) {
        const size_t take = frames < (size_t)kN ? frames : (size_t)kN;
        // IR 特性：t=0 往往是核心直达声/脉冲尖峰，不能用对称 Hann 窗压制。
        // 采用单侧平顶 Tukey 窗：前段直通 (w=1.0)，仅尾部 64 帧施加平滑余弦衰减防截断跳变。
        const size_t fade_len = take > 128 ? 64 : (take > 4 ? take / 4 : 0);
        const size_t fade_start = take - fade_len;
        for (size_t i = 0; i < take; ++i) {
            float w = 1.0f;
            if (i >= fade_start && fade_len > 0) {
                const float frac = (float)(i - fade_start) / (float)fade_len;
                w = 0.5f * (1.0f + cosf(3.14159265358979f * frac));
            }
            buf[i] = data[i * ch + c] * w;
        }
        for (size_t i = take; i < (size_t)kN; ++i) {
            buf[i] = 0.0f;
        }

        WDL_real_fft(buf, kN, 0);

        float mag[2048];
        float max_m = 1e-9f;
        for (int i = 0; i < nmag; ++i) {
            const int pi = perm ? perm[i] : i;
            const float re = buf[pi * 2];
            const float im = buf[pi * 2 + 1];
            const float m = sqrtf(re * re + im * im);
            mag[i] = m;
            if (m > max_m) max_m = m;
        }

        for (int b = 0; b < AURADSP_VIZ_BANDS; ++b) {
            // bin 归属与频谱显示同口径（BandBinRange，第四十二轮
            // S6）；旧截断口径下窄带直接判 0、低带峰位偏高一带。
            int lo = 0, hb = 0;
            if (!BandBinRange(kBandEdges[b], kBandEdges[b + 1], bin_hz,
                              nmag, &lo, &hb)) {
                h->ir_spectrum[c][b] = 0.0f;
                continue;
            }
            float m = 0.0f;
            for (int i = lo; i < hb; ++i) if (mag[i] > m) m = mag[i];
            const float rel = m / max_m;
            float v = 0.0f;
            if (rel > 1e-4f) {
                v = (20.0f * log10f(rel) + 50.0f) * (1.0f / 50.0f);
            }
            h->ir_spectrum[c][b] = v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v);
        }
    }
    free(buf);
}


/* gate_file_bytes 已提升至 engine_internal.h（FileGate 统一口径，见该处）。 */


/* 重建汉宁窗。窗长必须**等于**实际 FFT 长度：取长窗的前 kN 个采样会只拿到
 * 上升沿（0→1），那不是窗函数——直流泄漏与旁瓣会直接把最低频带顶满
 * （实测 band0 从 ~0 变成 0.631）。
 * 只能在控制线程调用，且调用方须保证尚未发生过 emit_viz（见 viz.fftSize 参数）。 */
void rebuild_hann(auradsp_handle h, int n) {
    if (n < 2 || n > kVizFftMax) return;
    const double two_pi = 2.0 * 3.14159265358979;
    for (int i = 0; i < n; ++i) {
        h->hann[i] = (float)(0.5 * (1.0 - cos(two_pi * i / (n - 1))));
    }
}


auradsp_status load_ir_file(auradsp_handle h, const char* path) {
    /* L2：路径与文件尺寸限额 */
    h->ir_load_failed_oom = false;
    if (!path || !path[0]) { set_error(h, "convolver.ir.path: invalid path (empty)"); return AURADSP_E_PARAM; }
    /* 审查修复 R-1：UTF-8 路径经平台端口打开（Windows 内部转 wide）。
     * R2（M6 审查遗留）：UTF-8 非法 → E_PARAM，OOM/打不开 → E_IO。 */
    auradsp::platform::FsOpenError fs_err = auradsp::platform::FsOpenError::none;
    FILE* fp = auradsp::platform::fopen_utf8(path, "rb", &fs_err);
    if (!fp) {
        using auradsp::platform::FsOpenError;
        if (fs_err == FsOpenError::invalid_encoding) {
            set_error(h, "convolver.ir.path: invalid encoding");
            return AURADSP_E_PARAM;
        }
        if (fs_err == FsOpenError::out_of_memory) {
            set_error(h, "convolver.ir.path: out of memory");
            return AURADSP_E_IO;
        }
        set_error(h, "convolver.ir: io failed (cannot open file)");
        return AURADSP_E_IO;
    }
    /* ENG-14: 64-bit size; ftell overflowed negative past 2 GiB on
     * Windows and huge IRs were misreported as "file too small". */
    const long long fsize = auradsp::platform::file_size_64(fp);
    if (fsize < 0) { fclose(fp); set_error(h, "convolver.ir: io failed (seek failed)"); return AURADSP_E_IO; }
    if (fsize <= 44) { fclose(fp); set_error(h, "convolver.ir: file too small"); return AURADSP_E_PARAM; }
    const long long maxFileBytes = gate_file_bytes(h);
    if (fsize > maxFileBytes) {
        fclose(fp);
        set_error(h, "convolver.ir: file too large (exceeds configured gate.maxFileMb)");
        return AURADSP_E_PARAM;
    }
    unsigned char* bytes = (unsigned char*)conv_path_alloc((size_t)fsize);
    if (!bytes) { fclose(fp); h->ir_load_failed_oom = true; set_error(h, "convolver.ir: out of memory"); return AURADSP_E_IO; }
    const size_t got = fread(bytes, 1, (size_t)fsize, fp);
    fclose(fp);
    if (got != (size_t)fsize) { free(bytes); set_error(h, "convolver.ir: io failed (read failed)"); return AURADSP_E_IO; }

    /* L1：magic 嗅探（RIFF..WAVE / fLaC；不信任扩展名） */
    const unsigned char* b = bytes;
    const bool is_wav = fsize > 12 && b[0] == 'R' && b[1] == 'I' && b[2] == 'F' && b[3] == 'F'
                        && b[8] == 'W' && b[9] == 'A' && b[10] == 'V' && b[11] == 'E';
    const bool is_flac = fsize > 4 && b[0] == 'f' && b[1] == 'L' && b[2] == 'a' && b[3] == 'C';
    unsigned int ch = 0, src_rate = 0;
    size_t frames = 0;
    float* data = nullptr;
    if (is_wav) {
        drwav wav;
        if (!drwav_init_memory(&wav, bytes, (size_t)fsize, nullptr)) {
            free(bytes); set_error(h, "convolver.ir: parse failed (WAV header corrupt)"); return AURADSP_E_PARAM;
        }
        ch = wav.channels; src_rate = (unsigned int)wav.sampleRate; frames = (size_t)wav.totalPCMFrameCount;
        /* [PATCHED-AuraDSP P-030] 声道数门卫：vendor 卷积器是**立体声对**
         * 实现，Convolver1DLoadImpulseResponse 只实现 1/2/4 声道分支
         * （convolver1D.c:97/115/133 与 :156/174/192）。3/5/6/7/8 声道时
         * 分配了 IR 缓冲却没有任何分支命中 → conv.process 保持 NULL，
         * 而函数仍返回 1（成功）→ 宿主置 ir_ready=true、UI 显示"就绪"，
         * 实际输出完全没有卷积（静默失效）。
         * 收紧到 {1,2,4}，其余显式报错。 */
        if ((ch != 1 && ch != 2 && ch != 4) || frames == 0) {
            drwav_uninit(&wav); free(bytes);
            if (ch != 1 && ch != 2 && ch != 4) {
                set_error(h, "convolver.ir: unsupported (channel count must be 1/2/4: stereo-pair convolver)");
            } else {
                set_error(h, "convolver.ir: parse failed (invalid WAV channels/frames)");
            }
            return AURADSP_E_PARAM;
        }
        /* 审查修复 R-2：总样本量上限（16M 帧 × 8ch 会要 512MB 分配） */
        if (frames > 16u * 1024 * 1024 || (unsigned long long)frames * ch > 64ull * 1024 * 1024) {
            drwav_uninit(&wav); free(bytes);
            set_error(h, "convolver.ir: file too large (max 16M frames / 64M samples)");
            return AURADSP_E_PARAM;
        }
        data = (float*)conv_path_alloc(frames * ch * sizeof(float));
        if (!data) { drwav_uninit(&wav); free(bytes); h->ir_load_failed_oom = true; set_error(h, "convolver.ir: out of memory"); return AURADSP_E_IO; }
        const drwav_uint64 rd = drwav_read_pcm_frames_f32(&wav, frames, data);
        drwav_uninit(&wav);
        if (rd != frames) { free(data); free(bytes); set_error(h, "convolver.ir: parse failed (WAV truncated)"); return AURADSP_E_PARAM; }
    } else if (is_flac) {
        drflac* flac = drflac_open_memory(bytes, (size_t)fsize, nullptr);
        if (!flac) { free(bytes); set_error(h, "convolver.ir: parse failed (FLAC corrupt)"); return AURADSP_E_PARAM; }
        ch = flac->channels; src_rate = (unsigned int)flac->sampleRate; frames = (size_t)flac->totalPCMFrameCount;
        if ((ch != 1 && ch != 2 && ch != 4) || frames == 0 ||
            frames > 16u * 1024 * 1024 ||
            (unsigned long long)frames * ch > 64ull * 1024 * 1024) {
            drflac_close(flac); free(bytes);
            if (ch != 1 && ch != 2 && ch != 4) {
                set_error(h, "convolver.ir: unsupported (channel count must be 1/2/4: stereo-pair convolver)");
            } else {
                set_error(h, "convolver.ir: parse failed (invalid FLAC channels/frames/length)");
            }
            return AURADSP_E_PARAM;
        }
        data = (float*)conv_path_alloc(frames * ch * sizeof(float));
        if (!data) { drflac_close(flac); free(bytes); h->ir_load_failed_oom = true; set_error(h, "convolver.ir: out of memory"); return AURADSP_E_IO; }
        const drflac_uint64 rd = drflac_read_pcm_frames_f32(flac, frames, data);
        drflac_close(flac);
        if (rd != frames) { free(data); free(bytes); set_error(h, "convolver.ir: parse failed (FLAC truncated)"); return AURADSP_E_PARAM; }
    } else {
        free(bytes);
        set_error(h, "convolver.ir: parse failed (unknown format, need WAV/FLAC)");
        return AURADSP_E_PARAM;
    }
    free(bytes);

    /* 审查 L2：采样率缺失（损坏头）时时长门与重采样都会静默跳过、
     * 按错率装载，直接判参数错误。 */
    if (src_rate == 0) {
        free(data);
        set_error(h, "convolver.ir: parse failed (missing sample rate)");
        return AURADSP_E_PARAM;
    }

    /* L4：健全性扫描（NaN/Inf 会毒化卷积输出） */
    const size_t n = frames * ch;
    float peak = 0.0f;
    for (size_t i = 0; i < n; ++i) {
        const float v = data[i];
        if (isnan(v) || isinf(v)) {
            free(data);
            set_error(h, "convolver.ir: parse failed (NaN/Inf samples in file)");
            return AURADSP_E_PARAM;
        }
        const float a = fabsf(v);
        if (a > peak) peak = a;
    }
    if (peak == 0.0f) {
        free(data);
        set_error(h, "convolver.ir: parse failed (all-silent IR)");
        return AURADSP_E_PARAM;
    }

    /* 时长门卫：来自 config.maxIrDurationSeconds（gate.maxIrSeconds）。
 * 放在重采样**之前**，按文件自身采样率判定用户感知的时长；
 * 同时保留原有的硬顶（16M 帧 / 64M 样本）作为内存的最后防线。 */
const float maxIrSec = h->gate_max_ir_seconds.load(std::memory_order_relaxed);
    /* S-12 修复：`> 0.1f` 在用户显式设 gate.maxIrSeconds=0.1 时门被跳过
     * （硬顶仍兜底，但用户配置静默失效）；改 >= 让显式 0.1 生效。 */
    if (maxIrSec >= 0.1f && src_rate > 0 &&
        (double)frames > (double)maxIrSec * (double)src_rate) {
        free(data);
        set_error(h, "convolver.ir: file too large (exceeds configured gate.maxIrSeconds)");
        return AURADSP_E_PARAM;
    }

    /* 采样率不匹配 → 离线重采样到引擎 fs（诚实回读 src_rate 供 UI 提示） */
    size_t out_frames = frames;
    float* proc = data;
    if (src_rate != 0 && fabs((double)src_rate - h->jdsp.fs) > 0.5) {
        const double ratio = (double)h->jdsp.fs / (double)src_rate;
        out_frames = (size_t)ceil((double)frames * ratio);
        /* 审查 L2：重采样可放大帧数（低率文件到高引擎率），重采样后
         * 必须复查同一硬顶，否则 16M/64M 上限被放大倍率绕过。 */
        if (out_frames > 16u * 1024 * 1024 ||
            (unsigned long long)out_frames * ch > 64ull * 1024 * 1024) {
            free(data);
            set_error(h, "convolver.ir: file too large (resampled length exceeds max 16M frames / 64M samples)");
            return AURADSP_E_PARAM;
        }
        float* res = (float*)conv_path_alloc(out_frames * ch * sizeof(float));
        if (!res) { free(data); h->ir_load_failed_oom = true; set_error(h, "convolver.ir: out of memory (resample)"); return AURADSP_E_IO; }
        memset(res, 0, out_frames * ch * sizeof(float));
        JamesDSPOfflineResampling(data, res, frames, out_frames, (int)ch, ratio);
        free(data);
        proc = res;
    }

    /* 交给 vendor：updateOld=1 → 存入 impulseResponseStorage（fs 变化可重建） */
    const int rc = Convolver1DLoadImpulseResponse(&h->jdsp, proc, ch, out_frames, 1);
    if (rc == -2) {
        /* R-E02：P-061 保证 -2 = 校验/存储副本分配在**触碰现有卷积器
         * 之前**被拒（本路径的入参已过自家门卫，现实成因只剩存储
         * 副本 OOM）。旧卷积器完好 → 按分配失败口径返回 E_IO，
         * 元数据保留，由调用方决定不卸载（见 set_convolver_ir_path）。 */
        free(proc);
        h->ir_load_failed_oom = true;
        set_error(h, "convolver.ir: out of memory (vendor storage copy)");
        return AURADSP_E_IO;
    }
    if (rc != 1) {
        free(proc);
        /* [审查 M3 2026-11-24] vendor 装载开头已销毁旧卷积器并替换
         * IR 存储，失败后实际已无卷积可用。此前失败路径不清状态：
         * ir_ready 与元数据仍称旧 IR 就绪、延迟仍计卷积——UI 与实际
         * 静默不一致（与 P-030 修过的失效模式同型）。失败即如实清零，
         * 界面/延迟回到「无 IR」口径；存储里的新 IR 副本保留，下次
         * 加载或 fs 重建可重试。 */
        h->ir_ready.store(false);
        h->ir_frames.store(0);
        h->ir_channels.store(0);
        h->ir_src_rate.store(0);
        h->ir_peak.store(0.0f);
        /* P-089：-3 = 重建期失败（已销毁旧卷积器）；与 -2（未触碰）
         * 分开后，这里只负责诚实清零，不再被 OOM 保留分支误拦。 */
        set_error(h, rc == -3
            ? "convolver.ir: internal (vendor rebuild failed after teardown)"
            : "convolver.ir: internal (vendor load failed, partition select?)");
        return AURADSP_E_STATE;
    }
    compute_ir_spectrum(h, proc, out_frames, (int)ch);
    free(proc);
    h->ir_ready.store(true);
    /* S-11 修复：out_frames 为 size_t，恶意 WAV 声明极低 src_rate 且时长门
     * 被跳过时可 >INT32_MAX，直接强转会回读负帧数（仅显示用途，仍登记
     * 防回归）。三重尺寸门（maxFileMb/maxIrSec/16M 帧硬顶）正常已挡住，
     * 此处钳位是最后一道防线，不依赖门卫永不出错。 */
    h->ir_frames.store(out_frames > (size_t)INT32_MAX
                           ? (int32_t)INT32_MAX
                           : (int32_t)out_frames);
    h->ir_channels.store((int32_t)ch);
    h->ir_src_rate.store((int32_t)src_rate);
    h->ir_peak.store(peak);
    return AURADSP_OK;
}
