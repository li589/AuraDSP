# -*- coding: utf-8 -*-
"""Android JNI 音频泵的几何钉死主机夹具（2026-12-05 五域审查 T9）。

`engine/platform/android/audio_pump_android.cpp` 只依赖 `<jni.h>`、引擎 C 头和
标准库，所以可以在主机上把**真实源码**接到**真实引擎产物**上编译运行：本门禁
现场编译并执行它，验证「泵固定立体声缓冲、引擎几何不得把宽度带偏」。

  J1 正常路径：active 几何 2 声道 → 带期望几何处理（liveprog 半增益脚本让
     输出=输入×0.5，可一眼区分处理与直通）；立体声之外的守卫区不被写。
  J2 channels.count=6 只发布 pending：JNI 块仍按 2 声道处理，pending 不被激活，
     守卫区不被写（修复前的无期望几何入口会在本块把它激活）。
  J3 另一宿主把 active 激活成 6 声道后：JNI 块必须按 2 声道直通（输出=输入），
     守卫区不被写，且不改动几何。
  R  反向对照：修复前（a883f077）的 `nativeProcess` 直接调 `auradsp_process`，
     同一 J2/J3 场景下守卫区被改写、pending 被激活——证明信号是活的。

用法：python test/smoke/smoke_android_jni_geometry.py
      （退出码 0 = 全绿；缺引擎产物或 C++ 编译器时 SKIP）
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import current_platform, find_engine_lib  # noqa: E402

ENGINE_INCLUDE = os.path.join(ROOT, "engine")
PUMP_SOURCE_REL = "engine/platform/android/audio_pump_android.cpp"
PUMP_SOURCE = os.path.join(ROOT, *PUMP_SOURCE_REL.split("/"))
PRE_FIX_COMMIT = "a883f077"  # T5 落成提交：T9 尚未实施的最后一个版本
COMPILE_SECONDS = 180
RUN_SECONDS = 60
SANITIZER_TOKENS = ("addresssanitizer", "undefinedbehaviorsanitizer", "asan:", "ubsan:",
                    "runtime error:")
# TST1-50：当前变体通过判据须核对断言名全集与 ALL PASS 汇总——只看
# rc=0/无 FAIL 时驱动提前 return 0、检查被删光也全绿。
EXPECTED_PASS = (
    "J1 engine created",
    "J1 script compiled",
    "J1 script enabled",
    "J1 processed: output = 0.5 * input",
    "J1 guard beyond stereo untouched",
    "J1 active geometry stays 2ch",
    "J2 6ch pending published",
    "J2 processed at stereo despite 6ch pending",
    "J2 guard untouched under pending",
    "J2 pending stays unactivated",
    "J3 activate 6ch via process_geometry",
    "J3 active is 6ch now",
    "J3 passthrough when active geometry is not stereo",
    "J3 guard untouched in passthrough",
    "J3 passthrough does not change geometry",
)
# 反向对照必须红在判别断言上（任意 FAIL 如引擎创建失败不算信号活）。
DISCRIMINATING_FAIL = (
    "J2 processed at stereo despite 6ch pending",
    "J2 guard untouched under pending",
    "J2 pending stays unactivated",
    "J3 passthrough when active geometry is not stereo",
    "J3 guard untouched in passthrough",
    "J3 passthrough does not change geometry",
)

JNI_SHIM = r'''#pragma once
/* 最小 JNI 垫片：泵只用到 GetDirectBufferAddress；jobject 直接当作数据指针。 */
#include <cstdint>
typedef int32_t jint;
typedef int64_t jlong;
typedef void* jobject;
#define JNIEXPORT
#define JNICALL
struct JNIEnv {
    float* GetDirectBufferAddress(jobject buf) const {
        return static_cast<float*>(buf);
    }
};
'''

DRIVER = r'''#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

extern "C" {
#include "auradsp_engine.h"
}

#include <jni.h>

extern "C" void Java_com_auradsp_app_AudioEngineBridge_nativeProcess(JNIEnv*, jobject, jlong,
                                                                    jobject, jobject, jint);

static int g_fail = 0;
static void check(bool ok, const char* what) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++g_fail;
}

static constexpr size_t kN = 192;      /* 帧数 */
static constexpr size_t kLive = kN * 2; /* 立体声活区（float 数） */
static constexpr size_t kCap = kN * 8;  /* 缓冲容量：守卫区足够容纳 8 声道 */
static constexpr float kIn = 0.25f;
static constexpr float kGuard = 7.0f;

struct Buf {
    std::vector<float> v;
    explicit Buf(bool live) : v(kCap, kGuard) {
        if (live) {
            for (size_t i = 0; i < kLive; ++i) v[i] = kIn;
        }
    }
};

static bool guard_intact(const Buf& b) {
    for (size_t i = kLive; i < b.v.size(); ++i) {
        if (std::fabs(b.v[i] - kGuard) > 1e-6f) return false;
    }
    return true;
}
static bool is_half(const Buf& b) {
    for (size_t i = 0; i < kLive; ++i) {
        if (std::fabs(b.v[i] - kIn * 0.5f) > 1e-6f) return false;
    }
    return true;
}
static bool is_pass(const Buf& b) {
    for (size_t i = 0; i < kLive; ++i) {
        if (std::fabs(b.v[i] - kIn) > 1e-6f) return false;
    }
    return true;
}

static void pumpBlock(jlong handle, Buf& in, Buf& out) {
    JNIEnv env;
    Java_com_auradsp_app_AudioEngineBridge_nativeProcess(
            &env, nullptr, handle, reinterpret_cast<jobject>(in.v.data()),
            reinterpret_cast<jobject>(out.v.data()), static_cast<jint>(kN));
}

int main() {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    auradsp_handle h = auradsp_create(48000.0f, static_cast<int>(kN));
    check(h != nullptr, "J1 engine created");
    if (!h) return 1;

    /* liveprog 半增益：处理过的块输出 = 输入 × 0.5，与直通（= 输入）可区分。 */
    /* 引擎要求有 @init 段（空段也报 Syntax error）；gain 常量做半增益。 */
    const char* code = "desc:t\n@init\ngain = 0.5;\n@sample\nspl0 *= gain;\nspl1 *= gain;\n";
    int32_t one = 1;
    check(auradsp_set_param(h, "liveprog.code", code,
                            static_cast<uint32_t>(std::strlen(code))) ==
                            AURADSP_OK,
          "J1 script compiled");
    check(auradsp_set_param(h, "liveprog.enable", &one, 4) == AURADSP_OK, "J1 script enabled");

    auradsp_geometry g{};

    /* J1 正常路径 */
    {
        Buf in(true), out(false);
        pumpBlock(reinterpret_cast<jlong>(h), in, out);
        check(is_half(out), "J1 processed: output = 0.5 * input");
        check(guard_intact(out), "J1 guard beyond stereo untouched");
        check(auradsp_get_active_geometry(h, &g) == AURADSP_OK && g.channels == 2,
              "J1 active geometry stays 2ch");
    }

    /* J2 只发布 6 声道 pending：JNI 块不得激活它 */
    uint64_t gen = 0;
    check(auradsp_request_geometry(h, 6, 0, &gen) == AURADSP_OK && gen != 0,
          "J2 6ch pending published");
    {
        Buf in(true), out(false);
        pumpBlock(reinterpret_cast<jlong>(h), in, out);
        check(is_half(out), "J2 processed at stereo despite 6ch pending");
        check(guard_intact(out), "J2 guard untouched under pending");
        check(auradsp_get_active_geometry(h, &g) == AURADSP_OK && g.channels == 2,
              "J2 pending stays unactivated");
    }

    /* J3 另一宿主把 active 激活成 6 声道：JNI 块必须直通 */
    {
        std::vector<float> b6(kN * 6, kIn), b6out(kN * 6, 0.0f);
        auradsp_geometry g6{};
        g6.generation = gen;
        g6.channels = 6;
        g6.mode = 0;
        check(auradsp_process_geometry(h, b6.data(), b6out.data(), static_cast<int>(kN), &g6) ==
                      AURADSP_OK,
              "J3 activate 6ch via process_geometry");
        check(auradsp_get_active_geometry(h, &g) == AURADSP_OK && g.channels == 6,
              "J3 active is 6ch now");
        Buf in(true), out(false);
        pumpBlock(reinterpret_cast<jlong>(h), in, out);
        check(is_pass(out), "J3 passthrough when active geometry is not stereo");
        check(guard_intact(out), "J3 guard untouched in passthrough");
        check(auradsp_get_active_geometry(h, &g) == AURADSP_OK && g.channels == 6,
              "J3 passthrough does not change geometry");
    }

    auradsp_destroy(h);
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


def compile_variant(compiler, engine_lib, workdir, tag, source):
    platform = current_platform()
    exe = os.path.join(workdir, "jni_geometry_%s%s" % (tag, ".exe" if platform == "windows" else ""))
    cmd = [compiler, "-std=c++17", "-O1", "-Wall", "-Werror",
           "-I", os.path.join(workdir, "shim"), "-I", ENGINE_INCLUDE,
           os.path.join(workdir, "driver.cpp"), source,
           "-L", os.path.dirname(engine_lib), "-lauradsp_engine"]
    if platform == "linux":
        cmd.append("-Wl,-rpath," + os.path.dirname(engine_lib))
    cmd += ["-o", exe]
    result = subprocess.run(cmd, cwd=workdir, capture_output=True, text=True, errors="replace",
                            timeout=COMPILE_SECONDS, check=False)
    return exe, result


def run_fixture(exe, engine_lib, workdir):
    env = dict(os.environ)
    if current_platform() == "windows":
        env["PATH"] = os.path.dirname(engine_lib) + os.pathsep + env.get("PATH", "")
    try:
        result = subprocess.run([exe], cwd=workdir, env=env, capture_output=True,
                                text=True, errors="replace", timeout=RUN_SECONDS, check=False)
    except subprocess.TimeoutExpired:
        return None, "timeout after %ds" % RUN_SECONDS
    return result.returncode, (result.stdout or "") + (result.stderr or "")


def extract_pre_fix(workdir):
    result = subprocess.run(["git", "show", "%s:%s" % (PRE_FIX_COMMIT, PUMP_SOURCE_REL)],
                            cwd=ROOT, capture_output=True, check=False)
    if result.returncode != 0:
        raise RuntimeError(result.stderr.decode("utf-8", "replace").strip() or "git show failed")
    path = os.path.join(workdir, "audio_pump_prefix.cpp")
    with open(path, "wb") as handle:
        handle.write(result.stdout)
    return path


def main():
    platform = current_platform()
    if platform not in ("windows", "linux"):
        print("SKIP（主机夹具只验证过 Windows 与 Linux，当前 %s）" % platform)
        return 0
    engine_lib = os.environ.get("AURADSP_ENGINE_DLL") or find_engine_lib(platform=platform)
    if not os.path.isfile(engine_lib):
        print("SKIP（引擎产物不存在：%s）" % engine_lib)
        return 0
    compiler = find_compiler()
    if not compiler:
        print("SKIP（找不到 C++ 编译器）")
        return 0
    if not os.path.isfile(PUMP_SOURCE):
        print("FAIL  被测源码不存在：%s" % PUMP_SOURCE)
        return 1

    workdir = tempfile.mkdtemp(prefix="android_jni_geometry_")
    try:
        os.makedirs(os.path.join(workdir, "shim"))
        with open(os.path.join(workdir, "shim", "jni.h"), "w", encoding="utf-8",
                  newline="\n") as handle:
            handle.write(JNI_SHIM)
        with open(os.path.join(workdir, "driver.cpp"), "w", encoding="utf-8",
                  newline="\n") as handle:
            handle.write(DRIVER)

        exe, build = compile_variant(compiler, engine_lib, workdir, "current", PUMP_SOURCE)
        if build.returncode != 0:
            print("FAIL  编译失败（当前 audio_pump_android.cpp，rc=%d）：" % build.returncode)
            print((build.stdout or "") + (build.stderr or ""))
            return 1
        rc, output = run_fixture(exe, engine_lib, workdir)
        for line in output.splitlines():
            if line.startswith(("PASS", "FAIL", "====")):
                print(line)
        if rc is None:
            print("FAIL  夹具%s" % output)
            return 1
        if rc != 0 or "FAIL  " in output:
            print("FAIL  夹具 rc=%d" % rc)
            return 1
        missing = [label for label in EXPECTED_PASS
                   if ("PASS  " + label) not in output.splitlines()]
        if missing or "==== ALL PASS (fail=0)" not in output.splitlines() \
                or output.count("PASS  ") < len(EXPECTED_PASS):
            print("FAIL  夹具断言不全（缺 %s；PASS 数 %d/%d；ALL PASS 汇总 %s）"
                  % (missing, output.count("PASS  "), len(EXPECTED_PASS),
                     "有" if "==== ALL PASS (fail=0)" in output else "无"))
            return 1
        if any(token in output.lower() for token in SANITIZER_TOKENS):
            print("FAIL  夹具输出了消毒器报告")
            return 1
        print("PASS  T9 当前源码：J1/J2/J3 全绿")

        # 反向对照：修复前的 nativeProcess 直接走无期望几何入口
        try:
            pre_source = extract_pre_fix(workdir)
        except (RuntimeError, OSError) as exc:
            print("FAIL  反向对照不可用（git show %s）：%s" % (PRE_FIX_COMMIT, exc))
            return 1
        pre_exe, pre_build = compile_variant(compiler, engine_lib, workdir, "prefix", pre_source)
        if pre_build.returncode != 0:
            print("FAIL  编译失败（修复前 audio_pump_android.cpp，rc=%d）：" % pre_build.returncode)
            print((pre_build.stdout or "") + (pre_build.stderr or ""))
            return 1
        pre_rc, pre_output = run_fixture(pre_exe, engine_lib, workdir)
        pre_fail_lines = [line for line in pre_output.splitlines() if line.startswith("FAIL  ")]
        discriminating = [line for line in pre_fail_lines
                          if line[len("FAIL  "):] in DISCRIMINATING_FAIL]
        if pre_rc is None or pre_rc == 0 or not discriminating:
            print("FAIL  反向对照：修复前源码未在判别断言上变红（rc=%s，FAIL 行 %s）"
                  % (pre_rc, pre_fail_lines))
            for line in pre_output.splitlines():
                if line.startswith(("PASS", "FAIL", "====")):
                    print("      " + line)
            return 1
        print("PASS  反向对照：修复前源码变红（rc=%s，%d 项断言失败，如 J2/J3 守卫区被改写）"
              % (pre_rc, len(pre_fail_lines)))
    finally:
        shutil.rmtree(workdir, ignore_errors=True)

    print("ALL PASS：Android JNI 泵几何钉死（真实源码 + 真实引擎产物；反向对照变红）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
