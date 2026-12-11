#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_lsp68_plugin_platform.py — 插件平台路由与扫描白名单
（LSP-6 / LSP-8 契约）。

LSP-6：资源 README 声称按平台只内置对应份，实际 core/full
都含 win+linux 两份 .clap（约 29MB 冗余）；且 packkit 合并时
_extract_pack 无平台过滤、_clear_tier_content 不清 plugins/，
staging 残留的旧/异平台 .clap 会原样进交付包。本 smoke 以
apply_resources(platform=...) 黑盒验证：
  A. windows 目标：full 包只落 win 份，linux 份被过滤；
     staging 预置的 stale linux 份与杂散 .clap 被清掉。
  B. linux 目标：对称，只落 linux 份。

LSP-8：build_packages 插件扫描后缀过宽——assets/plugins 下
任何 .clap/.so 都被打包。冻结命名为 lsp-plugins-clap-{平台}.clap
（.so 限 lsp-plugins 前缀）。以子进程黑盒验证：
  C. 合规插件 + random.so 杂散 → 出包成功但 random.so 不入包；
  D. 只有 random.so（无合规插件）→ 扫空集 fail-closed（rc != 0）。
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
PLUGINS = ROOT / "assets" / "plugins"
sys.path.insert(0, str(ROOT / "installer"))

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


# ---- LSP-6：packkit 平台过滤 + plugins 清底 ----
from packkit.resources import apply_resources  # noqa: E402


def make_staging(base: Path) -> Path:
    staging = base / "staging"
    res = staging / "resources"
    (res / "convolver").mkdir(parents=True)
    (res / "convolver" / "old.wav").write_bytes(b"old-ir")
    clap = res / "plugins" / "clap"
    clap.mkdir(parents=True)
    # staging 底料：上一轮残留的 linux 份 + 杂散文件
    (clap / "lsp-plugins-clap-linux.clap").write_bytes(b"STALE-linux")
    (clap / "stray.clap").write_bytes(b"stray")
    (res / "manifest.json").write_text("{}", encoding="utf-8")
    return staging


def make_packs(base: Path) -> Path:
    packs = base / "packs"
    packs.mkdir(parents=True)
    with zipfile.ZipFile(packs / "auradsp-resource-full.zip", "w") as zf:
        zf.writestr("convolver/new.wav", b"new-ir")
        zf.writestr("plugins/clap/lsp-plugins-clap-win.clap", b"WIN")
        zf.writestr("plugins/clap/lsp-plugins-clap-linux.clap", b"LINUX")
        zf.writestr("plugins/clap/COPYING", b"license")
    return packs


for platform, want, unwanted in (
        ("windows", "lsp-plugins-clap-win.clap",
         "lsp-plugins-clap-linux.clap"),
        ("linux", "lsp-plugins-clap-linux.clap",
         "lsp-plugins-clap-win.clap")):
    _tmp_obj = tempfile.TemporaryDirectory(prefix=f"lsp6_{platform}_")
    base = Path(_tmp_obj.name)
    staging = make_staging(base)
    packs = make_packs(base)
    try:
        apply_resources(staging, "full", packs, False, platform=platform)
        rc_ok = True
    except TypeError as e:
        rc_ok = False
        check(f"LSP-6 {platform}: apply_resources 接受 platform 参数",
              False, str(e))
    if rc_ok:
        clap = staging / "resources" / "plugins" / "clap"
        names = {p.name for p in clap.iterdir()} if clap.is_dir() else set()
        check(f"LSP-6 {platform}: 只落本平台插件份", want in names,
              f"names={sorted(names)}")
        check(f"LSP-6 {platform}: 异平台份被过滤/清底",
              unwanted not in names, f"names={sorted(names)}")
        check(f"LSP-6 {platform}: 杂散 .clap 底料被清",
              "stray.clap" not in names, f"names={sorted(names)}")
        check(f"LSP-6 {platform}: convolver 以包为准",
              (staging / "resources" / "convolver" / "new.wav").is_file()
              and not (staging / "resources" / "convolver" / "old.wav")
              .exists())
    _tmp_obj.cleanup()

# ---- LSP-8：build_packages 扫描白名单（子进程黑盒） ----


def make_tree(tmp: Path, plugin_files: list[str]) -> Path:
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
        "build_date": "lsp8-test",
    }), encoding="utf-8")
    clap_dir = assets / "plugins" / "clap"
    clap_dir.mkdir(parents=True)
    for name in plugin_files:
        (clap_dir / name).write_bytes(b"BIN-" + name.encode())
    for name in ("COPYING", "COPYING.LESSER"):
        src_f = PLUGINS / "clap" / name
        if src_f.is_file():
            shutil.copy(src_f, clap_dir / name)
    notices = PLUGINS / "THIRD_PARTY_NOTICES.md"
    if notices.is_file():
        shutil.copy(notices, assets / "plugins" / "THIRD_PARTY_NOTICES.md")
    return tmp


def run_tree(tmp: Path):
    script = tmp / "tools" / "themes" / "resource_pipeline" / "build_packages.py"
    return subprocess.run(
        [sys.executable, str(script)],
        capture_output=True, text=True, encoding="utf-8", errors="replace",
        timeout=300)


with tempfile.TemporaryDirectory(prefix="lsp8_") as _tmp:
    # C：合规插件 + 杂散 random.so
    tmp = make_tree(Path(_tmp), ["lsp-plugins-clap-win.clap", "random.so"])
    r = run_tree(tmp)
    check("LSP-8 C: 出包成功", r.returncode == 0,
          f"rc={r.returncode}, tail={r.stdout[-200:]!r}")
    zp = tmp / "dist" / "resources" / "auradsp-resource-core.zip"
    if zp.exists():
        with zipfile.ZipFile(zp) as zf:
            names = set(zf.namelist())
        check("LSP-8 C: 合规插件入包",
              "plugins/clap/lsp-plugins-clap-win.clap" in names,
              f"names={sorted(n for n in names if 'plugins' in n)}")
        check("LSP-8 C: random.so 不入包",
              not any("random.so" in n for n in names),
              f"names={sorted(n for n in names if 'plugins' in n)}")
    else:
        check("LSP-8 C: core 包已生成", False)
with tempfile.TemporaryDirectory(prefix="lsp8_") as _tmp:
    # D：只有杂散文件 → fail-closed
    tmp = make_tree(Path(_tmp), ["random.so"])
    r = run_tree(tmp)
    check("LSP-8 D: 无合规插件时拒绝出包", r.returncode != 0,
          f"rc={r.returncode}")

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
