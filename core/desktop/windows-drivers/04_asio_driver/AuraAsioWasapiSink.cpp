// AuraAsioWasapiSink.cpp — AuraDSP 虚拟 ASIO 驱动 WASAPI 直通输出实现
#include "AuraAsioWasapiSink.h"
#include "AsioDriverShared.h"
#include "chain/channel_mask.h"

#include <cstring>
#include <algorithm>

AuraAsioWasapiSink::AuraAsioWasapiSink() {
    // 按 8 声道上限一次分配；实际 stride 在 Open 按端点混音格式定，
    // 立体声端点仍只走前两声道，内存虽多留 4 倍但无实时分配。
    m_fifo.resize(kFifoCapacity * (size_t)kMaxOutChannels, 0.0f);
}

AuraAsioWasapiSink::~AuraAsioWasapiSink() {
    Close();
}

bool AuraAsioWasapiSink::Open() {
    if (m_open) return true;
    // WIN-55：指定端点 Activate/Initialize 等任一步失败都回落
    // 系统默认端点重试一次，不再永久无声。
    if (OpenOnce(true)) return true;
    Close();
    return OpenOnce(false);
}

bool AuraAsioWasapiSink::OpenOnce(bool allowConfigured) {

    HRESULT hr = CoCreateInstance(
        __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
        __uuidof(IMMDeviceEnumerator), (void**)&m_pEnumerator
    );
    if (FAILED(hr) || !m_pEnumerator) {
        Close();
        return false;
    }

    // S3（ASIO 模式重构）：汇端点先认 App 经注册表指定的端点 id
    // （AsioDriver\RenderEndpoint），失效/缺失才回落系统默认端点。
    // 此前写死 GetDefaultAudioEndpoint——宾机默认端点恰为 AuraVAIO
    // 虚拟设备时，处理完的声音渲染进无人转送的虚拟端点，REAPER
    // 全程无声（2026-11-20 定罪）。
    {
        wchar_t idBuf[256] = {0};
        DWORD idBytes = sizeof(idBuf);
        m_usedConfiguredEndpoint = false;
        if (allowConfigured &&
            RegGetValueW(HKEY_CURRENT_USER, ASIO_DRIVER_REG_KEY,
                         ASIO_DRIVER_REG_RENDER_ENDPOINT, RRF_RT_REG_SZ,
                         nullptr, idBuf, &idBytes) == ERROR_SUCCESS &&
            idBuf[0] != L'\0') {
            if (SUCCEEDED(m_pEnumerator->GetDevice(idBuf, &m_pDevice)) &&
                m_pDevice) {
                m_usedConfiguredEndpoint = true;
            }
        }
        if (!m_pDevice) {
            hr = m_pEnumerator->GetDefaultAudioEndpoint(eRender, eMultimedia,
                                                        &m_pDevice);
            if (FAILED(hr) || !m_pDevice) {
                Close();
                return false;
            }
        }
        LPWSTR idRaw = nullptr;
        if (SUCCEEDED(m_pDevice->GetId(&idRaw)) && idRaw) {
            m_endpointId = idRaw;
            CoTaskMemFree(idRaw);
        }
    }

    hr = m_pDevice->Activate(
        __uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&m_pAudioClient
    );
    if (FAILED(hr) || !m_pAudioClient) {
        Close();
        return false;
    }

    WAVEFORMATEX* pMixFormat = nullptr;
    hr = m_pAudioClient->GetMixFormat(&pMixFormat);
    if (FAILED(hr) || !pMixFormat) {
        Close();
        return false;
    }

    m_targetChannels = pMixFormat->nChannels > 0 ? pMixFormat->nChannels : 2;
    // WIN-20（2026-12-28）：保存端点 dwChannelMask，供 ASIO 驱动把
    // 引擎规范序输出映射到端点 Windows 位序（6/8 宽 BL/BR 与 SL/SR
    // 位序不同）。非 EXTENSIBLE 或非法掩码按宽度取规范掩码。
    m_targetChannelMask = 0;
    if (pMixFormat->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
        auto* pExtMask = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(pMixFormat);
        m_targetChannelMask = pExtMask->dwChannelMask;
    }
    m_targetChannelMask =
        chmap_mask_normalize(m_targetChannels, m_targetChannelMask);
    if (m_targetChannelMask == 0) {
        m_targetChannelMask = chmap_mask_canonical(m_targetChannels);
    }
    // 多声道输出（2026-11-24 W5）：FIFO stride 跟随端点混音格式。
    // 端点声明超过 8 声道属异常，回落立体声——宁可丢环绕也不越界。
    m_fifoStride =
        (m_targetChannels >= 1 && m_targetChannels <= kMaxOutChannels)
            ? m_targetChannels
            : 2;
    m_targetSampleRate = pMixFormat->nSamplesPerSec > 0 ? (double)pMixFormat->nSamplesPerSec : 48000.0;
    m_bitsPerSample = pMixFormat->wBitsPerSample > 0 ? pMixFormat->wBitsPerSample : 32;

    if (pMixFormat->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
        m_isFloat = true;
    } else if (pMixFormat->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
        auto* pExt = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(pMixFormat);
        m_isFloat = (pExt->SubFormat == KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);
    } else {
        m_isFloat = false;
    }
    // WIN-93：Float64 等非 32 位浮点不得按 float32 写半缓冲；
    // 降为整数路径按位深转换（24/32 分支），仍不支持则静音兜底。
    if (m_isFloat && m_bitsPerSample != 32) m_isFloat = false;
    // 有效位深：extensible 格式以 ValidBits 为准（24-in-32 容器时
    // wBitsPerSample=32 而有效仅 24，转换须按 24 缩放后左移对齐）。
    m_validBitsPerSample = m_bitsPerSample;
    if (pMixFormat->wFormatTag == WAVE_FORMAT_EXTENSIBLE) {
        auto* pExt = reinterpret_cast<WAVEFORMATEXTENSIBLE*>(pMixFormat);
        if (pExt->Samples.wValidBitsPerSample > 0 &&
            pExt->Samples.wValidBitsPerSample < m_bitsPerSample) {
            m_validBitsPerSample = pExt->Samples.wValidBitsPerSample;
        }
    }

    // 默认开 20ms 缓冲（200,000 reference time units, 100ns 进制）
    REFERENCE_TIME bufferDuration = 200000;
    hr = m_pAudioClient->Initialize(
        AUDCLNT_SHAREMODE_SHARED,
        0,
        bufferDuration,
        0,
        pMixFormat,
        nullptr
    );
    CoTaskMemFree(pMixFormat);

    if (FAILED(hr)) {
        Close();
        return false;
    }

    hr = m_pAudioClient->GetBufferSize(&m_bufferFrames);
    if (FAILED(hr) || m_bufferFrames == 0) {
        m_bufferFrames = (UINT32)(m_targetSampleRate * 0.02);
    }

    hr = m_pAudioClient->GetService(
        __uuidof(IAudioRenderClient), (void**)&m_pRenderClient
    );
    if (FAILED(hr) || !m_pRenderClient) {
        Close();
        return false;
    }

    // 预填初始静音缓冲，防止冷启动爆音
    BYTE* pInitialBuf = nullptr;
    if (SUCCEEDED(m_pRenderClient->GetBuffer(m_bufferFrames, &pInitialBuf)) && pInitialBuf) {
        memset(pInitialBuf, 0, (size_t)m_bufferFrames * m_targetChannels * (m_bitsPerSample / 8));
        m_pRenderClient->ReleaseBuffer(m_bufferFrames, 0);
    }

    m_pAudioClient->Start();

    m_fifoRead = 0;
    m_fifoWrite = 0;
    m_fifoCount = 0;
    m_resamplePhase = 0.0;
    m_totalFramesRendered = 0;
    m_open = true;
    return true;
}

void AuraAsioWasapiSink::Close() {
    if (m_pAudioClient) {
        m_pAudioClient->Stop();
        m_pAudioClient->Release();
        m_pAudioClient = nullptr;
    }
    if (m_pRenderClient) {
        m_pRenderClient->Release();
        m_pRenderClient = nullptr;
    }
    if (m_pDevice) {
        m_pDevice->Release();
        m_pDevice = nullptr;
    }
    if (m_pEnumerator) {
        m_pEnumerator->Release();
        m_pEnumerator = nullptr;
    }
    m_open = false;
    m_targetChannelMask = 0;
    m_endpointId.clear();
    m_usedConfiguredEndpoint = false;
    m_fifoRead = 0;
    m_fifoWrite = 0;
    m_fifoCount = 0;
}

// WIN-93 时钟漂移伺服：泵标称率与端点真实时钟差会让 FIFO 单调
// 爬升至满（延迟爬升后周期丢新帧）。高水位时丢最旧帧回落到
// 半满，延迟有界；生产偏慢时 FIFO 自然见底、WASAPI 欠载静音，
// 不造假数据。泵线程单写，零分配。
void AuraAsioWasapiSink::TrimFifoDrift() {
    if (m_fifoCount > kFifoCapacity * 3 / 4) {
        const size_t drop = m_fifoCount - kFifoCapacity / 2;
        m_fifoRead = (m_fifoRead + drop) % kFifoCapacity;
        m_fifoCount -= drop;
    }
}

void AuraAsioWasapiSink::PushSamples(const float* inL, const float* inR, long count, double sourceSampleRate) {
    if (!m_open || count <= 0) return;
    TrimFifoDrift();

    const int stride = m_fifoStride;
    // 写一帧：单声道端点取 (L+R)/2，其余端点前两声道直写、更宽时
    // 第 3+ 声道写零（保持旧行为：双声道监听不向环绕扩张）。
    auto push = [&](float l, float r) {
        if (m_fifoCount >= kFifoCapacity) return;
        float* d = &m_fifo[(size_t)m_fifoWrite * (size_t)stride];
        if (stride == 1) {
            d[0] = (l + r) * 0.5f;
        } else {
            d[0] = l;
            d[1] = r;
            for (int c = 2; c < stride; ++c) d[c] = 0.0f;
        }
        m_fifoWrite = (m_fifoWrite + 1) % kFifoCapacity;
        m_fifoCount++;
    };

    if (std::abs(sourceSampleRate - m_targetSampleRate) < 1.0) {
        // 采样率一致（如 48kHz 到 48kHz），直接压入
        for (long i = 0; i < count; ++i) {
            push(inL ? inL[i] : 0.0f, inR ? inR[i] : 0.0f);
        }
    } else {
        // 自适应线性重采样（如 44.1kHz 到 48kHz）
        const double step = sourceSampleRate / m_targetSampleRate;
        while (m_resamplePhase < count) {
            const long idx = (long)m_resamplePhase;
            const float frac = (float)(m_resamplePhase - idx);

            const float s0_L = inL ? inL[idx] : 0.0f;
            const float s1_L = (inL && idx + 1 < count) ? inL[idx + 1] : s0_L;
            const float s0_R = inR ? inR[idx] : 0.0f;
            const float s1_R = (inR && idx + 1 < count) ? inR[idx + 1] : s0_R;

            push(s0_L + frac * (s1_L - s0_L), s0_R + frac * (s1_R - s0_R));
            m_resamplePhase += step;
        }
        m_resamplePhase -= count;
    }

    DrainToWasapi();
}

void AuraAsioWasapiSink::PushSamplesInterleaved(const float* interleaved, int srcCh,
                                               long count, double sourceSampleRate) {
    if (!m_open || count <= 0 || !interleaved || srcCh <= 0) return;
    TrimFifoDrift();

    const int stride = m_fifoStride;
    const int copyCh = (srcCh < stride) ? srcCh : stride;

    auto pushFrame = [&](const float* frame) {
        if (m_fifoCount >= kFifoCapacity) return;
        float* d = &m_fifo[(size_t)m_fifoWrite * (size_t)stride];
        for (int c = 0; c < copyCh; ++c) d[c] = frame[c];
        for (int c = copyCh; c < stride; ++c) d[c] = 0.0f;
        m_fifoWrite = (m_fifoWrite + 1) % kFifoCapacity;
        m_fifoCount++;
    };

    if (std::abs(sourceSampleRate - m_targetSampleRate) < 1.0) {
        for (long i = 0; i < count; ++i) {
            pushFrame(interleaved + (size_t)i * (size_t)srcCh);
        }
    } else {
        const double step = sourceSampleRate / m_targetSampleRate;
        float out[kMaxOutChannels];
        while (m_resamplePhase < count) {
            const long idx = (long)m_resamplePhase;
            const float frac = (float)(m_resamplePhase - idx);
            const long idx1 = (idx + 1 < count) ? (idx + 1) : idx;
            for (int c = 0; c < copyCh; ++c) {
                const float s0 = interleaved[(size_t)idx * (size_t)srcCh + c];
                const float s1 = interleaved[(size_t)idx1 * (size_t)srcCh + c];
                out[c] = s0 + frac * (s1 - s0);
            }
            pushFrame(out);
            m_resamplePhase += step;
        }
        m_resamplePhase -= count;
    }

    DrainToWasapi();
}

void AuraAsioWasapiSink::DrainToWasapi() {
    if (!m_pAudioClient || !m_pRenderClient || m_fifoCount == 0) return;

    UINT32 padding = 0;
    HRESULT hr = m_pAudioClient->GetCurrentPadding(&padding);
    if (FAILED(hr)) return;

    const UINT32 framesNeeded = (m_bufferFrames > padding) ? (m_bufferFrames - padding) : 0;
    if (framesNeeded == 0) return;

    const UINT32 framesToWrite = (framesNeeded < m_fifoCount) ? framesNeeded : (UINT32)m_fifoCount;
    if (framesToWrite == 0) return;

    BYTE* pData = nullptr;
    hr = m_pRenderClient->GetBuffer(framesToWrite, &pData);
    if (FAILED(hr) || !pData) return;

    const int stride = m_fifoStride;
    const int outCh = m_targetChannels;

    if (m_isFloat) {
        float* dst = reinterpret_cast<float*>(pData);
        for (UINT32 i = 0; i < framesToWrite; ++i) {
            const float* src = &m_fifo[(size_t)m_fifoRead * (size_t)stride];
            m_fifoRead = (m_fifoRead + 1) % kFifoCapacity;
            m_fifoCount--;

            if (outCh == 1) {
                dst[i] = src[0];
            } else {
                for (int c = 0; c < outCh; ++c) {
                    dst[(size_t)i * outCh + c] = (c < stride) ? src[c] : 0.0f;
                }
            }
        }
    } else if (m_bitsPerSample == 16) {
        int16_t* dst = reinterpret_cast<int16_t*>(pData);
        for (UINT32 i = 0; i < framesToWrite; ++i) {
            const float* src = &m_fifo[(size_t)m_fifoRead * (size_t)stride];
            m_fifoRead = (m_fifoRead + 1) % kFifoCapacity;
            m_fifoCount--;

            if (outCh == 1) {
                float v = src[0];
                if (!(v >= -1.0f)) v = v < -1.0f ? -1.0f : 0.0f; else if (v > 1.0f) v = 1.0f;
                dst[i] = (int16_t)(v * 32767.0f);
            } else {
                for (int c = 0; c < outCh; ++c) {
                    float v = (c < stride) ? src[c] : 0.0f;
                    if (!(v >= -1.0f)) v = v < -1.0f ? -1.0f : 0.0f; else if (v > 1.0f) v = 1.0f;
                    dst[(size_t)i * outCh + c] = (int16_t)(v * 32767.0f);
                }
            }
        }
    } else if (m_bitsPerSample == 24 || m_bitsPerSample == 32) {
        // S3 格式补全：24 位打包 / 32 位整数（含 24-in-32）真转换。
        // 此前落入 memset 清零分支——端点为 24/32 位整数格式时汇
        // 输出恒为静音（宾机多个 Voicemeeter 端点即 24 位，潜伏
        // 第二雷，2026-11-20 定罪时一并查出）。
        // 口径：按有效位深缩放（2^(valid-1)-1），再左移
        // (容器-有效) 位对齐（24-in-32 为左对齐），小端写出。
        const int containerBytes = m_bitsPerSample / 8;
        const int validBits =
            (m_validBitsPerSample > 0 && m_validBitsPerSample <= m_bitsPerSample)
                ? m_validBitsPerSample
                : m_bitsPerSample;
        const int shift = m_bitsPerSample - validBits;
        const double scale =
            (double)((validBits >= 32) ? 2147483647LL
                                       : ((1LL << (validBits - 1)) - 1));
        for (UINT32 i = 0; i < framesToWrite; ++i) {
            const float* src = &m_fifo[(size_t)m_fifoRead * (size_t)stride];
            m_fifoRead = (m_fifoRead + 1) % kFifoCapacity;
            m_fifoCount--;

            for (int c = 0; c < outCh; ++c) {
                float v = (c < stride) ? src[c] : 0.0f;
                if (!(v >= -1.0f)) v = v < -1.0f ? -1.0f : 0.0f; else if (v > 1.0f) v = 1.0f;
                // double 乘法：float 表示不了 2^31-1，满幅会溢出成
                // 负满幅单点爆音。
                int64_t s = (int64_t)((double)v * scale);
                s <<= shift;
                uint64_t u = (uint64_t)s;
                BYTE* dst = pData + ((size_t)i * outCh + c) *
                                        (size_t)containerBytes;
                for (int b = 0; b < containerBytes; ++b) {
                    dst[b] = (BYTE)((u >> (8 * b)) & 0xFF);
                }
            }
        }
    } else if (m_bitsPerSample == 8) {
        // WIN-93：8 位无符号 PCM 真转换，不再落静音兜底。
        for (UINT32 i = 0; i < framesToWrite; ++i) {
            const float* src = &m_fifo[(size_t)m_fifoRead * (size_t)stride];
            m_fifoRead = (m_fifoRead + 1) % kFifoCapacity;
            m_fifoCount--;
            for (int c = 0; c < outCh; ++c) {
                float v = (c < stride) ? src[c] : 0.0f;
                if (!(v >= -1.0f)) v = v < -1.0f ? -1.0f : 0.0f;
                else if (v > 1.0f) v = 1.0f;
                pData[(size_t)i * outCh + c] =
                    (BYTE)(128 + (int)(v * 127.0f));
            }
        }
    } else {
        // 未知整数格式（真实混音格式不会落此）：保持旧静音兜底，
        // 不写坏数据。
        memset(pData, 0, (size_t)framesToWrite * m_targetChannels * (m_bitsPerSample / 8));
        m_fifoRead = (m_fifoRead + framesToWrite) % kFifoCapacity;
        m_fifoCount -= framesToWrite;
    }

    m_pRenderClient->ReleaseBuffer(framesToWrite, 0);
    m_totalFramesRendered += framesToWrite;
}
