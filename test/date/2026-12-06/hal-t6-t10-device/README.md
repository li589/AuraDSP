# T6~T10 真机复测（2026-12-06，D2 OnePlus ACE 6T / Android 16）

- 模块：本地测试包 `auradsp_effect_v0.1.0_code1.zip`，内容为含 T6~T10 的 `libauradsp_effect.so`
  （`llvm-strip` 后 sha1 `5447ba9b…`，与设备 `/vendor/lib64/soundfx` 一致）；`ksud module install` → 重启接管，
  `boot.log` 两段 post-fs-data 完整。
- App：`com.auradsp.app` 0.1.0（当前 HEAD 源码构建的 arm64 release）。
- SELinux：设备侧为 **Permissive**（业主操作）；本文所有 `app_process` 探针在 Permissive 下运行。

## 已验证：T6（reset 参数影子重放）真机闭环

触发方式：用 root `app_process` 挂**第二个 AudioEffect 句柄**（同 type/impl UUID、session 0、
priority 0），与 App 的句柄共享同一 effect 模块；对其 `setEnabled(false)` 让框架走
`disable → STOPPING → STOPPED → reset_l()（EFFECT_CMD_RESET）`，再 `setEnabled(true)` 走
`STARTING`。探针源码见 `tools/EffectToggle.java`（dex 后 `CLASSPATH=…/toggle.dex
app_process /system/bin EffectToggle cycle <ms>`）。

HAL 日志（`t6-reset-2026-12-06.log`，三次独立复跑均一致）：

```
12-06 11:33:48.936  JDSP_Registrar: AuraDSP Engine command: 1 (state=2)      ← 框架禁用
12-06 11:33:48.977  JDSP_Registrar: AuraDSP Engine command: 2 (state=1)      ← 框架 RESET
12-06 11:33:49.077  AuradspEngine: reset: engine recreated, replayed 160/160 params
12-06 11:33:51.937  JDSP_Registrar: AuraDSP Engine command: 0 (state=1)      ← 重新启用
12-06 11:33:55.697  JDSP_Registrar: … dataPlane: engine rmsDiff=-8.00 dB     ← 脚本重放后仍生效
```

- **160/160**：reset 前的引擎影子 = App 会话回放里成功写入的 160 条；`channels.mode` 那条被
  P0 几何钉死拒绝（App 侧回放记 160/161），按 T6 设计「失败写入不进影子」，故重放恰好 160 条。
- `rmsDiff=-8.00 dB`：导入的 `gainControl` EEL 脚本（-8 dB）在 RESET 重建后仍生效——重放
  覆盖了 `liveprog.code` + 相关 enable 参数。
- 三次复跑窗口内 `bad sizes`/`__assert`/`invalid efGroup` = 0，AudioFlinger 非零 underrun = 0；
  禁用期间效果旁通（链上无处理属预期），启用后 `consumed==produced==3840` 恢复。
- 交互事实（可复用）：App 底部电源开关**短按会被吞，需 ≥150 ms 长按**；设置页模式切换
  （Rootless 普通独占）有 3 秒阅读解锁的说明框，BACK 会取消；自动化前必须先确认
  `mCurrentFocus` 是 `com.auradsp.app`（曾被 SaltPlayer 前台误导，所有点击都落在错误应用上）。

## app_process 调用（此前 abort 的根因）

正确形式（Android 16 实测）：

```bash
adb shell su -c 'CLASSPATH=/data/local/tmp/t5/toggle.dex app_process /system/bin EffectToggle cycle 3000'
```

早前用 `app_process -cp …` 会在 `AndroidRuntime::startReg` 因 `FindClass` 待处理异常 abort
（tombstone_16/17/18 的 `ClassNotFoundException: T5Probe/SessionAttachProbe` 都是这类用法错误，
**不是** SELinux 或 ART 限制）。dex 用 d8 生成（`--min-api 26`）。

## 未触发项（仍待故障注入）

- **T6 的另一条 RESTART 路径**（STOPPED→enable 时框架再次 RESET）：本次 disable 后框架先把
  模块置 IDLE，再 enable 走 STARTING，没有进入 RESTART；重复周期可继续覆盖 disable→RESET。
- **T9 捕获运行中 `channels.count=6`**：D2（ColorOS 16）上 Rootless「普通独占」磁贴的切换
  未被可靠触发（自动化输入在 Flutter 页面被吞）；未进入捕获态，故该场景仍未真机复现。
  T9 以 host 夹具 J1/J2/J3（含 `a883f077` 反向 5 项红）为准。
- **T10 FMQ 后备失败关闭**：需要让 memfd/ashmem 全部失败（当前 Permissive 下均成功），
  无安全注入手段；以静态契约 A9 与代码走查为准。
- 新库回归（Root 经典）：attach 后 App 回放 160/161（1 条 `channels.mode` 预期拒绝）、
  播放数据面连续、12 次参数风暴 0 错误 0 underrun、close `command:1 → close: OK` 2–9 ms。
