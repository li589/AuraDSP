"""Android 产物定位、结构校验与归集。

校验只依赖 Python 标准库（zipfile/struct），因此 Windows/Linux CI 同口径：

- APK/AAB 内必须同时有 `libauradsp_engine.so` 与 `libauradsp_audio.so`；
  MilkDrop 桥 `libauradsp_projectm_bridge.so` 也是 Gradle target，一并要求。
- 自家 `.so` 的 PT_LOAD 对齐必须 ≥ 0x4000（Android 15+ 16KB 页要求）。
- KSU 模块 zip 必须包含 `module.prop`、四个脚本与
  `files/libauradsp_effect.so`，且 module.prop 版本与打包上下文一致。
"""

from __future__ import annotations

import shutil
import struct
import zipfile
from datetime import datetime, timezone
from pathlib import Path

from .. import paths
from ..common import die, log, normalize_config
from ..hashing import sha256_file
from ..naming import AndroidArtifactNames
from ..version import resolve_version

REQUIRED_LIBS = (
    "libauradsp_engine.so",
    "libauradsp_audio.so",
    "libauradsp_projectm_bridge.so",
)
KSU_REQUIRED_ENTRIES = (
    "module.prop",
    "post-fs-data.sh",
    "service.sh",
    "customize.sh",
    "uninstall.sh",
    "sepolicy.rule",
    "files/libauradsp_effect.so",
)
MIN_PAGE_ALIGN = 0x4000


def read_module_prop(path: Path | None = None) -> dict[str, str]:
    """读取 KSU `module.prop`（模块版本线的唯一真相源）。"""
    prop_path = path or paths.ANDROID_KSU_MODULE_PROP
    if not prop_path.is_file():
        raise die(f"KSU module.prop 缺失: {prop_path}")
    props: dict[str, str] = {}
    for line in prop_path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        props[key.strip()] = value.strip()
    for key in ("version", "versionCode"):
        if not props.get(key):
            raise die(f"KSU module.prop 缺少 {key}: {prop_path}")
    return props


def module_names(ver: dict[str, str],
                 prop: dict[str, str] | None = None) -> AndroidArtifactNames:
    prop = prop or read_module_prop()
    return AndroidArtifactNames(
        version=ver["AURADSP_VERSION"],
        tag=ver["AURADSP_TAG"],
        module_version=prop["version"],
        module_code=prop["versionCode"],
    )


def elf_load_alignments(data: bytes) -> list[int]:
    """返回 ELF 所有 PT_LOAD 段的 p_align（缺失/损坏抛 ValueError）。"""
    if len(data) < 52 or data[:4] != b"\x7fELF":
        raise ValueError("不是 ELF 文件")
    ei_class = data[4]
    ei_data = data[5]
    if ei_data not in (1, 2):
        raise ValueError("未知 ELF 字节序")
    endian = "<" if ei_data == 1 else ">"

    if ei_class == 2:
        if len(data) < 64:
            raise ValueError("ELF64 头截断")
        phoff = struct.unpack_from(endian + "Q", data, 0x20)[0]
        phentsize = struct.unpack_from(endian + "H", data, 0x36)[0]
        phnum = struct.unpack_from(endian + "H", data, 0x38)[0]
        align_offset, align_fmt, min_phentsize = 48, "Q", 56
    elif ei_class == 1:
        if len(data) < 52:
            raise ValueError("ELF32 头截断")
        phoff = struct.unpack_from(endian + "I", data, 0x1C)[0]
        phentsize = struct.unpack_from(endian + "H", data, 0x2A)[0]
        phnum = struct.unpack_from(endian + "H", data, 0x2C)[0]
        align_offset, align_fmt, min_phentsize = 28, "I", 32
    else:
        raise ValueError("未知 ELF class")

    # INS-75：phentsize 小于 phdr 结构时 p_align 读取必然越界/读垃圾，
    # 先按结构下限拒绝；其余畸形偏移的 struct.error 一律转 ValueError，
    # 让调用方报 problem 而非 traceback。
    if phnum and phentsize < min_phentsize:
        raise ValueError(
            f"ELF phentsize={phentsize} 小于 program header 结构"
            f"（{min_phentsize}）")
    aligns: list[int] = []
    try:
        for i in range(phnum):
            off = phoff + i * phentsize
            if off + phentsize > len(data):
                raise ValueError("ELF program header 截断")
            p_type = struct.unpack_from(endian + "I", data, off)[0]
            if p_type == 1:  # PT_LOAD
                aligns.append(struct.unpack_from(
                    endian + align_fmt, data, off + align_offset)[0])
    except struct.error as exc:
        raise ValueError(f"ELF program header 畸形（{exc}）") from exc
    if not aligns:
        raise ValueError("ELF 没有 PT_LOAD 段")
    return aligns


def _check_elf_entry(z: zipfile.ZipFile, entry: str, problems: list[str]) -> None:
    try:
        aligns = elf_load_alignments(z.read(entry))
    except (ValueError, KeyError, zipfile.BadZipFile, struct.error) as exc:
        problems.append(f"{entry}: ELF 解析失败（{exc}）")
        return
    if min(aligns) < MIN_PAGE_ALIGN:
        problems.append(
            f"{entry}: PT_LOAD 对齐 {min(aligns):#x} < {MIN_PAGE_ALIGN:#x}"
            "（Android 15+ 16KB 页要求）")


def _check_libs(z: zipfile.ZipFile, prefix: str, abi: str,
                problems: list[str]) -> None:
    for lib in REQUIRED_LIBS:
        entry = f"{prefix}{abi}/{lib}"
        if entry not in z.namelist():
            problems.append(f"缺少 {entry}")
            continue
        _check_elf_entry(z, entry, problems)


def _actual_abis(entries: list[str], prefix: str) -> set[str]:
    abis: set[str] = set()
    for name in entries:
        if not name.startswith(prefix):
            continue
        rest = name[len(prefix):]
        parts = rest.split("/")
        if len(parts) >= 2 and parts[0]:
            abis.add(parts[0])
    return abis


def check_apk(path: Path, expected_abis: tuple[str, ...],
              *, allow_extra_abis: bool = False) -> list[str]:
    problems: list[str] = []
    try:
        z = zipfile.ZipFile(path)
    except (OSError, zipfile.BadZipFile) as exc:
        return [f"{path.name}: 不是可读的 APK/zip（{exc}）"]
    with z:
        entries = z.namelist()
        if "AndroidManifest.xml" not in entries:
            problems.append(f"{path.name}: 缺少 AndroidManifest.xml")
        actual = _actual_abis(entries, "lib/")
        missing = set(expected_abis) - actual
        extra = actual - set(expected_abis)
        if missing:
            problems.append(f"{path.name}: 缺少 ABI {', '.join(sorted(missing))}")
        if extra and not allow_extra_abis:
            problems.append(f"{path.name}: 多出 ABI {', '.join(sorted(extra))}")
        for abi in expected_abis:
            _check_libs(z, "lib/", abi, problems)
    return problems


def check_aab(path: Path, expected_abis: tuple[str, ...]) -> list[str]:
    problems: list[str] = []
    try:
        z = zipfile.ZipFile(path)
    except (OSError, zipfile.BadZipFile) as exc:
        return [f"{path.name}: 不是可读的 AAB/zip（{exc}）"]
    with z:
        entries = z.namelist()
        if "base/manifest/AndroidManifest.xml" not in entries:
            problems.append(f"{path.name}: 缺少 base/manifest/AndroidManifest.xml")
        actual = _actual_abis(entries, "base/lib/")
        missing = set(expected_abis) - actual
        extra = actual - set(expected_abis)
        if missing:
            problems.append(f"{path.name}: 缺少 ABI {', '.join(sorted(missing))}")
        # INS-76 集成订正：AGP 对 app bundle 不应用 abiFilters，
        # 依赖 AAR 的 x86_64 .so 恒被打进 base（CI 实证），拒绝即
        # 恒红。发行 ABI 仍须齐全且必需库齐备；多余 ABI 的每个
        # .so 逐个做 ELF/16KB 对齐校验（不要求必需库齐备），
        # 未经校验的 .so 不放行的意图不变。是否在 gradle 侧
        # packaging excludes 掉 x86_64 待 user 裁定（模拟器取舍）。
        for abi in expected_abis:
            _check_libs(z, "base/lib/", abi, problems)
        for abi in sorted(extra):
            for entry in entries:
                if entry.startswith(f"base/lib/{abi}/") \
                        and entry.endswith(".so"):
                    _check_elf_entry(z, entry, problems)
    return problems


def ksu_zip_path(prop: dict[str, str]) -> Path:
    """KSU 模块 zip 产物路径。

    命名以 `core/android/ksu_module/build_module.py` 为准
    （`AuraDSP_Engine_v<version>.zip`；旧格式
    `auradsp_effect_<ver>_code<code>.zip` 已废弃）。
    """
    return paths.ANDROID_KSU_OUT / f"AuraDSP_Engine_v{prop['version']}.zip"


def check_ksu_zip(path: Path, expected_version: str,
                  expected_code: str) -> list[str]:
    problems: list[str] = []
    try:
        z = zipfile.ZipFile(path)
    except (OSError, zipfile.BadZipFile) as exc:
        return [f"{path.name}: 不是可读的 KSU zip（{exc}）"]
    with z:
        entries = set(z.namelist())
        for entry in KSU_REQUIRED_ENTRIES:
            if entry not in entries:
                problems.append(f"{path.name}: 缺少 {entry}")
        try:
            prop_text = z.read("module.prop").decode("utf-8", errors="replace")
        except KeyError:
            prop_text = ""
        # INS-71：缺键/空值/重复键即 problem（与 read_module_prop 对
        # 源 prop 的守卫同口径），不得因 falsy 跳过版本比对放行。
        seen: dict[str, list[str]] = {"version": [], "versionCode": []}
        for line in prop_text.splitlines():
            stripped = line.strip()
            for key in seen:
                if stripped.startswith(f"{key}="):
                    seen[key].append(stripped.split("=", 1)[1].strip())
        for key, expected in (("version", expected_version),
                              ("versionCode", expected_code)):
            values = seen[key]
            if not values:
                problems.append(f"{path.name}: module.prop 缺少 {key}")
            elif len(values) > 1:
                problems.append(
                    f"{path.name}: module.prop {key} 重复定义"
                    f"（{len(values)} 次）")
            elif not values[0]:
                problems.append(f"{path.name}: module.prop {key} 为空")
            elif values[0] != expected:
                problems.append(
                    f"{path.name}: module.prop {key}={values[0]}"
                    f" != {expected}")
    return problems


def artifact_sources(names: AndroidArtifactNames, prop: dict[str, str],
                     *, split: bool = True, universal: bool = True,
                     aab: bool = True, ksu: str = "auto",
                     config: str = "Release") -> dict[str, Path]:
    """按模式给出构建输出路径；`ksu=auto` 仅在 zip 已存在时纳入。

    `config` 决定 Flutter/Gradle 的构建变体（Release/Debug），源文件名与
    AAB 目录随之切换，避免 `--config Debug` 归集到旧 Release 产物。
    """
    cfg = normalize_config(config)
    suffix = "debug" if cfg == "Debug" else "release"
    bundle_dir = (paths.ANDROID_BUNDLE_DIR_DEBUG if cfg == "Debug"
                  else paths.ANDROID_BUNDLE_DIR)
    sources: dict[str, Path] = {}
    if split:
        sources["arm64-v8a"] = paths.ANDROID_APK_DIR / f"app-arm64-v8a-{suffix}.apk"
        sources["armeabi-v7a"] = paths.ANDROID_APK_DIR / f"app-armeabi-v7a-{suffix}.apk"
    if universal:
        sources["universal"] = paths.ANDROID_APK_DIR / f"app-{suffix}.apk"
    if aab:
        sources["aab"] = bundle_dir / f"app-{suffix}.aab"
    if ksu != "skip":
        ksu_path = ksu_zip_path(prop)
        if ksu == "require" or ksu_path.is_file():
            sources["ksu"] = ksu_path
    return sources


def validate_sources(sources: dict[str, Path], prop: dict[str, str]) -> list[str]:
    problems: list[str] = []
    for mode, src in sources.items():
        if not src.is_file():
            problems.append(f"{mode}: 缺少 {src}")
            continue
        if mode == "arm64-v8a":
            problems += check_apk(src, ("arm64-v8a",))
        elif mode == "armeabi-v7a":
            problems += check_apk(src, ("armeabi-v7a",))
        elif mode == "universal":
            # universal 允许带 x86_64（模拟器/老设备），但两个发行 ABI 必须在。
            problems += check_apk(src, ("arm64-v8a", "armeabi-v7a"),
                                  allow_extra_abis=True)
        elif mode == "aab":
            problems += check_aab(src, ("arm64-v8a", "armeabi-v7a"))
        elif mode == "ksu":
            problems += check_ksu_zip(src, prop["version"], prop["versionCode"])
    return problems


def validate_files(files: list[Path], names: AndroidArtifactNames,
                   prop: dict[str, str]) -> list[str]:
    """按交付名反查模式并校验（release.py 的 post_check 用）。

    INS-67：空集/未知交付名/同模式重复一律报 problem——文件集本身
    错了（缺件、改名漂移）时 post_check 不得假绿。模式子集合法
    （如 ksu=skip/auto 缺席），故不要求五模式齐备。
    """
    by_name = {names.build(mode): mode for mode in
               ("arm64-v8a", "armeabi-v7a", "universal", "aab", "ksu")}
    sources: dict[str, Path] = {}
    problems: list[str] = []
    if not files:
        problems.append("交付文件集为空（无任何 Android 产物可校验）")
    for p in files:
        mode = by_name.get(p.name)
        if mode is None:
            problems.append(f"未知交付文件名: {p.name}（不在期望产物名内）")
            continue
        if mode in sources:
            problems.append(f"交付文件重复: {p.name}（模式 {mode} 出现多次）")
            continue
        sources[mode] = p
    problems += validate_sources(sources, prop)
    return problems


def copy_artifacts(sources: dict[str, Path], out_dir: Path,
                   names: AndroidArtifactNames, *,
                   what_if: bool = False) -> dict[str, Path]:
    produced: dict[str, Path] = {}
    if not what_if:
        out_dir.mkdir(parents=True, exist_ok=True)
    for mode, src in sources.items():
        dst = out_dir / names.build(mode)
        if what_if:
            log(f"what-if: {src.name} → {dst.name}")
            produced[mode] = dst
            continue
        if not src.is_file():
            raise die(f"Android 产物缺失: {src}")
        if src.resolve() != dst.resolve():
            if dst.exists():
                dst.chmod(0o666)
                dst.unlink()
            # 2026-12-14：用 copy（非 copy2）交付——copy2 会**保留源文件
            # mtime**，而 Flutter/Gradle 命中缓存时源 APK 的 mtime 可能是
            # 上一轮的，于是 release.py 的「本轮产物新鲜度断言」
            # （assert_fresh_artifacts，mtime 不得早于 pack_started）判红，
            # 明明本轮确实产出了却被判成旧产物。交付件的时间应是「交付
            # 时刻」，语义上也更符合新鲜度检查的意图。
            shutil.copy(src, dst)
            log(f"交付: {dst.name}（{dst.stat().st_size / 1e6:.1f} MB）")
        produced[mode] = dst
    return produced


def write_sha256sums(out_dir: Path, files: list[Path]) -> Path:
    path = out_dir / "SHA256SUMS.txt"
    lines = [f"{sha256_file(p)}  {p.name}"
             for p in sorted(files, key=lambda x: x.name)]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    log(f"哈希清单: {path.name}（{len(lines)} 条，小写，LF）")
    return path


def write_manifest(out_dir: Path, ver: dict[str, str],
                   prop: dict[str, str], files: list[Path],
                   signatures: dict[str, str]) -> Path:
    path = out_dir / "android-manifest.txt"
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    lines = [
        "AuraDSP Android distribution",
        f"generated_at_utc: {now}",
        f"version: {ver['AURADSP_VERSION']}",
        f"tag: {ver['AURADSP_TAG']}",
        f"build: {ver['AURADSP_BUILD']}",
        f"module_version: {prop['version']}",
        f"module_code: {prop['versionCode']}",
        "abis: arm64-v8a, armeabi-v7a",
        "",
        "artifacts (sha256  bytes  name  [signing]):",
    ]
    for p in sorted(files, key=lambda x: x.name):
        sig = signatures.get(p.name, "n/a")
        lines.append(
            f"{sha256_file(p)}  {p.stat().st_size:>12}  {p.name}  [{sig}]")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    log(f"Android 清单: {path.name}")
    return path


def resolve_all(version_override: str | None = None) -> tuple[
        dict[str, str], dict[str, str], AndroidArtifactNames]:
    ver = resolve_version(version_override)
    prop = read_module_prop()
    return ver, prop, module_names(ver, prop)
