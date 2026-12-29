#!/usr/bin/env python3
"""发布目录 staging / post-check / 原子提交契约测试。"""

from __future__ import annotations

import sys
import tempfile
from pathlib import Path

_INSTALLER = Path(__file__).resolve().parents[1]
if str(_INSTALLER) not in sys.path:
    sys.path.insert(0, str(_INSTALLER))

import release  # noqa: E402
from packkit.deliver import DeliveryItem  # noqa: E402

FAILURES: list[str] = []


def check(name: str, cond: bool, detail: str = "") -> None:
    print(("PASS  " if cond else "FAIL  ") + name + ("" if cond else f"  {detail}"))
    if not cond:
        FAILURES.append(name)


def make_item(base: Path) -> DeliveryItem:
    source = base / "source.bin"
    source.write_bytes(b"release payload")
    return DeliveryItem(source, "artifact.bin", "test artifact")


def staging_dirs(out_root: Path, round_no: int) -> list[Path]:
    return list(out_root.glob(f".deliver-r{round_no}.staging-*"))


class FailingPlan:
    def __init__(self) -> None:
        self.failure = RuntimeError("injected post-check failure")

    def post_check(self, files, version):
        raise self.failure


class RecordingPlan:
    def __init__(self, out_root: Path, round_no: int) -> None:
        self.out_root = out_root
        self.round_no = round_no
        self.called = False
        self.final_existed = None
        self.complete_at_check = False
        self.version = None
        self.signature_mode = "not-forwarded"

    def post_check(self, files, version, signature_mode=None):
        self.called = True
        self.version = version
        self.signature_mode = signature_mode
        self.final_existed = (self.out_root / f"deliver-r{self.round_no}").exists()
        if files:
            staging = files[0].parent
            self.complete_at_check = (
                staging.name.startswith(f".deliver-r{self.round_no}.staging-")
                and all(p.is_file() for p in files)
                and (staging / f"SHA256SUMS-r{self.round_no}.txt").is_file()
                and (staging / f"RELEASE-r{self.round_no}.txt").is_file()
            )


class LegacySignaturePlan(RecordingPlan):
    """未升级的平台测试替身：仍只接受两个位置参数。"""

    def post_check(self, files, version):
        super().post_check(files, version)


class FinalCreatingPlan(RecordingPlan):
    def post_check(self, files, version):
        super().post_check(files, version)
        final = self.out_root / f"deliver-r{self.round_no}"
        final.mkdir()
        (final / "keep.txt").write_text("keep", encoding="utf-8")


def test_stage_delivery_creates_only_nonce_staging():
    with tempfile.TemporaryDirectory() as td:
        out_root = Path(td) / "dist"
        result = release.stage_delivery(out_root, 7, [make_item(Path(td))])
        staging = staging_dirs(out_root, 7)
        check("stage 只创建一个 nonce staging", staging == [result.dir])
        check("stage 不创建正式 deliver-r7", not (out_root / "deliver-r7").exists())
        check("stage 完成 materialize", (result.dir / "artifact.bin").is_file())
        check("stage 完成 sums", (result.dir / "SHA256SUMS-r7.txt").is_file())
        check("stage 结果引用 staging", result.files == [result.dir / "artifact.bin"])


def test_failed_post_check_never_publishes_delivery():
    with tempfile.TemporaryDirectory() as td:
        out_root = Path(td)
        plan = FailingPlan()
        try:
            release.publish_delivery(out_root, 7, [], plan)
        except RuntimeError as exc:
            check("post_check 异常身份原样传播", exc is plan.failure)
        else:
            check("post_check 异常身份原样传播", False, "未抛出注入异常")
        check("失败自检不产生正式 deliver-r7", not (out_root / "deliver-r7").exists())
        staging = staging_dirs(out_root, 7)
        check("失败 staging 保留供诊断", len(staging) == 1)
        if staging:
            check("失败前 sums 与 note 已生成",
                  (staging[0] / "SHA256SUMS-r7.txt").is_file()
                  and (staging[0] / "RELEASE-r7.txt").is_file())


def test_successful_publish_commits_only_after_all_work():
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        out_root = base / "dist"
        plan = RecordingPlan(out_root, 7)
        version = {"AURADSP_TAG": "v1.2.3"}
        result = release.publish_delivery(
            out_root, 7, [make_item(base)], plan,
            note_payload={"commit": "abc123"}, ver=version)
        final = out_root / "deliver-r7"
        check("成功发布产生正式目录", result.dir == final and final.is_dir())
        check("post_check 已执行且当时正式目录不存在",
              plan.called and plan.final_existed is False)
        check("materialize/sums/note 均先于 post_check", plan.complete_at_check)
        check("平台自检收到原版本对象", plan.version is version)
        check("未指定 signature_mode 时默认 None", plan.signature_mode is None)
        check("发布后结果路径全部重定位到正式目录",
              result.files == [final / "artifact.bin"]
              and result.sums == final / "SHA256SUMS-r7.txt"
              and result.note == final / "RELEASE-r7.txt")
        check("现有提交元数据写入说明卡",
              "commit: abc123" in result.note.read_text(encoding="utf-8"))
        check("成功发布后无 staging 残留", staging_dirs(out_root, 7) == [])


def test_signature_mode_forwarding_and_legacy_plan_compatibility():
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        out_root = base / "dist"
        plan = RecordingPlan(out_root, 7)
        release.publish_delivery(
            out_root, 7, [make_item(base)], plan,
            signature_mode="production")
        check("production signature_mode 转发到 post_check",
              plan.signature_mode == "production")

    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        out_root = base / "dist"
        plan = LegacySignaturePlan(out_root, 7)
        release.publish_delivery(out_root, 8, [make_item(base)], plan)
        check("未指定模式时兼容两参数 post_check", plan.called)


def test_existing_final_is_never_replaced():
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        out_root = base / "dist"
        final = out_root / "deliver-r7"
        final.mkdir(parents=True)
        (final / "keep.txt").write_text("keep", encoding="utf-8")
        plan = RecordingPlan(out_root, 7)
        try:
            release.publish_delivery(out_root, 7, [make_item(base)], plan)
        except SystemExit:
            check("已有正式目录导致拒绝发布", True)
        else:
            check("已有正式目录导致拒绝发布", False, "未拒绝已有目录")
        check("已有正式目录内容未被替换",
              (final / "keep.txt").read_text(encoding="utf-8") == "keep"
              and not (final / "artifact.bin").exists())
        check("已有正式目录时不执行打包后自检", not plan.called)
        check("已有正式目录时不遗留新 staging", staging_dirs(out_root, 7) == [])


def test_final_appearing_during_post_check_is_not_replaced():
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        out_root = base / "dist"
        plan = FinalCreatingPlan(out_root, 7)
        try:
            release.publish_delivery(out_root, 7, [make_item(base)], plan)
        except SystemExit:
            check("提交前出现的正式目录导致拒绝 rename", True)
        else:
            check("提交前出现的正式目录导致拒绝 rename", False, "覆盖了竞争目录")
        final = out_root / "deliver-r7"
        check("竞争出现的正式目录内容保留",
              (final / "keep.txt").read_text(encoding="utf-8") == "keep"
              and not (final / "artifact.bin").exists())
        check("竞争失败 staging 保留供诊断", len(staging_dirs(out_root, 7)) == 1)


def test_failed_publish_names_staging_dir():
    # INS-14-6：发布任一步失败时，输出必须点名保留的 staging
    # 路径（随机后缀，不点名等于没法找）；异常仍原样传播。
    import contextlib
    import io
    with tempfile.TemporaryDirectory() as td:
        out_root = Path(td)
        plan = FailingPlan()
        buf = io.StringIO()
        raised = None
        with contextlib.redirect_stdout(buf):
            try:
                release.publish_delivery(
                    out_root, 7, [make_item(Path(td))], plan)
            except RuntimeError as exc:
                raised = exc
        check("post_check 失败原样传播", raised is plan.failure)
        dirs = staging_dirs(out_root, 7)
        check("post_check 失败输出点名 staging 路径",
              len(dirs) == 1 and str(dirs[0]) in buf.getvalue(),
              buf.getvalue()[-200:])
    with tempfile.TemporaryDirectory() as td:
        out_root = Path(td)
        missing = DeliveryItem(Path(td) / "nope.bin", "artifact.bin", "x")
        buf = io.StringIO()
        raised = None
        with contextlib.redirect_stdout(buf):
            try:
                release.publish_delivery(
                    out_root, 7, [missing], RecordingPlan(out_root, 7))
            except BaseException as exc:  # die() 走 SystemExit，只验传播+点名
                raised = exc
        check("materialize 失败原样传播", raised is not None)
        dirs = staging_dirs(out_root, 7)
        check("materialize 失败输出点名 staging 路径",
              len(dirs) == 1 and str(dirs[0]) in buf.getvalue(),
              buf.getvalue()[-200:])


def test_publish_release_wiring():
    import types
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        art = base / "artifact.bin"
        art.write_bytes(b"x")
        sums = base / "SHA256SUMS-r7.txt"
        sums.write_text("x", encoding="utf-8")
        note = base / "RELEASE-r7.txt"
        note.write_text("note", encoding="utf-8")
        result = release.DeliveryResult(dir=base, files=[art], sums=sums,
                                        note=note)
        ver = {"AURADSP_TAG": "v0.1.0"}
        calls = []

        def runner(cmd, **kw):
            calls.append((cmd, kw))
            if cmd[1:3] == ["release", "view"]:
                return types.SimpleNamespace(
                    returncode=1, stdout="", stderr="release not found")
            if cmd[1:3] == ["release", "create"]:
                return types.SimpleNamespace(
                    returncode=0, stdout="https://example/release",
                    stderr="")
            return types.SimpleNamespace(returncode=0, stdout="", stderr="")

        url = release.publish_release(result, ver, runner=runner,
                                      which=lambda name: "gh")
        check("publish 创建 Release 并返回 URL",
              url == "https://example/release")
        create = [c for c, _ in calls if c[1:3] == ["release", "create"]]
        check("publish create 带 tag/资产/notes/verify-tag",
              len(create) == 1 and "v0.1.0" in create[0]
              and str(art) in create[0] and str(sums) in create[0]
              and str(note) in create[0]
              and "--notes-file" in create[0]
              and "--verify-tag" in create[0], str(create))

        calls.clear()

        def runner2(cmd, **kw):
            calls.append((cmd, kw))
            if cmd[1:3] == ["release", "view"]:
                return types.SimpleNamespace(
                    returncode=0, stdout="https://example/existing\n",
                    stderr="")
            return types.SimpleNamespace(returncode=0, stdout="", stderr="")

        url2 = release.publish_release(result, ver, runner=runner2,
                                       which=lambda name: "gh")
        upload = [c for c, _ in calls if c[1:3] == ["release", "upload"]]
        check("publish 已存在 Release 走 upload --clobber",
              url2 == "https://example/existing" and len(upload) == 1
              and "--clobber" in upload[0], str(upload))

        try:
            release.publish_release(result, ver, runner=runner,
                                    which=lambda name: None)
            check("publish 缺 gh 拒绝", False)
        except SystemExit:
            check("publish 缺 gh 拒绝", True)

    gates = release.publish_gates(
        {"AURADSP_TAG": "v0.1.0"}, head_full="a" * 40, dirty=False,
        branch="main", tag_commit="a" * 40, gh_path="gh")
    check("publish 门禁全绿",
          all(g.status == "OK" for g in gates),
          str([(g.name, g.status) for g in gates]))
    bad = release.publish_gates(
        {"AURADSP_TAG": "v0.1.0"}, head_full="a" * 40, dirty=True,
        branch="feature/linux", tag_commit="b" * 40, gh_path=None)
    check("publish 门禁拦截非 main/脏/tag/缺 gh",
          {g.name for g in bad if g.status == "FAIL"}
          == {"发布分支", "发布工作区", "发布标签", "发布工具"},
          str([(g.name, g.status) for g in bad]))


def test_publish_recheck_and_git_fail_closed():
    """RV27-C-08：发布前复跑 publish_gates；git status 失败按脏处理。"""
    import types
    ver = {"AURADSP_TAG": "v0.1.0"}
    head = "a" * 40

    def fake_git(*, branch="main", status="", tag=head, head_full=head):
        def git(*argv):
            if argv[:2] == ("rev-parse", "--abbrev-ref"):
                return branch
            if argv == ("rev-parse", "HEAD"):
                return head_full
            if argv[:2] == ("rev-parse", "-q"):
                return tag
            if argv[:1] == ("status",):
                return status
            raise AssertionError(f"unexpected git argv: {argv}")
        return git

    gates = release.current_publish_gates(
        ver, git=fake_git(), which=lambda name: "gh")
    check("C-08 复检干净树全绿", all(g.status == "OK" for g in gates),
          str([(g.name, g.status, g.detail) for g in gates]))

    dirty = release.current_publish_gates(
        ver, git=fake_git(status=" M app/l10n/gen/x.dart"),
        which=lambda name: "gh")
    check("C-08 构建后变脏复检判红",
          [g.name for g in dirty if g.status == "FAIL"] == ["发布工作区"],
          str([(g.name, g.status) for g in dirty]))

    # git status 单独失败（None）：不得误判干净，detail 须明示失败原因。
    failed = release.current_publish_gates(
        ver, git=fake_git(status=None), which=lambda name: "gh")
    worktree = [g for g in failed if g.name == "发布工作区"]
    check("C-08 git status 失败按脏处理（fail-closed）",
          len(worktree) == 1 and worktree[0].status == "FAIL"
          and "status" in worktree[0].detail,
          str([(g.name, g.status, g.detail) for g in failed]))

    moved = release.current_publish_gates(
        ver, git=fake_git(branch="feature/linux", tag="b" * 40),
        which=lambda name: None)
    check("C-08 复检拦截分支/tag/gh 变化",
          {g.name for g in moved if g.status == "FAIL"}
          == {"发布分支", "发布标签", "发布工具"},
          str([(g.name, g.status) for g in moved]))

    # assert_publishable：全绿放行，任一 FAIL 抛 die（SystemExit）。
    release.assert_publishable(ver, git=fake_git(), which=lambda name: "gh",
                               check_ci=False)
    check("C-08 assert_publishable 干净放行", True)
    try:
        release.assert_publishable(
            ver, git=fake_git(status="?? stray.txt"),
            which=lambda name: "gh", check_ci=False)
        check("C-08 assert_publishable 脏树拒绝发布", False)
    except SystemExit:
        check("C-08 assert_publishable 脏树拒绝发布", True)

    # _git 本身：非零退出 / OSError 返回 None（与空输出可区分）。
    orig_run = release.subprocess.run
    try:
        release.subprocess.run = lambda *a, **kw: types.SimpleNamespace(
            returncode=128, stdout="", stderr="fatal")
        check("C-08 _git 非零退出返回 None",
              release._git("status", "--porcelain") is None)
        release.subprocess.run = lambda *a, **kw: types.SimpleNamespace(
            returncode=0, stdout="  \n", stderr="")
        check("C-08 _git 干净空输出返回空串",
              release._git("status", "--porcelain") == "")

        def _raise_oserror(*a, **kw):
            raise OSError("no git")
        release.subprocess.run = _raise_oserror
        check("C-08 _git OSError 返回 None",
              release._git("status", "--porcelain") is None)
    finally:
        release.subprocess.run = orig_run

    # _head：status 失败 -> dirty=True；status 干净 -> dirty=False。
    orig_git = release._git
    try:
        release._git = lambda *argv: (
            "abc1234" if argv[:1] == ("rev-parse",) else None)
        check("C-08 _head status 失败判脏", release._head() == ("abc1234", True),
              str(release._head()))
        release._git = lambda *argv: (
            "abc1234" if argv[:1] == ("rev-parse",) else "")
        check("C-08 _head status 干净判净",
              release._head() == ("abc1234", False), str(release._head()))
    finally:
        release._git = orig_git

    # 接线：_main_impl 必须在 publish_release 之前调用 assert_publishable，
    # 否则复检函数存在也挡不住脏树发布。
    src = (_INSTALLER / "release.py").read_text(encoding="utf-8")
    impl = src[src.index("def _main_impl"):]
    check("C-08 发布前复检接线（assert 在 publish 之前）",
          "assert_publishable(ver)" in impl
          and impl.index("assert_publishable(ver)")
          < impl.index("publish_release(result, ver)"))


def test_ins05_delivery_and_ci_gates():
    """INS-05：交付轮次硬门、--dev 逃生、--publish CI 绿检查。"""
    import types
    ver = {"AURADSP_TAG": "v0.1.0"}
    head = "a" * 40

    ok = release.delivery_gates(
        ver, head_full=head, dirty=False, branch="main", tag_commit=head)
    check("INS-05 交付门禁全绿", all(g.status == "OK" for g in ok),
          str([(g.name, g.status) for g in ok]))
    bad = release.delivery_gates(
        ver, head_full=head, dirty=True, branch="feature/linux",
        tag_commit="b" * 40)
    check("INS-05 交付门禁拦截非 main/脏/tag",
          {g.name for g in bad if g.status == "FAIL"}
          == {"交付分支", "交付工作区", "交付标签"},
          str([(g.name, g.status) for g in bad]))
    dev = release.delivery_gates(
        ver, head_full=head, dirty=True, branch="feature/linux",
        tag_commit="", dev=True)
    check("INS-05 --dev 降为 WARN 并明示放行",
          all(g.status == "WARN" and "--dev 放行" in g.detail for g in dev),
          str([(g.name, g.status, g.detail) for g in dev]))

    def fake_git(*, branch="main", status="", tag=head, head_full=head):
        def git(*argv):
            if argv[:2] == ("rev-parse", "--abbrev-ref"):
                return branch
            if argv == ("rev-parse", "HEAD"):
                return head_full
            if argv[:2] == ("rev-parse", "-q"):
                return tag
            if argv[:1] == ("status",):
                return status
            raise AssertionError(f"unexpected git argv: {argv}")
        return git

    gates = release.current_delivery_gates(
        ver, git=fake_git(), dev=False)
    check("INS-05 current_delivery_gates 干净放行",
          all(g.status == "OK" for g in gates))
    failed = release.current_delivery_gates(
        ver, git=fake_git(status=None), dev=False)
    check("INS-05 git status 失败按脏 FAIL",
          any(g.name == "交付工作区" and g.status == "FAIL"
              and "status" in g.detail for g in failed),
          str([(g.name, g.status, g.detail) for g in failed]))

    def fake_runner(payload, rc=0, stderr=""):
        def run(cmd, **kw):
            return types.SimpleNamespace(
                returncode=rc, stdout=payload, stderr=stderr)
        return run

    ok_ci = release.ci_gate(
        ver, head,
        runner=fake_runner(
            '[{"workflowName":"CI","status":"completed","conclusion":"success"}]'),
        which=lambda name: "gh")
    check("INS-05 CI 全绿 OK", ok_ci.status == "OK", ok_ci.detail)
    cases = [
        ("失败", '[{"workflowName":"CI","status":"completed","conclusion":"failure"}]', 0),
        ("未完成", '[{"workflowName":"CI","status":"in_progress","conclusion":""}]', 0),
        ("无记录", "[]", 0),
        ("查询失败", "", 1),
        ("非 JSON", "not json", 0),
    ]
    for label, payload, rc in cases:
        g = release.ci_gate(
            ver, head, runner=fake_runner(payload, rc=rc, stderr="boom" if rc else ""),
            which=lambda name: "gh")
        check(f"INS-05 CI {label} FAIL", g.status == "FAIL", g.detail)
    g = release.ci_gate(ver, head, runner=fake_runner("[]"),
                        which=lambda name: None)
    check("INS-05 CI 缺 gh FAIL", g.status == "FAIL", g.detail)

    gates = release.current_publish_gates(
        ver, git=fake_git(), which=lambda name: "gh", check_ci=True,
        ci_runner=fake_runner(
            '[{"workflowName":"CI","status":"completed","conclusion":"success"}]'))
    check("INS-05 publish 门禁含 CI 状态",
          any(g.name == "CI 状态" and g.status == "OK" for g in gates),
          str([(g.name, g.status) for g in gates]))
    try:
        release.assert_publishable(
            ver, git=fake_git(), which=lambda name: "gh", check_ci=True,
            ci_runner=fake_runner(
                '[{"workflowName":"CI","status":"completed","conclusion":"failure"}]'))
        check("INS-05 assert_publishable CI 红拒绝", False)
    except SystemExit:
        check("INS-05 assert_publishable CI 红拒绝", True)

    args = release.parse_args(["--dev"])
    check("INS-05 --dev 解析", args.dev is True and args.publish is False)
    try:
        release.parse_args(["--dev", "--publish"])
        check("INS-05 --dev 与 --publish 互斥", False)
    except SystemExit:
        check("INS-05 --dev 与 --publish 互斥", True)

    src = (_INSTALLER / "release.py").read_text(encoding="utf-8")
    check("INS-05 交付/CI 门禁接线",
          "current_delivery_gates(ver, dev=args.dev)" in src
          and "current_publish_gates(ver, check_ci=True)" in src
          and '"dev": "yes" if args.dev else "no"' in src)


def test_dry_run_opens_no_progress_window():
    # INS-14-7：--dry-run 不落产物，与 --help/--plan 同口径不开窗。
    opened: list[str] = []
    orig_ui = release.open_progress_ui
    orig_impl = release._main_impl
    release.open_progress_ui = lambda title: opened.append(title) or None
    release._main_impl = lambda argv: 0
    try:
        rc = release.main(["--dry-run"])
    finally:
        release.open_progress_ui = orig_ui
        release._main_impl = orig_impl
    check("--dry-run 不开进度窗", rc == 0 and opened == [])


def test_build_fixable_gates_and_fresh_artifacts():
    """INS-04/06：--build 不被 bundle 门挡；旧产物不冒充本轮；哈希比对。"""
    from packkit.release_api import Gate
    gates = [Gate("bundle", "FAIL", "缺件"), Gate("平台", "FAIL", "x"),
             Gate("KSU 模块", "FAIL", "缺 HAL 效果库")]
    check("INS-06 --build 时 bundle/KSU 门不阻塞",
          [g.name for g in release.blocking_gates(gates, build=True)]
          == ["平台"])
    check("INS-06 无 --build 时 bundle/KSU 门阻塞",
          len(release.blocking_gates(gates, build=False)) == 3)
    with tempfile.TemporaryDirectory() as td:
        base = Path(td)
        tier = base / "full"
        tier.mkdir()
        old = tier / "AuraDSP-Setup.exe"
        old.write_bytes(b"old")
        expected = {"setup": old}
        release.clear_expected_artifacts(expected)
        check("INS-04 打包前清旧产物", not old.exists())
        # 本轮未产出 -> 断言失败
        try:
            release.assert_fresh_artifacts(expected, since=0)
            check("INS-04 未产出断言失败", False)
        except SystemExit:
            check("INS-04 未产出断言失败", True)
        old.write_bytes(b"new")
        try:
            release.assert_fresh_artifacts(expected, since=9999999999)
            check("INS-04 旧 mtime 断言失败", False)
        except SystemExit:
            check("INS-04 旧 mtime 断言失败", True)
        release.assert_fresh_artifacts(expected, since=0)
        check("INS-04 新产物通过", True)
        # 上轮哈希比对
        prev = base / "deliver-r1"
        prev.mkdir()
        (prev / "SHA256SUMS-r1.txt").write_text(
            "A" * 64 + "  AuraDSP-Setup.exe\n", encoding="utf-8")
        same = release.compare_with_previous_round(base, 2, [old])
        check("INS-04 与上轮比对给出逐件结论",
              same.get("AuraDSP-Setup.exe") in ("changed", "same", "new"),
              str(same))


def main() -> int:
    tests = (
        test_stage_delivery_creates_only_nonce_staging,
        test_failed_post_check_never_publishes_delivery,
        test_successful_publish_commits_only_after_all_work,
        test_signature_mode_forwarding_and_legacy_plan_compatibility,
        test_existing_final_is_never_replaced,
        test_final_appearing_during_post_check_is_not_replaced,
        test_failed_publish_names_staging_dir,
        test_publish_release_wiring,
        test_publish_recheck_and_git_fail_closed,
        test_ins05_delivery_and_ci_gates,
        test_dry_run_opens_no_progress_window,
        test_build_fixable_gates_and_fresh_artifacts,
    )
    for fn in tests:
        print(f"== {fn.__name__} ==")
        try:
            fn()
        except Exception as exc:
            check(f"{fn.__name__} 执行", False, f"{type(exc).__name__}: {exc}")
        print()
    if FAILURES:
        print("RELEASE ATOMIC FAILURES:", FAILURES)
        return 1
    print("release atomic: all checks passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
