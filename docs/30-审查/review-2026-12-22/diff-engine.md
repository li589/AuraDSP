# 新增改动审查：engine/ + core/（2e04db04..b383153f，36 文件）

- HEAD `b383153f`，只读审查。三分区明细：`part-engine-chain.md`（A）、
  `part-dsp-legacy.md`（B）、`part-core.md`（C），本文去重合并统一编号
  RV22-ENG-NN（括号内为分区原编号），证据以分区报告为准。
- 计数：**31 条（高 1 / 中 10 / 低 20）**，其中 core 3 条为存量问题、
  本区间未削弱。去重 2 对：A-04=B-03（mx_upmix 源保留）、
  A-02≈B-07（粘滞重配最终一致）。

## 高危

### RV22-ENG-01（A-01）b383153f 改 internal/create 未再生 param fixture，param_contract 必红
**【2026-12-29 复核已完成】** 已修：param fixture 再生，Part D 转绿（提交 `712756a76`；见 `residual-recheck-2026-12-24.md`）。
b383153f 改 `engine_internal.h`（+12 行）、`auradsp_engine.cpp`（+25 行），
fixture 仍钉 `internal:1262;create:986` 与旧哈希
（`app/auradsp_app/test/fixtures/param_defaults_contract.g.dart:564,570`），
HEAD 实测 1274/1011（整合方复核）。`param_contract_test` Part D 行数哨兵
在 HEAD 必红——正是既定教训「改三引擎文件同轮跑 gen_param_contract」。
建议：再生 fixture 并核 CI J6 为何未拦（或尚未跑）。

## 中危（10）

1. **RV22-ENG-02（A-02+B-07）粘滞翻转后仅最终一致**：RT 立即走离散链在
   设备率消费 comp，但频段表仍工作率旧表，须等控制入口 drain
   （set/get_param、延迟查询、viz_read）才收敛；纯 process 宿主
   （APO audiodg 侧）可无限期错率，96k 下频段图 2× 错位。
   「路径率一致」未在引擎层闭环。
**【2026-12-29 复核已完成】** 已修：P-123 双表预置，路径率一致（提交 `bd9889766`；见 `residual-recheck-2026-12-24.md`）。
2. **RV22-ENG-03（A-03）无流边界清粘滞**：清零只挂拓扑重置，同几何内
   内容真多声道→纯立体声后粘滞永不清，矩阵上混（upmix_fill）静默失效，
   须手动切几何恢复——实际是拓扑级而非宣称的流级粘滞。
**【2026-12-29 复核已完成】** 已修：流边界清粘滞（提交 `ecec1e30`/`d9e9566a`；见 `residual-recheck-2026-12-24.md`）。
3. **RV22-ENG-04（A-04+B-03）mx_upmix 源保留生产不可达且双计**：src 分支
   与粘滞路由同阈值同 scratch，活动声道必走离散链，源保留是死代码；
   直驱测试钉住的语义本身双计（纯 SL：SL=1.0× 且 FL=0.707×，功率
   1.5×），路由一旦放宽即变活。
**【2026-12-29 复核已完成】** 已修：删除 `mx_upmix` 源保留死分支（提交 `ad1a8e04c`；见 `residual-recheck-2026-12-24.md`）。
4. **RV22-ENG-05（A-05）batch_f_guards 仅登记 Windows CMake**：约 330 行
   新断言 Linux ctest 永不执行，测试注册不对称再扩大。
**【2026-12-29 复核已完成】** 已修：`batch_f_guards` 登记 Linux ctest（提交 `712756a76`；见 `residual-recheck-2026-12-24.md`）。
5. **RV22-ENG-06（B-01）deesser stereo 路径忽略 deesser.channels 掩码**
   （旧问题未随 L-8 修）。
**【2026-12-29 复核已完成】** 已修：deesser stereo 路径尊重 `deesser.channels` 掩码（提交 `dde973262`；见 `residual-recheck-2026-12-24.md`）。
6. **RV22-ENG-07（B-02）deesser 状态 NaN 永久污染**（shelf 本轮修了同型，
   deesser 没跟）。
**【2026-12-29 复核已完成】** 已修：deesser 状态 NaN 防护（提交 `dde973262`；见 `residual-recheck-2026-12-24.md`）。
7. **RV22-ENG-08（B-04）L-9 立体声合成无能量归一**：单声道内容
   C=1.414×、总功率 2.5×。
**【2026-12-29 复核已完成】** 已修：L-9 矩阵环绕系数重标定（提交 `e69854cd`；见 `residual-recheck-2026-12-24.md`）。
8. **RV22-ENG-09（B-05）legacy 补丁纪律破口**：P-106 编号重复、
   P-112~P-115 无代码标记、L-1/L-2/L-3 无 P 号登记。
**【2026-12-29 复核已完成】** 已修：legacy 补丁编号/标记纪律（提交 `dde973262`；见 `residual-recheck-2026-12-24.md`）。
9. **RV22-ENG-10（B-06）CompressorCarryOutputOrder 竞态残留**
   （dynamic.c:2237-2247）：一致性检查通过后读 RT 旋转的
   mOutputBuffer 指针数组无复核，检查与读取间 RT 开新块可致撕裂置换
   （重复/丢失 hop），正是 P-112 要修问题的残留窗口。
**【2026-12-29 复核已完成】** 已修：P-117 carry 竞态（提交 `dde973262`；见 `residual-recheck-2026-12-24.md`）。
10. **RV22-ENG-11（B-08）scHpf 六阶曲线 fc 处 -18dB、-3dB 点 2.86·fc**，
    「截止频率」口径误导。

**【2026-12-29 复核已完成】** 已修：P-118 六阶 scHpf 口径（提交 `dde973262`；见 `residual-recheck-2026-12-24.md`）。
## 低危（20）

- A-06 粘滞检测点在输入增益/平衡之后，阈值语义随增益漂移且不可逆。 **【2026-12-29 复核已完成】** 已修（`0fa025325`）。
- A-07 限幅器中置检波部分掩码/前瞻平滑下仍可超门限。 **【2026-12-29 复核已完成】** 已修（`653f7e524`、`3c8be4669`）。
- A-08 MC comp 自动增益 NaN 毒化 fxAG；rin 无条件全扫。 **【2026-12-29 复核已完成】** 已修（`0fa025325`）。
- A-09 comp.channels/mode 同值重写强制全量重建，与 ENG-20 口径不一致。 **【2026-12-29 复核已完成】** 已修（`0fa025325`）。
- A-10 组件延迟表两处口径残差（ASRC 项缺失、掩码宽度取 active）。 **【2026-12-29 复核已完成】** 已修（`0fa025325`）。
- A-11 viz_read 同步执行 drain 重活，线程契约未更新。 **【2026-12-29 复核已完成】** 已修（`0fa025325`）。
- B-09 L-8 默认 -26dB 与旧硬编码 0.05 非逐值等价。 **【2026-12-29 复核已完成】** 按 owner 2026-12-24 裁定登记不改（见 `residual-recheck-2026-12-24.md`）。
- B-10 矩阵 quad/6.1 边角：4ch 后环绕只取侧信号、7ch BC 不折不写。
- B-11 P-110 测试门文档与实现不符、自旋远小于宣称、多实例清全局门。 **【2026-12-29 复核已完成】** 已修（`0fa025325`）。
- B-12 granularity 重复分支映射可疑（2 档无缩放、3 档 0.99→1.0）。 **【2026-12-29 复核已完成】** 已修：P-126 映射统一（`8f384dbac`）。
- B-13 HRTF inflight 注释与实现相反；dyneq 测试钩子空指针解引用。 **【2026-12-29 复核已完成】** 已修（`0fa025325`）。
- B-14 CompressorCommit 有限性闸不查范围，ratio=0/负值直达除零。 **【2026-12-29 复核已完成】** 已修：P-121（`0fa025325`）。
- C-01（存量）sign_drivers 目标缺失静默跳过仍退出 0（packkit 硬验 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。
  .cat 已中和假绿，脚本退出码不可作门禁）。
- C-02 signtool 发现未排序取第一命中。 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。
- C-03 ApoNumericSlotRules::IsApplicableSlot 不防越界 numLimit。 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。
- C-04 apo_engine_test 运行时退役槽断言无判别力、tele 缺失静默跳过。 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。
- C-05 build_spike_legacy.sh eval 未转义、吞 stderr、NDK 优先级倒置。 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。
- C-06 build_legacy.ps1 参数未校验直拼 cmd、ASCII 写路径、固定临时名。 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。
- C-07（存量）install_driver devcon 发现顺序与注释相悖、版本目录写死。 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。
- C-08 telemetry 降级时 deesser 尾行陈旧值被当 v9 有效数据。 **【2026-12-29 复核已完成】** 已修（`3839ca39`）。

## 已核无问题（实证）

- **粘滞本体真修**：smoke [4d] 三段真断言；latch→req release/acquire
  同步与 reset 交错无错率终态。
- **RT 新增代码零分配/零锁/零系统调用**（三区一致结论）。
- **APO v22 槽位**：脚本逐项比对——仅槽 11 退役（comp.timeconstant）、
  槽 417 追加 deesser.threshold、其余 416 槽原位不变，版本 21→22
  三方全等，smoke_apo_param_layout 实跑 PASS。L-8 阈值贯通表→APO→DSP。
- **新导出** .def/.map/头/Dart FFI 四处齐全。
- **.cat 签名者校验未被削弱**；DLL 加载纪律无回退。
- chain_order_race、dsp_boundary 新增断言可真失败；arena 无 double-free；
  HRTF meta 打包、dyneq/shelf/spatial 数值防护无恙。
