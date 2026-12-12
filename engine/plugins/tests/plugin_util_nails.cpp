// Minimal nails for PLG-24/63/74 (no CMake seam in this partition;
// build standalone: g++ -std=c++20 -I engine/plugins -I engine/plugins/driver
//   -I engine/plugins/platform/posix plugin_util_nails.cpp
//   ../driver/plugin_json.cpp -o /tmp/nails && /tmp/nails)
#include "delay_line.h"
#include "plugin_json.h"
#include "win32_util.h"
#include <chrono>
#include <cstdio>
#include <cstring>
#include <thread>
using namespace auradsp;
static int fails = 0;
#define CHECK(cond, msg) do { if (!(cond)) { std::printf("FAIL %s\n", msg); ++fails; } } while (0)
int main() {
    // PLG-24: delay 0 records history; later delay replays current audio.
    MultiDelayLine d; d.prepare(16); d.setDelay(0);
    float buf[4] = {1, 2, 3, 4};
    d.process(buf, 4, 1, 1);
    CHECK(buf[0]==1 && buf[3]==4, "delay0 passthrough");
    d.setDelay(2);
    float buf2[4] = {5, 6, 7, 8};
    d.process(buf2, 4, 1, 1);
    CHECK(buf2[0]==3 && buf2[1]==4 && buf2[2]==5 && buf2[3]==6, "history replay");
    // PLG-63: invalid UTF-8 -> \ufffd, valid passes, control hex not sticky.
    std::string bad = "a\xff\x01\xe4\xb8\xad\"b";
    std::string esc = escapeJsonString(bad);
    CHECK(esc.find("\\ufffd") != std::string::npos, "json fffd");
    CHECK(esc.find("\xe4\xb8\xad") != std::string::npos, "json valid utf8");
    CHECK(esc.find("\\u0001") != std::string::npos, "json control");
    CHECK(esc.find("\\\"") != std::string::npos, "json quote");
    // PLG-74: Sleep really sleeps; thread ids distinct/nonzero; UTF strict.
    auto t0 = std::chrono::steady_clock::now();
    Sleep(30);
    auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - t0).count();
    CHECK(ms >= 25, "Sleep duration");
    DWORD mainId = GetCurrentThreadId();
    DWORD otherId = 0;
    std::thread th([&]{ otherId = GetCurrentThreadId(); }); th.join();
    CHECK(mainId != 0 && otherId != 0 && mainId != otherId, "thread ids");
    std::wstring w = utf8ToWide(std::string("a\xc0\x80\xed\xa0\x80z"));
    CHECK(w.size() >= 3 && w[1] == 0xFFFD, "utf8 strict");
    CHECK(wideToUtf8(std::wstring(1, static_cast<wchar_t>(0xD800))) == "\xef\xbf\xbd", "wide surrogate");
    if (fails == 0) std::printf("plugin util nails: ok\n");
    return fails ? 1 : 0;
}
