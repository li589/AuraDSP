# -*- coding: utf-8 -*-
"""smoke_assets_gate_reverse — D-2 assets 门禁的反向验证（2026-12-12）。

为什么需要本门禁
----------------
`tools/gates/assets_untracked_scan.py` 是 D-2 的常驻守卫（`.irs`/`.vdc`
大二进制不得回到 git 跟踪），但它此前**没有任何 smoke 入口**——
即它长期只在 `rate all` 里被当成"总是通过"的黑盒，若逻辑退化成恒绿
（例如 `BINARY_EXTS` 被改错、git 命令静默失败被吞），没有人会发现。

本门禁不依赖真实仓库状态，而是**在临时 git 仓库里构造违规**，
从三个方向钉住门禁的鉴别力：

  [R1] 索引中有 .irs        → 必须判红并点名
  [R2] 分支树中有 .vdc      → 必须判红并点名
  [R3] 干净仓库（无违规）    → 必须判绿（不误杀）

用法：python test/smoke/smoke_assets_gate_reverse.py
"""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GATE = ROOT / "tools" / "gates" / "assets_untracked_scan.py"

FAILS = []


def check(ok, msg):
    print(("  PASS " if ok else "  FAIL ") + msg)
    if not ok:
        FAILS.append(msg)


def run_gate(repo: Path):
    """在指定仓库跑门禁，返回 (rc, 输出)。"""
    env = dict(os.environ)
    env["PYTHONIOENCODING"] = "utf-8"
    # 剥离不完整的 GIT_CONFIG_*：宿主可能只设 COUNT 缺 KEY_0，
    # 会让门禁内所有 git 命令退出 128（本仓库实测踩过）。
    for k in ("GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0"):
        if not env.get(k) or not all(
                env.get(x) for x in
                ("GIT_CONFIG_COUNT", "GIT_CONFIG_KEY_0", "GIT_CONFIG_VALUE_0")):
            env.pop(k, None)
    return subprocess.run(
        [sys.executable, str(GATE), "--repo", str(repo)],
        cwd=str(repo), env=env, capture_output=True,
        text=True, encoding="utf-8", errors="replace")


def git(repo: Path, *args):
    subprocess.run(["git", *args], cwd=str(repo), check=True,
                   capture_output=True)


def make_repo(td: Path) -> Path:
    repo = td / "repo"
    repo.mkdir(parents=True)  # 父目录可能尚未创建（如 tdp/"clean"）
    git(repo, "init", "-q", "-b", "main")
    git(repo, "config", "user.email", "t@t")
    git(repo, "config", "user.name", "t")
    return repo


def main() -> int:
    if not GATE.is_file():
        print(f"SKIP：门禁不存在 {GATE}")
        return 0

    print("=" * 60)
    print("  D-2 assets 门禁反向验证")
    print("=" * 60)

    with tempfile.TemporaryDirectory(prefix="assets_reverse_") as td:
        tdp = Path(td)

        # ── [R3] 先验证干净仓库判绿（不误杀）──────────────────
        # 门禁含 A3「.gitignore 保留两条忽略规则」，故干净仓库要带上规则；
        # 不带规则时判红是正确的（那是 A3 职责），因此 R1/R2 的违规仓库
        # 只需验证 rc!=0 与点名，不必刻意避开 A3。
        repo = make_repo(tdp / "clean")
        (repo / ".gitignore").write_text(
            "/assets/**/*.irs\n/assets/**/*.vdc\n", encoding="utf-8")
        (repo / "assets").mkdir()
        (repo / "assets" / "manifest.json").write_text("{}\n", encoding="utf-8")
        (repo / "assets" / "README.md").write_text("ledger\n", encoding="utf-8")
        (repo / "README.md").write_text("clean\n", encoding="utf-8")
        git(repo, "add", ".")
        git(repo, "commit", "-q", "-m", "init")
        r = run_gate(repo)
        out = (r.stdout or "") + (r.stderr or "")
        check(r.returncode == 0,
              "[R3] 合规仓库判绿（不误杀）rc=%d %s"
              % (r.returncode, "" if r.returncode == 0 else out[-300:]))

        # ── [R1] 索引中有 .irs → 必须判红 ─────────────────────
        viol = make_repo(tdp / "index_viol")
        (viol / "README.md").write_text("x\n", encoding="utf-8")
        (viol / "assets").mkdir()
        (viol / "assets" / "bad.irs").write_bytes(b"IR\x00fake")
        git(viol, "add", ".")
        git(viol, "commit", "-q", "-m", "add irs")
        r = run_gate(viol)
        out = (r.stdout or "") + (r.stderr or "")
        check(r.returncode != 0, "[R1] 索引含 .irs 判红 rc=%d" % r.returncode)
        check("bad.irs" in out, "[R1] 输出点名违规文件 bad.irs")

        # ── [R2] 分支树中有 .vdc → 必须判红 ───────────────────
        br = make_repo(tdp / "tree_viol")
        (br / "README.md").write_text("x\n", encoding="utf-8")
        git(br, "add", ".")
        git(br, "commit", "-q", "-m", "init")
        # 在侧分支上提交 .vdc，再切回 main 使其只存在于分支树
        git(br, "checkout", "-q", "-b", "side")
        (br / "assets").mkdir(exist_ok=True)
        (br / "assets" / "leak.vdc").write_bytes(b"VDC\x00fake")
        git(br, "add", ".")
        git(br, "commit", "-q", "-m", "side adds vdc")
        git(br, "checkout", "-q", "main")
        r = run_gate(br)
        out = (r.stdout or "") + (r.stderr or "")
        check(r.returncode != 0,
              "[R2] 侧分支树含 .vdc 判红 rc=%d" % r.returncode)
        check("leak.vdc" in out, "[R2] 输出点名违规文件 leak.vdc")

    print("=" * 60)
    if FAILS:
        print("FAILED %d / 5" % len(FAILS))
        return 1
    print("assets 门禁反向验证：5/5 通过（有鉴别力，非恒绿）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
