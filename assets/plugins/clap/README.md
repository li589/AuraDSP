# assets/plugins/clap — 随包 CLAP 插件

> 本目录存放随 AuraDSP 分发的第三方 CLAP 插件二进制（当前：LSP 1.2.35）。
> 大二进制**不进 git**（`.gitignore` 排除 `*.clap`），走资源包 Release 分发。

## 命名规范（2026-11-29 owner 裁定）

```
lsp-plugins-clap-{platform}.clap
```

| 平台 | 文件名 | 来源产物 | 体积 |
|---|---|---|---|
| Windows x64 | `lsp-plugins-clap-win.clap` | `lsp-plugins-clap.dll` | ~15 MB |
| Linux x64 | `lsp-plugins-clap-linux.clap` | `lsp-plugins-clap.so` | ~14 MB |
| macOS | `lsp-plugins-clap-macos.clap`（预留） | 待编译 | — |

**为什么各平台都用 `.clap` 扩展名**：宿主 CLAP 驱动按扩展名识别
（`engine/plugins/formats/clap/clap_driver.cpp:27` 只认 `.clap`），Linux 不能用
`.so`、Windows 不能用 `.dll`，否则扫描不到。平台差异体现在**文件名中的
`{platform}` 段**，而非扩展名。

## 平台路由

引擎按进程位数加载对应 bundle（`build/lsp-build` 构建脚本负责产出）。
安装包按目标平台只内置对应那份；资源包（full）可含全部平台，由安装器按
平台挑选（见 `installer/packkit/resources.py`）。

## 含量与加载

- 每份 bundle 含 LSP 全部 **48 插件系列 / 198 变体**。
- 宿主默认快扫只显示 1 条 `lsp-plugins` 聚合项；需在插件页勾选**深度遍历**
  重扫才展开 198 项（见规划文档 §12）。
- Windows bundle 已静态链接 winpthread，**零 MSYS2 运行库依赖**（§11）。
- 许可证 LGPLv3：随包附 `COPYING`(GPLv3) + `COPYING.LESSER`(LGPLv3)，
  上游 https://github.com/lsp-plugins/lsp-plugins v1.2.35。
