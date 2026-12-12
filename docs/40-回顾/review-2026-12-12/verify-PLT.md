# PLT 分区逐项复查（2026-12-12）

基线：登记基线 `f40a7451`；复查时工作树 HEAD `1df27390`，所引位置逐条在当前源码复核（行号以登记为准）。口径：对抗式找反证；定级按用户影响。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| PLT-01 | 确认 | 中 | 否 | M | 需新建 | 四处裸指针发布属实且与 mEQ acquire/release 口径不一致、C 层数据竞争 UB；但 RT 字段读均经指针解引用（ARM64 依赖序）且影子槽不立即释放，硬件面大概率被中和，故由高降中。 |
| PLT-02 | 确认 | 中 | 否 | S | 现有可钉 | `stereoEnhancement` 对齐 4、`sterEnh` 前有 int，WarpedPFB 指针字段未对齐属实，x86/ARM64 容忍但 UB 且布局漂移即咬人。 |
| PLT-03 | 确认 | 低 | 否 | S | 需新建 | Windows 转码无 `MB_ERR_INVALID_CHARS`、第二次返回值未查、空 mode 三平台落 open_failed 均属实；影响仅错误分类/诊断，故降为低。 |
| PLT-04 | 确认 | 低 | 否 | S | 需新建 | android/linux 实现仅 `#ifdef _WIN32 #error`、win_compat 无守卫属实（log_android 靠 android/log.h 会响亮失败）；CMake 源表是现行防线，属维护陷阱而非现行错误，故降为低。 |
| PLT-05 | 确认 | 中 | 否 | S | 现有可钉 | biquad 两侧无条件 `AURADSP_NO_PLUGINS=1` + include engine_internal.h 属实，dsp_boundary 条件定义对照成立，BUILD-2 同型陷阱未拆。 |
| PLT-06 | 确认 | 中 | 否 | S | 现有可钉 | 三个测试 main 未知 mode 静默落默认用例属实，convolver 返回 2 的正确写法对照成立，门禁假绿面真实。 |
| PLT-07 | 确认 | 中 | 否 | S | 现有可钉 | `get_i(nullptr)` 有引擎空参守卫中和，但 ref 为空时 `ref_out[i]` 空 vector 下标是确定 UB、fixture 固定 CWD 名属实，失败会被崩溃掩盖。 |
| PLT-08 | 确认 | 中 | 否 | M | 需新建 | POSIX clear 全量 memset 64MB 与头注释「只清已提交前缀」矛盾属实，每次编译击穿惰性提交。 |
| PLT-09 | 存疑 | 低 | 否 | M | 需新建 | 64 区上限与超限静默 NULL 属实，但 MC 宿主在产品路径从不 load（仅 probe），每引擎实际至多 3 区、9 引擎 27 区；缺「同进程 >21 个编译过 gmem 脚本的引擎」或峰值计数证据。 |
| PLT-10 | 确认 | 低 | 否 | S | 需新建 | module_symbol 空参不写错误快照、close 忽略 dlclose/FreeLibrary 返回值属实（空串名实际走 dlsym，非登记所述早退）；仅诊断面。 |
| PLT-11 | 确认 | 低 | 否 | S | 需新建 | push_back 可抛 bad_alloc 且调用方含隐式 noexcept 析构（~Vst2Instance→unload→abandon），OOM 时 terminate 路径成立；退出期再入仍属推测。 |
| PLT-12 | 确认 | 低 | 否 | S | 需新建 | env_win 失败后不重写 NUL、cap 强转 DWORD 属实，契约「恒 NUL 结尾」靠 API 行为兜底。 |
| PLT-13 | 确认 | 低 | 否 | S | 需新建 | atoi 解析、640 字节静默截断（Linux/Windows）、契约未写明属实；Android 无 640 截断，fputs 有流锁故交错面小于登记所述。 |
| PLT-14 | 确认 | 低 | 否 | S | 无 | cpu_relax ARM64 仅编译器屏障属实；调用方自旋有界后转 sleep_ms，影响限于等待期功耗/调度。 |
| PLT-15 | 误报 | 低 | 否 | S | 现有可钉 | process_impl 全部错误返回都在触碰样本之前（空参/未 open/几何不符），写后失败路径不存在；原地失败时输入原样即直通，半处理输出不可达。容量信任 Kotlin 是注释明示契约。 |
| PLT-16 | 确认 | 低 | 否 | S | 需新建 | win_compat 两指针字段无 dwSize 守卫属实；实际调用方 MSVC STL 传完整结构体，理论越界读。 |
| PLT-17 | 确认 | 低 | 否 | S | 需新建 | initWarpedPFB 字段写入在 malloc 判空之前、注释承诺强于实现属实；两调用方均查返回值，changeWarpingFactor 的 N=0 下溢有 _eel_pfb_shape（N≥2）守卫中和。 |
| PLT-18 | 确认 | 低 | 否 | S | 现有可钉 | 段头行首匹配不避块注释内行首 @sample、重复段只认首处、eelCode 无判空属实（`//` 注释因行首非空白被天然排除）。 |
| PLT-19 | 确认 | 低 | 否 | S | 现有可钉 | P-006/P-008/P-009 无代码标记且无取代注记、P-019/P-020 在 dynamic.c 覆盖不全属实。 |
| PLT-20 | 确认 | 低 | 否 | S | 现有可钉 | Android README「占位无实现」、Linux README 三处 56 符号、audio_pump 注释 64 符号均过期，.def/.map 实查同为 66。 |
| PLT-21 | 确认 | 低 | 是 | M | 需新建 | linux/android 四文件 diff 仅注释与 log 通道属实；抽共享实现涉及目录结构取舍，需裁定。 |
| PLT-22 | 确认 | 低 | 否 | M | 现有可钉 | 弱断言面大体属实，但两处登记过重：spat_image_taps 已按 cap 钳制返回（count>12 需先破契约）、biquad 已有 start 起跑门（仅 reader 未等 writer 真正开跑）；其余 probe 弱断言、convolver 只 load 不 process、sched.h 缺失、legacy_mutex 清理不走 JamesDSPFree 与短超时均属实。 |

## 汇总

- 总数 22：确认 20、误报 1（PLT-15）、存疑 1（PLT-09）。
- 定级分布（新）：高 0、中 6（PLT-01/02/05/06/07/08）、低 16。原登记唯一「高」PLT-01 因 ARM64 依赖序 + 影子槽延迟复用中和硬件面，降为中；PLT-03/04 因影响限于诊断/维护面，降为低。
- 需裁定：1 条（PLT-21）；其余 21 条纯缺陷/卫生修复。

## 确认 + 无需裁定 + 高

（无）

## 确认 + 无需裁定 + 中

- PLT-01 liveprog/ddc/comp/reverb 影子槽发布是裸指针读写，无 acquire/release 屏障
- PLT-02 stereoEnhancement 子带缓冲未对齐：WarpedPFB 指针字段落在 4 mod 8 地址
- PLT-05 biquad_snapshot_test 无条件定义 AURADSP_NO_PLUGINS 且 include engine_internal.h
- PLT-06 三个测试二进制未知 mode 静默落入默认用例，传错模式名假绿
- PLT-07 conv_alloc_fail 在参考引擎创建失败时继续解引用空 vector；IR fixture 用 CWD 固定文件名
- PLT-08 POSIX aura_eel_ram_clear 全量 memset 64MB，惰性提交被清零动作击穿
