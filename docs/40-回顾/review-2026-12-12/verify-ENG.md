# ENG 分区逐项复查（2026-12-12，阶段二）

方法：对抗式复查——逐条打开所引源码与上下文，查调用方/守卫/编译条件/既有
路径是否已中和问题；legacy 与 APO 侧证据已补查（ENG-03/07）。定级按统一
用户影响口径重定，与原登记冲突处在理由中说明。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| ENG-01 | 确认 | 中 | 否 | S | 现有测试可钉 | fixture 记 1612/1128、实测 1614/1134，Part D 必红属实；但这是门禁假红而非产品崩溃/发行物损坏，按统一口径由高降中 |
| ENG-02 | 确认 | 高 | 否 | S | 需新建 | deg 为度、分母 110° 被换算成 1.92，两条路径同式，远耳低通恒饱和 2500Hz，音频链恒定错误 |
| ENG-03 | 确认 | 低 | 否 | S | 无接缝 | UAF 主张被中和：Disable 仅写标志、EqNodesFree 的节点 RT Process 不触碰、GetFilter 调用方全在控制侧 ctrl_mutex 串行；仅剩 arbitraryMagEnabled 普通 char 与 RT 门控读的形式竞争，故由高降低 |
| ENG-04 | 确认 | 中 | 否 | S | 需新建 | probe 失败直接全量解码、解码后 total 不复查，64MB 低码率文件可放大到 GB 级分配 |
| ENG-05 | 确认 | 中 | 否 | S | 现有测试可钉 | fftSize=8192 合法值下 nmag 封顶 2048，fs/4 以上频带恒零，显示诚实性问题 |
| ENG-06 | 确认 | 低 | 否 | S | 需新建 | 机制属实但影响被高估：clear_pending/autogain 复位在重开首块处理前/同块消费，仅 reset_req 淡出让旧尾音在重开时响约 5ms，由中降低 |
| ENG-07 | 误报 | 低 | 否 | S | 无接缝 | APO 侧已核：ApoEngineHost 经 auradsp_set_param 下发（拒 NaN/Inf），未找到绕过入口直写 Params 的路径，公开 ABI 与 APO 均不可达 |
| ENG-08 | 确认 | 中 | 否 | M | 需新建 | gate_active/last_block_ch/ch_out_peak/last_error 均为普通字段，控制线程读与 RT 写形式数据竞争，TSan 必报 |
| ENG-09 | 确认 | 中 | 否 | M | 需新建 | 立体声版控制线程直写 VM slider 寄存器与 RT 执行竞争，与 MC 版原子+代号口径不一致 |
| ENG-10 | 确认 | 中 | 否 | S | 无接缝 | destroy 无在途排空、头文件未声明停流前置；APO 宿主实际先 Stop 再 destroy，但契约缺失是维护陷阱 |
| ENG-11 | 确认 | 中 | 否 | S | 现有测试可钉 | compute_latency 只看 pending_mode==1，未计双耳折叠，与 apply_comp 的 R-C04-A 判读不一致，ASRC+离散+双耳时延迟低估 |
| ENG-12 | 确认 | 中 | 是 | S | 需新建 | MC dyneq 按标准对链接，纳入 LFE 时 C/LFE 共享包络；默认掩码排除 LFE 不触发，语义待裁定 |
| ENG-13 | 确认 | 中 | 是 | M | 现有测试可钉 | 掩码外声道跳过硬钳属实，即已知 R-02，登记备查不重复立项 |
| ENG-14 | 确认 | 中 | 否 | S | 需新建 | Windows long 32 位，ftell 对 >2GB 溢出为负误报损坏，gate.maxFileMb 上限 4096 在 Windows 不可达 |
| ENG-15 | 确认 | 中 | 否 | M | 现有测试可钉 | 基线/目标趟共用 handle 只关开关不清状态；组件探针 fs 上限 192k 与 eq/liveprog 探针 384k 口径不一 |
| ENG-16 | 确认 | 中 | 否 | S | 需新建 | 当前调用方保证 ch∈{2,4,6,8} 不可达，但 stride 误钳与 (1u<<ch) 无前置钳是放宽契约即踩的维护陷阱 |
| ENG-17 | 确认 | 低 | 否 | S | 需新建 | 别名存储值不随 reverb.preset 反向维护，回读可脱节属实 |
| ENG-18 | 确认 | 低 | 否 | S | 需新建 | mx_downmix 失败 memcpy 原始输入未清洗属实（近乎不可达）；非处理态早退不更新峰值 |
| ENG-19 | 确认 | 低 | 否 | S | 需新建 | head 线性平滑跨 ±180° 走长路属实 |
| ENG-20 | 确认 | 低 | 否 | S | 需新建 | 范围收窄：psycho 两路共用 run 且清全 8 声道无此问题；exciter 立体声只清 2 声道却置共用标志、loudness 立体声只清 2 声道属实 |
| ENG-21 | 确认 | 低 | 否 | S | 无接缝 | spatial_binaural_process 头注释整段变问号、probe LCG 注释替换字符属实 |
| ENG-22 | 确认 | 低 | 否 | S | 需新建 | AURADSP_GATE_DB=nan 使阈值 NaN、门控静默失效；liveprog.paramN strtol 接受别名拼写属实 |
| ENG-23 | 确认 | 低 | 否 | S | 需新建 | set_channels 不钳、num_ch 可报告 >8；预算按块 400 万封顶大块静默截断属实 |
| ENG-24 | 存疑 | 低 | 否 | S | 需新建 | claim 放回 CAS 失败丢弃旧代 reset 的机制属实，但是否构成问题取决于宿主是否保证新代必然激活，缺宿主契约证据 |

## 汇总

- 结论计数：确认 22 / 误报 1（ENG-07）/ 存疑 1（ENG-24）。
- 新定级分布：高 1（ENG-02）/ 中 12（ENG-01、04、05、08、09、10、11、12、
  13、14、15、16）/ 低 11（ENG-03、06、07、17、18、19、20、21、22、23、24，
  含误报 ENG-07 与存疑 ENG-24）。
- 与原定级差异：ENG-01 高→中（门禁假红非产品崩溃）、ENG-03 高→低
  （UAF 被中和）、ENG-06 中→低（消费点在重开首块，影响约 5ms）、
  ENG-07 中→误报/低（APO 不绕过 set_param）、ENG-20 范围收窄（psycho 无此问题）。

### 确认 + 无需裁定 + 高

- ENG-02 spatial 远耳低通 ax2 分母度/弧度混用，1.92° 即饱和

### 确认 + 无需裁定 + 中

- ENG-01 param fixture 行数哨兵未随 R-03 改动再生，J6 必红
- ENG-04 MP3 解码帧数上限只查 probe 估算，解码后不复查
- ENG-05 viz.fftSize=8192 时频谱上半段恒零（nmag 封顶 2048）
- ENG-08 channel_peaks / last_error 跨线程读非原子字段
- ENG-09 liveprog.param 控制线程直写 VM slider 寄存器，与 RT 脚本执行竞争
- ENG-10 destroy 与 process 无在途排空，头文件契约未声明
- ENG-11 compute_latency 未计双耳折叠，延迟率口径与 apply_comp 不一致
- ENG-14 文件尺寸走 long/ftell，Windows 上 >2GB 文件与 gate.maxFileMb 上限不可达
- ENG-15 延迟探针基线与目标趟共用同一 handle，状态跨趟残留；采样率口径不一致
- ENG-16 内部函数对 ch 的防御不一致：stride 误钳与移位 UB 面

（ENG-12、ENG-13 为确认+中但需裁定，不入上表。）
