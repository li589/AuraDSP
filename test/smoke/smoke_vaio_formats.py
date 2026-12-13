# smoke_vaio_formats.py — VAIO 格式升级一期门（24 位/容器格式/环扩容）。
#
# 背景（docs/10-架构/VAIO驱动格式升级一期计划书-2026-11-12.md）：
# 一期之前桥靠引脚表「32 位恒 float、16 位恒 PCM」的隐含契约按位深
# 分发转换；24 位（紧密 3 字节与 24-in-32 容器）要求格式类别与有效
# 位深显式化：驱动引脚表加 PCM 24/32-container 范围、交集 resultant
# 回写客户端有效位深、共享头发布 FormatKind/ValidBitsPerSample、桥
# 按 (kind, 容器位深, 有效位深) 转换（实现抽 VaioSampleConvert.h）。
#
# 本门：① 把真实 VaioSampleConvert.h 宿主编译实跑数值断言（四种格
# 式的满幅/半幅/符号扩展/有效位深截断 + 支持矩阵 + 旧驱动推断）；
# ② 源码断言钉住驱动/桥的关键接线（范围计数、validBits 回写、环
# 288 贴格、泵按格式模型设门）。无宿主编译器时数值部分 SKIP
# （与 smoke_vaio_clock_grid 同口径），源码断言恒跑。
import os
import re
import shutil
import subprocess
import sys

try:
    sys.stdout.reconfigure(errors='replace')
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DRV = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
                   '01_vaio_driver', 'src')
BRG = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
                   'bridge', 'vaio_bridge')
IPC = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
                   'common', 'AuraVaioIpc.h')
BUILD = os.path.join(ROOT, 'test', 'build', 'vaio-formats')

MAIN = r'''
#include <cmath>
#include <cstdint>
#include <limits>
#include <cstdio>
#include <cstring>
#include "VaioSampleConvert.h"

static int failures = 0;
static void chkFloat(float got, float want, const char* msg) {
    if (std::fabs((double)got - (double)want) > 1e-6) {
        std::printf("FAIL: %s (got %.9g want %.9g)\n", msg,
                    (double)got, (double)want);
        ++failures;
    }
}
static void chkExact(float got, float want, const char* msg) {
    // 截断判别点：期望值与「四舍五入」结果只差 1 LSB，容差检查
    // 分不开，必须逐位相等（期望均为二进制精确可表值）。
    if (got != want) {
        std::printf("FAIL: %s (got %.9g want exactly %.9g)\n", msg,
                    (double)got, (double)want);
        ++failures;
    }
}
static void chkBool(bool got, bool want, const char* msg) {
    if (got != want) {
        std::printf("FAIL: %s (supported=%d want %d)\n", msg, (int)got, (int)want);
        ++failures;
    }
}

// kind 取值由 Python 侧从 AuraVaioIpc.h 的 AURA_VAIO_FMT_* 真常量
// 解析注入（TST1-43）：IPC 改号而转换头未跟上时本门必须变红，
// 不得继续用旧号自洽地绿。
static const unsigned long K_UNSPEC = __K_UNSPEC__;
static const unsigned long K_PCM = __K_PCM__;
static const unsigned long K_FLOAT = __K_FLOAT__;
static const unsigned long K_UNKNOWN = __K_UNKNOWN__;
int main() {
    float out[8];

    // PCM16：历史口径 int16 * 1/32768
    {
        const int16_t s[4] = {16384, -16384, 32767, -32768};
        VaioConvertRingToFloat((const unsigned char*)s, out, 2, 2, K_PCM, 16, 0);
        chkFloat(out[0], 0.5f, "pcm16 +0.5");
        chkFloat(out[1], -0.5f, "pcm16 -0.5");
        chkFloat(out[2], 32767.0f / 32768.0f, "pcm16 max");
        chkFloat(out[3], -1.0f, "pcm16 min");
    }
    // float32 直通
    {
        const float s[2] = {0.5f, -0.25f};
        VaioConvertRingToFloat((const unsigned char*)s, out, 1, 2, K_FLOAT, 32, 0);
        chkFloat(out[0], 0.5f, "float +0.5");
        chkFloat(out[1], -0.25f, "float -0.25");
    }
    // PCM24 紧密：小端 3 字节、符号扩展、/2^23（双声道交织验步长）
    {
        const unsigned char s[6] = {0x00, 0x00, 0x40,   // ch0: 0x400000 -> +0.5
                                    0x00, 0x00, 0x80};  // ch1: 0x800000 -> -1.0
        VaioConvertRingToFloat(s, out, 1, 2, K_PCM, 24, 24);
        chkFloat(out[0], 0.5f, "pcm24 packed +0.5");
        chkFloat(out[1], -1.0f, "pcm24 packed sign-extend min");
        const unsigned char m[3] = {0xFF, 0xFF, 0x7F};  // 0x7FFFFF
        VaioConvertRingToFloat(m, out, 1, 1, K_PCM, 24, 0);
        chkFloat(out[0], 8388607.0f / 8388608.0f, "pcm24 packed max");
    }
    // PCM 32 容器、有效 24（24-in-32）：取高 24 位
    {
        const int32_t s[3] = {0x40000000, (int32_t)0x80000000, 0x7FFFFF00};
        VaioConvertRingToFloat((const unsigned char*)s, out, 3, 1, K_PCM, 32, 24);
        chkFloat(out[0], 0.5f, "in32 valid24 +0.5");
        chkFloat(out[1], -1.0f, "in32 valid24 min");
        chkFloat(out[2], 8388607.0f / 8388608.0f, "in32 valid24 max");
    }
    // PCM 32 容器、有效 32（真 int32）与有效 20/16 的通式
    {
        const int32_t s[1] = {0x40000000};
        VaioConvertRingToFloat((const unsigned char*)s, out, 1, 1, K_PCM, 32, 32);
        chkFloat(out[0], 0.5f, "in32 valid32 +0.5");
        VaioConvertRingToFloat((const unsigned char*)s, out, 1, 1, K_PCM, 32, 20);
        chkFloat(out[0], 0.5f, "in32 valid20 +0.5");
        VaioConvertRingToFloat((const unsigned char*)s, out, 1, 1, K_PCM, 32, 16);
        chkFloat(out[0], 0.5f, "in32 valid16 +0.5");
    }
    // 旧驱动推断（kind=0）：32 -> float、16 -> PCM16
    {
        const float f[1] = {0.5f};
        VaioConvertRingToFloat((const unsigned char*)f, out, 1, 1, K_UNSPEC, 32, 0);
        chkFloat(out[0], 0.5f, "legacy infer float");
        const int16_t s[1] = {16384};
        VaioConvertRingToFloat((const unsigned char*)s, out, 1, 1, K_UNSPEC, 16, 0);
        chkFloat(out[0], 0.5f, "legacy infer pcm16");
    }
    // 逆转换往返（r65 S2 处理后环生产者）：float -> 环 -> float
    // 须回到原值（选精确可表值）；超幅输入钳到格式极值。
    {
        const float s[3] = {0.5f, -0.5f, -1.0f};
        unsigned char raw[64];
        float back[3];
        VaioConvertFloatToRing(s, raw, 3, 1, K_PCM, 16, 0);
        VaioConvertRingToFloat(raw, back, 3, 1, K_PCM, 16, 0);
        chkFloat(back[0], 0.5f, "rt pcm16 +0.5");
        chkFloat(back[1], -0.5f, "rt pcm16 -0.5");
        chkFloat(back[2], -1.0f, "rt pcm16 -1.0");
        VaioConvertFloatToRing(s, raw, 3, 1, K_PCM, 24, 24);
        VaioConvertRingToFloat(raw, back, 3, 1, K_PCM, 24, 24);
        chkFloat(back[0], 0.5f, "rt pcm24 +0.5");
        chkFloat(back[2], -1.0f, "rt pcm24 -1.0");
        VaioConvertFloatToRing(s, raw, 3, 1, K_PCM, 32, 24);
        VaioConvertRingToFloat(raw, back, 3, 1, K_PCM, 32, 24);
        chkFloat(back[0], 0.5f, "rt 24in32 +0.5");
        chkFloat(back[2], -1.0f, "rt 24in32 -1.0");
        VaioConvertFloatToRing(s, raw, 3, 1, K_FLOAT, 32, 0);
        VaioConvertRingToFloat(raw, back, 3, 1, K_FLOAT, 32, 0);
        chkFloat(back[0], 0.5f, "rt float +0.5");
        const float hot[1] = {1.5f};
        VaioConvertFloatToRing(hot, raw, 1, 1, K_PCM, 16, 0);
        VaioConvertRingToFloat(raw, back, 1, 1, K_PCM, 16, 0);
        chkFloat(back[0], 32767.0f / 32768.0f, "rt pcm16 clamp +1.5");
    }
    // 有效位深截断的可见点（TST1-43）：低位非零且恰在半 LSB，
    // 截断与四舍五入差 1 个有效 LSB，逐位断言分开两者。
    {
        // 24-in-32 正向：0x40000080 >> 8 = 0x400000（舍入会得 0x400001）
        const int32_t s[2] = {0x40000080, (int32_t)0xBFFFFF80};
        VaioConvertRingToFloat((const unsigned char*)s, out, 2, 1, K_PCM, 32, 24);
        chkExact(out[0], 0.5f, "in32 valid24 truncates low bits (+)");
        // 负向算术右移向 -inf 截断：0xBFFFFF80(=-4194304.5 个
        // 有效 LSB) >> 8 = -4194305（舍入/向零截断都会得 -4194304）
        chkExact(out[1], -4194305.0f / 8388608.0f,
                 "in32 valid24 truncates low bits (-)");
        // 20-in-32：低 12 位半 LSB 同理
        const int32_t t[1] = {0x40000800};
        VaioConvertRingToFloat((const unsigned char*)t, out, 1, 1, K_PCM, 32, 20);
        chkExact(out[0], 0.5f, "in32 valid20 truncates low bits");
        // 写侧量化向零截断（非四舍五入、非 floor）：
        // (16384.9)/32768 -> 16384；负向 -> -16384 而非 -16385。
        const float q[2] = {16384.9f / 32768.0f, -16384.9f / 32768.0f};
        unsigned char raw[64];
        float back[2];
        VaioConvertFloatToRing(q, raw, 2, 1, K_PCM, 16, 0);
        VaioConvertRingToFloat(raw, back, 2, 1, K_PCM, 16, 0);
        chkExact(back[0], 0.5f, "write pcm16 truncates toward zero (+)");
        chkExact(back[1], -0.5f, "write pcm16 truncates toward zero (-)");
    }
    // 双向钳制（TST1-43）：负向超幅与各格式正向超幅都钉极值；
    // float 直通不钳（>1 原样）。
    {
        unsigned char raw[64];
        float back[2];
        const float hot[2] = {1.5f, -1.5f};
        VaioConvertFloatToRing(hot, raw, 2, 1, K_PCM, 16, 0);
        VaioConvertRingToFloat(raw, back, 2, 1, K_PCM, 16, 0);
        chkExact(back[0], 32767.0f / 32768.0f, "clamp pcm16 +1.5");
        chkExact(back[1], -1.0f, "clamp pcm16 -1.5");
        VaioConvertFloatToRing(hot, raw, 2, 1, K_PCM, 24, 24);
        VaioConvertRingToFloat(raw, back, 2, 1, K_PCM, 24, 24);
        chkExact(back[0], 8388607.0f / 8388608.0f, "clamp pcm24 +1.5");
        chkExact(back[1], -1.0f, "clamp pcm24 -1.5");
        VaioConvertFloatToRing(hot, raw, 2, 1, K_PCM, 32, 24);
        VaioConvertRingToFloat(raw, back, 2, 1, K_PCM, 32, 24);
        chkExact(back[0], 8388607.0f / 8388608.0f, "clamp 24in32 +1.5");
        chkExact(back[1], -1.0f, "clamp 24in32 -1.5");
        VaioConvertFloatToRing(hot, raw, 2, 1, K_FLOAT, 32, 0);
        VaioConvertRingToFloat(raw, back, 2, 1, K_FLOAT, 32, 0);
        chkExact(back[0], 1.5f, "float passthrough unclamped +1.5");
        chkExact(back[1], -1.5f, "float passthrough unclamped -1.5");
    }
    // 支持矩阵
    chkBool(VaioRingFormatSupported(K_UNSPEC, 16, 0), true,  "sup legacy 16");
    chkBool(VaioRingFormatSupported(K_UNSPEC, 32, 0), true,  "sup legacy 32");
    chkBool(VaioRingFormatSupported(K_UNSPEC, 24, 0), false, "sup legacy 24 unknown");
    chkBool(VaioRingFormatSupported(K_PCM, 16, 16), true,  "sup pcm16");
    chkBool(VaioRingFormatSupported(K_PCM, 24, 24), true,  "sup pcm24 packed");
    chkBool(VaioRingFormatSupported(K_PCM, 32, 24), true,  "sup 24-in-32");
    chkBool(VaioRingFormatSupported(K_PCM, 32, 32), true,  "sup int32");
    chkBool(VaioRingFormatSupported(K_PCM, 32, 20), true,  "sup 20-in-32");
    chkBool(VaioRingFormatSupported(K_FLOAT, 32, 0),  true,  "sup float32");
    chkBool(VaioRingFormatSupported(K_FLOAT, 16, 0),  false, "sup float16 nonsense");
    chkBool(VaioRingFormatSupported(K_PCM, 16, 24), false, "sup valid>container");
    chkBool(VaioRingFormatSupported(K_PCM, 24, 16), false, "sup packed24 valid16");
    chkBool(VaioRingFormatSupported(K_UNKNOWN, 32, 32), false, "sup unknown kind");
    // WIN-13: 32 容器有效位深合法集 8..32；满幅/NaN/Inf 不得翻转或 UB。
    chkBool(VaioRingFormatSupported(K_PCM, 32, 7), false, "sup 7-in-32 rejected");
    chkBool(VaioRingFormatSupported(K_PCM, 32, 8), true,  "sup 8-in-32");
    {
        const float edge[4] = {1.0f, -1.0f,
                               std::numeric_limits<float>::quiet_NaN(),
                               std::numeric_limits<float>::infinity()};
        int32_t raw32[4];
        VaioConvertFloatToRing(edge, (unsigned char*)raw32, 4, 1, K_PCM, 32, 32);
        chkBool(raw32[0] == INT32_MAX, true, "win13 valid32 +1.0 -> max");
        chkBool(raw32[1] == INT32_MIN, true, "win13 valid32 -1.0 -> min");
        chkBool(raw32[2] == 0, true, "win13 NaN -> 0");
        chkBool(raw32[3] == INT32_MAX, true, "win13 +Inf -> max");
        const float neg[1] = {-1.0f};
        VaioConvertFloatToRing(neg, (unsigned char*)raw32, 1, 1, K_PCM, 32, 8);
        chkBool(raw32[0] == INT32_MIN, true, "win13 valid8 -1.0 -> min");
    }

    std::printf(failures ? "VAIO FORMATS: FAIL (%d)\n" : "VAIO FORMATS: ALL PASS\n",
                failures);
    return failures ? 1 : 0;
}
'''


def check(cond, detail):
    print(('PASS  ' if cond else 'FAIL  ') + detail)
    return cond


def strip_cpp_comments(text):
    """剥 // 与 /* */ 注释（字符串字面量内不剥），源码子串/计数
    断言只认代码、不认注释（TST1-43：旧 '32-bit PCM container'
    计数命中的全是注释）。"""
    out = []
    i, n = 0, len(text)
    while i < n:
        if text.startswith('//', i):
            j = text.find('\n', i)
            i = n if j < 0 else j
        elif text.startswith('/*', i):
            j = text.find('*/', i + 2)
            i = n if j < 0 else j + 2
            out.append(' ')
        elif text[i] in '"\'':
            quote = text[i]
            out.append(quote)
            i += 1
            while i < n:
                out.append(text[i])
                if text[i] == '\\' and i + 1 < n:
                    out.append(text[i + 1])
                    i += 2
                    continue
                if text[i] == quote:
                    i += 1
                    break
                i += 1
        else:
            out.append(text[i])
            i += 1
    return ''.join(out)


def read(path):
    return strip_cpp_comments(
        open(path, encoding='utf-8', errors='replace').read())


def ipc_fmt_kinds():
    """从 AuraVaioIpc.h 解析 AURA_VAIO_FMT_* 真值（去注释后锚定
    #define 行）；解析不到返回 None，调用方判 FAIL 不得回退旧号。"""
    ipc = read(IPC)
    kinds = {}
    for name in ('UNSPEC', 'PCM', 'FLOAT'):
        m = re.search(r'(?m)^#define\s+AURA_VAIO_FMT_%s\s+(\d+)\s*$' % name,
                      ipc)
        if m is None:
            return None
        kinds[name] = int(m.group(1))
    if len(set(kinds.values())) != 3:
        return None
    return kinds


def main():
    ok = True

    tables = read(os.path.join(DRV, 'AuraVaoTables.h'))
    ok &= check(tables.count('sizeof(KSDATARANGE_AUDIO),') == 17 and
                tables.count('AURA_CAPTURE_RANGE(') == 25,  # 1 macro + 24 entries
                '引脚表：渲染 16 条 + 捕获 24 条（3 速率 x 2/8ch x 4 位深）')
    # WIN-21：捕获 pin 只发布 48000/2ch/float32 一条固定范围；渲染的
    # 16 条宽范围表仍由上面的精确序列断言守住。
    cap_at = tables.find('KSDATARANGE_AUDIO AuraWaveCaptureDataRangesStream[]')
    cap_ptrs = tables.find('AuraWaveCaptureDataRangePointersStream[]')
    cap_tbl = tables[cap_at:cap_ptrs] if cap_at >= 0 and cap_ptrs > cap_at else ''
    ok &= check(cap_tbl.count('AURA_CAPTURE_RANGE(') == 24 and
                cap_tbl.count('48000') == 8 and
                cap_tbl.count('44100') == 8 and
                cap_tbl.count('96000') == 8 and
                cap_tbl.count('AURA_CAPTURE_RANGE(2,') == 12 and
                cap_tbl.count('AURA_CAPTURE_RANGE(8,') == 12,
                '捕获表：24 条（48k/44.1k/96k x 2/8ch x PCM16/24/32/float）')
    ok &= check(tables.count(
                'SIZEOF_ARRAY(AuraWaveCaptureDataRangePointersStream)') == 1,
                '捕获 pin：DataRange 指针表指向 48k/2ch 范围族')
    # 去注释后逐条解析 (子类型, 位深下限, 位深上限) 精确序列：
    # 每声道数 float32/PCM16 各一（旧）+ PCM24 紧密/PCM32 容器
    # 各一（新）。旧计数 '32-bit PCM container' 只命中注释，
    # 范围删了注释留着照样绿（TST1-43）。
    ranges = [(sub, int(lo), int(hi)) for sub, lo, hi in re.findall(
        r'STATICGUIDOF\(KSDATAFORMAT_SUBTYPE_(\w+)\).*?'
        r'(\d+),\s*(\d+),\s*44100', tables, re.S)]
    want_ranges = ([('IEEE_FLOAT', 32, 32), ('PCM', 16, 16)] * 4
                   + [('PCM', 24, 24), ('PCM', 32, 32)] * 4)
    ok &= check(ranges == want_ranges,
                '引脚表：16 条范围 (子类型,位深) 序列精确 '
                '(float32/pcm16 x4 + pcm24/pcm32容器 x4) got=%r' % (ranges,))

    inter = read(os.path.join(DRV, 'MiniportWaveRT.cpp'))
    ok &= check('Samples.wValidBitsPerSample' in inter and
                'reqValidBits = clientWfe' in inter,
                '交集：读取客户端 wValidBitsPerSample')
    ok &= check('wValidBitsPerSample = (WORD)reqValidBits' in inter,
                '交集：resultant 回写有效位深（非容器位深）')

    ctrl = read(os.path.join(DRV, 'ControlDevice.cpp'))
    ok &= check('g_ulRingDataSize' in ctrl and
                'AURA_VAIO_RING_DATA_ALIGNMENT' in ctrl,
                '环：dataSize 内核真值按 288 贴格')
    stream = read(os.path.join(DRV, 'MiniportWaveRTStream.cpp'))
    ok &= check(stream.count('AuraExtractFormatKind') >= 3,
                '流：格式类别/有效位深提取（定义 + Init/SetFormat 两调用）')

    ipc = read(IPC)
    kinds = ipc_fmt_kinds()
    ok &= check('(1024 * 1024)' in ipc and kinds is not None,
                'IPC：环 1MiB + AURA_VAIO_FMT_* 常量可解析且互异 '
                'kinds=%r' % (kinds,))

    bridge = read(os.path.join(BRG, 'VaioBridge.cpp'))
    ok &= check('VaioRingFormatSupported(ringFmtKind, ringBits, ringValidBits)'
                in bridge,
                '桥：泵按格式模型设门（不支持的组合诚实失败）')
    ok &= check('snapKind == pHeader->FormatKind' in bridge,
                '桥：几何元组含 FormatKind（同形切换可察觉）')

    cxx = None
    for cand in ('g++', 'clang++', 'c++'):
        if shutil.which(cand):
            cxx = cand
            break
    if cxx is None:
        print('smoke_vaio_formats: SKIP numeric part (no host C++ compiler)')
    elif kinds is None:
        ok &= check(False, 'IPC kind 常量不可解析，数值门拒绝用旧号回退')
    else:
        os.makedirs(BUILD, exist_ok=True)
        shutil.copy(os.path.join(BRG, 'VaioSampleConvert.h'),
                    os.path.join(BUILD, 'VaioSampleConvert.h'))
        main_cpp = (MAIN
                    .replace('__K_UNSPEC__', str(kinds['UNSPEC']))
                    .replace('__K_PCM__', str(kinds['PCM']))
                    .replace('__K_FLOAT__', str(kinds['FLOAT']))
                    .replace('__K_UNKNOWN__',
                             str(max(kinds.values()) + 100)))
        with open(os.path.join(BUILD, 'main.cpp'), 'w', encoding='utf-8') as fh:
            fh.write(main_cpp)
        exe = os.path.join(BUILD, 'vaio_formats_test')
        r = subprocess.run([cxx, '-std=c++17', '-O1', '-o', exe,
                            os.path.join(BUILD, 'main.cpp')],
                           capture_output=True, text=True, errors="replace", timeout=300)
        if r.returncode != 0:
            print(r.stdout)
            print(r.stderr)
            ok &= check(False, '宿主编译失败')
        else:
            r = subprocess.run([exe], capture_output=True, text=True, errors="replace",
                               timeout=120)
            sys.stdout.write(r.stdout)
            if r.stderr:
                sys.stderr.write(r.stderr)
            ok &= check(r.returncode == 0, '格式转换数值实跑')

    print('smoke_vaio_formats: ' + ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
