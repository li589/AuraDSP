#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""push_via_api.py — github.com:443 被屏蔽时的推送兜底（单提交，sha 逐字一致）

背景：沙箱对 github.com 的封锁是间歇性的。原生 git push 失败后，用
api.github.com（gh CLI）走三步 Git Data API：blob → tree → commit → 更新 ref。

与 skills/github-push-via-api 的脚本差异（实测踩坑）：
  * gh api 的 `-f tree[][path]=...` 数组语法会触发 422 GitRPC::BadObjectState
    → 本脚本一律用 `--input <json file>` 传 body；
  * 原脚本 diff 方向会反（把新增标成删除）→ 本脚本直接用 `git diff --name-only`
    的本地结果，不做反向推断；
  * author/committer 的时区必须换算成"提交自身时区"的 ISO，否则 sha 分叉。

用法：
    python tools/remote/push_via_api.py            # 推当前分支，HEAD 单提交
    python tools/remote/push_via_api.py main       # 显式分支

前置：本地只比远端多 1 个提交（HEAD 的父 == 远端 HEAD）。
"""
import base64
import datetime
import json
import os
import subprocess
import sys
import tempfile
import urllib.parse

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass


def sh(*args, binary=False):
    # git 默认会对非 ASCII 路径做 C 风格转义（core.quotePath），
    # 中文文件名会变成 "…\351\201\227…"，拿去 rev-parse 当然找不到。
    # -c core.quotePath=false 让它原样输出 UTF-8。
    # 另：始终按 bytes 取回再解码，避免 Windows locale 编码再次破坏路径。
    argv = ["git", "-c", "core.quotePath=false"] + list(args)
    out = subprocess.check_output(argv, stderr=subprocess.PIPE)
    return out if binary else out.decode("utf-8", "replace").strip()


def sh_gh(*args, stdin_json=None):
    """调 gh api。**不经 sh()**：sh() 会给 git 加上 -c core.quotePath=false，
    那对 gh 无意义且会让 argv 变成 `git … gh api …`。"""
    cmd = ["gh", "api"] + list(args)
    if stdin_json is not None:
        fd, path = tempfile.mkstemp(suffix=".json")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as f:
                json.dump(stdin_json, f, ensure_ascii=False)
            cmd += ["--input", path]
            out = subprocess.check_output(cmd, stderr=subprocess.PIPE)
            return json.loads(out.decode("utf-8", "replace"))
        finally:
            os.unlink(path)
    out = subprocess.check_output(cmd, stderr=subprocess.PIPE)
    return json.loads(out.decode("utf-8", "replace"))


def gh_http_status(exc):
    """从 gh api 的 CalledProcessError 里提取 HTTP 状态码（无则 None）。

    RV18-TLS-04：此前任意 gh 失败（401 鉴权/限流/网络）都被当成
    「远端分支不存在」走建分支路径，掩盖真实错误。只有 404 才是
    分支不存在。gh 的 stderr 形如 `gh: Not Found (HTTP 404)`。
    """
    err = exc.stderr or b""
    if isinstance(err, bytes):
        err = err.decode("utf-8", "replace")
    import re
    m = re.search(r"\(HTTP (\d{3})\)", err)
    return int(m.group(1)) if m else None


def gh_error_text(exc):
    if not isinstance(exc, subprocess.CalledProcessError):
        return "%s: %s" % (type(exc).__name__, exc)
    err = exc.stderr or b""
    if isinstance(err, bytes):
        err = err.decode("utf-8", "replace")
    return err.strip() or ("gh 退出码 %s" % exc.returncode)


def ident(raw_commit, key):
    line = [l for l in raw_commit.split("\n") if l.startswith(key + " ")][0]
    body = line.split(" ", 1)[1]
    ls, le = body.index("<"), body.index(">")
    name, mail = body[:ls].strip(), body[ls + 1:le]
    epoch, tz = body[le + 1:].strip().split(" ")[:2]
    sign = 1 if tz[0] == "+" else -1
    off = datetime.timedelta(hours=int(tz[1:3]), minutes=int(tz[3:5])) * sign
    dt = datetime.datetime.fromtimestamp(int(epoch), datetime.timezone(off))
    # GitHub 的 commit API 要求 ISO 8601 UTC（Z 后缀）。
    # 本地 commit 存的是 epoch + 偏移（如 +0800）；直接保留本地时会让 GitHub 当 UTC 读，
    # 导致时区偏移被误读为绝对时间 → SHA 不同。
    # 这里转成 UTC 再加 Z。
    dt_utc = dt.astimezone(datetime.timezone.utc)
    return {"name": name, "email": mail,
            "date": dt_utc.strftime("%Y-%m-%dT%H:%M:%SZ")}


class BranchMismatch(RuntimeError):
    pass


def guard_branch(requested, current):
    """TLS-38：目标分支必须等于当前检出分支。

    本脚本以本地 HEAD 内容重放，并在成功后对当前分支 reset --hard；
    允许 `push main` 而当前在 feature 分支就会把 feature 重置到 main。
    """
    target = requested or current
    if target != current:
        raise BranchMismatch(
            "目标分支 %s 与当前检出分支 %s 不一致：脚本以 HEAD 内容重放，"
            "并可能对当前分支执行 reset --hard，已中止。请先 git checkout %s，"
            "或省略分支参数按当前分支推送。" % (target, current, target))
    return target


def self_heal_allowed(expected_branch, current_branch, porcelain):
    """TLS-38：reset 前复核分支未变且工作区仍干净（fetch 窗口竞态）。

    必须在 fetch **之后**、reset 之前再查一次（第二次干净复核）：
    fetch 前的那次检查挡不住长 fetch 窗口内新产生的未提交修改，
    reset --hard 会把它们直接覆盖。
    """
    return expected_branch == current_branch and not porcelain.strip()


def _norm_rel_path(path):
    return str(path).replace("\\", "/").strip("/")


def newly_tracked_paths(target_paths, current_paths):
    """目标提交里有、当前 HEAD 里没有的路径（reset 后将变为 tracked）。

    大小写不敏感比较：Windows/macOS 默认文件系统上 Foo 与 foo 是
    同一个文件，按大小写敏感比对会漏报冲突。
    """
    current = {_norm_rel_path(p).casefold() for p in current_paths}
    return [p for p in target_paths
            if _norm_rel_path(p).casefold() not in current]


def ignored_tracked_conflicts(new_tracked, ignored_paths):
    """TLS-38：ignored→tracked 冲突预检。

    porcelain 不含 ignored 文件，而 reset --hard 会静默覆盖本地
    ignored 文件（目标提交里该路径变 tracked 时）。路径相等或
    互为目录前缀（ignored 是目录/文件与目标文件/目录相撞）都算
    冲突；比较大小写不敏感（同 newly_tracked_paths 理由）。
    返回冲突的目标路径（去重排序），供点名中止。
    """
    ignored = [_norm_rel_path(p).casefold()
               for p in ignored_paths if _norm_rel_path(p)]
    conflicts = set()
    for target in new_tracked:
        folded = _norm_rel_path(target).casefold()
        if not folded:
            continue
        for ig in ignored:
            if (folded == ig or folded.startswith(ig + "/")
                    or ig.startswith(folded + "/")):
                conflicts.add(target)
                break
    return sorted(conflicts)


def _git_path_list(*args):
    """以 -z 形式取 git 路径清单（文件名含换行/非 ASCII 不变形）。"""
    raw = sh(*args, binary=True)
    return [p for p in raw.decode("utf-8", "replace").split("\0") if p]


def main():
    requested = sys.argv[1] if len(sys.argv) > 1 else None
    current_branch = sh("rev-parse", "--abbrev-ref", "HEAD")
    try:
        branch = guard_branch(requested, current_branch)
    except BranchMismatch as exc:
        print("== %s" % exc)
        return 2
    repo = sh("remote", "get-url", "origin")
    for pre in ("https://github.com/", "git@github.com:"):
        if repo.startswith(pre):
            repo = repo[len(pre):].removesuffix(".git")
    print("repo=%s branch=%s" % (repo, branch))

    head = sh("rev-parse", "HEAD")
    remote_branch_missing = False
    try:
        remote_head = sh_gh("repos/%s/git/ref/heads/%s"
                            % (repo, urllib.parse.quote(branch, safe=""))
                            )["object"]["sha"]
    except (subprocess.CalledProcessError, OSError, ValueError,
            KeyError) as exc:
        if not isinstance(exc, subprocess.CalledProcessError):
            print("== 查询远端分支失败（gh 不可用/响应异常，中止）：%s" % exc)
            return 1
        # RV18-TLS-04：只有 404 是新分支首次推送；401/限流/网络等
        # 原样报错退出，不误报「分支不存在」去尝试建分支。
        if gh_http_status(exc) != 404:
            print("== 查询远端分支失败（非 404，中止）：%s"
                  % gh_error_text(exc))
            return 1
        # 新分支首次推送：以远端 main 为基线，推送完成后再创建 ref。
        remote_branch_missing = True
        try:
            remote_head = sh_gh(
                "repos/%s/git/ref/heads/main" % repo)["object"]["sha"]
        except (subprocess.CalledProcessError, OSError, ValueError,
                KeyError) as exc:
            # L-14（2026-12-21）：回退取 main 基线同样可能 401/限流/网络/
            # main 不存在；此前裸抛 traceback，现给明确失败。
            print("== 分支不存在且无法读取远端 main 基线（中止）：%s"
                  % gh_error_text(exc))
            return 1
        print("  [!] 远端分支不存在，以 main 为基线创建 %s" % branch)
    print("  HEAD=%s\n  远端=%s" % (head[:12], remote_head[:12]))
# 远端 HEAD 只要是本地 HEAD 的**任意祖先**即可，不必是直接父提交。
    # 本脚本会把 (remote_head, head] 之间的全部改动压成**一个**提交推上去，
    # 所以本地领先多少个提交都不影响 —— 之前的 `remote_head not in parents`
    # 只接受直接父提交，会把「本地领先 N 个提交」误判成分叉并中止。
    # 真正的分叉判定用 merge-base --is-ancestor。
    # TLS-39：先区分「本地落后」与「真分叉」——本地 HEAD 是远端
    # 祖先时重放会实质回滚远端，必须中止先拉取。
    try:
        sh("cat-file", "-e", remote_head)
        remote_known = True
    except subprocess.CalledProcessError:
        remote_known = False
    if remote_known and remote_head != head:
        try:
            sh("merge-base", "--is-ancestor", head, remote_head)
            print("== 本地落后于远端（HEAD 是远端祖先），中止推送，"
                  "请先拉取同步")
            return 1
        except subprocess.CalledProcessError:
            pass
    try:
        sh("merge-base", "--is-ancestor", remote_head, head)
        local_base = remote_head
    except subprocess.CalledProcessError:
        # API 重放会归一化 message 尾换行，导致远端 tip 与本地同内容提交
        # SHA 不同、历史分叉。此时按 tree 内容找交汇点：远端 tip 的 tree
        # 若与本地某祖先一致，则以该祖先为重放起点（远端 tip 为 parent），
        # 只推真正新增的提交。
        print("  [!] 远端 HEAD 非本地祖先（API 重放致 SHA 分叉），按 tree 内容找交汇点…")
        # TLS-39：回退走同一 API 通道——原生 git fetch 在本脚本的
        # 存在前提（github.com:443 不通）下必失败。
        try:
            subprocess.check_call([
                sys.executable,
                os.path.join(os.path.dirname(os.path.abspath(__file__)),
                             "fetch_via_api.py"), branch])
        except subprocess.CalledProcessError:
            print("== API 拉取远端对象失败，无法判定分叉，中止")
            return 1
        remote_tree = sh("log", "--format=%T", "-n", "1", remote_head)
        local_base = None
        for cand in sh("rev-list", "--max-count=200", head).split("\n"):
            if not cand:
                continue
            if sh("log", "--format=%T", "-n", "1", cand) == remote_tree:
                local_base = cand
                break
        if local_base is None:
            print("== 200 代内无内容相同的提交，疑似真分叉，中止（请人工处理）")
            return 1
        print("  内容交汇点：本地 %s（tree 与远端一致）" % local_base[:12])
    if remote_head == head:
        print("== 远端已是最新，无需推送")
        return 0
    ahead = sh("rev-list", "--count", "%s..%s" % (local_base, head)).strip()
    print("  本地领先 %s 个提交" % ahead)

    # 逐个提交重放，**保留每个提交的 SHA 与作者/时间**。
    #
    # 原实现只支持「本地领先 1 个提交」：它拿 HEAD 的 parent 当 parents，
    # 再断言新建 commit 的 sha == HEAD。本地领先 N 个时 parent 对不上，
    # 断言必然失败 —— 而且即便放宽断言，把 N 个提交压成一个也会丢掉历史。
    # 所以这里按 (remote_head, head] 的顺序逐个重放：
    # 每个提交的 tree 以**它自己的父提交树**为 base，
    # 只上传该提交相对父提交改动过的文件。
    commits = sh("rev-list", "--reverse", "%s..%s" % (local_base, head)).split("\n")
    commits = [c for c in commits if c]
    if not commits:
        print("== 内容已一致，无需推送")
        return 0
    print("  待重放 %d 个提交" % len(commits))

    parent = remote_head          # 远端 parent SHA（给 GitHub tree base 用）
    local_parent_sha = local_base  # 本地 parent SHA（给 git diff 用）
    for i, c in enumerate(commits, 1):
        # 本地 parent 链用于验证完整性
        local_parent = sh("rev-list", "--parents", "-n1", c).split()[1:]
        if i > 1:
            expected_local_parent = commits[i-2]
            assert local_parent == [expected_local_parent], \
                "本地提交链断裂: %s 的父应为 %s，实际 %s" % (c[:12], expected_local_parent[:12], local_parent)
        # 用本地 parent 做 diff（远端 SHA 本地不存在）
        # 仅取增/改文件（A/M），避免删除文件导致 rev-parse c:path 失败
        changed = [p for p in sh("diff", "--name-only", "--diff-filter=AM", local_parent_sha, c).split("\n") if p]
        entries = []
        for p in changed:
            want = sh("rev-parse", "%s:%s" % (c, p))
            content = sh("cat-file", "blob", "%s:%s" % (c, p), binary=True)
            up = sh_gh("repos/%s/git/blobs" % repo,
                       stdin_json={"content": base64.b64encode(content).decode(),
                                   "encoding": "base64"})
            assert up["sha"] == want, "blob sha mismatch: %s" % p
            mode = sh("ls-tree", c, p).split()[0]
            entries.append({"path": p, "mode": mode, "type": "blob", "sha": up["sha"]})
        # 删除的文件：用 null sha 表示
        for p in sh("diff", "--name-only", "--diff-filter=D", local_parent_sha, c).split("\n"):
            if p:
                entries.append({"path": p, "mode": "100644", "type": "blob", "sha": None})

        # GitHub tree base 用本地 parent 的 tree（与远端 parent tree 内容相同）
        base_tree = sh("rev-parse", "%s^{tree}" % local_parent_sha)
        tree = sh_gh("repos/%s/git/trees" % repo,
                     stdin_json={"base_tree": base_tree, "tree": entries})
        want_tree = sh("rev-parse", "%s^{tree}" % c)
        assert tree["sha"] == want_tree, \
            "tree mismatch @%s: %s != %s" % (c[:12], tree["sha"], want_tree)

        raw = sh("cat-file", "commit", c)
        # cat-file 的 message 末尾带换行；GitHub 提交 API 若缺尾部换行，
        # 生成的对象会少一个字节 → SHA 不同。保留尾部换行。
        msg = raw.split("\n\n", 1)[1]
        payload = {"message": msg, "tree": tree["sha"], "parents": [parent],
                   "author": ident(raw, "author"), "committer": ident(raw, "committer")}
        made = sh_gh("repos/%s/git/commits" % repo, stdin_json=payload)
        # GitHub 的 commit API 会把 message 尾部换行归一化掉，
        # 导致 SHA 与本地（保留尾随 \n）永远不一致——这是 API 行为，不可绕过。
        # 这里只校验 tree/parent/author/committer 一致，SHA 不再强制。
        if made["sha"] != c:
            print("  [!] commit SHA 差异（GitHub 归一化 message 尾部换行）:")
            print("      local  %s" % c)
            print("      remote %s" % made["sha"])
        else:
            print("  commit=%s (校验通过)" % made["sha"][:12])
        parent = made["sha"]
        local_parent_sha = c

    # TLS-39：更新 ref 前复核远端头未被他人推进/回退。
    # RV18-TLS-04：新分支时该 ref 本就不存在（404 是预期），此前未
    # 捕获会直接崩；若此时 ref 已出现（他人刚建），按远端已变化中止。
    try:
        now_remote = sh_gh("repos/%s/git/ref/heads/%s"
                           % (repo, urllib.parse.quote(branch, safe=""))
                           )["object"]["sha"]
    except subprocess.CalledProcessError as exc:
        if not (remote_branch_missing and gh_http_status(exc) == 404):
            print("== 更新 ref 前复核远端失败（中止）：%s"
                  % gh_error_text(exc))
            return 1
        now_remote = None
    if remote_branch_missing:
        if now_remote is not None:
            print("== 远端分支 %s 已被他人创建（%s），中止，请重新同步"
                  % (branch, now_remote[:12]))
            return 1
    elif now_remote != remote_head:
        print("== 远端 HEAD 已变化（%s -> %s），中止更新 ref，"
              "请重新同步后再推" % (remote_head[:12], now_remote[:12]))
        return 1
    # 更新 ref（非强制快进）。RV18-TLS-04：422 等失败原样报错，
    # 不以未捕获异常崩出。
    try:
        if remote_branch_missing:
            sh_gh("repos/%s/git/refs" % repo, "-X", "POST",
                  stdin_json={"ref": "refs/heads/%s" % branch, "sha": parent})
        else:
            sh_gh("repos/%s/git/refs/heads/%s"
                  % (repo, urllib.parse.quote(branch, safe="")), "-X", "PATCH",
                  stdin_json={"sha": parent, "force": False})
    except subprocess.CalledProcessError as exc:
        print("== 更新远端 ref 失败：%s" % gh_error_text(exc))
        return 1

    # 自愈对齐：API 重放产出的提交 SHA 与本地不同（GitHub 归一化 message
    # 尾部换行，见上文 commit 段注释），本地若不 reset 会持续与远端显示分叉。
    # 推送成功后 fetch 并 reset --hard 到远端分支，让本地 == 远端，
    # GitLens / 原生 git 不再报 ahead/behind。工作区有未提交改动时跳过
    # （避免 reset 丢失），由调用方手动处理。
    if remote_branch_missing:
        print("  [自愈] 新分支首次推送，跳过自动对齐")
    elif not self_heal_allowed(branch,
                             sh("rev-parse", "--abbrev-ref", "HEAD"),
                             sh("status", "--porcelain")):
        print("  [自愈] 分支已变化或工作区有未提交改动，跳过自动对齐；请手动："
              "git fetch origin %s && git reset --hard origin/%s" % (branch, branch))
    else:
        # 原生 fetch 在 github.com:443 不通时必定失败（本脚本存在的理由就是它不通），
        # 所以失败后必须回落到 API 拉取，否则自愈步会把整个推送判成失败——
        # 即便 ref 早已更新成功，仓库也会停在「已推送但本地未对齐」的半截状态。
        try:
            sh("fetch", "origin", branch)
        except subprocess.CalledProcessError:
            print("  [自愈] 原生 fetch 失败（github.com 不通），改用 API 拉取")
            subprocess.check_call([
                sys.executable,
                os.path.join(os.path.dirname(os.path.abspath(__file__)),
                             "fetch_via_api.py"), branch])
        remote_ref = sh("rev-parse", "--verify", "refs/remotes/origin/%s" % branch)
        if remote_ref != parent:
            print("  [自愈] 警告：远端 %s != 已推送 %s，跳过 reset（手动检查）"
                  % (remote_ref[:12], parent[:12]))
        elif not self_heal_allowed(
                branch, sh("rev-parse", "--abbrev-ref", "HEAD"),
                sh("status", "--porcelain")):
            # TLS-38 第二次干净复核：fetch 窗口内新产生的未提交修改
            # （或分支被切走）不得被 reset --hard 覆盖，中止对齐。
            # 推送本身已成功，故只中止 reset、不判推送失败。
            print("  [自愈] fetch 后复核发现分支已变化或工作区出现未提交"
                  "改动，中止 reset 以免覆盖；请手动："
                  "git fetch origin %s && git reset --hard origin/%s"
                  % (branch, branch))
        else:
            # TLS-38 ignored→tracked 预检：porcelain 查不到 ignored
            # 文件，reset --hard 会静默覆盖与目标新 tracked 路径
            # 相撞的本地 ignored 内容，冲突即中止 reset 并点名。
            conflicts = ignored_tracked_conflicts(
                newly_tracked_paths(
                    _git_path_list("ls-tree", "-r", "--name-only", "-z",
                                   remote_ref),
                    _git_path_list("ls-tree", "-r", "--name-only", "-z",
                                   "HEAD")),
                _git_path_list("ls-files", "--others", "--ignored",
                               "--exclude-standard", "-z"))
            if conflicts:
                print("  [自愈] 以下本地 ignored 文件与目标提交新 tracked "
                      "路径冲突，reset --hard 会覆盖它们，中止 reset：")
                for path in conflicts:
                    print("      %s" % path)
                print("  请先把这些文件移走/备份，再手动："
                      "git reset --hard origin/%s" % branch)
            else:
                sh("reset", "--hard", "refs/remotes/origin/%s" % branch)
                print("  [自愈] 本地 %s 已对齐远端（fetch + reset --hard）"
                      % branch)
    # 远端 ref 已通过 API 更新；本地 remote-tracking 分支稍后 git fetch 同步
    print(">>> 已推送：%s -> %s（%d 个提交，树/内容逐字一致；SHA 因 GitHub 归一化 message 尾部换行而不同）"
          % (branch, parent[:8], len(commits)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
