# INS-45～INS-66 对抗复查

- 仓库：`~/workspace/AuraDSP`，feature/linux，复查时 HEAD `1df27390`（INS.md 登记为 `f40a7451`，引用行号仍逐一对上现行源码）。
- 方法：逐条假设误报，打开引用位置与调用方/守卫/测试找反证；反证不成立=确认，证据不足=存疑，成立=误报。只读，未改仓库。
- 计数（22 条）：**确认 21 / 存疑 1 / 误报 0**；新定级 **高 3 / 中 15 / 低 4**（原高 4/中 14/低 4；INS-48 高→中、INS-54 中→低）。

|ID|结论|新定级|需裁定|工作量|测试接缝|一句理由（含关键源码证据/反证）|
|---|---|---|---|---|---|---|
|INS-45|确认|高|否|S|需新建|bootstrapper.cpp:1129-1138 对 manifest 只 CopyFileW 无摘要（对照 resume_options:1155-1181 有 SHA256 复算），app.dart:370-386 读入不校验 installDir 与 uninstall.exe 所在目录关系，install_engine uninstall 全程以 manifest.installDir 为根执行 driver 脚本/枚举删文件（keepData=false 时清单外全删），同用户改清单即可借一次 UAC 删任意目录/提权执行预置脚本；修复为纯缺陷（installDir 本应恒等于卸载器目录），无需裁定。|
|INS-46|确认|高|否|M|需新建|_cleanupApo（install_engine.dart:1043-1064）、卸载 ASIO/VAIO（1299-1344）直接执行/加载 installDir 内现有 apo_config.exe/install_vaio.ps1/auraasio_driver.dll，全程不与 manifest.files 的 sha256 比对，覆盖升级在解压前即调用（520-522）；每用户安装目录同用户可写，替换任一文件即提权执行，现有警告降级口径可沿用验真失败跳过。|
|INS-47|确认|高|否|S|需新建|备份循环 install_engine.dart:542-571 对旧清单 f.path 裸 p.join 读/写，未过同文件已有的 _withinDir 守卫（1023-1026，删除/回滚路径都过了）；f.path 含 `..\` 或绝对路径时提权向导可读安装目录外文件并写到受保护 session 外，篡改旧清单即可触发。|
|INS-48|确认|中|是|M|需新建|CreateProtectedSession（bootstrapper.cpp:651-668）确为 CreateDirectoryW(nullptr) 后再 SetNamedSecurityInfoW，%TEMP% 下窗口真实存在且 junction 抢占会让 ApplyProtectedDacl 改目标 owner/DACL 后才失败关闭；但随机名 128 位、窗口毫秒级且需同用户进程紧轮询枚举抢占，实际可利用性低，故由高降中；父目录选址（回 ProgramData vs 创建即带 DACL）属架构取舍需裁定。|
|INS-49|确认|中|是|S|需新建|CMakeLists.txt:16-27 OFF 时无任何 WARNING，bootstrapper.cpp:262-265 VerifyTrustedPublisher 直接 return true，packkit installer_build.py:43 非 verify 即传 OFF；提权 resume 只剩调用方自带摘要、对被替换 Setup 本体无发布者锚，属签名默认/发行口径取舍需裁定。|
|INS-50|确认|中|否|S|需新建|powershell.exe 三处 workingDirectory=installDir\driver（install_engine.dart:655-663、897-906、1330-1339）且裸名走 CreateProcess 搜索序，driver 目录预置 powershell.exe（解压不清理未知文件）即被提权向导优先执行；sc/taskkill/reg/notepad/control 同为裸名（1125、1244、win32.dart:565/573/599、app.dart:341/796），与同文件 SystemRoot 绝对路径口径（win32.dart:392-393、439-441）不一致。|
|INS-51|确认|中|是|M|需新建|bootstrapper.cpp:1204-1216 resume 等待后不读 GetExitCodeProcess 恒 return 0、非 resume 立即 return 0；向导 silent 成功/失败都 _closeWindow 退出码 0（app.dart:685、767），引擎前置抛错走 _showError（152-161）silent 下挂错误页无人值守，QuietUninstallString（install_engine.dart:440）无从区分成败/降级，退出码表属行为契约需裁定。|
|INS-52|确认|中|否|M|需新建|_finishAndClose（app.dart:784-799）提权向导 Process.start(detached) 直接启动 auradsp_app.exe 与 control，子进程继承管理员令牌，_launchApp 默认 true（app.dart:92）使主应用以管理员身份写配置/扫插件、污染用户数据属主；notepad（341）同理。|
|INS-53|确认|中|否|S|需新建|nativeProcessPaths（win32.dart:503-509）EnumProcesses 缓冲固定 4096、count=min 截断无扩容重试，进程数超限时守卫进程落截断区则 guardedPids 静默返回空、覆盖安装撞占用或卸载删不掉且无提示；注入枚举测试只覆盖 ownedProcessPids 过滤，未覆盖超限。|
|INS-54|确认|低|否|S|现有可钉|_isAllowedInheritanceFlags（win32.dart:99-112）确放行 ID 与空标志、C++ 侧拒绝 INHERITED_ACE（bootstrapper.cpp:415-423），但实际目录恒由 bootstrapper 以 OICI 创建、且 session 目录本身 BA/SY-only 时子项 DACL 不构成可达面，owner 解析异常形态也只会 fail-closed，故为双实现漂移卫生问题由中降低；hasProtectedDirectorySecurity 为公开函数可直接构造属性单测。|
|INS-55|确认|中|否|M|现有可钉|_preflightPayload（payload.dart:287-300）逐条目 entry.readBytes() 整份入内存算 SHA 且大小检查在读后，extractPayload（327-330）再 decodeStream 一遍，与同文件流式摘要治理口径（382-386）矛盾；大 DLL/资源条目造成内存峰值与双倍解码，extractPayload 已有单测接缝。|
|INS-56|确认|中|否|S|需新建|apo_config（install_engine.dart:1054-1064）、sc.exe（1125-1137）、VAIO 卸载脚本（1330-1344）均 Process.run().timeout 只放弃等待不杀进程，超时孤儿与后续步骤竞态（sc stop 迟到完成甚至可把已 start 的 Audiosrv 再停掉）；安装侧已有 runProcessWithTimeout 杀进程树（227-270）未对齐到这三处。|
|INS-57|确认|中|否|S|现有可钉|parseRegQuery 丢类型、reg query 的 REG_DWORD 输出为 0x 十六进制（测试夹具 wizard_logic_test.dart:445 亦为 0x1），restoreTypedValues（install_engine.dart:413-423）int.tryParse 十进制得 null 回退字符串，registryWriteValues 以 REG_SZ 写回，覆盖升级回滚后 EstimatedSize/NoModify/NoRepair 及 REG_EXPAND_SZ 类型被静默改错。|
|INS-58|确认|中|否|S|需新建|autostartWritten/registryWritten 在 registryWriteValues 返回值被忽略时恒置 true（install_engine.dart:742-747、805-822），全新安装无写前快照，写失败后回滚 deleteRunValue/整键删除会删掉用户此前手动设置的 Run\AuraDSP 等原有值；rollbackPlan 纯函数已有测试但标记置位在引擎内联、无接缝。|
|INS-59|确认|中|否|S|现有可钉|buildCleanupScript（cleanup_policy.dart:22-27）对 leftover 一律 Remove-Item -Force 无 -Recurse，目录型 leftover（install_engine.dart:1486-1489 数据根整删失败入列）在隐藏 PowerShell（spawnHiddenCleanup 无 -NonInteractive，win32.dart:390-406）触发确认提示无限挂起；app.dart:810 条件使提权且 session 为空时 leftover 被静默丢弃。|
|INS-60|确认|中|否|M|需新建|validateProtectedSession（args.dart:71-74）elevated 标志缺失即直接返回、不认令牌，setupExe 也不校验位于 protectedSession 内，右键以管理员运行提取出的向导可绕过 bootstrapper 发布者验签被任意 --setup-exe/摘要驱动（摘要与 wizard_manifest 仅自洽）；main.dart:15 校验抛错未捕获、无用户可见说明。虽需用户主动提权未知 exe 不构成跨界，但属提权入口安全面收紧。|
|INS-61|存疑|中|否|S|需新建|安装目录枚举只处理 File（install_engine.dart:1440-1442）、_pruneEmptyDirs 只删 Directory（1541-1561），链接实体不清理一节源码确凿；但数据根 junction 被 Directory.delete(recursive:true)（1482-1490）跟随删除目标内容一节取决于 Dart/Windows 对 reparse 的 delete/list 语义，本机 Linux 无法实测、仓内无 Windows 集成测试证据，缺真机 junction 复现后才能定确认与定级。|
|INS-62|确认|中|否|M|现有可钉|extractPayload 只做词法归一+isWithin（payload.dart:354-368），target.parent.create 与写文件均跟随已有 junction/symlink，安装目录预置 driver\ 等子目录 junction 指向系统目录时提权解压即写到目录外覆盖同名文件；备份/恢复写（install_engine.dart:555-558、1188-1197）同理，extractPayload 已有路径穿越单测可扩展链接用例。|
|INS-63|确认|低|否|S|需新建|isElevated（win32.dart:25-46）OpenProcessToken 成功后从不 CloseHandle，且在 build 路径被调用（app.dart:1244）句柄持续累积；registryWriteValues（316-372）非 String/int 值静默跳过且 ok 保持 true、int 超 32 位被 Uint32 截断、forEach 抛错时 hKey 不关闭。|
|INS-64|确认|低|否|S|现有可钉|kGuardedImages（win32.dart:445-449）全仓零引用、parseProcessPaths（452-465）仅单测引用，文件头注释仍称 tasklist/taskkill（:2）、ownedProcessPids 注释仍称 Win32_Process.ExecutablePath（467-471），而生产守卫实为原生枚举+路径属安装目录即强杀，死代码保留旧心智模型易误导维护。|
|INS-65|确认|低|否|S|无|flutter_window.cpp:64-67 WM_FONTCHANGE 未判 flutter_controller_ 为空（OnDestroy 已置空，42-48）；main.cpp:84 GetMessage 返回 -1 时 while 为真忙循环；单实例互斥体固定名默认 DACL 且无 Global\ 前缀（main.cpp:45），同会话可预创建抢占、多会话可双开向导写同一安装目录。|
|INS-66|确认|低|否|S|现有可钉|bootstrapper.rc FILEVERSION 与 bootstrapper.manifest assemblyIdentity 恒 0.1.0.0、与发行版本无联动；models.dart InstallOptions/InstallManifest.fromJson 多处 as 强转抛 TypeError 而非 FormatException；normalizeInstallDir（update_policy.dart:17-30）对相对路径只补 AuraDSP 尾段不绝对化/不拦截，清单存相对路径后卸载语义随 cwd 漂移；normalizeInstallDir 已有单测组可扩展。|

## 确认的高（3 条）

- **INS-45** 提权卸载 install_manifest.json 无完整性钉定且 installDir 不校验，可指向任意目录删文件/执行。
- **INS-46** 提权向导执行旧安装目录内未验真的 exe/ps1/DLL（APO 分离、卸载驱动、ASIO 反注册）。
- **INS-47** 覆盖升级备份步未做路径守卫，旧清单相对路径可穿越读写。

## 定级/结论变动说明

- INS-48 高→中：TOCTOU 窗口真实，但 128 位随机名+毫秒级窗口+需同用户紧轮询抢占，实际可利用性低，属特定条件安全面收紧。
- INS-54 中→低：实际 ACL 恒由 bootstrapper 正确创建，session 目录本身 BA/SY-only 使子项继承缺失不可达，属双实现漂移。
- INS-61 存疑：链接残留一节确凿，junction 递归删除跟随目标一节缺 Windows/Dart 真机语义证据。
- 需裁定共 3 条：INS-48（session 父目录选址）、INS-49（签名默认/发行口径）、INS-51（退出码表）；其余均为纯缺陷；INS-45/46 虽涉及提权协议，但修复方向（校验 installDir、按清单摘要验真+失败跳过）由现有设计口径直接推出，不需裁定。
