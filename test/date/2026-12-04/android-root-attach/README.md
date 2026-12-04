# B5c/M-A4 Root attach 真机验收结论（2026-12-04）

- 设备：OnePlus ACE 6T（PLR110），Android 16，arm64，序列号 3B65CC01SWN00000
- 内核 Root：KernelSU Next 3.4.2（33355-5），su_compat 模式
- 构建：`flutter build apk --debug`，`adb install -r`

## 验收项与证据

| 验收项 | 结果 | 证据 |
|---|---|---|
| 两级模式卡渲染 | PASS | outputs/01、02（Rootless/Root 选项卡 + 二级磁贴，不拥挤） |
| KSU 授权路径 | PASS | su_compat 下未授权 app 命名空间不可见 su，须管理器预授权：outputs/03–09 |
| Root 经典 + 电源开 attach | PASS | logcat：`createEffect: instance … created` → `open: sr=48000 inF=1920(ch2) outF=1920(ch2)` → `open: rate=48000 ch=2` → `open: OK, effect attached`；outputs/10 |
| 电源关 detach | PASS | logcat：`command: 1 (state=1)` → `close` → `close: OK` |
| 切模式自动释放 | PASS | Root 模式下点 Shizuku 磁贴 → 自动 `close: OK` |
| 增强磁贴未开放拦截 | PASS | `content-desc="增强" clickable=false` |
| 设备复原 | DONE | 模式回 `rootless_shizuku`、电源关、App 退出；KSU 保留 AuraDSP 授权（撤销=管理器同一开关） |

## 备注

- 未验：真实音源下的处理听感与 in/out 非零稳态（本轮仅 attach/detach 生命周期，无声源专项另列）。
- 环境噪声：设备同时装有 SukiSU Ultra，显示「未偵測到內核 · 預覽模式」，非活动管理器，忽略。
