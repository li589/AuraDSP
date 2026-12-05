# -*- coding: utf-8 -*-
"""Android 效果库（libauradsp_effect.so）HAL 契约门禁（2026-12-05，审查 P0）。

钉住 docs/20-执行/五域审查复核与修复计划-2026-12-05.md 的 T1/T2/T3：

  A. 源码契约（任意平台，不依赖 NDK / adb）
     A1 setParameter 显式接住 Parameter::specific 与 offload / sinkMetadata /
        sourceMetadata，default 分支不再对非活动 tag 取 specific
        （原先落进 __assert2，直接中止 hal_audio_default）；
     A2 任何路径都不再从输出 FMQ 读取（本进程是它的生产者）；
     A3 工作缓冲容量与单次读取量只由 registrar/DataPlaneLimits.h 决定；
     A4 引擎包装只走带期望几何的 auradsp_process_geometry，open()/reset() 都
        重新钉死打开宽度；
     A5 channels.count / channels.mode 不经 named 参数面放行；
     A6 open() 持锁时不再调用 close()（自锁），几何只接受 2/4/6/8；
     A7 AidlEffectBase::open 先让引擎校验配置再分配资源，引擎打开后的三个
        失败出口统一回收（此前失败后不关引擎、不清 FMQ / EventFlag）。
  B. 主机夹具（有 C++ 编译器时；缺失则内部 SKIP）：直接编译
     DataPlaneLimits.h，断言容量与分块规则，含「漏拍后可读量 2x」场景。
  C. 反向自检：把修复前的源码形态喂给同一组检查，必须逐条报出。

本门禁只做静态契约与纯计算夹具。活体行为分两层另设：引擎语义见
smoke_geometry_pin.py，包装层（真实 AuradspEngine.cpp 接真实引擎产物）见
smoke_android_hal_engine_host.py。

用法：python test/smoke/smoke_android_hal_contract.py（退出码 0 = 全绿）
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HAL = os.path.join(ROOT, "core", "android", "hal")
EFFECT_BASE = os.path.join(HAL, "src", "AidlEffectBase.cpp")
ENGINE = os.path.join(HAL, "effect", "AuradspEngine.cpp")
LIMITS_H = os.path.join(HAL, "include", "registrar", "DataPlaneLimits.h")

FAIL = []

# 违反项代码 → 人读说明。顺序即输出顺序。
VIOLATION_TEXT = {
    "A1.no_specific_case": "setParameter 缺 case Parameter::specific",
    "A1.ignored_tag": "setParameter 未显式接住 offload/sinkMetadata/sourceMetadata",
    "A1.default_gets_specific": "setParameter default 分支对非活动 tag 取 specific（__assert2 中止进程）",
    "A1.specific_not_forwarded": "setParameter 不再把 specific 转给 setParameterSpecific",
    "A2.output_mq_read": "从输出 FMQ 读取（本进程是它的生产者，框架等待的产出会被丢弃）",
    "A3.sizing_not_single_sourced": "工作缓冲容量未经 DataPlaneLimits.h 规则计算",
    "A3.chunk_not_single_sourced": "单次读取量未经 DataPlaneLimits.h 规则计算",
    "A3.unbounded_input_read": "输入 FMQ 仍按 availableToRead() 整量读进工作缓冲",
    "A4.plain_process": "引擎包装仍调用无期望几何的 auradsp_process",
    "A4.no_geometry_request": "open/reset 未请求并钉死引擎几何",
    "A4.process_not_pinned": "process 未走带期望几何的 auradsp_process_geometry",
    "A5.named_geometry_not_rejected": "channels.count/channels.mode 仍可经 named 参数面改写引擎几何",
    "A6.open_calls_close": "open() 持锁调用 close()（非递归锁自锁）",
    "A6.open_channel_range": "open() 未把几何限制在 2/4/6/8",
    "A7.open_failure_cleanup": "AidlEffectBase::open 在引擎打开后的失败路径未回收资源，或引擎未先于资源打开",
}


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def function_body(text, signature):
    """返回以 signature 起始的函数定义（签名行到配对的右花括号）；找不到返回 None。"""
    start = text.find(signature)
    if start < 0:
        return None
    brace = text.find("{", start)
    if brace < 0:
        return None
    depth = 0
    for i in range(brace, len(text)):
        ch = text[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
    return None


def violations(effect_base_cpp, engine_cpp, limits_h):
    """源码契约的纯函数形式：返回违反项代码列表（空 = 通过）。供反向自检复用。"""
    v = []

    set_param = function_body(effect_base_cpp,
                              "AidlEffectBase::setParameter(const Parameter& in_param)") or ""
    if not re.search(r"case\s+Parameter::specific\s*:", set_param):
        v.append("A1.no_specific_case")
    if not all(re.search(r"case\s+Parameter::%s\s*:" % tag, set_param)
               for tag in ("offload", "sinkMetadata", "sourceMetadata")):
        v.append("A1.ignored_tag")
    tail = re.search(r"default\s*:(.*)$", set_param, re.S)
    if tail and "get<Parameter::specific>" in tail.group(1):
        v.append("A1.default_gets_specific")
    if "setParameterSpecific(in_param.get<Parameter::specific>())" not in set_param:
        v.append("A1.specific_not_forwarded")

    if re.search(r"mOutputMQ\s*->\s*read\s*\(", effect_base_cpp):
        v.append("A2.output_mq_read")

    if "dataPlaneWorkFloats(" not in effect_base_cpp or (
            limits_h and "dataPlaneWorkFloats(" not in limits_h):
        v.append("A3.sizing_not_single_sourced")
    if "dataPlaneChunkFloats(" not in effect_base_cpp or (
            limits_h and "dataPlaneChunkFloats(" not in limits_h):
        v.append("A3.chunk_not_single_sourced")
    if re.search(r"mInputMQ\s*->\s*read\s*\(\s*mWorkBuffer\.data\(\)\s*,\s*"
                 r"mInputMQ\s*->\s*availableToRead\s*\(\s*\)\s*\)", effect_base_cpp):
        v.append("A3.unbounded_input_read")

    if re.search(r"\bauradsp_process\s*\(", engine_cpp):
        v.append("A4.plain_process")
    if "auradsp_request_geometry(" not in engine_cpp:
        v.append("A4.no_geometry_request")
    process_body = function_body(engine_cpp, "void AuradspEngine::process(") or ""
    pinned_everywhere = all(
        "pinGeometryLocked(" in (function_body(engine_cpp, sig) or "")
        for sig in ("bool AuradspEngine::open(", "void AuradspEngine::reset()"))
    if ("auradsp_process_geometry(" not in process_body or
            "mPinned" not in process_body or not pinned_everywhere):
        v.append("A4.process_not_pinned")

    set_named = function_body(engine_cpp, "bool AuradspEngine::setNamedParam(") or ""
    if ("isPinnedGeometryId(" not in set_named or
            not all('"%s"' % pid in engine_cpp
                   for pid in ("channels.count", "channels.mode"))):
        v.append("A5.named_geometry_not_rejected")

    open_body = function_body(engine_cpp, "bool AuradspEngine::open(") or ""
    if re.search(r"(?<![A-Za-z_])close\s*\(\s*\)\s*;", open_body):
        v.append("A6.open_calls_close")
    if not all(tok in open_body for tok in ("channels != 2", "channels != 4",
                                            "channels != 6", "channels != 8")):
        v.append("A6.open_channel_range")

    # A7：AidlEffectBase::open 在引擎打开之后的三个失败出口（FMQ 无效、EventFlag
    # 创建失败、初始 specific 被拒）都必须回收资源；引擎打开挪到分配之前。
    base_open = function_body(effect_base_cpp, "::ndk::ScopedAStatus AidlEffectBase::open(") or ""
    engine_open_at = base_open.find("mEngine->open(")
    first_alloc_at = base_open.find("make_shared<StatusMQ>")
    if (base_open.count("releaseResourcesLocked();") < 3 or engine_open_at < 0 or
            first_alloc_at < 0 or engine_open_at > first_alloc_at):
        v.append("A7.open_failure_cleanup")

    # 去重并保持声明顺序
    seen = set(v)
    return [code for code in VIOLATION_TEXT if code in seen]


def source_contract():
    for path in (EFFECT_BASE, ENGINE, LIMITS_H):
        check("源码存在 %s" % os.path.relpath(path, ROOT).replace(os.sep, "/"),
              os.path.isfile(path), path)
    if FAIL:
        return
    found = violations(read(EFFECT_BASE), read(ENGINE), read(LIMITS_H))
    for code in VIOLATION_TEXT:
        check("HAL 源码契约 %s" % code, code not in found,
              VIOLATION_TEXT[code])


# 修复前的源码形态（节选自 244ae184，去掉与本检查无关的行）。
PRE_FIX_EFFECT_BASE = r'''
::ndk::ScopedAStatus AidlEffectBase::setParameter(const Parameter& in_param) {
    std::lock_guard lg(mMutex);
    switch (in_param.getTag()) {
        case Parameter::deviceDescription:
            break;  // accepted, ignored
        default:
            return setParameterSpecific(in_param.get<Parameter::specific>());
    }
    return ::ndk::ScopedAStatus::ok();
}
::ndk::ScopedAStatus AidlEffectBase::command(CommandId in_commandId) {
        case CommandId::RESET:
            if (mState != State::INIT) {
                mEngine->reset();
                if (mInputMQ) mInputMQ->read(mWorkBuffer.data(), mInputMQ->availableToRead());
                if (mOutputMQ) mOutputMQ->read(mWorkBuffer.data(), mOutputMQ->availableToRead());
            }
}
void AidlEffectBase::open(const Parameter::Common& common) {
    mStatusMQ = std::make_shared<StatusMQ>(1, true);
    if (!mEngine->open(48000, 2, 1024)) return ::ndk::ScopedAStatus::ok();
    mWorkBuffer.resize(std::max(inFloats, outFloats));
}
'''
PRE_FIX_ENGINE = r'''
bool AuradspEngine::open(int sampleRate, int channels, size_t framesPerBuffer) {
    if (channels < 1 || channels > AURADSP_CH_MAX) {
        return false;
    }
    if (mHandle) close();
    return true;
}
void AuradspEngine::process(const float* in, float* out, size_t frames, int channels) {
    auradsp_process(mHandle, in, out, static_cast<int>(frames));
}
void AuradspEngine::reset() {
    if (fresh) {
        auradsp_destroy(mHandle);
        mHandle = fresh;
    }
}
bool AuradspEngine::setNamedParam(const char* id, const void* value, size_t bytes) {
    return setEngineParam(id, value, static_cast<uint32_t>(bytes));
}
'''
EXPECTED_REVERSE = [
    "A1.no_specific_case",
    "A1.ignored_tag",
    "A1.default_gets_specific",
    "A2.output_mq_read",
    "A3.sizing_not_single_sourced",
    "A3.chunk_not_single_sourced",
    "A3.unbounded_input_read",
    "A4.plain_process",
    "A4.no_geometry_request",
    "A4.process_not_pinned",
    "A5.named_geometry_not_rejected",
    "A6.open_calls_close",
    "A6.open_channel_range",
    "A7.open_failure_cleanup",
]


FIXED_EFFECT_BASE = (
    '::ndk::ScopedAStatus AidlEffectBase::setParameter(const Parameter& in_param) {\n'
    '        case Parameter::offload:\n'
    '        case Parameter::sinkMetadata:\n'
    '        case Parameter::sourceMetadata:\n'
    '        case Parameter::specific:\n'
    '            return setParameterSpecific(in_param.get<Parameter::specific>());\n'
    '        default:\n'
    '            return ::ndk::ScopedAStatus::fromExceptionCode(EX_ILLEGAL_ARGUMENT);\n'
    '}\n'
    '::ndk::ScopedAStatus AidlEffectBase::open(const Parameter::Common& common) {\n'
    '    if (!mEngine->open(48000, 2, 1024)) return ::ndk::ScopedAStatus::ok();\n'
    '    mStatusMQ = std::make_shared<StatusMQ>(1, true);\n'
    '    if (!mStatusMQ->isValid()) { releaseResourcesLocked(); return st; }\n'
    '    if (!mEfGroup) { releaseResourcesLocked(); return st; }\n'
    '    if (!st.isOk()) { releaseResourcesLocked(); return st; }\n'
    '    size_t workFloats, engineBlockFloats;\n'
    '    dataPlaneWorkFloats(1024, 1024, 2, 2, &workFloats, &engineBlockFloats);\n'
    '    dataPlaneChunkFloats(inAvailNow, outRoomNow, mWorkBuffer.size(), mEngineBlockFloats, 2);\n'
    '}\n')
FIXED_ENGINE = (
    'bool AuradspEngine::open(int sampleRate, int channels, size_t framesPerBuffer) {\n'
    '    if (channels != 2 && channels != 4 && channels != 6 && channels != 8) return false;\n'
    '    closeLocked();\n'
    '    if (!pinGeometryLocked(channels)) return false;\n'
    '}\n'
    'void AuradspEngine::process(const float* in, float* out, size_t frames, int channels) {\n'
    '    auradsp_process_geometry(mHandle, in, out, static_cast<int>(frames), &mPinned);\n'
    '}\n'
    'void AuradspEngine::reset() {\n'
    '    if (!pinGeometryLocked(mChannels)) return;\n'
    '}\n'
    'bool AuradspEngine::setNamedParam(const char* id, const void* value, size_t bytes) {\n'
    '    if (isPinnedGeometryId(id)) return false;\n'
    '    return true;\n'
    '}\n'
    'bool pinGeometryLocked(int channels) {\n'
    '    auradsp_request_geometry(mHandle, static_cast<int32_t>(channels), 0, &generation);\n'
    '}\n'
    'bool isPinnedGeometryId(const char* id) {\n'
    '    return std::strcmp(id, "channels.count") == 0 || std::strcmp(id, "channels.mode") == 0;\n'
    '}\n')


def reverse_self_check():
    """门禁对修复前形态必须逐条报出，否则说明检查是空转。"""
    found = violations(PRE_FIX_EFFECT_BASE, PRE_FIX_ENGINE, "")
    check("反向自检：修复前形态命中全部违反项", found == EXPECTED_REVERSE,
          "got=%s" % found)
    fixed = violations(FIXED_EFFECT_BASE, FIXED_ENGINE,
                       "dataPlaneWorkFloats( dataPlaneChunkFloats(")
    check("反向自检：修复后形态零违反", fixed == [], "got=%s" % fixed)


NATIVE = r'''
#include <algorithm>
#include <cstdio>
#include "registrar/DataPlaneLimits.h"

using namespace jamesdsp::registrar;

static int failures = 0;
static void check(const char* name, bool ok) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++failures;
}

int main() {
    // 立体声、输入输出同为 1024 帧：两条 FMQ 各 2048 float 的 2 倍。
    size_t work = 0, block = 0;
    check("sizing 1024fx2 ok", dataPlaneWorkFloats(1024, 1024, 2, 2, &work, &block));
    check("work buffer = 2x max(in,out)", work == 4096);
    check("engine block = inFrames*inCh", block == 2048);

    // 修复前的规则：chunk = min(可读, 可写)，缓冲只有 1x。漏拍后可读 2x 即越界。
    check("pre-fix rule overflows the 1x buffer in a backlog",
          std::min<size_t>(4096, 4096) > 2048);

    // 漏拍：可读 2x、可写 2x -> 单次只取一个引擎块，由外层循环分两次消化。
    check("backlog capped to one engine block",
          dataPlaneChunkFloats(4096, 4096, work, block, 2) == 2048);
    check("normal one-block read", dataPlaneChunkFloats(2048, 4096, work, block, 2) == 2048);
    check("out-room limited", dataPlaneChunkFloats(4096, 1000, work, block, 2) == 1000);
    check("odd availability floors to whole frames",
          dataPlaneChunkFloats(1501, 4096, work, block, 2) == 1500);
    check("sub-frame availability yields 0 (loop exits, no spin)",
          dataPlaneChunkFloats(1, 4096, work, block, 2) == 0);
    check("empty input yields 0", dataPlaneChunkFloats(0, 4096, work, block, 2) == 0);
    check("zero channels yields 0 (no division)", dataPlaneChunkFloats(4096, 4096, work, block, 0) == 0);

    // 不变量：任意可读/可写下，读取量整帧、不超过较小者、不超过 min(缓冲, 引擎块)。
    bool inv = true;
    for (size_t a = 0; a <= 3 * block; a += 7)
        for (size_t r = 0; r <= 3 * block; r += 11)
            for (size_t ch : {2u, 4u, 6u, 8u}) {
                const size_t c = dataPlaneChunkFloats(a, r, work, block, ch);
                inv = inv && c % ch == 0 && c <= a && c <= r && c <= work && c <= block;
            }
    check("invariants over an availability grid", inv);

    // RESET 排空模型：按缓冲分块读，有界且必然终止。
    size_t avail = 2 * block, reads = 0, largest = 0;
    while (avail) {
        const size_t n = std::min(avail, work);
        largest = std::max(largest, n);
        avail -= n;
        ++reads;
    }
    check("reset drain bounded by the work buffer", largest <= work);
    check("reset drain terminates", reads >= 1 && reads <= 2);

    // 其它几何
    size_t w6 = 0, b6 = 0;
    check("sizing 512fx6 ok", dataPlaneWorkFloats(512, 512, 6, 6, &w6, &b6));
    check("sizing 512fx6 values", w6 == 6144 && b6 == 3072);
    check("6ch backlog capped", dataPlaneChunkFloats(6144, 6144, w6, b6, 6) == 3072);
    size_t wa = 0, ba = 0;
    check("sizing 512f in / 1024f out ok", dataPlaneWorkFloats(512, 1024, 2, 2, &wa, &ba));
    check("asymmetric frames: work follows the larger side, block follows input",
          wa == 4096 && ba == 1024);
    size_t wmax = 0, bmax = 0;
    check("sizing accepts the 16384-frame ceiling",
          dataPlaneWorkFloats(16384, 16384, 8, 8, &wmax, &bmax) && wmax == 262144 && bmax == 131072);

    // 越界拒绝，且不写出参
    size_t sentinel = 12345;
    check("rejects frames above the engine ceiling",
          !dataPlaneWorkFloats(16385, 1024, 2, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects zero frames",
          !dataPlaneWorkFloats(0, 1024, 2, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects negative frames",
          !dataPlaneWorkFloats(1024, -1, 2, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects 9 channels",
          !dataPlaneWorkFloats(1024, 1024, 9, 2, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects 0 channels",
          !dataPlaneWorkFloats(1024, 1024, 2, 0, &sentinel, &sentinel) && sentinel == 12345);
    check("rejects null out-params", !dataPlaneWorkFloats(1024, 1024, 2, 2, nullptr, &sentinel));

    std::printf(failures ? "NATIVE DATA PLANE FAILURES: %d\n" : "NATIVE DATA PLANE ALL PASS\n",
                failures);
    return failures ? 1 : 0;
}
'''


def native_fixture():
    cxx = shutil.which("g++") or shutil.which("clang++") or shutil.which("c++")
    if not cxx:
        print("SKIP  主机 C++ 编译器不可用，DataPlaneLimits 夹具未编译")
        return
    with tempfile.TemporaryDirectory(prefix="auradsp_hal_contract_") as td:
        src = os.path.join(td, "data_plane_limits.cpp")
        exe = os.path.join(td, "data_plane_limits.exe")
        with open(src, "w", encoding="utf-8", newline="\n") as f:
            f.write(NATIVE)
        build = subprocess.run(
            [cxx, "-std=c++17", "-Wall", "-Werror", "-I", os.path.join(HAL, "include"),
             src, "-o", exe], capture_output=True, text=True, timeout=120)
        if build.stdout:
            sys.stdout.write(build.stdout)
        if build.stderr:
            sys.stderr.write(build.stderr)
        check("DataPlaneLimits 夹具可编译", build.returncode == 0,
              "rc=%d" % build.returncode)
        if build.returncode != 0:
            return
        run = subprocess.run([exe], capture_output=True, text=True, timeout=60)
        sys.stdout.write(run.stdout)
        if run.stderr:
            sys.stderr.write(run.stderr)
        check("DataPlaneLimits 夹具 rc=0", run.returncode == 0,
              "rc=%d" % run.returncode)


def main():
    source_contract()
    reverse_self_check()
    native_fixture()
    print("----")
    if FAIL:
        print("FAIL  smoke_android_hal_contract: %d 项未通过" % len(FAIL))
        for name in FAIL:
            print("      - " + name)
        return 1
    print("smoke_android_hal_contract: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
