# AuraDSP Discussions 首帖（可直接粘贴到 GitHub）

> **用法**：GitHub 新建 discussion 时，把「标题」填到 Add a title，
> 「正文」整段贴到 Add a body，分类选 **📣 Announcements**。
>
> 内容依据 `main` 最新状态（README + 版本线与发行规范）撰写。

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
把系统级音频链路接管下来做实时 DSP。

界面与引擎之间只有一层 **C ABI**（`engine/auradsp_engine.h`）：UI 不感知引擎形态，
也不感知引擎跑在哪个进程里。同一套界面因此能驱动桌面 DLL、Android APK 内置引擎、
以及系统级挂载的 HAL 引擎。

> AuraDSP is a cross-platform **system-wide audio effects system**: one Flutter UI
> over a family of self-built C++ engines, communicating across a single C ABI boundary.

- 仓库：https://github.com/li589/AuraDSP
- 许可证：**GNU GPL v3.0**

---

## ✨ 能做什么

- **自研 DSP 链** —— 一组自研效果 TU（低音、激励、滤波、门限、响度、空间、心理声学等）
  + 12 级经典算法链（可重排序）+ 卷积 / DDC / EEL2 可编程脚本
- **真插件宿主** —— VST3 / CLAP / VST2 三格式，4 槽 × 5 级插入；32 位插件自动经位桥隔离
- **多声道全链** —— 2 / 4 / 6 / 8 声道从采集、处理到输出全程贯通
- **系统级集成** —— 自研虚拟声卡（Windows WaveRT / Linux 内核驱动）、系统 APO、Voicemeeter 回调桥
- **可视化** —— MilkDrop（projectM）视效引擎

---

## 📦 发行计划

首个正式版 **v0.1.0**：**Android / Linux / Windows 三平台同时发布**，只从 `main` 构建。

| 平台 | 形态 |
| :--- | :--- |
| **Android** | Rootless（普通独占 / Shizuku / 系统全局）· Root（Magisk / KernelSU 模块） |
| **Linux** | Debian / Ubuntu 系（deb + 驱动 deb + AppImage + tar.gz） |
| **Windows** | 10 / 11 桌面（WASAPI / AuraVAIO / Voicemeeter / ASIO） |

此外还有**两条独立的版本线**：

| 产品线 | 首版 | 说明 |
| :--- | :--- | :--- |
| **主线 App** | `0.1.0` | 三平台共用一个版本号，任一平台发布则整体提升 |
| **Root 模块** | `0.1.0` | 系统级挂载引擎的独立包，**通常与 App 同版本**，预发布用 `-rc1` / `-rc2` |
| **资源包** | `0.0.1` | 完全独立：IR 脉冲 / DDC 校正 / EEL2 脚本 / MilkDrop 预设 / 编译的开源 CLAP 插件 |

> 资源包的 `0.0.1` 是第一版内容资产线，与 App 版本无关；
> 后续会陆续加入项目自写的 EEL2 脚本、MilkDrop 预设与自编译插件。

> ⚠️ **v0.1.0 尚未发布。** 发布时会在 **Releases** 页面提供下载，本区同步公告。

---

## 💬 讨论区用来做什么

| 适合发在这里 | 请改发 **Issues** |
| :--- | :--- |
| 💡 功能想法、使用场景 | 🐛 可复现的 Bug（附版本、平台、复现步骤、日志） |
| ❓ 使用疑问、配置求助 | 🔧 明确的缺陷、崩溃、性能异常 |
| 🎛️ 分享你的预设 / 脚本 / 链路配置 | 📋 具体的改进请求 |
| 🗣️ 关于 DSP、音频架构的一般讨论 | |

**一句话**：能复现的缺陷 → **Issues**；开放的讨论 → **这里**。

提问前建议先搜一下已有讨论，很多问题可能已经有人问过。

---

## 📖 值得先读的文档

- **[`README.md`](https://github.com/li589/AuraDSP/blob/main/README.md)** —— 项目全貌、特性、从源码构建
- **[`AGENT.md`](https://github.com/li589/AuraDSP/blob/main/AGENT.md)** —— 工程规范与开发约定（想贡献代码务必读）
- **[`docs/`](https://github.com/li589/AuraDSP/tree/main/docs)** —— 架构设计、版本规范、执行计划

### 三条贯穿全仓的硬约束

贡献代码前请务必知道：

1. **C ABI 是唯一边界** —— UI 只能经 `engine/auradsp_engine.h` 与引擎通信，
   符号对齐由脚本门禁强制检查。
2. **实时线程绝对禁区** —— 音频回调内**不分配内存、不加锁、不做 IO**；
   控制侧改动走影子快照 + 块边界原子换指针。
3. **数据驱动，禁止硬置入** —— 参数、预设、效果注册表以引擎参数表 /
   `graph.effects` / JSON 资产为唯一真源。

---

## 🤝 参与贡献

- 提 PR 前请先读 `AGENT.md`，并开 Issue 说明你想做什么，避免重复劳动。
- 本项目以 **GPL-3.0** 开源。引入第三方代码必须登记来源与许可证
  （见 `source/ORIGIN.md` 机制）；与 GPL-3.0 不兼容者**仅可参考，不得并入**。
- 提交前请确认本地门禁通过：`python tools/run.py gate all`。
- 请遵守 [GitHub 社区准则](https://docs.github.com/site-policy/github-terms/github-community-guidelines)。

---

## 💬 来打个招呼吧

第一次来的朋友，**在下面留言介绍一下自己**：

- 你在哪个平台用（**Android / Linux / Windows**）？
- 想用 AuraDSP 解决什么问题 —— 音乐制作、游戏音效、系统全局美化、还是别的？
- 最期待哪个功能？

很高兴见到你 🎧
