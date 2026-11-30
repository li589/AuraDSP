# lsp-plugins modules 插件审理报告

> 审理日期：2026-11-29 · 对象：`source/lsp-plugins/modules/`（lsp-plugins 1.2.35，master@2df6eea0）
> 定位：**只读参考快照**（见 `source/ORIGIN.md`），LGPL-3.0+，不得就地修改/升级、不得并入 GPL-3.0 主库（除非保留 LGPL 合规）。
> 数据来源：各模块 `README.md`、`dependencies.mk`、`plugins.mk`、`modules.mk`、`res/main/i18n/default/bundles.json`、`src/main/meta/*.cpp` 实读。

---

## 0. 本次同步完成的清理

- 删除冗余归档 `source/lsp-plugins/release/lsp-plugins-src-1.2.35.tar.gz`（78,369,996 B ≈ 74.7 MiB）。
  - 理由：同级已有解压目录 `lsp-plugins-src-1.2.35/` 与 `modules/`，压缩包为重复内容。
  - `release/` 现仅保留 `lsp-plugins-doc-1.2.35.7z`（文档包）与已解压源码目录。

---

## 1. 总览

`modules/` 下共 **66 个子模块**，分两类：

| 类别 | 数量 | 说明 |
|---|---|---|
| 功能插件（`lsp-plugins-*` 除 shared） | **48** | 每个即一种效果器系列，含 mono/stereo/LR/MS、SC 等变体 |
| 基础设施库/框架 | **18** | DSP、UI 工具包、运行时、3D 后端、插件框架、测试框架等 |

架构分三层：**48 个插件 → lsp-plugin-fw / lsp-plugins-shared → lsp-dsp-lib 等基础库 → 平台系统库**。
每个插件自身只实现 DSP 处理 + UI，参数系统、格式封装、公共元信息全部依赖共享库。48/48 插件统一依赖 `lsp-plugin-fw` 与 `lsp-plugins-shared`。

代码规模：基础库约 43.2 万行（runtime 97k、tk 81k、dsp-lib 63k、dsp-units 48k、ws 35k、lltl 11k、plugin-fw 70k 等）；48 个插件核心源码合计约 11 万行。

---

## 2. 支持平台

| 维度 | 结论 |
|---|---|
| 操作系统 | GNU/Linux、FreeBSD、Windows（最低 Vista）、macOS |
| CPU 架构 | x86_64 / i586（全平台 F）；aarch64（Linux F、macOS/BSD 实验 E）；armv6/v7（Linux/BSD E）；LoongArch / RISC-V / ppc64 / s390x（Linux 可编译 C，正确性未验证） |
| Windows 后端 | Direct2D + DirectWrite + OpenGL(WGL)，无 standalone |
| Linux/BSD 后端 | Cairo + X11 + GLX + JACK/PipeWire + GStreamer |
| macOS 后端 | Cocoa + AudioToolbox + CoreFoundation + Cairo |
| 已知限制 | **不支持 Wayland**（需 XWayland）；GStreamer 下 MIDI 支持不完整；macOS 需 ad-hoc 重签名（lipo 合并后） |

图例：F 完整支持 / C 可编译未充分验证 / E 实验性 / U 未知 / N 不支持。

---

## 3. 插件格式

统一 `DEFAULT_FEATURES = clap doc ladspa lv2 ui vst2 vst3`，Linux/BSD 额外 `standalone gst xdg jack pipewire`。

| 格式 | 支持度 | 备注 |
|---|---|---|
| CLAP | 完整 | 唯一支持 Wayland 的格式（需宿主配合） |
| LV2 | 完整 | |
| VST2 / LinuxVST | 完整 | 安装目录名需含 `lsp-plugins` 字样 |
| VST3 | 完整 |  macOS 签名问题见上 |
| LADSPA | 部分 | 使用 MIDI 或文件加载的插件不支持（格式限制） |
| GStreamer | 实验 | Linux/BSD 专属 |
| Standalone | — | 仅 Linux/BSD，Dummy + JACK 双后端，无 Windows |

构建：GNU Make（macOS/BSD 用 gmake）；`make config && make fetch && make && make install`。可选 feature（asan/debug/profile/strict/test/trace/devel/crosscompile）。

---

## 4. 48 个功能插件逐项审理

变体命名规律：`_mono / _stereo / _lr / _ms`（声道处理形态），`sc_` 前缀 = 带 Sidechain（侧链），`_xN` = 多实例/多通道版本，`_do` = 双精度输出。

### 4.1 动态处理类（16）

| 模块 | 功能 | 变体数 | 核心代码行 |
|---|---|---|---|
| ab-tester | A/B 多版本 Blind 对比测试 | 6 | 1,398 |
| autogain | 自动增益控制（AGC） | 4 | 1,487 |
| clipper | 硬/软削波 | 2 | 1,805 |
| compressor | 压缩器（前/后压缩、并行、SC） | 8 | 2,171 |
| deesser | 去嘶（齿音消除） | 4 | 2,447 |
| dyna-processor | 动态处理器（压缩+扩展一体） | 8 | 2,257 |
| expander | 扩展器 | 8 | 2,018 |
| gate | 噪声门 | 8 | 2,050 |
| gott-compressor | 多段 GOTT 压缩 | 8 | 3,340 |
| limiter | 限幅器（Lookahead） | 4 | 1,678 |
| loud-comp | 响度补偿 | 2 | 1,407 |
| mb-clipper | 多段削波 | 2 | 3,801 |
| mb-compressor | 多段压缩 | 8 | 3,861 |
| mb-dyna-processor | 多段动态处理 | 8 | 3,887 |
| mb-expander | 多段扩展 | 8 | 3,774 |
| mb-gate | 多段噪声门 | 8 | 3,776 |

### 4.2 滤波与均衡类（9）

| 模块 | 功能 | 变体数 | 核心代码行 |
|---|---|---|---|
| crossover | 多比分频器（2~8 路） | 4 | 2,321 |
| filter | 参数化滤波器 | 2 | 1,885 |
| graph-equalizer | 图示均衡器（16/32 段） | 8 | 2,322 |
| mb-limiter | 多段限幅 | 4 | 3,257 |
| mb-ringmod-sc | 多段环形调制侧链 | 2 | 2,458 |
| para-equalizer | 参数均衡器（8/16/32 段） | 12 | 4,876 |
| phaser | 移相 | 2 | 1,633 |
| ringmod-sc | 环形调制侧链 | 2 | 1,390 |
| surge-filter | 浪涌/共振滤波器 | 2 | 898 |

### 4.3 延迟、混响、调制类（9）

| 模块 | 功能 | 变体数 | 核心代码行 |
|---|---|---|---|
| art-delay | 艺术化延迟 | 2 | 1,622 |
| beat-breather | 节拍呼吸（节奏门控效果） | 2 | 2,397 |
| chorus | 合唱 | 2 | 1,837 |
| comp-delay | 补偿延迟 | 3 | 721 |
| flanger | 镶边 | 2 | 1,354 |
| impulse-reverb | 脉冲响应混响（卷积） | 2 | 1,762 |
| slap-delay | 拍击回声延迟 | 2 | 1,282 |
| room-builder | 房间声学建模（生成 IR） | 2 | 3,768 |
| impulse-responses | 脉冲响应处理/IR 工具 | 2 | 1,512 |

### 4.4 分析测量类（8）

| 模块 | 功能 | 变体数 | 核心代码行 |
|---|---|---|---|
| latency-meter | 延迟测量 | 1 | 385 |
| matcher | 频响匹配器 | 4 | 4,215 |
| oscilloscope | 示波器（1/2/4 通道） | 3 | 2,046 |
| phase-detector | 相位检测（相关性表） | 1 | 788 |
| profiler | 信号剖面分析 | 2 | 1,595 |
| referencer | 参考信号对比 | 2 | 4,543 |
| spectrum-analyzer | 频谱分析仪（1~16 通道） | 6 | 2,822 |
| trigger | 触发器（音频/MIDI） | 4 | 2,969 |

### 4.5 信号工具与生成类（6）

| 模块 | 功能 | 变体数 | 核心代码行 |
|---|---|---|---|
| mixer | 多轨混音器（4/8/16） | 6 | 1,464 |
| noise-generator | 噪声发生器（1/2/4 通道） | 3 | 1,486 |
| oscillator | 振荡器 | 1 | 669 |
| sampler | 采样器/多重采样器（12/24/48 区） | 8 | 6,744 |
| send | 共享内存跨插件信号发送端 | 2 | 455 |
| return | 共享内存跨插件信号接收端 | 2 | 511 |

> 注：4.1（16）+ 4.2（9）+ 4.3（9）+ 4.4（8）+ 4.5（6）= 48 个功能插件，全部覆盖。分类按主导用途归并，个别插件（如 trigger、matcher、room-builder）兼具测量/工具属性。

---

## 5. 基础设施库/框架（18）

| 模块 | 角色 | 代码行 |
|---|---|---|
| lsp-runtime-lib | 运行时：文件/IPC/线程/对象系统 | 96,937 |
| lsp-tk-lib | 图形控件工具包 | 81,084 |
| lsp-plugin-fw | **插件框架**（格式封装、参数、UI 绑定） | 69,759 |
| lsp-dsp-lib | **DSP 算法库**（SIMD 优化） | 63,064 |
| lsp-dsp-units | C++ DSP 单元封装 | 47,916 |
| lsp-ws-lib | 窗口系统抽象（X11/Win32/Cocoa） | 34,902 |
| lsp-lltl-lib | 低层模板库 | 11,072 |
| lsp-3rd-party | 第三方头文件集 | ~69 |
| lsp-common-lib | 通用工具 | 3,933 |
| lsp-audio-iface | 音频后端抽象接口 | 96 |
| lsp-audio-jack-lib | JACK 后端 | 1,050 |
| lsp-audio-pipewire-lib | PipeWire 后端 | 4,642 |
| lsp-r3d-base-lib / r3d-iface / r3d-glx-lib / r3d-wgl-lib | 3D 渲染后端（GLX/WGL） | 322 / 187 / 1,116 / 1,023 |
| lsp-plugins-shared | 插件公共元信息/开发者 | 81 |
| lsp-test-fw | 测试框架（utest/ptest/mtest） | 3,785 |

---

## 6. 编译依赖

**公共依赖（所有模块）**：`LSP_3RD_PARTY / LSP_COMMON_LIB / LSP_AUDIO_IFACE / LSP_DSP_LIB / LSP_DSP_UNITS / LSP_LLTL_LIB / LSP_PLUGIN_FW / LSP_PLUGINS_SHARED / LSP_R3D_BASE_LIB / LSP_R3D_IFACE / LSP_RUNTIME_LIB / LSP_TK_LIB / LSP_WS_LIB`；测试依赖 `LSP_TEST_FW`。

**按平台追加的系统库**：

| 平台 | 系统库/框架 |
|---|---|
| Linux | cairo, dl, fontconfig, freetype, gl, gstreamer-audio-1.0, jack, libpipewire-0.3, pthread, rt, sndfile, x11, xrandr + LSP 音频/3D 后端 |
| FreeBSD | 同上 + libiconv |
| Windows | d2d1, dwrite, gdi32, mpr, msacm32, ole32, opengl32, shlwapi, uuid, windowscodecs, winmm + LSP_R3D_WGL_LIB |
| macOS | AudioToolbox, Cocoa, CoreFoundation, cairo, fontconfig, freetype, iconv |

**构建工具链**：gcc ≥ 4.7 或 clang ≥ 10；GNU Make ≥ 4.2（Windows）；PHP ≥ 5.5.14（文档生成）；Linux 还需 glibc ≥ 2.19、libsndfile ≥ 1.0.25、libcairo ≥ 1.14、libfreetype ≥ 2.10。

---

## 7. 对本项目的参考价值与红线

- **价值**：lsp-plugins 是 DSP 算法与跨格式插件架构的高质量 LGPL 参考。动态处理器（压缩/门/扩展/限幅）、参数均衡、图示均衡、频谱分析、卷积混响等实现可作 AuraDSP 自研效果 TU 升级的算法对照。
- **红线**（2026-11-29 修订，原第 2 条表述有误，已纠正）：
  1. `source/` 为只读快照，禁止就地修改或提交嵌套 `.git`；
  2. **LGPLv3 与 GPLv3 兼容**（LGPLv3 = GPLv3 + 额外许可；GPLv3 第 7 节允许剥离额外许可转回 GPLv3）。LGPL 组件可合法进入 GPLv3 工程，静态链接与随包二进制分发均可——义务重心不是"能否用"，而是"分发时是否履行 LGPL 义务"（见第 8 节）；
  3. 借鉴源码须保留上游版权/许可声明，并使整体按 GPLv3 分发；
  4. **真正不可随包发行的禁区**：All Rights Reserved（ViPER DSP、LiveprogIDE）、AGPL-3.0（FxSound）、MS-PL（Virtual-Audio-Driver）、专有 SDK（vstsdk 2.4、无 LICENSE 的参考）。**LGPL 系不属于禁区**。依据 `CLAUDE.md` §4/§5、`AGENT.md` §3.7。

---

## 8. 随包插件二进制发行的合规判断（2026-11-29 追加）

**问题**：把 lsp-plugins 编译后的插件二进制放进 `assets/plugins/{clap,vst3,lv2}`，当作软件的"资源"随 AuraDSP 发行，是否可行？

### 8.1 结论

**可行**。GPLv3 主程序分发 LGPLv3 组件在许可证上完全兼容；插件作为独立二进制由宿主动态加载，是 LGPL 体系下最容易合规的形态之一。但"叫它资源"并不免除 LGPL 义务——义务由"是否分发了受 LGPL 保护的二进制"触发，与目录、命名、是否参与核心处理无关。

### 8.2 两种技术形态的义务差异

| 形态 | LGPL 定性 | 义务 |
|---|---|---|
| 静态链接进 `auradsp_engine` | Combined Work | 重：提供 Minimal Corresponding Source + 可 relink 目标码 |
| 独立插件二进制经宿主 API 加载（本方案） | 接近独立作品聚合 | 轻：随包许可证文本 + 源码可得 + 允许用户修改/替换 |

### 8.3 必须履行的 LGPL 分发要件

1. 随发行包附带许可证全文：`COPYING`（GPLv3）+ `COPYING.LESSER`（LGPLv3）；
2. 提供 Corresponding Source 获取途径：标注版本 1.2.35 与上游 GitHub 地址，或随包附源码/源码包；
3. 保留版权与许可声明，不剥离插件 about/license 信息；
4. 不施加额外限制：允许用户修改、替换、逆向调试这些插件；
5. 若修改了上游源码，公开对应改动源码（LGPL §2/§6）；未修改则用官方 release 或原样编译，最省事。

### 8.4 发行前的实际注意点

1. **格式选择**：只发 VST3 / CLAP / LV2；**不要发 VST2**（Steinberg 授权灰色，且 AuraDSP 的 VST2 仅为净室头）。
2. **传递依赖**：lsp-plugins 二进制链接 libsndfile（LGPL/GPL）、cairo（LGPL）、freetype（FTL/GPLv2）、libGL/Mesa（MIT）等，各自许可证文本需一并随包。
3. **体积**：LSP 全套插件编译产物较大，可只挑需要的系列（如动态处理器、均衡器）打包，避免发行包膨胀。
4. **构建来源**：用官方 release 1.2.35 源码原样编译并记录构建参数，避免引入不明来源二进制。

### 8.5 与主库禁区参考的对比

| 参考 | 许可证 | 二进制随包发行 |
|---|---|---|
| **lsp-plugins** | LGPL-3.0+ | ✅ 可，履行 §8.3 义务即可 |
| ViPER DSP / LiveprogIDE | All Rights Reserved | ❌ 禁 |
| FxSound | AGPL-3.0 | ❌ 禁（网络条款与 GPLv3 冲突） |
| Virtual-Audio-Driver | MS-PL | ❌ 禁 |
| vstsdk 2.4 / 无 LICENSE 参考 | 专有 / 保留权利 | ❌ 禁 |

> 本报告为工程合规分析，非正式法律意见；正式发行前建议就打包清单做法务确认。
