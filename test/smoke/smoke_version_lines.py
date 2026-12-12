#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check_version_lines — 三产品线版本一致性门禁（2026-12-12）。

背景
----
AuraDSP 有三条版本线（见 `docs/10-架构/版本线与发行规范-2026-12-12.md`）：

  主线 App   app/auradsp_app/pubspec.yaml      version: X.Y.Z
  Root 模块  core/android/ksu_module/module.prop  version= / versionCode=
  资源包      Release tag `resources-v*`（无本地文件，跳过）

本门禁钉住三条容易出错的约束：

  [V1] module.prop 的 versionCode **必须**等于 version 按
       `major*1000000 + minor*1000 + patch` 算出的值；
       `-rcN` 后缀时再加 N（rc1 → +1，rc2 → +2）。
       —— Magisk 用它判重，算错会导致「装不上新版本」或「把旧版当新版」。

  [V2] Root 模块的 version 应**跟随 App**（默认同版本），
       允许两种合法偏离：
         a) 加 `-rcN` 预发布后缀；
         b) 写成 `App版本.补丁号`（如 0.1.0.1）表示只修了模块自身。
       其余不一致一律判红，避免两条线悄悄漂移。

  [V3] module.prop 的 id 必须是 `auradsp_jdsp`
       —— 改了 Magisk 会把它当新模块安装，而非升级。

用法：
  python tools/run.py check-version-lines
  python test/smoke/smoke_version_lines.py
"""
import re
import sys
from pathlib import Path

# 本文件在 test/smoke/ -> 上跳两层是仓库根
ROOT = Path(__file__).resolve().parents[2]

PUBSPEC = ROOT / "app" / "auradsp_app" / "pubspec.yaml"
MODULE_PROP = ROOT / "core" / "android" / "ksu_module" / "module.prop"
MODULE_ID = "auradsp_jdsp"

FAILS = []


def check(ok, msg):
    print(("  PASS " if ok else "  FAIL ") + msg)
    if not ok:
        FAILS.append(msg)


def read_app_version() -> str:
    text = PUBSPEC.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*(\S+)", text, re.M)
    return m.group(1) if m else ""


def parse_props(text: str) -> dict[str, str]:
    out = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        out[k.strip()] = v.strip()
    return out


def expected_code(version: str) -> int | None:
    """按规则算 versionCode：base = maj*1e6 + min*1e3 + patch；rcN 再加 N。"""
    m = re.match(r"^(\d+)\.(\d+)\.(\d+)(?:\.(\d+))?(?:-rc(\d+))?$", version)
    if not m:
        return None
    maj, mnr, pat, fourth, rc = m.groups()
    base = int(maj) * 1_000_000 + int(mnr) * 1_000 + int(pat)
    if rc:
        return base + int(rc)
    if fourth:
        # App 版本.补丁号 形态：把补丁号折进末位
        return base + int(fourth)
    return base


def main() -> int:
    print("=" * 64)
    print("  三产品线版本一致性")
    print("=" * 64)

    # 版本源文件是本门禁的**权威输入**，缺失必须判红——
    # 返回 0 会让 check-version-lines 与 smoke 套件在没真正校验任何东西的
    # 情况下显示成功（Codex review #45 P2 指出）。
    def _rel(p: Path) -> str:
        try:
            return str(p.relative_to(ROOT))
        except ValueError:
            return str(p)          # 不在仓库下（或不存在）时直接给原路径

    missing_inputs = [_rel(p) for p in (PUBSPEC, MODULE_PROP)
                      if not p.is_file()]
    check(not missing_inputs,
          "[V0] 版本源文件存在"
          + (f"  缺={missing_inputs}" if missing_inputs else ""))
    if missing_inputs:
        print("=" * 64)
        print(f"smoke_version_lines: FAIL ({len(FAILS)})")
        print("  版本门禁无法校验：源文件缺失。请确认路径未被移动。")
        return 1

    app_ver = read_app_version()
    props = parse_props(MODULE_PROP.read_text(encoding="utf-8"))
    mod_ver = props.get("version", "")
    mod_code = props.get("versionCode", "")

    print(f"  App   = {app_ver}")
    print(f"  模块  = {mod_ver}  (versionCode={mod_code})")

    # ── [V3] 模块 ID 不得变 ────────────────────────────────
    check(props.get("id") == MODULE_ID,
          f"[V3] module.prop id == {MODULE_ID}"
          + ("" if props.get("id") == MODULE_ID else f"  实际={props.get('id')}"))

    # ── [V1] versionCode 可计算 ────────────────────────────
    want = expected_code(mod_ver)
    if want is None:
        check(False, f"[V1] version={mod_ver} 不符合 X.Y.Z[-rcN] 格式")
    else:
        try:
            got = int(mod_code)
        except ValueError:
            got = None
        check(got == want,
              f"[V1] versionCode 符合规则（{mod_ver} -> {want}，实际={mod_code}）")

    # ── [V2] 模块版本跟随 App ──────────────────────────────
    legal = False
    if mod_ver == app_ver:
        legal = True
    elif re.match(rf"^{re.escape(app_ver)}-rc\d+$", mod_ver):
        legal = True          # 预发布
    elif re.match(rf"^{re.escape(app_ver)}\.\d+$", mod_ver):
        legal = True          # 只修模块自身
    check(legal,
          f"[V2] 模块版本跟随 App（App={app_ver}，模块={mod_ver}）"
          + ("" if legal else "：既不同版本、也非 -rcN / .补丁号"))

    print("=" * 64)
    if FAILS:
        print(f"smoke_version_lines: FAIL ({len(FAILS)})")
        print("  规则见 docs/10-架构/版本线与发行规范-2026-12-12.md")
        return 1
    print("smoke_version_lines: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
