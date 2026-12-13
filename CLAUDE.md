# CLAUDE.md — Claude Code 入口指针

> **本项目的自有规范以 [AGENT.md](AGENT.md) 为单一真相源**（owner
> 裁定 2026-12-09）。本文件过去维护的英文版总览/命令/约束与 AGENT.md
> 大量重复且已漂移，现只保留入口指针与冷启动最低安全须知；动手前
> 请先读 AGENT.md 对应章节。`AGENTS.md` 只含 AOCI 机器认知区块。

## 先读 AGENT.md

| 你要找的 | 去 AGENT.md |
|---|---|
| 项目全貌、技术栈、路径易错点 | §1 |
| 目录职责与约束 | §2 |
| RT-Safe / 效果登记 / UI / 测试铁律 | §3.1–§3.5 |
| 分支策略（feature/linux → dev → main） | §3.6 |
| 疑难问题与开源借用（source/ 纪律、许可红线） | §3.7 |
| AOCI + CodeGraph 代码认知规矩与子代理委派边界 | §3.8 |
| 门禁宿主与远程长任务（agentd）教训 | §3.9 |
| 审查条目完成标注（已修复 / 复核已完成，带日期贴标题下） | §3.10 |
| 常用命令速查 | §4 |

## 冷启动最低安全须知（细节以 AGENT.md 为准）

- **AuraDSP**：跨平台全局音频效果系统（C++20 引擎 + Flutter UI）。
- **音频线程绝对禁区**：零分配、零锁、零系统调用（AGENT.md §3.1）。
- Flutter 构建必须带 `--no-tree-shake-icons`，漏了图标静默变空白。
- Linux 代码只在 `feature/linux` 分支；单向合并 dev → main，
  不得直连 main。
- `source/` 只读参考：剥嵌套 .git、登记 ORIGIN.md、GPL-3.0
  不兼容许可只读不并入。
- 远程长任务走 `tools/remote/agentd/`（jobctl 投递），不拼
  nohup + sleep 轮询。
