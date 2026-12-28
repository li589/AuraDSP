// seh_engine_guard_test.cpp — WIN-04 SEH 守卫单测。
//
// 注入故障：函数指针指向故意触发访问违例的实现，验证 aura_seh 包装
// 返回 -1 而不是杀掉进程；正常/失败路径返回 1/0。驱动无关，CI 可跑。
#include <cstdio>
#include <cstring>

#include "SehEngineGuard.h"

namespace {

int g_sink = 0;

__declspec(noinline) void FaultNow() {
    volatile int* p = nullptr;
    *p = 1;
}

void __cdecl ProcessOk(void*, const float*, float*, int) {}
int __cdecl ProcessGeometryOk(void*, const float*, float*, int,
                              const auradsp_geometry*) {
    return AURADSP_OK;
}
int __cdecl ProcessGeometryErr(void*, const float*, float*, int,
                               const auradsp_geometry*) {
    return AURADSP_E_PARAM;
}
int __cdecl ProcessGeometryFault(void*, const float*, float*, int,
                                 const auradsp_geometry*) {
    FaultNow();
    return AURADSP_OK;
}
int __cdecl GetActiveOk(void*, auradsp_geometry* out) {
    if (out) out->channels = 2;
    return AURADSP_OK;
}
int __cdecl GetActiveFault(void*, auradsp_geometry*) {
    FaultNow();
    return AURADSP_OK;
}
auradsp_status __cdecl GetActiveStatusOk(void*, auradsp_geometry* out) {
    if (out) out->channels = 2;
    return AURADSP_OK;
}
auradsp_status __cdecl GetActiveStatusFault(void*, auradsp_geometry*) {
    FaultNow();
    return AURADSP_OK;
}
int __cdecl SetParamOk(void*, const char*, const void*, unsigned int) {
    return 0;
}
int __cdecl SetParamErr(void*, const char*, const void*, unsigned int) {
    return -1;
}
int __cdecl SetParamFault(void*, const char*, const void*, unsigned int) {
    FaultNow();
    return 0;
}
int __cdecl GetParamOk(void*, const char*, void*, unsigned int) {
    return 0;
}
int __cdecl GetParamFault(void*, const char*, void*, unsigned int) {
    FaultNow();
    return 0;
}
int __cdecl VizReadOk(void*, void*, int) { return 3; }
int __cdecl VizReadFault(void*, void*, int) {
    FaultNow();
    return 0;
}
unsigned int __cdecl PcmReadOk(void*, float*, unsigned int) { return 7; }
unsigned int __cdecl PcmReadFault(void*, float*, unsigned int) {
    FaultNow();
    return 0;
}
void __cdecl DestroyOk(void*) {}
void __cdecl DestroyFault(void*) { FaultNow(); }

int g_fail = 0;

void Check(const char* name, bool ok) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++g_fail;
}

}  // namespace

int main() {
    float in[4] = {};
    float out[4] = {};
    auradsp_geometry geo{1, 2, 0};

    Check("ProcessGeometry ok -> 1",
          aura_seh::ProcessGeometry(ProcessGeometryOk, nullptr, in, out, 4,
                                    &geo) == 1);
    Check("ProcessGeometry error -> 0",
          aura_seh::ProcessGeometry(ProcessGeometryErr, nullptr, in, out, 4,
                                    &geo) == 0);
    Check("ProcessGeometry fault -> -1",
          aura_seh::ProcessGeometry(ProcessGeometryFault, nullptr, in, out, 4,
                                    &geo) == -1);
    Check("Process ok -> 1",
          aura_seh::Process(ProcessOk, nullptr, in, out, 4) == 1);
    Check("GetActiveGeometry ok -> 1",
          aura_seh::GetActiveGeometry(GetActiveOk, nullptr, &geo) == 1);
    Check("GetActiveGeometry fault -> -1",
          aura_seh::GetActiveGeometry(GetActiveFault, nullptr, &geo) == -1);
    Check("GetActiveGeometry(status) ok -> 1",
          aura_seh::GetActiveGeometry(GetActiveStatusOk, nullptr, &geo) == 1);
    Check("GetActiveGeometry(status) fault -> -1",
          aura_seh::GetActiveGeometry(GetActiveStatusFault, nullptr, &geo) == -1);
    Check("SetParam ok -> 1",
          aura_seh::SetParam(SetParamOk, nullptr, "x", &g_sink, 4) == 1);
    Check("SetParam error -> 0",
          aura_seh::SetParam(SetParamErr, nullptr, "x", &g_sink, 4) == 0);
    Check("SetParam fault -> -1",
          aura_seh::SetParam(SetParamFault, nullptr, "x", &g_sink, 4) == -1);
    Check("GetParam ok -> 1",
          aura_seh::GetParam(GetParamOk, nullptr, "x", &g_sink, 4) == 1);
    Check("GetParam fault -> -1",
          aura_seh::GetParam(GetParamFault, nullptr, "x", &g_sink, 4) == -1);
    Check("VizRead ok -> 3", aura_seh::VizRead(VizReadOk, nullptr, &g_sink, 1) == 3);
    Check("VizRead fault -> -1",
          aura_seh::VizRead(VizReadFault, nullptr, &g_sink, 1) == -1);
    Check("PcmRead ok -> 7",
          aura_seh::PcmRead(PcmReadOk, nullptr, out, 4) == 7);
    Check("PcmRead fault -> -1",
          aura_seh::PcmRead(PcmReadFault, nullptr, out, 4) == -1);
    Check("Destroy ok -> 1", aura_seh::Destroy(DestroyOk, nullptr) == 1);
    Check("Destroy fault -> -1", aura_seh::Destroy(DestroyFault, nullptr) == -1);
    Check("guard remains usable after fault",
          aura_seh::ProcessGeometry(ProcessGeometryOk, nullptr, in, out, 4,
                                    &geo) == 1);

    std::printf("seh_engine_guard_test: %s (%d failures)\n",
                g_fail == 0 ? "PASS" : "FAIL", g_fail);
    return g_fail == 0 ? 0 : 1;
}
