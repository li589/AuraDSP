#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""build_android_assets.py — 由桌面资源包派生 Android 内置轻量包。

背景（code_review_2026_12_05 Medium）：Android 内置
`auradsp-resource-core.zip` 历史上直接复制桌面 core 包，白背约 9.7MB
桌面 CLAP 插件二进制（lsp-plugins-clap-win/linux.clap）——Android 构建
`AURADSP_ENABLE_PLUGINS=OFF`，插件宿主整体裁剪，这些二进制永远无法加载。

口径：
- 输入为 `build_packages.py` 产出的桌面包（`dist/resources/`），本脚本
  只做「减法派生」，不重新组织资产；
- core 包剔除 `plugins/` 下的桌面插件二进制（`.clap` / `.so`），保留随附
  许可证与 README——`ResourceUnpacker.kResourceRequiredKinds` 与
  `smoke_android_resource_pack` 都要求解包后 `plugins/` 类别存在且非空，
  而 LGPL 许可证文本只有随二进制分发才是义务，保留纯粹是为满足结构契约；
- 包内 `manifest.json` 同步剔除被删条目并修正 `total_files`——半包不得
  当完整包（与 build_packages.py 的 LSP-4 同口径）；
- 两份 zip 都重写为固定时间戳：同一输入产出同一字节，git diff 可信
  （历史上 ddc 包两侧内容相同但 zip 时间戳不同，hash 恒漂移）。

注意：`resource_unpacker.dart` 的 `kResourceBundleVersion` 在随包资源
内容变化时必须 +1，否则老设备吃版本戳短路、不重新解包。
"""

import json
import sys
import zipfile
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

PROJECT_ROOT = Path(__file__).resolve().parents[3]  # tools/themes/<pkg>/ -> repo
DIST_DIR = PROJECT_ROOT / "dist" / "resources"
ANDROID_RES = (PROJECT_ROOT / "app" / "auradsp_app" / "android" / "app"
               / "src" / "main" / "assets" / "resources")

CORE_NAME = "auradsp-resource-core.zip"
DDC_NAME = "auradsp-addon-headphone-ddc.zip"

# 固定 zip 时间戳（1980-01-01 是 ZIP 格式可表示的最早时间），保证可复现。
FIXED_DATE = (1980, 1, 1, 0, 0, 0)

# 桌面插件二进制后缀：Android 插件宿主整体裁剪，永不加载。
DESKTOP_PLUGIN_SUFFIXES = (".clap", ".so")


def _is_desktop_plugin_binary(name: str) -> bool:
    return name.startswith("plugins/") and name.lower().endswith(
        DESKTOP_PLUGIN_SUFFIXES)


def derive_android_core(src: Path, dst: Path) -> tuple[int, int]:
    """读桌面 core 包，剔除桌面插件二进制后写 Android 版。返回
    (剔除数, 保留数)。失败一律抛异常，调用方非零退出（fail-closed）。"""
    dropped: list[str] = []
    kept: list[tuple[str, bytes]] = []
    manifest: dict | None = None

    seen_names: set[str] = set()
    with zipfile.ZipFile(src, "r") as zin:
        for info in zin.infolist():
            # TLS-166：路径归一（反斜杠写法）+ 重复条目报错
            name = info.filename.replace("\\", "/")
            if name in seen_names:
                raise RuntimeError(f"{src.name} 含重复条目: {name}")
            seen_names.add(name)
            if _is_desktop_plugin_binary(name):
                dropped.append(name)
                continue
            data = zin.read(name)
            if name == "manifest.json":
                manifest = json.loads(data.decode("utf-8"))
                continue
            kept.append((name, data))

    if manifest is None:
        raise RuntimeError(f"{src.name} 缺 manifest.json，疑似非本流水线产物")

    # TLS-166：结构校验不止 plugins——类别齐备 + 确有剔除
    if not dropped:
        raise RuntimeError(
            "未剔除任何桌面插件二进制：输入疑似非桌面 core 包"
            "（或已是 Android 派生版）")
    kept_names = [n for n, _ in kept]
    # 类别口径对齐 resource_unpacker.dart kResourceRequiredKinds
    for prefix in ("convolver/", "ddc/", "liveprog/", "plugins/",
                   "milkdrop/"):
        if not any(n.startswith(prefix) for n in kept_names):
            raise RuntimeError(f"剔除后缺类别 {prefix}，拒绝派生残缺包")
    if not any(n.lower().endswith(".vdc") for n in kept_names):
        raise RuntimeError("core 包内无 .vdc 校准文件，拒绝派生残缺包")
    # manifest 同步剔除被删条目、修正 total_files（路径归一后比对）。
    dropped_set = set(dropped)
    items = [it for it in manifest.get("items", [])
             if str(it.get("relative_path", "")).replace("\\", "/")
             not in dropped_set]
    seen_rel: set[str] = set()
    deduped_items = []
    for it in items:
        rel = str(it.get("relative_path", ""))
        if rel in seen_rel:
            continue
        seen_rel.add(rel)
        deduped_items.append(it)
    items = deduped_items
    manifest["items"] = items
    manifest["total_files"] = len(kept)
    manifest["description"] = (
        manifest.get("description", "")
        + "（Android 派生版：已剔除桌面插件二进制）")
    kept.append(("manifest.json",
                 json.dumps(manifest, indent=2,
                            ensure_ascii=False).encode("utf-8")))

    # 结构契约：plugins/ 类别必须仍有文件（解包器与 smoke 门禁都要求）。
    if not any(n.startswith("plugins/") for n, _ in kept):
        raise RuntimeError(
            "剔除后 plugins/ 类别为空：许可证/README 应保留，"
            "请检查桌面 core 包内容")

    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_suffix(".tmp")
    with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED,
                         compresslevel=6) as zout:
        for name, data in kept:
            zi = zipfile.ZipInfo(name, date_time=FIXED_DATE)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            zout.writestr(zi, data)
    tmp.replace(dst)
    return len(dropped), len(kept)


def normalize_zip(src: Path, dst: Path) -> int:
    """不改内容，只重打包为固定时间戳（消除 zip 元数据漂移）。
    TLS-166：重复条目报错、ddc 包必须含 .vdc。"""
    entries: list[tuple[str, bytes]] = []
    seen: set[str] = set()
    with zipfile.ZipFile(src, "r") as zin:
        for info in zin.infolist():
            name = info.filename.replace("\\", "/")
            if name in seen:
                raise RuntimeError(f"{src.name} 含重复条目: {name}")
            seen.add(name)
            entries.append((name, zin.read(info.filename)))
    if src.name == DDC_NAME and not any(
            n.lower().endswith(".vdc") for n, _ in entries):
        raise RuntimeError(f"{src.name} 内无 .vdc 校准文件，拒绝派生")
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_suffix(".tmp")
    with zipfile.ZipFile(tmp, "w", compression=zipfile.ZIP_DEFLATED,
                         compresslevel=6) as zout:
        for name, data in entries:
            zi = zipfile.ZipInfo(name, date_time=FIXED_DATE)
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.external_attr = 0o644 << 16
            zout.writestr(zi, data)
    tmp.replace(dst)
    return len(entries)


def _size_mb(p: Path) -> str:
    return f"{p.stat().st_size / (1024 * 1024):.2f} MB"


def main() -> int:
    src_core = DIST_DIR / CORE_NAME
    src_ddc = DIST_DIR / DDC_NAME
    for p in (src_core, src_ddc):
        if not p.is_file():
            print(f"错误: 缺输入 {p}，请先运行 "
                  f"tools/themes/resource_pipeline/build_packages.py")
            return 1

    dst_core = ANDROID_RES / CORE_NAME
    before = _size_mb(dst_core) if dst_core.is_file() else "（不存在）"
    try:
        dropped, kept = derive_android_core(src_core, dst_core)
    except (RuntimeError, zipfile.BadZipFile, KeyError, ValueError) as exc:
        print(f"错误: {exc}")
        return 1
    print(f"  • {CORE_NAME}: {before} -> {_size_mb(dst_core)} "
          f"（剔除桌面插件二进制 {dropped} 个，保留 {kept} 条）")

    dst_ddc = ANDROID_RES / DDC_NAME
    try:
        n = normalize_zip(src_ddc, dst_ddc)
    except (RuntimeError, zipfile.BadZipFile) as exc:
        print(f"错误: {exc}")
        return 1
    print(f"  • {DDC_NAME}: {_size_mb(dst_ddc)} "
          f"（{n} 条，仅归一化时间戳）")

    print(f"\n完成：Android 内置资源已派生到 {ANDROID_RES}")
    print("提醒：内容变化需 resource_unpacker.dart 的 "
          "kResourceBundleVersion +1（老设备靠它触发重解包）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
