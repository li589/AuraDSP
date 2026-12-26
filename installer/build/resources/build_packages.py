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
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding='utf-8')
    except Exception:
        pass

PROJECT_ROOT = Path(__file__).resolve().parents[3]  # installer/build/resources/ -> repo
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


def _validate_rel_paths(zip_path: Path, items_to_include, root_dir: Path):
    """入包路径守卫（TLS-158/162）：非空、相对、无穿越、resolve 后仍在
    root 内（挡 symlink 穿透）、arcname 大小写不敏感唯一。返回规范化
    [(rel, full_path)]。"""
    items = list(items_to_include)
    if not items:
        raise PackagingError(f"{zip_path.name} 清单为空，拒绝出空包")
    root_resolved = root_dir.resolve()
    seen_lower = {}
    validated = []
    for rel in items:
        norm = str(rel).replace("\\", "/")
        p = Path(norm)
        if p.is_absolute() or norm.startswith("/") or ":" in norm.split("/")[0]:
            raise PackagingError(f"{zip_path.name} 含绝对路径，拒绝入包: {rel}")
        if ".." in p.parts:
            raise PackagingError(f"{zip_path.name} 含路径穿越，拒绝入包: {rel}")
        full = root_dir / norm
        try:
            resolved = full.resolve()
        except OSError as exc:
            raise PackagingError(f"{zip_path.name} 路径无法解析: {rel} ({exc})")
        if root_resolved != resolved and root_resolved not in resolved.parents:
            raise PackagingError(
                f"{zip_path.name} 路径逃逸 assets 根（symlink/穿越），"
                f"拒绝入包: {rel}")
        lower = norm.lower()
        if lower in seen_lower:
            raise PackagingError(
                f"{zip_path.name} arcname 大小写碰撞: "
                f"{seen_lower[lower]} vs {norm}")
        seen_lower[lower] = norm
        validated.append((norm, full))
    return validated


def build_zip(zip_path: Path, items_to_include, root_dir: Path, custom_manifest=None):
    # LSP-4：写包前先全量核对清单文件都在。旧实现边写边跳过缺失
    # 文件，manifest 的 total_files 仍按应含数写、与实际脱节，
    # 缺文件出包无人察觉。
    validated = _validate_rel_paths(zip_path, items_to_include, root_dir)
    missing = [rel for rel, full in validated if not full.is_file()]
    if missing:
        raise PackagingError(
            f"{zip_path.name} 清单文件缺失 {len(missing)} 个: "
            + ", ".join(sorted(missing)[:8])
            + (" …" if len(missing) > 8 else ""))
    zip_path.parent.mkdir(parents=True, exist_ok=True)

    # TLS-160：临时文件写完校验后原子 rename。旧实现先 unlink 旧包再
    # 原地写，写一半失败/被杀就留残缺包且旧包已毁。
    fd, tmp_name = tempfile.mkstemp(prefix=zip_path.name + ".",
                                    suffix=".tmp", dir=str(zip_path.parent))
    os.close(fd)
    tmp_path = Path(tmp_name)
    try:
        with zipfile.ZipFile(tmp_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            for norm_rel, full_path in validated:
                zf.write(full_path, arcname=norm_rel)
            if custom_manifest:
                manifest_bytes = json.dumps(custom_manifest, indent=2, ensure_ascii=False).encode("utf-8")
                zf.writestr("manifest.json", manifest_bytes)
        # 写后复验：成员集必须与清单逐一对账
        expected = {rel for rel, _ in validated}
        if custom_manifest:
            expected.add("manifest.json")
        with zipfile.ZipFile(tmp_path, "r") as zf:
            actual = set(zf.namelist())
            bad = zf.testzip()
        if actual != expected or bad is not None:
            raise PackagingError(
                f"{zip_path.name} 写后复验失败: 成员差集 "
                f"{sorted(actual ^ expected)[:8]} 损坏成员 {bad}")
        os.replace(tmp_path, zip_path)
    except BaseException:
        tmp_path.unlink(missing_ok=True)
        raise

    size_mb = zip_path.stat().st_size / (1024 * 1024)
    print(f"  • 生成: {zip_path.name:<36} 体积: {size_mb:>6.2f} MB ({len(validated)} 文件)")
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

    # TLS-162：枚举严格校验——tier/type/category 拼写错误旧实现静默
    # 落入 full 包，错包随发行才被发现。
    _tiers = {"core", "full"}
    _types = {"convolver", "ddc", "liveprog", "plugin"}
    _cats = {"01_headphone_correction", "02_spatial_3d",
             "03_acoustic_spaces", "04_hardware_analog",
             "05_bass_clarity", "06_mastering_signatures",
             "07_speaker_devices", "08_community_classic"}
    bad_enum = []
    for it in items:
        if it.get("tier", "full") not in _tiers:
            bad_enum.append(f"{it.get('id')}: tier={it.get('tier')!r}")
        if it.get("type", "") not in _types:
            bad_enum.append(f"{it.get('id')}: type={it.get('type')!r}")
        if it.get("type") == "convolver" and it.get("category") not in _cats:
            # 未知 category 不硬失败（合成夹具/未来类目），但必须点名
            # 警告：它不会被路由进任何 addon 包，只进 full。
            print(f"警告: {it.get('id')} category={it.get('category')!r} "
                  f"不在已知 8 类目内，只进 full 包不进 addon")
    if bad_enum:
        raise PackagingError("manifest 枚举值非法: "
                             + "; ".join(bad_enum[:8]))

    # TLS-153 消费侧兜底：现行 manifest 有同 relative_path 重复条目
    # （同名不同内容撞路径，生成侧已修消歧）。包内 manifest 只保留
    # 首条并点名计数，绝不把重复登记带进发行包。
    _seen_rel = set()
    _deduped = []
    for it in items:
        rel = it["relative_path"]
        if rel in _seen_rel:
            continue
        _seen_rel.add(rel)
        _deduped.append(it)
    if len(_deduped) != len(items):
        print(f"警告: manifest 含 {len(items) - len(_deduped)} 条重复 "
              f"relative_path 登记，包内清单已去重（源 manifest 待"
              f"在有源数据的机器上用修复后的 clean_and_organize 重生）")
        items = _deduped

    # TLS-161：入包前逐文件核对登记的 size/hash_md5，资产被换/损坏
    # 不再照常出包。文件缺失由 build_zip 的清单核对硬失败，此处只
    # 核存在文件的完整性。
    mismatched = []
    for it in items:
        f = RESOURCE_DIR / it["relative_path"]
        if not f.is_file():
            continue
        if it.get("size_bytes") is not None \
                and f.stat().st_size != it["size_bytes"]:
            mismatched.append(f"{it['relative_path']} (size)")
        elif it.get("hash_md5") \
                and calculate_md5_file(f) != it["hash_md5"]:
            mismatched.append(f"{it['relative_path']} (md5)")
    if mismatched:
        raise PackagingError(
            f"资产与 manifest 登记不一致 {len(mismatched)} 个: "
            + ", ".join(mismatched[:8]))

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
            # TLS-162：平台标签只认 win/linux，未知标签的 .clap 旧实现
            # 混入双平台 core/full 包。
            if whitelisted and name.endswith(".clap"):
                label = name[len("lsp-plugins-clap-"):-len(".clap")]
                if label not in ("win", "linux"):
                    raise PackagingError(
                        f"随包插件平台标签未知: {p.name}（只认 win/linux）")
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

    # Liveprog 脚本默认全量纳入 Core 和 Full（TLS-159：扩展名大小写
    # 不敏感，.EEL 不再漏包）
    for r, _, fs in os.walk(RESOURCE_DIR / "liveprog"):
        for f in fs:
            if f.lower().endswith(".eel"):
                p = Path(r) / f
                rel = str(p.relative_to(RESOURCE_DIR)).replace("\\", "/")
                core_rel_paths.add(rel)
                full_rel_paths.add(rel)

    # MilkDrop 脚本同口径全量纳入 Core 和 Full（开发源：assets/milkdrop/）。
    # 目录结构原样保留，安装后落到 milkdrop/ 下，选择器按 ≤2 级文件夹分类读取。
    # TLS-159：超深目录选择器读不到，点名警告后跳过，不静默打包死文件。
    for r, _, fs in os.walk(RESOURCE_DIR / "milkdrop"):
        for f in fs:
            if f.lower().endswith((".milk", ".milkdrop")):
                p = Path(r) / f
                rel = str(p.relative_to(RESOURCE_DIR)).replace("\\", "/")
                if len(Path(rel).parts) > 3:  # milkdrop/<分类>/<文件>
                    print(f"警告: MilkDrop 预设目录超深（选择器只读 ≤2 级），"
                          f"跳过不打包: {rel}")
                    continue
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

    # TLS-160：本轮产出清单——SHA256SUMS 只登记这里产出的包，目录里
    # 的陈旧 zip 不再被 glob 收集冒充本轮产物。
    produced_zips = []

    # 1.1 生成 Core 核心精选包
    # TLS-159：total_files 钉死为 zip 内文件数（不含 manifest.json，
    # smoke_lsp4 契约）；manifest 条目数另记 manifest_items 对账。
    core_items = [it for it in items
                  if it["relative_path"] in core_rel_paths] + plugin_items
    core_manifest = {
        "package_type": "core",
        "description": "AuraDSP 核心精选开箱即用资源包",
        "parent_build_date": manifest_data.get("build_date"),
        "total_files": len(core_rel_paths),
        "manifest_items": len(core_items),
        "conflict_safety": "Canonical relative paths, idempotent overwrite supported",
        "items": core_items
    }
    core_zip = DIST_DIR / "auradsp-resource-core.zip"
    produced_zips.append(build_zip(core_zip, core_rel_paths, RESOURCE_DIR, custom_manifest=core_manifest))

    # 1.2 生成 Full 全量一体包
    full_items = items + plugin_items
    full_manifest = {
        "package_type": "full",
        "description": "AuraDSP 全量完整声学资源库 (含全部脉冲、DDC耳机校准、Liveprog 与随包插件)",
        "parent_build_date": manifest_data.get("build_date"),
        "total_files": len(full_rel_paths),
        "manifest_items": len(full_items),
        "conflict_safety": "Canonical relative paths, idempotent overwrite supported",
        "items": full_items
    }
    full_zip = DIST_DIR / "auradsp-resource-full.zip"
    produced_zips.append(build_zip(full_zip, full_rel_paths, RESOURCE_DIR, custom_manifest=full_manifest))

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
        plat_items = [it for it in plugin_items
                      if it["relative_path"] in plat_rels]
        plat_manifest = {
            "package_type": "plugins",
            "platform": plat,
            "description": f"AuraDSP 随包 CLAP 插件独立分发包（{plat}）",
            "parent_build_date": manifest_data.get("build_date"),
            "total_files": len(plat_all),
            "manifest_items": len(plat_items),
            "conflict_safety": "Canonical relative paths, idempotent overwrite supported",
            "items": plat_items,
        }
        produced_zips.append(build_zip(
            DIST_DIR / f"auradsp-plugins-{plat}-x64.zip",
            plat_all, RESOURCE_DIR, custom_manifest=plat_manifest))

    # 1.3 生成独立 Addon 扩展包（TLS-162：空 addon 不再出空 zip，
    # 点名警告后跳过、不进 SHA256SUMS；build_zip 本身对空清单硬失败）
    addon_zips = []
    for _name, _paths in (
            ("auradsp-addon-headphone-ddc.zip", ddc_addon_paths),
            ("auradsp-addon-acoustic-spaces.zip", acoustic_addon_paths),
            ("auradsp-addon-community-tuning.zip", community_addon_paths)):
        if not _paths:
            print(f"警告: {_name} 清单为空，跳过不出空包")
            continue
        addon_zips.append(build_zip(DIST_DIR / _name, _paths, RESOURCE_DIR))
    produced_zips.extend(addon_zips)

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

        # TLS-163：演练比对内容哈希而非只查路径存在；显式检查代替
        # assert（-O 可关闭）。覆盖后每个 core 路径的内容必须与
        # Full 包内同名成员逐字节一致。
        def _zip_hashes(zpath):
            with zipfile.ZipFile(zpath, "r") as zf:
                return {n: hashlib.sha256(zf.read(n)).hexdigest()
                        for n in zf.namelist()}

        def _tree_hashes(base):
            return {p.relative_to(base).as_posix():
                    calculate_sha256_file(p)
                    for p in base.rglob("*") if p.is_file()}

        custom_ir_bytes = my_custom_ir.read_bytes()
        pref_bytes = my_pref_json.read_bytes()

        # 步骤 A：解压 Core 包
        with zipfile.ZipFile(core_zip, "r") as zf:
            zf.extractall(app_assets_dir)
        core_hashes = _tree_hashes(app_assets_dir)
        print(f"  • [Step A] 核心包解压完毕: 释放 {len(core_hashes)} 个文件")

        # 步骤 B：模拟用户后续下载 Full 全量包，直接覆盖解压
        with zipfile.ZipFile(full_zip, "r") as zf:
            zf.extractall(app_assets_dir)
        after_hashes = _tree_hashes(app_assets_dir)
        print(f"  • [Step B] 全量包覆盖解压完毕: 总计 {len(after_hashes)} 个文件")

        # 步骤 C：验证冲突与覆盖（内容级）
        full_hashes = _zip_hashes(full_zip)
        problems = []
        for rel in core_hashes:
            if rel not in after_hashes:
                problems.append(f"覆盖后丢失核心路径: {rel}")
            elif rel in full_hashes and after_hashes[rel] != full_hashes[rel]:
                problems.append(f"覆盖后内容与 Full 包不一致: {rel}")
        for rel, h in full_hashes.items():
            if after_hashes.get(rel) != h:
                problems.append(f"Full 成员落盘内容不一致: {rel}")
        if my_custom_ir.read_bytes() != custom_ir_bytes:
            problems.append("覆盖操作损坏了 user_data 自定义脉冲")
        if my_pref_json.read_bytes() != pref_bytes:
            problems.append("覆盖操作损坏了 user_data 偏好设置")

        # Addon 包同样演练：解压后逐文件与源资产哈希对账
        for az in addon_zips:
            addon_dir = sandbox_path / ("addon_" + az.stem)
            addon_dir.mkdir()
            with zipfile.ZipFile(az, "r") as zf:
                zf.extractall(addon_dir)
            got = _tree_hashes(addon_dir)
            if not got:
                problems.append(f"{az.name} 解压为空")
            for rel, h in got.items():
                src = RESOURCE_DIR / rel
                if not src.is_file() or calculate_sha256_file(src) != h:
                    problems.append(f"{az.name} 成员与源资产不一致: {rel}")

        if problems:
            raise PackagingError("覆盖演练失败: " + "; ".join(problems[:8]))

        print("  • [Step C 验证] ✅ 相对路径与内容哈希 100% 确定性统一！")
        print("  • [Step C 验证] ✅ 用户私有数据 (user_data/) 内容未受影响！")
        print("  • [Step C 验证] ✅ 全量包覆盖核心包 + Addon 演练通过！")

    # 3. 生成 SHA256SUMS.txt（发行规范 §4 的校验执行点输入）：随资源
    # Release 一同发布；pack.py 合并时逐包对账、应用 Release 说明里
    # 钉住同一份哈希供用户手工导入前核对。包内 manifest 的 MD5 仅作
    # 变更检测，与此处的完整性校验口径分离（2026-11-08 审计·预设低3）。
    print("\n3. 正在生成 SHA256SUMS.txt ...")
    # TLS-160：只登记本轮产出；目录内陈旧 zip 点名警告、不入清单，
    # 绝不以新鲜哈希给陈旧包背书。
    produced_names = {z.name for z in produced_zips}
    stale = sorted(p.name for p in DIST_DIR.glob("auradsp-*.zip")
                   if p.name not in produced_names)
    if stale:
        print(f"警告: dist 内有非本轮产出的陈旧 zip，未登记进 "
              f"SHA256SUMS: {', '.join(stale)}")
    zips = sorted(produced_zips, key=lambda z: z.name)
    sums_path = DIST_DIR / "SHA256SUMS.txt"
    sums_tmp = sums_path.with_suffix(".txt.tmp")
    with open(sums_tmp, "w", encoding="utf-8", newline="\n") as f:
        for z in zips:
            f.write(f"{calculate_sha256_file(z)}  {z.name}\n")
    os.replace(sums_tmp, sums_path)
    print(f"  • 已登记 {len(zips)} 个本轮资源包 → {sums_path}")

    print(f"\n🎉 资源包打包与防冲突演练全部成功完成！生成目录: {DIST_DIR}")
    return True


def main() -> int:
    # LSP-4：退出码必须反映成败。旧实现丢弃 run_packaging() 的
    # 返回值，清单缺失等失败路径退出码恒 0，调用方（build_
    # windows.ps1 / packkit）无从察觉。
    try:
        _ok = run_packaging()
    except PackagingError as e:
        print(f"错误: {e}")
        _ok = False
    return 0 if _ok else 1


if __name__ == "__main__":
    sys.exit(main())
