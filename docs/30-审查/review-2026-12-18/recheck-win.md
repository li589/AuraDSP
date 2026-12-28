# 需裁定复核 WIN/INS/PLG（2026-12-18，HEAD 62c4c6f7）

范围：2026-12-12 审查「确认+需裁定」WIN 22 + INS 15 + PLG 12 = 49 条。
判定口径：已修 / 部分修 / 仍在 / 已失效，证据为当前代码文件:行号。

## WIN（22）

- WIN-03 [高] **已修** — quarantine 不 teardown：`AsioHost.cpp:225`、`AsioHost.h:102`；排空超时拒绝再 start（434324df）。
- WIN-04 [中] **仍在** — ASIO 泵/桥 sink 仍无 SEH 闩锁（AsioBridge/VaioBridge 无 __try）；裁定点：原生 DSP/EEL 纵深加固是否做。
- WIN-07 [高] **已修** — LPAC 降 GR：`ApoShared.h:42-53`，Dart 副本对齐 `audio_isolate_apo.dart:112`。
- WIN-15 [中] **仍在** — `%ProgramFiles%` 推导排第一 `DllSearch.h:92-99`，无 LOAD_LIBRARY_SEARCH_*；裁定点：威胁模型。
- WIN-20 [中] **仍在** — 非零 dwChannelMask 不校验只回写 `MiniportWaveRT.cpp:387-441`；裁定点：拒绝异序 vs 重映射。
- WIN-21 [中] **已修** — 捕获 pin 格式锁+读端换算 `MiniportWaveRT.cpp:331`、`ControlDevice.cpp:1091,1238`、VaioFormatSync。
- WIN-29 [中] **仍在** — 过渡恒静音、返回值丢弃 `(void)fnProcessGeometry_` `ApoEngineHost.cpp:848-885`，无超时/fault 闩锁。
- WIN-33 [中] — **仍在**（未见修复标记；Association/ProcessingModes/composite 处理 `apo_config.cpp:63-79` 槽位表仍在，厂商共存口径待裁定）。
- WIN-40 [中] **仍在** — straggler 冻结只防引擎重入，buffer 复用写回未见代际隔离（VmPumpCore.h:214-244 仍为冻结位图口径）。
- WIN-41 [中] **仍在** — status 回 outputEndpoint 实名 `VaioBridge.cpp:2596`，未见回落标记字段。
- WIN-48 [中] **仍在** — outSilent 只看 FL/FR `VmPumpCore.h:873`，bypass 写回 inL/inR `:843-846`。
- WIN-52 [中] **仍在** — SDDL IU+OW GA `AuraAsioDriver.cpp:585`、`audio_isolate_asio.dart:46`，同会话注入面未收。
- WIN-54 [中] **仍在** — 泵线程 CoInitialize `AuraAsioDriver.cpp:867,882`，RT 取舍未变。
- WIN-56 [中] **仍在** — Sink 只读 nChannels 不读 dwChannelMask `AuraAsioWasapiSink.cpp:88`。
- WIN-59 [中] **仍在** — `WaitForSingleObject(j.done, INFINITE)` `AsioBridge.cpp:100`。
- WIN-61 [中] **仍在** — 注释称默认 OFF、option ON `linux/CMakeLists.txt:491-493`。
- WIN-63 [中] **部分修** — width/height 原子化、need 在 frames 锁内算且校验 front.size `projectm_bridge.cpp:652,1522-1527`；仍无容量参数 `projectm_bridge_api.h:123`。
- WIN-80 [中] **仍在** — result-file CREATE_ALWAYS `apo_config.cpp:1867`、stoi `:879` 等小项未见成批修复。
- WIN-82 [低] **部分修** — telemetry v8 注释已补 `ApoShared.h:184-187`、multiIdx 改 keep({6},{7}) `apo_install_plan.h:65`；composite 语义仍待裁定。
- WIN-88 [低] **仍在** — 小项集合未见修复标记（DllSearch 分隔符、geometry 轮询等）。
- WIN-97 [低] **仍在** — GetModuleFileNameW 只查 ==0 `AuraAsioDriverMain.cpp:83`，HKCU 回退仍在 `:118,149`。
- WIN-105 [低] **仍在** — /guard:cf 与 NDEBUG 口径未见统一（windows-drivers/CMakeLists.txt 无 guard:cf 命中）。

## INS（15）

- INS-02 [中] **仍在** — 四支 build_*.sh 仍在 `installer/linux/{appimage,deb,driver,portable}/`；裁定点：删 vs 保留。
- INS-03 [中] **仍在** — packkit 仍 `enable=1` 无 index `driver_deb.py:98`，驱动包 Version 无修订号 `:74`（主包 deb.py:79 有 -1）。
- INS-03 → **2026-12-28 工程部分已修**（配置补 `index=2` + 自检卡号检查 + 发布自检逐项核对 + 单测）；Version 修订号仍待裁定。

- INS-05 [中] **仍在** — dirty 仅 WARN `release.py:382`，不查分支/tag/CI；裁定点：硬门 vs 档位。
- INS-11 [中] **部分修** — addons 缺包已 die `resources.py:190`；SHA256SUMS 缺失仍整段跳过对账 `:196-205`，user_data 隔离仍只认正斜杠 `:148`。
- INS-17 [低] **仍在** — archives.py:4 仍称逐字节可复现，zf.write 写 mtime `:31,43`。
- INS-19 [低] **仍在** — `--get/--check-tag` 缺值仍 argv[index+1] IndexError `version_resolver.py` main()。
- INS-24 [高] **已修** — 编排默认 production+verify `release_plan.py:155-165`（1d45a152）。
- INS-27 [中] **仍在** — 仍 export_test_certificate `installer_build.py:105`，无消费者问题未变。
- INS-38 [中] **仍在** — install_vaio.ps1 exit 0 多处 `:461,545,592`，分发前 Test-DriverFiles exit 4 `:468`。
- INS-38 → **2026-12-28 已修**（exit 9；卸载不查驱动文件；头表／README／App 文案同步）。
- INS-48 [中] **仍在** — CreateDirectoryW(nullptr) 后再 ApplyProtectedDacl `bootstrapper.cpp:563-569`；裁定点：父目录选址。
- INS-49 [中] **部分修** — INS-24 后编排默认 production；但 SKIP 宏下 VerifyTrustedPublisher 恒 true `bootstrapper.cpp:283-287`，CMake OFF 无 WARNING 口径未变。
- INS-51 [中] **仍在** — 无 GetExitCodeProcess（bootstrapper 全文无命中），向导 silent 恒 _closeWindow `app.dart:718,800`。
- INS-77 [中] **仍在** — test_android_deploy_unit 仅 README 手跑 `installer/android/README.md:125`，不在 workflow。
- INS-82 [中] **仍在** — --what-if 无条件 return 0 在 blocking 检查之前 `packkit/android/cli.py:168-175`。
- INS-82 → **2026-12-28 已修**（what-if 有 FAIL 门 → 退出码 2；验签先于复制）。
- INS-93 [中] **仍在** — CI 全 ubuntu-latest `.github/workflows/ci.yml`，deb Depends libc6>=2.35 `deb.py:70`，基线未强制。
- INS-93 → **2026-12-28 文档部分已修**（01 §5 按实际工作流改写）；glibc 2.35 基线是否强制仍待裁定（待处理列表 §1.3）。


## PLG（12）

- PLG-04 [高] **已修** — 推送失败拒绝开窗（8b14bf11），契约 smoke_plugin_iso_push_contract 在册。
- PLG-14 [中] **仍在** — POSIX create EEXIST unlink 重试 `plugin_shared_region_posix.cpp:37-41`，Win32 未见 ERROR_ALREADY_EXISTS 检查；同 uid 威胁模型待裁定。
- PLG-15 [中] **仍在** — `..` 父目录候选仍在 `plugin_host_client.cpp:95`、posix `:151`。
- PLG-18 [低] **仍在** — SetDefaultDllDirectories 不查返回值 `win32_util.cpp:485-486`。
- PLG-28 [中] **已修** — 扫描/预检独立 scan client（c4a8fb34，2026-12-17）。
- PLG-34 [中] **仍在** — 先 unlink、bind 后 chmod、单次 accept `plugin_host_main_posix.cpp:160-186`。
- PLG-50 [中] **仍在** — CLAP process 报错只写实例 m_bypassed `clap_instance.cpp:581`，isBypassedSlot 不读实例态 `plugin_host_manager.cpp:524-540`。
- PLG-55 [中] **仍在** — 固定 .tmp 名、无 fsync `preset_io.h:17-19,44-63`。
- PLG-57 [低] **仍在** — ARM64 判 64、peIs64Bit 未知回 true `win32_util.cpp:88-90,140-145`；ARM64 支持口径待裁定。
- PLG-57 → **2026-12-28 复核＋清理**（路由走 `pluginBinaryBitness` 三态；零调用方的 `peIs64Bit` 已删；ARM64 口径待裁定）。
- PLG-60 [低] **仍在** — abandon 仅登记、module_close 不查名单 `module_linux.cpp:80-95`。
- PLG-60 → **2026-12-28 复核**（close 不查登记表是有意的；新增 `smoke_module_abandon_contract` 机检纪律；下沉强制待裁定）。
- PLG-61 [低] **仍在** — SEH 覆盖面与字面口径不一致（vst2_instance.cpp:102-138 等），属表述裁定。
- PLG-61 → **2026-12-28 复核已完成**（守卫覆盖面登记到 `engine/AGENT.md` §5；活文档无窄口径表述）。

- PLG-77 [低] **仍在** — 音乐位置恒 0 标 valid `vst3_instance.cpp:1712-1726`、`vst2_instance.cpp:1220,1232`。

## 计数

- 已修 6：WIN-03、WIN-07、WIN-21、INS-24、PLG-04、PLG-28
- 部分修 4：WIN-63、WIN-82、INS-11、INS-49
- 仍在 39：WIN 17、INS 12、PLG 10
- 已失效 0
- 合计 49。仍在的高 severity：无（3 条高 WIN-03/WIN-07/INS-24 与 PLG-04 均已修）。
