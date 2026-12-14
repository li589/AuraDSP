# -*- coding: utf-8 -*-
"""smoke_gmem_region_table.py — gmem 区表账目与耗尽可诊断（P-087 / 审查登记 PLT-09）。

背景：EEL2 每个 VM 的 gmem 是 2^24 个 float（64MB）。Windows 上
engine/legacy/jdsp/Effects/aura_eel_ram.c 用「地址空间保留 + VEH 按页提交」
实现惰性物理提交，已登记的区放进一张固定上限的表（AURA_RAM_MAX_REGIONS=64）。
表满后 alloc 静默返回 NULL，有两条后果：
  (1) x[y] 直接下标不看分配结果——gmem 脚本照常编译通过，@init 一执行就对
      空基址寻址，宿主进程访问违例（P-088 修）；
  (2) 编译失败的报文只有「Syntax error at @init section」，与真写错脚本
      无从分辨（P-087 修）。

P-075 之后每个编译过的 VM 都占一个区（编译开头无条件分配，与脚本是否用到
gmem 无关），所以满表的条件是「同进程编译过的 VM 数」，不是「用到 gmem 的
脚本数」。本冒烟把这两件事分开量：

  主机夹具（Windows 与 Linux，直接驱动真实分配器，Windows 用 4 行的小上限）
    [R1] 新进程账目干净
    [R2] 上限内的区全部分配成功且互不重叠
    [R3] current == peak == 已分配数，failed == 0
    [R4] Windows：第 limit+1 个区失败且 failed 计 1；POSIX：没有表上限
    [R5] 预提交段可写；越过预提交段的地址按需提交后可写可读
    [R6] clear 把已提交前缀清零，清后仍可写
    [R7] free 归还表位：current 减一，peak 与 failed 不变
    [R8] Windows：归还的表位可复用，复用不抬高 peak
    [R9] 全部释放后 current == 0，peak 与 failed 保留

  源码登记（任意平台）
    [R10] P-087 标记在位；引擎两个 liveprog.code setter 都读账目报错

  引擎级（仅 Windows 引擎产物；POSIX 分支没有表上限，无从耗尽）
    [E1] 每个编译过的 VM 占一个区，非 gmem 脚本也算：各载入形态的耗尽点
    [E2] 区表耗尽时 gmem 脚本编译失败并带确切原因（liveprog 与 liveprogmc）。
         P-088 之前这里是宿主进程访问违例：x[y] 拿空基址寻址
    [E3] 表满时语法错误的原错误码仍在报文里（诊断不串台）；读、写、复合赋值、
         函数实参、@sample 内、可变下标、池尾下标的 gmem 访问都是干净的编译失败
    [E4] 表满后非 gmem 脚本照常编译（既有行为，钉住不恶化）
    [E5] 销毁引擎归还区：全部销毁后新引擎的 gmem 脚本重新可加载、可出声

反向对照：[R3] / [R4] 对「去掉峰值更新」「去掉失败计数」的变异副本必须变红。
[E2] 的修前红是子进程访问违例退出（第 65 台引擎），记录在
.ai/memory/2026-12-13.md。

用法：python test/smoke/smoke_gmem_region_table.py（退出码 0 = 全绿）
"""
import ctypes
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, "test"))
from engine_artifact import resolve_engine_lib  # noqa: E402

EFFECTS_DIR = os.path.join(ROOT, "engine", "legacy", "jdsp", "Effects")
RAM_C = os.path.join(EFFECTS_DIR, "aura_eel_ram.c")
PARAM_TABLE = os.path.join(ROOT, "engine", "engine_param_table.h")
PATCHES_MD = os.path.join(ROOT, "engine", "legacy", "PATCHES.md")

ON_WINDOWS = sys.platform == "win32"
# Windows 上只用 Windows 引擎产物；Linux 上引擎级无从耗尽，不解析产物。
DLL = resolve_engine_lib(platform="windows") if ON_WINDOWS else None

FIXTURE_LIMIT = 4            # Windows 夹具用的区表上限（产品构建是 64）
PRECOMMIT_FLOATS_WIN = 16384  # 夹具预提交 64KB / 4
REGION_FLOATS = 1 << 24      # 与 NSEEL_RAM_ITEMSPERBLOCK 一致
COMPILE_SECONDS = 180
RUN_SECONDS = 120

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail else ""), flush=True)
    if not cond:
        FAIL.append(name)


# ---------------------------------------------------------------------------
# 主机夹具驱动：直接调真实分配器，读账目。
# ---------------------------------------------------------------------------
DRIVER = r'''
/* aura_ram_fixture_driver.c - PLT-09 host fixture: drives the real allocator. */
#include "aura_eel_ram.h"

#include <stdint.h>
#include <stdio.h>

#ifndef TEST_LIMIT
#error "TEST_LIMIT must be defined (equals AURA_RAM_MAX_REGIONS at compile time)"
#endif
#ifndef TEST_PRECOMMIT_FLOATS
#error "TEST_PRECOMMIT_FLOATS must be defined"
#endif
#ifndef TEST_REGION_FLOATS
#error "TEST_REGION_FLOATS must be defined"
#endif

#define NALLOC 4
#define REGION_BYTES ((size_t)TEST_REGION_FLOATS * sizeof(float))

#if TEST_LIMIT > 0
#define EXPECT_PEAK NALLOC
#define EXPECT_FAILED 1
#else
#define EXPECT_PEAK (NALLOC + 1)
#define EXPECT_FAILED 0
#endif

static int g_fail = 0;

static void report(const char *label, int ok) {
    AuraRamStats st;
    aura_eel_ram_stats(&st);
    printf("%s  %s  [limit=%d current=%d peak=%d failed=%d]\n",
           ok ? "PASS" : "FAIL", label, st.limit, st.current, st.peak, st.failed);
    if (!ok) g_fail++;
}

static int spans(const void *a, const void *b) {
    uintptr_t x = (uintptr_t)a, y = (uintptr_t)b;
    return x < y + (uintptr_t)REGION_BYTES && y < x + (uintptr_t)REGION_BYTES;
}

int main(void) {
    void *region[NALLOC];
    AuraRamStats st;
    float *p;
    int ok = 1;
    int i, j;

    aura_eel_ram_stats(&st);
    report("[R1] fresh process: limit is the compiled cap, counters are zero",
           st.limit == TEST_LIMIT && st.current == 0 && st.peak == 0 && st.failed == 0);

    for (i = 0; i < NALLOC; i++) region[i] = aura_eel_ram_alloc();
    for (i = 0; i < NALLOC; i++) ok = ok && region[i] != NULL;
    for (i = 0; i < NALLOC; i++)
        for (j = i + 1; j < NALLOC; j++)
            if (region[i] && region[j]) ok = ok && !spans(region[i], region[j]);
    report("[R2] every region within the limit allocates, none overlap", ok);
    if (!ok) {
        printf("==== ABORT (alloc failed)\n");
        return 2;
    }

    aura_eel_ram_stats(&st);
    report("[R3] current == peak == allocated, failed == 0",
           st.current == NALLOC && st.peak == NALLOC && st.failed == 0);

    {
        void *extra = aura_eel_ram_alloc();
        aura_eel_ram_stats(&st);
#if TEST_LIMIT > 0
        report("[R4] region limit+1 fails with NULL and is counted once",
               extra == NULL && st.current == TEST_LIMIT && st.peak == TEST_LIMIT
               && st.failed == 1);
#else
        report("[R4] no table limit: region 5 still succeeds, failed stays 0",
               extra != NULL && st.current == NALLOC + 1 && st.peak == NALLOC + 1
               && st.failed == 0);
        if (extra) aura_eel_ram_free(extra);
#endif
    }

    p = (float *)region[0];
    p[0] = 1.0f;                              /* inside the precommitted prefix */
    p[TEST_PRECOMMIT_FLOATS + 8] = 2.0f;      /* just past the precommitted prefix */
    p[TEST_REGION_FLOATS - 1] = 3.0f;         /* last float of the region */
    report("[R5] precommitted prefix is writable; deeper pages commit on demand",
           p[0] == 1.0f && p[TEST_PRECOMMIT_FLOATS + 8] == 2.0f
           && p[TEST_REGION_FLOATS - 1] == 3.0f);

    aura_eel_ram_clear(region[0]);
    p[1] = 4.0f;
    report("[R6] clear zeroes the committed prefix; region stays writable",
           p[0] == 0.0f && p[TEST_PRECOMMIT_FLOATS + 8] == 0.0f
           && p[TEST_REGION_FLOATS - 1] == 0.0f && p[1] == 4.0f);

    aura_eel_ram_free(region[0]);
    aura_eel_ram_stats(&st);
    report("[R7] free returns the table slot: current drops, peak and failed stay",
           st.current == NALLOC - 1 && st.peak == EXPECT_PEAK
           && st.failed == EXPECT_FAILED);

#if TEST_LIMIT > 0
    {
        void *again = aura_eel_ram_alloc();
        int disjoint = 1;
        for (i = 1; i < NALLOC; i++)
            if (again && region[i]) disjoint = disjoint && !spans(again, region[i]);
        aura_eel_ram_stats(&st);
        report("[R8] a returned slot is reusable without raising the peak",
               again != NULL && st.current == TEST_LIMIT && st.peak == TEST_LIMIT
               && st.failed == 1 && disjoint);
        if (again) aura_eel_ram_free(again);
    }
#endif

    for (i = 1; i < NALLOC; i++) aura_eel_ram_free(region[i]);
    aura_eel_ram_stats(&st);
    report("[R9] after freeing everything current == 0; peak and failed persist",
           st.current == 0 && st.peak == EXPECT_PEAK && st.failed == EXPECT_FAILED);

    printf("==== %s (fail=%d)\n", g_fail ? "FAILED" : "ALL PASS", g_fail);
    return g_fail ? 1 : 0;
}
'''

COMMON_LABELS = (
    "[R1] fresh process: limit is the compiled cap, counters are zero",
    "[R2] every region within the limit allocates, none overlap",
    "[R3] current == peak == allocated, failed == 0",
    "[R5] precommitted prefix is writable; deeper pages commit on demand",
    "[R6] clear zeroes the committed prefix; region stays writable",
    "[R7] free returns the table slot: current drops, peak and failed stay",
    "[R9] after freeing everything current == 0; peak and failed persist",
)
EXPECTED_PASS_WIN = COMMON_LABELS[:3] + (
    "[R4] region limit+1 fails with NULL and is counted once",
) + COMMON_LABELS[3:6] + (
    "[R8] a returned slot is reusable without raising the peak",
    COMMON_LABELS[6],
)
EXPECTED_PASS_POSIX = COMMON_LABELS[:3] + (
    "[R4] no table limit: region 5 still succeeds, failed stays 0",
) + COMMON_LABELS[3:]

# 变异：(说明, 旧片段, 新片段, 必须变红的断言名)。旧片段必须在源码里恰好
# 出现一次，否则变异本身判 FAIL（不许空转）。
PEAK_UPDATE_WIN = "    if (g_region_count > g_region_peak) g_region_peak = g_region_count;\n"
FAIL_COUNT_WIN = (
    "        ReleaseSRWLockExclusive(&g_regions_lock);\n"
    "        VirtualFree(base, 0, MEM_RELEASE);\n"
    "        InterlockedIncrement(&g_alloc_failed);\n"
    "        return NULL;\n")
PEAK_UPDATE_POSIX = (
    "    int peak = __atomic_load_n(&g_posix_peak, __ATOMIC_SEQ_CST);\n"
    "    while (now > peak &&\n"
    "           !__atomic_compare_exchange_n(&g_posix_peak, &peak, now, 0,\n"
    "                                        __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {\n"
    "    }\n")
R3 = "[R3] current == peak == allocated, failed == 0"
MUTATIONS_WIN = (
    ("peak 不更新", PEAK_UPDATE_WIN, "", R3),
    ("满表路径不计失败", FAIL_COUNT_WIN,
     "        ReleaseSRWLockExclusive(&g_regions_lock);\n"
     "        VirtualFree(base, 0, MEM_RELEASE);\n"
     "        return NULL;\n",
     "[R4] region limit+1 fails with NULL and is counted once"),
)
MUTATIONS_POSIX = (
    ("peak 不更新", PEAK_UPDATE_POSIX, "", R3),
)


def find_c_compiler():
    """返回以本平台为目标的 C 编译器。Windows 上必须排除 MSYS 运行时版 gcc：
    它不定义 _WIN32，会把分配器编成 POSIX 分支，夹具就测不到区表。"""
    names = ("gcc", "x86_64-w64-mingw32-gcc", "cc", "clang") if ON_WINDOWS \
        else ("gcc", "cc", "clang")
    for name in names:
        path = shutil.which(name)
        if not path:
            continue
        try:
            probe = subprocess.run([path, "-dumpmachine"], capture_output=True,
                                   text=True, errors="replace", timeout=30, check=False)
        except (OSError, subprocess.TimeoutExpired):
            continue
        machine = probe.stdout.strip().lower() if probe.returncode == 0 else ""
        windows_target = "mingw" in machine or "windows" in machine or "w64" in machine
        if windows_target == ON_WINDOWS:
            return path
    return None


def read_source(path):
    with open(path, "rb") as handle:
        text = handle.read().decode("utf-8")
    crlf = "\r\n" in text
    return text.replace("\r\n", "\n"), crlf


def compile_fixture(compiler, workdir, tag, ram_source, test_limit, precommit_floats):
    exe = os.path.join(workdir, "ram_fixture_%s%s" % (tag, ".exe" if ON_WINDOWS else ""))
    defines = [
        "-DTEST_LIMIT=%d" % test_limit,
        "-DTEST_PRECOMMIT_FLOATS=%d" % precommit_floats,
        "-DTEST_REGION_FLOATS=%d" % REGION_FLOATS,
        "-DAURA_RAM_PRECOMMIT_BYTES=%d" % (precommit_floats * 4),
    ]
    if test_limit > 0:
        defines.append("-DAURA_RAM_MAX_REGIONS=%d" % test_limit)
    cmd = [compiler, "-O1", "-Wall"] + defines + ["-I", EFFECTS_DIR,
           os.path.join(workdir, "driver.c"), ram_source, "-o", exe]
    result = subprocess.run(cmd, cwd=workdir, capture_output=True, text=True,
                            errors="replace", timeout=COMPILE_SECONDS, check=False)
    return exe, result


def run_fixture(exe, compiler_dir):
    env = dict(os.environ)
    if ON_WINDOWS:
        # MinGW 运行库与编译器同目录。
        env["PATH"] = compiler_dir + os.pathsep + env.get("PATH", "")
    try:
        result = subprocess.run([exe], cwd=os.path.dirname(exe), env=env,
                                capture_output=True, text=True, errors="replace",
                                timeout=RUN_SECONDS, check=False)
    except subprocess.TimeoutExpired:
        return None, "timeout after %ds" % RUN_SECONDS
    return result.returncode, (result.stdout or "") + (result.stderr or "")


def red_labels(output):
    return [line[len("FAIL  "):].split("  [", 1)[0]
            for line in output.splitlines() if line.startswith("FAIL  ")]


def source_registration_checks():
    ram_src, _ = read_source(RAM_C)
    table, _ = read_source(PARAM_TABLE)
    patches, _ = read_source(PATCHES_MD)

    check("[R10] P-087 marker and overridable cap are in the allocator source",
          "[PATCHED-AuraDSP P-087 2026-12-13]" in ram_src
          and "#ifndef AURA_RAM_MAX_REGIONS" in ram_src
          and "#define AURA_RAM_MAX_REGIONS 64" in ram_src)
    # 两个 setter 各自在编译前取一次账目、失败时经 liveprogLoadError 报错。
    ok = True
    for setter in ("set_liveprog_code", "set_liveprogmc_code"):
        match = re.search(r"static auradsp_status %s\(.*?\n\}\n" % setter, table, re.S)
        body = match.group(0) if match else ""
        ok = ok and body.count("aura_eel_ram_stats(&ramBefore)") == 1 \
            and body.count("set_error(h, liveprogLoadError(rc, ramBefore.failed).c_str())") == 1 \
            and "set_error(h, checkErrorCode(rc))" not in body
    ok = ok and "aura_eel_ram_stats(&now)" in table \
        and "now.failed == failedBefore" in table \
        and "gmem region unavailable" in table
    check("[R10] both liveprog.code setters read the account before compiling "
          "and report through liveprogLoadError", ok)
    check("[R10] PATCHES.md carries the P-087 and P-088 entries",
          "## P-087 jdsp/Effects/aura_eel_ram.{c,h}" in patches
          and "## P-088 jdsp/Effects/eel2/nseel-compiler.c" in patches)
    # P-088：x[y] 的唯一汇合点在拿不到区时让编译失败（修前是对空基址寻址）。
    compiler, _ = read_source(os.path.join(EFFECTS_DIR, "eel2", "nseel-compiler.c"))
    match = re.search(r"opcodeRec \*nseel_createMemoryAccess\(.*?\n\}\n", compiler, re.S)
    body = match.group(0) if match else ""
    guard = re.search(r"if \(!EEL_RAM\(ctx\)\)\n\t\{.*?\n\t\}\n", body, re.S)
    check("[R10] x[y] access fails the compile when no gmem region is available",
          "[PATCHED-AuraDSP P-088 2026-12-13]" in body and guard is not None
          and "ctx->errVar = offset;" in guard.group(0)
          and body.index("if (!EEL_RAM(ctx))") < body.index("FN_MEMORY"))


def fixture_checks():
    compiler = find_c_compiler()
    if not compiler:
        print("SKIP  主机夹具：找不到以本平台为目标的 C 编译器")
        return
    expected = EXPECTED_PASS_WIN if ON_WINDOWS else EXPECTED_PASS_POSIX
    mutations = MUTATIONS_WIN if ON_WINDOWS else MUTATIONS_POSIX
    source, crlf = read_source(RAM_C)
    workdir = tempfile.mkdtemp(prefix="gmem_region_table_")
    try:
        with open(os.path.join(workdir, "driver.c"), "w", encoding="utf-8",
                  newline="\n") as handle:
            handle.write(DRIVER)

        def build_and_run(tag, ram_text):
            ram_path = os.path.join(workdir, "aura_eel_ram_%s.c" % tag)
            with open(ram_path, "w", encoding="utf-8", newline="") as handle:
                handle.write(ram_text.replace("\n", "\r\n") if crlf else ram_text)
            exe, build = compile_fixture(compiler, workdir, tag, ram_path,
                                         FIXTURE_LIMIT if ON_WINDOWS else 0,
                                         PRECOMMIT_FLOATS_WIN if ON_WINDOWS else 0)
            if build.returncode != 0:
                return None, None, build
            rc, output = run_fixture(exe, os.path.dirname(compiler))
            return rc, output, build

        rc, output, build = build_and_run("current", source)
        if rc is None:
            check("[R1-R9] 当前源码夹具跑通", False, output if output else
                  (build.stdout or "") + (build.stderr or ""))
            return
        for line in output.splitlines():
            if line.startswith(("PASS", "FAIL", "====")):
                print("      " + line)
        passed = [line for line in output.splitlines() if line.startswith("PASS  ")]
        missing = [label for label in expected
                   if not any(line.startswith("PASS  " + label) for line in passed)]
        ok = (rc == 0 and "==== ALL PASS (fail=0)" in output.splitlines()
              and not missing and len(passed) == len(expected))
        check("[R1-R9] 当前源码夹具：断言名全集 %d 项且 ALL PASS 汇总在位"
              % len(expected), ok,
              "rc=%s 缺 %s" % (rc, missing) if not ok else "")
        if not ok:
            return

        # 反向对照：账目被破坏后，对应断言必须变红。
        for title, old, new, must_red in mutations:
            if source.count(old) != 1:
                check("反向对照（%s）变异片段恰好出现一次" % title, False,
                      "出现 %d 次" % source.count(old))
                continue
            mrc, mout, mbuild = build_and_run("mut", source.replace(old, new))
            if mrc is None:
                check("反向对照（%s）变异副本变红" % title, False, mout or
                      (mbuild.stdout or "") + (mbuild.stderr or ""))
                continue
            reds = red_labels(mout)
            check("反向对照（%s）变异副本变红" % title,
                  mrc != 0 and must_red in reds, "rc=%s 红=%s" % (mrc, reds))
    finally:
        shutil.rmtree(workdir, ignore_errors=True)


# ---------------------------------------------------------------------------
# 引擎级：在子进程里对真实引擎产物量耗尽点（账目是进程级的，必须从干净
# 进程起算）。
# ---------------------------------------------------------------------------
SR, N = 48000.0, 256
GMEM_CODE = "@init\ngmem[0] = 1;\n@sample\nspl0 = spl0 * 0.5;\nspl1 = spl1 * 0.5;"
PLAIN_CODE = "@init\n@sample\nspl0 = spl0 * 0.5;\nspl1 = spl1 * 0.5;"
BROKEN_CODE = "@init\nspl0 = ;\n@sample\nspl0 = spl0 * 0.5;\nspl1 = spl1 * 0.5;"
# 表满时的各种 gmem 写法：P-088 的占位节点会落在不同的语法位置（左值、右值、
# 函数实参、@sample 段、可变下标、池尾下标），每一种都必须是干净的编译失败。
GMEM_FORMS = (
    "@init\ngmem[0] = 1;\n@sample\nspl0 = spl0;",
    "@init\nx = gmem[5] + 1;\n@sample\nspl0 = spl0;",
    "@init\ngmem[1] += 2;\n@sample\nspl0 = spl0;",
    "@init\nloop(10, gmem[0] = gmem[0] + 1);\n@sample\nspl0 = spl0;",
    "@init\n@sample\nspl0 = gmem[0] * spl0;",
    "@init\ngmem[16777215] = 0.5;\n@sample\nspl0 = spl0;",
    "@init\ny = 3; gmem[y * 2] = 7;\n@sample\nspl0 = spl0;",
)
GMEM_REASON = "gmem region unavailable: per-process region table full"
SYNTAX_ERROR = "Syntax error at @init section"
MAX_ENGINES = 80

# 载入形态：(参数 id 序列, 脚本) → 期望的「完整载入的引擎数 / 下一台已完成的
# 载数 / 是否耗尽」。每台引擎立体声、多声道各 3 个槽，编译只在两个非活动槽
# 之间轮换：载入 1 次 1 个区，2 次起 2 个区。不载代码的引擎不占区。
KINDS = {
    "bare": ((), GMEM_CODE),
    "stereo1": (("liveprog.code",), GMEM_CODE),
    "stereo2": (("liveprog.code", "liveprog.code"), GMEM_CODE),
    "stereo3": (("liveprog.code",) * 3, GMEM_CODE),
    "mc2": (("liveprogmc.code", "liveprogmc.code"), GMEM_CODE),
    "both2": (("liveprog.code",) * 2 + ("liveprogmc.code",) * 2, GMEM_CODE),
    "plain2": (("liveprog.code", "liveprog.code"), PLAIN_CODE),
}
EXPECTED_K = {
    "bare": (MAX_ENGINES, 0, 0),
    "stereo1": (64, 0, 1),
    "stereo2": (32, 0, 1),
    "stereo3": (32, 0, 1),
    "mc2": (32, 0, 1),
    "both2": (16, 0, 1),
    "plain2": (32, 0, 1),
}

def child_engine(mode):
    dll = ctypes.CDLL(DLL)
    dll.auradsp_create.restype = ctypes.c_void_p
    dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
    dll.auradsp_set_param.restype = ctypes.c_int
    dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                      ctypes.c_void_p, ctypes.c_uint32]
    dll.auradsp_get_param.restype = ctypes.c_int
    dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                      ctypes.c_void_p, ctypes.c_uint32]
    dll.auradsp_last_error.restype = ctypes.c_char_p
    dll.auradsp_last_error.argtypes = [ctypes.c_void_p]
    dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                    ctypes.POINTER(ctypes.c_float), ctypes.c_int]

    def emit(key, value):
        print("CHILD %s %s" % (key, value), flush=True)

    def load(h, pid, code):
        data = code.encode("utf-8")
        rc = dll.auradsp_set_param(h, pid.encode(),
                                   (ctypes.c_char * len(data)).from_buffer_copy(data),
                                   len(data))
        status = ctypes.c_int32()
        grc = dll.auradsp_get_param(h, pid.replace(".code", ".status").encode(),
                                    ctypes.byref(status), 4)
        err = dll.auradsp_last_error(h)
        return rc, (status.value if grc == 0 else 10 ** 6), \
            (err or b"").decode("utf-8", "replace")

    if mode == "count":
        for kind, (loads, code) in KINDS.items():
            alive, extra, err, exhausted = [], 0, "", False
            while len(alive) < MAX_ENGINES:
                extra = 0
                # 每种形态都先放一台一次性探针引擎试 gmem 还能不能编译：
                # 非 gmem 脚本在表满时照常编译成功（[E4]），拿它自己的载入
                # 结果判断不出表满。
                probe = dll.auradsp_create(SR, N)
                prc, pst, err = load(probe, "liveprog.code", GMEM_CODE)
                dll.auradsp_destroy(probe)
                if prc != 0 or pst != 1:
                    exhausted = True
                    break
                h = dll.auradsp_create(SR, N)
                for pid in loads:
                    rc, st, err = load(h, pid, code)
                    if rc != 0 or st != 1:
                        exhausted = True
                        break
                    extra += 1
                if exhausted:
                    dll.auradsp_destroy(h)
                    break
                alive.append(h)
            emit("count:" + kind, "engines=%d extra=%d exhausted=%d error=%s"
                 % (len(alive), extra, 1 if exhausted else 0, err))
            for e in alive:
                dll.auradsp_destroy(e)
        return 0

    if mode == "behaviour":
        alive = []
        while True:
            h = dll.auradsp_create(SR, N)
            rc, st, err = load(h, "liveprog.code", GMEM_CODE)
            if rc != 0 or st != 1:
                break
            alive.append(h)
        emit("exhaust", "engines=%d" % len(alive))
        emit("stereo_gmem", "rc=%d status=%d error=%s" % (rc, st, err))
        rc, st, err = load(h, "liveprogmc.code", GMEM_CODE)
        emit("mc_gmem", "rc=%d status=%d error=%s" % (rc, st, err))
        rc, st, err = load(h, "liveprog.code", BROKEN_CODE)
        emit("stereo_broken", "rc=%d status=%d error=%s" % (rc, st, err))
        rc, st, err = load(h, "liveprogmc.code", BROKEN_CODE)
        emit("mc_broken", "rc=%d status=%d error=%s" % (rc, st, err))
        for index, code in enumerate(GMEM_FORMS):
            rc, st, err = load(h, "liveprog.code", code)
            emit("form:%d" % index, "rc=%d status=%d error=%s" % (rc, st, err))
        rc, st, err = load(h, "liveprog.code", PLAIN_CODE)
        emit("stereo_plain", "rc=%d status=%d error=%s" % (rc, st, err))
        for e in alive:
            dll.auradsp_destroy(e)
        dll.auradsp_destroy(h)
        h = dll.auradsp_create(SR, N)
        rc, st, err = load(h, "liveprog.code", GMEM_CODE)
        dll.auradsp_set_param(h, b"liveprog.enable",
                              ctypes.byref(ctypes.c_int32(1)), 4)
        src = (ctypes.c_float * (N * 2))()
        out = (ctypes.c_float * (N * 2))()
        for i in range(N):
            v = 0.4 * math.sin(2 * math.pi * 1000.0 * i / SR)
            src[i * 2] = v
            src[i * 2 + 1] = v
        dll.auradsp_process(h, src, out, N)
        peak = max((abs(v) for v in out if math.isfinite(v)), default=float("nan"))
        emit("recover", "rc=%d status=%d peak=%.6f" % (rc, st, peak))
        dll.auradsp_destroy(h)
        return 0
    return 3


def run_child(mode):
    try:
        result = subprocess.run([sys.executable, os.path.abspath(__file__),
                                 "--child", mode], cwd=ROOT, capture_output=True,
                                text=True, encoding="utf-8", errors="replace",
                                timeout=600, check=False)
    except subprocess.TimeoutExpired:
        return None, {}
    lines = {}
    for line in (result.stdout or "").splitlines():
        if line.startswith("CHILD "):
            _, key, value = line.split(" ", 2)
            lines[key] = value
    return result.returncode, lines


def engine_checks():
    if not ON_WINDOWS:
        print("SKIP  引擎级耗尽测量：POSIX 分支没有区表上限，无从耗尽（见 [R4]）")
        return
    if not DLL:
        print("SKIP  引擎级耗尽测量：auradsp_engine.dll 不存在")
        return

    rc, facts = run_child("count")
    if rc != 0:
        check("[E1] 引擎级耗尽测量子进程跑通", False, "rc=%s facts=%s" % (rc, facts))
        return
    table = {}
    for kind in KINDS:
        line = facts.get("count:" + kind)
        if line is None:
            check("[E1] 形态 %s 有测量结果" % kind, False)
            continue
        match = re.match(r"engines=(\d+) extra=(\d+) exhausted=(\d) error=(.*)$", line)
        if not match:
            check("[E1] 形态 %s 的测量行可解析" % kind, False, line)
            continue
        table[kind] = (int(match.group(1)), int(match.group(2)),
                       int(match.group(3)), match.group(4))
        print("      形态 %-8s 完整载入 %2d 台，下一台已载 %d 次，耗尽=%d，错误：%s"
              % ((kind,) + table[kind][:3] + (table[kind][3] or "-",)))
    measured = {kind: (value[0], value[1], value[2]) for kind, value in table.items()}
    expected = dict(EXPECTED_K)
    check("[E1] 每个编译过的 VM 占一个区（非 gmem 脚本也算，不载代码不占区）："
          "各形态耗尽点与「载入 1 次 1 区、2 次起 2 区、立体声与多声道各记」对得上",
          measured == expected, "实测 %s" % measured)

    rc, facts = run_child("behaviour")
    if rc != 0:
        check("[E2] 引擎级行为子进程跑通", False, "rc=%s facts=%s" % (rc, facts))
        return
    print("      行为测量：%s 台引擎后区表满" % (facts.get("exhaust") or "?"))

    def parsed(key):
        match = re.match(r"rc=(-?\d+) status=(-?\d+) error=(.*)$", facts.get(key, ""))
        return (int(match.group(1)), int(match.group(2)), match.group(3)) if match \
            else (None, None, "")

    ok = True
    for key in ("stereo_gmem", "mc_gmem"):
        rc_s, st_s, err_s = parsed(key)
        ok = ok and rc_s not in (0, None) and st_s != 1 and GMEM_REASON in err_s \
            and re.search(r"\(limit 64, live 64\)", err_s) is not None
    check("[E2] 区表耗尽时 gmem 脚本的失败带确切原因（liveprog 与 liveprogmc）", ok,
          "" if ok else "stereo=%s mc=%s" % (parsed("stereo_gmem"), parsed("mc_gmem")))
    if ok:
        print("      报文：%s" % parsed("stereo_gmem")[2])

    ok = True
    for key in ("stereo_broken", "mc_broken"):
        rc_s, st_s, err_s = parsed(key)
        ok = ok and rc_s not in (0, None) and err_s.startswith(SYNTAX_ERROR) \
            and GMEM_REASON in err_s
    check("[E3] 表满时语法错误的原错误码仍在报文里，后面才是 gmem 原因", ok,
          "" if ok else "stereo=%s mc=%s" % (parsed("stereo_broken"), parsed("mc_broken")))

    forms_bad = []
    for index, code in enumerate(GMEM_FORMS):
        rc_f, st_f, err_f = parsed("form:%d" % index)
        if not (rc_f not in (0, None) and st_f != 1 and GMEM_REASON in err_f):
            forms_bad.append((index, code.split("\n")[1], rc_f, st_f, err_f[:60]))
    check("[E3] 表满时读、写、复合赋值、函数实参、@sample 内、可变下标、池尾下标的 "
          "gmem 访问都是干净的编译失败", not forms_bad, "异常形态 %s" % forms_bad)

    rc_p, st_p, err_p = parsed("stereo_plain")
    check("[E4] 表满后非 gmem 脚本照常编译（既有行为，钉住不恶化）",
          rc_p == 0 and st_p == 1, "rc=%s status=%s" % (rc_p, st_p))

    match = re.match(r"rc=(-?\d+) status=(-?\d+) peak=([0-9.a-z]+)", facts.get("recover", ""))
    peak = float(match.group(3)) if match else float("nan")
    check("[E5] 销毁引擎归还区：全部销毁后新引擎的 gmem 脚本重新可加载、可出声",
          match is not None and int(match.group(1)) == 0 and int(match.group(2)) == 1
          and math.isfinite(peak) and abs(peak - 0.2) < 0.02,
          "recover=%s" % facts.get("recover"))


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "--child":
        return child_engine(sys.argv[2])

    source_registration_checks()
    fixture_checks()
    engine_checks()

    if FAIL:
        print("==== FAILED: %d 项失败" % len(FAIL))
        return 1
    print("ALL PASS：gmem 区表账目与耗尽可诊断（真实分配器夹具 + 引擎级耗尽测量；反向对照变红）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
