# E 区 android/platform 审查（2026-12-27）

- 区间：`4976bc4f..662d20f5`（105 提交），分支 `feature/linux`，HEAD `662d20f5`。
- 范围：`app/auradsp_app/android/`（Kotlin/Java/Gradle/daemon/dex）、`core/android/`（HAL/aidl/ksu）、`engine/platform/android/`（区间内无改动）、`installer/build/android/`、`installer/packkit/android/`、相关 smoke/单测。
- 方法：`git log/diff` 全量盘点区间内 E 区文件（16 个文件、11 个提交触及），read 源码 + grep 全量核对（未用 head 截断审计输出）；实跑 `test_android_pack_unit.py`、`test_android_signing_priority.py`（16/16）、`smoke_android_daemon_peer_auth.py`（A/C 15 项过、B 因无 javac SKIP）、`smoke_android_hal_engine_host.py`（主机编译真实 AuradspEngine.cpp + 真实引擎产物，ALL PASS）。
- **未编译验证声明**：VM 无 Android SDK/NDK/JDK，HAL `.so`、APK/AAB、aidl 生成、dex 重建均未在本机编译验证；Kotlin/Gradle 区间内无改动（仅 dex 二进制变化），亦未编译。结论均为静态审查 + 上述主机侧实跑。
- AOCI_READ_MODE=NONE：未载入 AOCI。

## 发现汇总

高 0 / 中 3 / 低 6，共 9 条。均不需 user 裁定（理由见各条）。

| 编号 | 严重度 | 文件:行号 | 证据一句话 | 需 user 裁定 |
|---|---|---|---|---|
| RV27-E-01 | 中 | `installer/build/android/build.py:264`、`core/android/hal/effect/CMakeLists.txt:45` | `_aidl_gen_ready` 只查 gen-src 下有任意 `.cpp`，无源哈希/版本印章，platform-src 更新或半成品生成物会被静默当作就绪，CMake 侧也只查目录存在。 | 否：加生成印章（源清单哈希+aidl 版本+分组）属工程修复，不改变产品语义。 |
| RV27-E-02 | 低 | `installer/build/android/build.py:290,323` | aidl-gen 替换为固定名 `aidl-gen.tmp` + 先 `rmtree(out_root)` 再 rename，并非提交说明所称「原子替换」；并发构建互相删 tmp，rename 失败时新旧生成物一并删除（except 里再删 tmp）。 | 否：唯一 tmp 名 + 备份回滚即可。 |
| RV27-E-03 | 低 | `core/android/hal/effect/AuradspEngine.cpp:350` | seqlock 写侧奇数 seq 用 relaxed store + release fence，形式上不保证 payload 写排在奇数 store 之后（规范形为 release RMW/store）；当前并发写者 channels/mode 不变、generation 为单原子且引擎侧校验几何，故实际无撕裂后果，但协议声明过宽。 | 否：与引擎 `geometry_snapshot.h` 的 seq_cst 口径对齐或改 release 发布即可。 |
| RV27-E-04 | 中 | `test/smoke/smoke_android_hal_engine_host.py`（全文件） | HAL 层新路径零覆盖：夹具无 `spatial.output`/`channels.layout` 重钉、无 reconfigure 重放后重钉、无 process 与 setNamedParam 并发用例（grep 全量确认）；dd7ea592/7124d99b 的 HAL 半边只有引擎层测试背书。 | 否：补夹具用例属测试工程。 |
| RV27-E-05 | 低 | `core/android/hal/effect/AuradspEngine.cpp:53,452` | 几何 payload 已被引擎接受后重钉失败时返回 false 且不入影子，但引擎内值与 pending 代已生效，下次成功重钉会让「失败值」复活、reset 重放又会丢它；且注释称旧代号致持续 E_STATE 直通，与 ENG-24 契约（旧 active 代保留处理）不符。实际近乎不可达（channels/mode 已校验、与 close 同持 mMutex）。 | 否：失败路径一致性修复（入影子+告警或回滚）方向明确。 |
| RV27-E-06 | 低 | `installer/build/android/build_watch_dex.py:124,131` | dex `--check` 以整文件哈希判新鲜度，但 android.jar/d8 均取本机最高版本、javac 未钉版，跨 SDK/JDK 机器可假红；aidl 定位同理取最高 build-tools（`build.py:201`）。 | 否：钉工具版本或在 check 输出中声明工具版本。 |
| RV27-E-07 | 中 | `installer/packkit/android/cli.py:114`、`core/android/ksu_module/build_module.py:163` | `--ksu auto` 缺 HAL 前置时明示「沿用现有 .so」打包 KSU，而 `check_freshness` 只比 `hal/{effect,src,include}` 的 mtime，不含 `engine/`、`platform-src/`、`aidl-gen/`、`stubs/`；仅引擎侧变更 + 缺 NDK 时陈旧 HAL 只告警进包。 | 否：扩大新鲜度基线或 auto 沿用时硬查，均为工程修复；正式发布走 require 的既有建议不变。 |
| RV27-E-08 | 低 | `installer/build/android/build.py:139`、`installer/packkit/android/signing.py:289` | 两处 `find_android_sdk` 解析 `local.properties` 的 `sdk.dir=` 未做 properties 反转义（Windows `D\:\\...` 形态得到假路径），而 `build_watch_dex.py:84`/`build_module.py` 已有 `_unescape_properties`；env/toolchain 均缺失时回退链断裂。 | 否：复用既有反转义函数。 |
| RV27-E-09 | 低 | `installer/packkit/android/signing.py:42` | `_load_toolchain` 及各 toolchain 读取全吞异常返回空，toolchain 签名配置写坏与未配置不可区分，自动升 production 静默降级为 debug 告警交付；单测全 mock 该层，真实解析路径无端到端覆盖。 | 否：保留「缺失只告警」裁定，仅需把解析失败原因打进告警。 |

**【2026-12-29 复核已完成】** RV27-E-01～E-09 全部已修：E-01/E-02/E-06/E-07/E-08/E-09 由 `ededc7cd5` 落地（aidl-gen 印章与原子替换、dex 工具版本声明、KSU 全输入新鲜度、sdk.dir 反转义、toolchain 错误显形）；E-03/E-04/E-05 由 `2b0d7172c` 落地（HAL seqlock 全 seq_cst、W17 夹具、重钉失败入影子与注释订正）。验证见《完整代码审查-2026-12-27》修复总账 W2 与 `smoke_android_hal_engine_host`。

## 声称修复核查结论

- **f0653ffe（HAL 前置 + aidl-gen 自动生成）**：大部属实。`hal_prerequisites` 覆盖 NDK/toolchain/CMake/Ninja/aidl/HAL CMakeLists，`build_hal` 缺 Ninja 抛 `HalUnavailable`、aidl-gen 缺失自动生成，`cli._preflight` 在 `--build` 时查前置且 require 缺前置 FAIL、auto WARN；单测覆盖生成分组（5 组调用）与失败不留半成品。但「临时目录原子替换」不成立（E-02），生成物新鲜度无校验（E-01），且 `release_plan.AndroidPlan.preflight` 未同步查 HAL 前置（只看 .so 是否在位，`release_plan.py:102`）——require 路径靠 prepare 阶段 `build_hal` 抛错兜底，不静默，但预检结论与 cli 口径不一致（并入 E-07 背景，未单列）。
- **dd7ea592（layout/output 纳入几何代际）HAL 半边**：属实。`isGeometryPayloadId` 拦截 `spatial.output`/`channels.layout`，成功后 `pinGeometryLocked` 重钉；`reconfigureLocked` 改为重放影子后再重钉，失败恢复 `previousPinned` 并保留旧句柄。`channels.layout=1` 已被引擎拒绝（ENG-24），layout=0 为 no-op 不推进代号，重钉无害。
- **7124d99b（seqlock）**：方向属实、细节见 E-03。RT 读路径：8 次有界重试、无锁无分配，奇数 seq/seq 变化重试，耗尽或 generation=0 时以 `AURADSP_E_PARAM` 走直通拷贝（失败关闭、不撕裂、不静音）；写者全部经 `mMutex` 串行化（pin/setMode/store 调用点全量核对），seq 为 uint32、回绕 ABA 需单块内 2^32 次发布，不实际。`mHandle/mChannels/mRate` 的 RT 裸读由 AidlEffectBase 的 `mDataMutex`/worker join 契约排除并发（process/setGeometryMode/reconfigure/reset 持数据锁，setNamedParam 不写这三者），seqlock 只补 setNamedParam 重钉这一真实并发面，定位准确。旧快照竞态安全：引擎契约保证 expected==active 时保留旧代、expected==pending 时块边界激活，读到新旧任一完整快照都合法。
- **3601eff8（注释）**：setMode/seqlock 注释与代码一致；但 `AuradspEngine.cpp:53` 的 E_STATE 注释与 ENG-24 契约不符（E-05）。
- **79e0ff0f（watch_daemon.dex 重建）**：属实（静态证据）。区间内 daemon Java 源码零改动，dex 28868→28872 字节、sha256 `46c12388…babf`，dex 头 file_size/adler32/SHA-1 签名自洽，源码 37 条日志字面量全在 dex 内（smoke C 层实跑通过），`FAILURE_LIMIT`/`pm list packages --user` 等关键串在位。无法反编译/重建比对（无 SDK/JDK），字节级对齐以提交说明的 `--check` 记录为准；可复现性弱点见 E-06。
- **167beec7（签名单测隔离）**：属实且不掩盖真问题。仅 `test_signing_env` mock `_toolchain_signing` 钉四变量语义；toolchain 兜底优先级在 `test_android_signing_priority.py` 以 mock 独立覆盖，smoke 层 `smoke_android_installer_contract.py` 对本机配置双分支断言（部分配置仍会判红）。残余为真实 toolchain 解析无端到端覆盖（E-09）。

## 核查项逐项结论

1. **声称修复真伪**：见上，五项重点提交大部属实，两处声明过宽（原子替换、E_STATE 注释）。
2. **seqlock RT 读路径**：有界重试、失败直通、单写者串行化均成立；内存序形式弱点 E-03，实际并发面下无撕裂后果。
3. **aidl-gen 一致性/可复现**：生成分组与 README §2 包→版本映射一致（media 三包 v4 含 eraser/soundtrigger，README 未逐一列名但版本口径一致），共 138 个 .aidl 与 CMake 注释「约 140 个 .cpp」吻合；但就绪判定无新鲜度（E-01）、替换非原子（E-02）、aidl 工具版本浮动（E-06）。生成物不入库、.gitignore 覆盖 `aidl-gen/` 与 `aidl-gen.tmp/` 已核对。
4. **dex 与源码对齐**：静态证据对齐（见上）；未做字节级重建验证。
5. **签名配置**：既定裁定保持。Gradle 四变量齐备才建 release signingConfig、缺一回退 debug（`build.gradle.kts:82,96`，区间未改）；编排层四变量齐备自动升 production 且 post_check 对 debug/验签不可用 fail-closed，缺失只 WARN 不阻塞（`release_plan.py:175,182`）；单测隔离不掩盖（见上），残余 E-09。
6. **Android 宏守卫**：区间内原生代码新增行无 `__linux__`/`__ANDROID__` 引入（diff 全量 grep），无新违例；既有 `projectm_bridge.cpp` 的 `defined(__linux__) && !defined(__ANDROID__)` 形态未被本区间触碰。
7. **FAILURE_LIMIT=3**：未被动。`PackageWatch.java:21` 与区间起点逐字一致，区间内 daemon 目录零 diff，dex 内含该符号。

## 附带核对

- KSU zip 命名 `AuaraDSP`→`AuraDSP` 已在 build_module/artifacts/build.py/测试/README 全量同步，非文档残留仅历史记录（dated 文档与 .ai/memory），无代码引用残留。
- `installer/build/android/build.py` 的 targets 合法性由 `installer/build/params.py` 统一校验，未知 target 不会静默空跑；`--config Debug` 时 Flutter 命令为 `--debug`，installer/android/README 固定顺序一节仍写 `--release`，属文档小瑕（未单列）。
- `closeLocked` 不清钉死快照原子量：close 后 process 由 `mHandle==nullptr` 直通、getPinnedGeometry 返回 false、重开必重钉，无实际后果，未单列。
