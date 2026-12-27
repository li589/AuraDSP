# Linux 便携包（tar.gz 形态）

AppImage 的等价补充形态，面向无 FUSE 环境与服务器场景：
解压得到 `AuraDSP-Linux-x64/`，运行其中 `./auradsp` 即启动
（bundle 原样 + 启动脚本 + 包内 README）。

构建：`installer/packkit/linux/portable.py`（经 `pack.sh` → `pack.py` → `packkit.linux.cli` 调用；旧 `build_portable.sh` 已于 2026-12-27 删除），产出
`dist/AuraDSP-Linux-x64-v<ver>.tar.gz`。包内说明见
`README.portable.md`（会打进压缩包根目录）。
