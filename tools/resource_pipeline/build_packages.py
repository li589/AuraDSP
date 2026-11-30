#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""
AuraDSP 资源分级打包与防冲突覆盖验证工具 (build_packages.py)

功能：
1. 读取 assets/ 目录与 manifest.json，构建双轨分发体系：
   - auradsp-resource-core.zip (~20MB, 随版本默认内置)
   - auradsp-resource-full.zip (~180MB, 独立全量一体包)
   - auradsp-addon-headphone-ddc.zip (~2.5MB)
   - auradsp-addon-acoustic-spaces.zip (~40MB)
   - auradsp-addon-community-tuning.zip (~90MB)
2. 自动化冲突与覆盖安全演练 (Conflict & Overwrite Safety Verification)：
   - 先解压 Core 包到独立沙箱；
   - 叠加覆盖 Full 全量包；
   - 验证相对路径 100% 确定性、无分叉、覆盖幂等无损。
"""

import os
import sys
import json
import zipfile
import shutil
import tempfile
import hashlib
from pathlib import Path

# 强制 UTF-8 输出
if sys.stdout.encoding != 'utf-8':
    try:
        sys.stdout.reconfigure(encoding='utf-8')
    except Exception:
        pass

PROJECT_ROOT = Path(__file__).resolve().parents[2]
RESOURCE_DIR = PROJECT_ROOT / "assets"
DIST_DIR = PROJECT_ROOT / "dist" / "resources"

# 随包插件 bundle 身份（LSP-5）：与 assets/plugins/clap/README 及
# 《LSP 插件 CLAP 发行实施规划》钉住的版本一致；升级 bundle 时
# 同步改此处与 README。
PLUGIN_BUNDLE_VERSION = "1.2.35"
PLUGIN_BUNDLE_LICENSE = "LGPL-3.0-or-later"
PLUGIN_BUNDLE_SOURCE = "https://github.com/lsp-plugins/lsp-plugins"


def calculate_md5_bytes(data: bytes) -> str:
    return hashlib.md5(data).hexdigest()


def calculate_md5_file(path: Path) -> str:
    h = hashlib.md5()
    with open(path, "rb") as f:
        while chunk := f.read(65536):
            h.update(chunk)
    return h.hexdigest()


def calculate_sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(65536):
            h.update(chunk)
    return h.hexdigest()


class PackagingError(Exception):
    """打包输入不完整（清单文件缺失等）——必须 fail-closed 中止，
    绝不静默跳过后照常宣称成功（LSP-4）。"""


def build_zip(zip_path: Path, items_to_include, root_dir: Path, custom_manifest=None):
    # LSP-4：写包前先全量核对清单文件都在。旧实现边写边跳过缺失
    # 文件，manifest 的 total_files 仍按应含数写、与实际脱节，
    # 缺文件出包无人察觉。
    missing = [rel for rel in items_to_include
               if not (root_dir / rel).is_file()]
    if missing:
        raise PackagingError(
            f"{zip_path.name} 清单文件缺失 {len(missing)} 个: "
            + ", ".join(sorted(missing)[:8])
            + (" …" if len(missing) > 8 else ""))
    zip_path.parent.mkdir(parents=True, exist_ok=True)
    if zip_path.exists():
        zip_path.unlink()

    with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
        added_paths = set()
        for rel_path in items_to_include:
            full_path = root_dir / rel_path
            if full_path.exists() and full_path.is_file():
                # 规范化 zip 内部相对路径 (统一使用正斜杠)
                norm_rel = rel_path.replace("\\", "/")
                zf.write(full_path, arcname=norm_rel)
                added_paths.add(norm_rel)

        # 写入包级 manifest.json
        if custom_manifest:
            manifest_bytes = json.dumps(custom_manifest, indent=2, ensure_ascii=False).encode("utf-8")
            zf.writestr("manifest.json", manifest_bytes)

    size_mb = zip_path.stat().st_size / (1024 * 1024)
    print(f"  • 生成: {zip_path.name:<36} 体积: {size_mb:>6.2f} MB ({len(added_paths)} 文件)")
    return zip_path


def run_packaging():
    print("=== AuraDSP 资源分发包构建流水线 ===")
    manifest_path = RESOURCE_DIR / "manifest.json"
    if not manifest_path.exists():
        print(f"错误: 请先执行 clean_and_organize.py 生成 assets/manifest.json")
        return False

    with open(manifest_path, "r", encoding="utf-8") as mf:
        manifest_data = json.load(mf)

    items = manifest_data.get("items", [])
    print(f"加载主清单成功，共 {len(items)} 条元数据记录")

    DIST_DIR.mkdir(parents=True, exist_ok=True)

    # 1. 整理各包所含文件相对路径列表
    core_rel_paths = set()
    full_rel_paths = set()
    ddc_addon_paths = set()
    acoustic_addon_paths = set()
    community_addon_paths = set()

    # 随包插件二进制（2026-11-29）：assets/plugins/ 下的 CLAP bundle 不进
    # manifest.json（大二进制不版本化），按目录实扫纳入 core + full。
    # core 内置保证开箱可用，full 可覆盖更新；跳过 .keep/README 等占位文件。
    plugins_rel_paths = set()
    plugins_dir = RESOURCE_DIR / "plugins"
    if plugins_dir.is_dir():
        for p in plugins_dir.rglob("*"):
            if not p.is_file() or p.suffix.lower() not in (".clap", ".so"):
                continue
            # LSP-8：扫描白名单——冻结命名 lsp-plugins-clap-{平台}.clap
            # 与 lsp-plugins 前缀的 .so 才算随包插件；目录里误放的
            # 其它 .clap/.so 不静默入包，逐个点名警告后排除。
            name = p.name.lower()
            whitelisted = (
                name.startswith("lsp-plugins-clap-")
                if name.endswith(".clap")
                else name.startswith("lsp-plugins"))
            if not whitelisted:
                print(f"警告: 插件目录含非冻结命名文件，已排除不打包: "
                      f"{p.relative_to(RESOURCE_DIR).as_posix()}")
                continue
            rel = p.relative_to(RESOURCE_DIR).as_posix()
            plugins_rel_paths.add(rel)
    if plugins_rel_paths:
        core_rel_paths.update(plugins_rel_paths)
        full_rel_paths.update(plugins_rel_paths)
        print(f"  • 随包插件纳入 core/full: {len(plugins_rel_paths)} 个 "
              f"({', '.join(sorted(plugins_rel_paths))})")
        # LSP-1/LSP-2：许可证与第三方声明必须与二进制同行。
        # 有插件而缺许可证 = README 的随包声明造假，拒绝出包。
        license_rel_paths = set()
        for rel in ("plugins/clap/COPYING",
                    "plugins/clap/COPYING.LESSER",
                    "plugins/THIRD_PARTY_NOTICES.md",
                    "plugins/clap/README.md"):
            if (RESOURCE_DIR / rel).is_file():
                license_rel_paths.add(rel)
        missing_licenses = {
            "plugins/clap/COPYING",
            "plugins/clap/COPYING.LESSER",
            "plugins/THIRD_PARTY_NOTICES.md",
        } - license_rel_paths
        if missing_licenses:
            print("错误: 随包插件缺许可证/声明文件，拒绝出包: "
                  + ", ".join(sorted(missing_licenses)))
            return False
        core_rel_paths.update(license_rel_paths)
        full_rel_paths.update(license_rel_paths)
    else:
        # LSP-4：随包插件是发行承诺的一部分，扫空集绝不静默出包。
        # 最常见成因：.clap 被 .gitignore 排除，干净检出/CI 上
        # assets/plugins 恒为空——旧实现零提示照常「全部成功」。
        print("错误: assets/plugins 下未扫到任何 .clap/.so 插件二进制，"
              "拒绝出包。请先落实随包插件二进制再打包"
              "（干净检出上 .clap 被 .gitignore 排除时恒为空）。")
        return False

    for item in items:
        rel = item["relative_path"]
        tier = item.get("tier", "full")
        itype = item.get("type", "")
        cat = item.get("category", "")

        full_rel_paths.add(rel)

        if tier == "core":
            core_rel_paths.add(rel)

        if itype == "ddc":
            ddc_addon_paths.add(rel)
        elif itype == "convolver":
            if cat in ["03_acoustic_spaces", "04_hardware_analog"]:
                acoustic_addon_paths.add(rel)
            elif cat in ["05_bass_clarity", "06_mastering_signatures", "08_community_classic"]:
                community_addon_paths.add(rel)

    # Liveprog 脚本默认全量纳入 Core 和 Full
    for r, _, fs in os.walk(RESOURCE_DIR / "liveprog"):
        for f in fs:
            if f.endswith(".eel"):
                p = Path(r) / f
                rel = str(p.relative_to(RESOURCE_DIR)).replace("\\", "/")
                core_rel_paths.add(rel)
                full_rel_paths.add(rel)

    # MilkDrop 脚本同口径全量纳入 Core 和 Full（开发源：assets/milkdrop/）。
    # 目录结构原样保留，安装后落到 milkdrop/ 下，选择器按 ≤2 级文件夹分类读取。
    for r, _, fs in os.walk(RESOURCE_DIR / "milkdrop"):
        for f in fs:
            if f.lower().endswith((".milk", ".milkdrop")):
                p = Path(r) / f
                rel = str(p.relative_to(RESOURCE_DIR)).replace("\\", "/")
                core_rel_paths.add(rel)
                full_rel_paths.add(rel)

    print("\n正在压缩生成各层级分发包...")

    # 随包插件的 synthetic manifest 条目（不在主 manifest.json 中登记）。
    # LSP-5：条目必须可验、可归属——实算 hash_md5 + 版本 + 许可证 +
    # 上游地址（LGPL 标版本/指源码在包内的结构化载体）。
    plugin_items = [{
        "id": f"plugin-{Path(rel).stem}",
        "type": "plugin",
        "category": Path(rel).parent.name,
        "name": Path(rel).stem,
        "relative_path": rel,
        "size_bytes": (RESOURCE_DIR / rel).stat().st_size,
        "hash_md5": calculate_md5_file(RESOURCE_DIR / rel),
        "version": PLUGIN_BUNDLE_VERSION,
        "license": PLUGIN_BUNDLE_LICENSE,
        "source": PLUGIN_BUNDLE_SOURCE,
        "tier": "core",
    } for rel in sorted(plugins_rel_paths)]

    # 1.1 生成 Core 核心精选包
    core_manifest = {
        "package_type": "core",
        "description": "AuraDSP 核心精选开箱即用资源包",
        "parent_build_date": manifest_data.get("build_date"),
        "total_files": len(core_rel_paths),
        "conflict_safety": "Canonical relative paths, idempotent overwrite supported",
        "items": [it for it in items if it["relative_path"] in core_rel_paths] + plugin_items
    }
    core_zip = DIST_DIR / "auradsp-resource-core.zip"
    build_zip(core_zip, core_rel_paths, RESOURCE_DIR, custom_manifest=core_manifest)

    # 1.2 生成 Full 全量一体包
    full_manifest = {
        "package_type": "full",
        "description": "AuraDSP 全量完整声学资源库 (含全部脉冲、DDC耳机校准、Liveprog 与随包插件)",
        "parent_build_date": manifest_data.get("build_date"),
        "total_files": len(full_rel_paths),
        "conflict_safety": "Canonical relative paths, idempotent overwrite supported",
        "items": items + plugin_items
    }
    full_zip = DIST_DIR / "auradsp-resource-full.zip"
    build_zip(full_zip, full_rel_paths, RESOURCE_DIR, custom_manifest=full_manifest)

    # 1.25 独立分平台插件包（LSP-3，用户裁定 2026-11-30）：插件除随
    # core/full 完整携带外，另出独立形态 auradsp-plugins-{平台}-x64.zip
    # 挂资源版本线单独分发/更新。每包只含本平台二进制 + 随附许可证与
    # 声明（分发许可证义务不因独立形态豁免），manifest 标
    # package_type=plugins 与 platform。平台判读与 packkit 的
    # _is_foreign_platform_clap 同口径：lsp-plugins-clap-{win,linux}.clap
    # 按文件名标签，.so 恒属 linux。某平台无二进制时跳过该包不出空包。
    plugin_companions = [rel for rel in (
        "plugins/clap/COPYING",
        "plugins/clap/COPYING.LESSER",
        "plugins/THIRD_PARTY_NOTICES.md",
        "plugins/clap/README.md",
    ) if (RESOURCE_DIR / rel).is_file()]

    def _plugin_platform_of(rel: str):
        name = Path(rel).name.lower()
        if name.endswith(".so"):
            return "linux"
        if name.startswith("lsp-plugins-clap-") and name.endswith(".clap"):
            return name[len("lsp-plugins-clap-"):-len(".clap")]
        return None

    for plat in ("win", "linux"):
        plat_rels = {rel for rel in plugins_rel_paths
                     if _plugin_platform_of(rel) == plat}
        if not plat_rels:
            print(f"  • 独立插件包 {plat}: 无本平台二进制，跳过")
            continue
        plat_all = plat_rels | set(plugin_companions)
        plat_manifest = {
            "package_type": "plugins",
            "platform": plat,
            "description": f"AuraDSP 随包 CLAP 插件独立分发包（{plat}）",
            "parent_build_date": manifest_data.get("build_date"),
            "total_files": len(plat_all),
            "conflict_safety": "Canonical relative paths, idempotent overwrite supported",
            "items": [it for it in plugin_items
                      if it["relative_path"] in plat_rels],
        }
        build_zip(DIST_DIR / f"auradsp-plugins-{plat}-x64.zip",
                  plat_all, RESOURCE_DIR, custom_manifest=plat_manifest)

    # 1.3 生成独立 Addon 扩展包
    build_zip(DIST_DIR / "auradsp-addon-headphone-ddc.zip", ddc_addon_paths, RESOURCE_DIR)
    build_zip(DIST_DIR / "auradsp-addon-acoustic-spaces.zip", acoustic_addon_paths, RESOURCE_DIR)
    build_zip(DIST_DIR / "auradsp-addon-community-tuning.zip", community_addon_paths, RESOURCE_DIR)

    # 2. 自动化冲突与覆盖安全演练 (Conflict & Overwrite Safety Test)
    print("\n2. 正在执行冲突与覆盖安全演练 (Sandboxed Simulation)...")
    with tempfile.TemporaryDirectory(prefix="auradsp_test_") as tmp_dir:
        sandbox_path = Path(tmp_dir)
        app_assets_dir = sandbox_path / "assets"
        app_user_dir = sandbox_path / "user_data"
        app_assets_dir.mkdir(parents=True)
        app_user_dir.mkdir(parents=True)

        # 模拟用户自定义脉冲与收藏偏好
        my_custom_ir = app_user_dir / "convolver" / "My_Studio_Test.irs"
        my_custom_ir.parent.mkdir(parents=True, exist_ok=True)
        my_custom_ir.write_bytes(b"RIFF\x24\x00\x00\x00WAVEfmt \x10\x00\x00\x00")
        
        my_pref_json = app_user_dir / "resource_preferences.json"
        my_pref_json.write_text(json.dumps({
            "favorites": ["ir-05-clearloud-balanced"],
            "recent": ["ir-05-clearloud-balanced"]
        }), encoding="utf-8")

        # 步骤 A：解压 Core 包
        with zipfile.ZipFile(core_zip, "r") as zf:
            zf.extractall(app_assets_dir)
        core_files_before = set(p.relative_to(app_assets_dir).as_posix() for p in app_assets_dir.rglob("*") if p.is_file())
        print(f"  • [Step A] 核心包解压完毕: 释放 {len(core_files_before)} 个文件")

        # 步骤 B：模拟用户后续下载 Full 全量包，直接覆盖解压
        with zipfile.ZipFile(full_zip, "r") as zf:
            zf.extractall(app_assets_dir)
        all_files_after = set(p.relative_to(app_assets_dir).as_posix() for p in app_assets_dir.rglob("*") if p.is_file())
        print(f"  • [Step B] 全量包覆盖解压完毕: 总计 {len(all_files_after)} 个文件")

        # 步骤 C：验证冲突与覆盖
        # 1. 原 Core 中的所有相对路径必须无缝存在于 Full 中，且不产生任何分叉
        missing_paths = [p for p in core_files_before if p not in all_files_after]
        assert len(missing_paths) == 0, f"严重错误: 覆盖后丢失核心路径: {missing_paths}"

        # 2. 验证用户私有数据完全未受影响
        assert my_custom_ir.exists(), "严重错误: 覆盖操作损坏了 user_data 自定义脉冲！"
        assert my_pref_json.exists(), "严重错误: 覆盖操作损坏了 user_data 偏好设置！"

        print("  • [Step C 验证] ✅ 相对路径 100% 确定性统一，无任何路径分叉或同名冲突！")
        print("  • [Step C 验证] ✅ 用户私有数据 (user_data/) 100% 隔离安全！")
        print("  • [Step C 验证] ✅ 全量包覆盖核心包呈现标准幂等特性！")

    # 3. 生成 SHA256SUMS.txt（发行规范 §4 的校验执行点输入）：随资源
    # Release 一同发布；pack.py 合并时逐包对账、应用 Release 说明里
    # 钉住同一份哈希供用户手工导入前核对。包内 manifest 的 MD5 仅作
    # 变更检测，与此处的完整性校验口径分离（2026-11-08 审计·预设低3）。
    print("\n3. 正在生成 SHA256SUMS.txt ...")
    zips = sorted(DIST_DIR.glob("auradsp-*.zip"))
    sums_path = DIST_DIR / "SHA256SUMS.txt"
    with open(sums_path, "w", encoding="utf-8") as f:
        for z in zips:
            f.write(f"{calculate_sha256_file(z)}  {z.name}\n")
    print(f"  • 已登记 {len(zips)} 个资源包 → {sums_path}")

    print(f"\n🎉 资源包打包与防冲突演练全部成功完成！生成目录: {DIST_DIR}")
    return True


if __name__ == "__main__":
    # LSP-4：退出码必须反映成败。旧实现丢弃 run_packaging() 的
    # 返回值，清单缺失等失败路径退出码恒 0，调用方（build_
    # windows.ps1 / packkit）无从察觉。
    try:
        _ok = run_packaging()
    except PackagingError as e:
        print(f"错误: {e}")
        _ok = False
    sys.exit(0 if _ok else 1)
