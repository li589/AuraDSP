# verify-TST1 — TST1 分区逐项对抗式复查（HEAD 1df27390，登记基线 f40a7451）

口径：先假设误报找反证；重定级按用户影响（高=产品崩/UAF/数据错/安全可利用/发行物损坏；中=条件运行时错误、门禁假绿、维护陷阱；低=卫生）。SKIP 口径类评中且需裁定。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| TST1-01 | 确认 | 中 | 否 | S | 现有可钉 | runner 缺文件 continue 不置 all_pass，registry 不查非 smoke 条目 |
| TST1-02 | 确认 | 中 | 是 | L | 需新建 | 平台 SKIP 单列但文件内 SKIP rc=0 计入 PASS；严格度属政策 |
| TST1-03 | 确认 | 中 | 是 | S | 现有可钉 | 全仓无脚本设 AURADSP_PM_BRIDGE_DLL，未登记平台集默认 any 恒 SKIP 计 PASS |
| TST1-04 | 确认 | 中 | 否 | M | 现有可钉 | 实查 3 项无平台集、deploy_hygiene 不在 ANDROID、registry 不查 LINUX/test_* |
| TST1-05 | 确认 | 中 | 否 | M | 需新建 | ui_assert 只打印、plugins/preset 缺文件仍 return 0、chain_meter 无断言 |
| TST1-06 | 确认 | 中 | 否 | S | 现有可钉 | 两门 pa_simple_write/read/free 无 argtypes，int 句柄截断；pulse_output 为对照 |
| TST1-07 | 确认 | 中 | 否 | S | 现有可钉 | finally 按名卸载所有匹配模块，含非自建同名 sink（名虽为 gate 专用） |
| TST1-08 | 确认 | 中 | 否 | M | 现有可钉 | enable rc 不查、process 只断言有限，直通/旁路也 PASS |
| TST1-09 | 确认 | 中 | 否 | M | 现有可钉 | 只查 encoding 存在不查值，语法错误返回空、解码失败 continue |
| TST1-10 | 确认 | 中 | 否 | M | 现有可钉 | writes_in 只认 h->x= 形态，++/成员/空格/helper 均漏，R3 只查 exchange( 子串 |
| TST1-11 | 确认 | 中 | 否 | S | 现有可钉 | spec/out exists 守卫跳过全部产物断言，子进程无 timeout |
| TST1-12 | 确认 | 中 | 否 | M | 现有可钉 | G2/G3/G15 无 ok 标记只要求不崩，G5 hann 首样本恒 0 |
| TST1-13 | 确认 | 高 | 否 | M | 现有可钉 | find 首个子串可被注释满足、$LASTEXITCODE 不绑 throw，签名门可无声摘除致未签名包 |
| TST1-14 | 确认 | 中 | 否 | S | 现有可钉 | get_note 吞错返空串，C2 只查 not in 且不验 rc，note 不可读恒真 |
| TST1-15 | 确认 | 高 | 否 | M | 需新建 | 档位还原只在文末无 finally，COM 失败继续解引用 vtbl，regsvr32 注销抹既有注册 |
| TST1-16 | 确认 | 高 | 是 | M | 需新建 | 撞既有生产共享块不验 magic/version 直接写 seq，稀疏项残留污染运行中 App |
| TST1-17 | 确认 | 中 | 否 | S | 现有可钉 | 反向判定认 FAIL G 子串，异常路径 FAIL G2 raised 同样满足 |
| TST1-18 | 确认 | 中 | 否 | S | 现有可钉 | measure 只统计 out[i*2] 左声道，右声道从不校验 |
| TST1-19 | 确认 | 中 | 否 | S | 现有可钉 | upmix 检查集排除 LFE 索引 3 且只验幅值不验来源 |
| TST1-20 | 确认 | 中 | 否 | S | 现有可钉 | TSan 变体漏传 backoff_seconds=2，生产默认 60s 使 S14 必超时假红 |
| TST1-21 | 确认 | 中 | 否 | L | 现有可钉 | blank_comments 只用于 a11/a12，A3/A5 等仍 token 出现即过、function_body 原始数花括号 |
| TST1-22 | 确认 | 中 | 是 | M | 现有可钉 | 已安装插件 load/editor 失败降级 SKIP 与未安装不可区分 |
| TST1-23 | 确认 | 中 | 是 | M | 需新建 | bus_mask/plugin_group 恢复写死 0xFF（默认 0x03），register-failed 当让路 exit 0 |
| TST1-24 | 确认 | 中 | 否 | M | 现有可钉 | 多文件 test/ 副本优先于构建真相源，find_engine_lib 永不返空使 SKIP 分支为死代码 |
| TST1-25 | 确认 | 中 | 是 | S | 现有可钉 | 未登记未豁免、硬编码路径、max_block=2 跑 256 帧、无插件仍 ALL SUCCESS |
| TST1-26 | 确认 | 中 | 否 | M | 现有可钉 | runner 三处 subprocess.run 无 timeout，多处编译/探测同样无界 |
| TST1-27 | 确认 | 中 | 否 | M | 现有可钉 | 18 件纯源码门登记 WINDOWS，CI 仅 Linux 跑 runner、Windows 只跑个别门 |
| TST1-28 | 确认 | 中 | 否 | M | 现有可钉 | helper 返 (rc,val) 但 clamp 期望 0 处只取 [1]，get 失败与钳到 0 不可区分 |
| TST1-29 | 确认 | 中 | 否 | S | 现有可钉 | block1056 零断言打印 OK，destroy 无 argtypes |
| TST1-30 | 确认 | 中 | 否 | S | 现有可钉 | vout 过小全 band 跳过 worst=0 判 PASS，peak_out 只打印不断言 |
| TST1-31 | 确认 | 中 | 否 | S | 现有可钉 | D=0 组合 check(...,True) 且 passes 虚增，注释兜底未实现 |
| TST1-32 | 确认 | 中 | 是 | S | 现有可钉 | JSON 解析 except pass 变 SKIP、同步基线 rs 不查、性能承诺只 WARN |
| TST1-33 | 确认 | 高 | 否 | S | 需新建 | 管理员往返不备份原 APO/CLSID 指向，跑一遍删掉正式版 APO 注册致音效失效 |
| TST1-34 | 确认 | 中 | 否 | S | 现有可钉 | 越界拒收不回读、参数表无行数哨兵、factory skipped 只打印 |
| TST1-35 | 确认 | 中 | 否 | S | 现有可钉 | join 超时记录 alive 后仍 process/destroy，死锁变 UAF 崩溃丢定位 |
| TST1-36 | 确认 | 中 | 否 | L | 现有可钉 | or 弱化/空串回退/扫 0 文件 PASS/strip_comments 非词法感知多处属实 |
| TST1-37 | 确认 | 中 | 是 | S | 现有可钉 | detect 文件头 edition==3 未实现，parallel/pump ran=false 无条件 PASS |
| TST1-38 | 确认 | 中 | 否 | S | 现有可钉 | CHILD-SKIP 子串凌驾 rc 与 CHILD-FAIL，scan id 回退硬编码 |
| TST1-39 | 确认 | 中 | 否 | S | 现有可钉 | pgrep 数全系统同名进程，run_chain 早退不 destroy 泄漏喂后续断言 |
| TST1-40 | 确认 | 中 | 否 | S | 现有可钉 | FIXED_TEMPLATE 内嵌副本无对账，expect_silence 只看尾 4 块 |
| TST1-41 | 确认 | 中 | 否 | S | 现有可钉 | CDLL 顶层加载在 SKIP 前、全门 assert、hosts_for_parent 不查 powershell rc |
| TST1-42 | 确认 | 中 | 否 | S | 现有可钉 | outRms 阈值 1e-6、insertStage 只读自报、get_status rc 不查 |
| TST1-43 | 确认 | 中 | 否 | M | 现有可钉 | kind 0/1/2 硬编码不 include IPC 头对账，子串计数注释也算 |
| TST1-44 | 确认 | 低 | 否 | S | 现有可钉 | plugin_chain 只认 rc 不验 ALL TESTS PASSED 标志行 |
| TST1-45 | 误报 | 低 | 否 | S | 现有可钉 | 前几例均 expect_zero=True 且子进程失败返 1，仅父进程不要求 PASS 标记为残余小瑕 |
| TST1-46 | 确认 | 中 | 是 | S | 现有可钉 | 平直判定仅 4 频点 RMS/peak，纯延迟/allpass 可穿过 |
| TST1-47 | 确认 | 中 | 否 | M | 需新建 | CopyLastOutputBlock 后续调用不查 rc、遥测 None 部分未守卫、WASAPI 缺失跳断言 |
| TST1-48 | 确认 | 中 | 否 | M | 需新建 | R12 只查文案出现，inject stdin 分支忽略 argv 从未被行为验证 |
| TST1-49 | 确认 | 中 | 否 | M | 现有可钉 | 退避只查 token 不钉 60 字面值，R4 为 Python 复刻模型非真代码 |
| TST1-50 | 确认 | 中 | 否 | S | 现有可钉 | passed 只查 fails=0 子串不核场景名/断言数，jni 当前变体只要求 rc=0 无 FAIL |
| TST1-51 | 确认 | 低 | 否 | S | 现有可钉 | 6ch 只要求 changed>0 属实；reset/viz 已有回读，部分陈述被反证 |
| TST1-52 | 确认 | 低 | 否 | S | 现有可钉 | check(...,True) 三处与只打印 rc 属实，窄面恒真 |
| TST1-53 | 确认 | 低 | 否 | S | 现有可钉 | serve/apo_doctor 不查 rc、sync 双接受 0/2 属实，但均有语义输出检查兜底 |
| TST1-54 | 确认 | 中 | 否 | M | 现有可钉 | probe 存在即复用不看源码、产物写 test/smoke、VS 路径硬编码 |
| TST1-55 | 确认 | 中 | 否 | M | 现有可钉 | white/pink 只查尖峰、MP3 frames>0、vendor 不符只 WARN、单格式仍全绿 |
| TST1-56 | 确认 | 中 | 否 | S | 现有可钉 | finally pass/destroy 在 try 内，失败泄漏宿主占槽；mkdtemp 不清理 |
| TST1-57 | 确认 | 中 | 否 | S | 现有可钉 | vaio detect 任何异常变 det={} 后 SKIP，桥损坏与无桥不可区分 |
| TST1-58 | 确认 | 中 | 否 | L | 需新建 | g_factory delete this 不清零、负 numSamples memset、GUI 全局单例无 X 错误处理 |
| TST1-59 | 确认 | 中 | 否 | S | 需新建 | __enter__ 先删原件再启动，失败抛错 __exit__ 不调用不恢复（备份在 temp 可手工找回） |
| TST1-60 | 确认 | 低 | 否 | S | 现有可钉 | 文件头宣称 viz_read 1600B 检查正文不存在 |
| TST1-61 | 确认 | 中 | 否 | S | 现有可钉 | unicode_escape 二次误解码、--mode 末尾越界抛错无 JSON 回包 |
| TST1-62 | 确认 | 中 | 否 | S | 现有可钉 | get_param/destroy/snd_pcm/ab_start 多处无 argtypes，int 句柄截断风险 |
| TST1-63 | 确认 | 低 | 否 | S | 无 | README 仍写 143 项/PASS14，three_key 实际已登记清单与平台集 |
| TST1-64 | 确认 | 低 | 否 | S | 无 | 6 个 wav 无代码引用无哈希清单，reverb/chwalk 引用一致 |
| TST1-65 | 确认 | 低 | 否 | S | 现有可钉 | 变异清单空转、Trace/HUD 只查存在、g7 硬编码 MSYS2 路径属实 |
| TST1-66 | 确认 | 低 | 否 | M | 现有可钉 | PE 截断抛 struct.error、getDriverVersion>=1、遥测句柄不关属实 |
| TST1-67 | 确认 | 低 | 否 | M | 现有可钉 | 相对路径/by_name 覆盖/mkdtemp 不清理/DISPLAY 不还原等属实 |
| TST1-68 | 确认 | 低 | 否 | S | 现有可钉 | assert 查 rc、bool 过 int 检查、maxDiff 负值过等属实 |
| TST1-69 | 确认 | 低 | 否 | S | 现有可钉 | cc/c++ 硬编码缺失判 FAIL 与他门 SKIP 口径相反、resize 固定 sleep |
| TST1-70 | 确认 | 低 | 否 | M | 现有可钉 | rmtree ignore_errors、git show 无 timeout、S13 时序敏感等属实 |
| TST1-71 | 确认 | 低 | 否 | L | 现有可钉 | 相对 abspath 与 C:/AuraDSP 回退属实；计数夸大（44 文件已用 engine_artifact） |
| TST1-72 | 确认 | 低 | 是 | S | 现有可钉 | 容差偏宽但有下限兜底；登记文件名 smoke_mc_binaural.py 不存在（实为 comp_binaural_rate） |
| TST1-73 | 确认 | 低 | 是 | S | 现有可钉 | psutil 跳过/scan rc>=0/BOM/bundle 只查 exists/空端点恒真属实 |
| TST1-74 | 确认 | 低 | 否 | S | 现有可钉 | --smoke 与默认等价，only 为空 all_pass 保持 True 返回 0 |

## 汇总

- 结论：确认 73 / 误报 1 / 存疑 0（共 74）
- 确认项新定级：高 4 / 中 52 / 低 17（原登记高 25/中 37/低 12——多数高实为门禁假绿，按用户影响降中）
- 确认+需裁定：11 条（SKIP 严格度/行为变更类）

## 确认 + 无需裁定 + 高

- TST1-13 INS-4 签名门文本检查可被注释满足、真调用可被摘除
- TST1-15 ASIO driver smoke 污染注册表/驱动注册且无 finally 还原
- TST1-33 apo_register 管理员往返销毁既有注册且无恢复

## 确认 + 无需裁定 + 中

- TST1-01 runner 对执行清单缺失文件只警告并继续判 PASS
- TST1-04 登记完整性门禁自身有盲区
- TST1-05 UI 验证多为截图/存在性检查，失败不影响退出码
- TST1-06 Linux Pulse 两门 ctypes 句柄未设 argtypes，64 位指针截断
- TST1-07 virtual_sink 清理会卸载不属于自己的 sink
- TST1-08 LiveProg 资产矩阵 process 断言恒真面：脚本没跑也 PASS
- TST1-09 subprocess_encoding 扫描器对自述规则大面积失明
- TST1-10 rt_state_discipline 扫描器可被常见写形态绕过
- TST1-11 ui_trace 端到端产物缺失时断言整段跳过
- TST1-12 gmem_guards 多例无标记：非法调用没崩即 PASS、合法 no-op 也 PASS
- TST1-14 g7_2 桥 ABI 反向自检 C2 在 note 不可读时恒真
- TST1-17 geometry_pin 反向自检把崩溃/异常计为有鉴别力
- TST1-18 default_chain_flat 只测左声道
- TST1-19 ASIO 声道映射 upmix 检查排除 LFE 且不验映射来源
- TST1-20 Android lock_model TSan 变体漏传退避覆盖，S14 必假红
- TST1-21 Android HAL contract 多数检查是 token 出现即通过
- TST1-24 陈旧产物优先于构建真相源，整批 smoke 可测旧 DLL 判绿
- TST1-26 runner 与多处子进程无超时，单点挂死拖死整批
- TST1-27 18 个纯源码门禁登记 WINDOWS，Linux CI 永不执行
- TST1-28 get_param 回读 rc 被丢弃，期望 0 的断言恒真
- TST1-29 block1056 零断言且 destroy 缺 argtypes
- TST1-30 eq_viz_tap 全 band 跳过时 worst=0 判 PASS
- TST1-31 b1d D=0 组合恒真 check，注释承诺兜底未实现
- TST1-34 effects_allparams 拒收不验回读且无行数哨兵
- TST1-35 race 文件 join 超时后仍 destroy/use，崩溃掩盖 FAIL
- TST1-36 源码子串断言 or 弱化、空串回退与扫描面真空真
- TST1-38 fault_latch 子进程 SKIP 子串凌驾 rc，scan id 回退硬编码
- TST1-39 linux_plugin_host 进程在位断言认领任意同名进程且早退泄漏宿主
- TST1-40 iir_guard 模板手工同步无对账，静音只看尾部
- TST1-41 plugin_host_editor SKIP 在 DLL 加载后、assert 可被 -O 抹除、PowerShell 失败伪装无宿主
- TST1-42 chain_stages 容差过宽、只读自报字段、rc 未查
- TST1-43 vaio_formats 数值门与 IPC 常量脱钩
- TST1-47 ASIO driver 多处 rc/None 未查，陈旧块参与比对
- TST1-48 deploy_hygiene 凭据与 root shell 不变量只有文本证据
- TST1-49 生产退避 60 秒无门禁钉住，HAL R4 是 Python 复刻模型
- TST1-50 jni_geometry/lock_model 通过判据不核对断言数与场景名
- TST1-54 win32 探针陈旧复用、编译进仓库、单格式冒充全绿
- TST1-55 弱断言：噪声频谱、MP3 帧数、商业插件与单格式段
- TST1-56 清理靠正常路径，断言失败泄漏宿主/句柄/临时目录
- TST1-57 VAIO 桥异常一律 SKIP 掩盖桥损坏
- TST1-58 C/C++ 探针工厂悬垂、参数通路与 GUI 单例问题
- TST1-59 UI 会话状态备份在 __enter__ 失败时不恢复
- TST1-61 apo_runner 参数解码与校验脆弱
- TST1-62 其余 ctypes 签名缺口

注：TST1-16 为确认高但需裁定（活跃写者拒绝/隔离属行为口径），未入上表。TST1-45 判误报：核心陈述（前几例只断言有限）与源码 expect_zero 断言矛盾，残余仅父进程不要求 PASS 标记。
