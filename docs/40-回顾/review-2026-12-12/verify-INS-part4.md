# INS-67~INS-88 对抗式复查（part4）

- 基线：`~/workspace/AuraDSP` feature/linux，HEAD `1df27390`（登记基线 `f40a7451` 之上仅多一笔审查登记提交，installer 源码未变）。
- 方法：逐条假设误报，打开引用源码并查调用方/守卫/分区外测试（smoke、workflow、gradle）是否中和；高/中均实际读源码，67/75 另在 /tmp 语义下以 `python3 -B` 只读复现（未改仓库）。
- 计数：**确认 20 / 误报 2 / 存疑 0**；新定级 **高 0 / 中 15 / 低 7**（原登记高 6 全部下调：2 条误报、4 条降中）。
- 确认高标题：**无**。

|ID|结论|新定级|需裁定|工作量|测试接缝|一句理由（含关键源码证据/反证）|
|---|---|---|---|---|---|---|
|INS-67|确认|中|否|S|现有可钉|`artifacts.validate_files` 未知交付名 `continue`、空集实测返回 `[]`，`AndroidPlan.post_check` 直接以其判失败；反证仅部分成立——正常流文件来自 `collect→materialize`（缺件 die、名由 naming 给）且 pack cli 先 `validate_sources`，故非高，但命名漂移时整门静默假绿。|
|INS-68|确认|中|否|S|现有可钉|`signing.verify_apk/verify_aab` 只认 rc=0（AAB 另查 unsigned 字样），DN/摘要为空仍 `ok=True`，`describe` 称「正式签名 正式证书」；`find_apksigner` jar 在场无 java 直接返回 None 不回退 PATH；真实工具 rc=0 本即验过、debug 又按裁定只警告，故中非高。|
|INS-69|误报|低|否|S|现有可钉|核心指控被分区外守卫中和：`test/smoke/smoke_android_installer_contract.py:266-269` 以字面量逐一断言三库（含 `libauradsp_projectm_bridge.so`）∈`REQUIRED_LIBS`，且该 smoke 已登记 `test/runner.py`；残余仅 KSU 条目除 `files/libauradsp_effect.so` 外无字面量全表，属低。|
|INS-70|误报|低|否|S|现有可钉|CI 假绿不成立：`windows-installer.yml` 在提权步之前已跑 flutter analyze/test/build 与 cmake 构建引导壳，缺任一工具 workflow 先红，SKIP 分支在 CI 不可达；残余仅本地非 Windows/缺工具整套 SKIP 与 native/Dart 耦合，属低。|
|INS-71|确认|中|否|S|现有可钉|`check_ksu_zip` 版本比对写成 `if version and version != expected`（code 同），module.prop 缺 version/versionCode 时放行，与模块头契约相反；源 prop 由 `read_module_prop` 守缺键，但 zip 内 prop 无此守卫。|
|INS-72|确认|中|否|M|现有可钉|harness 的 `existing-bad-owner`/`existing-extra-ace` 分支全仓仅定义处出现、`run_case` 只传过 reparse 两模式，`TestWinVerifyTrust` 恒 `ERROR_SUCCESS` 且指纹恒等于 trusted 头；Dart 探针的 extra-ACE 用例只覆盖 Dart 侧 SDDL，不救 native 预置坏 ACL/错发布者面。|
|INS-73|确认|中|否|S|现有可钉|`deploy.resolve_apk` 写死 `AuraDSP-v0.1.0-android-{abi}.apk`，版本升级后 split 永不命中、回落 glob 按 mtime 取 universal/任意 apk，旧包在场可静默装错；测试夹具全为 v0.1.0 掩盖之。|
|INS-74|确认|中|否|S|现有可钉|`test_driver_signature_gate` 只测非 Windows 失败关闭、warn-only、缺 .cat、单 cat Valid；实现 `check_driver_payload_signed` 的多 cat 逐验、非 Valid 须 .cer 背书指纹一致等分支零用例（该分支本身另有 INS-28 的实现问题）。|
|INS-75|确认|中|否|S|现有可钉|实测 ELF64 phentsize=8、PT_LOAD 且文件截断时 `elf_load_alignments` 抛 `struct.error`（文件够长则读垃圾 align），`_check_elf_entry` 只捕获 ValueError/KeyError/BadZipFile，畸形 .so 使校验 traceback 崩而非报 problem（失败关闭，故非高）。|
|INS-76|确认|中|否|S|现有可钉|`check_aab` 只查 missing ABI、不查 extra 且 `_check_libs` 只验期望 ABI，与 `check_apk` 不一致；`build.gradle.kts` abiFilters 已锁两发行 ABI，故无需裁定、纯校验口径补齐。|
|INS-77|确认|中|是|M|现有可钉|全仓 grep：`test_android_deploy_unit.py` 不在任何 workflow/runner，仅 README 手跑说明；`main` 解锁失败后被后续动作退出码覆盖、`cmd_list_devices` 不看 adb rc 恒 0、module_id 解析失败回退 `auradsp_jdsp` 三处均无测试钉口径，退出码/回退语义需裁定。|
|INS-78|确认|中|否|M|现有可钉|`cmd_unlock` stdin 未解锁即整套 plan 以 argv 重跑（凭据进本机进程列表、第二次尝试），state=unknown 也直接注入；unknown 注入已是 smoke R13 明示口径、回退有告警，故不需再裁定，缺的是假 Adb 行为用例。|
|INS-79|确认|中|否|S|现有可钉|比登记更实：`Adb.run` 只返回 stdout，adb get-state 的 `error: device '…' not found` 走 stderr 永不进入 `_offline_evidence`，其认的 `device not found` 子串亦不匹配真实格式；无 boot id 基线时断连证据只能靠 boot_completed 清零兜底。|
|INS-80|确认|低|否|S|现有可钉|fixture 头称平台无关，实则 staging/portable 经 `apply_defaults(strict=True)` 需 PATH 有 flutter，`read_zip` 无存在性守卫使一处失败级联吞掉后半套、产物名多处硬编码 v0.1.0；CI 已先装 flutter 且失败时整体非零（非假绿），故低。|
|INS-81|确认|中|否|S|现有可钉|`test_delivery` 标题四件实际只测 setup/driver/portable 三件、`write_sums` 只数 3 行不断言摘要值，`test_hashing`/Android SHA256SUMS 期望取自被测 `sha256_file` 自引用，全分区无已知向量钉哈希。|
|INS-82|确认|中|是|S|现有可钉|Android cli `--what-if` 打印门禁后无条件 `return 0`（KSU require 缺 HAL 时 FAIL 仍 rc=0，编排 what-if 拿不到失败信号）；正常路径先 `copy_artifacts` 后 `_signature_report`，验签失败留「新产物+旧清单」半成品；what-if 语义需裁定。|
|INS-83|确认|中|否|S|现有可钉|wizard 原生枚举用例只断言 Map 形态与不存在目录 owned 为空，`nativeProcessPaths()` 恒空表也全过（注入式 guardedPids 逻辑另有覆盖）；INS-9 用例非 Windows 直接 `return` 记 PASS 而非 `skip:`。|
|INS-84|确认|中|否|S|现有可钉|夹具 prop version=`v0.5.8` 使源名成 `AuaraDSP_Engine_vv0.5.8.zip` 并注释「与实现一致」，真实 `module.prop` 为 `version=0.1.0`、真实产物 `AuaraDSP_Engine_v0.1.0.zip`（build_module.py 同口径）从未被字面量断言，测试钉的是假契约。|
|INS-85|确认|低|否|S|现有可钉|`installer_configure_args` 测试用裸 `mock.Mock`（新读属性自动造真值）、`test_version` 期望与被测同源派生、`test_signer_thumbprint_failures` 只查 PS 串不含口令不查 `extra_env` 接线，均为维护陷阱级假绿。|
|INS-86|确认|低|否|S|现有可钉|`run_case` 靠补 `-` 对齐 argv，常规用例 argv[7]=`-`（root_mode 非 new）、argv[8] 恒存在使 `g_replace_after_verify` 恒真；Dart 探针写入仓库 `wizard/test/_task3_elevation_integrity_test.dart` 再删，并行/被杀时污染工作树。|
|INS-87|确认|低|否|S|现有可钉|四个 Python 单测 main 均顺序直跑无 per-test try/except，一处异常 traceback 终止且 FAILURES 不汇总（`test_release_atomic` 已有正确范式未推广）。|
|INS-88|确认|低|否|S|现有可钉|`perf_widgets_test` 文件头明示只断言存活（有意口径），但第二用例直接改全局 `auroraFrozen.value` 无 addTearDown 复位，中途失败/顺序变化即跨用例污染。|
