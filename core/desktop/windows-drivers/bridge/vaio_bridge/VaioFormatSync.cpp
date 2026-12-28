// VaioFormatSync.cpp — 把 AuraVAIO 捕获端点的 DeviceFormat 对齐到 App 当前
// 引擎速率/声道（WIN-21 后续，2026-12-13）。
//
// 为什么只设捕获端点：渲染端点的实际流格式由 App 的 WASAPI Initialize 决定，
// 在流打开时再改 DeviceFormat 会打断播放；捕获端点是 VB/DAW 读的那一侧，
// 它跟随 App 的引擎速率/声道才有意义。驱动捕获表支持 44.1/48/96k × 2/8ch
// （AuraVaoTables.h），读端会把渲染环换算到这个几何。
//
// 实现不依赖 C#/PowerShell：直接用 IPolicyConfig（与 vaio_set_format.cpp
// 同一 COM 接口），供 App 经桥导出 vaio_sync_formats 调用。
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <functiondiscoverykeys_devpkey.h>
#include <ks.h>
#include <ksmedia.h>
#include <stdio.h>
#include <string.h>

#include "VaioBridge.h"
#include "chain/channel_mask.h"

namespace {

// {870af99c-171d-4f9e-af0d-e63df40c2bc9}
const CLSID kClsidPolicyConfig =
    {0x870af99c, 0x171d, 0x4f9e, {0xaf, 0x0d, 0xe6, 0x3d, 0xf4, 0x0c, 0x2b, 0xc9}};
// {f8679f50-850a-41cf-9c72-430f290290c8}
const IID kIidPolicyConfig =
    {0xf8679f50, 0x850a, 0x41cf, {0x9c, 0x72, 0x43, 0x0f, 0x29, 0x02, 0x90, 0xc8}};

const GUID kSubPcm =
    {0x00000001, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
const GUID kSubFloat =
    {0x00000003, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};

// IPolicyConfig v1（Vista 风格）前四个方法；Vtable 前缀足够调用
// GetDeviceFormat / SetDeviceFormat，后面的方法不声明。
struct IPolicyConfig : public IUnknown
{
    virtual HRESULT STDMETHODCALLTYPE GetMixFormat(PCWSTR, WAVEFORMATEX**) = 0;
    virtual HRESULT STDMETHODCALLTYPE GetDeviceFormat(PCWSTR, BOOL, WAVEFORMATEX**) = 0;
    virtual HRESULT STDMETHODCALLTYPE ResetDeviceFormat(PCWSTR) = 0;
    virtual HRESULT STDMETHODCALLTYPE SetDeviceFormat(
        PCWSTR, const WAVEFORMATEX*, const WAVEFORMATEX*) = 0;
};

void FillFormat(WAVEFORMATEXTENSIBLE* f, int rate, int ch, int bits, bool isFloat)
{
    memset(f, 0, sizeof(*f));
    f->Format.wFormatTag = WAVE_FORMAT_EXTENSIBLE;
    f->Format.nChannels = (WORD)ch;
    f->Format.nSamplesPerSec = (DWORD)rate;
    f->Format.wBitsPerSample = (WORD)bits;
    f->Format.nBlockAlign = (WORD)(ch * bits / 8);
    f->Format.nAvgBytesPerSec = (DWORD)rate * f->Format.nBlockAlign;
    f->Format.cbSize = (WORD)(sizeof(WAVEFORMATEXTENSIBLE) - sizeof(WAVEFORMATEX));
    f->Samples.wValidBitsPerSample = (WORD)bits;
    // WIN-20（2026-12-28）：按宽度写规范 Windows 掩码（6ch 5.1
    // Surround 0x60F、4ch Quad 0x33 等），不再给 6ch 留 0。
    f->dwChannelMask = chmap_mask_canonical(ch);
    f->SubFormat = isFloat ? kSubFloat : kSubPcm;
}

void Describe(const WAVEFORMATEX* f, char* out, int cap)
{
    if (f == nullptr) { snprintf(out, cap, "missing"); return; }
    snprintf(out, cap, "rate=%lu ch=%u bits=%u tag=0x%04X",
             (unsigned long)f->nSamplesPerSec, f->nChannels,
             f->wBitsPerSample, f->wFormatTag);
}

IMMDevice* FindCapture(IMMDeviceEnumerator* en)
{
    IMMDeviceCollection* col = nullptr;
    if (FAILED(en->EnumAudioEndpoints(eCapture, DEVICE_STATE_ACTIVE, &col)) || col == nullptr)
        return nullptr;

    UINT count = 0;
    col->GetCount(&count);
    IMMDevice* found = nullptr;
    for (UINT i = 0; i < count && found == nullptr; ++i)
    {
        IMMDevice* dev = nullptr;
        if (FAILED(col->Item(i, &dev)) || dev == nullptr) continue;
        IPropertyStore* props = nullptr;
        if (SUCCEEDED(dev->OpenPropertyStore(STGM_READ, &props)) && props != nullptr)
        {
            PROPVARIANT name;
            PropVariantInit(&name);
            if (SUCCEEDED(props->GetValue(PKEY_Device_FriendlyName, &name)) &&
                name.vt == VT_LPWSTR && name.pwszVal != nullptr &&
                wcsstr(name.pwszVal, L"AuraVAIO") != nullptr)
            {
                found = dev;
                dev = nullptr;
            }
            PropVariantClear(&name);
            props->Release();
        }
        if (dev != nullptr) dev->Release();
    }
    col->Release();
    return found;
}

bool TrySet(IPolicyConfig* pc, PCWSTR id, int rate, int ch, int bits, bool isFloat,
            char* achieved, int cap)
{
    WAVEFORMATEXTENSIBLE fmt;
    FillFormat(&fmt, rate, ch, bits, isFloat);
    HRESULT hr = pc->SetDeviceFormat(id, (const WAVEFORMATEX*)&fmt, nullptr);
    if (FAILED(hr)) return false;

    WAVEFORMATEX* got = nullptr;
    hr = pc->GetDeviceFormat(id, FALSE, &got);
    if (FAILED(hr) || got == nullptr) return false;
    const bool ok = got->nSamplesPerSec == (DWORD)rate && got->nChannels == (WORD)ch;
    Describe(got, achieved, cap);
    CoTaskMemFree(got);
    return ok;
}

} // namespace

// 返回 0：捕获端点已对齐（或不存在捕获端点，无事可做）；
//     -1：找不到捕获端点；-2：COM/格式设置失败。
// out 写入实际捕获端点格式（UTF-8 文本），便于 App 日志核对。
int vaio_sync_formats(int rate, int channels, char* out, int cap)
{
    if (out != nullptr && cap > 0) out[0] = '\0';

    // 捕获表只发布这三档速率/两档声道；其他输入回退到 48k，>2ch 用 8ch。
    if (rate != 44100 && rate != 48000 && rate != 96000) rate = 48000;
    const int ch = (channels > 2) ? 8 : 2;

    const HRESULT co = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    const bool coInit = SUCCEEDED(co);

    IPolicyConfig* pc = nullptr;
    HRESULT hr = CoCreateInstance(kClsidPolicyConfig, nullptr, CLSCTX_ALL,
                                  kIidPolicyConfig, (void**)&pc);
    if (FAILED(hr) || pc == nullptr)
    {
        if (coInit) CoUninitialize();
        return -2;
    }

    IMMDeviceEnumerator* en = nullptr;
    hr = CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                          __uuidof(IMMDeviceEnumerator), (void**)&en);
    int rc = -1;
    if (SUCCEEDED(hr) && en != nullptr)
    {
        IMMDevice* dev = FindCapture(en);
        if (dev != nullptr)
        {
            LPWSTR id = nullptr;
            if (SUCCEEDED(dev->GetId(&id)) && id != nullptr)
            {
                char got[160] = {0};
                // Windows capture 端点通常只接受 PCM；float 作为后备。
                rc = -2;
                if (TrySet(pc, id, rate, ch, 16, false, got, sizeof(got)) ||
                    TrySet(pc, id, rate, ch, 32, true, got, sizeof(got)))
                {
                    rc = 0;
                }
                if (out != nullptr && cap > 0)
                    snprintf(out, cap, "%s", got);
                CoTaskMemFree(id);
            }
            dev->Release();
        }
        en->Release();
    }

    pc->Release();
    if (coInit) CoUninitialize();
    return rc;
}
