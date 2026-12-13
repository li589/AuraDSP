// vaio_capture_probe.cpp — AuraVAIO 捕获端点 1 kHz 端到端取证（WIN-21）。
//
// 用途：向 AuraVAIO 渲染端点（或任意匹配的 render 端点）持续写 1 kHz 正弦，
// 同时从 AuraVAIO 捕获端点（麦克风）共享模式录制，落盘 float32 交织 raw，
// 供 Python 侧做零交叉音高、10 ms RMS 掉点与总长判读。
//
// 为什么不用 vaio_bridge_loopback_check：那个工具录的是渲染端点的 loopback
// （音频引擎回环），不经过驱动捕获 pin 的 ReadCaptureFromRing 读端；本故障
// 恰好在捕获 pin 的最后一公里，必须直接录 capture 端点。
//
// 构建（独立小工具，不走 CMake）：
//   cl /utf-8 /EHsc /O2 vaio_capture_probe.cpp /link ole32.lib uuid.lib
// 用法：
//   vaio_capture_probe <renderSub> <captureSub> <seconds> <outRaw>
// 输出：
//   <outRaw>                         float32 交织（声道/采样率见 info）
//   <outRaw>.info.txt                两端点 mix 格式与实际录制帧数
//
// 注意：必须在交互会话中运行（会话 0 无音频端点）；共享模式允许多客户端，
// App / Voicemeeter 正在占用端点也能跑。
#define _CRT_SECURE_NO_WARNINGS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmsystem.h>
#pragma comment(lib, "winmm.lib")
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <functiondiscoverykeys_devpkey.h>
#include <stdio.h>
#include <string.h>
#include <math.h>
#include <string>
#include <vector>

static const double kPi = 3.14159265358979323846;

static bool IsFloatFormat(const WAVEFORMATEX* f)
{
    if (f->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) return true;
    if (f->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
        f->cbSize >= sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX))
    {
        const WAVEFORMATEXTENSIBLE* e = (const WAVEFORMATEXTENSIBLE*)f;
        return IsEqualGUID(e->SubFormat, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);
    }
    return false;
}

static unsigned ValidBits(const WAVEFORMATEX* f)
{
    if (f->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
        f->cbSize >= sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX))
    {
        const WAVEFORMATEXTENSIBLE* e = (const WAVEFORMATEXTENSIBLE*)f;
        if (e->Samples.wValidBitsPerSample != 0)
            return e->Samples.wValidBitsPerSample;
    }
    return f->wBitsPerSample;
}

static float PcmToFloat(const BYTE* p, unsigned bits)
{
    if (bits == 16)
    {
        short v;
        memcpy(&v, p, 2);
        return (float)v / 32768.0f;
    }
    if (bits == 24)
    {
        int v = (int)p[0] | ((int)p[1] << 8) | ((int)p[2] << 16);
        if (v & 0x800000) v -= 0x1000000;
        return (float)v / 8388608.0f;
    }
    int v;
    memcpy(&v, p, 4);
    return (float)((double)v / 2147483648.0);
}

static void FloatToPcm(float v, BYTE* p, unsigned bits)
{
    if (v > 1.0f) v = 1.0f;
    if (v < -1.0f) v = -1.0f;
    if (bits == 16)
    {
        int s = (int)(v * 32767.0f);
        short o = (short)s;
        memcpy(p, &o, 2);
        return;
    }
    if (bits == 24)
    {
        int s = (int)(v * 8388607.0f);
        p[0] = (BYTE)(s & 0xFF);
        p[1] = (BYTE)((s >> 8) & 0xFF);
        p[2] = (BYTE)((s >> 16) & 0xFF);
        return;
    }
    int s = (int)(v * 2147483647.0);
    memcpy(p, &s, 4);
}

static void ConvertToFloat(const BYTE* src, float* dst, unsigned frames,
                           unsigned ch, const WAVEFORMATEX* fmt)
{
    const unsigned bits = fmt->wBitsPerSample;
    const unsigned bytes = bits / 8;
    const bool isFloat = IsFloatFormat(fmt);
    for (unsigned i = 0; i < frames; ++i)
    {
        for (unsigned c = 0; c < ch; ++c)
        {
            const BYTE* p = src + ((size_t)i * ch + c) * bytes;
            if (isFloat)
            {
                float v;
                memcpy(&v, p, 4);
                dst[(size_t)i * ch + c] = v;
            }
            else
            {
                dst[(size_t)i * ch + c] = PcmToFloat(p, bits);
            }
        }
    }
}

static void ConvertFromFloat(const float* src, BYTE* dst, unsigned frames,
                             unsigned ch, const WAVEFORMATEX* fmt)
{
    const unsigned bits = fmt->wBitsPerSample;
    const unsigned bytes = bits / 8;
    const bool isFloat = IsFloatFormat(fmt);
    for (unsigned i = 0; i < frames; ++i)
    {
        for (unsigned c = 0; c < ch; ++c)
        {
            const float v = src[(size_t)i * ch + c];
            BYTE* p = dst + ((size_t)i * ch + c) * bytes;
            if (isFloat)
            {
                memcpy(p, &v, 4);
            }
            else
            {
                FloatToPcm(v, p, bits);
            }
        }
    }
}

static IMMDevice* FindEndpoint(IMMDeviceEnumerator* en, EDataFlow flow,
                               const wchar_t* sub)
{
    IMMDeviceCollection* col = nullptr;
    if (FAILED(en->EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, &col)) || !col)
        return nullptr;
    UINT count = 0;
    col->GetCount(&count);
    IMMDevice* found = nullptr;
    for (UINT i = 0; i < count && !found; ++i)
    {
        IMMDevice* dev = nullptr;
        if (FAILED(col->Item(i, &dev)) || !dev) continue;
        IPropertyStore* props = nullptr;
        if (SUCCEEDED(dev->OpenPropertyStore(STGM_READ, &props)) && props)
        {
            PROPVARIANT name;
            PropVariantInit(&name);
            if (SUCCEEDED(props->GetValue(PKEY_Device_FriendlyName, &name)) &&
                name.vt == VT_LPWSTR && name.pwszVal && wcsstr(name.pwszVal, sub))
            {
                found = dev;
                dev = nullptr;
            }
            PropVariantClear(&name);
            props->Release();
        }
        if (dev) dev->Release();
    }
    col->Release();
    return found;
}

static void Describe(FILE* info, const char* tag, const WAVEFORMATEX* f)
{
    fprintf(info, "%s: rate=%lu ch=%u bits=%u valid=%u tag=0x%04X block=%u\n",
            tag, f->nSamplesPerSec, f->nChannels, f->wBitsPerSample,
            ValidBits(f), f->wFormatTag, f->nBlockAlign);
}

int main(int argc, char** argv)
{
    setvbuf(stdout, nullptr, _IONBF, 0);
    if (argc < 5)
    {
        printf("usage: vaio_capture_probe <renderSub> <captureSub> <seconds> <outRaw>\n");
        return 2;
    }
    const wchar_t* renderSub = L"AuraVAIO";
    const wchar_t* captureSub = L"AuraVAIO";
    {
        wchar_t buf[256];
        MultiByteToWideChar(CP_ACP, 0, argv[1], -1, buf, 256);
        renderSub = _wcsdup(buf);
        MultiByteToWideChar(CP_ACP, 0, argv[2], -1, buf, 256);
        captureSub = _wcsdup(buf);
    }
    const double seconds = atof(argv[3]);
    const char* outRaw = argv[4];
    if (seconds <= 0.0) { printf("bad seconds\n"); return 2; }

    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (FAILED(hr)) { printf("CoInitialize failed 0x%08lX\n", hr); return 3; }

    IMMDeviceEnumerator* en = nullptr;
    hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                          __uuidof(IMMDeviceEnumerator), (void**)&en);
    if (FAILED(hr) || !en) { printf("enumerator failed 0x%08lX\n", hr); return 3; }

    IMMDevice* renderDev = FindEndpoint(en, eRender, renderSub);
    IMMDevice* captureDev = FindEndpoint(en, eCapture, captureSub);
    if (!renderDev) { printf("render endpoint not found\n"); return 4; }
    if (!captureDev) { printf("capture endpoint not found\n"); return 4; }

    IAudioClient* rc = nullptr;
    IAudioClient* cc = nullptr;
    IAudioRenderClient* render = nullptr;
    IAudioCaptureClient* capture = nullptr;
    WAVEFORMATEX* rfmt = nullptr;
    WAVEFORMATEX* cfmt = nullptr;
    if (FAILED(renderDev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&rc)) || !rc)
    { printf("render activate failed\n"); return 5; }
    if (FAILED(captureDev->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr, (void**)&cc)) || !cc)
    { printf("capture activate failed\n"); return 5; }
    if (FAILED(rc->GetMixFormat(&rfmt)) || !rfmt) { printf("render GetMixFormat failed\n"); return 5; }
    if (FAILED(cc->GetMixFormat(&cfmt)) || !cfmt) { printf("capture GetMixFormat failed\n"); return 5; }

    FILE* info = fopen((std::string(outRaw) + ".info.txt").c_str(), "w");
    if (!info) { printf("cannot open info file\n"); return 6; }
    Describe(info, "render", rfmt);
    Describe(info, "capture", cfmt);
    fflush(info);

    hr = rc->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 10000000, 0, rfmt, nullptr);
    if (FAILED(hr)) { printf("render Initialize failed 0x%08lX\n", hr); return 7; }
    hr = cc->Initialize(AUDCLNT_SHAREMODE_SHARED, 0, 10000000, 0, cfmt, nullptr);
    if (FAILED(hr)) { printf("capture Initialize failed 0x%08lX\n", hr); return 7; }
    rc->GetService(__uuidof(IAudioRenderClient), (void**)&render);
    cc->GetService(__uuidof(IAudioCaptureClient), (void**)&capture);
    if (!render || !capture) { printf("GetService failed\n"); return 7; }

    UINT32 rbuf = 0;
    rc->GetBufferSize(&rbuf);
    FILE* raw = fopen(outRaw, "wb");
    if (!raw) { printf("cannot open raw file\n"); return 6; }

    const unsigned rch = rfmt->nChannels;
    const unsigned cch = cfmt->nChannels;
    const unsigned rrate = rfmt->nSamplesPerSec;
    const unsigned crbits = cfmt->wBitsPerSample;
    std::vector<float> rframe((size_t)rbuf * rch);
    std::vector<float> cfloat;
    std::vector<BYTE> cheld;
    double phase = 0.0;
    const double step = 2.0 * kPi * 1000.0 / (double)rrate;
    unsigned long long written = 0, recorded = 0;
    unsigned long long cbytes = 0;

    timeBeginPeriod(1);
    rc->Start();
    cc->Start();
    const ULONGLONG start = GetTickCount64();
    const ULONGLONG end = start + (ULONGLONG)(seconds * 1000.0);

    while (GetTickCount64() < end)
    {
        UINT32 pad = 0;
        if (SUCCEEDED(rc->GetCurrentPadding(&pad)))
        {
            UINT32 avail = rbuf - pad;
            if (avail > 480) avail = 480;
            if (avail > 0)
            {
                BYTE* data = nullptr;
                if (SUCCEEDED(render->GetBuffer(avail, &data)) && data)
                {
                    for (UINT32 i = 0; i < avail; ++i)
                    {
                        const float v = (float)(0.5 * sin(phase));
                        phase += step;
                        if (phase >= 2.0 * kPi) phase -= 2.0 * kPi;
                        for (unsigned c = 0; c < rch; ++c)
                            rframe[(size_t)i * rch + c] = v;
                    }
                    ConvertFromFloat(rframe.data(), data, avail, rch, rfmt);
                    render->ReleaseBuffer(avail, 0);
                    written += avail;
                }
            }
        }

        UINT32 packet = 0;
        while (SUCCEEDED(capture->GetNextPacketSize(&packet)) && packet > 0)
        {
            BYTE* data = nullptr;
            UINT32 frames = 0;
            DWORD flags = 0;
            if (FAILED(capture->GetBuffer(&data, &frames, &flags, nullptr, nullptr)))
                break;
            cfloat.resize((size_t)frames * cch);
            if (flags & AUDCLNT_BUFFERFLAGS_SILENT)
            {
                cheld.assign((size_t)frames * cfmt->nBlockAlign, 0);
                data = cheld.data();
            }
            ConvertToFloat(data, cfloat.data(), frames, cch, cfmt);
            fwrite(cfloat.data(), sizeof(float), (size_t)frames * cch, raw);
            recorded += frames;
            cbytes += (unsigned long long)frames * cch * sizeof(float);
            capture->ReleaseBuffer(frames);
        }
        Sleep(2);
    }

    rc->Stop();
    cc->Stop();
    timeEndPeriod(1);
    fclose(raw);
    fprintf(info, "written=%llu recorded=%llu seconds=%.3f\n", written, recorded, seconds);
    fclose(info);

    printf("render: %lu Hz %u ch %u bit tag=0x%04X\n", rfmt->nSamplesPerSec,
           rfmt->nChannels, rfmt->wBitsPerSample, rfmt->wFormatTag);
    printf("capture: %lu Hz %u ch %u bit tag=0x%04X\n", cfmt->nSamplesPerSec,
           cfmt->nChannels, cfmt->wBitsPerSample, cfmt->wFormatTag);
    printf("written=%llu recorded=%llu (%.3f s) -> %s\n", written, recorded,
           seconds, outRaw);
    (void)crbits; (void)cbytes;

    capture->Release();
    render->Release();
    cc->Release();
    rc->Release();
    CoTaskMemFree(rfmt);
    CoTaskMemFree(cfmt);
    captureDev->Release();
    renderDev->Release();
    en->Release();
    CoUninitialize();
    return 0;
}
