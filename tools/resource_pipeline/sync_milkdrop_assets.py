#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把仓库级 MilkDrop 脚本镜像到 Flutter 资源目录。

开发源只有一处：`assets/milkdrop/`（含子目录分类，≤2 级）。
Flutter 只能打包包内 `assets/` 下的文件，所以构建前必须镜像一份到
`app/auradsp_app/assets/milkdrop/`。此前两边各存一份，改动只落一边就会
出现"开发目录有、包里没有"的漂移。

用法：
    python tools/resource_pipeline/sync_milkdrop_assets.py           # 镜像
    python tools/resource_pipeline/sync_milkdrop_assets.py --check   # 只核对

`--check` 在 CI/构建脚本里用：有差异就返回 1，不写盘。
"""
from __future__ import annotations

import argparse
import filecmp
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "assets" / "milkdrop"
DST = ROOT / "app" / "auradsp_app" / "assets" / "milkdrop"
EXTS = (".milk", ".milkdrop")


def collect(root: Path) -> dict[str, Path]:
    """相对路径 -> 绝对路径，只收脚本文件，保留子目录结构。"""
    found: dict[str, Path] = {}
    if not root.is_dir():
        return found
    for path in root.rglob("*"):
        if path.is_file() and path.suffix.lower() in EXTS:
            found[path.relative_to(root).as_posix()] = path
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true",
                        help="只核对不写盘：有差异返回 1")
    args = parser.parse_args()

    src = collect(SRC)
    dst = collect(DST)
    if not src:
        print(f"[milkdrop-sync] 源目录为空或不存在: {SRC}")
        return 1

    added = sorted(set(src) - set(dst))
    removed = sorted(set(dst) - set(src))
    changed = sorted(
        rel for rel in set(src) & set(dst)
        if not filecmp.cmp(src[rel], dst[rel], shallow=False)
    )

    if not (added or removed or changed):
        print(f"[milkdrop-sync] 已同步（{len(src)} 个脚本）")
        return 0

    for rel in added:
        print(f"  + {rel}")
    for rel in changed:
        print(f"  ~ {rel}")
    for rel in removed:
        print(f"  - {rel}")

    if args.check:
        print(f"[milkdrop-sync] 存在差异: +{len(added)} ~{len(changed)} -{len(removed)}")
        return 1

    DST.mkdir(parents=True, exist_ok=True)
    for rel in added + changed:
        out = DST / rel
        out.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src[rel], out)
    for rel in removed:
        (DST / rel).unlink()

    # 清掉镜像侧留下的空目录，避免 flutter 打包时报空资产目录。
    for path in sorted(DST.rglob("*"), key=lambda p: len(p.parts), reverse=True):
        if path.is_dir() and not any(path.iterdir()):
            path.rmdir()

    print(f"[milkdrop-sync] 完成: +{len(added)} ~{len(changed)} -{len(removed)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
