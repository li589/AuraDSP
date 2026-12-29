# 新增改动审查：app/（2e04db04..b383153f，99 提交，177 文件 +14218/-3117）

- HEAD `b383153f`，只读审查。四分区：core/state+engine、liveprog/EqualizerAPO、features/ui、l10n/预设/测试。
- **计数：54 条（高 2 / 中 22 / 低 30）**。编号 RV22-APP-NN 顺序对应分区 A(core) B(liveprog) C(features) D(l10n/test)。
- 声称修复核查要点：APP1-12 非 L/R 声道段**真修**；b383153f 压缩频段 kHz 换算**真修**无回归；deesser 阈值 UI+三语+出厂预设齐全；HRIR pending/上限、APO 缓存失效、解码移出 isolate、latency 代际主体真修；**回读 rid 守卫未真修（死代码，RV22-APP-02）**；l10n 三语各 1742 键、键集/占位符差集全空、gen 同步；测试无新增 skip、容差放宽仅 1 处有依据。
- 未能实跑 flutter test（VM 缺 gtk/xi 开发包，cnativeapi 钩子失败），关键结论以脚本/探针复现。

# 附：app lib/core + lib/engine 审查（Part A，A-NN）

- 范围：`2e04db04..b383153f`，`app/auradsp_app/lib/core/`（排除 `lib/core/liveprog/`）+ `app/auradsp_app/lib/engine/`，共 30 个改动文件（+1931/−547）。逐文件 diff + 关键上下文全文件核对。只读，未改代码、未跑测试。
- `b383153f` 不含本区 Dart 改动（仅 UI 两文件 + C++ 引擎），无本区条目。
- 计数：**高 2 / 中 8 / 低 8，共 18 条**。
- 声称修复核查：`76382b8d` HRIR pending/上限/有限值主体真修（残余 A-05、A-15）；`cf662136`/`2980f690` APO 缓存删除/常规覆盖真修（内容级失效未覆盖，A-06）；`f6c2967d` 解码确移出音频 isolate（命令全序副作用 A-03、A-11）；`73af3ef8` latency 代际/串行队列主体真修（A-10、A-17）；`65f4e4a0` rid 守卫**未真修**（RV22-APP-02），设备共享 future 成立但引入 A-07。

## 高

### RV22-APP-01 高 — session quarantine 失败后的「不覆盖原件」被启动回放自动解除
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/state.dart:2185`、`lib/core/state/state_session.dart:181,192,652`
- 证据：隔离失败置 `_sessionSaveSuppressed=true`，注释称「用户第一次真实编辑会解除」。但 `scheduleAutoSave()` 无条件 `_sessionSaveSuppressed=false`（:192），且 `replaySessionToEngine()` 全量 setter 回放期记账、finally（:652）无条件补调 `scheduleAutoSave()`；ready 必触发回放，启动后一个防抖窗口即 `saveSessionNow()` 覆盖隔离失败的原件（可能是未来版本数据）。`saveSessionNow()` 本身不查抑制，`persistRoutingChange` 等内部路径可直写。
- 影响：APP-27 只在引擎永不 ready 时成立。
- 建议：quarantine 失败用独立标志，仅显式用户编辑解除；回放补存与 saveSessionNow 都查该标志。

### RV22-APP-02 高 — 回读租约 rid 从未回显，`65f4e4a0` 的 rid 守卫是死代码
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/state/state_session.dart:260`、`lib/core/state/state_events.dart:1525`、`lib/engine/audio_isolate.dart:1994`
- 证据：主侧发 `getParams+rid`，接收侧查 rid，但 isolate 的 `'evt':'params'` 回包从不写 rid（全仓 grep `'rid'` 仅发送/接收两处）。rid 恒 null、守卫恒不触发：旧请求迟到回包仍消费当前租约，可把用户最新改动回滚成旧快照。重启清零部分是真的。测试 seam 只能测接收侧，掩盖发送侧缺失。
- 建议：回包带 `'rid': m['rid']`；补跨 isolate 契约测试。

## 中

### RV22-APP-03 中 — 解码移出后 await 破坏命令全序：桥模式暂停/定位在解码期被吞
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/engine/audio_isolate.dart:2408,2573,2644,2675`
- 证据：`fromMain.listen((raw) async)` 不串行。桥解码 await 期间 `bridgeFileData=null`，`sourcepause` 落 else 只置桥路径不读的 `filePaused`，`sourceseek` 两分支皆不命中被丢弃；解码完成无条件 testStart+commitStart 从头播放。此前同步解码时二者排队在 start 后正常生效。本地定位同样丢失。解码期桥被切走时静默 break 不发失败回执，UI 乐观态无人纠正（若切模式另发 source stop 则被 reqId 覆盖，此点存疑）。
- 建议：记录解码期 transport 意图，start 提交后应用；或 source 命令串行队列；桥变化补失败回执。

### RV22-APP-04 中 — HRIR pending 挡住 restore 后无人补跑；超时迟到回执致三方分叉
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/state/state_effects.dart:545,563,587,619`
- 证据：① restore 在 pending 时 return，注释称等提交/失败后再恢复，但 commit/fail/超时都不补调 restore；pending 若是新引擎唯一上传且失败，旧档永不进引擎，`spatialHrtf` 却已被回放置 true（state_session.dart:386）。② 超时只清 pending 不推进 `_hrtfUploadGen`：迟到成功回执 gen 仍相等，`_onHrtfStatus` 清 error 写 count/taps，但 commit 因 pending null 不落盘不更新 name/path——引擎新 profile、UI 与 bin 旧 profile，重启回退无提示。
- 建议：fail/超时补调 restore(force)；超时推进代际或发 clear+restore。

### RV22-APP-05 中 — restore 的 catch 不查代际，旧失败覆盖新导入状态
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/state/state_effects.dart:615-650`
- 证据：成功路径两次复验 genAtStart，catch 无条件写 `hrtfError`；restore await 期间用户导入新 profile 后旧 restore 抛错，错误记到新导入头上。restore 上传前先置 name/count/taps，引擎拒绝时只清 count/taps，name 残留「Saved HRIR」。
- 建议：catch 查代际；字段改成功回执后提交或失败一并清 name。

### RV22-APP-06 中 — APO 中转缓存只验存在性：目标损坏/源 stamp 伪造仍命中
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/engine/audio_isolate_apo.dart:204`、`lib/engine/apo_transit.dart:502,635`
- 证据：命中条件=源 stamp 不变+目标为普通文件。目标副本被截断/覆写成垃圾仍返回，绕过 `_atomicWriteFileSync` 已有哈希校验（`_copied.contains` 同样只查存在）。同尺寸覆写并恢复 mtime 时 stamp 可不变。源已在中转根内时原样直通，内容与文件名哈希无关，可冒充已校验副本。
- 影响：缓存失效只覆盖删除/常规覆盖；坏副本让 APO 长期加载坏 IR/DDC 无上报。
- 建议：命中校验目标 size；目标 mtime 变化时重验哈希；根内源要求文件名=内容哈希才直通。

### RV22-APP-07 中 — 设备刷新共享 future 后监听扫描与手动刷新可并发、旧扫描覆盖新
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/state/state_audio_pipeline.dart:778,1001,1087,1103,1119`
- 证据：refresh 改 `_deviceRefreshFuture` 后不再置 `_deviceRefreshInFlight`，但 `_applyMonitorScan/_onSysMonTick/_requestDeviceRefreshAfterChain` 仍以该标志互斥。sysmon gate 只在 tick 开始查 future，探针在飞时手动刷新启动，两份扫描并发、完成序任意，旧快照可后完成并 `_applyDeviceScan` 覆盖新结果（含默认/调和）。
- 建议：impl 期间同步置 inFlight 或三处改查 future；扫描应用加启动序号只应用最新。

### RV22-APP-08 中 — 插件 loadCache 与扫描/改目录竞态；禁用目录即清缓存回写
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/plugins/plugin_manager_cache.dart:55,79,96`、`lib/core/state.dart:2147`
- 证据：loadCache 构造期 unawaited，新增逐条 await 解析拉长窗口；期间扫描或改扫描目录，loadCache 仍按旧 `_scanDirs` 判定并 `_plugins=kept`+saveCache 覆盖扫描结果。信任只认启用根：暂时禁用目录或外置盘未挂载，全部缓存条目被剔除落盘，重新启用须全量重扫。
- 建议：loadCache 代际/扫描互斥、完成复验 scanDirs；未启用/根缺失只隐藏不剔除。

### RV22-APP-09 中 — 预设节回滚非整节原子：钩子副作用与异步路由不在镜像内
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/presets.dart:624-710,732-800`、`lib/core/param_schema.dart:2459,2731`
- 证据：`_validateSpec` 只校验 spec 顶层类型，钩子列表元素（eq gains/qs、stereo bands、channelTrims）仍可在写后抛错靠回滚兜底；镜像仅 spec+customSnapshot：routing customApplyOnly 无 customSnapshot，回滚重跑 postApply 但异步管线重建不可撤销；eq 回滚经 applyEqCurve 重采样不保证逐值还原；`_sectionMirror` 注释称含 sessionOnly 供回滚，`_rollbackSection` 却跳过 sessionOnly（当前 apply 也跳过故无害，钩子写会话键则不回滚）；钩子节外副作用不在镜像。`chainOrder` 在循环外无 try，抛错时节已应用但身份/指纹未更新。
- 影响：「被跳过的节保证整节不变」不成立。
- 建议：注释降级尽力回滚登记残余；routing 补 customSnapshot 并预校验钩子元素；chainOrder 纳入 try 计 skipped。

### RV22-APP-10 中 — 延迟实测失效映射不全，实测长期覆盖引擎表
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/state/state_core.dart:155-200`、`lib/core/state.dart:2380`
- 证据：componentLatency 实测优先引擎表，映射缺 `crossfeed.enable`、`comp.channels`（MC 掩码 0 时引擎归零）、spatial 三参对 comp/tube 工作率的影响；回读直接写字段不经 setInt/setFloat，除两处外不失效。关 crossfeed 后卡片仍显旧实测至手动刷新/重启。总延迟走引擎聚合不受影响，属展示诚实性，与本轮目标直接冲突。
- 建议：补齐映射；或实测带指纹/有效期，与引擎表差异过大自动失效。

### RV22-APP-11 中 — 播放源大小闸门：MP3 不受 maxBytes、WAV 放大到 4GiB、空文件判成功
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/engine/audio_isolate.dart:285`、`lib/engine/audio_wav.dart:141,172,189`
- 证据：`maxWavBytes` clamp 上限 4096MiB，worker 生成 fold+raw 两份 Float32List 再复制回，内存峰值数倍文件。MP3 分支不传 maxBytes，只靠引擎 64MB 硬限，调小/调大均无效，文案仍写 64MB。0 帧 WAV 返回成功，桥 testStart(frames=0) 后仍 playing=true；采样率无上限。
- 建议：MP3 同样 stat 闸；WAV 上限与引擎 gate 同源封顶；frames==0/rate 越界判失败。

## 低

### RV22-APP-12 低 — MilkDrop 策略与下游口径不一致，另有写入口绕过
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/milkdrop_path_policy.dart:21`、`lib/core/state.dart:515,525`
- 证据：`builtin:/abs/x.milk`、`builtin:./x.milk` 过策略正则，下游 `escapesBuiltinRoot` 判越根永不加载，死路径永久保留不清洗；builtin 不查存在/大小。`setVisualizerStyleOverride` 直写 milkdropPresetPath 不经 isTrusted（唯一调用方 UI 抽屉，风险低，不变量不成立）。预设路径被拒只 dbgLog，节计成功用户无感知。
- 建议：与 escapesBuiltinRoot 共用判定；override 入口过策略；被拒 postNotice。

### RV22-APP-13 低 — 插件信任：根内任意文件/根身可信，相对根按 CWD 解析
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/plugins/plugin_manager.dart:340-375`
- 证据：只查绝对+真实路径在启用根内，不查扩展名/类型，根内任意文件及根目录本身（_isInsideDir(root,root)=true）都送 pluginSlotLoad。config 相对扫描根按 CWD 解析，信任范围随启动目录漂移。UNC 正斜杠 `//server/share` 误杀。检查与加载间 symlink TOCTOU（存疑，本地面有限）。
- 建议：文件/bundle+扩展名白名单、不得等于根；扫描根归一绝对路径。

### RV22-APP-14 低 — APO 中转：symlink 源被拒、未知扩展名剥除、rootOverride 未贯通、大小 TOCTOU
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/engine/apo_transit.dart:76,112,472,596`
- 证据：symlink 源直接拒，IR 在链接路径下 APO 模式失效只有日志；`.aiff` 等目标名无扩展名，引擎按扩展名识别则失败且错误不指真因。`isTransitPath(source)` 未传 rootOverride（生产恒 null，仅测试/未来调用方）。大小检查后整读无复验，增长可破 64MiB；同步读+哈希仍阻塞音频 isolate 控制路径。
- 建议：symlink 解析后同围栏；扩展名不合规结构化报错；贯通 rootOverride；读后复验长度。

### RV22-APP-15 低 — HRIR 新增错误码未接 l10n
**【2026-12-29 复核已被代替完成】** 原问题已失效/被后续改动覆盖（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/hrtf_profile.dart:267,297,305,313`、`lib/core/state/state_effects.dart:432`
- 证据：`fileTooLarge/fileNonFinite/fileSampleRateInvalid/fileAngleRange` 在 `_hrtfProfileErrorText` 无 case，回落中文原文，违 M-17 契约；restore 把 `$e` 拼进本地化文案。_safeChild/manifest 检查后重读 TOCTOU 属本地面登记不展开。
- 建议：补四码 l10n+契约测试枚举全部 code。

### RV22-APP-16 低 — spatialStageWrapDeg 巨大有限值仍死循环
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/spatial_stage_layout.dart:54`
- 证据：APP-37 只挡非有限，1e308 时 while 减 360 永不退出；调用方量级受限实际面小。width/elevation NaN clamp 仍 NaN。
- 建议：`% 360` 归一化，非有限回退。

### RV22-APP-17 低 — 延迟队列 future 提前完成；引擎表可被空表清掉
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/state/state_events.dart:2282,2236`、`lib/engine/audio_isolate.dart:65`
- 证据：drain 已运行时 refresh 立即返回，任务不丢但完成语义不成立；重试耗尽后无后续触发。`_mergeEngineComponentLatency` 空 Map 也 clear，读表任一异常返回 {} 即清整表；NaN/负值不校验。`latencyRefresh` 命令无人发送，手动刷新不刷新引擎表。
- 建议：future 绑本组件任务；空表不覆盖；过滤非有限/负值；手动刷新发 latencyRefresh。

### RV22-APP-18 低 — 预设身份/形态判定残余
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/core/presets.dart:236-260`、`lib/core/session_memory.dart:237`
- 证据：`_isPresetShaped` 只要求 name+非空 params，同名第三方 JSON 带 params 仍被 delete 全删/save 覆盖；params 空对象的存量预设 list/delete/save 都看不见，同名保存产生第二份。会话名字缺失但阵营为 bool 时仍写阵营，半残身份继续持久化。
- 建议：形态加 schema/已知节名；阵营仅名字非空时采纳。

## 抽查通过
- deesser.threshold 全链（spec 注册/默认 −26/域与引擎表一致/APO 槽 417/回读/回放/systemFx 签名）；comp.timeconstant App 侧零残留、槽 11 退役、类型表长=容量。
- channels.layout 恒 0 全入口归一，旧会话 layout=1 不复活。
- Android 捕获 orphan 结算、Root watcher seq/inFlight 守卫逐路径走查无旧覆盖新。
- telemetry v9 deesser 尾行偏移与 22 行展开、旧块回退 −120 一致。
- APO v22 mask 基址 480、count 增长不升版主体成立（count 超容量损坏块未拒，A-06 同类信任面未单列）。


---

# LiveProg / EqualizerAPO 导入审查（2026-12-22）

- 范围：`2e04db04..b383153f` 中 `app/auradsp_app/lib/core/liveprog/` + `lib/features/liveprog/`（5 文件，+1575/-194）：`equalizer_apo_parser.dart`、`rbj_biquad_generator.dart`、`equalizer_apo_dialog.dart`、`library/liveprog_library_dialog.dart`、`sliders/liveprog_sliders_panel.dart`。只读审查，未改代码。
- 方法：逐文件 diff + 全文上下文 + 调用方核对（对话框为生成器唯一生产调用方）；数值类结论用 VM Dart 探针实测解析/生成输出（探针在 /tmp，未入库）。

## 总评 / APP1-12 判定

**APP1-12 已真修（主路径）**：`Channel: C/LFE/RL/RR/SL/SR` 逐声道入集合、未知标识符（含 RC、数字声道号、`L RC` 混合）整段跳过且段内 Preamp 不落全局、显式列全 8 声道不折叠为 `all`（`eb5ed45d`，parser:714-728 只认 `ALL` token）、`L R` 不等同 all、多声道走 `liveprog.mc` 且 RL/RR 双目标（8ch spl6/7、4ch spl2/3）与前级双定义（`7570e98d`）均正确。MC 槽映射与 num_ch 门控（C/LFE/SL/SR ≥6、RL/RR ==8/==4、all 写满 8 槽靠越界丢弃）在 2/4/6/8ch 下自洽；同槽滤波器保文件顺序。立体声侧 both→L→R 分组与前级前置相对 APO 顺序执行有重排，但均为 LTI 线性运算、可交换，不构成问题（仅浮点末位差）。
残余问题集中在：数值合法域只管 Filter 不管 Preamp、定点格式化两端仍漏、Fc 超 Nyquist 不设防、闸门在解析之后、效果类指令（GraphicEQ 等）部分导入无策略卡、窄屏/触摸细节。共 **14 条：中 6、低 8**（无高危；B-01/B-02 为最接近高危的两条）。

## 条目

### RV22-APP-19 [中] Preamp 无合法域：超大增益直达 EEL，且大值格式化仍出指数记法（a89d44d1 未覆盖大端）
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:595-606`（Preamp 累加无范围校验；合法域常量 362-365 只管 Fc/Gain/Q）；`rbj_biquad_generator.dart:530-543`（`_formatNum`）。
- 证据：探针实测 `Preamp: 400 dB` → `g_preamp_db = 400.0;`，EEL 侧 `10^(400/20)=10^20` 线性增益；`Preamp: 1000000000000000000000 dB`（1e21）→ 生成 `g_preamp_db = 1e+21.0;`——Dart `toStringAsFixed(12)` 对 ≥1e21 返回指数串 `1e+21`，`_formatNum` 见无小数点又补 `.0`，正是 a89d44d1 声称消除的 EEL2 误读形态（小端已修、大端未修）；400 位数字 Preamp 解析为 Infinity 后被 `_finiteOrZero` 静默归零、无 issue。
- 影响：多打一个 0 的前级（如 -4.5→45、或粘贴损坏数值）可致爆音/削波或 Inf×0=NaN；与 Filter Gain [-60,40] 的拒收口径不一致，用户无任何提示。
- 建议：Preamp 单行与累加值设合法域（参照 Gain 量级，如 [-60,40] 或更宽但有限）越界记 outOfRange 拒收；`_formatNum` 对 |v|≥1e15 一律钳制/拒收而非格式化，补大值与 Infinity 累加的回归用例。

### RV22-APP-20 [中] Fc 上限 96kHz 与运行时 srate 无关：Fc>Nyquist 时 RBJ 系数不稳定（极点出单位圆）
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:362,810`（`maxFreqHz=96000`）；`rbj_biquad_generator.dart:573-733`（各 `calc_*` 直接 `w0=2π·freq/srate`，无钳制）。
- 证据：LP Fc=30000、srate=48000、Q=0.707 时 alpha=sin(w0)/2Q<0，归一化 a1≈2.829、a2≈3.001，极点模 ≈1.732>1，@sample 递推指数发散至 Inf/NaN。Fc=24000@48k 极点模=1 临界振荡。探针确认 `Fc 96000 Hz` 合法导入并原样生成 `calc_lowpass(96000.0, ...)`。
- 影响：高采样率设备导出的预设（Fc 25–40k 的空气感峰值/低通并不罕见）落到 44.1/48k 链路即发散——爆音后 NaN 静音，且脚本头无警告。
- 建议：EEL `calc_*` 入口统一 `freq = min(max(freq, eps), srate*0.49)`（或按 APO 行为在生成注释中标注钳制）；补 Fc>srate/2 的系数稳定性用例。

### RV22-APP-21 [中] 极小正 Fc/Q 被 12 位定点格式化成 0.0：Q=0 除零 NaN、LP Fc=0 全静音
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:810-826`（只查 `>0`，无下限）；`rbj_biquad_generator.dart:535-543,558-560`（`toStringAsFixed(12)` 后去尾零）。
- 证据：探针实测 `Q 0.0000000000001`（1e-13）合法导入，生成 `calc_peak(1000.0, 0.0, 3.0)` → `alpha=sin(w0)/0` 系数 NaN；`LP Fc 0.0000000000001 Hz` → `calc_lowpass(0.0, 0.707)` → b 系数全 0、输出恒零。`hasValidNumbers`（parser:237-238）只查有限与 >0，守不住格式化后归零。
- 影响：畸形/损坏输入不被拒收，反而生成 NaN 或静音脚本，与 APP1-41「Q=0 让系数变 NaN 故拒收」的立项理由自相矛盾，只是把 0 换成了 1e-13。
- 建议：解析器给 Fc/Q 设实际下限（如 Fc≥1Hz、Q≥0.01，越界 outOfRange），或 `_formatNum` 保证正数不格式化为 0（提高小数位并断言）；两者取一并补边界用例。

### RV22-APP-22 [中] 256KiB/2048 闸门在全量解析之后：大输入先在 UI isolate 卡死，闸门只省生成
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_dialog.dart:140-160,184`（先 `parse` 全文、再查滤波器数、生成后查字节、`scanDirectives` 再扫一遍）；`rbj_biquad_generator.dart:40-45`（上限只是常量，`generate()` 本身不执行闸门）。
- 证据：文件导入上限 8MiB（ResourceGate.maxTextBytes）；探针 8.2MB/20 万行 Filter 文本 parse≈1.84s + scan≈0.53s（VM JIT），且每行建 ApoFilter/ApoParseIssue 对象；不支持声道段 20 万行产出 200001 条 issue（逐行记，parser:588-594/616-622），对话框展开时把全部 issue join 成一串（dialog:839-847）。粘贴路径无大小上限。另 `_recompute` 写 errorLines/skippedLines 触发控制器 notify→监听器再排一次 150ms 重算（dialog:111-116,185-186；setEquals 只止住第二圈），大输入实际解析两遍；清屏/选文件/切策略的立即重算与待触发防抖也不互斥。
- 影响：误选大文件/粘贴日志即可冻结对话框数秒至更久，2048 闸门救不了已付出的解析成本；issue 洪水还拖慢 buildTextSpan 着色。
- 建议：解析前先按文本长度/行数闸住（或解析中途超限即停并记一条汇总 issue）；skipped 类 issue 聚合计数而非逐行；scanDirectives 与 parse 合并一遍；重算入口取消待触发防抖、着色集合赋值不经文本监听器回环。

### RV22-APP-23 [中] 效果类指令（GraphicEQ/Convolution/Delay/Stage/Eval/Trigger）只记 issue、部分导入照常 Apply，无策略卡
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:407-414,652-664`；`equalizer_apo_dialog.dart:620-697`（策略卡只认 Device/Include/Copy 的 scan 结果）、`916-924`（Apply 仅被空代码/超限/MC 不支持禁用）。
- 证据：探针 `GraphicEQ: 20 0; 1000 6; 20000 0` 单行文件 → 0 滤波器 + 1 条 unsupportedDirective，生成纯前级脚本，Apply 可用——用户把 GraphicEQ 型 APO 配置（AutoEQ/Peace 常见形态）导入后得到近空脚本覆盖编辑器（调用方虽先确认丢弃未保存，但确认发生在打开对话框之前，用户此时以为导入成功）。Stage/Eval 同理：其作用域语义被丢弃、后续行按普通行导入。
- 影响：与 Device 等作用域指令「失败关闭 + 三策略」的口径不一致；部分导入仅靠底部一行小字警告，易误判导入完整性。
- 建议：效果类指令纳入策略卡清单（或至少在存在 unsupportedDirective 且有效滤波器为 0 时禁用 Apply 并明示「未导入任何滤波器」）；Stage 这类改后续行含义的指令按作用域指令同等处置。

### RV22-APP-24 [中] 对话框矮高/窄屏：策略卡+状态条挤爆固定高度内容区，可溢出或编辑区不可用
**【2026-12-29 复核已完成】** 按 owner 2026-12-24/25 裁定闭合（见 `residual-recheck-2026-12-24.md`）。
- 位置：`equalizer_apo_dialog.dart:454-458`（`dialogHeight=(h-160).clamp(220,520)`，下限 220 不随视口再缩）、`460-697`（状态条 Wrap + MC 提示 + 策略卡均为非弹性子项）、`700-790`（编辑区 Expanded，窄屏上下叠分）。
- 证据：横屏 640×360 时内容高被钳到 220，而状态条（触屏开关 minHeight 44）+ 策略卡（标题/说明/清单/44 高单选行/后果说明/跳过区间）+ 底部状态行合计明显超过 220，Column 非弹性部分溢出；竖屏 360×640 时内容高 480，状态条与策略卡在触屏 44 命中区下多行 Wrap 后，上下叠分的输入/预览各剩数十像素，基本不可编辑。标题与 actions 还在内容高之外。
- 影响：手机横屏/分屏小窗下出现 RenderFlex overflow 或编辑区被压没；策略卡恰是本轮新增件，未见窄屏/矮高用例（policy 测试固定 1200×900）。
- 建议：内容区改可滚动或策略卡可折叠；高度下限随视口收缩（借 `AuraDialogConstraints` 计入键盘 inset）；补 360×640、640×360 两档 widget 测试断言无 overflow 且 Apply 可达。

### RV22-APP-25 [低] dropScope 对 Include/Copy 等价于 ignore，对话框文案未披露
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:117-127,552-573`（Include/Copy 作用域只剩本行）；对话框 hint 只说「只丢弃该指令自身作用域内的内容」（dialog:341-345 引 l10n）。
- 证据：Copy 改变其后声道内容归属、Include 引入外部滤波器，丢本行后后续行仍按原声道导入，与 ignore 结果完全相同；三策略实际只有 Device 一条有区别。
- 影响：用户选「丢弃作用域内容」以为更安全，对 Include/Copy 并无额外保护，导入结果可能与原配置语义偏离而无感知。
- 建议：策略卡 hint 明示「Include/Copy 在此策略下仅跳过本行，后续照常导入」，或对 Copy 按作用域指令从严（丢弃其后至下一 Channel 段）。

### RV22-APP-26 [低] 畸形 Channel 行作用域处置不一致：空值保留旧段、all+显式声道被猜成 all
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:501-502`（`Channel:` 空值只记 issue、不改 scope）、`714-728`（`Channel: all L` → allChannels=true 且 channels 填满 8，与 ApoFilter 注释「all 时 channels 为空集」矛盾）。
- 证据：探针 `Channel: C` 后跟 `Channel:` 再跟 Filter → 滤波器仍归 C 且走 MC（已有测试把「作用域保持不变」钉为预期）；`Channel: all L` 无 issue 按 all 导入。两者都是「拿不准」输入，却与未知标识符整段跳过的失败关闭口径相反。
- 影响：手写/损坏配置的后续滤波器被静默归到旧声道或全声道，issue 只有一行语法错误、着色为拒收红，但实际已导入，易误读。
- 建议：空值与 all+显式混合按 unsupportedChannels 整段跳过（或至少 all+显式记 issue 并以显式集合为准）；同步改钉住旧行为的测试。

### RV22-APP-27 [低] Filter 键值单位不校验：Fc 带 dB、Gain 带 Hz、Q 带 dB 均照单全收
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:395-399,788-790`（`_kvToken` 单位组 `(Hz|kHz|dB)?` 与键无关，仅 Fc+kHz 做换算）。
- 证据：探针 `Filter 1: ON PK Fc 1000 dB Gain 3 Hz Q 1.41 dB` 无 issue 正常导入。
- 影响：单位写错/串列的损坏行不被拒收，与「未知参数拒收、不猜测」口径不一；实际危害小（数值本身仍按原位解读）。
- 建议：按键校验单位（Fc∈{Hz,kHz,无}、Gain∈{dB,无}、Q∈{无}），不符记 malformedSyntax。

### RV22-APP-28 [低] 行尾注释使整段被跳：Channel/Filter/Preamp 均不支持尾随 # 注释
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:484-487`（仅整行注释）、`704-728`（Channel token 含 `#` 即未知）、`774-786`（Filter 尾随 token 按未知参数拒收）。
- 证据：探针 `Channel: L # left` + Filter 行 → 整段 skipped、0 滤波器。APO/Peace 文件里行尾注释虽非主流但手写配置常见，且失败形态是整段丢失而非单行。
- 影响：兼容性缺口；有 issue 提示，不会静默错导入，故低。
- 建议：解析前剥离行尾 ` #`/` ;` 注释（注意 GraphicEQ 分号分隔与路径中的 #，只对 Channel/Preamp/Filter 行处理）。

### RV22-APP-29 [低] 滑杆面板 compact 档把触摸命中区压回 32，绕过 touchTargetAtLeast(44)
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`sliders/liveprog_sliders_panel.dart:228-229`（折叠钮）、`350-351`（全部复位钮，紧邻折叠钮且为危险操作、靠确认框兜底）。
- 证据：本轮 diff 把 `context.touchTargetAtLeast(28)` 改为 `compact ? 32 : touchTargetAtLeast(28)`；compact 是宽度档（<480），手机触屏恰落此档，命中区 32<44，与 ui_helpers「宽度只决定布局、输入能力独立判定」的 R7 口径相悖。
- 影响：窄屏触摸误触复位/折叠概率上升；复位有确认框，折叠无害，故低。
- 建议：`compact && !usesTouchInput ? 32 : touchTargetAtLeast(28)`，或视觉 32 外包 AuraTouchTarget 抬命中盒。

### RV22-APP-30 [低] 对话框细节：错误行点击区 <44、单选/开关无选中语义、清屏与选文件覆盖无确认
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_dialog.dart:828-855`（错误行 InkWell 高度= caption 文高、无 minHeight）、`304-336,373-400`（策略单选/开关 InkWell 只有图标表达选中态，无 Semantics selected/checked）、`566-580`（清屏按钮直接 `clear()`）、`347-368`（选文件直接覆盖当前输入）。
- 证据：策略/开关高度已用 touchTargetAtLeast(19)→44 达标，但错误行未套；清屏/覆盖丢失的是用户粘贴内容（触屏无 Ctrl+Z），与滑杆复位、编辑器丢弃均先确认的口径不一致。Apply 本身有调用方事前确认，无问题。
- 影响：触摸点不准、读屏不知当前策略、误触清屏丢输入。
- 建议：错误行套 minHeight 44；单选/开关补 `Semantics(selected:/checked:, button: true)`；输入非空且非默认示例时清屏/覆盖先确认。

### RV22-APP-31 [低] droppedRanges/scanDirectives 口径不完整：跳过区间漏报、指令清单多报
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`equalizer_apo_parser.dart:418-434`（scan 不看作用域，dropAfter 之后、设备作用域之内的指令也列）、`552-573`（Include/Copy 丢行不记 droppedRanges）、`501-520`（不支持声道段不记 droppedRanges）。
- 证据：对话框「将跳过第 X 行」只覆盖 Device/dropAfter 区间，Include/Copy 行与 RC 段实际跳过却不在汇总内；反之已被丢弃区间内的 Device 也出现在指令清单里，用户可能以为还要为它选策略。
- 影响：策略后果展示与实际导入不完全对账，属可信度细节。
- 建议：droppedRanges 补齐所有跳过来源（或汇总文案改「设备作用域将跳过」）；scan 结果标注已在丢弃区间的条目。

### RV22-APP-32 [低] 生成器对直接构造的空声道集合滤波器静默丢弃且不计数；门控实例状态冻结
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`rbj_biquad_generator.dart:77-98`（立体声：`allChannels=false, channels={}` 的滤波器 isStereoOnly 为真、却不入 both/left/right，skippedInvalid 不计）、`312-340`（MC：同类滤波器零实例、文件头仍计入 Total Active Filters）、`522-533`（门控假时 process_biquad 不执行，x/y 历史冻结）。
- 证据：解析器产不出空集合（Channel 段必非空），仅公开类型直接构造可达；num_ch 运行时切换（如 6→8）时 RL/RR 实例以陈旧状态恢复，产生一过性瞬态。
- 影响：API 契约不自洽（计数与实际不一致）；声道数切换瞬态轻微。
- 建议：valid 过滤加 `allChannels || channels.isNotEmpty` 并计入 skipped；门控恢复瞬态可接受则在生成注释中注明，或 num_ch 变化时在 @sample 检测并清状态。

## 未发现问题（抽查通过）

- APP1-12 主路径与显式 8 声道、RL/RR 双目标前级（见总评）；未知滤波器类型不回退 PK、未知参数/重复键/缺 Fc 拒收、科学计数法拒收、OFF 滤波器不参与生成、BOM 首行可解析（trim 吞 BOM）。
- a89d44d1 小端定点：`Preamp: 0.0000001 dB` 输出 `0.0000001` 无指数（既有测试覆盖）；生成器对 Infinity/NaN/Q=0 直接构造对象不抛错。
- 4ca59489 去 O(n²)（instancesByFilter）正确；对话框侧 2048/256KiB 闸门逻辑本身（超限禁用 Apply、清空预览）无误，问题只在闸门位置（RV22-APP-22）。
- `library/liveprog_library_dialog.dart` M-25 dirty 标志：保存成功后置 false、保存失败不清，单元素列表承载可变状态无实际竞态；未发现问题。
- 对话框策略切换/swap/invert 即时重算、MC 不支持时禁用 Apply、行内着色分级（拒收红/跳过琥珀）与错误行定位逻辑未发现问题（命中区与语义见 B-12）。


---

# AuraDSP 代码审查 — features（除 liveprog/）+ ui

- 范围：`2e04db04..b383153f`，`app/auradsp_app/lib/features/`（排除 `features/liveprog/`）+ `app/auradsp_app/lib/ui/`，共 39 文件 +1839/−1488。只读审查，未改代码、未跑测试（结论为静态 diff + 上下文核对）。
- 计数：**12 条**（中 6 / 低 6；无高危）。

## 重点项核实结论（无问题）

- **b383153f 压缩频段 kHz 输入换算：真修，无回归。** `ValueSlider._editValue` 语义为「显示 = 值 × editScale、回算 = 输入 ÷ editScale」（effects_page.dart:396-445），底层 Hz → kHz 应为 0.001，旧值 1000 确为倒置（输入 1.6 会回算 0.0016 再钳到 20 Hz）。新小数位逻辑按显示步长算：频段 step=1 Hz × 0.001 = 0.001 → 3 位，95 Hz 初值显示 0.095 无损；attack/release step=0.001 s × 1000 = 1 ms → 1 位（140.0），与旧行为一致；无 editScale 的滑块 displayStep=step 本身，step<1→2 位、step≥1/无 step→1 位，与旧式等价。测试 comp_card_test.dart 新增用例覆盖初值与 1.6→1600。唯一残余见 C-12。
- **deesser 阈值 UI（3479c812）**：ParamSlider 走 ParamRegistry.deesserThreshold（−48..−6 dB、step 0.1、已登记进 deesser section specs），标签/提示三语齐全（deesserThreshold / gateHintDeessThreshold），启用态随 section，与 freq/amount 同口径。无问题。
- **频谱等宽（e61d4925，ui/widgets.dart:1178-1196）**：统一柱宽取最窄对数频带跨度减 gap、带内居中，峰值线/顶帽同宽；窄宽下 `_minBarWidth=3` 兜底，相邻柱至多轻微相接（旧注释已接受的取舍）。无问题。
- **延迟挡位配色（e61d4925）**：本体在 core/state.dart（范围外），features/ui 侧仅消费；estimated ≤5 ms 由 accent 改 success 为有意统一，非回归。
- **UX 四批成果未被打回**：PopScope 逐级回退（shell visualizerInnerBack 协调、plugins 按 visiblePage 门控、visualizer 离屏不消费）逻辑闭合；ParamSlider 对数刻度未动；画布手势分工（EQ 窄屏弹窗禁拖改滑块+箭头、chain 面板独占）方向正确，细节问题见 C-03/C-04/C-08。新增代码无硬编码用户文案（中文字符串扫描为空，chain 面板旧硬编码 desc 已改 l10n）。

## 发现

### RV22-APP-33 中 — comp 系统全局模式下分频段控件仍可编辑，与提示文案矛盾
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/effects/comp_card.dart:130-140,243-248,360-442`
- 证据：sysFx 时模式选择器禁用（无法切回 classic）、mix/scHpf/outputGain/granularity/tfres/autogain/routing 已禁用，提示文案称「其余控件……已禁用」；但进入 sysFx 前若处于分频模式，`_buildBandTabs` + `_buildBandGroup` 的逐段 threshold/ratio/knee/attack/release/freq 滑块、solo/mute/enable 全部仍可操作（ParamSlider 默认 enabled 只看 section）。
- 影响：用户改的是不下发系统侧的影子值，所见非所听；且模式被锁在分频、经典五参数（真正同步的那组）反而够不着。
- 建议：sysFx 时分频组整体禁用（或强制展示 classic 组只读模式标签），与提示口径一致；补 sysFx+mb 状态的 widget 测试。

### RV22-APP-34 中 — comp「恢复默认频段」一键覆盖增益+频率，无确认无撤销
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/effects/comp_card.dart:34-42,192-193`
- 证据：`_restoreDefaultBands()` 直接写 7 段 gain 并 `resetCompFrequencies()`，按钮 onPressed 直达，无确认对话框。触发条件仅 gains 全≈0，频率可能是用户精心调过的自定义分频点，一并被清。
- 影响：误触即丢自定义频率（增益本就为 0 无损失，频率有）；与 UX 四批「危险操作确认」口径不一致。
- 建议：只恢复 gains、保留频率；或加确认并在文案中明示频率一并重置。

### RV22-APP-35 中 — EQ 窄屏弹窗底部按钮命中高 32，FittedBox 还会继续缩小
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/interactive_eq.dart:1352,1387,1401`
- 证据：取消/完成 `minimumSize: Size(0,32)` + compact 密度，触屏下也只有 32 高；左侧 flat/bypass chips 包在 `FittedBox(scaleDown)` 里，窄屏/ja 长文案时整体缩放，命中区随视觉一起缩到 44 以下。
- 影响：UX 四批「命中区 44」在新弹窗底部行被打回；误触取消会回滚全部编辑。
- 建议：触屏时 minimumSize 高度取 `touchTargetAtLeast(32)`；chips 改 Wrap/换行而非 FittedBox 缩放。

### RV22-APP-36 中 — EQ 弹窗高度下限抬到 200，矮屏/大字号下溢出风险
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/interactive_eq.dart:1195-1196`
- 证据：`height: (size.height*0.62).clamp(200, max(200, size.height-190))`，旧下限 140。屏高 ≤~340（横屏矮窗）时内容 200 + 标题 + 内边距 + dialog inset 超出可用高；内容 Column 内增益行/滑块/Q 行/按钮行均为固定高，textScale 放大时 Expanded 画布先被压到 0、随后 RenderFlex 溢出。注释仍写「UX-FX-29 高度下限随屏高收敛」，与新下限矛盾。
- 影响：横屏手机/矮桌面窗打开 EQ 编辑弹窗可能溢出报错或按钮被裁。
- 建议：下限恢复随屏高收敛（如 min(200, size.height-190) 且不设硬下限），或内容区可滚动；补 640×320 + textScale 1.3 用例。

### RV22-APP-37 中 — chain 频谱下拉「44 命中高」是假的：容器撑高、按钮本体未撑
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/chain/chain_spectrum_analyzer.dart:1511-1515,1573-1575`
- 证据：APP-30 给外层 Container 加 `minHeight: touchTargetAtLeast(24)`，但可点的 DropdownButton（isDense）高度不变、居中放置；上下留白区点按无反应（Tooltip 不处理 tap）。
- 影响：触屏实际命中高仍约 24-32，注释声称的 44 未达成，属假修复。
- 建议：给 DropdownButton 本体加 SizedBox 高 44 / `itemHeight` 与 padding，或整容器 InkWell 转发打开菜单。

### RV22-APP-38 中 — MilkDrop 解析缓存失效判据只看根目录 mtime，子目录变化不失效；metadataCache 未随根清理
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/visualizer/plugins/milkdrop_preset.dart:104,118-145,332-338`
- 证据：`_dirStamp` 只 stat 根目录；预设文件增删发生在分类子目录时只更新子目录 mtime，根 mtime 不变，负缓存（null）长期粘住——新落盘的预设仍解析不到。另外 builtinDir setter 清了四个迁移/搜索缓存，但 `_metadataCache` 未清，`lightweight()` 新增的 direct-key 直查会把旧根的 preset 对象直接返回。
- 影响：失效引用自愈（S1 的卖点）在「文件后到」场景失效；换根（测试/重落盘）后元数据串根。
- 建议：stamp 纳入一层子目录 mtime 集合或对负缓存设 TTL；setter 同步清 `_metadataCache`。

### RV22-APP-39 低 — chain 重排边缘自动滚动：桌面也触发、外部 jumpTo 与重排拖拽叠加
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/chain/chain_order_card.dart:72-116,251-258`
- 证据：L-34 本意是触屏（列表 NeverScrollable、随页滚），但 `_onReorderStart` 不分输入模式：桌面指针拖拽时靠近视口上下 72px 也会 jumpTo 页面，而桌面列表本身是定高内滚，页面被拖动属意外。且 ReorderableListView 按视口坐标跟踪拖拽，外部滚动页面会让落点计算与手指位置错位（抖动/跳段）。另外 Listener 的 onPointerUp/Cancel 不分 pointer id，第二根手指抬起即停掉第一根的边缘滚动；dispose 未取消 timer（靠回调 mounted 自停，16ms 内自愈，仅不洁）。
- 建议：仅 `usesTouchInput` 时启用；记录拖拽 pointer id；dispose 取消 timer。

### RV22-APP-40 低 — chain 科幻面板平移无边界，内容可拖丢；复位钮无 Semantics
**【2026-12-29 复核已被代替完成】** 原问题已失效/被后续改动覆盖（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/chain/chain_scifi_flow_panel.dart:156-175,540-575`
- 证据：自定义手势替换 InteractiveViewer 后丢了 boundaryMargin，`_onScaleUpdate` 对平移不做任何钳制，内容可整体拖出 240 高面板；恢复靠双击（提示 3 秒后消失）或右上复位钮，而复位钮只有 Tooltip、无 Semantics label，读屏不可达。
- 建议：平移钳制到内容包围盒 ± 余量；复位钮补 Semantics(button, label)。

### RV22-APP-41 低 — preset_sheet 把手命中高 32 且不可键盘聚焦
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/preset_sheet.dart:216-240`
- 证据：M-15 禁下滑关闭后把手成唯一可视关闭入口（另有返回键/关闭钮），但高度写死 32，触屏低于 44；GestureDetector 无 focus，键盘用户只能靠 Esc/关闭钮。
- 建议：高度取 `touchTargetAtLeast(32)`；或换 InkWell 获得焦点与水波纹。

### RV22-APP-42 低 — comp 频段页签 Row+Wrap 窄屏溢出临界
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/effects/comp_card.dart:324-356`
- 证据：Row 内非 flex 的 Wrap 按单行固有宽布局（不会自己换行收缩）：7 个 ChoiceChip（触屏 padded）+ 间距约 276px，再加「频段/Bands」标签，360 宽下卡片内宽约 296px，en/ja 标签更宽时临界溢出；APP-13 抬高命中盒后更紧。无 320/360 触屏用例覆盖此行。
- 建议：标签与页签改 Column 或给 Wrap Flexible；补 320/360 × en/ja × touch 的溢出测试。

### RV22-APP-43 低 — dyneq 展开行/频响图 Semantics 不完整
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/effects/dyneq_card.dart:413-435,555-560`
- 证据：timing 展开行补了 Semantics(button) 但无 expanded 状态；`_DynamicEqScope` 整图 GestureDetector onTapUp 选段，读屏无任何节点（选段只能靠上方页签，功能可达但图本身无标签）。
- 建议：展开行加 `expanded: _expanded`；频响图加 Semantics(label: 当前段+频率/增益摘要)。

### RV22-APP-44 低 — ValueSlider 数值输入范围提示固定 2 位小数
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 位置：`lib/features/effects_page.dart:424-426`
- 证据：hint 用 `editMin/editMax.toStringAsFixed(2)`，与初值的小数位逻辑（editDecimals）不一致：kHz 显示「0.02 – 20.00」尚可，但未来 editScale 使范围 <0.01 时提示会显示 0.00 误导；editScale 为负时 min/max 亦未交换（当前无负 scale 调用方）。
- 建议：hint 复用 editDecimals；负 scale 时交换 min/max 或断言 scale>0。


---

# 分区审查：l10n / 出厂预设 / test / windows runner / app 零散文件

- 范围：`2e04db04..b383153f`，`app/auradsp_app/lib/l10n/`（arb 三语 + gen）、`assets/presets/`、`test/` 全部（79 文件）、`windows/runner/`、其余 app 零散文件（android SystemFxBridge.kt、lib/platform、lib/ui）。
- 方法：脚本核对 arb 键集/占位符/@meta、gen 成员集与简单字面量、预设 JSON 全量解析、test diff 的 skip/容差/expect 增删统计、净删文件逐个判读、新测试抽查（preset_apply_rollback、apo_file_effect_cache、milkdrop_load_sanitize、latency_accounting、dyneq_spec_range、channel_layout_retired、hrtf_error_l10n_contract、runner_single_instance、l10n_arb_consistency、factory_assets_repro）。
- 未能实跑 flutter test：本 VM 缺 gtk+-3.0/xi 开发包，cnativeapi 构建钩子失败（环境问题，非代码）。D-01 用与测试完全相同的正则逻辑在 Python 中复现。

## l10n 核对数字（脚本实测）

| 项 | en | ja | zh（模板） |
|---|---|---|---|
| 非 @ 键数 | 1742 | 1742 | 1742 |
| @meta 条数 | 95 | 95 | 226 |
| 区间变化 | +77 / −5 / 改 10 | +77 / −5 / 改 9 | +77 / −5 / 改 10 |

- 三语键集差集：**全部为空**（en∖ja、en∖zh、ja∖zh 均为 0）。
- 占位符差集（ICU `{name}` 与 `{name, plural/select/number, …}` 口径）：**0 条不一致**；三语 @meta.placeholders 与值内占位符亦 0 不一致。
- 空值/非字符串值：0。
- 新增 77 键（hrtfErr* 44、lpApo* 15、chainFlow* 9、comp/deesser/eq 5、spatial 3、shellFlowResetLabel 1）三语均有真实译文，逐条目检 ja 无英文残留；改动 10 键 ja 同步 9 条（lpUncompiled ja 原文「未コンパイル」本就与新义一致，未改合理）。
- ja 与 en 逐字相同 23 条、zh 与 en 相同 17 条，均为专名/缩写/纯占位符（AuraDSP、System APO、Shizuku、Kugou Music 等），无未译残留。ja 无日文字符且含 ≥2 英文词的 11 条同属此类。
- 删除 5 键（channelLayout、channelLayout512、channelLayoutHint、channelLayoutLegacy、compTimeconstant）在 lib/test 中无残留引用。
- gen 同步：基类与三语子类成员集各 1742，与 arb 键集双向差集为空；简单 getter 字面量与 arb 逐字比对 0 不一致；全部占位符均出现在对应 gen 方法体中。**gen 与 arb 同步。**

## 发现

### RV22-APP-45【中】HRIR error code↔l10n 契约测试在 HEAD 构造上必红，4 个 code 无映射、恢复路径漏中文原文
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`test/hrtf_error_l10n_contract_test.dart:14-36`、`lib/core/hrtf_profile.dart:267,288,297,305,313,321`、`lib/core/state/state_effects.dart:434-521,645`
- 证据：契约测试断言「hrtf_profile 中全部 `code: '…'` 集合 == `_hrtfProfileErrorText` 的 case 集合」。脚本按测试同一正则复现：codes 44 个、cases 40 个，差集 = `fileAngleRange`、`fileNonFinite`、`fileSampleRateInvalid`、`fileTooLarge`（cases∖codes 为空）。这 4 个 code 由 `76382b8d`（AHR1 读取上限/有限值校验）在契约测试 `983bba1b` 之后新增，未补 case、arb 三语也无对应 hrtfErr* 词条。switch 的 default 返回 `e.message`（中文原文）；且恢复路径 `state_effects.dart:645` 直接 `hrtfErrRestoreFailed('$e')`，把中文 message 嵌进 en/ja 界面。
- 影响：该契约测试只要真跑就红——说明它自 `76382b8d` 后未被门禁实际执行过（或红被忽略），「M-17 已修」的完备性声称不成立；en/ja 用户恢复坏档时看到中文错误细节。
- 建议：补 4 条三语词条 + case（或把 fromBytes 的 code 明确登记为「仅恢复路径、走 hrtfErrRestoreFailed 内层映射」并让契约测试按此口径扫描）；恢复路径改走 `_hrtfProfileErrorText`。同时确认 Dart 门禁为何没抓到这条红。

### RV22-APP-46【中】桌面 golden 基线未随本区间大改 UI 再生，CI 默认 skip 掩盖
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`test/desktop_golden_baseline_test.dart:181-196`、`test/goldens/desktop_1200x900/*.png`（最后提交 `9ddaf35e`，2026-12-18）
- 证据：区间内无任何 golden/PNG 变更，但入镜五页（home/effects/liveprog/plugins/chain）在桌面宽度下均有实质改动（comp_card +331/−、chain_scifi_flow_panel 307 行、dyneq_card、widgets 频谱柱宽、shell/顶栏等）。CI 上 `onCi` 使整组 markTestSkipped，只有开发机本地跑才比对。
- 影响：本地门禁跑到这组大概率红（或被跳过未跑）；「全绿」结论不含像素基线，桌面布局回归无有效守卫。
- 建议：开发机 `--update-goldens` 再生并逐张目检后提交；或在报告中明示 golden 未验。长期按文件头计划验证 CI 强制比对后翻默认。

### RV22-APP-47【低】comp.timeconstant 旧预设兼容被删且迁移测试一并删除，存量旧预设静默变行为
**【2026-12-29 复核已完成】** 按 owner 2026-12-24/25 裁定闭合（见 `residual-recheck-2026-12-24.md`）。
- 文件：`test/comp_and_ddc_chain_test.dart`（删 legacy 迁移用例）、`assets/presets/**`（13 份出厂 + defaults 删 timeconstant）、提交 `5de925d7`「删除 P1c 旧 JSON 兼容（comp.timeconstant 已无用户）」
- 证据：出厂预设 attack/release 成对值保留原 timeconstant 数值（0.12–0.30），出厂侧无损。但用户自有旧预设若只有 `comp.timeconstant`（P1c 拆分前保存且此后未重存），现在整键被忽略，attack/release 回落默认 0.02/0.14，与原 0.35 之类相差明显且无提示。「已无用户」是断言而非证据。
- 影响：小概率存量预设音色悄悄变化。属已裁定的退役动作，风险低，但应在发行说明中提一句。
- 建议：发行说明注明；或保留只读迁移一行（timeconstant→attack/release）成本极低。

### RV22-APP-48【低】compressor_ui_contract 的「effective ratio」用例名实不符，断言被弱化为常量检查
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`test/compressor_ui_contract_test.dart:35-46`
- 证据：原 5 条 `compEffectiveRatio` 数值断言（含正权重扩展、无限强压缩边界）随函数与 comp_band_editor 一并删除（孤儿化属实，lib 无调用方），替换断言仅 `kCompDefaultGains.every((g) => g < 0)`，用例名仍叫 "effective ratio follows global ratio × band weight"。而 comp_card 摘要仍按 compGains 平均权重折算（`comp_card.dart:25-27`），该折算逻辑现在无数值断言守卫。
- 影响：权重→斜率语义回归无人报警；用例名误导覆盖面盘点。
- 建议：改名或删除该用例；若摘要折算保留，给 comp_card 的权重摘要补一条数值断言。

### RV22-APP-49【低】factory 生成器「不读产物」门禁的源码扫描可绕过
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`test/factory_assets_repro_test.dart:19-28`
- 证据：只禁 `File('assets/`（单引号字面量）与 `_readExisting` 名字。`File("assets/…")`、`Directory('assets/…')`、路径拼接/变量均可绕过，届时逐字节比对重新变成自引用恒真而门禁不报。当前生成器本身确实只读源码声明（zz_gen 已删 _readExistingParams/Metadata，13 份预设参数显式声明），逐字节比对当前有效。
- 建议：扫描放宽到 `assets/presets` 字面量出现在读 API 上下文，或直接断言生成器源码不含 `readAsStringSync` 的非 _writeIfChanged 用途。

### RV22-APP-50【低】l10n 一致性测试两处口径缺口
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`test/l10n_arb_consistency_test.dart:44-55,117-142`
- 证据：① `_expectedParams` 优先取 @meta.placeholders，从不断言 @meta 与值内占位符一致——模板 zh 的 @meta 写错时 gen 形参跟着错、测试仍绿（当前实测 0 不一致，属防回归缺口）。② 简单字面量比对跳过含占位符/引号/$ 的消息，本区间新增的 hrtfErr*/lpApo* 带参文案全在跳过面内，gen 文案漂移靠 `tools/gates/l10n_freshness.py`（已接 run_dart_tests）兜底；单独跑 flutter test 时无此守卫。
- 建议：补一条「@meta.placeholders == 值内占位符（zh 模板）」断言，成本一行循环。

### RV22-APP-51【低】死 l10n 键存量 124 条，comp 频段编辑相关键随编辑器删除成孤儿
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 证据：脚本扫 lib（除 gen）无 `.key` 引用的键 124 条；其中 compBandLabel/compBandWeightIgnored/compRatioEffective/compBandsTitle/compHintBands/compBandFreq/compBandAmount/compHintBandAmount/bandSub…bandUltra 等与已删 comp_band_editor 同域（部分在基线时已无引用，属存量）。三语翻译与 gen 体积持续为死键付费，也稀释「键集一致」的信号。
- 建议：随下一次 l10n 清理批量删除并重生 gen；删除前以脚本引用面为准（注意动态拼接键名需人工确认）。

### RV22-APP-52【低】新增唯一 skip：符号链接安全用例在建不了链接的机器上整例跳过
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`test/hrtf_profile_test.dart:538-551`
- 证据：区间内 test 新增 skip 仅此一处 `markTestSkipped`（Windows 未开开发者模式/非管理员建符号链接失败时）。跳过的是「包内链接指向包外必须拒绝」的安全用例，且 tryLink 在子用例 2/3/4 失败也会 markTestSkipped 后 return——用例可能已跑过一半仍被标 skip，报告口径失真。
- 影响：Windows 门禁机若无链接权限，路径逃逸防护在该平台零覆盖且不显眼。
- 建议：至少在 CI/开发机确认该用例真跑（开开发者模式）；或把 skip 改为仅首个 tryLink 决定、后续失败判红。

### RV22-APP-53【低】runner：环境变量为空串时退回真实实例，与注释声称的不变量不符
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`windows/runner/main.cpp:45-66`
- 证据：`GetEnvironmentVariableW` 对未设置与空串都返回 0，`is_ui_test_instance = ui_test_len > 0`。自动化若把 `AURADSP_UI_TEST_INSTANCE` 设为空串（而非删除），进程按真实实例启动、会去激活开发者的真实窗口——正是注释说「不得退回真实实例名」要防的情形。长度/字符集两道闸本身实现正确（≥缓冲区拒绝、非法字符拒绝、CreateMutexW 空句柄显式失败且先读 GetLastError、失败不弹框仅限测试实例），runner_single_instance_test 的源码钉位与实现一致。
- 影响：仅自动化误配时触发，概率低。
- 建议：用 `GetEnvironmentVariableW(..., nullptr, 0)` 配合 `ERROR_ENVVAR_NOT_FOUND` 区分未设置与空串，空串按无效标记拒绝。

### RV22-APP-54【低/ nit】widgets 延迟徽标残留单子 Row 包装
**【2026-12-29 复核已完成】** 已修/已闭合（见 `residual-recheck-2026-12-24.md` 与 `low-app-result.md`）。
- 文件：`lib/ui/widgets.dart:958-965`：`Row(children: [Text(...)])` 单子无布局作用，疑为删图标后的残留。无功能影响，清理即可。

## 预设核对结论（无发现项部分）

- defaults.json + 13 份出厂预设全部含 `deesser.threshold: -26.0`，与 ParamSpec 默认（param_schema.dart:1003-1008）、引擎 fixture（param_defaults_contract.g.dart:247，范围 −48..−6）一致；本区间唯一新增 ParamSpec 即 deesser.threshold，无遗漏参数。
- 全部预设 deesser.enable=false、amount=0.5（All Effects Off 为 0.0），阈值在启用前不生效；-26 dBFS 作为通用默认合理，但 Pop Vocal Clarity / Vocal Glue 也未做人声向调校（启用后与默认无异），属产品取舍非缺陷。
- comp.timeconstant 已从全部预设删除，attack/release 成对保留原值；preset_defaults_contract / p2_multiband_contract 同步更新并新增「不得携带 timeconstant」断言。

## 测试真实性结论（无发现项部分）

- 79 个 test 文件：expect 新增 922 / 删除 146，test/testWidgets 声明新增 258 / 删除 30。删除集中于 comp_band_editor_test 整删（−73 expect，lib 文件同步删除）、5.1.2 相关用例（spatial_stage_ui/spatial_output/spatial_stage_layout，功能已移除且 channel_layout_retired_test 新增 5 条归一断言补位）、timeconstant 用例（见 D-03）。
- 容差放宽仅一处且有据：master_status_console 限幅延迟 1.5 精确值改 `closeTo(1.4792, 0.01)`，注释给出引擎公式 la_len=71 帧。新增 closeTo 多为 1e-9/1e-6 量级（comp_transfer_curve、dyneq_curve 的 0.01–0.06 为曲线采样容差，合理）。
- 无新增 `skip:` 参数、无 golden 文件变更（见 D-02）、无 expect(true) 式凑绿；源码文本断言（runner、hrtf 契约、e1_onmessage、app1_mc_wav_bridge 等）均钉接线形状并注明原生/isolate 不可驱动的理由，抽查的业务新测试均为真实行为断言（回滚逐字节比对、缓存失效、路径清洗落盘、延迟记账数值、spec 范围恢复不钳）。
- param fixture 哨兵（行数+三源哈希）随 deesser.threshold 与 timeconstant 退役同步再生，kKnownRangeDivergences 清零登记（dyneq 两条对齐引擎表，dyneq_spec_range_test 有正向恢复断言）。

## 零散文件结论

- SystemFxBridge.kt：release 回退去掉 compTimeconstant 读取、固定 0.14s，与 App 面退役一致。
- platform_profile.uiIsAndroid、chrome PageScaffold.pageId（7 个调用点均传稳定 id，plugins 两处同 id 为互斥分支）、resource_library fallback 归类与默认保存名固定字面量、widgets 延迟徽标自动探测有界重试（attempts≤3、waits≤30、measured 失效重置）——判读无误，仅 RV22-APP-54 一处残留。
