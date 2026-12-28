# APP3 分区审查登记（2026-12-12）

- 仓库：`~/workspace/AuraDSP`，分支 `feature/linux`，HEAD `f40a7451`。
- 分区：`app/auradsp_app/lib/platform/`、`app/auradsp_app/lib/ui/` 全部手写 Dart 文件，以及 `app/auradsp_app/lib/l10n/*.arb` 三语一致性。
- 方法：逐文件通读；ARB 用脚本比对键集合、占位符、空值与值类型；对关键候选问题定向 grep 调用点与测试。未使用 AOCI；未修改仓库文件。
- 近 62 个提交在本分区只改动 `lib/ui/aura_choice_dialog.dart`、三份 ARB 与 `lib/l10n/gen/` 四个生成文件；`lib/platform/` 无改动。接缝重点已放在新选择框、ARB 与既有平台实现的一致性上。
- 路径均为仓库相对路径。严重度口径：高＝会崩/数据错/安全/音频链错误/契约破坏；中＝特定条件出错或明显维护陷阱；低＝卫生问题。

## 高

### APP3-01 [高] 原生库候选以裸名和 CWD 相对路径直接交给系统加载器
- 位置：app/auradsp_app/lib/platform/platform_profile.dart:272-370；分区外证据：app/auradsp_app/lib/engine/native_library_loader.dart:20-23、app/auradsp_app/lib/engine/audio_abridge.dart:32-46
- 类别：安全
- 证据：引擎、桥与 projectM 候选首项多为裸文件名，后续还有 `engine\\...`、`build\\...`、`..\\..\\core\\...` 等相对路径；加载器未把它们锚定到 `executableDir`，而是原样 `DynamicLibrary.open(n)`。注释把裸名写成“exe 旁”，但代码没有建立这个事实；带目录的相对路径按进程 CWD 解析，不按 exe 目录解析。
- 影响：从快捷方式、文件管理器、下载目录或其它 CWD 启动时，`engine/` 子目录候选可能找不到；更严重的是，若安装目录缺库而 CWD/搜索路径中存在同名或相对路径下的库，可能加载非安装目录代码，违反“DLL 只放安装目录/用户数据目录、搜索顺序禁止写死路径”的铁律。开发构建候选还会把仓库相对路径带进正式包的加载面。
- 建议：候选在平台层直接生成以 `executableDir`（及明确的用户数据目录）为锚的绝对路径；开发期路径只在显式环境变量或 debug/test 条件启用；加载前校验规范化后的父目录。补 CWD 污染与 exe 子目录命中的测试。
- 需裁定：否

### APP3-02 [高] 提权 PowerShell 命令靠字符串插值拼接，路径/目标含引号即可破坏或注入命令
- 位置：app/auradsp_app/lib/platform/system/windows_system_tools.dart:68-79、110-125、142-150、192-203、223-232、253-262
- 类别：安全
- 证据：`scriptPath`、`exePath`、`target`、`propsMode`、`propsFill`、`mode`、`fill` 被直接插进外层 PowerShell `-Command` 字符串，内层又混用单引号、双引号与 `Start-Process -ArgumentList`。代码没有统一的 PowerShell 单引号转义（`''`）或参数编码；含 `'`、`$()`、反引号、双引号的值会改变命令结构。
- 影响：安装路径含撇号即可让提权安装失败；若端点标识、脚本路径或 props 值来自配置/枚举/外部输入，恶意值可在 UAC 提权后的 PowerShell 中执行额外命令。当前调用方的 props 多为固定值、target 多为端点标识，降低了现时可利用性，但端口契约本身不安全。
- 建议：提权启动改用不经 shell 解析的参数传递方案；必须拼 PowerShell 时，对每个字面量做单一、集中、可测试的转义，并对 mode/fill/props 做白名单校验。补含空格、撇号、美元符、反引号路径的命令构造测试。
- 需裁定：否

### APP3-03 [高] 提权子进程退出码未回传，VAIO 与非随包 ASIO 会把脚本失败读成成功
- 位置：app/auradsp_app/lib/platform/system/windows_system_tools.dart:68-79、141-150；分区外证据：app/auradsp_app/lib/core/state/state_audio_pipeline.dart:1129-1168、1618-1645、1665-1692
- 类别：正确性
- 证据：`Start-Process -Verb RunAs -Wait` 未使用 `-PassThru` 读取子进程 `ExitCode`，`Process.run` 返回的是外层 PowerShell 的退出码。VAIO 调用方却按脚本退出码 2/3/4/5/6/7/8 分因并以 0/8 判 `scriptOk`；非随包 ASIO 也以 `res.exitCode == 0` 作为工具成功兜底。随包 ASIO/APO 有结果文件补救，VAIO 与非随包 ASIO 没有。
- 影响：UAC 已通过但脚本内部失败时，外层仍可能为 0，UI 会进入“脚本成功但复检未生效”分支，真实失败原因与退出码分类全部丢失；VAIO 退出码 8 的“需重启”也无法可靠到达调用方。复检能阻止部分假成功，但不能恢复诊断与重启语义。
- 建议：用 `-PassThru` 捕获提权子进程并显式 `exit $p.ExitCode`，或与 APO/ASIO 随包路径统一走结果文件；同时区分 UAC 取消、外层启动失败与脚本失败。
- 需裁定：否

### APP3-04 [高] APO/ASIO 提权结果文件是固定可预测的临时路径，存在竞态、陈旧结果与伪造成功
- 位置：app/auradsp_app/lib/platform/system/windows_system_tools.dart:108-125、192-203、223-232、253-262、293-324
- 类别：安全
- 证据：结果文件恒为 `%TEMP%\\auradsp_apo_result.json` 或 `%TEMP%\\auradsp_asio_result.json`，无随机后缀、nonce、创建时间或操作标识。启动前 `_deleteQuietly` 删除失败只吞错，随后仍可能读取旧文件；两个并发操作会互相覆盖；同用户其它进程也可预置同名文件或链接。
- 影响：上一次成功结果可能被当成本次提权操作结果，造成 APO/ASIO 假成功；并发附加/卸载时结果串话；本地低权限进程可伪造 `{"ok":true}` 影响高权限操作后的状态裁定。调用方虽有状态复查，但错误信息与 `toolOk` 仍会被污染。
- 建议：每次操作生成不可预测的唯一结果文件，校验文件为本次新建、拒绝链接/重parse point，写入内容带 nonce/操作名并在读取后删除；删除预置文件失败时应中止而不是继续。
- 需裁定：否

### APP3-05 [高] `findRepoFile` 从 CWD 祖先目录寻找可执行文件/脚本，安装件缺失时可执行外来文件
- 位置：app/auradsp_app/lib/platform/system/windows_system_tools.dart:19-36；分区外证据：app/auradsp_app/lib/core/state/state_audio_pipeline.dart:1090-1103、1618-1624、1700-1720、1921-1929、2076-2082
- 类别：安全
- 证据：函数从 `Directory.current` 起向上四级拼接相对候选并返回首个存在文件，不校验该目录确为 AuraDSP 仓库，也不校验文件签名/哈希。调用方在随包 `driver/` 文件缺失时用它寻找 `apo_inspect.exe`、`install_vaio.ps1`、`register_asio.ps1`、`apo_config.exe`，随后直接运行或提权运行。
- 影响：用户在下载目录、解压目录或共享目录中启动便携版且随包驱动件缺失时，预置的同相对路径脚本/exe 可能被当作开发兜底执行，提权路径下后果更重。开发便利不应进入正式运行时的隐式搜索面。
- 建议：正式构建禁用 CWD 仓库兜底；开发兜底改为显式环境变量/配置指向仓库根，并校验仓库标记与目标文件身份。至少不得对提权脚本使用未验证的 CWD 祖先命中。
- 需裁定：否

## 中

### APP3-06 [中] 选择框 `blocking=false` 仍是模态路由，并非注释承诺的“不拦背景”
**【2026-12-28 契约部分已修：aura_choice_dialog.dart 头注释／用法示例／函数文档改成与实现一致（两种模式都是模态，blocking 只决定屏障与返回键能否关闭）；aura_choice_dialog_test 新增阻塞／非阻塞两例（背景不可交互、屏障与返回键同口径、onBlockedPop 回调）。是否要做真非模态仍待裁定（待处理列表 §1.4）】**
- 位置：app/auradsp_app/lib/ui/aura_choice_dialog.dart:8-13、26-27、50-66；app/auradsp_app/test/aura_choice_dialog_test.dart:79-98
- 类别：契约一致性
- 证据：文件头称非阻塞时“不拦背景、用户可先去看别处、稍后回来点按钮”，实现却始终 `showDialog`；`barrierDismissible:!blocking` 只允许点背景关闭，模态遮罩仍吞掉背景点击与滚动。现有测试只验证点背景关闭，没有验证背景控件可操作。当前生产调用点均为阻塞式，非阻塞只有测试使用。
- 影响：一旦业务按文档使用 `blocking=false` 期望边看背景边决策，实际仍被模态挡住；若用户点背景，Future 以 null 结束而不是保留选择框稍后处理，语义与文档相反。
- 建议：二选一并统一文档、实现与测试：要么改名为“可点背景取消的模态框”，要么用 Overlay/非模态层实现真非阻塞并处理焦点、层级与重复弹出。
- 需裁定：是

### APP3-07 [中] 选择框允许空 actions 或超长内容，阻塞模式可形成无出口弹框
- 位置：app/auradsp_app/lib/ui/aura_choice_dialog.dart:50-66、67-123
- 类别：正确性
- 证据：`actions` 不校验非空；`blocking=true` 时 `barrierDismissible=false` 且 `PopScope(canPop:false)`。若调用方传空列表，弹框没有任何可点出口。标题/消息/actions 也没有滚动或换行上限，`AuraDialogConstraints(maxHeight:320)` 只限高，不保证长消息与多按钮在小屏/大字号下可达。
- 影响：配置或状态驱动的 actions 为空时用户只能杀进程；长本地化文案或多选项时按钮可能被裁剪或溢出。
- 建议：构造期断言/校验 actions 非空，内容区可滚动，actions 使用可换行布局，并补小屏、大字号、长文案与空 actions 测试。
- 需裁定：否

### APP3-08 [中] 托盘语言切换只改 label 不刷新 Linux 菜单，且 init 前的 locale 会被去重吞掉
- 位置：app/auradsp_app/lib/platform/tray/tray_service.dart:60-84、126-176、242-253；分区外证据：app/auradsp_app/lib/main.dart:325
- 类别：契约一致性
- 证据：自启勾选写入后调用 `_refreshTrayMenu()` 逼 Linux dbusmenu 宿主重读，但 `applyLocale` 只写三个 `MenuItem.label` 后返回，未做同样刷新。另若 `applyLocale` 在 `init()` 前调用，`_curLocale` 已更新而菜单项为 null；之后 init 创建英文默认标签，同语言再次 `applyLocale` 会因去重直接返回。
- 影响：Linux 托盘菜单可能继续显示旧语言，违反已实证的 nativeapi 0.5.10 菜单刷新铁律；启动顺序变化时菜单可永久停在英文标签。
- 建议：label 写入后调用 `_refreshTrayMenu()`；只有菜单项存在且写入成功后才更新 `_curLocale`，或 init 完成时重放最近一次 locale。补 init 前 applyLocale 与语言切换刷新测试。
- 需裁定：否

### APP3-09 [中] 托盘/自启绑定与 init/dispose 非幂等，重复装配会泄漏监听并保留旧端口
- 位置：app/auradsp_app/lib/platform/adapters.dart:107-134；app/auradsp_app/lib/platform/tray/tray_service.dart:67-70、89-193、222-261、267-338
- 类别：并发与RT
- 证据：`bindAutoStart` 只赋值，不摘旧 `enabledListenable` 监听、不给新端口补监听、不同步当前勾选。`overrideForTest` 只替换 adapters，不重绑单例 `TrayService`，恢复默认装配前也可能继续持有假端口。`init()` 不查 `_ready`/进行中状态，重复调用会新建图标、菜单、窗口监听与自启监听；部分失败时已安装 prevent-close/窗口监听或已创建图标也无回滚。`dispose()` 不摘窗口/自启监听、不清 `_menu` 与 `_curLocale`。可见性也在 hide/show 真正成功前先写入，失败后状态与真实窗口不一致。
- 影响：测试注入、热重启式重装配、init 部分失败后重试或 dispose 后 re-init 时，可能出现双图标、旧自启端口驱动菜单、重复点击回调、菜单语言不更新，或高频泵因可见性误报继续/停止。
- 建议：把绑定、init、dispose 做成显式状态机：保存并摘除监听，重复 init 合并/拒绝，失败回滚已创建对象，dispose 清空全部引用与 locale；可见性以窗口操作结果或原生事件为准。
- 需裁定：否

### APP3-10 [中] Linux 自启启动路径未校验 APPIMAGE 真实性，且 APPDIR 判断可误判
- 位置：app/auradsp_app/lib/platform/autostart/autostart_linux.dart:44-67、101-136
- 类别：正确性
- 证据：`APPIMAGE` 只要非空就原样返回，不校验绝对路径、存在性与可执行性。反过来，若 `APPDIR` 被剥离但 `resolvedExecutable` 位于 `/tmp/.mount_*`，函数仍返回临时挂载路径。`appDir.startsWith(appDirPrefix)` 与可执行文件是否位于该 AppDir 无关，环境残留时可误拒绝正常安装。成功回落时返回未 trim 的 `resolvedExecutable`，与前面的 trim 判断不一致。
- 影响：过期/相对/被污染的 `APPIMAGE` 会写出开机失效条目；无 `APPDIR` 的 AppImage 场景会把临时路径写进 `.desktop`，直接违反“拿不到真实路径宁可拒绝写入”的铁律。
- 建议：只接受绝对、存在且可执行的 APPIMAGE；只要 resolvedExecutable 位于 `.mount_*` 临时挂载形态就拒绝回落；APPDIR 只在可执行文件确位于其内时参与判定。补环境组合单测。
- 需裁定：否

### APP3-11 [中] 自启 `enabled` 与 notifier 不是系统真值，失败时还会假报成功
- 位置：app/auradsp_app/lib/platform/autostart/autostart_linux.dart:69-141；app/auradsp_app/lib/platform/autostart/autostart_windows.dart:14-70
- 类别：错误处理
- 证据：Linux 只以 `.desktop` 文件存在判定 enabled，不看 `Hidden`、`X-GNOME-Autostart-enabled`、Exec 是否仍有效；写入非原子，`ok` 只查文件存在。Windows 只要求 Run 值非空，不校验目标仍为 AuraDSP；关闭时忽略两次 `deleteValue` 返回值仍置 false 并返回 true；开启写失败时仍删除 legacy 值，可能把原有自启关掉。两边 notifier 都不感知外部修改。
- 影响：设置页与托盘勾选可与真实开机行为不一致；删除失败被报成功；Windows 写新值失败却删旧值会造成用户原本的自启丢失。
- 建议：enabled 解析并校验条目内容与目标；所有写/删以返回值和复读为准，失败不更新 notifier；Windows 先写新值成功再删 legacy，关闭时任一删除失败都如实返回。外部变化至少在读取 enabled 时同步 notifier。
- 需裁定：否

### APP3-12 [中] `port/` 契约层直接 import 具体实现，平台隔离被工厂例外穿透
- 位置：app/auradsp_app/lib/platform/port/audio_devices.dart:11、18-25；app/auradsp_app/lib/platform/port/linux_audio.dart:8-13；app/auradsp_app/lib/platform/port/system_monitor.dart:7-8、119-151；app/auradsp_app/lib/platform/port/windows_system.dart:8-14
- 类别：契约一致性
- 证据：四个 port 文件直接依赖 `system/` 实现，其中 Linux 音频设备与虚拟 sink 清理还传递引入 engine FFI/Pulse 代码。只想依赖契约的 core/业务代码因此也会传递引入具体平台实现，削弱 F11/F12 分层与测试替身边界。
- 影响：平台实现变更会扩大编译与门禁影响面；测试替身需要绕开已绑定的工厂；后续新增平台时容易把条件分支继续塞进契约层。当前未发现由此直接造成的运行时错误。
- 建议：将工厂/默认实现移到 adapters 或独立 composition 文件，port 只保留接口与纯数据；若门禁明确允许例外，应在文件头登记例外范围与禁止新增的边界。
- 需裁定：是

### APP3-13 [中] Android 通道实现对原生返回做强转且把“未知”伪装成空/未连接
- 位置：app/auradsp_app/lib/platform/android/root_effect_port_impl.dart:20-32、84-123、190-214；app/auradsp_app/lib/platform/android/shizuku_port_impl.dart:65-94；app/auradsp_app/lib/platform/capture/android_audio_capture.dart:28-42、71-130；app/auradsp_app/lib/platform/media/media_session_android.dart:61-94；app/auradsp_app/lib/platform/service/foreground_service_android.dart:20-56；app/auradsp_app/lib/platform/storage/app_storage_android.dart:33-49；app/auradsp_app/lib/platform/systemfx/android_system_fx.dart:11-65；app/auradsp_app/lib/platform/test_source/android_test_source.dart:19-80
- 类别：错误处理
- 证据：多处只捕获 `PlatformException`/`MissingPluginException`，却对 `error`、`sessionId`、`packageName`、`duration` 等做 `as String?`/`as int?`/`as num?` 强转，原生协议漂移时 `TypeError` 穿透。多个 `supported` 恒为 true，不反映通道/版本可用性。Root status、Shizuku sessions、SystemFx attached、Foreground running、Capture status 在查询失败时返回 idle/空/false/旧缓存，调用方无法区分“确实没有”和“不知道”。
- 影响：Kotlin/Dart 协议演进或通道缺失时可能崩溃，或让 UI/状态机误判未 attach、无会话、服务未运行，进而重复启动、错误 detach 或显示错误状态。
- 建议：通道边界统一做类型守卫与数值范围校验；supported 至少反映平台与通道可用性；失败语义改为可区分的 unknown/error，而不是复用空值。补协议漂移的假通道测试。
- 需裁定：否

### APP3-14 [中] Root `_enhanced` 是无串行化的本地镜像，启停失败或并发时参数会走错通道
- 位置：app/auradsp_app/lib/platform/android/root_effect_port_impl.dart:17-20、40-90、130-185
- 类别：并发与RT
- 证据：`startWatcher` 失败把 `_enhanced=false`，即使此前守护仍在运行；`stopWatcher` 在原生确认前先置 false；`detach` 不重置 `_enhanced`。`setParam/getParam` 只看本地布尔选 `watch*` 或经典通道，start/stop/set/get 并发时没有队列或代际保护。`getParam` 只拒绝 `capacity <= 0`，无上限。
- 影响：参数可能发到已停止或未启动的通道，UI 显示的增强状态与守护真值不一致；超大 capacity 可把异常分配压力传给原生层。当前 UI 是否完全串行化这些调用未在分区内得到证明。
- 建议：以原生状态查询/回执为真值，启停与参数操作串行化并带代际；失败时保留或复核旧状态；detach 同步清理增强态；capacity 设合理上限。
- 需裁定：否

### APP3-15 [中] Android 音频捕获构造器抢占全局 handler 且状态事件不完整
- 位置：app/auradsp_app/lib/platform/capture/android_audio_capture.dart:17-42、44-131
- 类别：并发与RT
- 证据：构造器直接 `setMethodCallHandler`，多个实例互相覆盖；无 dispose，广播 controller 永不关闭。`start/stop` 不主动向 `changes` 发状态，`_exclusive` 按入参 `muteMedia` 推断而非原生真值；stop 原生失败仍把本地状态置 false 且不发事件；status 查询失败返回旧缓存。并发 start/stop 无串行化。
- 影响：测试注入或重建 adapters 后旧实例可能收不到回调、新实例收到旧状态；UI 可能显示已停止而原生仍在捕获，或显示独占而实际未独占。
- 建议：handler 注册与实例生命周期绑定，提供 dispose 并关闭 controller；start/stop 串行化，状态以原生回执/事件为准并在每次变化时发事件。
- 需裁定：否

### APP3-16 [中] 文件选择端口失败语义不一致，SAF 大小/路径校验可被缺失字段绕过
- 位置：app/auradsp_app/lib/platform/dialogs/android_saf_dialog.dart:27-61；app/auradsp_app/lib/platform/dialogs/file_selector_dialog.dart:14-45
- 类别：错误处理
- 证据：SAF 把取消、busy、no_picker、copy_failed 全压成 null；`size` 缺失、为负或不是 int 时不触发 64 MiB 上限，返回 path 也不校验存在、为普通文件或位于私有缓存目录，且 trim 可能改变真实文件名。桌面 file_selector 则不捕获异常，`title` 被当作类型组 label 而非对话框标题，扩展名不做点号/大小写规范化。
- 影响：业务无法区分用户取消与导入失败；原生桥异常时超限文件可能进入后续导入；桌面选择器异常可直接冒泡到 UI。路径 trim 对首尾空格文件名不友好。
- 建议：端口返回可区分的取消/失败结果或至少保留错误码；SAF 校验 size 必填且在范围内、path 存在且位于预期缓存根；统一扩展名规范化与异常收敛。
- 需裁定：否

### APP3-17 [中] Android 媒体轮询可重叠堆积，dispose 后仍可能被权限入口唤醒
- 位置：app/auradsp_app/lib/platform/media/media_session_android.dart:27-124
- 类别：并发与RT
- 证据：每秒 Timer 无条件启动 `_poll()`，慢通道下多个请求并发；`_pollGen` 只丢弃旧返回，不阻止请求堆积。`stop()` 不递增代际，`dispose()` 后再 `start()` 会使用已关闭 controller 与已 dispose 的 `_permission`。`openPermissionSettings()` 即使已 stop/dispose 也调用 `_poll()`，可能在 dispose 后写 `_permission`。负 duration/position 未钳制。
- 影响：通道卡顿时请求越积越多；页面销毁/重建顺序变化时可能抛已 dispose 异常或永久无曲目更新。
- 建议：单飞轮询并在 stop/dispose 递增代际；dispose 后禁止 restart 或重建 controller/notifier；权限入口只在 running 时补 poll；时长与位置做非负钳制。
- 需裁定：否

### APP3-18 [中] Linux MPRIS 启停/恢复存在竞态，元数据更新还会误重置播放位置
- 位置：app/auradsp_app/lib/platform/media/media_session_linux.dart:51-145、178-299、326-367
- 类别：并发与RT
- 证据：`_init()` 无并发守卫，多个 stream error 可覆盖 `_recovery` 并并发建连/订阅；stop 发生在 init 在飞时，后续枚举仍可 `_refresh()` 并重启 tick。播放器消失与 `_addPlayer` 在飞竞态时，旧状态可在移除后被重新插入。`Metadata` 增量一律把位置锚重置为 0，即使只是同曲目封面/艺术家更新；注释假设同一信号中 Position 后处理，但字典迭代顺序不是协议保证。PlaybackRate 未纳入外推，负 length/position 与超大 uint64 未处理。
- 影响：歌词位置可突然归零或按错误倍速漂移；总线故障恢复后可能双订阅、重复事件或 stop 后仍推送。
- 建议：init/recovery 单飞并带代际，stop 后所有异步续体失效；播放器插入前复核 owner；仅在曲目身份变化时重置位置，并处理 PlaybackRate 与数值边界。
- 需裁定：否

### APP3-19 [中] Windows SMTC 启停竞态可泄漏 PowerShell 子进程，时间线字段口径也不完整
- 位置：app/auradsp_app/lib/platform/media/windows_smtc_provider.dart:14-166、168-224
- 类别：并发与RT
- 证据：`stop()` 在 `Process.start` 在飞时把 `_starting=false`，随后立刻 `start()` 可再拉一个进程；先完成的进程因 `_stopped` 已被第二次 start 清除而继续运行，`_process` 被后者覆盖，前者泄漏。旧进程 `exitCode` 回调还会无条件 `_process=null` 并可能为新进程安排重启。stop 不发 empty、不清 `_lastTrack`。脚本用 `EndTime` 当 duration、未减 `StartTime`，position 也未按 StartTime 归一。
- 影响：快速开关歌词/可视化页可残留每秒轮询的 PowerShell；旧进程退出会误杀新进程的簿记并重复拉起；带起始偏移的媒体时长/位置显示错误。
- 建议：用启动代际标识每个进程，exit 回调只清理自身；stop 期间禁止或合并 start；stop 时发 empty 并清状态；duration/position 按 StartTime/EndTime 计算并钳制。
- 需裁定：否

### APP3-20 [中] Windows 插件目录发现对空环境变量与注册表多路径值处理不完整
- 位置：app/auradsp_app/lib/platform/plugins/plugin_dirs_windows.dart:17-88；app/auradsp_app/lib/platform/plugins/plugin_dirs_desktop.dart:11-55
- 类别：平台条件
- 证据：`CommonProgramFiles`/`ProgramFiles` 等为空字符串时 `??` 不触发系统盘兜底；`LOCALAPPDATA`/`APPDATA` 为空时拼出 `\Programs\...`、`\VST3` 这类根相对候选。注册表 `VSTPluginsPath` 直接作为单个候选，未拆分常见的分号多路径，未展开 `REG_EXPAND_SZ` 环境变量，也未处理 `REG_MULTI_SZ` 的空字符分隔。桌面发现还包含 LV2/AU 目录，但平台能力声明并不支持这些格式。
- 影响：部分机器的真实 VST 目录漏扫，或把根目录下无关目录当插件目录；LV2/AU 条目会让用户以为可扫描，实际引擎不加载。
- 建议：环境变量先 trim 并把空值视为缺失；注册表值按类型拆分与展开；发现目录与 `supportedPluginFormats` 对齐，或明确标注仅预留。
- 需裁定：否

### APP3-21 [中] Windows 注册表端口同步阻塞 UI、无超时且解析/写入校验不足
- 位置：app/auradsp_app/lib/platform/registry/registry_windows.dart:14-129
- 类别：性能
- 证据：所有操作用 `Process.runSync('reg.exe', ...)`，无超时，裸程序名依赖系统搜索；递归 query 可输出大量文本并在 UI isolate 同步解析。字符串解析用正则抓首个 `REG_SZ` 类片段，值名前导/内嵌同名字样、首尾空格、MULTI_SZ 都可能误读；`readDword` 不核对值名。`writeDword` 不校验 uint32 范围，key/value 以 `/` 开头时可能被 reg.exe 当选项。
- 影响：注册表探测或自启切换可卡住界面；异常注册表内容可导致路径误读；裸 `reg.exe` 与选项注入扩大本地执行面。
- 建议：改异步并设超时，使用 System32 下的绝对 `reg.exe` 路径；解析时按值名精确匹配并区分类型；写入前校验 DWORD 范围与参数形态。
- 需裁定：否

### APP3-22 [中] Shell 打开端口不限制 URL scheme/路径形态，可启动任意协议或被选项注入
- 位置：app/auradsp_app/lib/platform/shell/shell_open_desktop.dart:11-60
- 类别：安全
- 证据：`openUrl` 把任意字符串交给 `explorer.exe`/`open`/`xdg-open`，无 http/https 白名单；`openPath` 也不校验存在性，路径以 `-` 开头时可能被 `open`/`xdg-open` 当选项。Windows 只要 explorer 进程拉起就返回 true，不代表目标成功打开；三平台均无超时。
- 影响：若 URL/路径来自配置、插件元数据或外部导入内容，可触发自定义协议、文件关联程序或意外选项；UI 还可能把失败报成成功。当前分区外调用主要是固定关于页 URL 与用户选择路径，现时风险低于端口契约风险。
- 建议：`openUrl` 只允许 http/https（其它 scheme 显式白名单），`openPath` 校验绝对路径与存在性并用 `--` 或等价方式防选项注入；Windows 成功语义与其它平台对齐或在契约中明示。
- 需裁定：否

### APP3-23 [中] Android 存储/前台服务/测试源把失败缓存成确定状态
- 位置：app/auradsp_app/lib/platform/storage/app_storage_android.dart:18-49；app/auradsp_app/lib/platform/service/foreground_service_android.dart:17-56；app/auradsp_app/lib/platform/test_source/android_test_source.dart:19-80
- 类别：错误处理
- 证据：存储 `init()` 在 await 前就置 `_initialized=true`，失败或空 filesDir 后永不重试；并发 init 的第二个调用会在路径就绪前返回。`filesDir` 不校验绝对路径。前台服务 start 失败不把旧 `_running` 置 false，stop 失败却在 finally 置 false，running 查询失败返回旧值。测试源 `_invoke` 只要返回 Map 无 error 就视为成功，不看 `ok=false`；freq/shape 不校验 NaN/Infinity/枚举，setPaused/seek/stop 吞掉错误结果。
- 影响：启动期一次通道失败可让配置/资源目录整会话落到错误兜底；保活与测试源状态显示与原生真值不一致。
- 建议：init 只在成功后标记完成并合并并发 Future；状态端口以原生回执为准，失败保留 unknown 或复查；测试源校验参数并尊重 `ok` 字段。
- 需裁定：否

### APP3-24 [中] 系统监听器对探针/回调异常与外部基线竞态不设防
- 位置：app/auradsp_app/lib/platform/system/linux_system_monitor.dart:46-119；app/auradsp_app/lib/platform/system/windows_system_monitor.dart:65-260
- 类别：错误处理
- 证据：Linux `tick()` 中 onTick/probe/onEvent 任一抛错都会穿透 Timer 且 `_prev` 不更新，下一轮重复上报；`noteExternalSnapshot` 收到 collapsed 快照时不置 `_wasDown`，恢复时可能漏报服务重启。Windows `signatureOf/classify` 对 JSON 字段强转，异常穿透 tick；`noteExternalScan` 在 tick 在飞时写入的基线会被旧扫描覆盖；`_prevScan` 与 APO id 集合保存调用方引用，外部修改会污染基线。一次扫描失败后恢复即报 audioServiceRestarted，失败计数跨 stop/start 保留。
- 影响：设备变化事件重复、漏报或误报服务重启，进而触发不必要的重扫/回退；监听器异常可能成为未处理异步错误。
- 建议：tick 全程收敛异常并保证基线推进策略明确；外部基线与在飞 tick 用代际协调；保存不可变副本；服务重启判定要求连续失败阈值并在 stop 时重置。
- 需裁定：否

### APP3-25 [中] Windows 工具进程超时不杀子进程，裸命令与结果解析仍有假成功面
- 位置：app/auradsp_app/lib/platform/system/windows_system_tools.dart:53-59、79-92、124-160、162-180、202-214、231-271、274-289、307-357
- 类别：错误处理
- 证据：`inspectAudioDevices` 与 `apoStatus` 用 `Future.timeout`，超时只让 Future 失败，不终止已启动的 exe；`apoStatus` 的 timeout 参数不校验负数/NaN/超过进程级 10 秒。`powershell`、`icacls` 使用裸名依赖搜索路径。`grantDirReadToLocalService` 同步阻塞且不校验目录。stdout 结果中 `ok` 若不是 bool，`parsed['ok'] as bool?` 在 `_apoResultFromStdout` 外层无捕获，可直接抛 TypeError。
- 影响：挂死工具在 UI 已报错后仍残留并占用设备/文件；命令搜索面与注册表端口同类；工具协议漂移可把可恢复失败变成崩溃。
- 建议：用可控 Process 对象实现超时 kill；系统命令使用绝对路径；参数与 JSON 字段做类型守卫；同步 icacls 改异步或明确只在非 UI isolate 调用。
- 需裁定：否

### APP3-26 [中] 路径选择框在原生选择器返回时可能操作已 dispose 的 controller
- 位置：app/auradsp_app/lib/ui/path_picker_dialog.dart:76-116、118-163、204-353
- 类别：正确性
- 证据：`_openNativePicker` await 后先 `_controller.text = picked`，再检查 `mounted`；用户在原生选择器打开期间关闭对话框时 controller 已 dispose，赋值会抛错。browse 异常未捕获，重复点击可并发打开多个选择器。`allowedExtensions` 为空列表时第 162 行 `.first` 直接崩溃；`_messageFor` 对 allowedExtensions 强解包。内容 Column 与 actions Row 无滚动/换行，长 prompt、长本地化按钮或键盘弹起时可溢出。confirmLabel 只在目录模式传给原生选择器，文件模式被忽略。
- 影响：关闭对话框与选择器返回竞态可崩溃；空扩展名配置是确定性崩溃；窄屏/大字号下确认按钮可能不可达。
- 建议：await 后先查 mounted 再碰 controller，browse 单飞并收敛异常；扩展名空列表按 null 处理；内容可滚动、actions 可换行；统一 confirmLabel 语义。
- 需裁定：否

### APP3-27 [中] ScrollTrap 初始溢出状态未知，首个滚轮仍可能串页且可冻结整页触摸滚动
- 位置：app/auradsp_app/lib/ui/wheel_scroll.dart:29-133；app/auradsp_app/lib/ui/chrome.dart:141-206
- 类别：正确性
- 证据：`_hasOverflow` 只在收到 ScrollNotification 后更新，指针首次悬停在已溢出列表上、尚未滚动时计数为 0，PageScaffold 不冻结，首个滚轮余量仍可串页。通知不校验 axis，横向/嵌套滚动也可改状态。计数在 scope 替换/dispose 顺序异常时可为负或残留；一旦残留，整页被 `NeverScrollableScrollPhysics` 冻结，连触摸拖动与键盘滚动也被挡，而需求只针对滚轮。
- 影响：滚轮门控在最关键的第一次滚动上不稳定；计数泄漏会让整页看起来卡死。
- 建议：列表挂载/布局后主动探测 ScrollPosition 溢出状态，只响应纵向通知；计数改用可校验的集合或在 scope 层钳制并提供自愈；冻结范围尽量只针对滚轮信号。
- 需裁定：否

### APP3-28 [中] PageScaffold 每帧重建未 dispose 的 CurvedAnimation，bare 页眉还吞掉 trailing
- 位置：app/auradsp_app/lib/ui/chrome.dart:67-130、132-225、227-312
- 类别：内存安全
- 证据：`_reveal` 每次 build 都新建 `CurvedAnimation(parent:_c)`，从不 dispose；CurvedAnimation 会向 parent 注册监听，页面多次重建后旧动画对象累积到 controller dispose 为止。`PageScaffold` 在 eyebrow 为 null 时走 bare 页眉，bare 分支完全不渲染 `trailing`；当前生产 bare 页面未传 trailing，所以尚未咬人，但契约已埋坑。
- 影响：长驻页面重建越多，入场动画监听与对象越多；未来给 bare 页面加 trailing 动作会静默不显示。
- 建议：缓存每项动画并在 dispose 时释放，或用不创建监听对象的 Interval 变换；bare 页眉渲染 trailing，或在构造期断言 bare 与 trailing 不可同用。
- 需裁定：否

### APP3-29 [中] AmbientSpectrum 换数据源不换 painter，paint 还会推进包络状态
- 位置：app/auradsp_app/lib/ui/chrome.dart:331-509、550-606、608-805
- 类别：正确性
- 证据：`didUpdateWidget` 换 spectrum 时只换监听，`_painter.spectrum` 仍是旧 listenable，paint 继续喂旧数据；换 palette 时新 painter 只复制 smooth，不复制 stale 状态。`paint()` 内调用 `_env.feed/decay` 修改状态，resize、主题切换、重绘都会额外推进攻击/释放/衰减，画面依赖重绘次数而不只是时间与数据。NaN 频谱值进入包络后可长期污染 smooth。
- 影响：数据源切换后氛围层显示旧信号；窗口缩放或重绘频繁时包络速度变化；异常频谱值可让氛围层永久异常。
- 建议：数据源变化时重建/更新 painter 并完整迁移包络状态；状态推进移到帧回调，paint 只读快照；feed 时过滤非有限值。
- 需裁定：否

### APP3-30 [中] 折叠/高级区内容仍可聚焦且始终构建，自定义控件缺语义与键盘操作
- 位置：app/auradsp_app/lib/ui/widgets.dart:126-164、595-693、1174-1221；app/auradsp_app/lib/ui/chrome.dart:968-1024、1033-1164、1166-1364
- 类别：契约一致性
- 证据：SectionCard collapsed 只做 heightFactor 0、opacity 0 与 TickerMode，未排除 focus/semantics；AdvancedSection 的 AnimatedCrossFade 始终调用 builder 构建展开内容，收起时仍付出构建成本且内部状态/监听照常存在。AuraSwitch、AuraSegmented、AuraChip、AuraChoiceChip 都用 GestureDetector/InkWell 裸实现，无 Semantics 角色、选中态与键盘激活。AuraSegmented 空 segments 时宽度除以 0，重复 value 时选中态含糊。
- 影响：键盘/读屏用户可能聚焦到不可见控件，或无法操作开关与分段选择；收起的高级区仍可能触发昂贵构建与副作用。
- 建议：折叠时用 ExcludeFocus/ExcludeSemantics 或条件构建；自定义控件补 Semantics、Focus 与键盘处理；分段控件校验非空与 value 唯一。
- 需裁定：否

### APP3-31 [中] AuraDropdown 静默显示首项冒充当前值，状态与 UI 分叉
- 位置：app/auradsp_app/lib/ui/chrome.dart:1427-1564
- 类别：正确性
- 证据：value 为 null 或不在 items 中时，`effectiveValue` 直接取首项显示，但不回调 onChanged；hint 只在 items 为空时显示。重复 value 被静默去重且首项获胜。调用方状态仍是 null/旧值，界面却像已选中首项。
- 影响：设备列表刷新、当前设备消失或尚未选择时，用户看到的选中设备与引擎实际使用设备不一致，可能误以为已切换。
- 建议：无效/null 值显示 hint/占位并保持未选语义；若产品要求自动选首项，应通过显式回调或状态层完成，而不是控件私自冒充。
- 需裁定：是

### APP3-32 [中] 日文 ARB 缺少 `visualizerPresetLoadFailed`，生成代码回退中文
- 位置：app/auradsp_app/lib/l10n/app_zh.arb:984；app/auradsp_app/lib/l10n/app_en.arb:799；app/auradsp_app/lib/l10n/app_ja.arb（缺失）；app/auradsp_app/lib/l10n/gen/app_localizations_ja.dart:2062；分区外使用点：app/auradsp_app/lib/features/visualizer/views/visualizer_viewport.dart:793
- 类别：契约一致性
- 证据：脚本比对显示 zh/en 各 1280 个文案键，ja 1279 个，唯一差异就是该键；占位符三语 0 处不一致，无空值/非字符串值。ja 生成文件因此直接返回中文文案。
- 影响：日文界面在 MilkDrop 预设加载失败时显示中文，违反新增 l10n 键须三语同步并再生 gen 的铁律。
- 建议：补 ja 文案并按 l10n.yaml 再生 gen 四件；给 CI/测试加三语键集合对齐断言，避免再次漏键。
- 需裁定：否

## 低

### APP3-33 [低] 平台目录环境变量与 pathKey 规范化不完整
- 位置：app/auradsp_app/lib/platform/platform_profile.dart:101-119、183-257
- 类别：平台条件
- 证据：Windows `APPDATA` 为空字符串时拼成 `\AuraDSP`，缺失时回落相对目录 `AuraDSP`；Linux `HOME` 为相对路径时未按 XDG 口径拒绝；Android 未注入 storage override 时会落到 HOME/.config 或临时目录，依赖启动注入顺序。`pathKey` 在 Windows 只转小写，不统一 `/` 与 `\`、尾随分隔符和 `.`/`..`，分区外却用于插件目录去重、会话路径与脚本库根目录比较。
- 影响：异常环境下配置可能写到根目录/相对目录；同一路径的不同写法可能被判为两个条目，或根目录包含判断漏判。
- 建议：环境路径统一校验绝对性与非空，缺失时走明确兜底；pathKey 做分隔符、尾随符与点段规范化，并补 Windows 路径等价测试。
- 需裁定：否

### APP3-34 [低] Linux 插件宿主能力只看 DISPLAY，Wayland/XWayland 判定过粗
- 位置：app/auradsp_app/lib/platform/plugins/plugin_host_linux.dart:12-23；app/auradsp_app/lib/platform/plugins/plugin_host_windows.dart:7-13；app/auradsp_app/lib/platform/plugins/plugin_dirs_mobile.dart:4-9
- 类别：平台条件
- 证据：Linux `canEdit` 只以 `DISPLAY` 非空判定，不校验 X 连接可用、XWayland 是否真实存在，也不考虑 Wayland 原生编辑器路径；DISPLAY 为空白字符串也算有显示。Windows 能力恒定声明，不反映宿主进程文件是否存在。
- 影响：能力位可能报可编辑但打开编辑器失败，或在纯 Wayland 下过早禁用。当前更像能力声明粗糙，未发现音频链直接错误。
- 建议：能力判定与引擎实际编辑器启动条件对齐，至少 trim DISPLAY 并在失败时回写能力状态；Windows 可结合宿主文件存在性。
- 需裁定：否

### APP3-35 [低] 对话框约束未计入横向 safe area 与异常尺寸
- 位置：app/auradsp_app/lib/ui/aura_dialog.dart:15-65
- 类别：正确性
- 证据：可用宽只减 inset，不减 MediaQuery padding 的左右 safe area；可用高只减 padding 上下与 viewInsets.bottom，不处理 viewInsets.top。maxWidth/maxHeight 为负或 NaN 时直接进入 BoxConstraints，debug 下断言、release 下布局异常。compact 只看宽度，横屏矮窗口仍用桌面纵向 inset。
- 影响：刘海/挖孔横屏、折叠屏与大键盘场景下弹框可能贴边或内容被裁；异常参数没有防御。
- 建议：宽高同时扣除 safe area 与 viewInsets，参数做非负/有限校验，compact 判定同时考虑高度。
- 需裁定：否

### APP3-36 [低] 延迟徽标有硬编码中文、未实现 showRefresh 且数值边界不统一
- 位置：app/auradsp_app/lib/ui/widgets.dart:356-496、558-593、715-853
- 类别：契约一致性
- 证据：ComponentLatencyBadge 的 probing 文案与 zero tooltip 硬编码中文，英文/日文界面会漏中文；`showRefresh` 字段从未参与构建，刷新入口只靠整块点击且无可见 affordance。MasterStatusConsole/LatencyBadge/ComponentLatencyBadge 对负数、NaN、Infinity 的处理不一致，`latencyMs > 0` 还会把未测量与真实零延迟混在一起的部分靠 mode 兜底。
- 影响：本地化不完整，刷新入口可发现性差，异常延迟值可能显示 NaN 或错误颜色。
- 建议：文案进 ARB 三语；要么实现 showRefresh 图标，要么删除字段；延迟值在入口统一钳制并区分 unmeasured/zero。
- 需裁定：否

### APP3-37 [低] 频谱/电平 painter 对 listenable 更换与非有限值不设防
- 位置：app/auradsp_app/lib/ui/widgets.dart:855-962、964-1107、1153-1172
- 类别：正确性
- 证据：LevelMeter 对 db 做 clamp 前不处理 NaN；MeterPainter 直接用 value 算宽。SpectrumView 的 shouldRepaint 不比较 spectrum/peaks listenable 身份，父级换数据源但颜色不变时不会立即重绘到新值。PeakHolder 返回内部可变 `_peaks` 列表，调用方改动会污染状态；衰减按帧而非时间，帧率变化时峰值回落速度变化；NaN 峰值难以自愈。
- 影响：异常电平/频谱数据可造成空白或错误绘制；数据源切换后短暂显示旧频谱；峰值动画随刷新率漂移。
- 建议：入口过滤非有限值，shouldRepaint 比较 listenable 身份，PeakHolder 返回副本或只读视图并按 elapsed time 衰减。
- 需裁定：否

### APP3-38 [低] `vbBusNames` 对未知 edition 默认返回 Potato 八总线
- 位置：app/auradsp_app/lib/ui/widgets.dart:1364-1380
- 类别：正确性
- 证据：edition 1 返回 Standard、2 返回 Banana，其余所有值（包括 0、负数、未来新版或探测失败哨兵）都落入 default 的 Potato 八总线，而不是空表或未知状态。
- 影响：VB 版本探测失败时 UI 会展示并不存在的总线，误导路由配置。
- 建议：未知 edition 返回空表或显式 unknown，由调用方展示未探测状态；新增 edition 时用穷举 switch 逼编译期处理。
- 需裁定：否

### APP3-39 [低] PulseDot/AuraChip/Grain 的动画与绘制成本未完全受可见性约束
- 位置：app/auradsp_app/lib/ui/chrome.dart:819-966、1166-1364
- 类别：性能
- 证据：PulseDot 只看窗口可见，不看 TickerMode，IndexedStack 离屏页仍可 repeat；inactive 初始值停在 0 而不是 didUpdate 的 0.35，状态表现不一致。AuraChip pulse 用 setState 整块重建而不是 AnimatedBuilder 局部重绘，busy 时仍可点击（只靠调用方传 null）。GrainOverlay 每次 repaint 画 2200 个 1px rect，resize 时整屏重画。
- 影响：离屏页与多 chip 场景有不必要的帧调度/绘制；busy chip 若调用方漏禁点可重复触发异步切换。
- 建议：动画同时受 TickerMode 与窗口可见约束；chip busy 时内部禁点；grain 改为缓存 Picture/Shader 或降低点数并只在尺寸变化时重建。
- 需裁定：否

### APP3-40 [低] ARB 元数据不对称本身无害，但缺自动三语对齐门禁（存疑）
- 位置：app/auradsp_app/lib/l10n/app_zh.arb；app/auradsp_app/lib/l10n/app_en.arb；app/auradsp_app/lib/l10n/app_ja.arb；app/auradsp_app/l10n.yaml
- 类别：测试缺口
- 证据：zh 有 94 条 `@` 元数据，en/ja 各 67 条；因 zh 是模板 ARB，这 27 条差异本身不是缺键。真正的文案键差异只有 APP3-32。分区内未见能证明 CI 已做三语键集合/占位符对齐的证据；若已有分区外门禁，本条可关闭。
- 影响：没有自动门禁时，新增键漏译只能靠人工审查发现，gen 回退会把中文静默带进其它语言。
- 建议：把本次脚本口径固化为测试：文案键集合相等、占位符集合相等、无空值；`@` 元数据只要求模板完整。
- 需裁定：否

### APP3-41 [低] 关键平台接缝缺回归测试覆盖
- 位置：app/auradsp_app/lib/platform/tray/tray_service.dart:80-84、242-253；app/auradsp_app/lib/platform/system/windows_system_tools.dart:62-272、293-324；app/auradsp_app/lib/platform/platform_profile.dart:272-370；app/auradsp_app/lib/ui/aura_choice_dialog.dart:50-66；app/auradsp_app/lib/ui/path_picker_dialog.dart:97-163
- 类别：测试缺口
- 证据：现有选择框测试只覆盖点背景关闭，未覆盖文档承诺的背景可操作；托盘 locale 刷新、提权命令转义/退出码/结果文件唯一性、DLL 候选锚定、路径选择器 dispose 竞态与空扩展名，在分区通读与定向 grep 中未见对应回归测试。
- 影响：这些问题多为接缝与竞态，靠人工真机验收容易漏检，修复后也容易回退。
- 建议：修复 APP3-01 至 APP3-08、APP3-26 时同步补纯函数/假端口/widget 测试，优先覆盖命令构造、候选路径、locale 重放与对话框竞态。
- 需裁定：否

## 覆盖清单

- Dart 手写文件：56 个，8585 行，全部通读。
  - `lib/platform/`：50 个文件。
    - 根目录：`adapters.dart`（184）、`platform_profile.dart`（370）。
    - `android/`：`root_effect_port_impl.dart`（214）、`shizuku_port_impl.dart`（94）。
    - `autostart/`：`autostart_linux.dart`（142）、`autostart_windows.dart`（71）。
    - `capture/`：`android_audio_capture.dart`（131）。
    - `dialogs/`：`android_saf_dialog.dart`（72）、`file_selector_dialog.dart`（46）。
    - `media/`：`media_session_android.dart`（124）、`media_session_linux.dart`（367）、`media_session_windows.dart`（14）、`windows_smtc_provider.dart`（225）。
    - `plugins/`：`plugin_dirs_desktop.dart`（56）、`plugin_dirs_mobile.dart`（9）、`plugin_dirs_windows.dart`（88）、`plugin_host_linux.dart`（23）、`plugin_host_windows.dart`（13）。
    - `port/`：`app_storage.dart`（19）、`audio_capture.dart`（106）、`audio_devices.dart`（33）、`autostart.dart`（20）、`engine_session.dart`（73）、`file_dialog.dart`（20）、`foreground_service.dart`（39）、`linux_audio.dart`（13）、`media_session.dart`（42）、`plugin_dirs.dart`（8）、`plugin_host.dart`（77）、`registry.dart`（34）、`root_effect.dart`（170）、`shell_open.dart`（10）、`shizuku.dart`（86）、`system_fx.dart`（59）、`system_monitor.dart`（151）、`test_source.dart`（49）、`window.dart`（44）、`windows_system.dart`（115）。
    - `registry/`：`registry_windows.dart`（129）。
    - `service/`：`foreground_service_android.dart`（57）。
    - `shell/`：`shell_open_desktop.dart`（60）。
    - `storage/`：`app_storage_android.dart`（50）。
    - `system/`：`linux_audio_devices.dart`（9）、`linux_system_monitor.dart`（119）、`linux_virtual_sink_cleanup.dart`（20）、`windows_system_monitor.dart`（260）、`windows_system_tools.dart`（358）。
    - `systemfx/`：`android_system_fx.dart`（66）。
    - `test_source/`：`android_test_source.dart`（81）。
    - `tray/`：`tray_service.dart`（338）。
  - `lib/ui/`：6 个文件：`aura_choice_dialog.dart`（129）、`aura_dialog.dart`（65）、`chrome.dart`（1565）、`path_picker_dialog.dart`（355）、`wheel_scroll.dart`（133）、`widgets.dart`（1380）。
- ARB：3 个文件，脚本比对完成。
  - `app_zh.arb`：2003 行，1374 条，其中 `@` 元数据 94 条，文案键 1280 个。
  - `app_en.arb`：1815 行，1347 条，其中 `@` 元数据 67 条，文案键 1280 个。
  - `app_ja.arb`：1814 行，1346 条，其中 `@` 元数据 67 条，文案键 1279 个。
  - 结果：ja 唯一缺 `visualizerPresetLoadFailed`；共同键占位符不一致 0 处；空字符串值 0 处；非字符串文案值 0 处。
- 跳过：`lib/l10n/gen/` 4 个生成文件（`app_localizations.dart` 7818 行、`app_localizations_en.dart` 4315 行、`app_localizations_ja.dart` 4146 行、`app_localizations_zh.dart` 4095 行），按任务要求不逐文件通读；仅定向核查 ja 缺键在生成文件中的中文回退。
- 分区外文件只为核查调用点/证据定向读取，未纳入覆盖计数，也未登记其自身问题；相关位置已在对应条目中标注“分区外证据”。
- 问题计数：高 5 条（APP3-01 至 APP3-05），中 27 条（APP3-06 至 APP3-32），低 9 条（APP3-33 至 APP3-41），共 41 条。
