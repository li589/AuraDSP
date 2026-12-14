/*
 * aura_eel_ram.c — EEL2 gmem 区惰性物理提交（Windows: VEH 按页提交）。
 *
 * 详见 aura_eel_ram.h 与 engine/legacy/PATCHES.md P-045。
 */
#include "aura_eel_ram.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "eel2/ns-eel.h"

#define AURA_RAM_BYTES ((size_t)NSEEL_RAM_ITEMSPERBLOCK * sizeof(float))

#ifdef _WIN32

#ifndef AURA_RAM_PRECOMMIT_BYTES
/* 预提交 1MB：绝大多数脚本只用低地址几 KB，预提交避免音频线程首访触发 VEH；
 * 更深的地址由 VEH 按 64KB 页提交。 */
#define AURA_RAM_PRECOMMIT_BYTES (1u * 1024u * 1024u)
#endif
#define AURA_RAM_PAGE_BYTES (64u * 1024u) /* Windows 最小提交粒度 */
/* [PATCHED-AuraDSP P-087 2026-12-13] 上限可被测试覆盖：主机夹具用小上限
 * 走满表路径（test/smoke/smoke_gmem_region_table.py）。产品构建不定义它。 */
#ifndef AURA_RAM_MAX_REGIONS
#define AURA_RAM_MAX_REGIONS 64
#endif

typedef struct {
    void *base;
    size_t committed;
} AuraRamRegion;

static AuraRamRegion g_regions[AURA_RAM_MAX_REGIONS];
static int g_region_count = 0;
/* [PATCHED-AuraDSP P-087 2026-12-13] 账目：在册区数峰值、alloc 失败次数。
 * peak 只在锁内写；failed 用原子递增（两条早退路径还没拿锁）。 */
static int g_region_peak = 0;
static volatile LONG g_alloc_failed = 0;
static SRWLOCK g_regions_lock = SRWLOCK_INIT;
static INIT_ONCE g_veh_once = INIT_ONCE_STATIC_INIT;
static PVOID g_veh_handle = NULL;

/* 把 [base, base+need) 提交为可读写，返回 1=成功。 */
static int aura_ram_commit_locked(int idx, size_t need) {
    AuraRamRegion *r = &g_regions[idx];
    if (need > AURA_RAM_BYTES) need = AURA_RAM_BYTES;
    if (need <= r->committed) return 1;
    void *p = VirtualAlloc((char *)r->base + r->committed,
                           need - r->committed, MEM_COMMIT, PAGE_READWRITE);
    if (!p) return 0;
    r->committed = need;
    return 1;
}

/* VEH：只处理落在已登记 gmem 区内的访问违规，按页提交后继续执行。 */
static LONG CALLBACK aura_ram_veh(PEXCEPTION_POINTERS info) {
    EXCEPTION_RECORD *er = info ? info->ExceptionRecord : NULL;
    if (!er || er->ExceptionCode != EXCEPTION_ACCESS_VIOLATION) {
        return EXCEPTION_CONTINUE_SEARCH;
    }
    if (er->NumberParameters < 2) return EXCEPTION_CONTINUE_SEARCH;
    ULONG_PTR addr = er->ExceptionInformation[1];
    LONG handled = EXCEPTION_CONTINUE_SEARCH;

    AcquireSRWLockExclusive(&g_regions_lock);
    for (int i = 0; i < g_region_count; ++i) {
        ULONG_PTR base = (ULONG_PTR)g_regions[i].base;
        if (addr >= base && addr < base + AURA_RAM_BYTES) {
            /* 提交到「出错页末尾」即可；一次异常只可能落在未提交页。 */
            size_t need = (size_t)(addr - base) + 1;
            need = (need + AURA_RAM_PAGE_BYTES - 1) & ~(size_t)(AURA_RAM_PAGE_BYTES - 1);
            if (aura_ram_commit_locked(i, need)) {
                handled = EXCEPTION_CONTINUE_EXECUTION;
            }
            break;
        }
    }
    ReleaseSRWLockExclusive(&g_regions_lock);
    return handled;
}

static BOOL CALLBACK aura_ram_init_veh(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)param;
    (void)ctx;
    /* first=1：尽早处理，避免其它 VEH 先看到我们的占位页。 */
    g_veh_handle = AddVectoredExceptionHandler(1, aura_ram_veh);
    return TRUE; /* 只需执行一次；即使注册失败也返回 TRUE，后续访问会直接崩。 */
}

void *aura_eel_ram_alloc(void) {
    InitOnceExecuteOnce(&g_veh_once, aura_ram_init_veh, NULL, NULL);

    void *base = VirtualAlloc(NULL, AURA_RAM_BYTES, MEM_RESERVE, PAGE_NOACCESS);
    if (!base) {
        InterlockedIncrement(&g_alloc_failed);
        return NULL;
    }

    size_t pre = AURA_RAM_PRECOMMIT_BYTES;
    if (pre > AURA_RAM_BYTES) pre = AURA_RAM_BYTES;
    if (!VirtualAlloc(base, pre, MEM_COMMIT, PAGE_READWRITE)) {
        VirtualFree(base, 0, MEM_RELEASE);
        InterlockedIncrement(&g_alloc_failed);
        return NULL;
    }

    AcquireSRWLockExclusive(&g_regions_lock);
    if (g_region_count >= AURA_RAM_MAX_REGIONS) {
        ReleaseSRWLockExclusive(&g_regions_lock);
        VirtualFree(base, 0, MEM_RELEASE);
        InterlockedIncrement(&g_alloc_failed);
        return NULL;
    }
    g_regions[g_region_count].base = base;
    g_regions[g_region_count].committed = pre;
    ++g_region_count;
    if (g_region_count > g_region_peak) g_region_peak = g_region_count;
    ReleaseSRWLockExclusive(&g_regions_lock);
    return base;
}

/* [PATCHED-AuraDSP P-087 2026-12-13] 只读账目，不取区表锁（理由见头文件）。 */
void aura_eel_ram_stats(AuraRamStats *out) {
    if (!out) return;
    out->limit = AURA_RAM_MAX_REGIONS;
    out->current = g_region_count;
    out->peak = g_region_peak;
    out->failed = (int)InterlockedCompareExchange(&g_alloc_failed, 0, 0);
}

void aura_eel_ram_clear(void *base) {
    if (!base) return;
    size_t committed = 0;
    AcquireSRWLockExclusive(&g_regions_lock);
    for (int i = 0; i < g_region_count; ++i) {
        if (g_regions[i].base == base) {
            committed = g_regions[i].committed;
            break;
        }
    }
    ReleaseSRWLockExclusive(&g_regions_lock);
    if (committed) memset(base, 0, committed);
}

void aura_eel_ram_free(void *base) {
    if (!base) return;
    AcquireSRWLockExclusive(&g_regions_lock);
    for (int i = 0; i < g_region_count; ++i) {
        if (g_regions[i].base == base) {
            g_regions[i] = g_regions[g_region_count - 1];
            --g_region_count;
            break;
        }
    }
    ReleaseSRWLockExclusive(&g_regions_lock);
    VirtualFree(base, 0, MEM_RELEASE);
}

#else /* !_WIN32 —— POSIX: mmap 保留 + madvise 回收（PLT-08） */

#include <sys/mman.h>

/* [PATCHED-AuraDSP P-084 2026-12-12] The old POSIX branch calloc'd
 * (lazy zero pages, fine) but clear() memset the full 64 MB, which
 * physically committed every page on first recompile and re-touched
 * 64 MB on every script load — defeating P-045 on Linux/Android.
 * mmap(MAP_NORESERVE) reserves without commit; clear() madvise
 * (MADV_DONTNEED) drops resident pages back to the zero page, which
 * is exactly the gmem "cleared" semantics, and free() munmaps. */
/* [PATCHED-AuraDSP P-087 2026-12-13] POSIX 分支没有区表上限，账目口径与
 * Windows 一致：在册区数与峰值照记，mmap 失败计入 failed。gcc/clang
 * 内建原子，不要求 C11（NDK 与各发行版的 -std 不一）。 */
static int g_posix_count = 0;
static int g_posix_peak = 0;
static int g_alloc_failed = 0;

void *aura_eel_ram_alloc(void) {
    void *base = mmap(NULL, AURA_RAM_BYTES, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (base == MAP_FAILED) {
        __atomic_add_fetch(&g_alloc_failed, 1, __ATOMIC_SEQ_CST);
        return NULL;
    }
    const int now = __atomic_add_fetch(&g_posix_count, 1, __ATOMIC_SEQ_CST);
    int peak = __atomic_load_n(&g_posix_peak, __ATOMIC_SEQ_CST);
    while (now > peak &&
           !__atomic_compare_exchange_n(&g_posix_peak, &peak, now, 0,
                                        __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {
    }
    return base;
}

void aura_eel_ram_clear(void *base) {
    if (base) (void)madvise(base, AURA_RAM_BYTES, MADV_DONTNEED);
}

void aura_eel_ram_free(void *base) {
    if (!base) return;
    __atomic_sub_fetch(&g_posix_count, 1, __ATOMIC_SEQ_CST);
    (void)munmap(base, AURA_RAM_BYTES);
}

void aura_eel_ram_stats(AuraRamStats *out) {
    if (!out) return;
    out->limit = 0;
    out->current = __atomic_load_n(&g_posix_count, __ATOMIC_SEQ_CST);
    out->peak = __atomic_load_n(&g_posix_peak, __ATOMIC_SEQ_CST);
    out->failed = __atomic_load_n(&g_alloc_failed, __ATOMIC_SEQ_CST);
}

#endif
