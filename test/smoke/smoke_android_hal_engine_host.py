# -*- coding: utf-8 -*-
"""效果库引擎包装层的主机行为夹具（2026-12-05 五域审查 T3/T4）。

libauradsp_effect.so 跑在 hal_audio_default 进程内，没有真机就无法直接验证。
AuradspEngine.cpp 只依赖标准库、引擎 C 头和 <android/log.h>，所以可以在主机上
把**真实的包装层源码**接到**真实的引擎产物**上跑：本门禁现场编译并执行它。

  W1 非几何档宽度（1/3/5/7/0/9/负数）、非法采样率/帧数被 open 拒绝，且不留句柄
     （注意语义层次：引擎侧永远拒绝 1/3/5/7——它确实没有这些几何；HAL 层的
     fail-open 是 AidlEffectBase 的事：open 返回 ok 建 PASS_THROUGH 会话，
     断言见 smoke_android_hal_contract.py 的 A11.*）
  W2 立体声打开即钉死 {代号, 2, 0}，块被处理、立体声之外不碰
  W3 channels.count / channels.mode 经命名参数面被拒，其它命名参数照常；端到端：
     经参数面下发 channels.count=6 后继续处理，宽度不变（审查 G3-3 的原始场景）
  W4 句柄上出现外来 pending：宽度不变、守卫区不碰、外来请求不被激活
  W5 不 close 直接重开能返回（T4：修复前在 binder 线程自锁）
  D  差分：两个配置相同的引擎走同一块序列，只给其中一个发布外来 pending，
     逐块输出必须逐位相同——钉死路径对外来 pending 透明（立体声与 4 声道）
  W6 4 声道按全宽处理，外来 2 声道 pending 不把它收窄
  W7 reset() 销毁重建后重新钉死（否则新句柄回到 2 声道，只处理前半）
  W8 close 之后直通；W9 声道参数与打开宽度不符时直通；W10 异址 in/out
  W11 reset 销毁重建后按参数影子重放（BassBoost 增益与 eq.enable 回读不变；
      影子按 id 去重、保留首次出现顺序、只记成功写入；T6）
  W12 未 open / close 后返回 -120 dBFS 静音帧，reset 清掉旧 viz 缓存（T8）
  W13 模式重钉（P1 §4.6）：setGeometryMode(1) 只请求一次几何代、mPinned 跟着换、
      下一块激活 mode=1；非法 mode 保留旧钉；reset 保留用户模式；close 后拒绝
  W14 session.state ABI（P1 §4.8）：定长尺寸/偏移/枚举值钉死
  W17 几何 payload 重钉（RV27 E-04）：spatial.output/channels.layout 经参数面
      成功后 mPinned 换代并在下一块激活；layout=1 被拒且钉不变；reconfigure
      重放影子后重钉；process 与 setNamedParam 并发不撕裂/不越守卫。
  W15 换率重建（P2 §4.4）：reconfigure(96000) 后处理率变、几何代号变、宽度与模式
      不变、影子重放 N==M 且回读一致；非法率与关闭态被拒；reset() 行为不变
      （＝reconfigure(mRate) 薄封装，仍保留模式并重放影子）
  R  反向对照：修复前的调用形态（无期望几何的入口）在 W4 的同一场景下改写守卫区；
     修复前的 4 声道打开方式（不请求几何）留下后半段不处理；R5 是 P2 反向——
     IAudioEngine 的默认实现（＝P2 之前的引擎形态）必须报告"不支持重建"。证明
     两组信号是活的。
     （完整的修复前源码对照已人工做过一次：黑盒 5 场景对 244ae184 全红，含重开挂死）
  W18 A-07 无效参数预设：内容型参数（arbmag.string 等）设置期 E_PARAM 拒绝单独
      记账、不进参数影子；reset/换率重放时计入 replayFailed（N/M 与 failed 一致）；
      同一 id 后续合法写入或空串清除会消掉该记录；空串清除同时删影子旧值，
      convolver.clear / liveprog*.unload 动作不进影子并删除对应持久参数。

白盒说明：夹具用 `#define private public` 直接在引擎句柄上发布外来几何请求——
包装层已经把参数面堵死，没有别的入口能造出这个场景。

用法：python test/smoke/smoke_android_hal_engine_host.py
      （退出码 0 = 全绿；缺引擎产物或编译器时 SKIP）
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import current_platform, find_engine_lib  # noqa: E402

HAL_INCLUDE = os.path.join(ROOT, "core", "android", "hal", "include")
HAL_EFFECT_DIR = os.path.join(ROOT, "core", "android", "hal", "effect")
ENGINE_INCLUDE = os.path.join(ROOT, "engine")
WRAPPER_SOURCE = os.path.join(HAL_EFFECT_DIR, "AuradspEngine.cpp")

COMPILE_SECONDS = 180
RUN_SECONDS = 120
SANITIZER_TOKENS = ("addresssanitizer", "undefinedbehaviorsanitizer", "asan:", "ubsan:",
                    "runtime error:")

# <android/log.h> 垫片：日志落到 stderr。format 用 gnu_printf 方言，%zu 才能过
# -Werror=format（bionic 的 printf 同样支持）。
LOG_SHIM = r'''#pragma once
#include <cstdarg>
#include <cstdio>
inline int hal_test_log(int prio, const char* tag, const char* fmt, ...)
        __attribute__((format(gnu_printf, 3, 4)));
inline int hal_test_log(int prio, const char* tag, const char* fmt, ...) {
    const char* level = prio >= 6 ? "E" : prio == 5 ? "W" : "I";
    std::fprintf(stderr, "[%s %s] ", level, tag);
    va_list ap;
    va_start(ap, fmt);
    const int n = std::vfprintf(stderr, fmt, ap);
    va_end(ap);
    std::fputc('\n', stderr);
    return n;
}
#define __android_log_print(prio, tag, fmt, ...) hal_test_log(prio, tag, fmt, ##__VA_ARGS__)
#define ANDROID_LOG_INFO 4
#define ANDROID_LOG_WARN 5
#define ANDROID_LOG_ERROR 6
'''

FIXTURE = r'''#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <thread>
#include <vector>
/* 白盒：夹具需要直接在引擎句柄上发布外来几何请求（参数面已把它堵死）。 */
#define private public
#include "AuradspEngine.h"
#undef private
/* W16 需要直接向真实句柄的 SPSC 注入旧帧；公共 C ABI 只前置声明了句柄，
 * 而直接包含 engine_internal.h 会与 MinGW 的 pthread typedef 冲突。测试通过
 * 导出的 auradsp_viz_read 消费队列，再用引擎真实处理产生新帧；不复制私有
 * 结构布局。 */

using jamesdsp::registrar::AuradspEngine;
using namespace jamesdsp::registrar;

static int g_fail = 0;
static void check(bool ok, const char* what) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++g_fail;
}

static constexpr size_t kN = 256;
static constexpr float kInput = 0.25f, kGuard = 7.0f;

static std::vector<float> make_buffer(size_t live, size_t total) {
    std::vector<float> b(total, kGuard);
    for (size_t i = 0; i < live; ++i) b[i] = kInput;
    return b;
}
static bool changed(float v) { return std::fabs(v - kInput) > 1e-6f; }
static bool guard_touched(const std::vector<float>& b, size_t start) {
    for (size_t i = start; i < b.size(); ++i)
        if (std::fabs(b[i] - kGuard) > 1e-6f) return true;
    return false;
}
static size_t changed_count(const std::vector<float>& b, size_t n) {
    size_t c = 0;
    for (size_t i = 0; i < n; ++i)
        if (changed(b[i])) ++c;
    return c;
}
/* +6dB 约为 2 倍。默认链对恒定输入有约 0.24% 的稳态偏差，容差取 2%。 */
static bool gained(float v) {
    return std::fabs(v - 2.0f * kInput) <= 0.04f * kInput;
}
static bool set_gain(AuradspEngine& e) {
    const float db = 6.0f;
    return e.setVendorParam(VendorParamId::kPostGainDb, &db, 4);
}
static bool inject_foreign(AuradspEngine& e, int channels) {
    uint64_t gen = 0;
    return auradsp_request_geometry(e.mHandle, channels, 0, &gen) == AURADSP_OK;
}
static int active_channels(AuradspEngine& e) {
    auradsp_geometry g{};
    if (auradsp_get_active_geometry(e.mHandle, &g) != AURADSP_OK) return -1;
    return g.channels;
}

/* 修复前的调用形态（244ae184 的 AuradspEngine::process 去掉增益与诊断）：
 * 无期望几何的入口，任何 pending 都会在下一块被激活。 */
static void pre_fix_process(AuradspEngine& e, float* buf, size_t frames, int channels) {
    if (!e.mHandle || channels != e.mChannels) return;
    auradsp_process(e.mHandle, buf, buf, static_cast<int>(frames));
}

/* 两个配置相同的引擎走同一块序列，只给 b 在第 2 块前发布外来 pending。
 * 钉死路径对外来 pending 必须透明：逐块输出逐位相同，守卫区不碰。
 * post gain 只用于立体声：默认立体声链是直通，要靠增益才看得出「处理了」。
 * 4 声道场景绝不设增益——包装层把增益乘到整段 frames*channels，引擎哪怕只
 * 处理了前一半，后一半也会被改成「已变化」，掩盖宽度问题。 */
static bool differential(int channels, int foreign) {
    AuradspEngine a, b;
    if (!a.open(48000, channels, kN) || !b.open(48000, channels, kN)) return false;
    if (channels == 2 && (!set_gain(a) || !set_gain(b))) return false;
    for (int block = 0; block < 4; ++block) {
        if (block == 1 && !inject_foreign(b, foreign)) return false;
        auto x = make_buffer(kN * channels, kN * 8);
        auto y = make_buffer(kN * channels, kN * 8);
        a.process(x.data(), x.data(), kN, channels);
        b.process(y.data(), y.data(), kN, channels);
        if (std::memcmp(x.data(), y.data(), x.size() * sizeof(float)) != 0) return false;
        if (guard_touched(x, kN * channels) || guard_touched(y, kN * channels)) return false;
    }
    return active_channels(a) == channels && active_channels(b) == channels;
}

int main() {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    AuradspEngine e;

    /* W1：非几何档宽度被拒，失败后不留句柄。 */
    const int bad[] = {1, 3, 5, 7, 0, 9, -2};
    for (int ch : bad) {
        const bool ok = e.open(48000, ch, kN);
        std::printf("%s  W1 open(%dch) rejected, no handle left\n",
                    (!ok && !e.mHandle) ? "PASS" : "FAIL", ch);
        if (ok || e.mHandle) ++g_fail;
    }
    check(!e.open(0, 2, kN) && !e.mHandle, "W1 open(rate=0) rejected, no handle left");
    check(!e.open(48000, 2, 0) && !e.mHandle, "W1 open(frames=0) rejected, no handle left");

    /* W2：立体声打开即钉死。 */
    check(e.open(48000, 2, kN), "W2 open(2ch) ok");
    check(e.mPinned.channels == 2 && e.mPinned.mode == 0 && e.mPinned.generation != 0,
          "W2 pinned to {generation != 0, 2, 0}");
    check(set_gain(e), "W2 post gain +6dB");
    auto buf = make_buffer(kN * 2, kN * 8);
    e.process(buf.data(), buf.data(), kN, 2);
    check(gained(buf[0]), "W2 stereo block processed (0.25 -> ~0.5)");
    check(!guard_touched(buf, kN * 2), "W2 guard beyond stereo untouched");

    /* W3：几何 id 经命名参数面被拒，其它命名参数照常。引擎侧永远拒——
     * channels.mode 的放行路径是 HAL 的 setGeometryMode（W13），不是这里。 */
    int32_t six = 6, zero = 0, one = 1;
    check(!e.setNamedParam("channels.count", &six, 4), "W3 channels.count rejected");
    check(!e.setNamedParam("channels.mode", &one, 4), "W3 channels.mode rejected at engine surface");
    check(e.setNamedParam("bass.enable", &zero, 4), "W3 other named params still accepted");
    /* 审查 G3-3 的端到端场景：会话回放经参数面下发 channels.count=6 后继续处理。 */
    buf = make_buffer(kN * 2, kN * 8);
    e.process(buf.data(), buf.data(), kN, 2);
    check(gained(buf[0]) && !guard_touched(buf, kN * 2),
          "W3 processing width unchanged after channels.count=6 via param surface");

    /* W4：句柄上出现外来 pending，处理宽度不变。 */
    check(inject_foreign(e, 6), "W4 foreign 6ch pending published on handle");
    buf = make_buffer(kN * 2, kN * 8);
    e.process(buf.data(), buf.data(), kN, 2);
    check(gained(buf[0]), "W4 stereo still processed under foreign pending");
    check(!guard_touched(buf, kN * 2), "W4 guard untouched under foreign pending");
    check(active_channels(e) == 2, "W4 foreign pending not activated");

    /* W5：不 close 直接重开能返回（T4）。 */
    check(e.open(48000, 2, kN), "W5 re-open without close returns");
    e.close();

    /* D：差分——外来 pending 对钉死路径透明。 */
    check(differential(2, 6), "D stereo output bit-identical with/without foreign 6ch pending");
    check(differential(4, 2), "D quad output bit-identical with/without foreign 2ch pending");

    /* W6：4 声道全宽处理。L-9 真多声道粘滞路由会把四声道全 0.25 判为真
     * 多声道并走离散链，默认链直通；这里用引擎 input.gain +6dB 让离散链
     * 改写全部 4 个声道槽，若引擎仍按 2 声道处理，后半段逐位保持输入。
     * 用新实例：e 上 W2 设过的增益是包装层自己的状态，close/open 不会清掉。 */
    AuradspEngine q;
    check(q.open(48000, 4, kN), "W6 open(4ch) ok");
    check(q.mPinned.channels == 4, "W6 pinned to 4ch");
    const float inputGainDb = 6.0f;
    check(q.setNamedParam("input.gain", &inputGainDb, 4), "W6 input.gain +6dB set");
    buf = make_buffer(kN * 4, kN * 8);
    q.process(buf.data(), buf.data(), kN, 4);
    check(changed_count(buf, kN * 4) == kN * 4, "W6 quad processed at full width");
    check(!guard_touched(buf, kN * 4), "W6 guard beyond quad untouched");
    check(inject_foreign(q, 2), "W6 foreign 2ch pending published on handle");
    buf = make_buffer(kN * 4, kN * 8);
    q.process(buf.data(), buf.data(), kN, 4);
    check(changed(buf[kN * 4 - 1]), "W6 last quad sample processed under foreign pending");
    check(active_channels(q) == 4, "W6 foreign pending not activated");
    check(!guard_touched(buf, kN * 4), "W6 guard untouched under foreign pending");

    /* W7：reset 重建后重钉。不重钉的话新句柄回到 2 声道，后半段不处理。 */
    check(inject_foreign(q, 6), "W7 foreign 6ch pending published before reset");
    q.reset();
    check(q.mPinned.channels == 4 && q.mPinned.generation != 0, "W7 re-pinned to 4ch after reset");
    buf = make_buffer(kN * 4, kN * 8);
    q.process(buf.data(), buf.data(), kN, 4);
    check(changed_count(buf, kN * 4) == kN * 4, "W7 quad processed at full width after reset");
    check(!guard_touched(buf, kN * 4), "W7 guard untouched after reset");
    check(active_channels(q) == 4, "W7 active geometry is 4ch after reset");

    /* W8：close 之后直通。 */
    q.close();
    check(!q.mHandle, "W8 close clears handle");
    buf = make_buffer(kN * 2, kN * 8);
    q.process(buf.data(), buf.data(), kN, 2);
    check(!changed(buf[0]) && !guard_touched(buf, kN * 2), "W8 closed engine passes through");

    /* W9：声道参数与打开宽度不符 → 直通。 */
    check(e.open(48000, 2, kN) && set_gain(e), "W9 reopen stereo");
    buf = make_buffer(kN * 4, kN * 8);
    e.process(buf.data(), buf.data(), kN, 4);
    check(changed_count(buf, kN * 4) == 0, "W9 channel mismatch passes through");

    /* W10：异址 in/out。调用方契约：缓冲按 frames*channels 个浮点准备。 */
    const auto in = make_buffer(kN * 2, kN * 2);
    auto out = std::vector<float>(kN * 2, kGuard);
    e.process(in.data(), out.data(), kN, 2);
    check(gained(out[0]) && !changed(in[0]), "W10 out-of-line processed, input const");
    const auto in4 = make_buffer(kN * 4, kN * 4);
    auto out4 = std::vector<float>(kN * 4, kGuard);
    e.process(in4.data(), out4.data(), kN, 4);
    bool copied = true;
    for (size_t i = 0; i < kN * 4; ++i) copied = copied && !changed(out4[i]);
    check(copied, "W10 out-of-line channel mismatch copies input");
    e.close();

    /* R：反向对照——修复前的调用形态在同一场景下改写守卫区。 */
    check(e.open(48000, 2, kN) && inject_foreign(e, 6), "R setup: stereo, foreign 6ch pending");
    buf = make_buffer(kN * 2, kN * 8);
    pre_fix_process(e, buf.data(), kN, 2);
    check(guard_touched(buf, kN * 2), "R pre-fix call shape writes beyond stereo (hazard)");
    check(active_channels(e) == 6, "R pre-fix call shape activates the foreign pending");
    e.close();

    /* R2：修复前 open(4ch) 只记宽度、不请求几何，引擎停在 2 声道——4 声道
     * 缓冲的后半段不被处理。证明 W6/W7 的「全宽处理」信号是活的。 */
    check(e.open(48000, 2, kN), "R2 setup: engine left at default stereo geometry");
    e.mChannels = 4;
    buf = make_buffer(kN * 4, kN * 8);
    pre_fix_process(e, buf.data(), kN, 4);
    check(changed_count(buf, kN * 4) != kN * 4,
          "R2 pre-fix call shape leaves the second half of a quad buffer unprocessed");
    e.close();

    /* W11（T6）：reset 销毁重建后按参数影子重放。用可回读的引擎参数做证据：
     * 新实例的 bass.gain 默认 0、eq.enable 默认 0；set 后 reset 仍保留。
     * 影子按 id 去重、就地更新、保留首次出现顺序；失败写入不进影子。 */
    AuradspEngine r;
    check(r.open(48000, 2, kN), "W11 open(2ch) ok");
    {
        float g0 = -1.0f;
        check(r.getVendorParam(VendorParamId::kBassBoostGainDb, &g0, 4) && g0 == 0.0f,
              "W11 bass.gain default 0 before set");
    }
    const float db9 = 9.0f;
    check(r.setVendorParam(VendorParamId::kBassBoostGainDb, &db9, 4), "W11 set bass.gain=9");
    int32_t eqOn = 1;
    check(r.setNamedParam("eq.enable", &eqOn, 4), "W11 set eq.enable=1");
    const float db3 = 3.0f;
    check(r.setVendorParam(VendorParamId::kBassBoostGainDb, &db3, 4),
          "W11 update bass.gain=3 (same id)");
    check(r.mParamShadow.size() == 2 && r.mParamShadow[0].id == "bass.gain" &&
              r.mParamShadow[1].id == "eq.enable",
          "W11 shadow dedupes by id, keeps first-appearance order");
    check(r.mParamShadowBytes == 8, "W11 shadow byte accounting");
    r.reset();
    {
        float g = 0.0f;
        int32_t eq = 0;
        check(r.getVendorParam(VendorParamId::kBassBoostGainDb, &g, 4) && g == db3,
              "W11 bass.gain replayed after reset");
        check(r.getNamedParam("eq.enable", &eq, 4) && eq == 1,
              "W11 eq.enable replayed after reset");
        check(r.mParamShadow.size() == 2, "W11 shadow survives reset");
    }
    check(!r.setNamedParam("no.such.param", &eqOn, 4), "W11 engine rejects unknown param");
    check(r.mParamShadow.size() == 2, "W11 failed param not recorded");
    r.close();

    /* W12（T8）：未 open / close 后返回 -120 dBFS 静音帧；reset 清旧 viz。 */
    AuradspEngine v;
    auradsp_viz_frame idle{};
    check(v.getNamedParam("viz.frame", &idle, sizeof(idle)) && idle.level_l_dbfs == -120.0f &&
              idle.channel_count == 0,
          "W12 constructor fills the floor viz frame before open");
    check(v.mHasViz == false, "W12 no cached viz before open");
    check(v.open(48000, 2, kN), "W12 open(2ch) ok");
    v.mLastViz = idle;
    v.mHasViz = true;
    v.reset();
    check(v.mHasViz == false, "W12 reset clears the cached viz flag");
    v.close();
    check(v.getNamedParam("viz.frame", &idle, sizeof(idle)) && idle.level_l_dbfs == -120.0f,
          "W12 close returns the floor viz frame again");

    /* W13（P1 §4.6）：模式切换是几何代，不是重建。合法 mode → 一次
     * request_geometry + mPinned 换新代；非法 mode 保留旧钉；reset 保留用户
     * 模式（channels.mode 不进参数影子，只活在 mPinned 里）。 */
    AuradspEngine m;
    check(m.open(48000, 6, kN), "W13 open(6ch) ok");
    check(m.mPinned.channels == 6 && m.mPinned.mode == 0, "W13 starts pinned {6ch, mode 0}");
    {
        uint64_t g = 0;
        int c = 0, md = -1;
        check(m.getPinnedGeometry(&g, &c, &md) &&
                  g == m.mPinned.generation && c == 6 && md == 0,
              "W13 getPinnedGeometry reports the pinned triple");
    }
    const uint64_t genMode0 = m.mPinned.generation;
    check(m.setGeometryMode(1), "W13 setGeometryMode(1) accepted");
    check(m.mPinned.channels == 6 && m.mPinned.mode == 1 &&
              m.mPinned.generation != genMode0,
          "W13 pinned {6ch, mode 1} on a new generation");
    {
        const uint64_t genMode1 = m.mPinned.generation;
        check(m.setGeometryMode(1), "W13 repeated channels.mode=1 accepted");
        check(m.mPinned.generation == genMode1,
              "W13 repeated mode does not manufacture a new generation");
    }
    {
        auradsp_geometry act{};
        check(set_gain(m), "W13 post gain +6dB (proves the block reaches the engine)");
        buf = make_buffer(kN * 6, kN * 8);
        m.process(buf.data(), buf.data(), kN, 6);
        check(auradsp_get_active_geometry(m.mHandle, &act) == AURADSP_OK &&
                  act.channels == 6 && act.mode == 1,
              "W13 mode 1 active after the next block");
        /* 默认离散链是恒等：只有增益能证明这一块真的过了引擎（几何不符时
         * wrapper 走直通、不乘增益）。 */
        check(gained(buf[0]) && gained(buf[kN * 6 - 1]), "W13 6ch block processed after the switch");
        check(!guard_touched(buf, kN * 6), "W13 guard beyond 6ch untouched");
    }
    {
        const uint64_t genPinned = m.mPinned.generation;
        check(!m.setGeometryMode(2), "W13 setGeometryMode(2) rejected");
        check(!m.setGeometryMode(-1), "W13 setGeometryMode(-1) rejected");
        check(m.mPinned.mode == 1 && m.mPinned.generation == genPinned,
              "W13 rejected modes keep the previous pin");
    }
    m.reset();
    check(m.mPinned.channels == 6 && m.mPinned.mode == 1,
          "W13 reset keeps the user mode ({6ch, mode 1})");
    {
        auradsp_geometry act{};
        buf = make_buffer(kN * 6, kN * 8);
        m.process(buf.data(), buf.data(), kN, 6);
        check(auradsp_get_active_geometry(m.mHandle, &act) == AURADSP_OK && act.mode == 1,
              "W13 mode 1 still active after reset");
    }
    m.close();
    check(!m.setGeometryMode(1), "W13 setGeometryMode rejected on a closed engine");
    {
        uint64_t g = 7;
        int c = 6, md = 1;
        check(!m.getPinnedGeometry(&g, &c, &md) && g == 7 && c == 6 && md == 1,
              "W13 no pinned geometry after close (out-params untouched)");
    }

    /* W14（P1 §4.8）：session.state 是跨进程定长 ABI，尺寸/偏移/枚举值都必须钉死。 */
    check(sizeof(SessionStateFrame) == 40, "W14 session.state is a fixed 40 B");
    check(offsetof(SessionStateFrame, pinnedGeneration) == 24,
          "W14 pinned_generation at offset 24");
    check(offsetof(SessionStateFrame, state) == 0 && offsetof(SessionStateFrame, mode) == 16 &&
              offsetof(SessionStateFrame, clampedParamCount) == 32 &&
              offsetof(SessionStateFrame, replayFailed) == 36,
          "W14 all field offsets pinned");
    check(SessionStateCode::kProcessing == 0 && SessionStateCode::kPassThrough == 1 &&
              SessionStateCode::kDegraded == 2 && SessionStateCode::kRebuilding == 3,
          "W14 state enum values");
    check(SessionReasonCode::kNone == 0 && SessionReasonCode::kUnsupportedWidth == 1 &&
              SessionReasonCode::kRateOutOfRange == 2 && SessionReasonCode::kEngineReject == 3 &&
              SessionReasonCode::kGeometryMismatch == 4 &&
              SessionReasonCode::kReplayFailed == 5,
          "W14 reason enum values");
    check(std::strcmp(kSessionStateParam, "session.state") == 0,
          "W14 telemetry named param is 'session.state'");

    /* W15（P2 计划书 §4.4）：换率 = 引擎重建。重建后必须换率、换几何代号、
     * 保持 open 宽度与用户模式、按参数影子重放（N==M），否则就是"样本按旧率
     * 处理"＝变调，或"重建丢配置"。 */
    AuradspEngine s;
    check(s.open(48000, 6, kN), "W15 open(6ch/48k) ok");
    check(s.mRate == 48000 && s.mPinned.channels == 6 && s.mPinned.mode == 0,
          "W15 starts at 48k / 6ch / mode 0");
    {
        const float db9 = 9.0f;
        int32_t eqOn = 1;
        check(s.setVendorParam(VendorParamId::kBassBoostGainDb, &db9, 4),
              "W15 set bass.gain=9");
        check(s.setNamedParam("eq.enable", &eqOn, 4), "W15 set eq.enable=1");
        check(s.mParamShadow.size() == 2, "W15 shadow holds 2 params before the rebuild");
        /* 先让旧句柄真的激活 6ch 几何——重建后它必须变回 create 时的默认 2ch，
         * 这才叫"换了新实例"。 */
        {
            auradsp_geometry act{};
            buf = make_buffer(kN * 6, kN * 8);
            s.process(buf.data(), buf.data(), kN, 6);
            check(auradsp_get_active_geometry(s.mHandle, &act) == AURADSP_OK &&
                      act.channels == 6,
                  "W15 the original handle has 6ch active");
        }
        check(s.reconfigure(96000), "W15 reconfigure(96000) succeeds");
        check(s.mRate == 96000, "W15 processing rate is now 96k");
        /* 几何代号是**每个 handle 自己**的计数（engine/geometry_snapshot.h：
         * next_geometry_generation 从 pending 值 +1；新句柄 active_generation 从 1
         * 起），所以"代号数值变大"不是重建的证据。诚实的判据：新句柄上的代号有效，
         * 且新句柄的 active 几何退回到 create 时的默认（2ch）——旧实例的 6ch 激活
         * 状态确实没了。 */
        check(s.mPinned.generation != 0, "W15 the rebuilt handle has a valid generation");
        {
            auradsp_geometry act{};
            check(auradsp_get_active_geometry(s.mHandle, &act) == AURADSP_OK &&
                      act.channels == 2,
                  "W15 the rebuilt handle is back to its create-time geometry (fresh instance)");
        }
        {
            uint64_t g = 0;
            int c = 0, md = -1;
            check(s.getPinnedGeometry(&g, &c, &md) && g == s.mPinned.generation && c == 6 &&
                      md == 0,
                  "W15 getPinnedGeometry reports {new generation, 6ch, mode 0}");
        }
        check(s.replayTotalCount() == 2 && s.replayReplayedCount() == 2 &&
                  s.replayFailedCount() == 0,
              "W15 replayed 2/2 params with 0 failures");
        {
            float g = 0.0f;
            int32_t eq = 0;
            check(s.getVendorParam(VendorParamId::kBassBoostGainDb, &g, 4) && g == db9,
                  "W15 bass.gain replayed at 96k");
            check(s.getNamedParam("eq.enable", &eq, 4) && eq == 1,
                  "W15 eq.enable replayed at 96k");
        }
        /* 数据面：新句柄真按 6ch 处理（旁通时输出逐位等于输入，所以"变了"就说明
         * 这一块过了引擎；几何不符时 wrapper 也不乘增益）。 */
        check(set_gain(s), "W15 post gain +6dB");
        buf = make_buffer(kN * 6, kN * 8);
        s.process(buf.data(), buf.data(), kN, 6);
        check(changed_count(buf, kN * 6) > 0, "W15 6ch block goes through the engine at 96k");
        check(!guard_touched(buf, kN * 6), "W15 guard beyond 6ch untouched after the rebuild");
        check(active_channels(s) == 6, "W15 active geometry is 6ch on the new handle");
        {
            /* 新句柄上的代号仍然是活的：一次模式重钉就该造出新代号。 */
            const uint64_t genAfterRebuild = s.mPinned.generation;
            check(s.setGeometryMode(1), "W15 setGeometryMode(1) accepted on the rebuilt handle");
            check(s.mPinned.generation != genAfterRebuild && s.mPinned.generation != 0,
                  "W15 the pinned generation still advances on the new handle");
        }
    }
    /* 用户模式不进影子，但必须活在 mPinned 里跨重建保留（P1 §11.3 第 4 条）。 */
    check(s.setGeometryMode(1), "W15 setGeometryMode(1) before the second rebuild");
    check(s.reconfigure(44100), "W15 reconfigure(44100) succeeds");
    check(s.mPinned.channels == 6 && s.mPinned.mode == 1 && s.mRate == 44100,
          "W15 rebuild keeps {6ch, mode 1} and takes the new rate");
    {
        auradsp_geometry act{};
        buf = make_buffer(kN * 6, kN * 8);
        s.process(buf.data(), buf.data(), kN, 6);
        check(auradsp_get_active_geometry(s.mHandle, &act) == AURADSP_OK && act.channels == 6 &&
                  act.mode == 1,
              "W15 new handle activates 6ch/mode1 on the next block");
    }
    /* 非法率与已关闭态：重建被拒，实例不动（不能把可用句柄弄没了）。 */
    check(!s.reconfigure(4000) && s.mRate == 44100 && s.replayTotalCount() == 2,
          "W15 reconfigure(4000) rejected, instance untouched");
    /* reset() 行为不变：仍是 reconfigure(当前率)，模式与影子都保住。 */
    s.reset();
    check(s.mRate == 44100 && s.mPinned.channels == 6 && s.mPinned.mode == 1,
          "W15 reset() keeps rate / width / mode");
    check(s.replayTotalCount() == 2 && s.replayReplayedCount() == 2,
          "W15 reset() replays the same shadow (2/2)");
    s.close();
    check(!s.reconfigure(96000), "W15 reconfigure rejected on a closed engine");

    /* W16（viz 失效闸门）：只清缓存不足以挡住 SPSC 里的旧积压。这里全部经
     * 真实 process() 产生帧，不依赖引擎内部布局：先制造积压，再由
     * invalidateViz 排空；失效后的轮询只能拿到 idle，之后真正新产生的高 seq
     * 帧仍可发布。成功 reconfigure 换句柄、seq 归 1，floor 必须同步重置。 */
    {
        AuradspEngine viz;
        check(viz.open(48000, 2, kN), "W16 open for viz invalidation");
        auto pumpViz = [&](int blocks) {
            std::vector<float> in(kN * 2, 0.25f), out(kN * 2, 0.0f);
            for (int i = 0; i < blocks; ++i) {
                viz.process(in.data(), out.data(), kN, 2);
            }
        };
        auradsp_viz_frame f{};
        pumpViz(40);  // 10240 帧，默认约 1600 帧/可视化周期，形成多帧积压
        check(viz.getNamedParam("viz.frame", &f, sizeof(f)) && f.seq > 0,
              "W16 real processing produced publishable viz frames");
        const uint64_t firstFloor = viz.mVizFloorSeq;
        check(firstFloor > 0, "W16 readback records the drained seq floor");

        pumpViz(20);
        viz.invalidateViz();
        const uint64_t invalidFloor = viz.mVizFloorSeq;
        check(!viz.mHasViz && invalidFloor > firstFloor,
              "W16 invalidate drains newer backlog and records the largest old seq");
        check(viz.getNamedParam("viz.frame", &f, sizeof(f)) && f.seq == 0 &&
                  f.level_l_dbfs == -120.0f,
              "W16 old backlog cannot resurrect after invalidation");
        check(viz.getNamedParam("viz.frame", &f, sizeof(f)) && f.seq == 0,
              "W16 repeated polling keeps returning idle while no new frame exists");

        pumpViz(20);
        check(viz.getNamedParam("viz.frame", &f, sizeof(f)) && f.seq > invalidFloor,
              "W16 a genuinely newer processing frame is published");

        check(viz.reconfigure(96000) && viz.mVizFloorSeq == 0,
              "W16 successful reconfigure resets the floor for the fresh handle");
        pumpViz(40);
        check(viz.getNamedParam("viz.frame", &f, sizeof(f)) && f.seq > 0 &&
                  f.seq < invalidFloor,
              "W16 fresh handle low seq is not rejected by the previous generation floor");
        viz.close();
    }


    /* W17（RV27 E-04）：几何 payload 经参数面下发后重钉。 */
    {
        AuradspEngine g;
        check(g.open(48000, 2, kN), "W17 open(2ch) ok");
        check(set_gain(g), "W17 post gain +6dB");
        auto gbuf = make_buffer(kN * 2, kN * 8);
        g.process(gbuf.data(), gbuf.data(), kN, 2);
        const uint64_t gen0 = g.mPinned.generation;
        int32_t out1 = 1, out2 = 2, layout0 = 0, layout1 = 1;
        check(g.setNamedParam("spatial.output", &out1, 4),
              "W17 spatial.output=1 accepted via param surface");
        check(g.mPinned.generation != gen0 && g.mPinned.channels == 2,
              "W17 spatial.output repins to a new generation");
        gbuf = make_buffer(kN * 2, kN * 8);
        g.process(gbuf.data(), gbuf.data(), kN, 2);
        check(gained(gbuf[0]) && !guard_touched(gbuf, kN * 2),
              "W17 processing continues after spatial.output repin");
        check(active_channels(g) == 2, "W17 active width stays 2ch");
        const uint64_t gen1 = g.mPinned.generation;
        check(g.setNamedParam("channels.layout", &layout0, 4),
              "W17 channels.layout=0 accepted (legacy no-op)");
        gbuf = make_buffer(kN * 2, kN * 8);
        g.process(gbuf.data(), gbuf.data(), kN, 2);
        check(gained(gbuf[0]) && active_channels(g) == 2,
              "W17 processing continues after channels.layout=0");
        check(!g.setNamedParam("channels.layout", &layout1, 4),
              "W17 channels.layout=1 rejected (5.1.2 removed)");
        check(g.mPinned.generation == gen1 || g.mPinned.channels == 2,
              "W17 rejected layout leaves pin usable");
        gbuf = make_buffer(kN * 2, kN * 8);
        g.process(gbuf.data(), gbuf.data(), kN, 2);
        check(gained(gbuf[0]), "W17 processing continues after rejected layout");

        /* reconfigure 重放影子（含 spatial.output）后重钉。 */
        check(g.setNamedParam("spatial.output", &out2, 4),
              "W17 spatial.output=2 before reconfigure");
        check(g.reconfigure(96000), "W17 reconfigure(96000) succeeds");
        check(g.mPinned.generation != 0 && g.mPinned.channels == 2,
              "W17 repinned after shadow replay");
        int32_t readback = -1;
        check(g.getNamedParam("spatial.output", &readback, 4) && readback == 2,
              "W17 spatial.output replayed from shadow");
        /* spatial.output=2 的扬声器渲染会改稳态增益，只断言样本被处理
         * （偏离输入）且宽度/守卫正确，不断言 +6dB 精确值。 */
        gbuf = make_buffer(kN * 2, kN * 8);
        g.process(gbuf.data(), gbuf.data(), kN, 2);
        gbuf = make_buffer(kN * 2, kN * 8);
        g.process(gbuf.data(), gbuf.data(), kN, 2);
        check(changed(gbuf[0]) && active_channels(g) == 2 &&
                  !guard_touched(gbuf, kN * 2),
              "W17 processing continues after reconfigure repin");
        g.close();
    }

    /* W17 并发：process 与 setNamedParam(spatial.output) 并发重钉不撕裂。 */
    {
        AuradspEngine c;
        check(c.open(48000, 2, kN), "W17 concurrency open(2ch) ok");
        check(set_gain(c), "W17 concurrency post gain +6dB");
        std::atomic<bool> stop{false};
        std::atomic<bool> guard_ok{true};
        std::thread rt([&] {
            while (!stop.load(std::memory_order_relaxed)) {
                auto b = make_buffer(kN * 2, kN * 8);
                c.process(b.data(), b.data(), kN, 2);
                if (guard_touched(b, kN * 2)) guard_ok.store(false);
            }
        });
        bool sets_ok = true;
        for (int i = 0; i < 200; ++i) {
            int32_t v = i % 3;
            sets_ok = c.setNamedParam("spatial.output", &v, 4) && sets_ok;
        }
        stop.store(true);
        rt.join();
        check(sets_ok, "W17 concurrent spatial.output sets all accepted");
        check(guard_ok.load(), "W17 guard untouched under concurrent repin");
        auto b = make_buffer(kN * 2, kN * 8);
        c.process(b.data(), b.data(), kN, 2);
        check(gained(b[0]) && active_channels(c) == 2,
              "W17 processing sane after concurrent repin");
        c.close();
    }

    /* W18（A-07）：含无效参数的预设/会话加载 → 设置期被拒的内容参数单独记账，
     * reset/换率重放计入 replayFailed；后续合法写入或空串清除可恢复。 */
    {
        AuradspEngine q;
        check(q.open(48000, 2, kN), "W18 open(2ch) ok");
        int32_t eqOn = 1;
        check(q.setNamedParam("eq.enable", &eqOn, 4), "W18 set valid eq.enable=1");
        const char badCurve[] = "GraphicEQ: 20 0; 1000 nan; 20000 0";
        check(!q.setNamedParam("arbmag.string", badCurve, sizeof(badCurve) - 1),
              "W18 invalid arbmag.string is rejected at set time");
        check(q.mParamShadow.size() == 1 && q.mParamRejected.size() == 1,
              "W18 rejected content param stays out of shadow but is tracked");
        q.reset();
        check(true, "W18 reset() returns");
        check(q.replayTotalCount() == 2 && q.replayReplayedCount() == 1 &&
                  q.replayFailedCount() == 1,
              "W18 reset reports 1/2 replayed with 1 rejected failure");
        {
            int32_t eq = 0;
            check(q.getNamedParam("eq.enable", &eq, 4) && eq == 1,
                  "W18 valid shadow still replayed on the fresh handle");
        }
        const char goodCurve[] = "GraphicEQ: 20 0.0; 1000 6.0; 20000 0.0";
        check(q.setNamedParam("arbmag.string", goodCurve, sizeof(goodCurve) - 1),
              "W18 valid arbmag.string accepted");
        check(q.mParamRejected.empty() && q.mParamShadow.size() == 2,
              "W18 successful write clears rejected record and enters shadow");
        q.reset();
        check(q.replayTotalCount() == 2 && q.replayReplayedCount() == 2 &&
                  q.replayFailedCount() == 0,
              "W18 valid write recovers replayFailed back to 0");
        check(q.setNamedParam("arbmag.string", nullptr, 0),
              "W18 empty arbmag.string clears via HAL");
        check(q.mParamShadow.size() == 1 && q.mParamRejected.empty(),
              "W18 empty clear removes the shadow entry");
        q.reset();
        check(q.replayTotalCount() == 1 && q.replayReplayedCount() == 1 &&
                  q.replayFailedCount() == 0,
              "W18 reset after clear stays healthy");
        check(q.setNamedParam("convolver.clear", &eqOn, 4),
              "W18 convolver.clear action accepted");
        check(q.mParamShadow.size() == 1, "W18 clear action never enters shadow");
        q.close();
    }

    /* R5（P2 反向）：P2 之前的引擎形态＝IAudioEngine 的默认实现（没有 reconfigure）。
     * 它必须报告"不支持重建"、重放计数恒 0——证明 W15 那组断言不是空转，
     * 也证明 HAL 侧"重建失败 → 保持旁通"的分支有真实的触发面。 */
    struct NoReconfigureEngine : IAudioEngine {
        bool open(int, int, size_t) override { return true; }
        void process(const float*, float*, size_t, int) override {}
        void reset() override {}
        void close() override {}
        const char* name() const override { return "NoReconfigure"; }
    };
    NoReconfigureEngine nope;
    check(!nope.reconfigure(96000), "R5 default reconfigure reports unsupported (pre-P2 engine)");
    check(nope.replayTotalCount() == 0 && nope.replayReplayedCount() == 0 &&
              nope.replayFailedCount() == 0,
          "R5 default replay counters are all 0 (pre-P2 engine)");

    /* R3（T6 反向）：没有影子重放时 reset 把参数抹回出厂态——证明 W11 的
     * 回读信号不是空转（对应修复前销毁重建的行为）。 */
    AuradspEngine p;
    check(p.open(48000, 2, kN), "R3 setup open");
    const float db12 = 12.0f;
    check(p.setVendorParam(VendorParamId::kBassBoostGainDb, &db12, 4), "R3 set bass.gain=12");
    p.mParamShadow.clear();
    p.mParamShadowBytes = 0;
    p.reset();
    {
        float g = 0.0f;
        check(p.getVendorParam(VendorParamId::kBassBoostGainDb, &g, 4) && g == 0.0f,
              "R3 pre-fix behavior: reset loses parameters (signal is live)");
    }
    p.close();

    /* R4（T8 反向）：mIdleViz 全 0 时 viz.frame 回 0 dBFS（App 显示"满电平"），
     * 这是修复前的状态；-120 dBFS 地板帧不是空转。 */
    AuradspEngine z;
    z.mIdleViz = {};
    z.mHasViz = false;
    auradsp_viz_frame zeroFrame{};
    check(z.getNamedParam("viz.frame", &zeroFrame, sizeof(zeroFrame)) &&
              zeroFrame.level_l_dbfs == 0.0f,
          "R4 pre-fix behavior: zeroed idle frame reads 0 dBFS (signal is live)");

    std::printf("==== %s (fail=%d)\n", g_fail ? "FAILED" : "ALL PASS", g_fail);
    return g_fail ? 1 : 0;
}
'''


def find_compiler():
    names = ("g++",) if current_platform() == "windows" else ("g++", "clang++", "c++")
    for name in names:
        path = shutil.which(name)
        if path:
            return path
    return None


def compile_fixture(compiler, engine_lib, workdir):
    platform = current_platform()
    exe = os.path.join(workdir, "hal_engine_host_fixture" + (".exe" if platform == "windows" else ""))
    cmd = [compiler, "-std=c++17", "-O1", "-Wall", "-Werror", "-pthread",
           "-I", os.path.join(workdir, "shim"), "-I", HAL_INCLUDE, "-I", ENGINE_INCLUDE,
           "-I", HAL_EFFECT_DIR,
           os.path.join(workdir, "fixture.cpp"), WRAPPER_SOURCE,
           "-L", os.path.dirname(engine_lib), "-lauradsp_engine"]
    if platform == "linux":
        cmd.append("-Wl,-rpath," + os.path.dirname(engine_lib))
    cmd += ["-o", exe]
    result = subprocess.run(cmd, cwd=workdir, capture_output=True, text=True, errors="replace",
                            timeout=COMPILE_SECONDS, check=False)
    return exe, result


def run_fixture(exe, engine_lib):
    env = dict(os.environ)
    env["PYTHONIOENCODING"] = "utf-8"
    if current_platform() == "windows":
        # 隐式导入的 DLL 按「exe 目录 → 系统目录 → PATH」查找。
        env["PATH"] = os.path.dirname(engine_lib) + os.pathsep + env.get("PATH", "")
    try:
        result = subprocess.run([exe], cwd=os.path.dirname(exe), env=env,
                                capture_output=True, text=True, errors="replace", timeout=RUN_SECONDS,
                                check=False)
    except subprocess.TimeoutExpired:
        return None, "timeout after %ds（疑似自锁，见 W5）" % RUN_SECONDS
    return result.returncode, (result.stdout or "") + (result.stderr or "")


def main():
    platform = current_platform()
    if platform not in ("windows", "linux"):
        print("SKIP（主机夹具只验证过 Windows 与 Linux，当前 %s）" % platform)
        return 2
    engine_lib = os.environ.get("AURADSP_ENGINE_DLL") or find_engine_lib(platform=platform)
    if not os.path.isfile(engine_lib):
        print("SKIP（引擎产物不存在：%s）" % engine_lib)
        return 2
    compiler = find_compiler()
    if not compiler:
        print("SKIP（找不到 C++ 编译器）")
        return 2
    if not os.path.isfile(WRAPPER_SOURCE):
        print("FAIL  被测源码不存在：%s" % WRAPPER_SOURCE)
        return 1

    workdir = tempfile.mkdtemp(prefix="hal_engine_host_")
    try:
        os.makedirs(os.path.join(workdir, "shim", "android"))
        with open(os.path.join(workdir, "shim", "android", "log.h"), "w", encoding="utf-8",
                  newline="\n") as handle:
            handle.write(LOG_SHIM)
        with open(os.path.join(workdir, "fixture.cpp"), "w", encoding="utf-8",
                  newline="\n") as handle:
            handle.write(FIXTURE)
        try:
            exe, build = compile_fixture(compiler, engine_lib, workdir)
        except subprocess.TimeoutExpired:
            print("FAIL  编译超时（%ds）" % COMPILE_SECONDS)
            return 1
        if build.returncode != 0:
            print("FAIL  编译失败（rc=%d）：" % build.returncode)
            print((build.stdout or "") + (build.stderr or ""))
            return 1
        rc, output = run_fixture(exe, engine_lib)
    finally:
        shutil.rmtree(workdir, ignore_errors=True)

    print("引擎产物：%s" % engine_lib)
    for line in output.splitlines():
        if line.startswith(("PASS", "FAIL", "====")):
            print(line)
    lowered = output.lower()
    if rc is None:
        print("FAIL  夹具%s" % output)
        return 1
    if rc != 0 or "FAIL  " in output or "ALL PASS" not in output:
        print("FAIL  夹具 rc=%d" % rc)
        return 1
    if any(token in lowered for token in SANITIZER_TOKENS):
        print("FAIL  夹具输出了消毒器报告")
        return 1
    print("ALL PASS：AuradspEngine 包装层（真实源码 + 真实引擎产物）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
