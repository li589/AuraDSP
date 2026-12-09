"""Android 发行平台层（2026-12-04）。

与 `packkit/windows/`、`packkit/linux/` 同构：`installer/android/pack.py`
是薄 CLI，真正实现收在本包；`release.py --platform android` 通过
`release_plan.AndroidPlan` 复用同一套构建/验签/结构校验。

模块划分：

  build.py        Flutter APK/AAB 构建 + KSU 模块打包
  signing.py      AURADSP_KEYSTORE* 状态、apksigner/jarsigner 定位与验签
  artifacts.py    产物定位、ABI/.so/16KB 对齐/KSU 结构校验、命名归集、清单
  cli.py          `installer/android/pack.py` 的参数与执行顺序
  release_plan.py `installer/release.py` 的 Android 平台策略
  deploy.py       `installer/android/deploy.py` 的设备侧动作（adb）
  unlock.py       锁屏解锁纯逻辑（状态判定/图案坐标/input 注入计划/打码）
"""
