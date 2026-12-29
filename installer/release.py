#!/usr/bin/env python3
"""AuraDSP 统一发布编排（跨平台，2026-11-20）。

定位：**只编排，不发明**。构建、打包、自检、命名都各有归属，本脚本负责
「顺序、门禁、归集、清单」这几件靠手工最容易出错的事：

  1. 预检   平台门禁表（各平台自己定义要看什么）
  2. 构建   （可选，--build）
  3. 打包   按平台档位计划顺序执行
  4. 归集   <out-root>/deliver-rNN/ 按交付名摆齐
  5. 清单   SHA256SUMS-rNN.txt（大写、LF）+ RELEASE-rNN.txt 说明卡
  6. 自检   平台封装结构校验（Windows: Setup 尾块；Linux: dpkg-deb/tar）

平台差异全部在 `packkit/<platform>/release_plan.py` 里，本文件不含任何
`if platform == ...` 分支——加 macOS 只需再写一份策略。

Windows 的「先 light 后 full」、Linux 的「单档位」与 Android 的
「单档位 release」都是各自的硬约束，分别由策略模块保证（见各自 docstring）。

交付门禁（INS-05）：未指定 `--publish` 的交付轮次同样要求 main 分支、干净
工作区、tag 指向 HEAD，预检与构建后各现查一遍；`--dev` 仅用于本地试打，
把三项降为 WARN 并在说明卡标记 dev=yes（与 `--publish` 互斥）。

发布（上传 Release / 投放）：`--publish` 经 `gh` CLI 把交付目录资产上传到
GitHub Release（tag = 版本真相源 `vXX.XX.X`）；仅允许 main 分支、干净工作区、
tag 指向 HEAD、gh 可用且 HEAD 提交的 CI 运行全绿，预检与发布前各现查一遍
（构建/打包改脏工作区即拒绝发布，git 查询失败按脏处理，CI 查询失败/无记录
按未通过处理）。未指定 `--publish` 时只归集不发布。
"""

from __future__ import annotations

import argparse
import json
import platform
import re
import time
import shutil
import subprocess
import sys
from pathlib import Path

_INSTALLER_DIR = Path(__file__).resolve().parent
if str(_INSTALLER_DIR) not in sys.path:
    sys.path.insert(0, str(_INSTALLER_DIR))

from packkit import paths  # noqa: E402
from packkit.common import (  # noqa: E402
    die,
    log,
    open_progress_ui,
    reconfigure_streams,
    ui_cancelled,
    ui_step,
)
from packkit.deliver import (  # noqa: E402
    DeliveryItem,
    DeliveryResult,
    commit_staging_dir,
    make_staging_dir,
    materialize,
    write_note,
    write_sums,
)
from packkit.hashing import sha256_file  # noqa: E402
from packkit.naming import delivery_dirname, next_round  # noqa: E402
from packkit.release_api import Gate, PlatformPlan  # noqa: E402
from packkit.version import resolve_version  # noqa: E402


def _plan_for(platform: str, bundle: Path | None,
              android_ksu: str = "auto") -> PlatformPlan:
    """按 --platform 取策略对象（延迟导入：只加载用到的平台层）。"""
    if platform == "windows":
        from packkit.windows.release_plan import WindowsPlan

        return WindowsPlan()
    if platform == "linux":
        from packkit.linux.release_plan import LinuxPlan

        return LinuxPlan(bundle)
    if platform == "android":
        from packkit.android.release_plan import AndroidPlan

        return AndroidPlan(ksu=android_ksu)
    raise die(f"未知平台: {platform}（可选 windows / linux / android）")


def _git(*argv: str) -> str | None:
    """跑 git 并返回 strip 后的 stdout；失败（无 git / 非零退出）返回 None。

    None 与空串必须可区分（RV27-C-08）：`git status --porcelain` 干净时
    输出为空串，若失败也返回空串，脏树判定会把「查不了」误判为「干净」。
    调用方对 None 一律 fail-closed（按脏/缺失处理），不崩掉发布流程。
    """
    try:
        r = subprocess.run(["git", *argv], cwd=paths.ROOT,
                           capture_output=True, text=True, errors="replace")
    except OSError:
        # 最小化环境可能没装 git：门禁退化为 unknown，不该因此崩掉发布
        return None
    if r.returncode != 0:
        return None
    return (r.stdout or "").strip()


def _host_glibc() -> str:
    """交付说明卡记录宿主 glibc（Linux 构建兼容性取证；其它平台 n/a）。"""
    try:
        lib, ver = platform.libc_ver()
    except Exception:
        return "n/a"
    if lib == "glibc" and ver:
        return f"{lib} {ver}"
    return "n/a"


def _head() -> tuple[str, bool]:
    head = _git("rev-parse", "--short", "HEAD") or "unknown"
    status = _git("status", "--porcelain")
    # status 失败（None）按脏处理：查不了干净与否时不得报干净。
    dirty = status is None or bool(status)
    return head, dirty


def _display_width(text: str) -> int:
    """终端显示宽度（CJK 全角算 2）。

    `str.ljust` 按字符数补齐，中文名会把表格挤歪；门禁表是要给人看的，
    按显示宽度对齐才真的对齐。
    """
    import unicodedata

    return sum(2 if unicodedata.east_asian_width(ch) in "WF" else 1 for ch in text)


def _pad(text: str, width: int) -> str:
    return text + " " * max(0, width - _display_width(text))


def print_gates(gates: list[Gate]) -> None:
    width = max(_display_width(g.name) for g in gates) + 2
    for g in gates:
        print(f"  {g.icon} {_pad(g.name, width)}{g.detail}")
    fails = [g for g in gates if g.status == "FAIL"]
    if fails:
        print(f"\n  {len(fails)} 项阻塞：{', '.join(g.name for g in fails)}")


def parse_args(argv: list[str]) -> argparse.Namespace:
    ap = argparse.ArgumentParser(
        description="AuraDSP 统一发布编排（预检 → 打包 → 归集 → 清单）")
    ap.add_argument("--platform", default="windows",
                    choices=("windows", "linux", "android"),
                    help="目标平台（默认 windows；linux 需在 Linux/WSL 执行；"
                         "android 需 Flutter + Android SDK）")
    ap.add_argument("--round", type=int, help="交付轮次（默认按已有 deliver-rN 自增）")
    ap.add_argument("--out-root", type=Path, default=paths.DIST_DIR,
                    help="交付根目录（默认 dist/；交付落在 <out-root>/deliver-rNN）")
    ap.add_argument("--work-dir", type=Path,
                    help="打包中间目录（默认 <out-root>/.release-rNN）")
    ap.add_argument("--resources-tiers", default=None,
                    help="资源档位，逗号分隔（Windows 默认 full,light；Linux 只能一个；"
                         "Android 只有 release）")
    ap.add_argument("--bundle", type=Path, default=None,
                    help="Linux：Flutter bundle 目录（默认 build/linux/.../bundle）")
    ap.add_argument("--android-ksu", choices=("auto", "require", "skip"),
                    default="auto",
                    help="Android：KSU 模块处理（auto=有 HAL .so 就打包，"
                         "require=缺则失败，skip=跳过）")
    ap.add_argument("--build", action="store_true",
                    help="先跑平台全栈构建（Windows: build_windows.ps1；"
                         "Linux: cmake+flutter+sync；Android: Flutter APK/AAB+KSU）")
    ap.add_argument("--force", action="store_true",
                    help="Windows：--build 时透传 -Force（自动结束占用进程；"
                         "默认不开启）")
    ap.add_argument("--plan", action="store_true", help="只打印计划与门禁，不执行")
    ap.add_argument("--dry-run", action="store_true", help="用 --what-if 跑资产探测，不落产物")
    ap.add_argument("--strict", action="store_true", help="--plan 遇 FAIL 也以非零退出")
    ap.add_argument("--clean-work", action="store_true", help="完成后删除中间目录")
    publish_group = ap.add_mutually_exclusive_group()
    publish_group.add_argument("--publish", action="store_true",
                               help="归集后经 gh CLI 发布到 GitHub Release"
                                    "（要求 main 分支、干净工作区、tag 指向 HEAD、"
                                    "HEAD 的 CI 全绿）")
    publish_group.add_argument("--dev", action="store_true",
                               help="本地试打：交付门禁（main/干净/tag）降为 WARN，"
                                    "说明卡标记 dev=yes；与 --publish 互斥")
    ap.add_argument("--no-progress-ui", action="store_true",
                    help="不打开进度小窗（默认打开；等效 AURADSP_NO_UI=1）")
    ap.add_argument("--sign", action="store_true",
                    help="兼容旧入口：Windows 等效 --signature-mode production；"
                         "Android 传此项会被拒绝")
    ap.add_argument("--signature-mode", choices=("test", "production", "unsigned"),
                    default=None,
                    help="Windows：Setup 签名模式；Android：仅 production"
                         "（签名变量齐备时未指定也自动升 production）")
    ap.add_argument("--setup-signature-check", choices=("verify", "skip"),
                    default=None, help="Windows：提权续跑时校验或跳过 Setup Authenticode")
    ap.add_argument("--cert-thumbprint", default=None,
                    help="Windows：签名证书指纹（转发 pack "
                         "--cert-thumbprint；缺省时 pack 按 env/默认口径）")
    return ap.parse_args(argv)


_CLEAN_WORK_NAME = re.compile(r"^\.release-r\d+$")


def clean_work_dir(work_dir: Path, out_root: Path) -> None:
    """--clean-work 的受控清理（AUD-02，2026-11-20 审查）。

    --work-dir 可传任意路径，旧实现对其直接 rmtree(ignore_errors=True)：
    误传仓库根、交付目录或其他目录即不可逆删除且无声。清理只允许一种
    目标：out-root 直下、按发布约定命名的中间目录（.release-rNN，即
    默认值的形状）。路径先 resolve（符号链接按真实落点判），越界一律
    die 明确报错；目录不存在视为无事可做（未生成/已清理），不报错。
    """
    resolved_work = work_dir.resolve()
    resolved_out = out_root.resolve()
    if (resolved_work.parent != resolved_out
            or not _CLEAN_WORK_NAME.match(resolved_work.name)):
        raise die(
            f"--clean-work 拒绝清理非受控目录: {work_dir}"
            f"（解析为 {resolved_work}）。只允许清理 {resolved_out} 直下的"
            " .release-rNN 发布中间目录；如确需删除该目录请手工处理。")
    if not resolved_work.exists():
        log(f"中间目录不存在，无需清理: {work_dir}")
        return
    shutil.rmtree(resolved_work)
    log(f"已清理中间目录: {work_dir}")


# INS-06：--build 本身会产出的资产门（干净树 bundle/staging 不
# 存在是常态；Android 缺 HAL .so 的 KSU 门由构建阶段生成），构建前
# 不得阻塞；构建后复检全量强制。
BUILD_FIXABLE_GATES = {"bundle", "staging", "构建产物", "KSU 模块"}


def blocking_gates(gates: list[Gate], *, build: bool) -> list[Gate]:
    return [g for g in gates if g.status == "FAIL"
            and not (build and g.name in BUILD_FIXABLE_GATES)]


def clear_expected_artifacts(expected: dict[str, Path]) -> None:
    """INS-04：打包前清掉档位目录里的同名旧产物，旧包不得
    冒充本轮产出（work_dir 复用是常态）。"""
    for path in expected.values():
        if path.is_file():
            path.unlink()
            log(f"清理旧产物: {path.name}")


def assert_fresh_artifacts(expected: dict[str, Path], *, since: float) -> None:
    """INS-04：打包后逐件断言存在且 mtime 不早于本轮开始。"""
    problems = []
    for mode, path in expected.items():
        if not path.is_file():
            problems.append(f"{mode}: 未产出 {path.name}")
        elif path.stat().st_mtime < since - 2:
            problems.append(f"{mode}: {path.name} 是旧产物（mtime 早于本轮打包）")
    if problems:
        raise die("本轮产物新鲜度断言失败:\n  - " + "\n  - ".join(problems))


def compare_with_previous_round(out_root: Path, round_no: int,
                                files: list[Path]) -> dict[str, str]:
    """INS-04：四件哈希与上一轮 SHA256SUMS 比对（代码执行点）。

    返回 {文件名: same/changed/new} 并逐件 log；全同只警告
    （App 代码未变时哈希相同属正常，须如实呈现而非冒充新内容）。
    """
    prev_sums = None
    for r in range(round_no - 1, 0, -1):
        cand = out_root / f"deliver-r{r}" / f"SHA256SUMS-r{r}.txt"
        if cand.is_file():
            prev_sums = cand
            break
    if prev_sums is None:
        log("哈希比对: 无上一轮交付，跳过")
        return {}
    recorded: dict[str, str] = {}
    for line in prev_sums.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = line.split(None, 1)
        if len(parts) == 2:
            recorded[parts[1].strip().lstrip("*")] = parts[0].strip().upper()
    verdicts: dict[str, str] = {}
    for f in files:
        digest = sha256_file(f).upper()
        old = recorded.get(f.name)
        verdicts[f.name] = "new" if old is None else (
            "same" if old == digest else "changed")
        log(f"哈希比对[{prev_sums.parent.name}]: {f.name} {verdicts[f.name]}")
    if verdicts and all(v == "same" for v in verdicts.values()):
        log("警告: 本轮产物与上一轮哈希全同——确认本轮确无代码/载荷变化，"
            "勿把旧包当新包投递")
    return verdicts


def _split_tiers(raw: str | None) -> list[str] | None:
    if raw is None:
        return None
    return [t.strip() for t in raw.split(",") if t.strip()]


def stage_delivery(out_root: Path, round_no: int,
                   items: list[DeliveryItem]) -> DeliveryResult:
    """只在唯一 staging 中归集产物与哈希清单，不创建正式交付目录。"""
    staging = make_staging_dir(out_root, round_no)
    result = DeliveryResult(dir=staging)
    result.files = materialize(staging, items)
    result.sums = write_sums(staging, round_no, result.files)
    return result


def publish_delivery(out_root: Path, round_no: int, items: list[DeliveryItem],
                     plan: PlatformPlan, *, note_payload: dict | None = None,
                     ver: dict[str, str] | None = None,
                     signature_mode: str | None = None) -> DeliveryResult:
    """staging 内完成全部交付工作和自检，再以一次 rename 原子发布。

    任一步失败都保留 staging 供诊断，并原样传播异常；正式目录已存在时
    拒绝覆盖。调用方在真实发布中传入说明卡元数据和平台自检所需版本。
    """
    # INS-14-6：失败必须点名保留的 staging 路径（目录名含随机
    # 后缀，不点名无从找起）；异常仍原样传播，不改契约。
    try:
        result = stage_delivery(out_root, round_no, items)
    except BaseException:
        stagings = sorted(
            out_root.glob(f".{delivery_dirname(round_no)}.staging-*"),
            key=lambda p: p.stat().st_mtime if p.exists() else 0)
        if stagings:
            log(f"release: 归集失败，staging 保留于 {stagings[-1]} 供诊断")
        raise
    try:
        result.note = write_note(result.dir, round_no, note_payload or {})
        ui_step("封装自检")
        post_ver = ver if ver is not None else {}
        if signature_mode is None:
            # 兼容既有 PlatformPlan 测试替身/外部实现：未显式指定时仍走
            # 两参数契约；只有需要转发模式时才使用可选第三参数。
            plan.post_check(result.files, post_ver)
        else:
            plan.post_check(result.files, post_ver,
                            signature_mode=signature_mode)
    except BaseException:
        log(f"release: 发布自检失败，staging 保留于 {result.dir} 供诊断")
        raise

    final = commit_staging_dir(result.dir, out_root, round_no)
    staging = result.dir
    result.dir = final
    result.files = [final / p.relative_to(staging) for p in result.files]
    result.sums = final / result.sums.relative_to(staging)
    result.note = final / result.note.relative_to(staging)
    return result


def publish_gates(ver: dict[str, str], *, head_full: str, dirty: bool,
                  branch: str, tag_commit: str,
                  gh_path: str | None,
                  worktree_detail: str | None = None) -> list[Gate]:
    """--publish 的发布门禁：main / 干净 / tag 指向 HEAD / gh 可用。"""
    gates = [
        Gate("发布分支", "OK" if branch == "main" else "FAIL",
             branch or "unknown"),
        Gate("发布工作区", "OK" if not dirty else "FAIL",
             worktree_detail
             or ("干净" if not dirty else "有未提交改动")),
    ]
    tag = ver.get("AURADSP_TAG", "")
    if not tag_commit:
        gates.append(Gate("发布标签", "FAIL", f"tag {tag} 不存在"))
    elif head_full and tag_commit != head_full:
        gates.append(Gate("发布标签", "FAIL",
                          f"tag {tag} 不指向 HEAD（{head_full[:12]}）"))
    else:
        gates.append(Gate("发布标签", "OK", tag))
    gates.append(Gate("发布工具", "OK" if gh_path else "FAIL",
                      gh_path or "找不到 gh CLI"))
    return gates


def delivery_gates(ver: dict[str, str], *, head_full: str, dirty: bool,
                   branch: str, tag_commit: str, dev: bool = False,
                   worktree_detail: str | None = None) -> list[Gate]:
    """交付轮次门禁（INS-05）：main / 干净 / tag 指向 HEAD。

    默认三项任一不满足即 FAIL；`--dev` 时降为 WARN 并在 detail 明示放行。
    """
    soft = "WARN" if dev else "FAIL"
    suffix = "；--dev 放行" if dev else ""
    branch_ok = branch == "main"
    gates = [
        Gate("交付分支", "OK" if branch_ok else soft,
             branch or "unknown" if branch_ok
             else f"{branch or 'unknown'}（要求 main）{suffix}"),
        Gate("交付工作区", "OK" if not dirty else soft,
             "干净" if not dirty
             else (worktree_detail or "有未提交改动") + suffix),
    ]
    tag = ver.get("AURADSP_TAG", "")
    if not tag_commit:
        gates.append(Gate("交付标签", soft, f"tag {tag} 不存在{suffix}"))
    elif head_full and tag_commit != head_full:
        gates.append(Gate("交付标签", soft,
                          f"tag {tag} 不指向 HEAD（{head_full[:12]}）{suffix}"))
    else:
        gates.append(Gate("交付标签", "OK", tag))
    return gates


def current_delivery_gates(ver: dict[str, str], *, git=_git,
                           dev: bool = False) -> list[Gate]:
    """以当前工作区状态现查交付门禁（预检与构建后复检共用）。"""
    branch = git("rev-parse", "--abbrev-ref", "HEAD") or "unknown"
    head_full = git("rev-parse", "HEAD") or ""
    tag_commit = git("rev-parse", "-q", "--verify",
                     f"refs/tags/{ver['AURADSP_TAG']}^{{commit}}") or ""
    status = git("status", "--porcelain")
    return delivery_gates(
        ver, head_full=head_full,
        dirty=status is None or bool(status),
        branch=branch, tag_commit=tag_commit, dev=dev,
        worktree_detail=("git status 失败，无法确认工作区干净（按脏处理）"
                         if status is None else None))


def ci_gate(ver: dict[str, str], head_full: str, *,
            runner=subprocess.run, which=shutil.which) -> Gate:
    """发布前 CI 状态门禁（INS-05）：HEAD 提交的 workflow 运行必须全绿。

    fail-closed：gh 缺失、查询失败、无运行记录、未完成、失败/取消均 FAIL。
    """
    gh = which("gh")
    if not gh:
        return Gate("CI 状态", "FAIL", "找不到 gh CLI")
    if not head_full:
        return Gate("CI 状态", "FAIL", "HEAD 提交未知，无法查询 CI")
    try:
        r = runner([gh, "run", "list", "--commit", head_full,
                    "--limit", "100",
                    "--json", "workflowName,status,conclusion"],
                   cwd=paths.ROOT, capture_output=True, text=True,
                   encoding="utf-8", errors="replace", timeout=60)
    except (OSError, subprocess.TimeoutExpired) as exc:
        return Gate("CI 状态", "FAIL", f"gh 查询失败: {exc}")
    if r.returncode != 0:
        detail = (r.stderr or r.stdout or "").strip().replace("\n", " ")[:160]
        return Gate("CI 状态", "FAIL", f"gh run list 失败: {detail}")
    try:
        runs = json.loads(r.stdout or "[]")
    except (ValueError, TypeError) as exc:
        return Gate("CI 状态", "FAIL", f"gh 输出不是 JSON: {exc}")
    if not isinstance(runs, list):
        return Gate("CI 状态", "FAIL", "gh 输出不是运行列表")
    if not runs:
        return Gate("CI 状态", "FAIL",
                    "HEAD 提交没有 CI 运行记录（需先让 CI 在该提交上全绿）")
    bad: list[str] = []
    for item in runs:
        if not isinstance(item, dict):
            bad.append("非法记录")
            continue
        name = item.get("workflowName") or item.get("name") or "workflow"
        status = item.get("status") or ""
        conclusion = item.get("conclusion") or ""
        if status != "completed":
            bad.append(f"{name}({status or 'unknown'})")
        elif conclusion not in ("success", "neutral", "skipped"):
            bad.append(f"{name}({conclusion or 'unknown'})")
    if bad:
        return Gate("CI 状态", "FAIL", "未全绿: " + ", ".join(bad[:6]))
    return Gate("CI 状态", "OK", f"{len(runs)} 个 workflow 全绿")


def current_publish_gates(ver: dict[str, str], *, git=_git,
                          which=shutil.which, check_ci: bool = False,
                          ci_runner=subprocess.run) -> list[Gate]:
    """以当前工作区状态现查 publish_gates（预检与发布前复检共用）。

    git 任一查询失败都 fail-closed：branch/tag 查不到即 FAIL，
    status 查不到按脏处理并在 detail 明示（RV27-C-08）。
    check_ci=True 时追加 HEAD 提交的 CI 状态门禁（INS-05）。
    """
    branch = git("rev-parse", "--abbrev-ref", "HEAD") or "unknown"
    head_full = git("rev-parse", "HEAD") or ""
    tag_commit = git("rev-parse", "-q", "--verify",
                     f"refs/tags/{ver['AURADSP_TAG']}^{{commit}}") or ""
    status = git("status", "--porcelain")
    gates = publish_gates(
        ver, head_full=head_full,
        dirty=status is None or bool(status),
        branch=branch, tag_commit=tag_commit, gh_path=which("gh"),
        worktree_detail=("git status 失败，无法确认工作区干净（按脏处理）"
                         if status is None else None))
    if check_ci:
        gates.append(ci_gate(ver, head_full, runner=ci_runner, which=which))
    return gates


def assert_publishable(ver: dict[str, str], *, git=_git,
                       which=shutil.which, check_ci: bool = True,
                       ci_runner=subprocess.run) -> None:
    """发布前复检（RV27-C-08）：任一 publish 门禁 FAIL 即拒绝发布。

    预检通过后 --build/打包可能改动工作区（生成物、l10n、预设再生），
    分支/tag 也可能被并发操作挪动；只认发布这一刻的现查结果。
    """
    fails = [g for g in current_publish_gates(
        ver, git=git, which=which, check_ci=check_ci, ci_runner=ci_runner)
        if g.status == "FAIL"]
    if fails:
        raise die("发布前复检未通过，拒绝发布："
                  + "；".join(f"{g.name}={g.detail}" for g in fails)
                  + "。交付目录已归集但未发布；处理后重跑 --publish。")


def publish_release(result: DeliveryResult, ver: dict[str, str], *,
                    runner=subprocess.run, which=shutil.which) -> str:
    """把交付目录资产上传到 GitHub Release；返回 Release URL。

    Release 已存在时追加/覆盖同名资产（--clobber），不覆盖已有说明；
    不存在时以交付说明卡为 notes 创建 Release（--verify-tag 要求 tag 已存在）。
    """
    tag = ver["AURADSP_TAG"]
    gh = which("gh")
    if not gh:
        raise die("发布需要 gh CLI（未找到 gh）；请安装并登录后重试")
    files = [p for p in [*result.files, result.sums, result.note]
             if p is not None]
    missing = [str(p) for p in files if not p.is_file()]
    if missing:
        raise die("发布资产缺失: " + ", ".join(missing))
    view = runner([gh, "release", "view", tag, "--json", "url",
                   "-q", ".url"],
                  cwd=paths.ROOT, capture_output=True, text=True,
                  encoding="utf-8", errors="replace")
    if view.returncode == 0:
        url = (view.stdout or "").strip()
        log(f"GitHub Release {tag} 已存在，上传/覆盖 {len(files)} 个资产")
        try:
            runner([gh, "release", "upload", tag,
                    *[str(p) for p in files], "--clobber"],
                   cwd=paths.ROOT, check=True)
        except subprocess.CalledProcessError as exc:
            detail = (exc.stderr or exc.stdout or "").strip()
            raise die(f"GitHub Release 上传失败: {detail[:300]}") from exc
        return url or tag
    err = (view.stderr or "").strip()
    if "not found" not in err.lower():
        raise die(f"查询 GitHub Release {tag} 失败: {err[:300]}")
    log(f"创建 GitHub Release {tag} 并上传 {len(files)} 个资产")
    try:
        created = runner([gh, "release", "create", tag,
                          *[str(p) for p in files],
                          "--title", f"AuraDSP {tag}",
                          "--notes-file", str(result.note),
                          "--verify-tag"],
                         cwd=paths.ROOT, check=True, capture_output=True,
                         text=True, encoding="utf-8", errors="replace")
    except subprocess.CalledProcessError as exc:
        detail = (exc.stderr or exc.stdout or "").strip()
        raise die(f"GitHub Release 创建失败: {detail[:300]}") from exc
    url = (created.stdout or "").strip()
    return url or tag


def main(argv: list[str]) -> int:
    # 进度小窗（2026-11-24）：编排层开窗，[pack] 日志自动镜像；子进程
    # （pack/build）置 AURADSP_UI_NESTED 抑制另开窗。UI 故障不影响编排。
    if "--no-progress-ui" in argv:
        import os

        os.environ["AURADSP_NO_UI"] = "1"
    # 只读调用不开窗（审查 F-5，2026-11-24）：--help/--plan 不落产物，
    # 开窗只会留下一扇误报「失败」的窗（argparse 的 SystemExit(0)）。
    # INS-14-7：--dry-run 同为不落产物的探测口径，一并免窗。
    if any(a in argv for a in ("-h", "--help", "--plan", "--dry-run")):
        return _main_impl(argv)
    ui = open_progress_ui("AuraDSP 发布编排")
    if ui is not None:
        import os

        os.environ.setdefault("AURADSP_UI_NESTED", "1")
        # 中继（文件）模式下把事件文件路径传给子进程：build_windows.ps1
        # 的步骤横幅会 append 进同一个窗口。
        if getattr(ui, "events_path", None):
            os.environ["AURADSP_PROGRESS_EVENTS"] = ui.events_path
    try:
        rc = _main_impl(argv)
    except SystemExit as exc:
        if ui is not None:
            if exc.code in (0, None):
                ui.done(ok=True, text="")
            else:
                ui.done(ok=False, text=str(exc)[:120])
        raise
    if ui is not None:
        ui.done(ok=rc == 0, text="发布编排完成" if rc == 0 else f"退出码 {rc}")
    return rc


def _main_impl(argv: list[str]) -> int:
    reconfigure_streams()
    args = parse_args(argv)

    ver = resolve_version()
    plan = _plan_for(args.platform, args.bundle, args.android_ksu)

    requested = _split_tiers(args.resources_tiers)
    tiers = plan.normalize_tiers(
        requested if requested is not None else list(plan.default_tiers()))
    tier_plans = plan.tier_plans(tiers)

    round_no = next_round(args.out_root, args.round)
    deliver_dir = args.out_root / f"deliver-r{round_no}"
    work_dir = args.work_dir or (args.out_root / f".release-r{round_no}")

    gates = plan.preflight(tiers, strict=args.publish or args.strict)

    # 版本/提交不属于任何平台，编排层统一补在最前面，门禁表读起来完整
    try:
        resolve_version()
        ver_gate = Gate("版本真相源", "OK",
                        f"{ver['AURADSP_TAG']}（build {ver['AURADSP_BUILD']}）")
    except SystemExit as exc:
        ver_gate = Gate("版本真相源", "FAIL", str(exc))
    head, dirty = _head()
    gates = [ver_gate,
             Gate("git 头", "WARN" if dirty else "OK",
                  f"{head}{'（工作区有未提交改动）' if dirty else ''}"),
             *gates]
    if args.publish:
        gates.extend(current_publish_gates(ver, check_ci=True))
    else:
        gates.extend(current_delivery_gates(ver, dev=args.dev))

    order = " → ".join(t for t, _ in tier_plans)
    print(f"\nAuraDSP 发布计划 r{round_no}（{plan.name}）")
    print(f"  版本      {plan.versions_note(ver)}")
    print(f"  档位      {', '.join(tiers)}（执行顺序 {order}）")
    print(f"  交付目录  {deliver_dir}")
    print(f"  中间目录  {work_dir}")
    print(f"  构建      {'是' if args.build else '否（复用现有产物）'}")
    print("\n门禁：")
    print_gates(gates)

    if args.plan:
        print("\n（--plan 只读；未写任何文件）")
        return 1 if (args.strict and any(g.status == "FAIL" for g in gates)) else 0

    blocking = blocking_gates(gates, build=args.build)
    if blocking and not args.dry_run:
        print()
        raise die("预检未通过：" + "；".join(f"{g.name}={g.detail}" for g in blocking))
    if args.dry_run and blocking:
        # INS-06：干净树 dry-run 以预检结论为准，不再转调 pack
        # --what-if 撞 bundle 缺件 die（探测目的已达成）。
        print("\n（--dry-run 完成：预检存在阻塞项，见上表；未落任何产物）")
        return 0

    if not args.dry_run:
        ui_step("构建" if args.build else "准备（复用现有产物）")
        plan.prepare(args.build, force=args.force)
        if args.build:
            # INS-06：构建后复检全量门禁（含构建前放行的资产门）
            recheck = [g for g in plan.preflight(
                tiers, strict=args.publish or args.strict) if g.status == "FAIL"]
            # INS-05：构建可能改动工作区/生成物，交付/发布门禁同样复检。
            if args.publish:
                recheck += [g for g in current_publish_gates(
                    ver, check_ci=True) if g.status == "FAIL"]
            else:
                recheck += [g for g in current_delivery_gates(
                    ver, dev=args.dev) if g.status == "FAIL"]
            if recheck:
                raise die("构建后复检未通过："
                          + "；".join(f"{g.name}={g.detail}" for g in recheck))
        work_dir.mkdir(parents=True, exist_ok=True)

    tier_outputs: dict[str, dict[str, Path]] = {}
    for tier, modes in tier_plans:
        out_dir = work_dir / tier
        if not args.dry_run:
            out_dir.mkdir(parents=True, exist_ok=True)
        if ui_cancelled():
            raise die("用户从进度窗取消发布")
        ui_step(f"打包档位 {tier}")
        # 产物名由各平台命名真相源给：编排层不猜名字
        expected = plan.expected_artifacts(tier, modes, out_dir, ver)
        if not args.dry_run:
            clear_expected_artifacts(expected)
        pack_started = time.time()
        plan.run_pack(tier, modes, out_dir, what_if=args.dry_run,
                      sign=args.sign, cert_thumbprint=args.cert_thumbprint,
                      signature_mode=args.signature_mode,
                      setup_signature_check=args.setup_signature_check)
        if not args.dry_run:
            assert_fresh_artifacts(expected, since=pack_started)
        tier_outputs[tier] = expected

    if args.dry_run:
        print("\n（--dry-run 完成：资产探测通过，未落任何产物）")
        return 0

    ui_step("归集与清单")
    items = plan.collect(tier_outputs, ver)
    head, dirty = _head()
    result = publish_delivery(
        args.out_root, round_no, items, plan,
        note_payload={
            "platform": plan.name,
            "version": ver["AURADSP_TAG"],
            "build": ver["AURADSP_BUILD"],
            "commit": head,
            "worktree_dirty": "yes" if dirty else "no",
            "resources_tiers": ",".join(tiers),
            "host_glibc": _host_glibc(),
            "dev": "yes" if args.dev else "no",
            "generated_by": "installer/release.py",
        },
        ver=ver,
        signature_mode=args.signature_mode,
    )
    dest = result.dir
    compare_with_previous_round(args.out_root, round_no, result.files)

    published_url = None
    if args.publish:
        ui_step("发布 GitHub Release")
        # RV27-C-08：预检之后构建/打包可能已改动工作区，发布前复跑
        # publish_gates 现查，脏树/分支/tag 变化一律拒绝发布。
        assert_publishable(ver)
        published_url = publish_release(result, ver)

    if args.clean_work:
        clean_work_dir(work_dir, args.out_root)

    print(f"\n交付就绪: {dest}")
    for p in result.files:
        print(f"  {sha256_file(p).upper()[:16]}…  {p.stat().st_size:>12}  {p.name}")
    print(f"  {result.sums.name} / {result.note.name}")
    if published_url:
        print(f"\n已发布 GitHub Release: {published_url}")
    else:
        print("\n未发布（未指定 --publish）；投放请手工执行并复核哈希。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
