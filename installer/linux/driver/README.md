# Linux 驱动包：auradsp-driver-loopback

规格：[03_linux_packaging_spec.md](../../docs/03_linux_packaging_spec.md) §6。

Linux 无自研内核驱动；AuraDSP「驱动模式」依赖发行版自带的
**snd-aloop** 回环声卡模块。本包是纯配置包（架构 `all`、无二进制），
职责是把模块的开机自启与参数固化，并附自检工具：

| 路径 | 作用 |
| :--- | :--- |
| `/etc/modules-load.d/auradsp-loopback.conf` | 开机自动加载 `snd-aloop` |
| `/etc/modprobe.d/auradsp-loopback.conf` | `options snd-aloop index=2 enable=1` |
| `/usr/lib/auradsp-driver-loopback/auradsp-loopback-check` | 自检：模块已加载 / Loopback 声卡可见 / 卡号是否为 2 / `aplay -l` 可见 |

- **`index=2` 固定卡号**：不指定时内核会占第一个空闲槽位，同一份配置在不同
  机器上可能落到 card 0/1/3。App 内的提示与三语 l10n 都写
  `modprobe snd-aloop index=2 enable=1`，本包必须一致——否则"开机加载"与
  "用户照提示手动加载"是两种卡号，用户按 `hw:2` 填设备就会失配
  （2026-11-02 r76e8c145 裁定；本包四天后新增时漏掉了 index）。
- **`enable=1` 是单卡**：`enable=1,1` 会建两张（自动卡 + card 2），
  PulseAudio 会枚举出两对 sink/source，故不用。
- `hw:Loopback` 走 ALSA 的**卡名解析**，与卡号无关；`hw:2` 才是按卡号。
  两者在 `index=2` 下等价，但卡名写法在卡号漂移时仍可用。

- `postinst` 尽力即时 `modprobe snd-aloop` 一次（失败不中断安装，
  配置仍在下次开机生效）。
- 与主包 `auradsp` 无硬依赖，可独立安装/卸载；主包将其列为
  Recommends。
- **版本号带独立 Debian revision**（INS-03，2026-12-29）：`Version: {app_version}-{DRIVER_REVISION}`，当前 `DRIVER_REVISION = 2`（`0.1.0-2`）；主包仍为 `{app_version}-1`。同版本驱动内容修复（如 `index=2`）可经 apt 升级到达；驱动内容变更时递增 revision，app 版本升级时 revision 可重置为 1。产物名同步为 `auradsp-driver-loopback_{app_version}-{DRIVER_REVISION}_all.deb`。
- 构建：`installer/packkit/linux/driver_deb.py`（经 `pack.sh` → `pack.py` → `packkit.linux.cli` 调用；旧 `build_driver_deb.sh` 已于 2026-12-27 删除）。
