# APP3 分区逐项复查（2026-12-12）

- 对象：`APP3.md` 41 条；仓库 `~/workspace/AuraDSP`（feature/linux）。
- 方法：对抗式复查——逐条打开所引源码与调用方，找守卫/复检/编译条件/既有测试等反证；反证只能减轻不能中和者仍判确认并下调定级。
- 定级口径：高=运行时崩/UAF/数据错/安全可利用/音频链错误/发行物损坏或必崩；中=特定条件触发的运行时错误、提权/安全面、门禁假绿、明显维护陷阱；低=卫生/文案/死代码/工具小瑕疵。
- 总体结论：**41 条全部确认，0 误报，0 存疑**；但原 5 条「高」全部下调为中（理由见表），无一条达到新口径的「高」。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| APP3-01 | 确认 | 中（原高↓） | 否 | M | 需新建 | 裸名在 Windows 由 LoadLibrary 先搜 exe 目录、Linux 靠 RPATH，反证了「必找不到/必被劫持」；但 `engine\`、仓库相对候选仍按 CWD 解析且开发路径进正式包，安装件缺失时可加载 CWD 种植库，属安全面收紧而非必崩。 |
| APP3-02 | 确认 | 中（原高↓） | 否 | M | 需新建 | 插值无转义属实，路径含撇号即提权失败；但现调用方 props 为固定值、target 为端点标识，注入需受控输入，未达现时可利用。 |
| APP3-03 | 确认 | 中（原高↓） | 否 | S | 需新建 | 无 `-PassThru` 属实，VAIO 退出码 2–8 与重启语义确实丢失；但调用方有 vaiodetect/注册表复检兜底，不会假报成功，故非高。 |
| APP3-04 | 确认 | 中（原高↓） | 否 | S | 需新建 | 固定临时路径、无 nonce 属实；启动前有删除、事后有状态复查，陈旧/伪造结果主要污染诊断与 toolOk，假成功被复查拦住。 |
| APP3-05 | 确认 | 中（原高↓） | 否 | S | 现有可钉（installed_layout_tools_test） | CWD 祖先搜索无仓库校验属实且含提权脚本；但仅在随包 driver 件缺失时触发、且需攻击者预置同相对路径文件，前置条件重。 |
| APP3-06 | 确认 | 低（原中↓） | 是 | M | 现有可钉（aura_choice_dialog_test） | showDialog 恒模态与文档承诺不符属实；生产调用全为阻塞式，非阻塞仅测试使用，现无用户影响，属契约陷阱。 |
| APP3-07 | 确认 | 低（原中↓） | 否 | S | 现有可钉 | 空 actions 无校验、内容不可滚动属实；无空 actions 调用方，长文案溢出为特定布局条件。 |
| APP3-08 | 确认 | 中 | 否 | S | 需新建 | applyLocale 不调 _refreshTrayMenu 属实，Linux 换语言托盘标签停在旧语言；init 前吞 locale 一半被 main 先 await window.init 再 runApp 中和，但刷新缺失独立成立。 |
| APP3-09 | 确认 | 低（原中↓） | 否 | M | 需新建 | bind/init/dispose 非幂等属实；生产单次装配，触发面限于测试注入与失败重试，属维护陷阱。 |
| APP3-10 | 确认 | 低（原中↓） | 否 | S | 现有可钉（autostart_ports_test） | APPIMAGE 不校验、APPDIR 误判属实；AppImage 运行时恒设 APPIMAGE/APPDIR，触发需环境被污染或剥离。 |
| APP3-11 | 确认 | 中 | 否 | M | 现有可钉（autostart_ports_test） | enabled 只看文件存在/Run 值非空属实，GNOME 关自启写 Hidden=true 是真实场景，勾选与真值可长期不一致；Windows 删 legacy 不查返回值、写失败仍删旧值亦属实。 |
| APP3-12 | 确认 | 低（原中↓） | 是 | M | 无 | port 直引实现属实；无运行时影响，纯分层/维护问题，是否搬工厂属架构取舍。 |
| APP3-13 | 确认 | 低（原中↓） | 否 | M | 需新建 | 强转与未知伪装空值属实；通道对端为同仓 Kotlin、类型受控，漂移才触发，属防御性卫生。 |
| APP3-14 | 确认 | 中 | 否 | M | 现有可钉（android_root_param_route_test） | _enhanced 本地镜像无串行化属实，启停失败/并发时参数可走错通道使音效不生效，属特定条件音频链错误。 |
| APP3-15 | 确认 | 低（原中↓） | 否 | S | 现有可钉（android_capture_test） | handler 抢占与状态不完整属实；生产单实例、原生 state 推送兜底，触发面限于重建 adapters。 |
| APP3-16 | 确认 | 低（原中↓） | 否 | M | 需新建 | 失败语义压成 null 属实；SAF 大小上限有 Kotlin 侧 MAX_BYTES 先挡，缺字段绕过需协议漂移。 |
| APP3-17 | 确认 | 低（原中↓） | 否 | S | 需新建 | 轮询可重叠、dispose 后 restart 隐患属实；代际丢弃旧返回、emit 有 isClosed 守卫，实际影响限于请求堆积与歌词停更。 |
| APP3-18 | 确认 | 中 | 否 | M | 现有可钉（mpris 相关测试） | Metadata 增量恒重置位置锚属实，同曲目封面更新即歌词位置归零；_addPlayer 有 _started 复核中和了 stop 后重插一半，但 owner 消失竞态与 PlaybackRate 缺失仍在。 |
| APP3-19 | 确认 | 中 | 否 | M | 需新建 | stop/start 竞态泄漏 PowerShell 子进程属实（_starting 被 stop 清除、exit 回调无代际），残留进程每秒轮询；EndTime 当 duration 亦属实。 |
| APP3-20 | 确认 | 低（原中↓） | 否 | S | 现有可钉（plugin_dirs 相关测试） | 空环境变量大半被 add() 空守卫中和，仅 LOCALAPPDATA/APPDATA 为空串时拼根相对候选；注册表多路径未拆分、LV2/AU 目录与能力声明不一致属实但仅漏扫/误导。 |
| APP3-21 | 确认 | 低（原中↓） | 否 | M | 需新建 | runSync 无超时、裸 reg.exe、解析不核值名属实；调用点为低频探测，实际为偶发卡顿与误读风险。 |
| APP3-22 | 确认 | 低（原中↓） | 否 | S | 需新建 | 无 scheme 白名单属实；现调用方为固定关于页 URL 与用户所选路径，现时风险低，属端口契约收紧。 |
| APP3-23 | 确认 | 中 | 否 | S | 需新建 | 存储 init 失败前置 _initialized=true 属实，一次通道失败整会话落错误目录；前台服务/测试源状态缓存同型。 |
| APP3-24 | 确认 | 中 | 否 | M | 现有可钉（system_monitor_test/lifecycle） | Linux tick 异常穿透、noteExternalSnapshot collapsed 不置 _wasDown 漏报重启属实；Windows 侧有代际/busy 守卫中和一半，但 noteExternalScan 可被在飞旧扫描覆盖、单次失败即报重启仍在。 |
| APP3-25 | 确认 | 中 | 否 | M | 需新建 | Future.timeout 不杀子进程属实，挂死工具残留占设备/文件；_apoResultFromStdout 的 `as bool?` 在 try 外，协议漂移可抛 TypeError。 |
| APP3-26 | 确认 | 中 | 否 | S | 需新建 | await 后先碰 controller 再查 mounted 属实，原生选择器期间关框可崩；空 allowedExtensions 无现调用方，但 dispose 竞态独立成立。 |
| APP3-27 | 确认 | 低（原中↓） | 否 | M | 需新建 | 初始溢出未知、首滚余量可串页属实；计数有 didChangeDependencies/dispose 回落，冻结整页的泄漏场景弱。 |
| APP3-28 | 确认 | 低（原中↓） | 否 | S | 需新建 | 每帧新建 CurvedAnimation 不 dispose、bare 页眉不渲染 trailing 均属实；前者累积有界、后者无现调用方传 trailing。 |
| APP3-29 | 确认 | 低（原中↓） | 否 | M | 现有可钉（ambient 相关测试） | 换数据源不换 painter、paint 推进包络属实；生产数据源恒定、影响限于氛围层视觉，NaN 可由 stale decay 自愈。 |
| APP3-30 | 确认 | 低（原中↓） | 否 | M | 需新建 | 折叠区仍可聚焦、AnimatedCrossFade 恒构建、自定义控件无语义/键盘均属实；属无障碍与构建成本，非运行时错误。 |
| APP3-31 | 确认 | 中 | 是 | S | 需新建 | value 无效时静默显示首项且不回调属实，设备消失时界面选中与引擎实际设备分叉；自动选首项还是显未选属产品语义。 |
| APP3-32 | 确认 | 低（原中↓） | 否 | S | 需新建 | 脚本实证 zh/en 各 1280 键、ja 1279 键，唯一缺 visualizerPresetLoadFailed 且 gen 回退中文；纯文案问题。 |
| APP3-33 | 确认 | 低 | 否 | S | 现有可钉（platform_profile_test/xdg_paths_test） | APPDATA 空串拼 `\AuraDSP`、pathKey 不规范化分隔符/尾随符属实，异常环境才触发。 |
| APP3-34 | 确认 | 低 | 否 | S | 需新建 | canEdit 只看 DISPLAY 非空属实，能力声明粗糙，无音频链直接错误。 |
| APP3-35 | 确认 | 低 | 否 | S | 现有可钉（dialog_layout_test） | 横向 safe area 未扣、异常尺寸无防御属实，特定屏型才显现。 |
| APP3-36 | 确认 | 低 | 否 | S | 需新建 | '↻ 测定中' 与零延迟 tooltip 硬编码中文、showRefresh 从未参与构建，均实证属实。 |
| APP3-37 | 确认 | 低 | 否 | S | 需新建 | NaN 不设防、PeakHolder 返回内部列表、衰减按帧属实，异常数据才显现。 |
| APP3-38 | 确认 | 低 | 否 | S | 需新建 | 未知 edition 默认 Potato 八总线属实，探测失败时误导路由展示。 |
| APP3-39 | 确认 | 低 | 否 | S | 需新建 | PulseDot 不看 TickerMode、AuraChip busy 不内部禁点、Grain 2200 rect 均属实，属性能卫生。 |
| APP3-40 | 确认 | 低 | 否 | S | 需新建 | 未见三语键集合对齐门禁（仅 param token 子集断言），APP3-32 即其漏检实证；@ 元数据不对称本身无害。 |
| APP3-41 | 确认 | 低 | 否 | M | 需新建 | 所列接缝（托盘 locale、提权转义/退出码/结果文件、DLL 锚定、路径框竞态）确无对应回归测试；选择框测试只验点背景关闭。 |

## 汇总

- 结论分布：确认 41 / 误报 0 / 存疑 0。
- 新定级分布：高 0 / 中 15 / 低 26（原登记高 5 / 中 27 / 低 9；5 条高全降中，12 条中降低）。
- 需裁定：是 3（APP3-06 选择框语义、APP3-12 port 分层、APP3-31 下拉未选语义）；否 38。
- 工作量分布：S 23 / M 18 / L 0。
- 测试接缝：现有可钉 13 / 需新建 27 / 无 1（APP3-12）。

## 确认 + 无需裁定 + 高

（无）

## 确认 + 无需裁定 + 中（14 条）

- APP3-01 原生库候选以裸名和 CWD 相对路径直接交给系统加载器
- APP3-02 提权 PowerShell 命令靠字符串插值拼接，路径/目标含引号即可破坏或注入命令
- APP3-03 提权子进程退出码未回传，VAIO 与非随包 ASIO 会把脚本失败读成成功
- APP3-04 APO/ASIO 提权结果文件是固定可预测的临时路径，存在竞态、陈旧结果与伪造成功
- APP3-05 `findRepoFile` 从 CWD 祖先目录寻找可执行文件/脚本，安装件缺失时可执行外来文件
- APP3-08 托盘语言切换只改 label 不刷新 Linux 菜单，且 init 前的 locale 会被去重吞掉
- APP3-11 自启 `enabled` 与 notifier 不是系统真值，失败时还会假报成功
- APP3-14 Root `_enhanced` 是无串行化的本地镜像，启停失败或并发时参数会走错通道
- APP3-18 Linux MPRIS 启停/恢复存在竞态，元数据更新还会误重置播放位置
- APP3-19 Windows SMTC 启停竞态可泄漏 PowerShell 子进程，时间线字段口径也不完整
- APP3-23 Android 存储/前台服务/测试源把失败缓存成确定状态
- APP3-24 系统监听器对探针/回调异常与外部基线竞态不设防
- APP3-25 Windows 工具进程超时不杀子进程，裸命令与结果解析仍有假成功面
- APP3-26 路径选择框在原生选择器返回时可能操作已 dispose 的 controller

（中而需裁定者：APP3-31 AuraDropdown 静默显示首项冒充当前值。）

---

## 2026-12-28 订正

- **APP3-06 行「生产调用全为阻塞式，非阻塞仅测试使用」已过时**：当前 HEAD 有 4 处生产调用 `blocking: false`（`plugins_list.dart:120`、`settings_audio_tab.dart:767`、`plugin_scan_dirs_section.dart:270`、`settings_page.dart:66`）。`AuraChoiceDialog` 的两种模式都是模态，`blocking` 只决定屏障／返回键能否关闭；行为已由 `aura_choice_dialog_test` 钉住（见待处理列表 §3.3 NEW-15）。
