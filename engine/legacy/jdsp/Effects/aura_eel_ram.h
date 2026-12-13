/*
 * aura_eel_ram.h — EEL2 gmem 区（64MB float）的惰性物理提交分配器。
 *
 * 背景（2026-10-31 内存优化）：EEL2 每个 VM 的 gmem 是 1<<24 个 float（64MB）。
 * VB 回调模式下一个进程会创建 9 个引擎实例（8 条总线 + 1 个软件引擎），
 * 每个实例都编译同一份 liveprog 脚本；脚本只要引用 gmem（x[y]/tds/IIR 分频等）
 * 就会为每个 VM 实打实提交 64MB，实测 9 × 64MB = 576MB 常驻。
 *
 * 本分配器把 64MB 改成「地址空间保留 + 按页惰性提交」：
 *   - Windows：VirtualAlloc(MEM_RESERVE) + PAGE_NOACCESS，首次访问触发 VEH
 *     只提交出错的 64KB 页；脚本只碰前几 KB 时物理内存几乎为零。
 *   - 其他平台：mmap(MAP_NORESERVE) 保留，清零走 madvise(MADV_DONTNEED)
 *     整段回收到零页（P-084；旧 calloc+全量 memset 会把 64MB 全部提交）。
 *
 * 语义保持：新提交的页天然为 0；重新编译前的清零只清「已提交前缀」，
 * 未提交部分仍是零，与旧「全量 memset 64MB」等价。
 */
#ifndef AURA_EEL_RAM_H
#define AURA_EEL_RAM_H

#ifdef __cplusplus
extern "C" {
#endif

/* 申请 64MB 逻辑 gmem（物理按需提交）。失败返回 NULL。 */
void *aura_eel_ram_alloc(void);

/* 重新编译前清零：只清已提交前缀（未提交页本就为零）。 */
void aura_eel_ram_clear(void *base);

/* 释放（调用方须保证没有在途访问，影子槽换出守卫已保证）。 */
void aura_eel_ram_free(void *base);

/* 区表账目（P-087 / 审查登记 PLT-09，2026-12-13）。Windows 的 VEH 方案有
 * 一张固定上限的区表；表满后 alloc 返回 NULL，调用方只能当「内存不足」
 * 处理。这里把账目摊开，供引擎在编译失败时报出确切原因、供测试读峰值。
 * 只读、任意线程可调、不加锁：三个计数各自是单次对齐读，彼此略有不
 * 一致无妨。不能持锁读——RT 线程的缺页由 VEH 在同进程内取同一把锁。 */
typedef struct {
    int limit;    /* 区表上限；0 = 本平台没有表上限 */
    int current;  /* 当前在册的区数 */
    int peak;     /* 进程生命周期内在册区数的峰值（只增不减） */
    int failed;   /* alloc 返回 NULL 的累计次数（只增不减） */
} AuraRamStats;
void aura_eel_ram_stats(AuraRamStats *out);

#ifdef __cplusplus
}
#endif

#endif /* AURA_EEL_RAM_H */
