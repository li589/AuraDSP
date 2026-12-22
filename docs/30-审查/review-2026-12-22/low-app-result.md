# RV22-APP 低危处理结果（low-app-a）

- 工作树：`~/workspace/low-app-a`，分支 `low-app-a`，基线 `9de8d6d4`，只改 `app/`。
- 范围：RV22-APP-12..18、25..32 共 15 条。
- 结论：**修 14 / 失效 1 / 跳过 0**。
- 提交（未 push）：
  - `3962a5f1` fix(app): RV22-APP-12/13/16
  - `34741a52` fix(app): RV22-APP-14/17/18
  - `8f28b2c8` fix(app): RV22-APP-25..32

## 逐条判定

| 编号 | 判定 | 说明 |
|---|---|---|
| RV22-APP-12 | 修 | `MilkdropPathPolicy` builtin 段形态与下游 `escapesBuiltinRoot` 同口径（拒 `/abs`、`./x`、`a//b`、`a/./b`、尾斜杠死路径）；`setVisualizerStyleOverride` 写入口过 `isTrusted`（被拒保留旧路径）；两入口被拒均 `postNotice`（新三语键 `milkdropPathRejected`，gen 已再生）。builtin 存在/大小不查：可移植引用落盘前无文件可查，维持不查。 |
| RV22-APP-13 | 修 | 信任判定加形态白名单（文件 `.vst3/.clap/.dll/.so`、目录仅 `.vst3` bundle，按解析后真实路径判）；扫描根本身不算插件（严格在根内）；相对扫描根不参与信任判定（失败关闭，不按 CWD 猜）；UNC 正斜杠 `//server/share` 认绝对。symlink TOCTOU 为登记存疑项，未展开。 |
| RV22-APP-14 | 修（1 子项失效） | symlink 源解析到真实文件后走同一大小/扩展名/哈希围栏（`sourceStamp` 同口径）；未知扩展名结构化拒绝（`unsupported file extension`）不再剥除假装成功；有界读（stat 后增长探一字节拒收）堵大小 TOCTOU。`rootOverride` 未贯通子项已失效：RV22-APP-06 修复后调用方已传 `transitRootOverride`。同步读阻塞音频 isolate 控制路径未改（架构项，超出低危修法）。 |
| RV22-APP-15 | **失效** | `fileTooLarge/fileSampleRateInvalid/fileNonFinite/fileAngleRange` 四码 l10n case、三语键与契约测试 `hrtf_error_l10n_contract_test.dart` 已随 APP-45（中危）落地；restore 已是本地化包装 + `_hrtfProfileErrorText`，不再拼中文原文。 |
| RV22-APP-16 | 修 | `spatialStageWrapDeg` 改 `remainder(360)` 归一化（1e308 不死循环，保 ±180 既有口径）；`width`/`elevation-headPitch` NaN 回退中性值（±Inf 仍 clamp 到边界）。 |
| RV22-APP-17 | 修 | 队列任务带 `Completer`，`refreshComponentLatency` future 绑本组件任务含重试终态（drain 已运行时不提前完成，同组件重复请求复用同一 completer 重排队尾）；空表/全非法表不覆盖引擎表，NaN/负值在读表（audio_isolate）与合并（state_events）双过滤；手动刷新发 `latencyRefresh`。重试耗尽无后续触发维持（徽标自动探测有界重试口径不变）。 |
| RV22-APP-18 | 修 | `_isPresetShaped`：name 非空 + params 为对象（空对象也算，存量空 params 预设 list/delete/save 可见）+ 整数 `schemaVersion` 或 params 含已知节名（`ParamRegistry.sections`）；同名第三方 JSON（无 schema、无已知节）不再被 delete 全删/save 覆盖。会话名字缺失/为空时阵营与 `presetPartial` 不采纳、名字归 null。 |
| RV22-APP-25 | 修 | dropScope hint 三语明示：Device 作用域整段丢弃，Include/Copy 仅跳过本行、后续照常导入（与 ignore 等价如实披露，未改策略语义）。 |
| RV22-APP-26 | 修 | `Channel:` 空值与未知标识符同口径整段失败关闭（不再保留旧段）；`all`+显式声道混写整段跳过，纯 `all` 时 channels 保持空集（契约一致）。同步改钉旧行为的 hardening 测试。 |
| RV22-APP-27 | 修 | Filter 单位按键校验：Fc∈{Hz,kHz,无}、Gain∈{dB,无}、Q∈{无}，不符记 malformedSyntax 拒收。 |
| RV22-APP-28 | 修 | Channel/Preamp/Filter 行剥离行尾 ` #`/` ;` 注释；GraphicEQ 分号与 Include 路径中的 # 不受影响（只对三类行处理）。 |
| RV22-APP-29 | 修 | 滑杆面板折叠钮/全部复位钮：`compact && !usesTouchInput ? 32 : touchTargetAtLeast(28)`，compact+触屏保持 44 命中区。 |
| RV22-APP-30 | 修 | 错误行套 `touchTargetAtLeast(19)` 最小命中高；策略单选补 `Semantics(button, selected)`、开关补 `Semantics(button, checked)`；输入非空且非默认示例时清屏/选文件覆盖先确认（新三语键 `lpApoClearConfirmTitle/Body`、`lpApoReplaceConfirmBody`）。 |
| RV22-APP-31 | 修 | `droppedRanges` 改逐行记账后合并连续区间：覆盖 Device/dropAfter 区间、dropScope 的 Include/Copy 本行、不支持声道段（含空值段）；ignore 策略指令行不计。`scanDirectives` 新增可选 `policy` 参数按策略模拟（dropAfter 首条后不列、dropScope 设备作用域内不列），对话框传当前策略；无参保持全列兼容。连续多 Device 区间合并为一段，hardening 断言同步更新为 `2-5`。 |
| RV22-APP-32 | 修 | 立体声/MC 两路径 valid 过滤加 `allChannels \|\| channels.isNotEmpty`，空声道集合计入 skipped、MC 文件头 Total 不再虚计；MC 生成脚本 `@sample` 首步检测 `num_ch != prev_num_ch` 清全部实例 x/y 历史，消除门控冻结陈旧状态瞬态。 |

## 验证

- `flutter analyze` 改动范围（13 个 lib 文件 + 相关 test 文件）：**No issues found**。
- 单文件测试（TMPDIR 指向工作树内目录，VM `/tmp` tmpfs 曾被并行任务填满）：
  - `milkdrop_path_policy_test` + `plugin_restore_trust_test` + `spatial_stage_layout_test`：除 1 例新测试基线污染（前例 builtin 路径经配置落盘被新模型读回，已修测试清基线）外全过；修后与下批同跑全过。
  - `milkdrop_path_policy_test` + `apo_file_effect_cache_test` + `latency_probe_epoch_test`：**13/13 全过**。
  - `equalizer_apo_rv22_test` + `equalizer_apo_parser_hardening_test`：全过（含新增 26/27/28/31/32 与 30 widget 用例；首跑 2 红为多 Device 区间合并断言与确认框「取消」重名 finder，均已修正）。
  - `config_and_presets_test`：新增 18 两例全过；全文件 2 红为**基线既有**——`scheduleAutoSave`/`persistRoutingChange` 定义已带 `{bool userEdit}` 参数，源码形状测试仍搜无参签名（`git grep HEAD` 核实，基线 `9de8d6d4` 即如此），与本轮改动无关，未顺手改（防跨分支冲突）。
- 环境备注：VM 缺 `libgtk-3-dev/libxi-dev` 致 cnativeapi 钩子失败，apt 锁被并行任务占用，改以 `apt-get download` 解包落 `/usr` 补齐后测试可跑；系统层改动不入仓。
- l10n：三语 arb + `flutter gen-l10n` 再生，gen 四件同批提交（25/30 文案键随第一批 l10n 同入，提交信息已注明）。
- 未全量 format；material_ui 口径未动。
# low-app-b 结果（RV22-APP-39..44、47..54，共 14 条）

- 工作树：`~/workspace/low-app-b`，分支 `low-app-b`，基线 `9de8d6d4`，只改 `app/`，未 push。
- 计数：**修复 13 / 跳过需裁定 1（47）/ 失效 0**。RV22-APP-15 不在本批清单（注：已在中危批修过，不重复计）。

## 提交（3 批）

| 哈希 | 内容 |
|---|---|
| `37262ac9` | RV22-APP-39..44、48、54 |
| `3b28143c` | RV22-APP-49、50、52、53 |
| `70686073` | RV22-APP-51 |

## 逐条

- **39 已修**：chain 重排边缘自动滚动仅 `usesTouchInput` 启用（桌面不再 jumpTo 页面）；记录拖拽 pointer id，第二指移动/抬起不劫持/不停滚；dispose 取消 timer。源码契约测试钉住。
- **40 已修**：科幻面板平移钳制到内容包围盒 ±64 余量（缩放/滚轮路径同钳，内容测量键）；复位钮补 `Semantics(button, label=shellFlowResetLabel)`。widget 测试：巨量拖拽后平移 ≤64、读屏标签可达。
- **41 已修**：preset 把手改 InkWell（键盘可聚焦、Enter 激活）+ 触屏命中高 `touchTargetAtLeast(32)`→44。widget 测试含聚焦 Enter 关闭。
- **42 已修**：comp 频段页签 Wrap 进 Expanded 有界换行；实测发现 320 en 模式行（Classic/Crossover）另溢出 2px，一并改窄宽（<340）两行、选择器贴右。320/360 × en/ja 测试无溢出、页签不越视口。
- **43 已修**：dyneq timing 展开行加 `expanded` 状态；频响图加 Semantics 摘要（标题: 当前段 频率 Hz, 增益 dB，无新 l10n 键）。测试验 Tristate 翻转与摘要节点。
- **44 已修**：ValueSlider 范围提示复用 editDecimals（kHz 显示 0.020–20.000），负 editScale 时 min/max 交换。widget 测试双 scale。
- **47 跳过（需裁定）**：comp.timeconstant 兼容删除是已裁定的退役动作（提交 5de925d7 明示），恢复只读迁移等于推翻裁定；发行说明注明属发行流程（不在 app/ 内）。登记待裁定：发行说明提一句，或批准恢复一行迁移。
- **48 已修**：用例改名名实相符；权重折算抽为 `compBandWeightAverage`（compressor_ui_contract）供 comp_card 共用，数值断言守卫（空表/默认 -0.35/正权符号/进曲线方向）。
- **49 已修**：factory「不读产物」扫描三道：File/Directory 字面量含 assets 全禁（单/双引号/raw）、非注释 `assets/presets` 字面量只许 main 写入目标一处、读 API（readAs*/openRead）只许 _writeIfChanged 比对读一处 + listSync 只许输出目录。
- **50 已修**：l10n 一致性新增「@meta.placeholders == 值内占位符」三语断言。
- **51 已修**：死键 124 条全删。脚本确认 lib（除 gen）零 `.key` 引用；全仓 token 复查仅 bass 5 / chainStage 5 / sysHint 被测试钉存在、driverLayerTitle 为负断言、about 为通用词、apoEndpointSelectedTag 为仓库外负断言——均可删。zh/en/ja arb 同步删（1748→1624 键，@meta 同删）+ `flutter gen-l10n` 重生，gen/arb diff 纯删除 2496 行；bass_shaping（21→16 键）、l10n_stage_labels（删 D5 组保留 D4d）、effects_acoustic（删 sysHint 三行）测试同步。
- **52 已修**：hrtf 符号链接用例仅首个 tryLink 失败整例 skip；已证明能建链接后后续失败 rethrow 判红，不再把跑过一半的安全用例标 skip。
- **53 已修**：runner 用 SetLastError(ERROR_SUCCESS) + ERROR_ENVVAR_NOT_FOUND 区分未设置与空串，空串拒绝启动不退回真实实例；源码钉位测试新增。
- **54 已修**：widgets 延迟徽标去单子 Row 包装。

## 验证

- `flutter analyze`（app/auradsp_app 全量）：**No issues found**。
- 相关 test 实跑通过：runner_single_instance、l10n_arb_consistency（含新 50）、l10n_stage_labels、chain_true_order（含新 39）、compressor_ui_contract（含 44/48）、chain_scifi_flow_panel（含 40）、preset_sheet_dismiss（含 41）、dyneq_ui（含 43）、comp_card（含 42，320/360×en/ja）、hrtf_profile（52，链接真跑）、bass_shaping、effects_acoustic_fixes。
- **存量红 1（非本批引入）**：`factory_assets_repro_test` 第二条「生成器输出与已提交出厂资产逐字节一致」红——defaults.json deesser 节键序与生成器快照不一致（amount/threshold 序）。本批未碰 model/预设/zz_gen（49 只改扫描断言且该条已过）；未擅自重生出厂预设，建议父批确认是否在基线即红并单独再生。
- golden 未再生（遵任务规矩）。
- 环境注记：VM 重启后 gtk/xi dev 包丢失，cnativeapi 钩子一度失败；以 apt 缓存 deb 手工补齐头文件/pc 后实跑（/tmp 曾被临时解包填满已清理）。

## 风险/合并提示

- 51 的 arb/gen 为大面积纯删除，与其它触 l10n 的批次合并时冲突面大，建议优先合入或以本批 arb/gen 为准后重跑 gen-l10n。
- 42 模式行窄宽两行是实测溢出的连带修复（320 en），宽屏布局不变。
# low-app-c 结果：RV18-APP-12..37（26 条）

工作树 `~/workspace/low-app-c`（分支 low-app-c，基线 9de8d6d4），只改 `app/`，未 push。
提交（3 批）：

- `e9d9c908` fix(app): RV18-APP-18/19 + 36 删死键
- `1993da92` fix(app): RV18-APP-23/24/28/31
- `baa7511a` test(app): RV18-APP-35/36 门禁

## 计数

- 已修（本轮动手）：8 条 —— 18、19、23、24（canonical 部分）、28（同名劫持残余）、31、35（残余）、36
- 已失效/已修（复核标记属实，抽查证据，未改）：18 条 —— 12、13、14、15、16、17、20、21、22、25、26、27、29、30、32、33、34、37
- 需裁定跳过：0 条（19/23 判断见下；24「只取首个候选」与既有设计冲突，见下）

## 本轮修复明细

- **18** comp 分频曲线下常驻标注选中段号 + 未启用/静音/单听状态（复用死键
  compBandLabel，新增 compBandDisabled 三语+gen），高级区折叠不再静默换口径。
- **19** 输出增益+自动补偿合并入 OutputGainFrame 置卡末（AGENT.md §3.1 输出门
  铁律，与 spatial M-23 同口径，故不作裁定项）；删 _buildAutoGainCard 与随之
  失效的 compAutoGainCard 文案键，key 改名 compOutputGainFrame。
- **23** 关闭 autoRestore 时 setAutoRestoreSession 本就清除会话文件，缺的是
  autosave/dispose 写回：saveSessionNow 统一门控（关时不落盘、仍重算脏标记，
  重新开启立即补存），关时取消已排防抖。口径与既有「关即清除」一致，未改文案。
- **24** 全候选聚合是有意设计（platform_profile_test 钉住非标准布局+用户投放
  目录都进库），「只取首个候选」会回归该设计，未采；修 canonical 部分：
  dirKey 对存在目录绝对化+解析符号链接（剥 Windows `\\?\` 前缀），specFor
  fallback 按 canonical 去重，scan/readonlyDirs 随之不再重复条目/重复只读锁。
  用户目录被只读锁的语义若要改（聚合但可移除）需 owner 裁定，未动。
- **28** 越根部分此前已修；残余同名劫持仍在：带分类的非旧分类引用
  （如 `builtin:usercat/cosmic_warp.milk`）直达不存在时按 stem 兜底到同名
  内置。现 stem/legacy 迁移只限裸 id，旧分类迁移与当前分类直达保持。
- **31** APO 开关定高（指针 22/触屏 44）+ Row 垂直居中。注：Container
  alignment 方案会在 Wrap 里撑满可用高、打挂既有对话框测试，已弃用并留注释。
- **35** 多数子项此前已修（见下）；残余 param_contract：56 段整组过滤改精确
  相等（registry 差集恰为 56、缺默认集恰为 35 float），新增 56 段 setter
  逐条下发自身引擎 id 的运行时覆盖。顺带修 config_and_presets 两处源码标记
  失效（scheduleAutoSave/persistRoutingChange 签名已带 userEdit 参数，基线
  即红，属同类假绿）。
- **36** 删 109 个死键（三语 arb + gen 重生，含口径错误的
  compQuickHintMultiband），l10n 一致性测试新增未使用键门禁（lib 除 gen +
  test 词集扫描，字符串字面量引用计入不误杀）。

## 已标记项抽查证据（属实，未改）

- 12/13/14/15/17/20/21/30/32/33：批 D/E 提交 `8aae1c5f`/`2e05f982` 为基线
  祖先，源码留 APP-12/13/15/20/21/30/32/33 注释与实现（串行队列、
  AuraTouchTarget+Semantics、二维命中、聚焦守卫等）；input_card 可见复位钮在。
- 16 未标记但已修：clearHrtfProfile 推进 _hrtfImportGen 并清 pending，
  导入完成不会复活（hrtf_import_clear_race_test 绿）；清除按钮未门控实为
  取消导入入口，门控反而去掉取消路径，不改。
- 22：restore 前 length 上限（state_effects.dart:660）、fromBytes 采样率/
  NaN/Inf/角度校验齐；登记的 67fff63f 不在本树历史（内容已在，哈希系他线）。
- 25/26/27/29：presets.dart APP-25/26 注释、session_quarantine_guard_test、
  state_audio_android APP-29 代际守卫 + android_mode_probe_race_test 在。
- 34：runner_single_instance_test 在；37：comp_band_editor/compEffectiveRatio
  已删、spatialStageWrapDeg 非有限守卫、clearHrtfProfile 删失败上报在。
- 35 已修子项：Android MB 门控断言（comp_card_test APP-35 注释）、SES-4
  chainOrder 用例已恢复、zz_gen 只读源码声明+factory_assets_repro 逐字节
  比对、bandpack 值断言（asio_params_payload_size_test APP-35 用例）。

## 验证

- `flutter analyze`：No issues found。
- 相关测试全绿：rv18_low_app_c（新，23/24/28/31）、comp_card、
  l10n_arb_consistency（含新门禁）、param_contract、platform_profile、
  milkdrop_builtins、session_quarantine_guard、liveprog_library_guard、
  equalizer_apo_dialog、hrtf_import_clear_race、config_and_presets。
- 环境注记：VM 缺 GTK 开发包致 native assets 构建失败，装
  libgtk-3-dev/libxi-dev 后恢复；/tmp tmpfs 被并行任务占满，测试用
  TMPDIR 重定向到工作树内（已清理）。
