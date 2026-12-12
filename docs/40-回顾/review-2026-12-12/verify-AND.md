# AND 分区逐项复查（48 条）

- 基线：feature/linux HEAD f40a7451；对抗式复查（先假设误报找反证），高/中逐条开源码核对，低逐条核位置与陈述。
- 重定级口径：高=崩/UAF/数据错/安全可利用/音频链错误/发行物损坏；中=特定条件运行时错误、安全收紧、门禁假绿、维护陷阱；低=卫生/文案/死代码/工具小瑕疵。

| ID | 结论 | 新定级 | 需裁定 | 工作量 | 测试接缝 | 一句理由 |
|---|---|---|---|---|---|---|
| AND-01 | 存疑 | 中 | 否 | M | 需新建 | WatchDaemon.java:62-85 accept 后直接 serve、dispatch 无 getPeerCredentials 校验属实，但缺真机证据证明 untrusted_app 能穿过 SELinux 连上 root 域抽象 socket（同域/已 root 进程可达已确定） |
| AND-02 | 存疑 | 高 | 是 | M | 需新建 | AidlEffectBase.cpp:1114 命名参数仅几何 id 被拦截、其余直达 AuradspEngine.cpp:459-467 setNamedParam（含 liveprog.code、convolver.ir.path 类），但缺真机证据证明普通应用能创建该 EQ 型效果并下发 vendor 参数 |
| AND-03 | 确认 | 高 | 否 | S | 现有可钉 | RESET（AidlEffectBase.cpp:678-688）只置 IDLE 不置 mStop，threadLoop:1328 谓词 `mExit \|\| !mStop` 不等待、processOnce:1347 立即 return，STOP:663 有置 mStop 而 RESET 漏置，自旋无守卫中和 |
| AND-04 | 确认 | 中 | 否 | M | 现有可钉 | AuraForegroundService.kt 泵以裸 handle 调 nativeProcess，stopCaptureInternal join(400) 超时仍 releaseDevices 并 publishState(false)，无所有权/引用计数握手；降级因引擎 destroy 仅在 isolate 关停路径（audio_isolate.dart:4279），常态后果为新旧泵并发触碰同一 handle 而非必 UAF |
| AND-05 | 确认 | 中 | 否 | M | 现有可钉 | 泵 finally 无条件 releaseDevices() 读服务字段 recorder/track 而非本代引用，generation 字段未参与释放判定，旧泵在 join 超时后迟到退出即可释放新一轮已赋值的设备 |
| AND-06 | 确认 | 中 | 否 | S | 需新建 | RootEffectBridge.kt rootExec 与 EffectCore.java exec 均 redirectErrorStream 后不查 exitValue，失败输出被解析为空列表，与 sessions() 注释的「null=失败保持 attach」契约相反，WatchDaemon tick 据空表 detach 全部 |
| AND-07 | 确认 | 中 | 否 | S | 现有可钉 | close() AidlEffectBase.cpp:350 无条件 mBypass.store(true)，open 放锁窗口（:302-317）内 mState=INIT 使 close 返回 EX_ILLEGAL_STATE，而 mBypass 清零在 :289 窗口之前，旁通无人清除 |
| AND-08 | 确认 | 中 | 否 | S | 现有可钉 | open():136-139 已打开直接 return ok() 不填三条 MQ 描述符，reopen():1318-1320 有填，两路径契约不一致且无守卫 |
| AND-09 | 确认 | 中 | 否 | S | 现有可钉 | channelCount:113-124 对 none/invalid/voiceMask 一律返回 2 伪造几何，open 只比 inCh==outCh、采样率只取 input（:224），异率不查 |
| AND-10 | 确认 | 中 | 否 | S | 现有可钉 | setParameter(common):728-791 不校验 newRate 区间即 requestRebuildLocked 置旁通，rate=0 时 mPendingRate=0 与无待定哨兵冲突，rebuildLoop 退避到期分支 `mPendingRate == 0` continue 后永不重试 |
| AND-11 | 确认 | 中 | 否 | M | 现有可钉 | 头文件 AidlEffectBase.h:124-141 声明持 mMutex 不调引擎/不 join，实现 :234 锁内 mEngine->open、:325 锁内 join、:442 锁内 close、:463/:766 锁内 invalidateViz 四处违反，当前靠 close 先 join 的脆弱不变量避开死锁 |
| AND-12 | 确认 | 中 | 否 | M | 现有可钉 | effect/CMakeLists.txt:90 -fexceptions 构建下 open 的 make_shared/resize/std::thread（:250-252,266,328）、requestRebuildLocked:478 线程创建、Exports.cpp:59 createEffect 均无 try/catch，异常穿透 binder 边界且 requestRebuildLocked 抛错时旁通已置位无人回滚 |
| AND-13 | 确认 | 中 | 否 | S | 需新建 | AidlEffectBase.cpp:1143-1188 快照后放锁、取 mDataMutex 前不复核 mSessionGeneration（RESET 路径 :677,691 有），close/open 可在窗口内完成并使旧 mode 落到新引擎且改写 mModeIntent |
| AND-14 | 确认 | 低 | 否 | S | 需新建 | AidlEffectBase.cpp:1381-1386,1427-1451,1470-1479 每 100 周期工作线程 ALOGW+RMS 双扫描，AuradspEngine.cpp:161-178 每块峰值扫描且同址处理后读 in 使 pIn=pOut；无编译期开关，但约秒级，主要是日志/RT 卫生 |
| AND-15 | 存疑 | 中 | 是 | M | 无 | Exports.cpp:44 声明 Volume::CTRL 而 AidlEffectBase.cpp:803-809 只存 mVolumeStereo 不路由已证实；缺真机证据：该 ROM 下框架是否因此停止外施音量 |
| AND-16 | 确认 | 低 | 否 | S | 需新建 | AuradspEngine.cpp:290-304 closeLocked 不复位 mPostGain，open:85-125 亦不重设（率/宽/块与 pin 有覆盖，残留仅增益）；仓内无 kPostGainDb 调用方、仅外部 legacy id 6 可置，影响面小 |
| AND-17 | 确认 | 低 | 是 | S | 现有可钉 | AuradspEngine.cpp:243-251 部分重放失败仍 return true，AidlEffectBase.cpp:583-600 清旁通报 processing；但「无提示」被反证：settings_audio_tab.dart:224-228 已按 replayFailed 显示提示，余下是 degraded 语义取舍 |
| AND-18 | 确认 | 中 | 否 | M | 需新建 | RootEffectBridge.kt:264,266,289,310 与 EffectCore.java:172,193,248 缓存无上限、capacity 直达分配、name>255 抛错且 MainActivity.kt:361-366 无 try/catch 使结果悬挂；守护进程 socket 侧 capacity/name 外部可控 |
| AND-19 | 确认 | 低 | 否 | S | 需新建 | EffectCore.java:276-281 synchronized 内 exec pm（4s）堵守护进程 param/getParam；App 侧调用与参数同走 MainActivity.kt:21 单 rootExecutor，锁竞争被队列串行中和，实际仅守护进程侧每 60s 短暂延迟 |
| AND-20 | 确认 | 中 | 是 | M | 需新建 | EffectCore.java:273 传 Process.myUid()=0 只排除 root，WatchDaemon.java:288-292 空名单全放行，AuraDSP 自身与 system 会话被 attach，与 App 侧传 App uid 排除自身口径不一致；空=全部是已定语义，排除范围需裁定 |
| AND-21 | 确认 | 中 | 否 | S | 需新建 | WatchDaemon.java:72-85 每连接无条件起线程，:119-147 readLine 无行长上限、无 soTimeout，param base64 无上限，root 守护进程可被连接/长行耗尽 |
| AND-22 | 确认 | 中 | 否 | M | 需新建 | WatchDaemonClient.kt:108-109 readText 等 EOF 后才 waitFor(6s)，su 挂死超时不可达且堵单 rootExecutor；:45-52 只 ping、ping 回包无版本字段，旧守护进程在位时新 dex 永不部署 |
| AND-23 | 确认 | 中 | 否 | M | 需新建 | MainActivity.kt:692-694 onDestroy 有收尾 pendingCapture；但 pendingShizuku（:524-538）不收尾、listener 不移除、capture stop 不取消待决同意、executor 任务无 try/catch 且 shutdownNow 后结果可悬挂 |
| AND-24 | 确认 | 低 | 否 | S | 需新建 | ShizukuBridge.kt:106-115 readText 等 EOF 使 waitFor(5s) 不可达、stderr 不排空，:126-133 grantSelf 无条件 echo granted；命令集固定、调用方忽略 grant 返回值，影响有限 |
| AND-25 | 确认 | 中 | 否 | S | 需新建 | ResourceBridge.kt:75-82 目录条目绕过 MAX_ENTRIES 计数、:109-114 先 deleteRecursively 正式目录再 renameTo，失败窗口新旧全失（输入为 APK 内置可信 zip、下次启动重试，故不升至高） |
| AND-26 | 确认 | 中 | 否 | S | 需新建 | SystemFxBridge.kt:92-108 更新路径任一 setter 抛错即 catch 中 release 并清空原本可用的效果，:162 log2、:172 coerceIn 对 NaN/非正 cutoff 不清洗 |
| AND-27 | 确认 | 中 | 否 | S | 需新建 | ExclusiveAudio.kt:225,237-241 restore 吞 setStreamVolume 失败却 finally 无条件清 KEY_MUTED、:165-171 忽略 commit() 返回值、:107 active 不核对 output，恢复失败后自愈链断裂 |
| AND-28 | 确认 | 低 | 否 | S | 需新建 | 主张大半被调用方中和——Dart 恒传常量（platform_profile.dart:18,21 48000/256）、WRITE_BLOCKING 写、ALLOW_CAPTURE_BY_NONE 防自抓；仅剩服务侧参数无校验与首块前 publishState(true) 语义问题 |
| AND-29 | 确认 | 低 | 否 | M | 现有可钉 | SessionDump.kt:30-38 与 SessionParser.java:41-46 同型跨行 tempered 正则无规模上限，但输入是系统 dumpsys 可信输出、回溯限于单会话块，属硬化项 |
| AND-30 | 确认 | 低 | 否 | S | 需新建 | TestSourcePlayer.kt:44-51 startTone 在代际复核（:92-94）前写全局 volatile shape/freq/sweep，迟到旧 start 覆盖新会话参数，updateTone:122-128 无代际校验；影响限于测试源串话 |
| AND-31 | 误报 | 低 | 否 | S | 现有可钉 | 缺签名不失败是已记录用户裁定（installer/packkit/android/cli.py:7-9），正式打包路径告警并在清单标注 signing: debug、验签损坏仍失败，非静默误发 |
| AND-32 | 确认 | 中 | 是 | M | 无 | sepolicy.rule:7-15 给 hal/audioserver 对 tmpfs/unlabeled file 的 read/write/map（hal 另有 create/open/setattr），远超 memfd 映射所需；收窄需真机 AVC 逐条验证，属威胁模型取舍 |
| AND-33 | 确认 | 中 | 否 | S | 需新建 | customize.sh:31 快照 cp -a 保结构，但 post-fs-data.sh:44,47,57 还原用 glob rm/cp/chmod 644，非平坦 stock 结构丢内容且目录剥 x 位 |
| AND-34 | 确认 | 中 | 否 | S | 需新建 | customize.sh:28-34 快照不记 fingerprint/哈希，post-fs-data.sh:47 每开机无条件旧快照覆盖 soundfx，OTA 后旧库覆盖新库无校验 |
| AND-35 | 确认 | 中 | 否 | M | 现有可钉 | build_module.py:103-105 只查 .so 存在、:123-134 strip 缺失仅警告照常打包、version 未清洗拼文件名，上层 check_ksu_zip 只验条目与版本，陈旧/错 ABI .so 可假绿进模块包 |
| AND-36 | 误报 | 低 | 否 | S | 需新建 | 调用方均已中和：libfmq 填满 fd 槽且只以 PROT_READ\|PROT_WRITE 调 ashmem_set_prot_region、unique_fd 自移动不泄漏、LOG(FATAL) 无调用方；仅剩 stub 语义卫生 |
| AND-37 | 确认 | 低 | 否 | S | 需新建 | SafBridge.kt:166-186 拷贝仅超限/空文件删目标、其它异常留半截文件，pending 无同步且 onDestroy 不收尾 SAF pending；「中文被清洗」不成立，sanitize isLetterOrDigit 保留 Unicode 字母 |
| AND-38 | 确认 | 低 | 否 | S | 需新建 | MediaSessionBridge.kt:55-75 位置外推仅 coerceAtLeast(0)、不按 duration 钳制，hasNotificationAccess 只比 packageName（危害限于误报 granted） |
| AND-39 | 确认 | 低 | 否 | S | 无 | RootEffectBridge.kt:177-179 与 EffectCore createAndEnable 在 enabled=true 抛错时不 release 局部句柄、attach 后不查 hasControl；lib64-only 子项已被模块口径中和 |
| AND-40 | 确认 | 低 | 否 | S | 需新建 | WatchDaemon.java:179,236 只看 watcherThread!=null 不查 isAlive、退出不清引用，packageWatchdog:102-107 单次 pm path 读不到即 stopAllAndExit 且无超时 |
| AND-41 | 确认 | 低 | 否 | S | 需新建 | AidlEffectBase.cpp:1105-1111 name 以 c_str() 路由，内嵌 NUL 可伪装几何名、nameLen=0 放行；GET 只认 kNamedParam 与 SET 不对称，回包不清 status 字段 |
| AND-42 | 确认 | 低 | 否 | S | 需新建 | AidlEffectBase.cpp:844-914 strengthPm/levelMb 不钳制、未知 PresetReverb 落 -1、返回值全吞恒 ok；超范围危害已被引擎钳制中和（NaN 除外） |
| AND-43 | 误报 | 低 | 否 | — | 无 | 影子只记录写入成功参数（AuradspEngine.cpp:404-406），distinct id 上界即参数表规模（约 252 条），扫描与 id 字节有界；路径参数重放是 reset 保配置既定契约 |
| AND-44 | 确认 | 低 | 否 | S | 需新建 | service.sh:26-30 自愈后不查成败即 killall audioserver 与厂商服务、不建 LOGDIR；uninstall.sh 不论 umount 成败都 killall，boot.log 不轮转 |
| AND-45 | 确认 | 低 | 否 | S | 无 | build_spike_legacy.sh:77 跳过陈旧 .o 且 \|\| true 吞失败、仅靠 <130 魔数，$CXXFLAGS 无引号展开；脚本已明示非正式产物 |
| AND-46 | 确认 | 低 | 否 | M | 现有可钉 | SessionDump.kt:7 注释称冒烟单测覆盖，但分区唯一 Kotlin 测试是 SourceOperationGenerationTest，全仓无 SessionDump/SessionParser/WatchDaemon/EffectCore 行为测试 |
| AND-47 | 确认 | 低 | 否 | S | 无 | core/android/README §5 与 hal/README 结论矛盾；有 app_ja.arb 无 values-ja；module.prop.bak-t5 残留；产物名 AuaraDSP_Engine 拼写错误 |
| AND-48 | 确认 | 低 | 是 | S | 无 | AndroidManifest.xml:20-24 无 allowBackup/dataExtractionRules/fullBackupContent，备份面由平台默认决定、无产品取舍记录 |

## 汇总

- 结论：确认 42 / 存疑 3（AND-01、02、15，均缺真机证据）/ 误报 3（AND-31 已裁定行为、AND-36 调用方中和、AND-43 上界即参数表）。
- 新定级分布：高 2（AND-02 存疑、AND-03 确认）/ 中 24 / 低 22。原高 6 条中 AND-01 降中（存疑）、AND-04/05/06 降中（后果被调用方/路径收窄）。
- 需裁定 6 条：AND-02、15、17、20、32、48。

## 确认 + 无需裁定 + 高（1）

- AND-03 command(RESET) 后工作线程忙等自旋：状态置 IDLE 但 mStop 未置位，threadLoop 无等待空转

## 确认 + 无需裁定 + 中（20）

- AND-04 捕获泵持 Dart 裸引擎 handle 无所有权，停止 join 仅等 400ms 即释放设备返回
- AND-05 stopCaptureInternal 无同步：旧泵 finally 无条件 releaseDevices，可释放新一轮的 recorder/track
- AND-06 rootExec/exec 忽略退出码：su/dumpsys 失败输出被当成功解析，守护进程按「无会话」detach 全部
- AND-07 close() 落在 open() 初始 specific 放锁窗口时把 mBypass 置 true 且无人清除，会话永久直通
- AND-08 open() 已打开时返回 ok 却不填 OpenEffectReturn 的三条 MQ 描述符
- AND-09 open() 校验缺口：未知 channelMask 布局默认按 2 声道、输入/输出采样率不一致不查
- AND-10 setParameter(common) 收到非法采样率（0/负数/>192k）触发换率重建并可永久卡在旁通
- AND-11 锁模型自相矛盾：engine open/close/invalidateViz 在 mMutex 内调用，open 还在锁内 join 工作线程
- AND-12 HAL binder 入口无异常屏障：bad_alloc/线程创建失败等 C++ 异常穿透到 audioserver
- AND-13 几何命名参数无会话代际校验：快照与应用之间 close/open 可把 mode 打到新会话
- AND-18 参数通道无上限与未捕获异常：name>255 抛错使 MethodChannel 结果悬挂，capacity/缓存可被撑爆
- AND-21 守护进程客户端面无界：每连接一线程、readLine 无长度上限、无 socket 超时
- AND-22 WatchDaemonClient 拉起路径 readText 等 EOF 使 6s 超时不可达；旧守护进程版本无更新通道
- AND-23 MainActivity 待决结果与监听器不随 Activity 销毁收尾，MediaProjection 同意框不可取消
- AND-25 ResourceBridge 推广新资源先删正式目录再 rename，失败即新旧全失；目录条目无上限
- AND-26 SystemFxBridge 更新失败销毁原有效果；参数 NaN/重复频点未清洗
- AND-27 ExclusiveAudio 恢复失败仍清标记，媒体音量可永久停在 0
- AND-33 KSU post-fs-data 还原用 glob 拷贝：子目录/隐藏文件/符号链接丢失，chmod 644 剥目录执行位
- AND-34 KSU stock 快照无版本绑定：OTA/厂商更新后旧快照覆盖新 vendor soundfx
- AND-35 build_module.py 不验证 .so 新鲜度/ABI/导出集，strip 缺失也照常打包
