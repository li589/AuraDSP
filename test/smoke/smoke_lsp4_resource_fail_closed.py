#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_lsp4_resource_fail_closed.py — 资源打包三层静默必须 fail-closed
（LSP-4 黑盒子进程契约）。

背景：build_packages.py 此前三层静默出包——
  1. assets/plugins 扫空集（.clap 被 .gitignore 排除，干净检出上
     恒为空）时零提示照常「全部成功」，插件凭空消失；
  2. build_zip 对清单内缺失文件静默跳过，manifest 的
     total_files 仍按应含数写、与实际脱节；
  3. __main__ 丢弃 run_packaging() 返回值，失败退出码恒 0。

本 smoke 把 build_packages.py 复制进临时树（其 PROJECT_ROOT
按脚本位置推导），以子进程黑盒验证：
  A. plugins 为空 → 退出码 != 0 且不生成 core zip；
  B. 清单文件缺失 → 退出码 != 0；
  C. 对照组（文件与插件齐备）→ 退出码 0，core zip 的
     manifest.total_files 与实际条目数一致。
"""
import json
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "tools" / "themes" / "resource_pipeline" / "build_packages.py"

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def make_tree(tmp: Path, with_plugin: bool, with_ghost: bool) -> Path:
    script_dir = tmp / "tools" / "themes" / "resource_pipeline"
    script_dir.mkdir(parents=True)
    shutil.copy(SRC, script_dir / "build_packages.py")
    assets = tmp / "assets"
    (assets / "ir").mkdir(parents=True)
    (assets / "ir" / "test.wav").write_bytes(b"RIFF-test")
    items = [{
        "id": "ir-test",
        "relative_path": "ir/test.wav",
        "tier": "core",
        "type": "convolver",
        "category": "01_test",
    }]
    if with_ghost:
        items.append({
            "id": "ir-ghost",
            "relative_path": "ir/ghost.wav",
            "tier": "core",
            "type": "convolver",
            "category": "01_test",
        })
    (assets / "manifest.json").write_text(
        json.dumps({"items": items, "build_date": "lsp4-test"}),
        encoding="utf-8")
    # LSP-1/2 后：有插件二进制时许可证文件为出包前置条件，
    # 本 smoke 的对照组须备齐（内容真伪由 LSP-125 smoke 守）。
    (assets / "plugins" / "clap").mkdir(parents=True, exist_ok=True)
    for lic in ("COPYING", "COPYING.LESSER"):
        (assets / "plugins" / "clap" / lic).write_text(
            "dummy license", encoding="utf-8")
    (assets / "plugins" / "THIRD_PARTY_NOTICES.md").write_text(
        "dummy notices", encoding="utf-8")
    if with_plugin:
        (assets / "plugins" / "lsp-plugins-clap-win.clap").write_bytes(b"CLAP-dummy")
    return tmp


def run_case(name, with_plugin, with_ghost):
    """临时树内运行；返回 (rc, core_zip_exists, total_files, actual)。

    事实在 TemporaryDirectory 内提取，退出即清理，不再保留 tmp。"""
    with tempfile.TemporaryDirectory(prefix="lsp4_") as _tmp:
        tmp = make_tree(Path(_tmp), with_plugin, with_ghost)
        r = subprocess.run(
            [sys.executable, str(tmp / "tools" / "themes" / "resource_pipeline"
                                 / "build_packages.py")],
            capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=300)
        core_zip = tmp / "dist" / "resources" / "auradsp-resource-core.zip"
        exists = core_zip.exists()
        total = actual = None
        if exists:
            with zipfile.ZipFile(core_zip) as zf:
                actual = len([n for n in zf.namelist()
                              if n != "manifest.json"])
                total = json.loads(zf.read("manifest.json")).get(
                    "total_files")
        return r, exists, total, actual


# A. plugins 为空
r, core_exists, _total, _actual = run_case(
    "A", with_plugin=False, with_ghost=False)
check("A plugins 为空：退出码 != 0", r.returncode != 0,
      f"rc={r.returncode}")
check("A plugins 为空：不生成 core zip", not core_exists)

# B. 清单文件缺失
r, _exists, _total, _actual = run_case(
    "B", with_plugin=True, with_ghost=True)
check("B 清单文件缺失：退出码 != 0", r.returncode != 0,
      f"rc={r.returncode}")

# C. 对照组成功 + total_files 属实
r, core_exists, total_files, actual = run_case(
    "C", with_plugin=True, with_ghost=False)
check("C 齐备：退出码 == 0", r.returncode == 0,
      f"rc={r.returncode}, tail={r.stdout[-200:]!r}")
if core_exists:
    check("C core manifest.total_files == 实际条目数",
          total_files == actual,
          f"total_files={total_files} actual={actual}")
else:
    check("C core zip 已生成", False)

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
