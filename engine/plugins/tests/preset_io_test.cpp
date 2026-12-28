// PLG-55（2026-12-28）：预设原子写单测——唯一临时名、fsync 成功路径、
// 写失败不覆盖目标、commitTmpFile 覆盖并清理 tmp。
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <set>
#include <string>

#include "plugins/preset_io.h"

namespace fs = std::filesystem;

static int g_fail = 0;

static void check(bool cond, const char* name) {
    if (!cond) {
        std::fprintf(stderr, "FAIL: %s\n", name);
        ++g_fail;
    }
}

static std::string readAll(const fs::path& p) {
    std::ifstream ifs(p, std::ios::binary);
    return std::string((std::istreambuf_iterator<char>(ifs)),
                       std::istreambuf_iterator<char>());
}

static int countTmpLeftovers(const fs::path& dir, const std::string& base) {
    int n = 0;
    for (const auto& e : fs::directory_iterator(dir)) {
        const std::string name = e.path().filename().string();
        if (name.rfind(base + ".tmp.", 0) == 0) ++n;
    }
    return n;
}

int main() {
    const fs::path dir = fs::temp_directory_path() /
        ("auradsp_preset_io_test_" + std::to_string(static_cast<long long>(
            std::chrono::steady_clock::now().time_since_epoch().count())));
    std::error_code ec;
    fs::create_directories(dir, ec);
    check(!ec, "create temp dir");

    const std::string target = (dir / "preset.bin").string();
    std::set<std::string> names;
    for (int i = 0; i < 64; ++i) names.insert(auradsp::preset_io::tmpPathFor(target));
    check(names.size() == 64, "tmpPathFor unique per call");
    check(*names.begin() != target + ".tmp", "tmpPathFor not fixed .tmp");

    check(auradsp::preset_io::writeFileAtomic(
              target, [](std::ofstream& ofs) {
                  ofs << "hello";
                  return ofs.good();
              }),
          "writeFileAtomic success");
    check(readAll(target) == "hello", "target content written");
    check(countTmpLeftovers(dir, "preset.bin") == 0, "no tmp leftover on success");

    check(!auradsp::preset_io::writeFileAtomic(
              target, [](std::ofstream& ofs) {
                  ofs << "partial";
                  return false;
              }),
          "writeFileAtomic failure reported");
    check(readAll(target) == "hello", "failed write keeps old target");
    check(countTmpLeftovers(dir, "preset.bin") == 0, "no tmp leftover on failure");

    const std::string tmp = auradsp::preset_io::tmpPathFor(target);
    {
        std::ofstream ofs(tmp, std::ios::binary | std::ios::trunc);
        ofs << "committed";
    }
    check(auradsp::preset_io::syncFile(tmp), "syncFile on existing tmp");
    check(auradsp::preset_io::commitTmpFile(tmp, target), "commitTmpFile success");
    check(readAll(target) == "committed", "commitTmpFile replaced target");
    check(!fs::exists(tmp), "commitTmpFile removed tmp");
    check(!auradsp::preset_io::syncFile((dir / "missing.bin").string()),
          "syncFile missing returns false");

    fs::remove_all(dir, ec);
    if (g_fail) return 1;
    std::puts("preset_io atomic write: unique tmp + fsync + commit");
    return 0;
}
