# assets/ — 运行声学资源（原 resource/，P3b 改名）

> 布局：`convolver/`（IR 脉冲）+ `ddc/`（VDC 耳机校正）+ `liveprog/`（EEL2 脚本）
> + `plugins/`（随包插件：`clap/` 已就位 LSP Plugins 全量 CLAP bundle
> `lsp-plugins-clap-{win,linux}.clap`（大二进制不进 git、走资源包分发）
> 及 GPL/LGPL 许可证文本与 `THIRD_PARTY_NOTICES.md`；`vst2/`、`vst3/`
> 仍为空占位目录）
> + `manifest.json`（1MB，清单位级别盘点，版本化）。
> 工具：`tools/themes/resource_pipeline/clean_and_organize.py`（盘点入库）+
> `tools/themes/resource_pipeline/build_packages.py`（分级打包 + 沙箱覆盖演练；
> 经 `python tools/run.py res-build` 调用）。

## 命名冻结（改前三思）

- `.irs` / `.vdc` 大二进制不进 git（`.gitignore`），走 release 附件；
  `.eel` + `manifest.json` 体积极小，正常版本化。
- 分发 zip 名（`auradsp-resource-*.zip`、插件独立包
  `auradsp-plugins-{win,linux}-x64.zip`，2026-11-30 LSP-3 裁定登记）、
  `dist/resources`、`user_data/` 下的
  `resource_preferences.json` 文件名**一律不动**——只搬源码目录，不管安装侧命名
  （P3b 决策，已验证管线自测全绿）。
