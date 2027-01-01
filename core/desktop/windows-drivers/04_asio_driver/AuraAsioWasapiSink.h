// AuraAsioWasapiSink.h — AuraDSP 虚拟 ASIO 驱动 WASAPI 直通渲染输出汇
//
// 职责：
//   在 Phase 2 提供将 DAW 灌入的音频数据直通渲染到系统默认物理音频端点能力。
//   内部实现自适应重采样与解耦环形缓冲，确保无论 DAW 使用何种采样率/块大小，
//   均可稳定、低抖动、无爆音输出到物理声卡。
#pragma once

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmdeviceapi.h>
#include <audioclient.h>

#include <vector>
#include <string>
#include <cstdint>

class AuraAsioWasapiSink {
public:
    AuraAsioWasapiSink();
    ~AuraAsioWasapiSink();

    bool Open();
    void Close();
    bool IsOpen() const { return m_open; }

    // 写入立体声浮点音频 [-1.0f, +1.0f]（既有双声道监听路径）。
    // 端点更宽时仅前两声道有内容，其余声道写零——保持旧行为。
    void PushSamples(const float* inL, const float* inR, long count, double sourceSampleRate);

    // 写入 srcCh 声道交织浮点音频（离散多声道直通）。实际宽度由汇按
    // Open 时的端点混音格式定：srcCh 超出部分丢弃、不足补零。下混
    // 责任在调用方（engine/chain/channel_map.h 单一真相表）——本层
    // 不造第二套折叠规则。
    void PushSamplesInterleaved(const float* interleaved, int srcCh,
                                long count, double sourceSampleRate);

    double GetTargetSampleRate() const { return m_targetSampleRate; }
    int GetTargetChannels() const { return m_targetChannels; }
    // WIN-20（2026-12-28）：端点混音格式的 Windows dwChannelMask
    // （规范化；0 = 未知/超宽，调用方按规范序回落）。
    unsigned GetTargetChannelMask() const { return m_targetChannelMask; }
    uint64_t GetTotalFramesRendered() const { return m_totalFramesRendered; }
    // S3（ASIO 模式重构）：汇实际生效端点的身份与格式，供遥测发布。
    int GetValidBitsPerSample() const { return m_validBitsPerSample; }
    const wchar_t* GetEndpointId() const { return m_endpointId.c_str(); }
    bool UsedConfiguredEndpoint() const { return m_usedConfiguredEndpoint; }

private:
    void DrainToWasapi();
    void TrimFifoDrift();  // WIN-93
    // WIN-55：单次打开尝试；allowConfigured=false 时跳过注册表
    // 指定端点直开系统默认（指定端点任一步失败的回落路径）。
    bool OpenOnce(bool allowConfigured);

    bool m_open = false;
    IMMDeviceEnumerator* m_pEnumerator = nullptr;
    IMMDevice* m_pDevice = nullptr;
    IAudioClient* m_pAudioClient = nullptr;
    IAudioRenderClient* m_pRenderClient = nullptr;

    double m_targetSampleRate = 48000.0;
    int m_targetChannels = 2;
    unsigned m_targetChannelMask = 0;
    bool m_isFloat = true;
    int m_bitsPerSample = 32;      // 容器位深（wBitsPerSample）
    int m_validBitsPerSample = 32; // 有效位深（extensible 的 ValidBits；24-in-32 时为 24）
    std::wstring m_endpointId;     // 实际生效端点 id（Open 时写定）
    bool m_usedConfiguredEndpoint = false; // true = 注册表指定端点生效
    UINT32 m_bufferFrames = 0;

    // 重采样相位累加器
    double m_resamplePhase = 0.0;

    // 单线程无锁环形缓冲（单生产者单消费者位于同一泵线程）
    // 帧 stride 由端点混音格式定（m_fifoStride），容量按 8 声道上限
    // 一次性分配；立体声端点仍是 2，读写路径与旧版逐样本等价。
    static constexpr size_t kFifoCapacity = 16384;
    static constexpr int kMaxOutChannels = 8;
    int m_fifoStride = 2;  // FIFO 每帧声道数（= 端点声道，1..8）
    std::vector<float> m_fifo;
    size_t m_fifoRead = 0;
    size_t m_fifoWrite = 0;
    size_t m_fifoCount = 0;

    uint64_t m_totalFramesRendered = 0;
};
