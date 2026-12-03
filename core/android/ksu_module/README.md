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

attach 生命周期验证（app_process 反射，工具见实施记录 S3）：`createEffect` → 引擎 `open: rate=48000 ch=2 block=1920` → `command: 1 (state=2)` → release 干净。

**已知限制（ACE6T / Android 16 实测）**：AudioFlinger 不把普通 track 加入效果链（session 0 与 per-session 均实测 `Active tracks=0`），所以本模块只保证「库注册 + attach 生命周期」；实际音频处理依赖 App 侧 attach 路径或后续 Root 路线重设计（见 docs/20-执行/ 计划 §9 B4 记录）。

## 打包

```bash
python core/android/ksu_module/build_module.py
# 产出 core/android/ksu_module/out/auradsp_effect_v*_code*.zip（.so 打包时 strip）
```

## 安装 / 卸载

```bash
adb push core/android/ksu_module/out/auradsp_effect_v*.zip /data/local/tmp/
su -c 'ksud module install /data/local/tmp/auradsp_effect_v*.zip'
# 重启生效

# 卸载（运行时挂载随之消失，重启彻底恢复 stock 音频）
su -c 'ksud module uninstall auradsp_jdsp'   # 或管理器里删除
```

## 防砖要点

- 所有挂载都是内存态，重启自愈；模块安装目录之外无任何持久改动。
- `soundfx_orig/`（安装时 stock 快照）是 overlay 还原的兜底；customize.sh 缺快照会直接 abort。
- 数据面无默认链 → 即使库加载失败也只影响「可选效果」，不影响系统音频路由。
- 排查顺序：`/data/adb/auradsp/boot.log` → `logcat -d | grep -E 'AHAL_EffectConfigQti|parseLibrary'` → 挂载表 `/proc/mounts`。
