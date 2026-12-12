#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_lsp3_plugin_standalone.py — 插件分发形态（LSP-3，用户裁定
2026-11-30）：独立分平台 zip + core/full 均携带完整插件。

裁定口径：
  1. 插件另出独立形态包 auradsp-plugins-{win,linux}-x64.zip（挂资源
     版本线单独分发），每包只含本平台二进制 + 随附许可证/声明，
     内置 manifest 标 package_type=plugins 与 platform；
  2. 资源 core 包与 full 包仍都携带**完整**插件集（双平台都在，
     平台过滤在 packkit 落盘侧按目标平台做，见 LSP-6）。

黑盒：把 build_packages.py 复制进临时树（PROJECT_ROOT 按脚本位置
推导），备齐双平台假插件与许可证，子进程运行后查四只 zip。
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


def make_tree(tmp: Path) -> Path:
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
    (assets / "manifest.json").write_text(
        json.dumps({"items": items, "build_date": "lsp3-test"}),
        encoding="utf-8")
    clap_dir = assets / "plugins" / "clap"
    clap_dir.mkdir(parents=True)
    for lic in ("COPYING", "COPYING.LESSER"):
        (clap_dir / lic).write_text("dummy license", encoding="utf-8")
    (clap_dir / "README.md").write_text("dummy readme", encoding="utf-8")
    (assets / "plugins" / "THIRD_PARTY_NOTICES.md").write_text(
        "dummy notices", encoding="utf-8")
    (clap_dir / "lsp-plugins-clap-win.clap").write_bytes(b"CLAP-win")
    (clap_dir / "lsp-plugins-clap-linux.clap").write_bytes(b"CLAP-linux")
    (assets / "plugins" / "lsp-plugins-linux-x64.so").write_bytes(b"SO-linux")
    return tmp


def zip_names(path):
    with zipfile.ZipFile(path) as zf:
        return set(zf.namelist())


def zip_manifest(path):
    with zipfile.ZipFile(path) as zf:
        return json.loads(zf.read("manifest.json").decode("utf-8"))


def main():
    with tempfile.TemporaryDirectory(prefix="lsp3_") as _tmp:
        tmp = make_tree(Path(_tmp))
        r = subprocess.run(
            [sys.executable, str(tmp / "tools" / "themes" / "resource_pipeline"
                                 / "build_packages.py")],
            capture_output=True, text=True, encoding="utf-8",
            errors="replace", timeout=300)
        check("构建成功 rc==0", r.returncode == 0,
              f"rc={r.returncode}, tail={r.stdout[-200:]!r}")

        dist = tmp / "dist" / "resources"
        win_zip = dist / "auradsp-plugins-win-x64.zip"
        linux_zip = dist / "auradsp-plugins-linux-x64.zip"
        core_zip = dist / "auradsp-resource-core.zip"
        full_zip = dist / "auradsp-resource-full.zip"

        check("独立 win 包存在", win_zip.exists())
        check("独立 linux 包存在", linux_zip.exists())

        if win_zip.exists():
            names = zip_names(win_zip)
            check("win 包含 win 插件", "plugins/clap/lsp-plugins-clap-win.clap" in names)
            check("win 包不含 linux 插件",
                  "plugins/clap/lsp-plugins-clap-linux.clap" not in names)
            check("win 包不含 .so",
                  not any(n.endswith(".so") for n in names))
            check("win 包随附许可证",
                  "plugins/clap/COPYING" in names
                  and "plugins/THIRD_PARTY_NOTICES.md" in names)
            man = zip_manifest(win_zip)
            check("win 包 manifest 标 plugins/win",
                  man.get("package_type") == "plugins" and man.get("platform") == "win",
                  f"{man.get('package_type')}/{man.get('platform')}")

        if linux_zip.exists():
            names = zip_names(linux_zip)
            check("linux 包含 linux 插件",
                  "plugins/clap/lsp-plugins-clap-linux.clap" in names)
            check("linux 包含 .so", "plugins/lsp-plugins-linux-x64.so" in names)
            check("linux 包不含 win 插件",
                  "plugins/clap/lsp-plugins-clap-win.clap" not in names)
            check("linux 包随附许可证",
                  "plugins/clap/COPYING" in names
                  and "plugins/THIRD_PARTY_NOTICES.md" in names)
            man = zip_manifest(linux_zip)
            check("linux 包 manifest 标 plugins/linux",
                  man.get("package_type") == "plugins" and man.get("platform") == "linux",
                  f"{man.get('package_type')}/{man.get('platform')}")

        for label, zp in (("core", core_zip), ("full", full_zip)):
            check(f"{label} 包存在", zp.exists())
            if zp.exists():
                names = zip_names(zp)
                check(f"{label} 包携带完整插件（双平台）",
                      "plugins/clap/lsp-plugins-clap-win.clap" in names
                      and "plugins/clap/lsp-plugins-clap-linux.clap" in names)

        print("smoke_lsp3_plugin_standalone: %s" % ("FAIL" if FAIL else "PASS"))
        return 1 if FAIL else 0



if __name__ == "__main__":
    sys.exit(main())
