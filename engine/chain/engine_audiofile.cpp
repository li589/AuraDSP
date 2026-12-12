/* engine_audiofile.cpp — 测试放音用的音频文件解码（WAV 之外）。
 *
 * MP3：engine/legacy 自带的 dr_mp3.h 在此单实例化（全仓唯一 DRMP3_IMPLEMENTATION；
 * legacy 源码零修改，只是用头文件——与 dr_wav/dr_flac 用法同模式）。
 * RT 无关：isolate 线程一次性调用，允许分配；失败返回 nullptr。
 * 路径：UTF-8 → wide（CJK 路径；read_text_file 同模式 R-1），再整文件读内存解。
 * 输出恒为 stereo interleave float32（流式解码后单声道复制扩展），与 Dart
 * FileSource 的数据契约一致；内存归属权移交调用方，用 auradsp_free_audio_buffer 释放
 * （同 CRT 堆，配对 free，跨 DLL 边界安全）。
 * 上限：源文件 64MB（约 27 分钟 @320kbps；测试放音足够，防畸形文件爆内存）。 */
#define DRMP3_IMPLEMENTATION
#include "legacy/jdsp/Effects/eel2/dr_mp3.h"

#include "platform/port/fs.h"

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

constexpr size_t kMaxMp3Bytes = 64u * 1024u * 1024u;
/* 审查 L17：解码帧数硬顶（1<<25 帧 ≈ 12.7 分钟@44.1k，立体声 float
 * 解码缓冲 ≤256MiB）。只有输入字节上限时，低码率长文件可让 drmp3
 * 尝试分配数 GB；解码前先 init 探帧数、超顶直接拒绝。 */
constexpr uint64_t kMaxMp3Frames = 1ull << 25;

/* 二进制整文件读入（UTF-8 路径经平台端口；成功返回 malloc 缓冲 + 大小）。 */
unsigned char* read_bin_file(const char* utf8path, size_t* out_size) {
    *out_size = 0;
    if (!utf8path || !utf8path[0]) return nullptr;
    FILE* fp = auradsp::platform::fopen_utf8(utf8path, "rb");
    if (!fp) return nullptr;
    /* ENG-14: 64-bit size (also checks the seek, previously ignored). */
    const long long sz = auradsp::platform::file_size_64(fp);
    if (sz <= 0 || (unsigned long long)sz > kMaxMp3Bytes) {
        fclose(fp);
        return nullptr;
    }
    unsigned char* buf = (unsigned char*)malloc((size_t)sz);
    if (!buf) {
        fclose(fp);
        return nullptr;
    }
    const size_t got = fread(buf, 1, (size_t)sz, fp);
    fclose(fp);
    if (got != (size_t)sz) {
        free(buf);
        return nullptr;
    }
    *out_size = (size_t)sz;
    return buf;
}

}  // namespace

extern "C" {

float* auradsp_decode_audio_file(const char* utf8path, int* out_rate, uint64_t* out_frames) {
    if (out_rate) *out_rate = 0;
    if (out_frames) *out_frames = 0;
    if (!utf8path || !out_rate || !out_frames) return nullptr;
    size_t size = 0;
    unsigned char* bytes = read_bin_file(utf8path, &size);
    if (!bytes) return nullptr;
    /* ENG-04: stream the decode with the frame cap enforced *before*
     * each append. The old path only checked the probe estimate, and
     * on probe-init failure fell through to an unbounded full decode
     * (drmp3's realloc-doubling full read) — a low-bitrate 64 MB file
     * could amplify into gigabytes. Probe failure now rejects, the
     * estimate still short-circuits, and the streaming cap is the
     * hard bound regardless of what the estimate claimed. */
    drmp3 mp3;
    if (!drmp3_init_memory(&mp3, bytes, size, nullptr)) {
        free(bytes);
        return nullptr;
    }
    const drmp3_uint64 est = drmp3_get_pcm_frame_count(&mp3);
    const uint32_t src_channels = mp3.channels;
    const uint32_t src_rate = mp3.sampleRate;
    if (est > kMaxMp3Frames || src_channels < 1 || src_channels > 2 ||
        src_rate == 0) {
        drmp3_uninit(&mp3);
        free(bytes);
        return nullptr;
    }
    /* get_pcm_frame_count leaves the stream rewound (it seeks back to
     * the start), so streaming reads below start from frame 0. */
    float* pcm = nullptr;
    uint64_t total = 0;
    uint64_t capacity = 0;
    bool ok = true;
    float temp[8192 * 2];
    for (;;) {
        const drmp3_uint64 want = 8192;
        const drmp3_uint64 got =
            drmp3_read_pcm_frames_f32(&mp3, want, temp);
        if (got == 0) break;
        if (total + got > kMaxMp3Frames) { ok = false; break; }
        if (total + got > capacity) {
            uint64_t next = capacity ? capacity * 2 : 16384;
            while (next < total + got) next *= 2;
            if (next > kMaxMp3Frames) next = kMaxMp3Frames;
            float* grown = (float*)realloc(pcm, (size_t)next * 2 * sizeof(float));
            if (!grown) { ok = false; break; }
            pcm = grown;
            capacity = next;
        }
        /* Expand to stereo interleave (mono duplicated). drmp3's
         * full-read helper ignores the requested channel count in
         * this vendored version, so the old path handed mono buffers
         * to a caller that reads 2*frames floats. */
        for (drmp3_uint64 i = 0; i < got; ++i) {
            const float l = temp[i * src_channels];
            const float r = src_channels > 1 ? temp[i * src_channels + 1] : l;
            pcm[(total + i) * 2] = l;
            pcm[(total + i) * 2 + 1] = r;
        }
        total += got;
        if (got < want) break;
    }
    drmp3_uninit(&mp3);
    free(bytes);
    if (!ok || !pcm || total == 0) {
        free(pcm);
        return nullptr;
    }
    /* 有限性清洗（与 Dart decodeWavFile 同契约：有限钳位 ±1）。 */
    const size_t n = (size_t)total * 2;
    for (size_t i = 0; i < n; ++i) {
        const float v = pcm[i];
        if (v >= 1.0f)
            pcm[i] = 1.0f;
        else if (v <= -1.0f)
            pcm[i] = -1.0f;
        else if (v != v)
            pcm[i] = 0.0f;
    }
    *out_rate = (int)src_rate;
    *out_frames = (uint64_t)total;
    return pcm;
}

void auradsp_free_audio_buffer(void* p) {
    free(p);
}

}  // extern "C"
