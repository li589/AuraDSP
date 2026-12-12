#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_lsp125_plugin_licenses.py — 随包插件许可证与清单字段契约
（LSP-1/LSP-2/LSP-5）。

背景：
- LSP-1：assets/plugins/clap/README 声称随包附 GPLv3/LGPLv3
  全文（COPYING + COPYING.LESSER），实际仓库里根本没有这两
  个文件，且打包扫描只收 .clap/.so——放进去也会被过滤。
- LSP-2：传递依赖（libsndfile/cairo LGPL-2.1、FreeType FTL、
  Mesa MIT）无任何 notices 随包（审理报告 §8 第 2 条要求
  各自许可证文本一并随包）。
- LSP-5：synthetic plugin 清单条目无 hash/版本/license/
  源码字段，包内单文件不可验、LGPL 标版本要求无载体。

断言分两层：
  1. 仓库层：COPYING/COPYING.LESSER 存在且哈希等于自用户
     source/lsp-plugins 克隆逐字取回的上游文本；
     THIRD_PARTY_NOTICES.md 存在且含四家依赖名 + 三份全文
     标志段（LGPL-2.1 / FTL / MIT）。
  2. 黑盒层：临时树打包后 core/full 两包都含三份许可证
     文件（字节与仓库一致）；core 清单的 plugin 条目含
     实算 hash_md5、version、license、source 字段。
"""
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "tools" / "themes" / "resource_pipeline" / "build_packages.py"
PLUGINS = ROOT / "assets" / "plugins"

# 自 source/lsp-plugins（master@2df6eea0）克隆逐字取回的上游文本。
# 上游原文件为 CRLF；本仓 .gitattributes 统一 LF，故钉的是
# LF 归一化后的哈希（正文逐字一致，仅换行符不同）。比对前
# 先把读到的字节归一化，工作区是 CRLF/LF 都不误报。
UPSTREAM_SHA256 = {
    "COPYING": "3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986",
    "COPYING.LESSER": "e3a994d82e644b03a792a930f574002658412f62407f5fee083f2555c5f23118",
}

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def sha256(p: Path) -> str:
    data = p.read_bytes().replace(b"\r\n", b"\n")
    return hashlib.sha256(data).hexdigest()


# ---- 1. 仓库层 ----
for name, want in UPSTREAM_SHA256.items():
    f = PLUGINS / "clap" / name
    check(f"仓库含 clap/{name} 且为上游原文", f.is_file() and sha256(f) == want,
          "缺失或哈希不符" if f.is_file() else "文件缺失")

notices = PLUGINS / "THIRD_PARTY_NOTICES.md"
notices_text = notices.read_text(encoding="utf-8") if notices.is_file() else ""
check("仓库含 THIRD_PARTY_NOTICES.md", notices.is_file())
for needle in ("libsndfile", "cairo", "FreeType", "Mesa",
               "Version 2.1, February 1999",
               "The FreeType Project LICENSE",
               "Permission is hereby granted, free of charge"):
    check(f"notices 含「{needle[:28]}」", needle in notices_text)

# ---- 2. 黑盒层 ----
with tempfile.TemporaryDirectory(prefix="lsp125_") as _tmp:
    tmp = Path(_tmp)
    script_dir = tmp / "tools" / "themes" / "resource_pipeline"
    script_dir.mkdir(parents=True)
    shutil.copy(SRC, script_dir / "build_packages.py")
    assets = tmp / "assets"
    (assets / "ir").mkdir(parents=True)
    (assets / "ir" / "test.wav").write_bytes(b"RIFF-test")
    (assets / "manifest.json").write_text(json.dumps({
        "items": [{
            "id": "ir-test", "relative_path": "ir/test.wav", "tier": "core",
            "type": "convolver", "category": "01_test",
        }],
        "build_date": "lsp125-test",
    }), encoding="utf-8")
    clap_dir = assets / "plugins" / "clap"
    clap_dir.mkdir(parents=True)
    clap_bytes = b"CLAP-dummy-lsp125"
    (clap_dir / "lsp-plugins-clap-win.clap").write_bytes(clap_bytes)
    for name in ("COPYING", "COPYING.LESSER"):
        src_f = PLUGINS / "clap" / name
        if src_f.is_file():
            shutil.copy(src_f, clap_dir / name)
    if notices.is_file():
        shutil.copy(notices, assets / "plugins" / "THIRD_PARTY_NOTICES.md")

    r = subprocess.run(
        [sys.executable, str(script_dir / "build_packages.py")],
        capture_output=True, text=True, encoding="utf-8", errors="replace",
        timeout=300)
    check("打包退出码 == 0", r.returncode == 0,
          f"rc={r.returncode}, tail={r.stdout[-200:]!r}")

    want_entries = {
        "plugins/clap/COPYING": PLUGINS / "clap" / "COPYING",
        "plugins/clap/COPYING.LESSER": PLUGINS / "clap" / "COPYING.LESSER",
        "plugins/THIRD_PARTY_NOTICES.md": notices,
    }
    for pack in ("core", "full"):
        zp = tmp / "dist" / "resources" / f"auradsp-resource-{pack}.zip"
        if not zp.exists():
            check(f"{pack} 包已生成", False)
            continue
        with zipfile.ZipFile(zp) as zf:
            names = set(zf.namelist())
            for entry, repo_file in want_entries.items():
                ok = entry in names and repo_file.is_file() and \
                    zf.read(entry) == repo_file.read_bytes()
                check(f"{pack} 包含 {entry}（字节一致）", ok)
            if pack == "core":
                manifest = json.loads(zf.read("manifest.json"))
                plugins = [it for it in manifest["items"]
                           if it.get("type") == "plugin"]
                check("core 清单含 plugin 条目", len(plugins) == 1)
                if plugins:
                    e = plugins[0]
                    check("plugin 条目 hash_md5 实算一致",
                          e.get("hash_md5") ==
                          hashlib.md5(clap_bytes).hexdigest(),
                          f"got {e.get('hash_md5')!r}")
                    check("plugin 条目 version == 1.2.35",
                          e.get("version") == "1.2.35", f"got {e.get('version')!r}")
                    check("plugin 条目 license 标 LGPL",
                          "LGPL" in str(e.get("license", "")),
                          f"got {e.get('license')!r}")
                    check("plugin 条目 source 指上游",
                          "lsp-plugins" in str(e.get("source", "")),
                          f"got {e.get('source')!r}")

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
