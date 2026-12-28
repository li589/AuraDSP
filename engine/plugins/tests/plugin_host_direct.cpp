#include <windows.h>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <thread>
#include "platform/port/module.h"
#include "plugin_host.h"
#include "win32_util.h"

// 实时落盘。默认 std::cout 重定向到文件时是全缓冲，进程若被超时杀掉，
// 缓冲区内容全部丢失——日志会停在最后一个 flush 点，把真正的卡点掩盖成
// "上一步之后就没输出"。诊断死锁时这是假根因的常见来源。
namespace {

using Clock = std::chrono::steady_clock;

Clock::time_point g_stageStart = Clock::now();

// 打印阶段耗时，便于把"卡住"精确定位到某一次调用而不是某个大步骤。
void stage(const char* what) {
    auto now = Clock::now();
    auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(now - g_stageStart).count();
    std::cout << "[t+" << ms << "ms] " << what << std::endl;
    g_stageStart = now;
}

uint64_t filetimeToUs(const FILETIME& ft) {
    ULARGE_INTEGER u{};
    u.LowPart = ft.dwLowDateTime;
    u.HighPart = ft.dwHighDateTime;
    return u.QuadPart / 10ULL;
}

bool statTrustPath(const std::string& path, uint64_t& size, uint64_t& modifiedUs,
                   uint64_t& changedUs, uint32_t& mode, bool& isDir) {
    WIN32_FILE_ATTRIBUTE_DATA data{};
    const std::wstring wide = auradsp::utf8ToWide(path);
    if (!GetFileAttributesExW(wide.c_str(), GetFileExInfoStandard, &data)) return false;
    isDir = (data.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
    size = (static_cast<uint64_t>(data.nFileSizeHigh) << 32) |
           static_cast<uint64_t>(data.nFileSizeLow);
    modifiedUs = filetimeToUs(data.ftLastWriteTime);
    changedUs = filetimeToUs(data.ftCreationTime);
    mode = isDir ? 040777u : 0100666u;
    return true;
}

bool makeTrustedIdentity(const std::string& resolved, const std::string& binary,
                         auradsp::platform::ModuleTrustedIdentity& out) {
    uint64_t size = 0, modifiedUs = 0, changedUs = 0;
    uint32_t mode = 0;
    bool isDir = false;
    if (!statTrustPath(resolved, size, modifiedUs, changedUs, mode, isDir)) return false;
    out.resolvedPath = resolved;
    out.isDirectory = isDir;
    out.size = size;
    out.modifiedUs = modifiedUs;
    out.changedUs = changedUs;
    out.mode = mode;
    if (isDir) {
        if (binary.empty()) {
            out.binaryPath.clear();
            out.hasBinary = false;
            return true;
        }
        uint64_t bsize = 0, bmodifiedUs = 0, bchangedUs = 0;
        uint32_t bmode = 0;
        bool bdir = false;
        if (!statTrustPath(binary, bsize, bmodifiedUs, bchangedUs, bmode, bdir) || bdir) {
            return false;
        }
        out.binaryPath = binary;
        out.hasBinary = true;
        out.binarySize = bsize;
        out.binaryModifiedUs = bmodifiedUs;
        out.binaryChangedUs = bchangedUs;
        out.binaryMode = bmode;
    } else {
        out.binaryPath = resolved;
        out.hasBinary = true;
        out.binarySize = size;
        out.binaryModifiedUs = modifiedUs;
        out.binaryChangedUs = changedUs;
        out.binaryMode = mode;
    }
    return true;
}

int runModuleTrustTests() {
    int failures = 0;
    auto check = [&](bool cond, const char* what) {
        std::cout << (cond ? "PASS " : "FAIL ") << what << std::endl;
        if (!cond) ++failures;
    };
    wchar_t tmp[MAX_PATH] = {};
    GetTempPathW(MAX_PATH, tmp);
    const std::wstring dirW = std::wstring(tmp) +
        L"auradsp_trust_test_" + std::to_wstring(GetCurrentProcessId());
    std::error_code ec;
    std::filesystem::remove_all(dirW, ec);
    std::filesystem::create_directories(dirW, ec);
    const std::string dir = auradsp::wideToUtf8(dirW);
    wchar_t sys[MAX_PATH] = {};
    GetSystemDirectoryW(sys, MAX_PATH);
    const std::wstring versionW = std::wstring(sys) + L"\\version.dll";
    const std::string plain = dir + "\\plain.dll";
    std::filesystem::copy_file(versionW, auradsp::utf8ToWide(plain),
                               std::filesystem::copy_options::overwrite_existing, ec);
    check(!ec, "fixture copy version.dll");

    auradsp::platform::ModuleLoadToken h = auradsp::platform::module_open_utf8(plain.c_str());
    check(auradsp::platform::module_token_valid(h), "untrusted load still works");
    if (h) auradsp::platform::module_release(h);

    auradsp::platform::ModuleTrustedIdentity id;
    check(makeTrustedIdentity(plain, "", id), "make file identity");
    {
        auradsp::platform::ScopedModuleTrust guard(&id);
        h = auradsp::platform::module_open_utf8(plain.c_str());
    }
    check(auradsp::platform::module_token_valid(h), "trusted file load succeeds");
    if (h) auradsp::platform::module_release(h);

    const std::string tampered = dir + "\\tampered.dll";
    std::filesystem::copy_file(versionW, auradsp::utf8ToWide(tampered),
                               std::filesystem::copy_options::overwrite_existing, ec);
    check(makeTrustedIdentity(tampered, "", id), "make tampered identity");
    {
        std::ofstream f(auradsp::utf8ToWide(tampered), std::ios::binary | std::ios::app);
        f.put('x');
    }
    {
        auradsp::platform::ScopedModuleTrust guard(&id);
        h = auradsp::platform::module_open_utf8(tampered.c_str());
    }
    check(!h, "tampered file rejected");
    check(std::string(auradsp::platform::module_last_error_text())
              .find("trusted plugin identity check failed") != std::string::npos,
          "tampered error text");

    check(makeTrustedIdentity(plain, "", id), "remake file identity");
    {
        auradsp::platform::ScopedModuleTrust guard(&id);
        h = auradsp::platform::module_open_utf8(tampered.c_str());
    }
    check(!h, "path mismatch rejected");

    const std::string bundle = dir + "\\Bundle.vst3";
    const std::string innerDir = bundle + "\\Contents\\x86_64-win";
    std::filesystem::create_directories(auradsp::utf8ToWide(innerDir), ec);
    const std::string inner = innerDir + "\\Bundle.vst3";
    std::filesystem::copy_file(versionW, auradsp::utf8ToWide(inner),
                               std::filesystem::copy_options::overwrite_existing, ec);
    auradsp::platform::ModuleTrustedIdentity bundleId;
    check(makeTrustedIdentity(bundle, inner, bundleId), "make bundle identity");
    {
        auradsp::platform::ScopedModuleTrust guard(&bundleId);
        h = auradsp::platform::module_open_utf8(inner.c_str());
    }
    check(auradsp::platform::module_token_valid(h), "trusted bundle load succeeds");
    if (h) auradsp::platform::module_release(h);

    {
        std::ofstream f(auradsp::utf8ToWide(inner), std::ios::binary | std::ios::app);
        f.put('x');
    }
    {
        auradsp::platform::ScopedModuleTrust guard(&bundleId);
        h = auradsp::platform::module_open_utf8(inner.c_str());
    }
    check(!h, "tampered bundle binary rejected");

    const std::string emptyBundle = dir + "\\Empty.vst3";
    std::filesystem::create_directories(auradsp::utf8ToWide(emptyBundle), ec);
    auradsp::platform::ModuleTrustedIdentity emptyId;
    check(makeTrustedIdentity(emptyBundle, "", emptyId), "make empty bundle identity");
    {
        auradsp::platform::ScopedModuleTrust guard(&emptyId);
        h = auradsp::platform::module_open_utf8(
            (emptyBundle + "\\Contents\\x86_64-win\\Empty.vst3").c_str());
    }
    check(!h, "bundle without binary rejected");

    // 句柄锁定：DllMain 延迟 800ms，加载期间尝试写入/重命名/删除必须被拒。
    wchar_t exePath[MAX_PATH] = {};
    GetModuleFileNameW(nullptr, exePath, MAX_PATH);
    const std::wstring slowFixture = (std::filesystem::path(exePath).parent_path() /
        L"auradsp_test_slow_dll" / L"SlowDll.dll").wstring();
    const std::string slow = dir + "\\SlowDll.dll";
    std::filesystem::copy_file(slowFixture, auradsp::utf8ToWide(slow),
                               std::filesystem::copy_options::overwrite_existing, ec);
    check(!ec, "fixture copy SlowDll.dll");
    auradsp::platform::ModuleTrustedIdentity slowId;
    check(makeTrustedIdentity(slow, "", slowId), "make slow identity");
    std::atomic<bool> slowLoaded{false};
    std::thread loader([&] {
        auradsp::platform::ScopedModuleTrust guard(&slowId);
        auradsp::platform::ModuleLoadToken m = auradsp::platform::module_open_utf8(slow.c_str());
        slowLoaded.store(auradsp::platform::module_token_valid(m));
        if (m) auradsp::platform::module_release(m);
    });
    Sleep(250);
    bool writeDenied = false;
    {
        std::ofstream f(auradsp::utf8ToWide(slow), std::ios::binary | std::ios::app);
        writeDenied = !f.is_open();
        if (f.is_open()) {
            f.put('x');
            writeDenied = !f.good();
        }
    }
    std::error_code renameEc;
    std::filesystem::rename(auradsp::utf8ToWide(slow),
                            auradsp::utf8ToWide(slow + ".moved"), renameEc);
    std::error_code deleteEc;
    std::filesystem::remove(auradsp::utf8ToWide(slow), deleteEc);
    loader.join();
    check(slowLoaded.load(), "slow trusted load succeeds");
    check(writeDenied, "handle lock blocks write during load");
    check(renameEc.value() != 0, "handle lock blocks rename during load");
    check(deleteEc.value() != 0, "handle lock blocks delete during load");

    // PLG-60：按次加载 token/所有权 API 行为测试。
    {
        auradsp::platform::ModuleLoadToken t1 =
            auradsp::platform::module_open_utf8(slow.c_str());
        auradsp::platform::ModuleLoadToken t2 =
            auradsp::platform::module_open_utf8(slow.c_str());
        check(auradsp::platform::module_token_valid(t1) &&
                  auradsp::platform::module_token_valid(t2),
              "token: two loads succeed");
        check(auradsp::platform::module_handle(t1) ==
                  auradsp::platform::module_handle(t2),
              "token: same image shares handle");
        auradsp::platform::module_mark_abandoned(t1);
        check(auradsp::platform::module_is_abandoned(t1) &&
                  !auradsp::platform::module_is_abandoned(t2),
              "token: abandon is per-load");
        check(auradsp::platform::module_release(t1) ==
                  auradsp::platform::ModuleReleaseOutcome::Abandoned,
              "token: abandoned release leaks");
        check(auradsp::platform::module_release(t2) ==
                  auradsp::platform::ModuleReleaseOutcome::Closed,
              "token: close release returns its own ref");
        check(auradsp::platform::module_release(t1) ==
                  auradsp::platform::ModuleReleaseOutcome::Invalid,
              "token: double release invalid");
        check(auradsp::platform::module_symbol(t1, "DllMain") == nullptr,
              "token: released token symbol rejected");
        check(GetModuleHandleW(L"SlowDll.dll") != nullptr,
              "token: abandoned image stays loaded");
    }
    {
        const std::string tokenClose = dir + "\\TokenClose.dll";
        std::filesystem::copy_file(slowFixture, auradsp::utf8ToWide(tokenClose),
                                   std::filesystem::copy_options::overwrite_existing, ec);
        check(!ec, "fixture copy TokenClose.dll");
        auradsp::platform::ModuleLoadToken tc =
            auradsp::platform::module_open_utf8(tokenClose.c_str());
        check(auradsp::platform::module_token_valid(tc),
              "token: close load succeeds");
        check(auradsp::platform::module_release(tc) ==
                  auradsp::platform::ModuleReleaseOutcome::Closed,
              "token: default release closes");
        check(GetModuleHandleW(L"TokenClose.dll") == nullptr,
              "token: closed image unloaded");
    }

    std::filesystem::remove_all(dirW, ec);
    return failures;
}

} // namespace

int main(int argc, char** argv) {
    std::cout << std::unitbuf; // 每条输出立即 flush，避免缓冲区吞掉卡点现场
    if (argc > 1 && std::string(argv[1]) == "--trust-test") {
        return runModuleTrustTests() == 0 ? 0 : 1;
    }
    OleInitialize(NULL);
    std::cout << "Starting diagnostic test..." << std::endl;
    auradsp::PluginHostManager mgr;

    // B3 验收点名（docs/插件模块深度改良方案-2026-10-12.md §5/§6）：
    // 用户反馈的三个问题插件 × open → 交互 → close → unload 全生命周期。
    struct TestCase {
        const char* path;
        auradsp::PluginFormat fmt;
        const char* id;
    };

    TestCase cases[] = {
        {"C:\\Program Files\\Common Files\\VST3\\Antares\\Auto-Tune EFX+.vst3", auradsp::PluginFormat::VST3, ""},
        {"C:\\Program Files\\Common Files\\VST3\\ConvologyXT_64.vst3", auradsp::PluginFormat::VST3, ""},
        {"C:\\Program Files\\Common Files\\CLAP\\KV-Element-FX.clap", auradsp::PluginFormat::CLAP, "net.kushview.ElementFX"},
    };

    // argv[1] = 每个插件的加载-卸载循环次数（B3-④ 连跑验证），默认 1。
    int iterations = 1;
    if (argc > 1) {
        iterations = std::atoi(argv[1]);
        if (iterations < 1) iterations = 1;
    }
    std::cout << "iterations per plugin: " << iterations << std::endl;
    int failures = 0;  // PLG-17: FAIL must reach the exit code

    for (const auto& tc : cases) {
        std::cout << "\n----------------------------------------" << std::endl;
        std::cout << "Testing plugin: " << tc.path << std::endl;
        std::vector<auradsp::PluginMetadata> metaList;
        auradsp::PluginScanner::queryMetadata(tc.path, tc.fmt, metaList);
        for (const auto& m : metaList) {
            std::cout << "  Meta Class: " << m.name << " CID: " << m.id << " category: " << m.category << std::endl;
        }

        std::string targetId = tc.id;
        if (targetId.empty() && !metaList.empty()) targetId = metaList[0].id;
        std::cout << "Target ID: " << targetId << std::endl;

        for (int iter = 0; iter < iterations; ++iter) {
            if (iterations > 1) {
                std::cout << "\n  ---- iteration " << (iter + 1) << "/" << iterations << " ----" << std::endl;
            }
            stage("loadPluginSlot");
            bool loadOk = mgr.loadPluginSlot(0, tc.path, targetId, 48000.0, 1024);
            stage("loadPluginSlot done");
            std::cout << "Final mgr.loadPluginSlot returned: " << loadOk << std::endl;
            if (loadOk) {
                stage("showEditorSlot");
                bool edOk = mgr.showEditorSlot(0);
                stage("showEditorSlot done");
                std::cout << "Final mgr.showEditorSlot returned: " << edOk << std::endl;
                std::cout << "isEditorOpen: " << mgr.isEditorOpenSlot(0) << std::endl;

                Sleep(500);

                stage("closeEditorSlot");
                mgr.closeEditorSlot(0);
                stage("closeEditorSlot done");
                std::cout << "isEditorOpen after close: " << mgr.isEditorOpenSlot(0) << std::endl;

                stage("unloadPluginSlot");
                mgr.unloadPluginSlot(0);
                stage("unloadPluginSlot done");
            } else {
                // 加载失败也要卸载清理，保持迭代间状态干净
                mgr.unloadPluginSlot(0);
            }
        }
    }

    // C1（2026-10-12）：多槽挂载同一插件——共享泵线程（ModulePumpThread）验证。
    // argv[2] == "dualslot" 时执行。场景：
    //   ① 同路径同时挂槽 0/1（LoadLibrary 同模块 → 两条实例共享一条泵线程）
    //   ② 两个编辑器同时打开（标题必须可区分，见 Dart 侧槽位号）
    //   ③ 关掉槽 0 编辑器 → 槽 1 编辑器必须仍然存活可交互
    //   ④ 开着编辑器卸载槽 0 → 槽 1 不受影响
    //   ⑤ 卸载槽 1（最后一实例）→ 泵线程才停，DLL 才卸载
    // B3 之前每实例一条线程，② 即 JUCE MessageManager 死锁；共享泵下应全绿。
    if (argc > 2 && std::string(argv[2]) == "dualslot") {
        std::cout << "\n===== C1 dual-slot same-plugin test =====" << std::endl;
        struct DualCase { const char* path; auradsp::PluginFormat fmt; const char* id; };
        DualCase duals[] = {
            {"C:\\Program Files\\Common Files\\VST3\\Antares\\Auto-Tune EFX+.vst3", auradsp::PluginFormat::VST3, ""},
            {"C:\\Program Files\\Common Files\\CLAP\\KV-Element-FX.clap", auradsp::PluginFormat::CLAP, "net.kushview.ElementFX"},
        };
        for (const auto& tc : duals) {
            std::cout << "\n---- dual-slot: " << tc.path << " ----" << std::endl;
            std::vector<auradsp::PluginMetadata> metaList;
            auradsp::PluginScanner::queryMetadata(tc.path, tc.fmt, metaList);
            if (metaList.empty()) {
                std::cout << "SKIP: plugin not present" << std::endl;
                continue;
            }
            std::string targetId = tc.id;
            if (targetId.empty()) targetId = metaList[0].id;

            stage("load slot0");
            bool ok0 = mgr.loadPluginSlot(0, tc.path, targetId, 48000.0, 1024);
            stage("load slot1");
            bool ok1 = mgr.loadPluginSlot(1, tc.path, targetId, 48000.0, 1024);
            std::cout << "slot0 load=" << ok0 << " slot1 load=" << ok1 << std::endl;
            if (!ok0 || !ok1) {
                mgr.unloadPluginSlot(0);
                mgr.unloadPluginSlot(1);
                std::cout << "FAIL: dual load" << std::endl; ++failures;
                continue;
            }

            stage("show editor slot0");
            bool e0 = mgr.showEditorSlot(0, "C1-Dual Slot 1");
            stage("show editor slot1");
            bool e1 = mgr.showEditorSlot(1, "C1-Dual Slot 2");
            std::cout << "editor0=" << e0 << " editor1=" << e1
                      << " open0=" << mgr.isEditorOpenSlot(0)
                      << " open1=" << mgr.isEditorOpenSlot(1) << std::endl;
            if (!e0 || !e1 || !mgr.isEditorOpenSlot(0) || !mgr.isEditorOpenSlot(1)) {
                std::cout << "FAIL: dual editors" << std::endl; ++failures;
            }
            Sleep(500);

            stage("close editor slot0");
            mgr.closeEditorSlot(0);
            std::cout << "after close: open0=" << mgr.isEditorOpenSlot(0)
                      << " open1=" << mgr.isEditorOpenSlot(1) << std::endl;
            if (mgr.isEditorOpenSlot(0) || !mgr.isEditorOpenSlot(1)) {
                std::cout << "FAIL: slot1 editor must survive slot0 close" << std::endl; ++failures;
            }
            Sleep(300);

            stage("unload slot0 with slot1 editor open");
            mgr.unloadPluginSlot(0);
            std::cout << "after unload0: open1=" << mgr.isEditorOpenSlot(1) << std::endl;
            if (!mgr.isEditorOpenSlot(1)) {
                std::cout << "FAIL: slot1 editor must survive slot0 unload" << std::endl; ++failures;
            }
            Sleep(300);

            stage("close editor slot1");
            mgr.closeEditorSlot(1);
            stage("unload slot1 (last instance)");
            mgr.unloadPluginSlot(1);
            std::cout << "dual-slot case complete: " << tc.path << std::endl;
        }
        stage("dual-slot test done");
    }
    stage("all cases done");
    return failures == 0 ? 0 : 1;
}
