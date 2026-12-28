// A-10 测试夹具：DllMain 内延迟 800ms，用于验证可信加载期间
// 共享读句柄锁定会拒绝替换/重命名/删除，而 LoadLibraryExW 仍能完成。
#include <windows.h>

BOOL APIENTRY DllMain(HMODULE, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) Sleep(800);
    return TRUE;
}

extern "C" __declspec(dllexport) int auradsp_slow_dll_marker() {
    return 1;
}
