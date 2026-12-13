# smoke_vaio_clock_grid.py — VAIO 虚拟时钟帧格不变量门（白噪声专项 S3）。
#
# 定罪背景（docs/30-审查/VAIO白噪声专项S1审计-2026-11-12.md）：
# 驱动虚拟时钟推进任意字节时，停滞钳制/溢出修剪丢弃非帧倍数字节
# 会把共享环字节流旋转出帧格，int16 采样被读成字节序错位
# （ac1 −0.528 指纹）。根治 = Advance() 按 BlockAlign 量化推进。
#
# 本门把真实 VirtualClock.{h,cpp} 拷入 test/build/vaio-clock-grid/
# 配最小类型桩宿主编译，断言：① 任意 QPC 抖动/停滞序列下每次推进
# 量与双偏移恒为帧倍数；② 一小时模拟的长期速率误差 < 1 帧（量化
# 不丢速率）；③ 亚帧小步进累积仍单调且在格上；④ align 0/1 退化
# 不崩；⑤ 环溢出修剪（common/AuraRingGrid.h，同样拷入宿主实跑）：
# 丢弃量恒帧倍数、贴帧输入与旧实现逐字节等价、环模型下自带游标的
# 前向读者（内核捕获读端同式）与以 WO 为锚的桥式读者回读帧内序号
# 均自洽——并以旧式裸丢弃作反向对照（前提被打破时前向读者必读出
# 旋转帧）。另含源码断言钉住调用点传 align、钳制贴帧、溢出修剪走
# 贴帧函数。无宿主编译器时 SKIP（与 smoke_apo_plan 同口径）。
import os
import shutil
import subprocess
import sys

try:
    sys.stdout.reconfigure(errors='replace')
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SRC = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
                   '01_vaio_driver', 'src')
COMMON = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers', 'common')
BUILD = os.path.join(ROOT, 'test', 'build', 'vaio-clock-grid')

STUB = r'''
#ifndef _AURA_VAIO_H_
#define _AURA_VAIO_H_
// 宿主测试桩：仅提供 VirtualClock 需要的 Windows 基本类型。
#include <cstdint>
typedef uint64_t ULONGLONG;
typedef uint32_t ULONG;
typedef void VOID;
typedef uint8_t BOOLEAN;
#ifndef FALSE
#define FALSE 0
#define TRUE 1
#endif
#ifndef _In_
#define _In_
#endif
#endif
'''

MAIN = r'''
#include <cstdio>
#include <cstdlib>
#include <algorithm>
#include <vector>
#include "VirtualClock.h"
#include "AuraRingGrid.h"

static int failures = 0;
#define CHECK(cond, msg) do { if (!(cond)) { \
    std::printf("FAIL: %s\n", msg); ++failures; } } while (0)
// 扫描类用例的断言：失败只打印前 10 条，避免刷屏淹没结论。
#define CHECKQ(cond, msg) do { if (!(cond)) { \
    if (failures < 10) std::printf("FAIL: %s\n", msg); ++failures; } } while (0)

// 确定性伪随机（LCG），保证两平台同序列。
static uint64_t lcg = 0x9E3779B97F4A7C15ull;
static uint32_t rnd(uint32_t n) {
    lcg = lcg * 6364136223846793005ull + 1442695040888963407ull;
    return (uint32_t)((lcg >> 33) % n);
}

// ---- ⑤ 环溢出修剪（DRV-TASK-02 待闭环项 1）------------------------------

// 旧实现的丢弃量（反向对照）：直接丢 (bytes - size)，不贴帧。
static uint32_t legacyDrop(uint32_t bytes, uint32_t size) {
    return (bytes >= size) ? (bytes - size) : 0;
}

static void runTrimSweep() {
    static const uint32_t aligns[] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 12, 16, 18, 24, 32, 1000};
    // 环数据区：288 的倍数（现行几何）与任意值（换格式后的旧缓冲等）各取一批。
    static const uint32_t sizes[] = {288, 576, 1052352, 1, 1000, 4095};
    for (uint32_t ds : sizes) {
        for (uint32_t ba : aligns) {
            for (uint32_t round = 0; round < 4000; ++round) {
                uint32_t bytes = rnd(3 * ds + 64);
                uint32_t drop = AuraRingGridOverflowDrop(bytes, ds, ba);
                uint32_t keep = bytes - drop;
                CHECKQ(drop <= bytes, "trim sweep: drop exceeds input");
                CHECKQ(keep <= ds, "trim sweep: kept more than the ring holds");
                // DataSize < BlockAlign 的退化几何装不下一帧，函数整段
                // 丢弃，不约束帧格。
                if (ba > 1 && ds >= ba) CHECKQ(drop % ba == 0, "trim sweep: drop off the frame grid");
                if (bytes <= ds) {
                    CHECKQ(drop == 0, "trim sweep: no overflow must keep everything");
                } else if (ba <= 1 || (bytes - ds) % ba == 0) {
                    CHECKQ(drop == bytes - ds, "trim sweep: aligned overflow must match legacy");
                } else if (ds >= ba) {
                    CHECKQ((int64_t)keep > (int64_t)ds - (int64_t)ba,
                           "trim sweep: must keep nearly a full ring");
                }
            }
        }
    }
    std::printf("trim sweep done (%zu sizes x %zu aligns x 4000 rounds)\n",
                sizeof(sizes) / sizeof(sizes[0]), sizeof(aligns) / sizeof(aligns[0]));
}

// 环模型。写入端按内核 WriteRenderSamples 的游标算术把窗口写进环，每个
// 字节记下自己在源字节流里的帧内序号（源字节 p 的序号 = p % ba）。两类
// 读者各自按自己的锚回读：
//   前向读者 —— 自带游标，内核捕获读端（麦克风读渲染环）的 ReadOffset
//               同式：可用量由单调计数差派生，落后超一圈钳到最新一圈，
//               逐帧检查帧内序号 (0..ba-1)。
//   锚定读者 —— 以 WO 为锚向回读，桥泵同式；只读修剪点之后的新鲜区
//               （桥按 TotalBytesWritten 计消费，从不回读上一圈残留）。
// legacy=true 时写入端走旧式裸丢弃。
struct RingModel {
    std::vector<uint8_t> tag;
    uint32_t wo = 0;            // 写游标
    uint32_t ro = 0;            // 前向读者游标
    uint32_t ds;
    uint32_t ba;
    bool legacy;
    uint64_t tw = 0;            // TotalBytesWritten
    uint64_t tr = 0;            // TotalBytesRead
    uint64_t fresh = 0;         // 修剪点之后累计写入量
    RingModel(uint32_t d, uint32_t b, bool l)
        : tag(d, 0xFF), ds(d), ba(b), legacy(l) {}
    // 窗口覆盖源字节流 [start, start+bytes)。
    void write(uint64_t start, uint32_t bytes) {
        uint32_t drop = legacy ? legacyDrop(bytes, ds)
                               : AuraRingGridOverflowDrop(bytes, ds, ba);
        if (drop != 0) fresh = 0;
        for (uint64_t p = start + drop; p < start + (uint64_t)bytes; ++p) {
            tag[wo] = (uint8_t)(p % ba);
            wo = (wo + 1) % ds;
            ++fresh;
        }
        tw += bytes - drop;
    }
    // 返回错位字节数。
    int readForward() {
        int bad = 0;
        uint64_t avail = tw - tr;
        if (avail > ds) {                   // 落后超过一圈：钳到最新一圈
            avail = ds;
            tr = tw - avail;
            ro = wo;
        }
        while (avail >= ba) {
            uint32_t frames = (uint32_t)std::min<uint64_t>(1 + rnd(20), avail / ba);
            for (uint32_t f = 0; f < frames; ++f) {
                for (uint32_t k = 0; k < ba; ++k) {
                    if (tag[(ro + k) % ds] != (uint8_t)k) ++bad;
                }
                ro = (ro + ba) % ds;
            }
            tr += (uint64_t)frames * ba;
            avail -= (uint64_t)frames * ba;
        }
        return bad;
    }
    // 距 WO 第 (j+1) 个字节向回的帧内序号应为 ba-1-(j%ba)。返回错位字节数。
    int readAnchored(uint32_t frames) const {
        int bad = 0;
        if ((uint64_t)frames * ba > fresh) frames = (uint32_t)(fresh / ba);
        for (uint32_t j = 0; j < frames * ba; ++j) {
            uint32_t x = (wo + ds - 1 - (j % ds)) % ds;
            if (tag[x] != (uint8_t)(ba - 1 - (j % ba))) ++bad;
        }
        return bad;
    }
};

// 先写满一圈并让前向读者追平，再发一次超过整环的写入，最后继续 60 个
// 正常窗口（错位若已发生不会自愈）。bigBytes=0 时溢出写入取
// (ds/ba+3) 帧；bigSplit：溢出写入拆成两段，模拟 DMA 回绕处
// chunk1/chunk2 两次 WriteRenderSamples 调用且首段即溢出、次段补到
// 距帧边界差 ba-1 字节。锚定读者只在累计位置为帧倍数处回读（WO 落在
// 帧边界时它的帧格假设才成立）。
static int runTrimScenario(uint32_t ds, uint32_t ba, uint32_t bigBytes,
                           bool bigSplit, bool legacy) {
    RingModel m(ds, ba, legacy);
    uint64_t pos = 0;
    const uint32_t checkFrames = ds / ba - 1;
    int bad = 0;
    while (pos < (uint64_t)ds + ba) {
        uint32_t frames = 1 + rnd(50);
        m.write(pos, frames * ba);
        pos += (uint64_t)frames * ba;
        bad += m.readForward();
    }
    if (bigBytes == 0) bigBytes = (ds / ba + 3) * ba;
    if (bigSplit) {
        const uint32_t c1 = bigBytes - (ba - 1);
        m.write(pos, c1);
        m.write(pos + c1, ba - 1);
    } else {
        m.write(pos, bigBytes);
    }
    pos += bigBytes;
    bad += m.readForward();
    if (pos % ba == 0) bad += m.readAnchored(checkFrames);
    for (int i = 0; i < 60; ++i) {
        uint32_t frames = 1 + rnd(50);
        m.write(pos, frames * ba);
        pos += (uint64_t)frames * ba;
        bad += m.readForward();
        if (i % 10 == 9 && pos % ba == 0) bad += m.readAnchored(checkFrames);
    }
    return bad;
}

// legacyRotates：旧式裸丢弃在该前提下是否让前向读者读出旋转帧。
static void runTrimScenarios() {
    struct Case { uint32_t ds, ba, bigBytes; bool split; bool legacyRotates; const char* name; };
    static const Case cases[] = {
        // 现行几何：写入贴帧、环数据区是 288 的倍数——旧实现本就贴帧，两者等价。
        {1052352, 32, 0, false, false, "current geometry, 8ch float"},
        {1052352, 8, 0, false, false, "current geometry, 2ch float"},
        // 前提被打破：运行中换格式后环数据区不再是现行帧格的倍数。
        {1000, 6, 0, false, true, "stale buffer, 2ch 24-bit (ds % ba != 0)"},
        {1000, 18, 0, false, true, "stale buffer, 6ch 24-bit (ds % ba != 0)"},
        // 前提被打破：单次写入非帧倍数。
        {1052352, 8, 1052452, false, true, "non-frame-multiple single write"},
        // 两段调用形态：整段溢出把前向读者顶到超一圈，读端的钳制会把它
        // 重新锚到最新一圈头，旧实现在此也被兜住——如实记为等价。
        {1052352, 8, 0, true, false, "split write, first chunk overflows"},
        // 不测「环数据区非帧格倍数 + 两段写入」：读端钳制把游标重锚到
        // WO，而该几何下 WO 自身已不在数据帧格上（每绕一圈偏一次），
        // 属读端在这一退化几何下的固有局限，与修剪函数无关；现行几何
        // 的环数据区恒为 288 的倍数，不会出现。
    };
    for (const Case& c : cases) {
        const int badNew = runTrimScenario(c.ds, c.ba, c.bigBytes, c.split, false);
        const int badOld = runTrimScenario(c.ds, c.ba, c.bigBytes, c.split, true);
        std::printf("trim scenario %-44s aligned-drop=%d legacy-drop=%d\n",
                    c.name, badNew, badOld);
        CHECK(badNew == 0, "trim scenario: frame-aligned drop must stay on grid");
        if (c.legacyRotates)
            CHECK(badOld > 0, "trim scenario: legacy drop must be caught rotating (reverse control)");
        else
            CHECK(badOld == 0, "trim scenario: legacy drop is on grid here (parity case)");
    }
}

static void runGridCase(ULONG rate, ULONG align, const char* name) {
    CAuraVirtualClock clk;
    clk.SetQpcFrequency(10000000ull); // 10 MHz QPC
    clk.Reset();
    ULONGLONG qpc = 1000000ull;
    clk.Start(qpc);
    for (int i = 0; i < 200000; ++i) {
        qpc += 1 + rnd(3000);                    // 0.1us..0.3ms 抖动
        if (i % 50000 == 49999) qpc += 50000000ull; // 5 s 停滞
        ULONG adv = clk.Advance(qpc, rate, align);
        CHECK(adv % align == 0, name);
        CHECK(clk.PlayOffset() % align == 0, name);
        CHECK(clk.WriteOffset() == clk.PlayOffset(), name);
    }
    std::printf("grid case %s done, offset=%llu\n", name,
                (unsigned long long)clk.PlayOffset());
}

int main() {
    runGridCase(192000, 4, "int16 stereo 48k");
    runGridCase(384000, 8, "float stereo 48k");
    runGridCase(96000, 2, "int16 mono 48k");
    runGridCase(576000, 12, "int16 6ch 48k");

    // 长期速率：3600 s 精确 QPC，不规则步进，总量误差 < 1 帧且不超前。
    {
        CAuraVirtualClock clk;
        clk.SetQpcFrequency(10000000ull);
        clk.Reset();
        ULONGLONG qpc = 0;
        clk.Start(qpc);
        const ULONGLONG target = 3600ull * 10000000ull;
        while (qpc < target) {
            ULONGLONG step = 1 + rnd(100000);
            if (qpc + step > target) step = target - qpc;
            qpc += step;
            clk.Advance(qpc, 192000, 4);
        }
        ULONGLONG exact = 3600ull * 192000ull;
        CHECK(clk.PlayOffset() <= exact, "rate: ahead of exact");
        CHECK(exact - clk.PlayOffset() < 4, "rate: lost more than a frame");
        std::printf("rate case offset=%llu exact=%llu\n",
                    (unsigned long long)clk.PlayOffset(),
                    (unsigned long long)exact);
    }

    // 亚帧小步进：1 tick/次 × 100k 次（每次不足 1 字节），累积须
    // 单调、在格上、总量逼近期望（192000*100000/1e7 = 1920 B）。
    {
        CAuraVirtualClock clk;
        clk.SetQpcFrequency(10000000ull);
        clk.Reset();
        ULONGLONG qpc = 0;
        clk.Start(qpc);
        ULONGLONG prev = 0;
        for (int i = 0; i < 100000; ++i) {
            qpc += 1;
            clk.Advance(qpc, 192000, 4);
            CHECK(clk.PlayOffset() >= prev, "tiny steps: not monotone");
            CHECK(clk.PlayOffset() % 4 == 0, "tiny steps: off grid");
            prev = clk.PlayOffset();
        }
        CHECK(prev <= 1920 && 1920 - prev < 4, "tiny steps: total drift");
    }

    // 退化：align 0/1 不量化、不崩，推进非零。
    {
        CAuraVirtualClock clk;
        clk.SetQpcFrequency(10000000ull);
        clk.Reset();
        clk.Start(0);
        ULONG a0 = clk.Advance(100000, 192000, 0);
        ULONG a1 = clk.Advance(200000, 192000, 1);
        CHECK(a0 > 0 && a1 > 0, "degenerate align: no advance");
    }

    // ⑤ 环溢出修剪。
    runTrimSweep();
    runTrimScenarios();
    {
        CHECK(AuraRingGridOverflowDrop(100, 0, 8) == 0, "trim: DataSize 0 must drop nothing");
        CHECK(AuraRingGridOverflowDrop(1052352, 1052352, 8) == 0, "trim: exact fit must drop nothing");
        CHECK(AuraRingGridOverflowDrop(0xFFFFFFFFu, 1052352, 32) % 32 == 0,
              "trim: extreme drop off grid");
        CHECK(0xFFFFFFFFu - AuraRingGridOverflowDrop(0xFFFFFFFFu, 1052352, 32) <= 1052352,
              "trim: extreme kept exceeds ring");
        // DataSize < BlockAlign 的退化几何：整段丢光也不下溢。
        CHECK(AuraRingGridOverflowDrop(50, 1, 100) == 50, "trim: degenerate geometry underflow");
        std::printf("trim degenerate + extreme cases checked\n");
    }

    std::printf(failures ? "CLOCK GRID: FAIL (%d)\n" : "CLOCK GRID: ALL PASS\n",
                failures);
    return failures ? 1 : 0;
}
'''


def check(cond, detail):
    print(('PASS  ' if cond else 'FAIL  ') + detail)
    return cond


def main():
    ok = True

    stream = open(os.path.join(SRC, 'MiniportWaveRTStream.cpp'),
                  encoding='utf-8', errors='replace').read()
    clock = open(os.path.join(SRC, 'VirtualClock.cpp'),
                 encoding='utf-8', errors='replace').read()
    ok &= check('Advance(QpcNow, m_ulBytesPerSecond, m_ulBlockAlign)' in stream,
                '调用点：AdvanceAndCopyLocked 传现行 BlockAlign')
    ok &= check('bytesToProcess -= bytesToProcess % m_ulBlockAlign' in stream,
                '钳制：bytesToProcess 向下贴帧（丢弃量恒帧倍数）')
    ok &= check('BytesAdvanced -= BytesAdvanced % BlockAlign' in clock,
                '时钟：Advance 按 BlockAlign 量化推进量')

    control = open(os.path.join(SRC, 'ControlDevice.cpp'),
                   encoding='utf-8', errors='replace').read()
    ok &= check('AuraRingGridOverflowDrop(ByteCount, dataSize, blockAlign)' in control,
                '溢出修剪：WriteRenderSamples 经 AuraRingGridOverflowDrop 贴帧丢弃')
    ok &= check('Buffer += (ByteCount - dataSize)' not in control,
                '溢出修剪：裸丢弃 (ByteCount - dataSize) 已移除')

    cxx = None
    for cand in ('g++', 'clang++', 'c++'):
        if shutil.which(cand):
            cxx = cand
            break
    if cxx is None:
        print('smoke_vaio_clock_grid: SKIP (no host C++ compiler)')
        return 0 if ok else 1

    os.makedirs(BUILD, exist_ok=True)
    for f in ('VirtualClock.h', 'VirtualClock.cpp'):
        shutil.copy(os.path.join(SRC, f), os.path.join(BUILD, f))
    shutil.copy(os.path.join(COMMON, 'AuraRingGrid.h'), os.path.join(BUILD, 'AuraRingGrid.h'))
    with open(os.path.join(BUILD, 'AuraVaio.h'), 'w', encoding='utf-8') as fh:
        fh.write(STUB)
    with open(os.path.join(BUILD, 'main.cpp'), 'w', encoding='utf-8') as fh:
        fh.write(MAIN)
    exe = os.path.join(BUILD, 'vaio_clock_grid_test')
    r = subprocess.run([cxx, '-std=c++17', '-O1', '-o', exe,
                        os.path.join(BUILD, 'main.cpp'),
                        os.path.join(BUILD, 'VirtualClock.cpp')],
                       capture_output=True, text=True, errors="replace", timeout=300)
    if r.returncode != 0:
        print(r.stdout)
        print(r.stderr)
        ok &= check(False, '宿主编译失败')
    else:
        r = subprocess.run([exe], capture_output=True, text=True, errors="replace", timeout=120)
        sys.stdout.write(r.stdout)
        if r.stderr:
            sys.stderr.write(r.stderr)
        ok &= check(r.returncode == 0, '时钟帧格不变量实跑')

    print('smoke_vaio_clock_grid: ' + ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
