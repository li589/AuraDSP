# 低危清理 engine/core 逐条判定（2026-12-22）

基线 9de8d6d4，分支 low-fix-eng。每条先核实当前代码再动手。

## RV22 低危 20（A-06..A-11、B-09..B-14、C-01..C-08）

| 条 | 判定 | 处置 |
|---|---|---|
| A-06 粘滞检测增益后 | 仍在 | 已修：判定改读增益前 pk_in_ch，阈值不随 master/balance 漂移 |
| A-07 limiter 中置超门限 | 仍在 | 已修掩码半：任一前置入掩码即中置检波，未选侧 g=1 计入；前瞻硬钳半登记（失真取舍，需裁定） |
| A-08 autogain NaN/rin 全扫 | 仍在 | 已修：RMS 跳非有限、fxAG 自愈、rin 仅 autogain 时扫；立体声同型 P-120 |
| A-09 comp 同值重建 | 仍在 | 已修：channels 钩子查 param_written_unchanged、mode 比旧值、缩进修复 |
| A-10 延迟表口径 | 仍在 | 已修：掩码宽度改 pending 四处；ASRC 项文档注明不含（选 b，不新增 id 免 Dart 同步） |
| A-11 viz_read 契约 | 仍在 | 已修：头文件契约注明可能同步重配、禁 RT 调用 |
| B-09 deesser 默认漂移 | 仍在（可接受） | 登记：注释注明 0.021dB 已知漂移，不改默认 |
| B-10 quad/6.1 边角 | 仍在 | 已修 6.1 BC 折入/写出；quad 系数属听感口径，与 L-9 能量归一合并裁定，跳过 |
| B-11 P-110 测试门 | 仍在 | 已修：文档改实数 1<<25、单实例假设明示（清门为 L-5 契约，entered 无法区分残留/在途） |
| B-12 granularity 映射 | 部分仍存 | 登记：P-114 补记行为变化与上游原装 bug；改映射属裁定，跳过 |
| B-13 HRTF 注释/dyneq 钩子 | 仍在 | 已修：注释对齐、钩子空检、死赋值删、gdb 非有限守卫 |
| B-14 Commit 范围 | 仍在 | 已修 P-121：threshold/ratio 宏+逐段钳制 |
| C-01 sign_drivers 假绿 | 仍在 | 已修：半套/全缺失 exit 1（不要求四齐全，单轨打包不误杀） |
| C-02 signtool 未排序 | 仍在 | 已修：\x64\ 精确+降序，与 install_driver 对齐 |
| C-03 槽规则越界 | 仍在 | 已修：函数内自钳+拒空 id+单测 |
| C-04 apo 测试判别力 | 仍在 | 已修：恢复失败记 FAIL、清 junk valid、tele 缺失记 FAIL（retired 真判别仍靠单元段，已明示） |
| C-05 spike 脚本 | 仍在 | 已修脚本侧：显式 env 优先、导出失败不吞错逐个试候选（toolchain.py 导出转义不在范围且已有） |
| C-06 build_legacy | 仍在 | 已修：ValidateSet、临时名 PID、非 ASCII 路径报错、ErrorAction Stop |
| C-07 devcon 顺序 | 仍在 | 已修：AURADSP_DEVCON 真优先+无效警告、版本目录枚举降序 |
| C-08 telemetry 降级陈旧 | 仍在 | 已修：降级清尾+回盖版本（已部署旧 APO 无此代码，残余登记） |

## RV18 低危 23（ENG-16..38）

已修（核实属实，不改）：16、18（RV22 修）、20、22、25、26、27、29、35。
部分属实已订正：19（inflight 只留痕为有意口径，注释已对齐 B-13）、36（scanner/outcome 注释已改；Dart「50 个 band 键」在 app 范围未动）。

| 条 | 判定 | 处置 |
|---|---|---|
| 17 RT 尖峰 | 仍在 | 跳过：分区卷积/预重采样属设计项，非低危逐条修 |
| 21 layout/output 立即生效 | 仍在 | 部分：删 layout 死读；并入几何快照属设计项，登记跳过 |
| 23 band 映射重复算 | 仍在 | 已修 P-122：bandIndex 查表，Commit 预计算 |
| 24 5.1.2 真相 | 仍在（引擎层） | 部分：删 bit8/9 无引用掩码；layout=1 引擎移除与否裁定，跳过 |
| 28 convolver -3 | 仍在 | 已修：Refresh 返回结果不再吞 |
| 30 PATCHES 登记 | 仍在（部分） | 已修：P-097..100 补标记、P-095/096/101 superseded 附录、收录口径明示 |
| 31 ASIO smoke 动态 id | 仍在 | 已修：负向检查禁动态 strMirror 访问，smoke PASS |
| 32 ensureScanClient | 仍在 | 已修：未拉起可复用、旧 client 锁外析构、析构显式关停扫描 client |
| 33 测试断言强度 | 仍在 | 已修：applied 先等消费、outcome 补 Cancelled/RanLate |
| 34 race 采纳断言 | 仍在（部分） | 已修：iir 采纳断言+时间界等待 |
| 37 broken_promise | 仍在 | 已修：state==0 判 CancelledBeforeStart，双平台 |
| 38 OwnerDestroy 注释 | 仍在 | 已修：注释改 9s 三段 |

## 计数

- RV22 20：修 17、登记/部分 3（B-09、B-10 quad 半、B-12；A-07 前瞻半登记）
- RV18 23：原已修 9、本轮修 10、部分订正 2、跳过设计项 2（17、21 主体；24 主体裁定）
- 新增补丁登记 P-120/P-121/P-122；改三引擎文件同轮再生 fixture+APO（仅哈希/行数）
- Windows 专属改动（ps1/APO host/test）VM 无 pwsh/MSVC 未编译，靠同仓既有写法对齐，待开发机验证

## 验证证据

- 构建 test/build/low-eng（Ninja Release）：除 plugin_host_x86（VM 无 multilib，存量环境限制）外全目标绿。
- ctest **52/52 全过**（含 dsp_boundary_batch_f_guards、plugin_control_async_outcome/applied、multimodal_eq_concurrency）。
- smoke：spatial/comp/config_and_matrix/asio_string_params/mc_comp_rate 全 PASS。
- 提交：0fa02532（RV22 A/B）、4fed7136（RV18 残余）、3839ca39（RV22 C）、1a0add50（断言/契约收尾+fixture 再生）。
