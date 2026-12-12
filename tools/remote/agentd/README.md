# agentd — 远程任务监视程序（文件投递式）

> 2026-12-09 立项（计划书：`docs/20-执行/tools治理与远程任务监视程序计划书-2026-12-09.md`）。
> 取代「nohup/计划任务 + 日志轮询 + 人工 sleep 等待」的土法：SSH 只做
> 秒级的投递与回读，长任务的执行、状态与日志全在目标机本地落盘。

## 组成

| 文件 | 跑在哪 | 作用 |
|---|---|---|
| `agentd.py` | 目标机（开发机/Kali/vm-linux） | 常驻监视器：扫 inbox、并发跑任务、写状态/日志、超时强杀、取消 |
| `jobctl.py` | 操作端（VM） | 客户端：`submit / status / log / wait / cancel / deploy` |

纯 Python 标准库（≥3.10），同一份代码跑 Windows 与 Linux，不开网络端口。

## 目标机上的布局（默认 `~/agentd/`）

```
agentd/
  agentd.py        监视器本体（jobctl deploy 投递）
  agentd.pid       单实例 pidfile
  agentd.log       监视器自身日志
  inbox/           待执行任务 JSON（投递即排队）
  runs/<job-id>/   job.json / status.json / stdout.log / stderr.log / cancel
```

任务 JSON：`{"id", "cmd": [argv...], "cwd"?, "env"?, "timeout_s"?, "tag"?}`。
状态机：`queued → running → done | failed | timeout | cancelled`；
监视器重启后，未终结且进程还活着的任务标 `orphaned`（如实呈现，
不假装完成），进程已不在的标 `failed` 并注明重启。

## 部署

```
# 操作端（VM）：
python3 tools/remote/agentd/jobctl.py --ssh-config ~/.ssh/config \
    deploy li-kali --start
python3 tools/remote/agentd/jobctl.py --ssh-config ~/.ssh/config \
    --remote-os windows deploy kavl --start
# Windows 开发机（2026-12-12 落地）：deploy --start 投递 agentd.py
# 与 launcher（agentd-launch.cmd，where pythonw 解析解释器），并建
# 计划任务 AuraDSP-agentd（ONLOGON）立即运行一次——ssh 会话一断
# 子进程树即被杀，常驻必须脱离 ssh 会话。开发机默认 shell 是
# PowerShell 5.1，jobctl 的 Windows 命令一律 cmd 语法经 cmd /c
# 包装。重复 deploy 幂等；已在运行时新 agentd.py 须重启才生效
# （杀 pidfile 里的 pid 后 schtasks /Run /TN AuraDSP-agentd）。
# Linux 也可用 systemd --user 常驻（unit 自备 Restart=on-failure 即可，
# 命令行同上、python3 全路径）。
```

## 日常用法

```
JOB=$(python3 jobctl.py submit li-kali --tag pack --timeout 3600 \
        -- bash installer/linux/pack.sh --build)   # 只打印 job-id
python3 jobctl.py status li-kali $JOB              # 一眼状态
python3 jobctl.py wait   li-kali $JOB --timeout 1800
#   有界等待：状态变化即打印；任务终结按成败返回 0/1；
#   到上限返回 2 并如实报告当前状态——不再有无界 sleep。
python3 jobctl.py log    li-kali $JOB --tail 50
python3 jobctl.py cancel li-kali $JOB
```

## 纪律

- 长任务一律走 agentd 投递，不再临时拼 nohup/schtasks+sleep 轮询
  （计划任务通道 `../Invoke-DevTask.ps1` 保留为 agentd 不可用时的
  兜底，以及拉起 agentd 本身的一次性手段）。
- `cmd` 必须是 argv 数组，不拼 shell 字符串（防注入与引号地狱）。
- 交付判读只认 `status.json` 的终态 + 退出码，日志为辅。
