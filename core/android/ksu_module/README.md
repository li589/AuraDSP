# AuraDSP KSU 模块（效果库注册）

把 `libauradsp_effect.so`（AIDL 效果库，见 `../hal/effect/`）注册进系统效果工厂。
部署链全部运行时生效（tmpfs overlay + bind-mount），**卸载/重启即自愈**，不改任何分区文件。

## 行为

- boot 早期（post-fs-data，audioserver 启动前）：
  1. `/vendor/lib64/soundfx` 挂 tmpfs（64m），还原 stock 库快照（安装时采集）+ 拷入 `libauradsp_effect.so`，chcon `vendor_file`；
  2. 现场 patch stock `/odm/etc/audio_effects_config.xml`（只注入 `<library>` + `<effect>` 两项，**不注入 `<postprocess>` 默认链**——fail-safe，避免自动挂链故障影响全系统）；
  3. bind-mount 补丁 xml 到 `/odm/etc/audio_effects_config.xml`。
- late_start（service.sh）：检测挂载丢失则重跑并重启 audioserver / audiohalservice.qti。
- 日志：`/data/adb/auradsp/boot.log`。

## 验证

```bash
# 重启后
su -c 'grep auradsp /odm/etc/audio_effects_config.xml'    # 2 行
su -c 'ls /vendor/lib64/soundfx | grep auradsp'           # 库在位
logcat -d | grep -E 'nonProxyEffects'                      # 数字比基线 +1（ACE6T: 9 -> 10）
```

attach 验证（app_process 反射，工具见实施记录 S3）：`createEffect` → 引擎 `open: rate=48000 ch=2 block=1920` → `dataPlane: in=3840 outW=7680`/`engine 1s: in=0.252 out=0.252` 稳态 → release 干净。

**已知限制与前提（ACE6T / Android 16 实测，2026-12-04 更新）**：数据面已闭环——显式 attach 后 AudioFlinger 正常驱动效果处理。前提是 **sepolicy.rule 必须生效**：boot 期由 ksud 自动应用；模块刚安装未重启时，customize.sh 会 live `ksud sepolicy apply`。规则缺失的症状：HAL 日志 `memfd grow failed ... errno=13` + audioserver `invalid efGroup`（file-backed MQ 不被 libfmq 接受）。记录见 docs/20-执行/ 计划 §9 B4。

**配置路径边界（2026-12-07 审查登记）**：boot 期 patch/bind-mount 固定 `/odm/etc/audio_effects_config.xml`。`customize.sh` 在该文件缺失时直接 abort（fail-safe，不安装半套模块）。以 `/vendor/etc/audio_effects.xml` 为主配置的机型（如测试设备 D1 Redmi Note 11T Pro / Android 13）当前会被按预期拒绝；多路径探测仍是后续业务项（见 `docs/20-执行/Android-Next实施方案-2026-12-03.md` 三路径 xml 探测）。不要为绕过 abort 而跳过该检查——post-fs-data 找不到目标 XML 时无法注入。

## 打包

```bash
python core/android/ksu_module/build_module.py
# 产出 core/android/ksu_module/out/AuaraDSP_Engine_v*.zip（.so 打包时 strip）
# 版本走独立线（首版 0.1.0），见 docs/10-架构/版本双线规范-2026-12-08.md
```

## 安装 / 卸载

```bash
adb push core/android/ksu_module/out/AuaraDSP_Engine_v*.zip /data/local/tmp/
su -c 'ksud module install /data/local/tmp/AuaraDSP_Engine_v*.zip'
# 重启生效

# 卸载（运行时挂载随之消失，重启彻底恢复 stock 音频）
su -c 'ksud module uninstall auradsp_jdsp'   # 或管理器里删除
```

## 防砖要点

- 所有挂载都是内存态，重启自愈；模块安装目录之外无任何持久改动。
- `soundfx_orig/`（安装时 stock 快照）是 overlay 还原的兜底；customize.sh 缺快照会直接 abort。
- 数据面无默认链 → 即使库加载失败也只影响「可选效果」，不影响系统音频路由。
- 排查顺序：`/data/adb/auradsp/boot.log` → `logcat -d | grep -E 'AHAL_EffectConfigQti|parseLibrary'` → 挂载表 `/proc/mounts`。
