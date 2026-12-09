# AuraDSP Effect HAL 核心（core/android/hal）

Android 14+ AIDL 效果库核心，从 Spike2 验证骨架收敛而来（见
`docs/30-审查/Spike2-AIDL效果库验证报告.md`）。原名 `registrar/`，2026-12-04 起
正式产物统一为 `hal/effect/` 的 `libauradsp_effect.so`。

## 架构

```
┌──────────────────────────────────────────────┐
│ 效果库（libauradsp_effect.so）                 │
│                                              │
│  effect/main.cpp ──► RegistrarEntry（3 个 extern "C"）│
│                  │                           │
│  AidlEffectBase  ◄── IAudioEngine（你的 DSP） │
│  · 状态机 INIT/IDLE/PROCESSING/DRAINING      │
│  · FMQ 数据面（status/in/out）+ EventFlag    │
│  · 工作线程（kEventFlagDataMqNotEmpty 驱动）  │
│  · common 参数（session/mode/volume）往返    │
└──────────────────────────────────────────────┘
         ▲ dlopen+dlsym
┌────────┴─────────────────────────────────────┐
│ effects HAL（AHAL_EffectFactoryQti）          │
└──────────────────────────────────────────────┘
```

## 接入一个新效果只需三步

1. 实现 `registrar::IAudioEngine`（open/process/reset/close，实时安全）；
2. `effect/main.cpp` 同款：构造 `RegistrarEntry`（impl uuid、type uuid、名称、引擎工厂）；
3. 三个 extern "C" 导出委托给 `RegistrarEntry`——`effect/` 即完整参考实现
   （引擎接 `engine/` C ABI，见 `effect/AuradspEngine.cpp`）。

## 构建

```bash
# 正式产物：libauradsp_effect.so（命令见 effect/CMakeLists.txt 头注释）
# 遗留 spike 产物：spike_eq 验证管线（⚠ 非正式产物，不得部署/验收）
cd core/android/hal
bash build_spike_legacy.sh   # 产出 out/libspikeeq.so（依赖 ../aidl-gen、
                             # ../platform-src、../stubs 的统一基础设施）
```

## 已验证行为（Android 16 / Ace 6T，Enforcing）

- HAL 枚举（nonProxyEffects 9→10）、AudioFlinger 列出效果（AuraDSP Engine）
- createEffect → setParameter（标准 EQ/BassBoost/PresetReverb AIDL 参数 → vendor 参数）
  → open（FMQ 建立）→ command(START/STOP/RESET)
- release → destroyEffect 干净返回
- FMQ 共享内存三级回退：memfd → /dev/ashmem → /data/vendor/audio 文件。
  **memfd 为唯一可用路径**：ksu 模块的 SELinux 规则生效时 memfd 直通
  （`memfd fd=...`）；规则缺失时 memfd 增长 EACCES（ftruncate/fallocate/pwrite
  全 13），回退的 file-backed fd 会被 audioserver libfmq 判无效
  （`invalid efGroup`）——此时先确认 `ksud sepolicy apply` 已执行。

## 已知平台限制

- QTI HAL `queryProcessing` 原生失败 → xml `<postprocess>` 自动挂链不可用
  （需显式 attach；attach 后数据面正常，见下）。
- **ACE6T（B4/M-A1，2026-12-04）：数据面已闭环**——显式 attach 后
  AudioFlinger 正常驱动 `process()`（`dataPlane: in=3840 outW=7680`、
  `engine 1s: in=0.252 out=0.252` 稳态）。此前「track 不入链」判断已推翻，
  真因为 SELinux 规则未生效导致的 EventFlag 失败；记录见
  docs/20-执行/Android四模式与平台拆分实施方案-2026-12-03.md §9。
- 正式部署（KSU 模块）sepolicy.rule 必须生效（boot 期 ksud 自动应用，
  安装时 customize.sh 也会 live apply）——见 `../ksu_module/`。
