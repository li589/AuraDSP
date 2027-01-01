#!/usr/bin/env python3
"""sync_artifacts.py — 产物一键同步/覆盖（跨平台，S4）。

取代原 PowerShell 实现（tools/build/windows/sync_artifacts.ps1，现降为 thin
wrapper 转发到本脚本）。语义与 PS1 版严格一致：

  把真源二进制传播到各消费端：
    Windows 真源（--config 选 Release/Debug）：
      core/desktop/windows/out/<Config>        auradsp_engine.dll +
                                              auradsp_plugin_host.exe
      core/desktop/windows-drivers/out/<Config> auravm/auraasio/
                                              auravaio_bridge.dll
    Windows 消费端：
      test/、app/auradsp_app/build/windows/x64/runner/<Config>、
      dist/AuraDSP-Windows-x64，外加一条专用拷贝
      engine.dll -> windows-drivers/out/<Config>（驱动工具同目录加载）
    Linux 真源（--config 选 Release/Debug）：
      core/desktop/linux/out/<Config>          libauradsp_engine.so
      build/projectm-bridge-linux             auradsp_projectm_bridge.so
      build/projectm-sdk/linux-x64/install/lib libprojectM-4.so.4
      （projectM 桥/SDK 恒为 vendor 同源 Release 构建，不随 --config 变）
    Linux 消费端：
      test/、app/auradsp_app/build/linux/x64/<release|debug>/bundle/lib、
      dist/AuraDSP-Linux-x64
      （dist 目录为 bundle 布局时，二进制同步进其 lib/ 子目录，
      与 app 的引擎/宿主搜索路径一致；平铺目录则仍落根目录。）

  行为（与 PS1 一致）：
    - 任一目标目录缺失或单文件拷贝失败 => 警告并跳过，不中断其余
    - 源文件缺失 => 跳过该文件，不中断
    - 本脚本不编译；编译归各平台 build 脚本
    - 分发目录存在时刷新 build-info.txt（版本 / 提交 / 哈希清单，
      tools/gates/dist_manifest.py）；--what-if 不写任何文件
    - --pack-zip 在同步后重打包 dist 绿色包 zip（默认关；正式 zip
      归 build_windows.ps1 Step6 / 各平台打包流程所有）

退出码：0 = 全部到位；2 = 有跳过项（需回看警告）。

用法：
    python tools/build/sync_artifacts.py [--config Release|Debug] [--what-if] [--pack-zip]
"""

import argparse
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

# tools/build/sync_artifacts.py -> 上跳三层才是仓库根（T1 修正：原为
# tools/sync_artifacts.py 时是两层，迁移到 build/ 后未同步，导致所有目标
# 路径被解析到 tools/ 下）。
ROOT = Path(__file__).resolve().parent.parent.parent


def _normalize_config(value: str) -> str:
    mapping = {"release": "Release", "debug": "Debug"}
    key = str(value).strip().lower()
    if key not in mapping:
        raise argparse.ArgumentTypeError(
            f"不支持的构建配置: {value}（可选: Release, Debug）")
    return mapping[key]


def platform_layout(config: str = "Release"):
    """返回 (源文件 [(源目录, 文件名)], 目标目录列表, 专用拷贝
    (源, 目标) 或 None, dist 目录名)。

    `config` 选 Release/Debug 构建树；Debug 打包必须取 Debug 产物，
    不得静默回落 Release（RV27-C-01）。
    """
    cfg = _normalize_config(config)
    if sys.platform.startswith("win"):
        engine_src = ROOT / "core/desktop/windows/out" / cfg
        drivers_src = ROOT / "core/desktop/windows-drivers/out" / cfg
        sources = [
            (engine_src, "auradsp_engine.dll"),
            (engine_src, "plugin_host_x64.exe"),
            (engine_src, "plugin_host_x86.exe"),
            (drivers_src, "auravm_bridge.dll"),
            (drivers_src, "auraasio_bridge.dll"),
            (drivers_src, "auravaio_bridge.dll"),
            # PLG-57：ARM64 原生宿主为可选产物（x64 构建机通常未装 ARM64
            # 工具链）；缺失时按跳过项处理（rc=2），不阻塞 x64 分发。
            (engine_src, "plugin_host_arm64.exe"),
        ]
        targets = [
            # T1（2026-12-12 test 整理）：测试二进制集中到 test/binaries/<platform>/，
            # 不再散落在 test/ 根。engine_artifact.binary_candidates 会优先查这里。
            ROOT / "test" / "binaries" / "windows",
            ROOT / "app/auradsp_app/build/windows/x64/runner" / cfg,
            ROOT / "dist/AuraDSP-Windows-x64",
        ]
        dedicated = (engine_src / "auradsp_engine.dll",
                     drivers_src / "auradsp_engine.dll")
        return sources, targets, dedicated, "AuraDSP-Windows-x64"
    if sys.platform.startswith("linux"):
        engine_src = ROOT / "core/desktop/linux/out" / cfg
        sources = [
            (engine_src, "libauradsp_engine.so"),
            (engine_src, "plugin_host_x64"),
            (engine_src, "plugin_host_x86"),
            # projectM 桥与核心库（PM-LNX-1）：桥由 packkit/linux
            # 构建链独立产出于 build/projectm-bridge-linux，核心库
            # 取 SDK 安装份的 SONAME 名（源为符号链接，copy2 跟随
            # 落成真实文件，与 DT_NEEDED 一致）。发行强制 vendor 同源，
            # 恒为 Release 构建，不随 --config 切换。
            (ROOT / "build/projectm-bridge-linux",
             "auradsp_projectm_bridge.so"),
            (ROOT / "build/projectm-sdk/linux-x64/install/lib",
             "libprojectM-4.so.4"),
        ]
        bundle_cfg = "debug" if cfg == "Debug" else "release"
        targets = [
            # 同 Windows：测试二进制落 test/binaries/<platform>/
            ROOT / "test" / "binaries" / "linux",
            ROOT / "app/auradsp_app/build/linux/x64" / bundle_cfg / "bundle/lib",
            ROOT / "dist/AuraDSP-Linux-x64",
        ]
        return sources, targets, None, "AuraDSP-Linux-x64"
    raise SystemExit(f"unsupported platform: {sys.platform}")


def warn(msg):
    print(f"WARNING: {msg}")


def refresh_dist_manifest(dist_dir: Path) -> None:
    """分发目录存在时刷新 build-info.txt（产物的规范化，2026-11-05）。"""
    script = ROOT / "tools" / "gates" / "dist_manifest.py"
    if not dist_dir.is_dir() or not script.is_file():
        return
    print(f"\nRefreshing dist manifest: {dist_dir / 'build-info.txt'}")
    rc = subprocess.call([sys.executable, str(script),
                          "--dist-dir", str(dist_dir)])
    if rc != 0:
        warn(f"dist manifest generation failed (rc={rc}); "
             "binaries were synced, manifest is stale")


def main() -> int:
    ap = argparse.ArgumentParser(
        description="AuraDSP 产物同步（跨平台版 sync_artifacts）")
    ap.add_argument("--config", default="Release", type=_normalize_config,
                    help="构建配置（Release/Debug，默认 Release）")
    ap.add_argument("--what-if", action="store_true",
                    help="只打印计划，不写文件")
    ap.add_argument("--pack-zip", action="store_true",
                    help="同步后重打包 dist 绿色包 zip")
    args = ap.parse_args()

    sources, targets, dedicated, dist_name = platform_layout(args.config)

    print(f"ProjectRoot: {ROOT}")
    print(f"Config: {args.config}")
    print(f"Source files: {len(sources)} | Target endpoints: {len(targets)}")

    for src_dir, name in sources:
        p = src_dir / name
        if not p.exists():
            warn(f"Source missing (will skip): {p}")

    planned = ok = skipped = 0

    def copy_one(src: Path, dst: Path, label: str) -> None:
        nonlocal planned, ok, skipped
        planned += 1
        if not src.exists():
            skipped += 1
            warn(f"  skip (source missing): {label}")
            return
        try:
            if args.what_if:
                print(f"  [WhatIf] {src} -> {dst}")
            else:
                shutil.copy2(src, dst)
            ok += 1
            print(f"  OK  {label}")
        except OSError as e:
            skipped += 1
            warn(f"  copy failed (skip this file): {label} -> {e}")

    dist_dir = ROOT / "dist" / dist_name
    for tgt in targets:
        eff = tgt
        # Linux 的 dist 分发目录是 bundle 布局（auradsp_app + lib/）：
        # 引擎/宿主必须进 lib/ 才是 app 的实际搜索路径，落根目录
        # 只会留下一份永远不被加载的陈旧副本。
        if tgt == dist_dir and (tgt / "lib").is_dir():
            eff = tgt / "lib"
        print(f"\n--- Target: {eff}")
        # test/binaries/<platform>/ 可能是新建仓库里尚不存在的目录；
        # 其余目标（app runner、dist）不存在时跳过是既有政策，保持一致。
        if "binaries" in tgt.parts and not tgt.is_dir():
            if args.what_if:
                print(f"  [WhatIf] would create {tgt}")
            else:
                tgt.mkdir(parents=True, exist_ok=True)
                print(f"  created {tgt}")
        if not tgt.is_dir():
            planned += len(sources)
            skipped += len(sources)
            warn(f"Target dir missing, skip whole target: {tgt}")
            continue
        for src_dir, name in sources:
            copy_one(src_dir / name, eff / name, name)

    # 专用拷贝（Windows：engine -> drivers out；PS1 原注：2026-10-24 VM
    # 测试抓到这条拷贝静默停留在 ABI-1 旧版，真源已到 ABI 2）
    if dedicated is not None:
        src, dst = dedicated
        if src.exists() and dst.parent.is_dir():
            if args.what_if:
                planned += 1
                ok += 1
                print(f"  [WhatIf] {src} -> {dst}")
            else:
                copy_one(src, dst, "auradsp_engine.dll -> "
                                   f"windows-drivers/out/{args.config}")

    if not args.what_if:
        refresh_dist_manifest(ROOT / "dist" / dist_name)

    print("\n=== Sync result ===")
    print(f"Planned {planned} files | OK {ok} | Skipped {skipped}")

    if args.pack_zip and not args.what_if:
        folder = ROOT / "dist" / dist_name
        zip_path = ROOT / "dist" / f"{dist_name}.zip"
        if folder.is_dir():
            print(f"\nRe-packing release zip: {zip_path}")
            if zip_path.exists():
                zip_path.unlink()
            with zipfile.ZipFile(zip_path, "w",
                                 zipfile.ZIP_DEFLATED) as z:
                for p in sorted(folder.rglob("*")):
                    if p.is_file():
                        z.write(p, p.relative_to(folder))
            print("Done")
        else:
            warn(f"Release dir missing, skip packing: {folder}")

    if skipped > 0:
        warn("Some items were skipped; review the warnings above.")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
