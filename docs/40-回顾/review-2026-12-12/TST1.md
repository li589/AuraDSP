# TST1 审查登记 — test/（HEAD f40a7451）

范围口径：父任务 297 个文件 = smoke 272 + ui 9 + data 8 + fixtures 2 + vm 2 + uispec 1 + runner.py + engine_artifact.py + README.md。仓库跟踪的 `test/date/` 日期证据归档 75 个与 `test/prebuilt/` 第三方二进制 1 个不在 297 口径内，覆盖清单末尾单列。只登记、未修复；同根因已合并。

## 高

### TST1-01 [高] runner 对执行清单缺失文件只警告并继续判 PASS
- 位置：test/runner.py:990-1000、test/runner.py:1025-1038
- 类别：错误处理
- 证据：文件不存在时打印 `[WARN] File not found` 后 `continue`，不增加 failed、不改 all_pass；汇总仍可打印 ALL PASSED 并返回 0。registry 只查 smoke_*.py，清单中 6 个 bench/probe/test_* 条目不在幽灵检查内。
- 影响：清单拼写错误、文件删除/重命名时门禁假绿。
- 建议：缺失即 FAIL；registry 覆盖全部清单条目。
- 需裁定：否

### TST1-02 [高] SKIP 与 PASS 同为 rc=0，runner 汇总把未实跑计为通过
- 位置：test/runner.py:1001-1036；代表：test/smoke/smoke_g7_2_bridge_abi.py:96-158、test/smoke/smoke_apo_engine.py:26-31、test/smoke/smoke_apo_plan.py:24-27、test/smoke/smoke_linux_plugin_host.py:274、test/smoke/smoke_linux_plugin_host.py:404-415、test/smoke/smoke_linux_plugin_host.py:1041-1070、test/smoke/smoke_android_hal_engine_host.py:663-677、test/smoke/smoke_android_jni_geometry.py:231-245、test/smoke/smoke_android_hal_lock_model.py:2959-2967、test/smoke/smoke_linux_bundle_layout.py:31-33、test/smoke/smoke_linux_engine_exports.py:88、test/smoke/smoke_apo_doctor.py:31-32、test/smoke/smoke_three_key_plugins.py:42-45、test/smoke/bench_scan_c2.py:30-31
- 类别：契约一致性
- 证据：runner 只按 returncode 判定，rc=0 一律 PASS 计数；未改动 smoke 中约 78 个文件含 SKIP 后 return/exit 0。缺引擎/桥/编译器/插件/设备、探针编译失败、remote 宿主缺失、env 变量写错都可整节消失。更危险的是失败伪装环境缺失：ASIO 全部驱动 start 失败、插件扫描 0 个、ab_start rc≠0 让路，均与环境问题不可区分。PLATFORM_ANY 的 Android 主机夹具实际依赖编译器+引擎+git 历史，靠内部 SKIP 兜底。
- 影响：产物/夹具/扫描回归时整批静默变绿，PASS 数含大量未执行项；CI 显式步（如 bundle_layout、apo_doctor）路径漂移也 SKIP 绿。
- 建议：约定 SKIP 专用退出码（如 77）或结构化结果行，runner 单列 SKIP；加严格模式环境变量，CI/预期实跑环境中 SKIP 转 FAIL；自建夹具、源码、探针编译失败改 FAIL；env 显式指向不存在文件报错。
- 需裁定：是

### TST1-03 [高] projectM Windows 桥运行时门在 runner 中恒 SKIP
- 位置：test/smoke/smoke_projectm_bridge_runtime.py:28-31、test/smoke/smoke_projectm_bridge_runtime.py:124-131；test/runner.py:794
- 类别：平台条件
- 证据：`AURADSP_PM_BRIDGE_DLL` 未设置即 return 0；全仓无脚本/CI 设置该变量；文件未登记任何平台集合、默认 any，Linux 也走 SKIP。692 行活体断言常规门禁从不执行，runner 计 PASS。
- 影响：projectM Windows 桥运行时覆盖为空，补实测若只跑 runner 仍空转。
- 建议：按构建位置自动定位桥产物，或构建/打包脚本显式设 env 且缺失 FAIL；登记 PLATFORM_WINDOWS。
- 需裁定：是

### TST1-04 [高] 登记完整性门禁自身有盲区
- 位置：test/smoke/smoke_runner_registry.py:39-91；test/runner.py:450-457、test/runner.py:706、test/runner.py:793-794
- 类别：契约一致性
- 证据：只查 smoke_*.py，test_*.py 漏登不报（TST1-24 实证）；不查 PLATFORM_LINUX 成员/重复；不要求清单条目恰属一个平台集合，三集重叠时 required_platform 按 ANY>WINDOWS>LINUX 静默取胜；非 smoke 清单条目幽灵不查。实查 256 项中 3 项不在任何平台集合靠默认 any：smoke_pcm_tap、smoke_projectm_bridge_runtime、smoke_remote_security。deploy_hygiene 也不在 ANDROID_SMOKES，--android 漏跑。
- 影响：registry 报「全对齐」不可靠，平台专属用例可错平台自 SKIP 假绿。
- 建议：磁盘面扩到全部 .py 并白名单 helper/豁免；PLATFORM_LINUX 同等检查；恰属一集断言；清单全部条目查存在；补 ANDROID_SMOKES。
- 需裁定：否

### TST1-05 [高] UI 验证多为截图/存在性检查，失败不影响退出码
- 位置：test/ui/ui_assert.py:70-75；test/ui/ui_verify_plugins.py:34-39、test/ui/ui_verify_plugins.py:64-76；test/ui/ui_verify_preset_and_memory.py:94-107、test/ui/ui_verify_preset_and_memory.py:144-155；test/ui/ui_verify_chain_meter.py:140-190
- 类别：测试缺口
- 证据：ui_assert 只打印 CHECK NEEDED 仍 rc=0 且未登记 runner；plugins 缓存/会话不存在不记失败恒 return 0；preset config/factory/session 缺失只 WARN/INFO 仍打印 PASSED 100%；chain_meter 截图失败返回 None 后继续点击，无像素/状态断言即 PASS。
- 影响：runner --ui 可在关键文件缺失、截图全失败、控件未响应时全绿。
- 建议：failures 累积非零退出；截图配区域差分或状态值断言；ui_assert 登记或豁免。
- 需裁定：否

### TST1-06 [高] Linux Pulse 两门 ctypes 句柄未设 argtypes，64 位指针截断
- 位置：test/smoke/smoke_linux_driver_loopback.py:99-150；test/smoke/smoke_linux_virtual_sink.py:67-125
- 类别：内存安全
- 证据：只设 pa_simple_new.restype=c_void_p 返回 Python int，pa_simple_write/read/free 未设 argtypes，int 按 C int 传参高位截断；同类写法本机实证可 segfault。对照 smoke_linux_pulse_output.py:90-103 全 argtypes 为正确写法。
- 影响：两门要么崩掩盖真信号，要么低地址侥幸过，结果不可信。
- 建议：补齐 argtypes 或句柄包 c_void_p。
- 需裁定：否

### TST1-07 [高] virtual_sink 清理会卸载不属于自己的 sink
- 位置：test/smoke/smoke_linux_virtual_sink.py:48-54、test/smoke/smoke_linux_virtual_sink.py:87-146
- 类别：正确性
- 证据：sink 已存在时 loaded_idx=None（非自建），finally 仍按子串卸载所有匹配模块，包括 App/用户预建 sink 及同名前缀；rec 创建/读写失败时 play/rec 未 free 就卸模块；unload rc 全程未查。与文件头「只卸自建」矛盾。
- 影响：跑测试会动用户/App 现存虚拟声卡，污染环境。
- 建议：只卸 loaded_idx；失败先 free 两流；unload 查 rc。
- 需裁定：否

### TST1-08 [高] LiveProg 资产矩阵 process 断言恒真面：脚本没跑也 PASS
- 位置：test/smoke/smoke_liveprog_assets_matrix.py:185-196、test/smoke/smoke_liveprog_assets_matrix.py:374-377、test/smoke/smoke_liveprog_assets_matrix.py:400-406
- 类别：测试缺口
- 证据：set enable 返回值不查；每资产只断言末块输出有限，异常例只断言有限且 ≤1e4；enable 失败、脚本旁路、输出=输入直通全 PASS，bypass diff 也平凡成立。47 脚本×4 采样率只证明能编译+不产 NaN。
- 影响：脚本处理回归整片漏检。
- 建议：查 enable rc；断言输出与旁路基准有可测差异或脚本标记；异常例给期望值。
- 需裁定：否

### TST1-09 [高] subprocess_encoding 扫描器对自述规则大面积失明
- 位置：test/smoke/smoke_subprocess_encoding.py:64-91、test/smoke/smoke_subprocess_encoding.py:111、test/smoke/smoke_subprocess_encoding.py:131-139
- 类别：契约一致性
- 证据：合成实证零违规：encoding='gbk'（只查存在不查值）、encoding=None、命令先赋变量、from subprocess import run、**kwargs 传 text、check_call；语法错误文件静默返回空、解码失败 continue。反向自检只覆盖最直白两形态。
- 影响：中文编码事故形态可换写法回归而门禁绿。
- 建议：校验 encoding 字面量属 utf-8 家族；变量命令保守判违规；语法/解码失败计 FAIL；自检补绕过形态。
- 需裁定：否

### TST1-10 [高] rt_state_discipline 扫描器可被常见写形态绕过
- 位置：test/smoke/smoke_rt_state_discipline.py:58-96、test/smoke/smoke_rt_state_discipline.py:137-156
- 类别：契约一致性
- 证据：合成实证零检出：`h->x++`、成员/下标写、`h -> x =`、复合赋值、helper 内写、memset、字符串含 // 后同行写被注释剥离吞掉、非 static void hook 不匹配。R3 只查 exchange( 子串，exchange(false) 忽略返回值也 PASS；R2 同理只查请求名出现。
- 影响：RT 状态纪律回归可静默穿过。
- 建议：写形态扩到 ++/复合/成员/下标/空格；注释剥离感知字符串；查 store(true)/exchange 返回值被用；自检补绕过形态。
- 需裁定：否

### TST1-11 [高] ui_trace 端到端产物缺失时断言整段跳过
- 位置：test/smoke/smoke_ui_trace_contract.py:359-382
- 类别：测试缺口
- 证据：采集器 rc=0 但 spec 未产出时，exists 守卫使步骤/归一化断言全跳；生成器同理，只剩 rc 检查。子进程无 timeout。
- 影响：采集/生成链断裂仍绿。
- 建议：产物不存在即 FAIL；补 timeout。
- 需裁定：否

### TST1-12 [高] gmem_guards 多例无标记：非法调用没崩即 PASS、合法 no-op 也 PASS
- 位置：test/smoke/smoke_liveprog_gmem_guards.py:141-187、test/smoke/smoke_liveprog_gmem_guards.py:373-380
- 类别：测试缺口
- 证据：非法 fft/circshift/xfrexp 例输出无条件 0.2，越界写不崩或被静默接受照样 PASS，「拒绝」未断言；合法性判据 gmem[300]==0 是 hann 窗首样本恒真；多例期望值未入 ok 表达式，只靠有限性兜底。
- 影响：守卫失效与合法路径 no-op 均漏检。
- 建议：非法调用用返回值/哨兵内存标记入 ok；合法调用断言非平凡输出。
- 需裁定：否

### TST1-13 [高] INS-4 签名门文本检查可被注释满足、真调用可被摘除
- 位置：test/smoke/smoke_ins4_package_signature_gate.py:41-57
- 类别：安全
- 证据：`find("--mode verify")` 取首个出现，注释与 Write-Host 字符串都含该子串；只要求其与 Compress-Archive 之间出现 $LASTEXITCODE，不要求 throw 绑定。删真调用行、留注释与判断，冒烟全绿。mode_verify 段只查函数文本含 check_driver_payload_signed 与 warn_only=False，死代码/注释可满足。
- 影响：驱动签名门可无声摘除而门禁绿。
- 建议：锚定行首实际调用正则并断言紧随 throw；加变异反向自检；行为级假 staging 测试。
- 需裁定：否

### TST1-14 [高] g7_2 桥 ABI 反向自检 C2 在 note 不可读时恒真
- 位置：test/smoke/smoke_g7_2_bridge_abi.py:170-196
- 类别：测试缺口
- 证据：get_note 在 status≤0 或 JSON 解析失败时吞异常返回空串；C2 只断言 "abi-mismatch" not in note 且不校验 rc。note 不可读时恒真，「同代际不被拒」从未证明。
- 影响：反向自检失效，ABI 误拒回归漏检。
- 建议：要求 status>0、JSON 可解析、note 存在，断言 rc 属允许集。
- 需裁定：否

### TST1-15 [高] ASIO driver smoke 污染注册表/驱动注册且无 finally 还原
- 位置：test/smoke/smoke_asio_driver.py:149-175、test/smoke/smoke_asio_driver.py:800-829
- 类别：正确性
- 证据：先写 HKCU Channels 再 COM 握手；DllGetClassObject/CreateInstance/init 失败仅记录后继续解引用可能为 null 的 vtbl；档位还原只在文末、无 try/finally；管理员段 regsvr32 后探针超时/异常不注销，注销还会抹掉运行前既有系统注册。
- 影响：异常/崩溃把用户档位留在 2/6/8、驱动注册被改，污染后续运行与 App。
- 建议：全程 try/finally 还原档位与先前注册状态；hr/init 失败立即中止。
- 需裁定：否

### TST1-16 [高] ASIO driver smoke 可劫持生产参数共享块并残留稀疏项

**【2026-12-13 复核已完成】** 已由 `2356675a`（test(smoke): TST1-16 reject active external writer on ASIO params block）修复，登记册此前未回标。
- 位置：test/smoke/smoke_asio_driver.py:310-346、test/smoke/smoke_asio_driver.py:769-790
- 类别：并发与RT
- 证据：撞上既有共享块不验 magic/version 直接读 seq 继续写；既有 seq 为奇数时发布奇偶反转；与运行中 App 并发写同块 seq 竞态；段末只复位 channels.mode，upmix_fill 等稀疏项残留。
- 影响：冒烟污染生产参数块，断言因外部状态假红/假绿。
- 建议：验块头、seq 归一化、活跃写者拒绝或隔离；复位全部发布键。
- 需裁定：是

### TST1-17 [高] geometry_pin 反向自检把崩溃/异常计为有鉴别力
- 位置：test/smoke/smoke_geometry_pin.py:280-288、test/smoke/smoke_geometry_pin.py:335-340
- 类别：测试缺口
- 证据：反向判定 rc≠0 且输出含 FAIL G，但异常路径同样打印 FAIL G2 raised；替身下崩溃被计为按断言变红，与注释「崩溃/超时不算」相悖。
- 影响：反向自检假绿，几何门鉴别力未证。
- 建议：断言失败与异常用不同标记，反向要求断言标记且无 raised/traceback。
- 需裁定：否

### TST1-18 [高] default_chain_flat 只测左声道
- 位置：test/smoke/smoke_default_chain_flat.py:104-108
- 类别：测试缺口
- 证据：measure 只统计 out[i*2]，右声道从不校验，文件头却宣称默认 2ch 链平直。
- 影响：右声道静音/增益错/声道互换全漏。
- 建议：双声道分别测 RMS/peak 并互校。
- 需裁定：否

### TST1-19 [高] ASIO 声道映射 upmix 检查排除 LFE 且不验映射来源
- 位置：test/smoke/smoke_asio_driver_channel_map.py:179-186
- 类别：测试缺口
- 证据：检查声道集 (2,4,5,6,7) 排除 LFE 索引 3，只断言幅值阈值，不校验 FL/FR 与来源。
- 影响：upmix 错填 LFE 或错源映射仍全绿。
- 建议：8 声道逐帧断言精确期望，两种 fill 各一份。
- 需裁定：否

### TST1-20 [高] Android lock_model TSan 变体漏传退避覆盖，S14 必假红
- 位置：test/smoke/smoke_android_hal_lock_model.py:2695-2738、test/smoke/smoke_android_hal_lock_model.py:2981-2982、test/smoke/smoke_android_hal_lock_model.py:3057-3058
- 类别：正确性
- 证据：当前变体传 backoff_seconds=2，TSan 变体只传 -fsanitize=thread；生产默认退避 60s，S14 等待窗 6s/5s 必然超时。
- 影响：Linux libtsan 可用时整门假红；最可能处置是关 TSan 绕过，假红转假绿。
- 建议：TSan 变体同传 backoff_seconds=2；contract 单独钉生产默认 60。
- 需裁定：否

### TST1-21 [高] Android HAL contract 多数检查是 token 出现即通过
- 位置：test/smoke/smoke_android_hal_contract.py:134-152、test/smoke/smoke_android_hal_contract.py:221-245、test/smoke/smoke_android_hal_contract.py:334-506
- 类别：契约一致性
- 证据：A3 只查函数名任意处出现，丢弃结果也过；A5 忽略返回值/死分支也过；A7 数回收调用次数不核对失败出口；A11 只要求守卫文本在 process 前、无条件处理也过；A12 只要求 bypass load 出现；别名调用与 scoped_lock/helper 锁内调用看不见。function_body 先在原始文本数花括号，注释/字符串不配平花括号会截断函数体。
- 影响：删代码留注释、挪进 helper、改别名三种常规重构都能让契约失效而全绿。
- 建议：统一 blank 注释后截函数体；关键项升级为形态断言；反向自检加注释版与别名版夹具。
- 需裁定：否

### TST1-22 [高] 插件加载/编辑器失败被降级为 SKIP，掩盖回归
- 位置：test/smoke/smoke_plugin_host_priority.py:100-103；test/smoke/test_editor_size_c4.py:235-248；test/smoke/smoke_multislot_and_stages.py:79-88；test/smoke/test_cross_system_verify.py:71-174；test/smoke/smoke_plugin_metadata.py:154-164
- 类别：测试缺口
- 证据：已安装插件 load 失败、show_editor rc≠1、扫描无插件、checked==0 均 SKIP/return 后打印 PASSED；无商业插件时多项测试体整体跳过仍逐项打印 PASS。
- 影响：宿主/编辑器回归与未安装不可区分，门禁变绿。
- 建议：区分未安装 SKIP 与已安装失败 FAIL；全 skip 汇总不得称 PASSED。
- 需裁定：是

### TST1-23 [高] VAIO/VM 桥活体测试污染系统状态且无 finally 收尾
- 位置：test/smoke/smoke_vm_bridge.py:82-101、test/smoke/smoke_vm_bridge.py:251-291；test/smoke/smoke_vm_protect.py:96-142；test/smoke/smoke_vm_plugin_load_fast.py:121-142；test/smoke/smoke_vaio_bridge.py:137-217；test/smoke/smoke_vaio_channel_mode.py:103-207
- 类别：正确性
- 证据：bus_mask 恢复写死 0xFF（plugin_group 默认断言 0x03 却恢复 0xFF）；改 tube.gain/liveprog.code/channels 后不恢复；stop 只在正常路径，异常即桥占用驱动槽；register-failed 被当环境让路 exit 0。
- 影响：测试后掩码/参数/桥占用被改，后续门禁与真机验收互污染；真故障被 SKIP 掩盖。
- 建议：快照+finally 恢复/stop；让路只认明确 slot-busy，register-failed 判 FAIL。
- 需裁定：是

### TST1-24 [高] 陈旧产物优先于构建真相源，整批 smoke 可测旧 DLL 判绿
- 位置：test/engine_artifact.py:45-65；test/smoke/smoke_b1d_comp_startup.py:40-42、test/smoke/smoke_comp_workblock_depth.py:32、test/smoke/smoke_d1_latency_sr.py:35、test/smoke/smoke_d7_asrc_consistency.py:38、test/smoke/smoke_exciter_even.py:26、test/smoke/smoke_factory_presets.py:30、test/smoke/smoke_asio_bridge.py:94、test/smoke/smoke_asio_multichannel.py:97、test/smoke/smoke_bridge_unified_abi.py:152、test/smoke/smoke_liveprog_assets_matrix.py:25-34、test/smoke/smoke_liveprog_gmem_guards.py:37-45、test/smoke/smoke_vaio_bridge.py:126-133、test/smoke/smoke_vm_bridge.py:81、test/smoke/bench_scan_c2.py:20-23
- 类别：契约一致性
- 证据：11 个文件把 test/ 副本排在构建产物之前或只用副本，与 engine_artifact「构建真相源→test 副本」相反；env 指向不存在路径时回落旧副本；vaio_bridge 候选缺构建真相源、含硬编码桌面路径；bench_scan 首选 cwd 根散落副本。engine_artifact 本身回落旧副本也无新鲜度/哈希提示，且 find_engine_lib 永不返回空，smoke_pcm_tap.py:45-50 的 `if not lib: SKIP` 为死分支、缺产物实际 CDLL 抛错。
- 影响：手动构建不刷新副本时整批对旧引擎判绿，与防冻结教训同根。
- 建议：统一 engine_artifact 构建优先；删 C:/ 与根目录回退；env 显式不存在判 FAIL；打印实际路径并校验新鲜度；统一缺失语义。
- 需裁定：否

### TST1-25 [高] test_iem_and_fabfilter 未登记、无断言、块长违例
- 位置：test/smoke/test_iem_and_fabfilter.py:6-8、test/smoke/test_iem_and_fabfilter.py:38-118
- 类别：测试缺口
- 证据：不在 runner 清单、未在 README 豁免表；DLL 硬编码开发机路径；create max_block=2 后 process 256 帧超契约；test_plugin 返回值忽略，bypass/editor/unload rc 不查，输出只打印；三插件都不存在仍打印 ALL SUCCESS 退出 0。
- 影响：从未被门禁跑，手动跑恒绿且可能踩引擎缓冲契约。
- 建议：登记+PLATFORM_WINDOWS 或删除；走 engine_artifact；块长≥256；rc/输出断言；无插件明确 SKIP。
- 需裁定：是

## 中

### TST1-26 [中] runner 与多处子进程无超时，单点挂死拖死整批
- 位置：test/runner.py:1010、test/runner.py:1089、test/runner.py:1128；test/smoke/smoke_linux_plugin_host.py:264、test/smoke/smoke_linux_plugin_host.py:402、test/smoke/smoke_linux_plugin_host.py:1051、test/smoke/smoke_plugin_fault_latch.py:158、test/smoke/smoke_ddc_parser_guard.py:198-216、test/smoke/smoke_android_deploy_hygiene.py:98-128、test/smoke/smoke_silence_gate.py:61、test/smoke/smoke_win32_plugin_host.py:101、test/smoke/smoke_abi_consistency.py:28、test/smoke/smoke_g7_5_bridge_exports.py:114
- 类别：错误处理
- 证据：runner 三处 subprocess.run 无 timeout；编译/host 探测/pa_simple 阻塞读写同样无界；deploy_hygiene FakeClock 只靠被测代码 sleep 推进，忙等回归即无限挂。
- 影响：本地门禁无限挂起，CI 靠外层整杀丢汇总定位。
- 建议：每类子进程可配置 timeout、超时 FAIL 并杀进程树；FakeClock 加调用计数上限。
- 需裁定：否

### TST1-27 [中] 18 个纯源码门禁登记 WINDOWS，Linux CI 永不执行
- 位置：test/runner.py PLATFORM_WINDOWS；test/smoke/smoke_apo_loadengine_clear.py、test/smoke/smoke_apo_mode_retry.py、test/smoke/smoke_asio_stop_contract.py、test/smoke/smoke_capture_auto_channels.py、test/smoke/smoke_d5_slot_timeout.py、test/smoke/smoke_dis3_throttle.py、test/smoke/smoke_freeverb_width_contract.py、test/smoke/smoke_iir_shadow_contract.py、test/smoke/smoke_ins1_resume_fail_closed.py、test/smoke/smoke_lsp125_plugin_licenses.py、test/smoke/smoke_lsp3_plugin_standalone.py、test/smoke/smoke_lsp4_resource_fail_closed.py、test/smoke/smoke_lsp68_plugin_platform.py、test/smoke/smoke_vaio_monitor_gate_contract.py、test/smoke/smoke_vaio_retry_cancel.py、test/smoke/smoke_vb_geometry_convergence.py、test/smoke/smoke_vb_replace_backfill.py、test/smoke/smoke_vb_viz_merge_gate.py
- 类别：平台条件
- 证据：这些文件无 ctypes/Win32/产物依赖，纯读源码或纯 Python 打包黑盒；Linux J3 SKIP，Windows CI 又不跑 smoke 套件，只靠开发机手动。
- 影响：契约门长期空转，覆盖假绿。
- 建议：逐个 Linux 实跑后迁 PLATFORM_ANY。
- 需裁定：否

### TST1-28 [中] get_param 回读 rc 被丢弃，期望 0 的断言恒真
- 位置：test/smoke/smoke_bass.py:62-65、test/smoke/smoke_dynamic_gr_and_gate.py:119-135、test/smoke/smoke_effects_allparams.py:143-151 等共 92 处
- 类别：测试缺口
- 证据：helper 缓冲预清零且调用方丢弃 rc；get 失败（id 改名/通道坏）时 clamp 到 0、默认在界内等断言照样 PASS。
- 影响：参数 id 漂移与 get 通道回归被掩盖。
- 建议：helper 内 assert rc==0 后全量替换。
- 需裁定：否

### TST1-29 [中] block1056 零断言且 destroy 缺 argtypes
- 位置：test/smoke/smoke_block1056.py:34-53
- 类别：内存安全
- 证据：不查 create 返回、viz 帧数、输出有限性，跑完打印 OK；destroy 未设 argtypes，64 位句柄按 c_int 截断。
- 影响：viz 全坏/输出 NaN 均绿，destroy 偶发崩假红。
- 建议：断言句柄非空、累计 viz>0、输出有限；补 argtypes。
- 需裁定：否

### TST1-30 [中] eq_viz_tap 全 band 跳过时 worst=0 判 PASS
- 位置：test/smoke/smoke_eq_viz_tap.py:180-206
- 类别：测试缺口
- 证据：vin/vout 过小 band 全 continue，worst 初值 0 只查不超容差；peak_out 算了不断言。out tap 全零时 19 band 全跳过 PASS。
- 影响：最该红的断线情形假绿。
- 建议：断言参与 band 数下限与 peak_out。
- 需裁定：否

### TST1-31 [中] b1d D=0 组合恒真 check，注释承诺兜底未实现
- 位置：test/smoke/smoke_b1d_comp_startup.py:225-230
- 类别：测试缺口
- 证据：注释写改用首活位置兜底，代码 check(...,True)；相关组合启动段无断言且 passes 虚增。
- 影响：该层判定空转、计数误导。
- 建议：实现 first>=frames//4 或删组合并注明覆盖来源。
- 需裁定：否

### TST1-32 [中] bench 两件异常吞没、基线 rc 不查、性能断言降 WARN
- 位置：test/smoke/bench_load_async_c3.py:48-93；test/smoke/bench_scan_c2.py:141-146
- 类别：测试缺口
- 证据：JSON 解析 except pass 使条目全坏变 SKIP；同步 load 基线 rs 不断言、unload rc 不查；扫描百毫秒级承诺只 WARN 不影响 ok。
- 影响：扫描/挂载回归被 SKIP/WARN 吸收，基准门名存实亡。
- 建议：解析失败 FAIL、断言基线、WARN 改 FAIL 或降级移出门禁。
- 需裁定：是

### TST1-33 [中] apo_register 管理员往返销毁既有注册且无恢复
- 位置：test/smoke/smoke_apo_register.py:127-136
- 类别：正确性
- 证据：直接 regsvr32 注册→反注册，不备份 APO/CLSID 原指向，无 try/finally；装有正式版时跑一遍删掉 APO 注册。
- 影响：真机音效静默失效；键消失断言在原本没装时也成立。
- 建议：记录原值 finally 恢复，或仅键缺失/指向构建产物时往返。
- 需裁定：是

### TST1-34 [中] effects_allparams 拒收不验回读且无行数哨兵
- 位置：test/smoke/smoke_effects_allparams.py:181-196；test/smoke/smoke_factory_presets.py:164-238
- 类别：测试缺口
- 证据：越界写 rc≠0 直接放行不查回读在界内；参数表正则漏行无计数断言；factory skipped 只打印，spec 解析全坏 rejected=0 照样 PASS。
- 影响：覆盖静默缩水、拒收污染值漏检。
- 建议：拒收后回读断言；加 checked/skipped 哨兵。
- 需裁定：否

### TST1-35 [中] race 文件 join 超时后仍 destroy/use，崩溃掩盖 FAIL
- 位置：test/smoke/smoke_comp_race.py:232-273；test/smoke/smoke_ddc_race.py:235-241、test/smoke/smoke_ddc_race.py:507
- 类别：并发与RT
- 证据：join 超时只记录 alive，随后照常 process/destroy；线程真挂死时 use-after-free 崩，汇总定位丢失。
- 影响：死锁场景变无信息崩溃。
- 建议：任一 alive 打印 FAIL 后 os._exit(1)，不再碰 handle。
- 需裁定：否

### TST1-36 [中] 源码子串断言 or 弱化、空串回退与扫描面真空真
- 位置：test/smoke/smoke_d5_slot_timeout.py:91、test/smoke/smoke_b1d_comp_startup.py:113、test/smoke/smoke_audio_modes_linux.py:203、test/smoke/smoke_android_capture.py:53-58、test/smoke/smoke_platform_isolation.py:71-165、test/smoke/smoke_release_strings.py:49-57、test/smoke/smoke_spatial_fdn_removed.py:274-283、test/smoke/smoke_reverb_boundary.py:268-280、test/smoke/state_source.py:23-28、test/smoke/smoke_dll_dirs.py:67-101、test/smoke/smoke_dart_chcap_authority.py:40-86、test/smoke/smoke_asio_driver_params.py:97-244、test/smoke/smoke_asio_string_params.py:81-121、test/smoke/smoke_ui_trace_contract.py:125-180
- 类别：契约一致性
- 证据：单子串/or 析取可单独成立；read 失败回空串使 not in 恒真；扫描目录非递归、不存在静默 continue、扫 0 文件也 PASS；part 缺失静默跳过；strip_comments 非词法感知，字符串内 // 吞行；函数体切片截到 EOF/首个 }，存在性可被无关代码满足；字段检查全文件子串不在目标函数内也算。
- 影响：契约钉子松动，改名/搬移/换写法假绿。
- 建议：扫描面文件数下限、缺失 FAIL；词法去注释；花括号配对提取函数体；关键赋值形态断言。
- 需裁定：否

### TST1-37 [中] VM 三门 ran=false 无条件 PASS，detect 文件头承诺未实现
- 位置：test/smoke/smoke_vm_detect.py:43-46；test/smoke/smoke_vm_parallel.py:55-91；test/smoke/smoke_vm_pump.py:44-102
- 类别：测试缺口
- 证据：detect「本机期望 edition==3」未实现，found=false 也绿；parallel/pump ran=false 全门 PASS，启动失败与无 VM 同等放行。
- 影响：无任何环境能钉死本机应跑。
- 建议：严格模式 SKIP 转 FAIL；detect 实现 sniff。
- 需裁定：是

### TST1-38 [中] fault_latch 子进程 SKIP 子串凌驾 rc，scan id 回退硬编码
- 位置：test/smoke/smoke_plugin_fault_latch.py:237-486
- 类别：测试缺口
- 证据：输出含 CHILD-SKIP 即整节跳过，不看 rc 与 CHILD-FAIL；scan id 空时回退硬编码掩盖元数据缺陷；文件头承诺 unload+重挂清闩锁只测 unload。
- 影响：子进程真失败可被 SKIP 吸收。
- 建议：SKIP 须 rc=0 且无 FAIL 标记；id 缺失 FAIL；补重挂或改文件头。
- 需裁定：否

### TST1-39 [中] linux_plugin_host 进程在位断言认领任意同名进程且早退泄漏宿主
- 位置：test/smoke/smoke_linux_plugin_host.py:209-239、test/smoke/smoke_linux_plugin_host.py:765、test/smoke/smoke_linux_plugin_host.py:1090
- 类别：正确性
- 证据：pgrep 数全系统 plugin_host 进程，残留/并行/泄漏都算本链在位；run_chain 多处早退不 destroy，本身泄漏喂后续断言。
- 影响：宿主生命周期回归假绿、槽位污染。
- 建议：按父 pid 过滤；早退路径 destroy。
- 需裁定：否

### TST1-40 [中] iir_guard 模板手工同步无对账，静音只看尾部
- 位置：test/smoke/smoke_liveprog_iir_guard.py:59-84、test/smoke/smoke_liveprog_iir_guard.py:245-254
- 类别：契约一致性
- 证据：FIXED_TEMPLATE 内嵌副本称与产品模板同步但无比较；expect_silence 只看最后 4 块峰值，前 8 块爆音不判。
- 影响：产品模板退化此门照绿。
- 建议：读产品模板抽取/子串对账；静音看全程。
- 需裁定：否

### TST1-41 [中] plugin_host_editor SKIP 在 DLL 加载后、assert 可被 -O 抹除、PowerShell 失败伪装无宿主
- 位置：test/smoke/smoke_plugin_host_editor.py:23-72、test/smoke/smoke_plugin_host_editor.py:161-228
- 类别：测试缺口
- 证据：CDLL 顶层加载在插件缺失 SKIP 之前，DLL 缺失先崩永不 SKIP；全门 assert，python -O 恒真；hosts_for_parent 不查 powershell rc，空输出使 host 已退出断言假绿。
- 影响：条件假绿与误红。
- 建议：SKIP 前置；assert 换 check；查 rc。
- 需裁定：否

### TST1-42 [中] chain_stages 容差过宽、只读自报字段、rc 未查
- 位置：test/smoke/smoke_plugin_chain_stages.py:99-137
- 类别：测试缺口
- 证据：outRms 阈值 1e-6 衰减千倍仍过；insertStage 只读状态自报不验路由，out 不校验；slot_unload/get_status rc 不查，n≤0 切片后 json 崩。
- 影响：路由/增益回归漏检。
- 建议：量级下限并校验 out；查 rc。
- 需裁定：否

### TST1-43 [中] vaio_formats 数值门与 IPC 常量脱钩
- 位置：test/smoke/smoke_vaio_formats.py:56-195
- 类别：契约一致性
- 证据：kind 0/1/2 硬编码不 include IPC 头对账，常量改号数值门仍用旧号绿；截断只测不可见点、clamp 只测正向；源码子串计数注释也算。
- 影响：IPC 改号/截断回归漏检。
- 建议：include 真常量；补截断与负向样本。
- 需裁定：否

### TST1-44 [中] plugin_chain 只认 rc 不验标志行
- 位置：test/smoke/smoke_plugin_chain.py:13-20
- 类别：测试缺口
- 证据：不校验 exe 输出 ALL TESTS PASSED，陈旧/被替换 exe rc=0 即绿。
- 影响：包装门最弱一环。
- 建议：断言标志行。
- 需裁定：否

### TST1-45 [中] eel_matrix 前几例只断言有限，父进程不要求 PASS 标记
- 位置：test/smoke/smoke_eel_matrix_safety.py:181-193、test/smoke/smoke_eel_matrix_safety.py:449-450
- 类别：测试缺口
- 证据：负形状例无期望值/零信息断言，静默越界写但输出有限时 Release 假绿；父进程 rc=0 且无 sanitizer 关键词即 PASS。
- 影响：矩阵安全回归漏检。
- 建议：逐例期望断言；要求 PASS 标记。
- 需裁定：否

### TST1-46 [中] default_chain_flat 平直判定不含相位/延迟
- 位置：test/smoke/smoke_default_chain_flat.py:120-130
- 类别：测试缺口
- 证据：仅 4 频点 RMS/peak ±1%，纯延迟/allpass/部分失真可穿过，与 no colouring 宣称不符。
- 影响：染色回归漏检。
- 建议：样本级比对或冲激响应断言。
- 需裁定：是

### TST1-47 [中] ASIO driver 多处 rc/None 未查，陈旧块参与比对
- 位置：test/smoke/smoke_asio_driver.py:460-696、test/smoke/smoke_asio_driver.py:825-826
- 类别：正确性
- 证据：WASAPI 未打开 NOTE 跳过渲染断言；CopyLastOutputBlock 不查 rc/copied，陈旧块参与峰值比；遥测 pin/pout 为 None 时 max 崩并触发不还原；asio_probe 不查 rc。
- 影响：假绿或崩溃污染。
- 建议：逐项查 rc/None，陈旧数据先清零。
- 需裁定：否

### TST1-48 [中] deploy_hygiene 凭据与 root shell 不变量只有文本证据
- 位置：test/smoke/smoke_android_deploy_hygiene.py:43-62、test/smoke/smoke_android_deploy_hygiene.py:178-185
- 类别：安全
- 证据：只查常量/文案出现；inject 的 argv 本含 secret 形态，安全性靠 stdin 分支忽略 argv，门禁从不验证；远端路径换拼法即测不出。
- 影响：最敏感不变量证据强度与风险不匹配。
- 建议：捕获实际 argv/input 断言 secret 只在 stdin；直接测 shell 构造器。
- 需裁定：否

### TST1-49 [中] 生产退避 60 秒无门禁钉住，HAL R4 是 Python 复刻模型
- 位置：test/smoke/smoke_android_hal_contract.py:379-384、test/smoke/smoke_android_hal_contract.py:1049-1081
- 类别：测试缺口
- 证据：contract 只查 token，lock_model 测覆盖值，默认改 1/3600 照绿；R4 在 Python 重写上限比较只证明模型对，C++ 方向写反/计数凑数照绿，模型与源码口径已不一致。
- 影响：生产参数与包解析回归漏检。
- 建议：字面断言默认值；legacy 解析抽主机可编译头测真代码。
- 需裁定：否

### TST1-50 [中] jni_geometry/lock_model 通过判据不核对断言数与场景名
- 位置：test/smoke/smoke_android_jni_geometry.py:276-298；test/smoke/smoke_android_hal_lock_model.py:1338-1446、test/smoke/smoke_android_hal_lock_model.py:2935-2937
- 类别：测试缺口
- 证据：jni 当前变体只要求 rc=0 无 FAIL，驱动提前 return 0 也全绿；反向任意 FAIL 算数。lock passed 只查 fails=0 子串不核场景名/PASS 数；FakeEngine 不检测 reconfigure/close 与 process 重叠。
- 影响：检查被删光/场景映射错/并发回收回归漏检。
- 建议：要求 ALL PASS 与断言下限、场景名匹配；FakeEngine 加重叠 violation。
- 需裁定：否

### TST1-51 [中] engine_host 若干断言低于宣称结论
- 位置：test/smoke/smoke_android_hal_engine_host.py:263、test/smoke/smoke_android_hal_engine_host.py:348、test/smoke/smoke_android_hal_engine_host.py:495
- 类别：测试缺口
- 证据：6ch 只要求 changed>0；close 直通只查首样本；reset 只查标志不回读 viz 帧。
- 影响：部分处理/尾部改写/旧帧复活漏检。
- 建议：全宽/首尾断言、整段不变、回读帧。
- 需裁定：否

### TST1-52 [中] 恒真 check 与无断言段散布
- 位置：test/smoke/smoke_postgain_persch.py:161、test/smoke/smoke_string_readback.py:93-97、test/smoke/smoke_vb_8x8_budget.py:195、test/smoke/smoke_multislot_and_stages.py:133-145、test/smoke/smoke_vaio_bridge.py:171-178
- 类别：测试缺口
- 证据：check(...,True) 从未回读；双槽音频/旁路只打印 rc 不查；get_param_str 只验 rc、viz_read >=0 恒真式。
- 影响：对应行为回归漏检、计数虚增。
- 建议：回读真值/比对输出。
- 需裁定：否

### TST1-53 [中] 子进程 rc 未查与双接受口径
- 位置：test/smoke/smoke_progress_ui.py:152-233、test/smoke/smoke_sync_artifacts_tool.py:36-42、test/smoke/smoke_apo_doctor.py:36-64
- 类别：错误处理
- 证据：serve 只验能退出，崩溃也 PASS；sync rc 0/2 双接受只验汇总行；apo_doctor 不查 rc，打印 JSON 后崩也 PASS。
- 影响：工具崩溃被吸收。
- 建议：断言 rc 与语义输出。
- 需裁定：否

### TST1-54 [中] win32 探针陈旧复用、编译进仓库、单格式冒充全绿
- 位置：test/smoke/smoke_win32_plugin_host.py:92-267
- 类别：契约一致性
- 证据：probe 存在即复用不看源码变更；产物与中间文件写 test/smoke；VS 路径硬编码；CLAP/VST3 只跑其一仍打印全绿，VST3 音频只验 peak>0 直通也过。
- 影响：测旧二进制、污染工作区、覆盖虚报。
- 建议：哈希/mtime 重编落临时目录；分格式计数；验增益值。
- 需裁定：否

### TST1-55 [中] 弱断言：噪声频谱、MP3 帧数、商业插件与单格式段
- 位置：test/smoke/smoke_viz_controlled_signals.py:155-167、test/smoke/smoke_mp3.py:58-83、test/smoke/smoke_three_key_plugins.py:106-144、test/smoke/smoke_plugin_bus.py:134-151
- 类别：测试缺口
- 证据：white/pink 只查尖峰全零也过；MP3 frames 只验 >0、抽查漏峰、固定临时名写仓库；vendor 不符只 WARN、只 load/unload 不跑音频、子串选插件；CLAP 缺失只跑 VST3 仍全绿。
- 影响：对应回归漏检。
- 建议：能量/幅值下限、精确帧数、mkstemp、vendor FAIL、分段计数。
- 需裁定：否

### TST1-56 [中] 清理靠正常路径，断言失败泄漏宿主/句柄/临时目录
- 位置：test/smoke/smoke_plugin_bus.py:143-155、test/smoke/smoke_plugin_pdc.py:149-161、test/smoke/smoke_lsp125_plugin_licenses.py 等 lsp 四件、test/smoke/smoke_convolver.py:9、test/smoke/smoke_convolver_spectrum.py:10
- 类别：正确性
- 证据：finally pass、destroy 在 try 内，失败不销毁进程外宿主占槽；mkdtemp 不清理；convolver 共用固定临时文件并行互踩。
- 影响：后续测试污染与工作区残留。
- 建议：destroy/unload 进 finally；TemporaryDirectory。
- 需裁定：否

### TST1-57 [中] VAIO 桥异常一律 SKIP 掩盖桥损坏
- 位置：test/smoke/smoke_vaio_channel_mode.py:156-177
- 类别：错误处理
- 证据：bridge_compat/detect 任何异常变 det={} 后 SKIP，桥加载失败与无桥不可区分。
- 影响：桥回归假绿。
- 建议：异常分型，加载失败 FAIL。
- 需裁定：否

### TST1-58 [中] C/C++ 探针工厂悬垂、参数通路与 GUI 单例问题
- 位置：test/smoke/probe_vst3.cpp:36-37、test/smoke/probe_vst3.cpp:148-332；test/smoke/probe_vst3_gui.cpp:34-35、test/smoke/probe_vst3_gui.cpp:222-396；test/smoke/probe_clap_gui.c:21-267；test/smoke/probe_vst2_gui.cpp:24-142；test/smoke/x11_tree_check.c:18-30；test/smoke/probe_gain.c:54-98；test/smoke/vdc_resampler_test.c:30-76
- 类别：内存安全
- 证据：VST3 工厂 release 到 0 delete this 不清 g_factory，下次返回悬垂指针；两探针 CID 相同可去重选错；process 不处理 inputParameterChanges、负 numSamples memset 巨值、gain 非原子、空指针 memcmp；GUI 探针全局单例覆盖、重入泄漏 Display/窗口、无 X 错误处理可 exit 宿主；x11 见证只打 WM_NAME 可被残留同名窗口满足；probe_gain strncpy 不保证 NUL；vdc malloc 不查空。
- 影响：探针自身 UAF/崩溃或假见证，掩盖产品信号。
- 建议：工厂静态化或清零、分 CID、钳样本数、实例化状态、X 错误处理、见证输出窗口 id+父链。
- 需裁定：否

### TST1-59 [中] UI 会话状态备份在 __enter__ 失败时不恢复
- 位置：test/ui/ui_test_kit.py:188-285
- 类别：错误处理
- 证据：先删 %APPDATA% config/session 原件再启动，CreateProcess/窗口失败抛错时 __exit__ 不调用、永不恢复；备份/恢复失败只打印；APPDATA 空时相对路径。
- 影响：UI 测试启动失败删掉开发者配置。
- 建议：失败路径恢复、备份失败中止、APPDATA 缺失报错。
- 需裁定：否

### TST1-60 [中] vm_abi_check 宣称的 viz 帧检查不存在
- 位置：test/vm/vm_abi_check.py:2-10、test/vm/vm_abi_check.py:64-76
- 类别：测试缺口
- 证据：文件头 [3] 称验 viz_read 1600B 帧，正文只复查 not fails，从未调用 viz_read。
- 影响：帧布局漂移不被抓。
- 建议：补真检查或删宣称。
- 需裁定：否

### TST1-61 [中] apo_runner 参数解码与校验脆弱
- 位置：test/vm/apo_runner.py:20-58
- 类别：正确性
- 证据：unicode_escape 二次误解码非转义中文与反斜杠；--mode 末尾越界、heartbeat 非数字抛错，无 JSON 错误回包。
- 影响：端点匹配错或崩溃无结构化错误。
- 建议：只解 \uXXXX、其余透传；校验失败 JSON+rc2。
- 需裁定：否

### TST1-62 [中] 其余 ctypes 签名缺口
- 位置：test/smoke/smoke_graph_order.py:188、test/smoke/smoke_latency_real_resource.py:182-184、test/smoke/smoke_viz_lowfreq.py:68、test/smoke/smoke_viz_multichannel.py:78、test/smoke/smoke_linux_alsa_backend.py:96-186、test/smoke/bridge_compat.py:31-60
- 类别：内存安全
- 证据：get/set_param、destroy 未设 argtypes 时 int 句柄截断；snd_pcm 多数无签名，size_t 按 int 截断；ab_start 无签名。部分因句柄为 c_void_p 对象或现值小暂安全。
- 影响：地址高位非零时野指针/偶发崩。
- 建议：统一补 argtypes/restype。
- 需裁定：否

## 低

### TST1-63 [低] test/README 计数与豁免表过期
- 位置：test/README.md:7-8、test/README.md:43-49；test/runner.py:270、test/runner.py:520
- 类别：死代码与冗余
- 证据：仍写 smoke 143 项、Linux PASS14/SKIP129、Dart 70 文件，实查清单 256 项；豁免表称 three_key 不挂 runner，实际已登记平台集合与清单。
- 影响：按 README 判断覆盖得错误结论。
- 建议：更新或删易过期数字，豁免表对齐。
- 需裁定：否

### TST1-64 [低] data/ 多数音频样本无引用一致性登记
- 位置：test/data/（8 文件）
- 类别：契约一致性
- 证据：reverb_presets.json 被 param_contract Part L 逐值比对（契约基准勿删，引用一致），chwalk 被 run_mc_walk.sh 引用；其余 6 wav 代码无引用、无格式/哈希清单。实查格式与文件名相符：5.1=6ch/48k/24bit、7.1=8ch/48k/24bit、立体声=2ch/96k/24bit、chwalk=8ch/48k/16bit。
- 影响：素材漂移无从判读。
- 建议：登记用途、格式、SHA-256，不删样本。
- 需裁定：否

### TST1-65 [低] apo_param_layout/debug_policy/g7_2 卫生项
- 位置：test/smoke/smoke_apo_param_layout.py:51-189、test/smoke/smoke_debug_policy.py:27-36、test/smoke/smoke_g7_2_bridge_abi.py:46-141
- 类别：测试缺口
- 证据：变异清单被清空时循环空转；生成器无 timeout 不打印 stderr；Trace/HUD 只查文件存在空文件过；g7 输出为空 IndexError 掩盖失败、硬编码 MSYS2 路径。
- 影响：窄条件假绿或定位丢失。
- 建议：清单非空断言、timeout、内容标记、空输出兜底、路径走配置。
- 需裁定：否

### TST1-66 [低] ASIO driver/channel_map/eel/geometry 卫生项
- 位置：test/smoke/smoke_asio_driver.py:67-417、test/smoke/smoke_asio_driver_channel_map.py:54-177、test/smoke/smoke_eel_matrix_safety.py:277-280、test/smoke/smoke_geometry_pin.py:225
- 类别：正确性
- 证据：PE 截断抛 struct.error 非 FAIL；getDriverVersion >=1 容差放宽；遥测句柄泄漏；64 字节对齐未断言；夹具期望用被测头系数；create 未查 null；get_i 忽略 rc；G3 单样本变化即过。
- 影响：窄条件假绿/崩溃。
- 建议：逐项收紧。
- 需裁定：否

### TST1-67 [低] linux_plugin_host/pulse/assets 卫生项
- 位置：test/smoke/smoke_linux_plugin_host.py:87-379、test/smoke/smoke_linux_plugin_host.py:1009-1122、test/smoke/smoke_linux_pulse_output.py:141-152、test/smoke/smoke_liveprog_assets_matrix.py:89-333、test/smoke/smoke_liveprog_gmem_guards.py:359-370
- 类别：死代码与冗余
- 证据：相对路径依赖 cwd；源码不变量弱子串；by_name 覆盖双架构条目；深扫 rename 滞留 .gate_hidden；mkdtemp 不清理、DISPLAY 不还原、Xvfb 不 wait；pulse flush/unload rc 不查；assets glob 只收一层、固定临时 WAV、get_i 不查 rc；guard_wav 残留假红。
- 影响：维护陷阱与偶发假红/假绿。
- 建议：ROOT 锚定、清理还原、递归 glob、查 rc。
- 需裁定：否

### TST1-68 [低] assert 查 rc、vaio clock、VM JSON 类型洞
- 位置：test/smoke/smoke_plugin_chain_stages.py:54、test/smoke/smoke_linux_plugin_host.py:1094-1102、test/smoke/smoke_vaio_clock_grid.py:68-185、test/smoke/smoke_vm_detect.py:48、test/smoke/smoke_vm_pump.py:51-106、test/smoke/smoke_vm_parallel.py:77
- 类别：测试缺口
- 证据：assert 在 -O 失效；grid 不查单调/上界、共用固定 build 目录并行相撞；bool 是 int 子类可过 edition/groups；maxDiff 负值过；并行只查 par<ser；6 秒跑只要求 1 秒帧量。
- 影响：窄条件假绿。
- 建议：check 替代 assert、类型与下限断言、独立构建目录。
- 需裁定：否

### TST1-69 [低] fault_latch/editor 编译器与时序卫生项
- 位置：test/smoke/smoke_plugin_fault_latch.py:174-255、test/smoke/smoke_plugin_host_editor.py:103-208
- 类别：平台条件
- 证据：cc/c++ 硬编码缺失判 FAIL 与他门 SKIP 口径相反；mkdtemp 不清理；descendants 重复枚举；resize 固定 sleep 无轮询假红。
- 影响：口径不一致与 flake。
- 建议：统一编译器口径、清理、轮询。
- 需裁定：否

### TST1-70 [低] Android 夹具清理/超时/时序/文档头卫生项
- 位置：test/smoke/smoke_android_hal_engine_host.py:700、test/smoke/smoke_android_jni_geometry.py:220-300、test/smoke/smoke_android_hal_lock_model.py:2555-3084、test/smoke/probe_stall.c:33-194
- 类别：正确性
- 证据：rmtree ignore_errors 静默残留；git show 无 timeout、编译超时 traceback；S13 靠 1ms 轮询抓 300ms 窗负载敏感，多阈值时序型；S15 双 close 都 ok 与注释不符；头注释场景清单漂移；probe_stall strcmp 不判空、nanosleep 可提前、strtol 不查尾随、0 不能关卡顿。
- 影响：残留、假红/假阴性、维护误判。
- 建议：清理告警、统一 timeout、闸门式观察、同步头注释、参数校验。
- 需裁定：否

### TST1-71 [低] 相对路径依赖 cwd 与硬编码构建路径散布
- 位置：test/smoke/smoke_multislot_and_stages.py:10、test/smoke/smoke_plugin_chain_enable.py:22、test/smoke/test_cross_system_verify.py:16、test/smoke/smoke_plugin_bus.py:18-20、test/smoke/smoke_multichannel_discrete.py:28 等约 60 文件
- 类别：平台条件
- 证据：相对 abspath 只在 runner cwd=ROOT 时正确；约 60 文件自拼构建路径仅 16 个走 engine_artifact，含 C:/AuraDSP 回退。
- 影响：单独运行误报，路径迁移整批 SKIP/误红。
- 建议：__file__ 锚定，逐步迁 engine_artifact。
- 需裁定：否

### TST1-72 [低] 容差偏宽但有反向对照
- 位置：test/smoke/smoke_mc_comp_rate.py、test/smoke/smoke_mc_binaural.py、test/smoke/smoke_loudness.py、test/smoke/smoke_liveprog_response.py（相对差 30%/35%、±10%、若干 dB 窗）
- 类别：测试缺口
- 证据：均有非空转下限兜底，暂不构成假绿，仅回归灵敏度低。存疑：是否收紧需 owner 定灵敏度目标。
- 影响：小幅回归漏检。
- 建议：按历史方差收紧。
- 需裁定：是

### TST1-73 [低] 杂项：psutil 跳过、scan 弱断言、BOM、bundle 存在性、空端点真空真
- 位置：test/smoke/smoke_liveprog_gmem.py:52-60、test/smoke/smoke_plugin_arch_detect.py:134、test/smoke/smoke_three_key_plugins.py:1、test/smoke/smoke_linux_bundle_layout.py:34-53、test/smoke/smoke_apo_inspect.py:50-68、test/smoke/_tmpcleanup.py:44-47
- 类别：测试缺口
- 证据：psutil 缺失内存断言整段跳；scan rc>=0 弱断言；文件带 BOM 工具链需 utf-8-sig；bundle 只查 exists 空文件/目录可过；apo_inspect 空端点 for-else 与 all() 恒真；清理失败只 WARN 不进汇总。
- 影响：窄条件假绿与泄漏无人发现。
- 建议：isfile+size、SKIP 口径合并、告警进汇总。
- 需裁定：是

### TST1-74 [低] runner --smoke 参数被忽略、only 为空可假绿
- 位置：test/runner.py:978-979、test/runner.py:1134-1160
- 类别：死代码与冗余
- 证据：--smoke 与默认行为等价；only 过滤为空时循环不执行 all_pass 保持 True 返回 0，当前仅 --android 内部集合调用。
- 影响：接口误导；集合误清空时假绿。
- 建议：only 为空判 FAIL；--smoke 保留兼容并注明。
- 需裁定：否

## 覆盖清单

- 通读文件：owner 近期改动 43 个（runner.py + 42 smoke，15,753 行）逐个通读全文；测试基建 engine_artifact.py、README.md、ui/ 9 个、vm/ 2 个、fixtures/ 2 个、uispec/ 1 个通读（合计 16 个、约 2,441 行）。
- 假绿面审文件：未改动 smoke Python 219 个（约 40,867 行，去重后；分两半各 110 个、边界 smoke_liveprog.py 重叠 215 行）逐个打开审断言恒真/少传参/跳过/容差/登记/异常吞没面；未改动非 Python smoke 源 11 个（1,971 行）同审。smoke 合计 272 个、57,427 行全覆盖。
- data/ 8 个只审引用一致性与格式（wav 头、json 可解析、代码引用方），未逐样本听审；reverb_presets.json 确认为契约基准未动。
- 跳过项及理由：test/date/ 75 个日期证据归档（不在 297 口径，非门禁代码）；test/prebuilt/linux-x64/libprojectM-4.so.4 第三方二进制（只核文件类型、SHA-256 46eb52c2… 与引用方，无源码可审）；二进制 wav 内容本身。
- 登记对账实查：runner 清单 256 项无重复、无幽灵 smoke；PLATFORM_ANY 68 / LINUX 9 / WINDOWS 176 / ANDROID 9 无重复，ANDROID⊂ANY；磁盘 smoke .py 260 个，未入清单 4 个（3 helper + test_iem_and_fabfilter）；清单中 3 项无平台集合。
- 问题计数：高 25 / 中 37 / 低 12，共 74 条。
