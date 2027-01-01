#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""build_android_assets.py — 由仓库源资产生成 Android 内置资源包（第 9 轮口径）。

owner 第 9 轮真机反馈（A-08）：Android 内置资源范围改为
  - MilkDrop：全部预设（assets/milkdrop/**/*.milk）
  - VDC：全部校准文件（assets/ddc/**/*.vdc）
  - 脚本：全部 LiveProg 脚本（assets/liveprog/**/*.eel）
  - 卷积脉冲：只带轻量 IR（assets/manifest.json 中 tier=="core" 的 32 条，
    当前 8 类各 4 条、总计约 3.4 MB；全量 2002 条留给后续 Play 资源包/用户下载）
  - 插件：Android 插件宿主整体裁剪，只保留许可证/README 文本（结构契约需要）

两份 zip 均直接由 `assets/` 源资产确定性生成，不再从 dist/resources 派生：
  - `auradsp-resource-core.zip`：milkdrop + liveprog + 轻量 convolver + plugins 文本
    + manifest.json；
  - `auradsp-addon-headphone-ddc.zip`：全部 449 个 `.vdc`（不含 conversion_report.csv）。
两份包合起来覆盖全部 MilkDrop/VDC/脚本，且不含桌面插件二进制（.clap/.so）。

确定性：条目按路径排序、固定 1980-01-01 时间戳、固定压缩参数，同一源资产
产出同一字节；`--check` 只校验不写盘（CI/冒烟可用）。
注意：内容变化时必须同步 `app/auradsp_app/lib/core/io/resource_unpacker.dart`
的 `kResourceBundleVersion` +1，否则老设备不会重新解包。
"""

import io
import json
import os
import sys
import zipfile
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

PROJECT_ROOT = Path(__file__).resolve().parents[3]  # tools/themes/<pkg>/ -> repo
ASSETS_DIR = PROJECT_ROOT / "assets"
ANDROID_RES = (PROJECT_ROOT / "app" / "auradsp_app" / "android" / "app"
               / "src" / "main" / "assets" / "resources")

CORE_NAME = "auradsp-resource-core.zip"
DDC_NAME = "auradsp-addon-headphone-ddc.zip"

# 固定 zip 时间戳（1980-01-01 是 ZIP 格式可表示的最早时间），保证可复现。
FIXED_DATE = (1980, 1, 1, 0, 0, 0)
COMPRESS_LEVEL = 6

# 轻量卷积 IR 口径：manifest tier=="core" 且单文件不超过 512 KiB、总量不超过 8 MiB。
# 当前 32 条全部满足（最大 285,372 B，总量 3,519,192 B）。
LIGHTWEIGHT_IR_MAX_BYTES = 512 * 1024
LIGHTWEIGHT_IR_MAX_TOTAL = 8 * 1024 * 1024

# 桌面插件二进制后缀：Android 插件宿主整体裁剪，永不加载。
DESKTOP_PLUGIN_SUFFIXES = (".clap", ".so")


def _is_desktop_plugin_binary(name: str) -> bool:
    return name.lower().endswith(DESKTOP_PLUGIN_SUFFIXES)


def _walk_files(root: Path, sub: str) -> list[Path]:
    """列出 root/sub 下全部常规文件（跳过符号链接与隐藏文件），按相对路径排序。"""
    base = root / sub
    if not base.is_dir():
        raise RuntimeError(f"缺少源目录 {base}")
    out: list[Path] = []
    for cur, dirs, files in os.walk(base):
        dirs.sort()
        for fn in sorted(files):
            if fn.startswith("."):
                continue
            p = Path(cur) / fn
            if p.is_symlink() or not p.is_file():
                continue
            out.append(p)
    out.sort(key=lambda p: p.relative_to(root).as_posix())
    return out


def _load_manifest(assets_dir: Path) -> dict:
    path = assets_dir / "manifest.json"
    if not path.is_file():
        raise RuntimeError(f"缺少源资源清单 {path}")
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise RuntimeError(f"源资源清单无法解析: {exc}") from exc
    if not isinstance(data, dict) or not isinstance(data.get("items"), list):
        raise RuntimeError("源资源清单缺 items 列表")
    return data


def build_core_entries(assets_dir: Path = ASSETS_DIR) -> tuple[list[tuple[str, bytes]], dict]:
    """生成 core 包条目（含 manifest.json）与统计信息。"""
    assets_dir = Path(assets_dir)
    manifest = _load_manifest(assets_dir)
    items_by_rel: dict[str, dict] = {}
    for it in manifest["items"]:
        if not isinstance(it, dict):
            continue
        rel = str(it.get("relative_path", "")).replace("\\", "/")
        if rel:
            items_by_rel[rel] = it

    entries: list[tuple[str, bytes]] = []
    manifest_items: list[dict] = []
    counts = {"milkdrop": 0, "liveprog": 0, "convolver": 0, "plugins": 0}

    # 1. MilkDrop：全部预设。
    for p in _walk_files(assets_dir, "milkdrop"):
        if p.suffix.lower() not in (".milk", ".milkdrop"):
            continue
        rel = p.relative_to(assets_dir).as_posix()
        data = p.read_bytes()
        entries.append((rel, data))
        manifest_items.append({
            "type": "milkdrop",
            "relative_path": rel,
            "size_bytes": len(data),
        })
        counts["milkdrop"] += 1
    if counts["milkdrop"] == 0:
        raise RuntimeError("assets/milkdrop 无 .milk 预设，拒绝生成空包")

    # 2. LiveProg：全部脚本。
    for p in _walk_files(assets_dir, "liveprog"):
        rel = p.relative_to(assets_dir).as_posix()
        data = p.read_bytes()
        entries.append((rel, data))
        item = dict(items_by_rel.get(rel, {}))
        item.update({
            "type": "liveprog",
            "relative_path": rel,
            "size_bytes": len(data),
        })
        manifest_items.append(item)
        counts["liveprog"] += 1
    if counts["liveprog"] == 0:
        raise RuntimeError("assets/liveprog 无脚本，拒绝生成空包")

    # 3. 轻量卷积 IR：manifest tier=="core"（校验存在、.irs、单文件/总量上限）。
    core_irs: list[tuple[str, Path]] = []
    seen_ir: set[str] = set()
    for rel, it in sorted(items_by_rel.items()):
        if it.get("type") != "convolver" or it.get("tier") != "core":
            continue
        if not rel.startswith("convolver/") or not rel.lower().endswith(".irs"):
            raise RuntimeError(f"轻量 IR 条目非法: {rel}")
        if rel in seen_ir:
            continue
        seen_ir.add(rel)
        p = assets_dir / rel
        if not p.is_file():
            raise RuntimeError(f"轻量 IR 源文件缺失: {rel}")
        size = p.stat().st_size
        if size <= 0 or size > LIGHTWEIGHT_IR_MAX_BYTES:
            raise RuntimeError(
                f"轻量 IR 超限: {rel} ({size} B > {LIGHTWEIGHT_IR_MAX_BYTES} B)")
        core_irs.append((rel, p))
    if not core_irs:
        raise RuntimeError("manifest 无 tier==core 卷积 IR，拒绝生成空卷积类别")
    total_ir = sum(p.stat().st_size for _, p in core_irs)
    if total_ir > LIGHTWEIGHT_IR_MAX_TOTAL:
        raise RuntimeError(
            f"轻量 IR 总量超限: {total_ir} B > {LIGHTWEIGHT_IR_MAX_TOTAL} B")
    for rel, p in core_irs:
        data = p.read_bytes()
        entries.append((rel, data))
        item = dict(items_by_rel[rel])
        item["relative_path"] = rel
        item["size_bytes"] = len(data)
        manifest_items.append(item)
        counts["convolver"] += 1

    # 4. 插件：只保留许可证/README 文本，剔除桌面二进制与 .keep 占位。
    for p in _walk_files(assets_dir, "plugins"):
        if p.name == ".keep" or _is_desktop_plugin_binary(p.name):
            continue
        rel = p.relative_to(assets_dir).as_posix()
        data = p.read_bytes()
        entries.append((rel, data))
        manifest_items.append({
            "type": "plugin_license",
            "relative_path": rel,
            "size_bytes": len(data),
        })
        counts["plugins"] += 1
    if counts["plugins"] == 0:
        raise RuntimeError("plugins/ 许可证文本为空，拒绝生成残缺包")

    entries.sort(key=lambda kv: kv[0])
    manifest_items.sort(key=lambda it: str(it.get("relative_path", "")))
    manifest_doc = {
        "package_type": "core",
        "description": (
            "AuraDSP Android 内置资源包（第 9 轮口径）：全部 MilkDrop 预设、"
            "全部 LiveProg 脚本、轻量卷积 IR（manifest tier=core）与插件许可证文本；"
            "全部 VDC 在 headphone-ddc 附加包内"
        ),
        "generated_by": "tools/themes/resource_pipeline/build_android_assets.py",
        "total_files": len(entries),
        "manifest_items": len(manifest_items),
        "conflict_safety": "Canonical relative paths, idempotent overwrite supported",
        "items": manifest_items,
    }
    entries.append((
        "manifest.json",
        json.dumps(manifest_doc, indent=2, ensure_ascii=False).encode("utf-8"),
    ))
    stats = {
        "entries": len(entries),
        "counts": counts,
        "convolver_bytes": total_ir,
    }
    return entries, stats


def build_addon_entries(assets_dir: Path = ASSETS_DIR) -> tuple[list[tuple[str, bytes]], int]:
    """生成 headphone-ddc 附加包：全部 .vdc 校准文件。"""
    assets_dir = Path(assets_dir)
    entries: list[tuple[str, bytes]] = []
    seen: set[str] = set()
    for p in _walk_files(assets_dir, "ddc"):
        if p.suffix.lower() != ".vdc":
            continue
        rel = p.relative_to(assets_dir).as_posix()
        if rel in seen:
            raise RuntimeError(f"ddc 源存在重复条目: {rel}")
        seen.add(rel)
        entries.append((rel, p.read_bytes()))
    if not entries:
        raise RuntimeError("assets/ddc 无 .vdc 校准文件，拒绝生成空包")
    entries.sort(key=lambda kv: kv[0])
    return entries, len(entries)


def zip_bytes(entries: list[tuple[str, bytes]]) -> bytes:
    """把条目打成确定性 zip 字节串（固定时间戳/权限/压缩参数）。"""
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_DEFLATED,
                         compresslevel=COMPRESS_LEVEL) as zout:
        for name, data in entries:
            zi = zipfile.ZipInfo(name, date_time=FIXED_DATE)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            zout.writestr(zi, data)
    return buf.getvalue()


def _write_atomic(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_bytes(data)
    tmp.replace(path)


def _size_mb(n: int) -> str:
    return f"{n / (1024 * 1024):.2f} MB"


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    check_only = "--check" in args
    unknown = [a for a in args if a != "--check"]
    if unknown:
        print(f"错误: 未知参数 {unknown}")
        return 2

    try:
        core_entries, core_stats = build_core_entries()
        addon_entries, addon_count = build_addon_entries()
    except (RuntimeError, OSError) as exc:
        print(f"错误: {exc}")
        return 1

    core_data = zip_bytes(core_entries)
    addon_data = zip_bytes(addon_entries)
    dst_core = ANDROID_RES / CORE_NAME
    dst_ddc = ANDROID_RES / DDC_NAME

    if check_only:
        ok = True
        for dst, data in ((dst_core, core_data), (dst_ddc, addon_data)):
            if not dst.is_file():
                print(f"FAIL  {dst.name} 不存在")
                ok = False
            elif dst.read_bytes() != data:
                print(f"FAIL  {dst.name} 与源资产不一致（请运行 build_android_assets.py）")
                ok = False
            else:
                print(f"OK    {dst.name} {_size_mb(len(data))}")
        return 0 if ok else 1

    try:
        _write_atomic(dst_core, core_data)
        _write_atomic(dst_ddc, addon_data)
    except OSError as exc:
        print(f"错误: 写入失败: {exc}")
        return 1

    c = core_stats["counts"]
    print(
        f"  • {CORE_NAME}: {_size_mb(len(core_data))} "
        f"（{core_stats['entries']} 条：milkdrop {c['milkdrop']} / "
        f"liveprog {c['liveprog']} / 轻量卷积 {c['convolver']} "
        f"({_size_mb(core_stats['convolver_bytes'])}) / plugins {c['plugins']}）"
    )
    print(
        f"  • {DDC_NAME}: {_size_mb(len(addon_data))} "
        f"（{addon_count} 条，全部 .vdc）"
    )
    print(f"\n完成：Android 内置资源已生成到 {ANDROID_RES}")
    print("提醒：内容变化需 resource_unpacker.dart 的 "
          "kResourceBundleVersion +1（老设备靠它触发重解包）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
