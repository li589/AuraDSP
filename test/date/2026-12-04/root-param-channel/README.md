# Root 经典参数通道（B5c++）真机验收结论（2026-12-04）

- 设备：OnePlus ACE 6T（PLR110），Android 16，arm64，序列号 3B65CC01SWN00000
- 内核 Root：KernelSU Next 3.4.2（33355-5）；模块 v0.5.6 code11；debug APK
- 结论：App 参数下行（named set）与回读（named get）双方向真机全通

## 验收项与证据

| 验收项 | 结果 | 证据 |
|---|---|---|
| attach 后全量会话参数回放 | PASS | hal-named-set-2026-12-04.log：151 条 `setParameter: named <id> (N B)`，0 条 `bad sizes` |
| 长载荷（EQ 曲线/脚本码） | PASS | `eq.curve (184 B)`、`liveprog.code (327 B)` 完整到达 |
| 回读方向（getNamedParam） | PASS | app_process 探针：set eq.enable=1 → get 返回 `01 00 00 00`（rc=4=返回值字节数） |
| 包布局 | PASS | 12 字节头 [status][psize][vsize]；name 放参数区 [int32 0x100][u8 len][name]（GET 只回传参数区） |
| 响应变体 | PASS | GET 响应必须为 `Parameter::Specific::vendorEffect`（回 Specific::equalizer 被 framework 拒 BAD_VALUE） |

## 关键根因记录（均为真机首测暴露）

1. **8→12 字节头**：effect_param_t 头为 status+psize+vsize，早前按 8 字节解析导致
   `bad sizes psize=0 vsize=4`（v0.5.3 首测）。
2. **SET 走 Equalizer::vendor**：framework 按 EQ type UUID 选 AidlConversionEq，
   未知 paramId 的 setParameter 被包进 `Equalizer::vendor`（v0.5.3 已通）。
3. **GET 的 name 不能放值区**：audioserver `handleGetParameter` 只把 header+参数区
   拷进请求缓冲，值区不随请求下发——name 放值区则恒读到空名（v0.5.4 首测）。
4. **GET 响应变体**：`VENDOR_EXTENSION_GET_AND_RETURN` 用
   `aidl2legacy_Parameter_EffectParameterWriter` 提取 `Specific::vendorEffect`，
   回 `Specific::equalizer` 被拒 BAD_VALUE（v0.5.5 首测）。
5. **JNI getParameter 返回语义**：成功返回读回字节数（>0），失败返回负错误码，
   不是 0=SUCCESS（Kotlin 桥以 `rc <= 0` 判失败）。

## 复测命令

```
# HAL 构建 + 模块打包（v0.5.6）
cmake --build core/android/hal/effect/build
python core/android/ksu_module/build_module.py
# 部署：adb push → su -c '/data/adb/ksud module install …' → reboot
# attach：App Root 经典模式点电源；KSU 授权须管理器手动（无弹窗）
# 取证：adb logcat | grep 'setParameter: named'
```
