# P0 + T5 真机验收记录（2026-12-05，D2 OnePlus ACE 6T）

- 设备：OnePlus ACE 6T（PLR110 / OP6117L1），Android 16（API 36），ColorOS 16.0.10.500
- adb 序列号：`3B65CC01SWN00000`
- 模块：`auradsp_effect_v0.1.1_code2.zip`（v0.1.0/code1 之后首个含 P0 + T5 的版本；`ksud module install` → 重启接管）
- App：`com.auradsp.app` 0.1.0（versionCode 1）。验收主体用的是仓库 11:08 的 release 构建；随后分支出现 App 侧 P0 修复提交（21:30，`9a32d827`/`18b7813c`），为对齐最终源码，又从当前 HEAD 重建 arm64 release APK 并重装，复跑了 attach / 参数风暴 / liveprog 回放 / close 竞争四项。
- 部署链：tmpfs overlay `/vendor/lib64/soundfx` + `/odm/etc/audio_effects_config.xml` bind-mount；`boot.log` 两段 post-fs-data 均 `soundfx restored: 21 files` / `xml patched` / `xml bind-mounted`；`modules_update` 为空、`.so` sha1 = 打包时 `a9ea2106…`
- HAL 装载：`audiohalservice.qti`（pid 2273）maps 中 `libauradsp_effect.so` 4 段；`createEffect` 走 `AHAL_EffectFactoryQti`，`queryEffect` 正常
- SELinux：dmesg 中 `avc: denied` 与 hal_audio/audioserver/auradsp/memfd 相关 0 条；FMQ memfd 无 `memfd grow failed`

## 验收项与结果

| 项 | 操作 | 结果 | 证据 |
|---|---|---|---|
| 部署链（重启接管） | `ksud module install` → reboot | PASS：module.prop v0.1.1/code2；tmpfs/bind/XML 注入 2 条；`.so` 与 zip 内一致 | `boot.log`、`module.prop`、`sha1sum` |
| KSU 授权（重装后） | `ksud profile set`（root section, `allow_su=true`） | PASS：`.allowlist` 出现 `com.auradsp.app`（uid 10050）；免手动管理器授权 | 全文见下文「KSU 授权新手法」 |
| Root 经典 attach | App 设置→处理范式→Root/经典→底部电源 | PASS：`createEffect` → `open: sr=48000 inF=1920(ch2) outF=1920(ch2)` → `open: OK` → `command: 0 (state=1)` | `hal-lock-model-2026-12-05.log` |
| T5 主场景 A：参数风暴 | SaltPlayer 播放中，30 次快速拖动「总输入增益」 | PASS：12 条 `setParameter` 到达 HAL；0 `bad sizes/__assert`；0 underrun；数据面逐秒 `engine 1s` 连续、`wrote status consumed=3840 produced=3840` | 同上 |
| T5 主场景 B：EEL 编译下发 | 播放中把 `gainControl.eel` 导入脚本页 → 编译 → 应用（立体声与多声道各一次） | PASS：`liveprog.code` / `liveprogmc.code (213 B)` + `*.enable` 到达 HAL；编译期间数据面不断、0 underrun | 同上；attach 回放亦重发 `liveprog.code`（22:31:48、22:32:00） |
| T5 主场景 C：第二播放器 | 网易云音乐播放中 12 次参数风暴 | PASS：9 条 `setParameter`；0 错误；0 underrun；`engine 1s: in=0.021…0.043` | 本轮 logcat |
| close 竞争 | 8+6+2 轮电源 off/on（慢速 5–6 s 间隔，避免 UI 连点吞判） | PASS：close→`close: OK` 均 7–8 ms（`22:31:27.069→077`、`22:31:54.573→581`）；open 后立即 `command: 0`；无新 tombstone（唯一新增 tombstone_17 是自建探针 `app_process` 启动失败，与本库无关） | `hal-lock-model-2026-12-05.log` |
| viz 回读 + 参数并发 | 可视化页 40 ms 轮询期间打参数风暴 | PASS：`viz.frame read failed` 0 次；0 错误；0 underrun；数据面连续 | 本轮 logcat |
| P0：`channels.*` 拒绝 | App 会话回放携带 `channels.mode` | PASS：`setNamedParam 'channels.mode' rejected: geometry pinned to 2ch by open()` + `named param 'channels.mode' rejected (4 B)` | 同上 |
| 数据面完整性 | 全程 | `consumed==produced==3840` 每拍一致；`wait miss` 0；`invalid efGroup` 0；`bad sizes` 0 | 同上 |
| ABI/导出 | 模块内 strip 后 `.so` | 仍仅 `createEffect/queryEffect/destroyEffect`（host ABI 门禁 64 符号零变化） | host gate |

## 重建 App 复验（2026-12-05 22:37，当前 HEAD 源码）

分支在首轮验收后新增了 App 侧修复提交（`9a32d827`、`18b7813c`，含 `RootEffectBridge`/`ExclusiveAudio` 等），因此从 HEAD 重建 arm64 release APK（`flutter build apk --release --target-platform android-arm64`，47.1 MB）并 `pm install -r` 重装（KSU 授权与 uid 10050 保持不变），复跑四项：

| 项 | 结果 |
|---|---|
| attach | `createEffect` → `open: OK` → `command: 0`；`channels.mode` 仍被拒（`geometry pinned to 2ch`） |
| 会话回放（EEL 编译面） | 517 条 `setParameter`，含 `liveprog.code (213 B)`、`liveprog.param1..8` |
| 参数风暴 | 10 次快速增益拖动；`engine 1s` 连续、`consumed==produced==3840`、0 错误 |
| close 竞争 | 一对 off/on：`command: 1 (state=2)` 22:37:44.193 → `close: OK` 22:37:44.198（5 ms）；重开 `open: OK` → `command: 0` |
| underrun / tombstone | 非零 underrun 0；无新 tombstone |

证据：`hal-lock-model-rebuilt-app-2026-12-05.log`（569 行，其中 346 条 setParameter、1 条 liveprog.code）。

## 已知边界与未在真机触发项

- **单声道 / 异宽 / >16384 帧的打开拒绝**：三项由 host 门禁覆盖（`smoke_android_hal_contract.py` A2/A4、`smoke_android_hal_engine_host.py` W1），真机侧没有可用的「异常 common 配置」入口（App 只按真实几何 open），本轮**未独立真机触发**。若需真机证据，需另建一个能传任意 `Parameter::Common` 的 attach 探针。
- **会话上行/下行 UI 行为**（效果页电平、脚本胶囊状态）沿用 2026-12-04 结论，本轮只验 HAL 侧。
- **脚本的 DSP 效果**：本轮只验「code/enable 到达且不阻塞数据面」；`out==in`（gain=1）是直通基线，脚本听感另列。
- **`app_process` 独立探针在本机不可用**：Android 16 上 `app_process -cp …` 先于 `AndroidRuntime::startReg` 因 `FindClass` pending exception 直接 abort（tombstone_17）；`dalvikvm` 缺 android_runtime JNI（`SystemProperties.native_get_boolean` 未注册）。因此本轮改用 App 自身通道（脚本导入/编译/应用、滑杆、电源开关）驱动，全部经 libaudioclient → audioserver → HAL，与正式链路一致。

## KSU 授权新手法（重装 APK 后免手动）

```bash
# 以 termux 已授权应用的 profile JSON 为模板，把 key/uid 换成目标应用
adb shell su -c 'ksud profile get com.termux'
# 写入 root section（allow_su=true）后 set：
adb push profile.json /data/local/tmp/profile2.json
adb shell su -c '/data/adb/ksu/bin/ksud profile set /data/local/tmp/profile2.json'
adb shell su -c 'strings /data/adb/ksu/.allowlist | grep auradsp'
```

- 该写入同时进入 `.allowlist` 与 profile 存储；`ksud profile get com.auradsp.app` 回读 `allow_su=true`。
- 卸载 APK 会连同授权一起清除（`ACTION_PACKAGE_FULLY_REMOVED` 后 `.allowlist` 不再含该包），重装后 uid 也会变（本轮 10049 → 10050），JSON 里的 `uid` 要换成新值。

## 播放源约定（2026-12-05 业主裁定）

- 测试播放器：**SaltPlayer（`com.salt.music`）** 与 **网易云音乐（`com.netease.cloudmusic`）**。
- **FlyMusic（`com.yfoo.flymusic.plus`）不再用于验收**：业主反馈其偶发不稳定，会干扰问题归因。历史记录（2026-12-04）中的 FlyMusic 结论仍然有效，但后续验收不再复跑。
- 本轮实测两款播放器均入 Root 经典模式的效果链（`engine 1s` 非零、`consumed==produced`）。

## 复测命令

```bash
ADB=/d/myPrograms/AndroidDevelop/Android-SDK/platform-tools/adb.exe
python core/android/ksu_module/build_module.py
MSYS_NO_PATHCONV=1 $ADB push core/android/ksu_module/out/auradsp_effect_v0.1.1_code2.zip //data/local/tmp/
MSYS_NO_PATHCONV=1 $ADB shell "su -c 'ksud module install /data/local/tmp/auradsp_effect_v0.1.1_code2.zip'"
MSYS_NO_PATHCONV=1 $ADB shell "su -c reboot"   # 等待 sys.boot_completed=1
MSYS_NO_PATHCONV=1 $ADB install -r app/auradsp_app/build/app/outputs/apk/release/app-release.apk
# KSU 授权见上节；App 内 Root/经典 + 电源开关 attach；播放器播放后
# 取证：
MSYS_NO_PATHCONV=1 $ADB shell "su -c 'logcat -d | grep -E \"JDSP_Registrar|AuradspEngine\"'"
```
