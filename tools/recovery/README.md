# tools/recovery/ — 恢复与急救工具

> 这些工具用于**故障后恢复**：音频子系统卡死、驱动残留、服务异常等
> 需要人工介入的场景。它们会改动系统状态（停服务、杀进程、删注册表项），
> **不进 `gate all`**，也不属于常规开发循环。

## 现有工具

| 工具 | 平台 | 用途 |
| :--- | :--- | :--- |
| `Emergency_Fix_Audio.cmd` | Windows | 音频子系统急救重启：停 `audiosrv` → 杀 `audiodg` / `auravm_bridge` / `vaio_bridge_test` 残留 → 重启并**验证服务确实在运行**才报成功 |

## `Emergency_Fix_Audio.cmd` 用法

```cmd
:: 需管理员权限；会交互确认
tools\recovery\Emergency_Fix_Audio.cmd

:: 或经统一入口
python tools\run.py emergency-audio
```

**它会做什么**（按顺序）：

1. 校验管理员权限（`net session`），否则退出码 1；
2. 交互确认（`choice`），否则退出码 2；
3. `net stop audiosrv` —— **其他应用里未保存的音频工作会丢失**；
4. 强制结束 `audiodg.exe`、`auravm_bridge.exe`、`vaio_bridge_test.exe`；
5. `net start audiosrv`；
6. `sc query audiosrv` 验证 `RUNNING`，未通过则退出码 1。

**约束（由 `test/smoke/smoke_remote_tooling.py::test_emergency_guards` 钉住）**：

- 必须有管理员校验；
- 必须有显式确认；
- 必须验证服务在运行；
- 必须有失败退出码；
- **不得在服务验证之前就宣称成功**。

改动本脚本后必须跑：

```bash
python test/smoke/smoke_remote_tooling.py
```

## 何时该用它

| 症状 | 适用 |
| :--- | :--- |
| 系统完全没声音，但播放器显示在播 | ✅ 首选 |
| 切换 AuraVAIO / Voicemeeter / ASIO 后卡死 | ✅ 首选 |
| `audiodg.exe` 占用高 CPU 不下降 | ✅ 适用 |
| 只是某个效果参数不对 | ❌ 不是恢复问题，去 App 里调 |
| 驱动安装失败 | ❌ 走 `installer/` 的驱动流程 |

## 新增恢复工具

1. 放本目录，文件名用 `动词_对象.ext`（如 `Restore_DriverCertTrust.ps1`）；
2. 在 `tools/registry.json` 登记，`group: "recovery"`，并按需声明 `platforms`；
3. **必须幂等**：重复执行不应产生更坏的状态；
4. **必须可逆或明确告知不可逆**：在脚本头注释与本文档同时写清；
5. 若涉及安全约束（权限、确认、验证），在 `test/smoke/` 加对应门禁。
