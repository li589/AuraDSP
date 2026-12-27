// AuraAsioEngineLoader.h — AuraDSP 虚拟 ASIO 驱动动态引擎装载器
//
// 依据：docs/adr/ADR-008-asio-driver-identity-and-architecture.md
// 规范：Zero-DSP 分离原则，驱动内部严禁编译或静态链接 DSP 算法，
//       必须通过 LoadLibraryW/GetProcAddress 动态绑定 auradsp_engine.dll。
#pragma once

#include "AsioDriverShared.h"  // ASIO_DRIVER_PARAMS_PAYLOAD_CAP (ApplyParamsString buffer)
#include "../common/DllSearch.h"  // auradll::LibraryCandidates（统一搜索口径 2026-12-02）

#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "auradsp_engine.h"  // auradsp_viz_frame（S4 频谱回传）

class AuraAsioEngineLoader {
public:
    using FnEngCreate = void*(__cdecl*)(float sampleRate, int maxBlockFrames);
    using FnEngDestroy = void(__cdecl*)(void* handle);
    using FnEngProcessGeometry = auradsp_status(__cdecl*)(
        void* handle, const float* in, float* out, int frames,
        const auradsp_geometry* expected);
    using FnEngRequestGeometry = auradsp_status(__cdecl*)(
        void* handle, int32_t channels, int32_t mode, uint64_t* generation);
    using FnEngGetActiveGeometry = auradsp_status(__cdecl*)(
        void* handle, auradsp_geometry* out);
    using FnEngSetParam = int(__cdecl*)(void* handle, const char* id, const void* value, unsigned int bytes);
    using FnEngGetParam = int(__cdecl*)(void* handle, const char* id, void* outValue, unsigned int bytes);
    // S4：viz 帧读取（频谱回传）。帧结构以引擎公共头为准。
    using FnEngVizRead = uint32_t(__cdecl*)(void* handle, auradsp_viz_frame* out, uint32_t maxFrames);
    // ENG-03（2026-12-22）流边界通知：附加导出，旧引擎 DLL 无此符号
    // 时保持未绑定降级跳过，绝不入装载必备门、不改 ABI 号。
    using FnEngStreamBoundary = auradsp_status(__cdecl*)(void* handle);

    AuraAsioEngineLoader() = default;
    ~AuraAsioEngineLoader() {
        Unload();
    }

    bool Load() {
        if (m_hModule && m_pfnProcessGeometry && m_pfnRequestGeometry &&
            m_pfnGetActiveGeometry)
            return true;

        // 加载纪律沿 2026-11-22 审查 N4 的反劫持本意（候选只许在产品
        // 自己的目录树与系统默认安装根内；无环境变量覆盖、无宿主 EXE
        // 目录、无裸名回落；全落空 → 装载失败、驱动直通 fail-closed），
        // 候选口径按 user 2026-12-02 裁定统一到 auradll::LibraryCandidates
        // （common/DllSearch.h）：① 系统默认安装路径（%ProgramFiles%
        // 推导，不再写死 C:\ 字面量）→ ② App 同目录（本驱动住 driver\
        // 时锚点取父级）→ ③ App 同目录下的 driver\。
        // 旧两候选（驱动同目录 + 写死 Program Files\bin）在便携解压版
        // 布局下全落空、驱动无引擎直通，已于 2026-12-02 定罪废止。
        const std::vector<std::wstring> candidates = auradll::LibraryCandidates(
            auradll::ThisModule(), L"auradsp_engine.dll");

        for (const auto& path : candidates) {
            HMODULE h = LoadLibraryW(path.c_str());
            if (h) {
                auto fnCreate = (FnEngCreate)GetProcAddress(h, "auradsp_create");
                auto fnDestroy = (FnEngDestroy)GetProcAddress(h, "auradsp_destroy");
                auto fnProcessGeometry = (FnEngProcessGeometry)GetProcAddress(
                    h, "auradsp_process_geometry");
                auto fnRequestGeometry = (FnEngRequestGeometry)GetProcAddress(
                    h, "auradsp_request_geometry");
                auto fnGetActiveGeometry = (FnEngGetActiveGeometry)GetProcAddress(
                    h, "auradsp_get_active_geometry");
                auto fnSetParam = (FnEngSetParam)GetProcAddress(h, "auradsp_set_param");
                auto fnGetParam = (FnEngGetParam)GetProcAddress(h, "auradsp_get_param");
                // viz 为可选绑定：缺失只丢频谱回传，不否决引擎装载。
                auto fnVizRead = (FnEngVizRead)GetProcAddress(h, "auradsp_viz_read");
                // ENG-03 流边界同为可选绑定：缺失只丢新流通知，
                // 不否决引擎装载（不入下方必备条件）。
                auto fnStreamBoundary = (FnEngStreamBoundary)GetProcAddress(
                    h, "auradsp_stream_boundary");
                // WIN-49：ABI 强校验（同桥侧 P-028 口径）+ setParam
                // 必备——系统安装的旧引擎优先命中时不得静默装载成
                // 参数永不下发的半瘫引擎，继续试下一候选。
                using FnEngAbi = uint32_t(__cdecl*)();
                auto fnAbi = (FnEngAbi)GetProcAddress(h, "auradsp_abi");
                const bool abiOk = fnAbi && fnAbi() == 2u;

                if (abiOk && fnCreate && fnDestroy && fnProcessGeometry &&
                    fnRequestGeometry && fnGetActiveGeometry && fnSetParam) {
                    m_hModule = h;
                    m_pfnCreate = fnCreate;
                    m_pfnDestroy = fnDestroy;
                    m_pfnProcessGeometry = fnProcessGeometry;
                    m_pfnRequestGeometry = fnRequestGeometry;
                    m_pfnGetActiveGeometry = fnGetActiveGeometry;
                    m_pfnSetParam = fnSetParam;
                    m_pfnGetParam = fnGetParam;
                    m_pfnVizRead = fnVizRead;
                    m_pfnStreamBoundary = fnStreamBoundary;
                    m_loadedPath = path;
                    return true;
                }
                FreeLibrary(h);
            }
        }
        return false;
    }

    void Unload() {
        if (m_hModule) {
            FreeLibrary(m_hModule);
            m_hModule = nullptr;
        }
        m_pfnCreate = nullptr;
        m_pfnDestroy = nullptr;
        m_pfnProcessGeometry = nullptr;
        m_pfnRequestGeometry = nullptr;
        m_pfnGetActiveGeometry = nullptr;
        m_pfnSetParam = nullptr;
        m_pfnGetParam = nullptr;
        m_pfnVizRead = nullptr;
        m_pfnStreamBoundary = nullptr;
        m_loadedPath.clear();
        ResetStringState(nullptr);
    }

    bool IsLoaded() const {
        return m_hModule != nullptr && m_pfnProcessGeometry != nullptr &&
               m_pfnRequestGeometry != nullptr && m_pfnGetActiveGeometry != nullptr;
    }

    const std::wstring& GetLoadedPath() const {
        return m_loadedPath;
    }

    void* CreateEngine(float sampleRate, int maxBlockFrames) {
        if (m_pfnCreate) {
            return m_pfnCreate(sampleRate, maxBlockFrames);
        }
        return nullptr;
    }

    void DestroyEngine(void* handle) {
        if (m_pfnDestroy && handle) {
            m_pfnDestroy(handle);
        }
    }

    // S4：读引擎 viz 帧（频谱/电平）。返回读到的帧数；未绑定
    // 或无帧为 0。
    uint32_t VizRead(void* handle, auradsp_viz_frame* out, uint32_t maxFrames) {
        if (m_pfnVizRead && handle && out) {
            return m_pfnVizRead(handle, out, maxFrames);
        }
        return 0;
    }

    bool HasViz() const { return m_pfnVizRead != nullptr; }

    // ENG-03：新流开始通知（驱动 start 时调用，控制线程）。旧引擎
    // 未绑定或无句柄时跳过并回 E_STATE，调用方忽略即降级为旧行为。
    auradsp_status StreamBoundary(void* handle) {
        if (m_pfnStreamBoundary && handle) {
            return m_pfnStreamBoundary(handle);
        }
        return AURADSP_E_STATE;
    }

    auradsp_status ProcessGeometry(void* handle, const float* in, float* out,
                                   int frames,
                                   const auradsp_geometry* expected) {
        if (m_pfnProcessGeometry && handle) {
            return m_pfnProcessGeometry(handle, in, out, frames, expected);
        }
        return AURADSP_E_STATE;
    }

    auradsp_status RequestGeometry(void* handle, int32_t channels, int32_t mode,
                                   uint64_t* generation) {
        if (m_pfnRequestGeometry && handle) {
            return m_pfnRequestGeometry(handle, channels, mode, generation);
        }
        return AURADSP_E_STATE;
    }

    auradsp_status GetActiveGeometry(void* handle, auradsp_geometry* out) {
        if (m_pfnGetActiveGeometry && handle) {
            return m_pfnGetActiveGeometry(handle, out);
        }
        return AURADSP_E_STATE;
    }

    int SetParam(void* handle, const char* id, const void* value, unsigned int bytes) {
        if (m_pfnSetParam && handle) {
            return m_pfnSetParam(handle, id, value, bytes);
        }
        return -1;
    }

    int GetParam(void* handle, const char* id, void* outValue, unsigned int bytes) {
        if (m_pfnGetParam && handle) {
            return m_pfnGetParam(handle, id, outValue, bytes);
        }
        return -1;
    }

    int ApplyParamsString(void* handle, const char* s) {
        if (!s || !*s || !handle || !m_pfnSetParam) return -1;
        // Sized from the params-block contract cap: a smaller
        // fixed buffer silently truncated long payloads and the
        // tail parameters never reached the DAW-side engine.
        char buf[ASIO_DRIVER_PARAMS_PAYLOAD_CAP + 1] = {0};
        strncpy_s(buf, s, sizeof(buf) - 1);
        int applied = 0;
        char* nextTok = nullptr;
        for (char* tok = strtok_s(buf, ";", &nextTok); tok != nullptr; tok = strtok_s(nullptr, ";", &nextTok)) {
            char* eq = strchr(tok, '=');
            if (!eq || eq == tok) continue;
            *eq = '\0';
            const char* id = tok;
            const char* vs = eq + 1;
            // Geometry is one control-side transaction; legacy setters would
            // publish count/mode separately and make the RT pump guess widths.
            if (strcmp(id, "channels.count") == 0 ||
                strcmp(id, "channels.mode") == 0)
                continue;
            // String-valued parameters must bypass the numeric heuristic
            // below: a comma separated value parsed by atoi() is sent as
            // four bytes, the engine setter rejects it as malformed, and
            // the parameter is dropped without any visible error. The id
            // list mirrors the engine's string carrier set (APO string
            // slots, see ApoParamIndex.h); the invariant
            // loader list superset-of App payload ids subset-of engine
            // carrier set is enforced by test/smoke/smoke_asio_string_params.py.
            if (IsStringParam(id)) {
                if (m_pfnSetParam(handle, id, vs,
                                  (unsigned int)strlen(vs) + 1) == 0)
                    ++applied;
                continue;
            }
            if (strchr(vs, '.') || strchr(vs, 'e') || strchr(vs, 'E')) {
                const float f = (float)atof(vs);
                if (m_pfnSetParam(handle, id, &f, sizeof(float)) == 0) ++applied;
            } else {
                const int32_t iv = (int32_t)atoi(vs);
                if (m_pfnSetParam(handle, id, &iv, sizeof(int32_t)) == 0) ++applied;
            }
        }
        return applied;
    }

    // v4（ENG-14 / RV27-B-05）：应用参数块尾部的定长字符串槽。槽文本是任意 UTF-8
    // （脚本/曲线/文件路径），不走 "id=value;" 分隔载荷。按槽 id 与上次
    // 成功应用值比较，未变化不重发——避免每次数值参数变更都重编译脚本
    // 或重载 IR。失败不记 applied，下一次参数块发布自动重试。
    int ApplyStringSlots(void* handle, uint32_t strMask,
                         const std::string* strings) {
        if (!handle || !m_pfnSetParam || !strings) return -1;
        ResetStringState(handle);
        int applied = 0;
        for (uint32_t s = 0; s < ASIO_DRIVER_PARAMS_STR_SLOT_COUNT; ++s) {
            if (!(strMask & (1u << s))) continue;
            const std::string& text = strings[s];
            if (m_appliedStringValid[s] && m_appliedStrings[s] == text) continue;
            const char* id = kAsioStrSlotIds[s];
            if (m_pfnSetParam(handle, id, text.c_str(),
                              (unsigned int)text.size() + 1) == 0) {
                m_appliedStrings[s] = text;
                m_appliedStringValid[s] = true;
                ++applied;
            }
        }
        return applied;
    }

private:
    void ResetStringState(void* handle) {
        if (handle == m_stringStateHandle) return;
        m_stringStateHandle = handle;
        for (uint32_t s = 0; s < ASIO_DRIVER_PARAMS_STR_SLOT_COUNT; ++s) {
            m_appliedStrings[s].clear();
            m_appliedStringValid[s] = false;
        }
    }

    // String-valued parameter ids carried inside the "id=value;" payload.
    // Arbitrary-text strings (scripts/curves/file paths) travel through the
    // v4 fixed string slots and are applied by ApplyStringSlots instead.
    // Source of truth for the engine side: the string carrier set
    // (APO string slots in 03_system_apo/ApoParamIndex.h plus custom text
    // params). Add an id here whenever the App starts mirroring that string
    // into the ASIO payload - the contract smoke fails otherwise.
    // Kept as a function-local table: MSVC rejects a class member array
    // with an in-class initializer (C2864/C2070) on this project's
    // language level.
    static bool IsStringParam(const char* id) {
        // P2 真多段：56 段压限参数压成一条逗号分隔的紧凑文本通道。若落到下面
        // 的数值启发式，atof 只会取到第一个数并以 4 字节 float 下发，引擎
        // set_comp_bandpack 必然判 E_PARAM，ASIO 后端的多段参数全部静默丢失
        // （2026-12-18 审查 H-1）。
        // 注意：本表由 smoke_asio_string_params.py 的 quoted_ids 逐字解析，
        // 数组体内不要再写带双引号的说明文字（会被当成 id）。
        static const char* const kStringParamIds[] = {
            "graph.order",
            "comp.bandpack",
        };
        for (size_t i = 0;
             i < sizeof(kStringParamIds) / sizeof(kStringParamIds[0]); ++i) {
            if (strcmp(id, kStringParamIds[i]) == 0) return true;
        }
        return false;
    }

    HMODULE m_hModule = nullptr;
    std::wstring m_loadedPath;
    FnEngCreate m_pfnCreate = nullptr;
    FnEngDestroy m_pfnDestroy = nullptr;
    FnEngProcessGeometry m_pfnProcessGeometry = nullptr;
    FnEngRequestGeometry m_pfnRequestGeometry = nullptr;
    FnEngGetActiveGeometry m_pfnGetActiveGeometry = nullptr;
    FnEngSetParam m_pfnSetParam = nullptr;
    FnEngGetParam m_pfnGetParam = nullptr;
    FnEngVizRead m_pfnVizRead = nullptr;
    FnEngStreamBoundary m_pfnStreamBoundary = nullptr;
    void* m_stringStateHandle = nullptr;
    std::string m_appliedStrings[ASIO_DRIVER_PARAMS_STR_SLOT_COUNT];
    bool m_appliedStringValid[ASIO_DRIVER_PARAMS_STR_SLOT_COUNT] = {};
};
