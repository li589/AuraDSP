# AuraDSP Discussions 首帖（可直接粘贴到 GitHub）

> 用法：GitHub 新建 discussion 时，把 **标题** 填到 Add a title，
> **正文**（第一条分隔线以下）整段贴到 Add a body。分类选 **📣 Announcements**。

---

## 标题

```
欢迎来到 AuraDSP 讨论区 · Welcome to AuraDSP Discussions
```

---

## 正文

## 👋 欢迎 / Welcome

这里是 **AuraDSP** 的社区讨论区。

AuraDSP 是一个**跨平台全局音频效果系统** —— 一套 Flutter 界面 + 一族自研引擎，
把系统级音频链路接管下来做实时 DSP。UI 与引擎之间只有一层 C ABI，
界面不感知引擎形态，也不感知引擎跑在哪个进程里。

> AuraDSP is a cross-platform **system-wide audio effects system**: one Flutter UI
> over a family of self-built engines, all communication across a single C ABI boundary.

- 仓库：https://github.com/li589/AuraDSP
- 许可证：**GNU GPL v3.0**

---

## 📦 发行计划

首个正式版 **v0.1.0**，**Android / Linux / Windows 三平台同时发布**：

| 平台 | 形态 |
| :--- | :--- |
| **Android** | Rootless（普通独占 / Shizuku / 系统全局）· Root（Magisk / KernelSU 模块） |
| **Linux** | Debian / Ubuntu 系（deb + AppImage + tar.gz） |
| **Windows** | 10 / 11 桌面（WASAPI / AuraVAIO / Voicemeeter / ASIO） |

除此之外还有两条独立的版本线：

- **Root 模块**（Magisk / KernelSU）—— 系统级挂载引擎，通常与 App 同版本，
  预发布用 `-rc1` / `-rc2` 后缀。
- **资源包** —— 内容资产（IR 脉冲、DDC 校正、EEL2 脚本、MilkDrop 预设、
  编译的开源 CLAP 插件），完全独立于 App 版本。

> ⚠️ **v0.1.0 尚未发布。** 发布时会在仓库的 **Releases** 页面提供下载，
> 本区会同步发一条公告。

---

## 💬 讨论区用来做什么

| 适合发在这里 | 请改发 **Issues** |
| :--- | :--- |
| 💡 功能想法、使用场景 | 🐛 可复现的 Bug（请附版本、平台、复现步骤） |
| ❓ 使用疑问、配置求助 | 🔧 明确的缺陷或崩溃 |
| 🎛️ 分享你的预设 / 脚本 / 链路配置 | 📋 具体的改进请求 |
| 🗣️ 关于 DSP、音频架构的一般讨论 | |

**一句话**：能复现的缺陷 → Issues；开放的讨论 → 这里。

---

## 📖 提问前先看

- **[`README.md`](https://github.com/li589/AuraDSP/blob/main/README.md)** —— 项目全貌、特性、快速开始
- **[`AGENT.md`](https://github.com/li589/AuraDSP/blob/main/AGENT.md)** —— 工程规范与开发约定（对想贡献代码的人很重要）
- **[`docs/`](https://github.com/li589/AuraDSP/tree/main/docs)** —— 架构设计与规划文档

> 链接指向默认分支 `main`。开发中的内容（如三平台发行规范）可能先在
> `feature/linux` / `dev` 上，发布后合入 `main`。

三条贯穿全仓的硬约束，贡献代码前务必知道：

1. **C ABI 是唯一边界** —— UI 只能经 `engine/auradsp_engine.h` 与引擎通信。
2. **RT 线程绝对禁区** —— 音频回调内不分配、不加锁、不做 IO。
3. **数据驱动，禁止硬置入** —— 参数、预设、效果注册表以引擎参数表 / JSON 资产为真源。

---

## 🤝 参与贡献

- 提 PR 前请先读 `AGENT.md`，并在 Issue 里说明你想做什么。
- 本项目为 **GPL-3.0**；引入第三方代码需登记来源与许可证，
  与 GPL-3.0 不兼容者仅可参考、不得并入。
- 请遵守 [GitHub 社区准则](https://docs.github.com/site-policy/github-terms/github-community-guidelines)。

---

## 💬 来打个招呼吧

如果你是第一次来，**在下面留言介绍一下自己**：

- 你用什么平台（Android / Linux / Windows）？
- 想用 AuraDSP 解决什么问题（音乐制作？游戏音效？系统全局美化？）
- 有什么期待的功能？

很高兴见到你 🎧
