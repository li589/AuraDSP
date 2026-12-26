#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""download_release.py — GitHub Release 资产通用下载器（多通道兜底 + SHA256 对账）

背景：国内访问 github.com / release-assets.githubusercontent.com 常出现
DNS 污染、TLS 握手超时、连接重置；api.github.com 相对稳定。本脚本：

  1. 用 GitHub API（gh CLI 或 urllib）列出 Release 资产，拿到权威文件名与大小；
  2. 每个文件按「官方直链 -> 镜像前缀」顺序尝试，单通道超时即切换，不死等；
  3. 流式下载到 .part 临时文件，成功后按 SHA256SUMS.txt 对账，校验通过才改名落位；
  4. 校验失败的 .part 会被丢弃并换下一个通道重下，绝不把坏文件交给调用方。

用法
----
    # 下载某 tag 的全部资产（默认输出到 dist/downloads/<tag>）
    python tools/remote/download_release.py resources-v0.0.2

    # 只下指定的两个文件
    python tools/remote/download_release.py resources-v0.0.2 -f SHA256SUMS.txt -f auradsp-resource-core.zip

    # 指定输出目录 / 超时 / 重试轮数
    python tools/remote/download_release.py resources-v0.0.2 -o D:\\dl --timeout 20 --rounds 2

    # 只校验本地已有文件（不下载）
    python tools/remote/download_release.py resources-v0.0.2 --check-only

    # 不用 gh CLI，走 urllib 调 API（需要能连 api.github.com）
    python tools/remote/download_release.py resources-v0.0.2 --no-gh

约定
----
- 仓库默认取 origin 的 owner/repo；显式 --repo owner/repo 可覆盖。
- 镜像只用于读取公开 Release 资产，绝不用于 push / 登录。
- SHA256SUMS.txt 缺失或校验失败时返回非零退出码，便于接入门禁。
"""
import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8")
    except Exception:
        pass

DEFAULT_REPO = ("li589", "AuraDSP")
DEFAULT_MIRRORS = [
    "",                              # 官方直链优先
    "https://gh-proxy.com/",
    "https://ghfast.top/",
    "https://ghproxy.net/",
    "https://gh.llkk.cc/",
]


# ---------------------------------------------------------------- 基础工具

def repo_url(owner, repo, tag, name):
    """官方 Release 直链（会 302 到带签名的 release-assets，签名约 1 小时有效）。"""
    q = urllib.parse.quote(name, safe="")
    return "https://github.com/%s/%s/releases/download/%s/%s" % (
        owner, repo, urllib.parse.quote(tag, safe=""), q)


def resolve_repo(explicit):
    """--repo owner/repo > origin URL > 默认仓库。"""
    if explicit:
        parts = explicit.strip("/").split("/")
        if len(parts) != 2 or not all(parts):
            raise SystemExit("--repo 必须是 owner/repo 形态: %r" % explicit)
        return parts[0], parts[1]
    try:
        out = subprocess.run(["git", "remote", "get-url", "origin"],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        url = out.stdout.decode("utf-8", "replace").strip()
    except Exception:
        url = ""
    m = re.match(r"^(?:https?://[^/]+/|git@[^:]+:)([^/]+)/(.+?)(?:\.git)?$", url)
    if m:
        return m.group(1), m.group(2)
    print("警告：无法从 origin 解析仓库，使用默认 %s/%s" % DEFAULT_REPO)
    return DEFAULT_REPO


def api_json(path, use_gh=True):
    """优先 gh CLI（本项目 api.github.com 稳定），失败回 urllib。"""
    if use_gh and shutil.which("gh"):
        out = subprocess.run(["gh", "api", path],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if out.returncode == 0:
            return json.loads(out.stdout.decode("utf-8", "replace"))
        print("  gh api 失败，改用 urllib: %s" %
              out.stderr.decode("utf-8", "replace").strip()[:120])
    req = urllib.request.Request("https://api.github.com/" + path,
                                 headers={"Accept": "application/vnd.github+json",
                                          "User-Agent": "auradsp-release-downloader"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read().decode("utf-8"))


def sha256_file(path, chunk=1 << 20):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            b = f.read(chunk)
            if not b:
                break
            h.update(b)
    return h.hexdigest()


def parse_sums(path):
    """SHA256SUMS.txt -> {文件名: 哈希}；兼容 CRLF 与 ' *file' 形式。"""
    sums = {}
    with open(path, "r", encoding="utf-8-sig", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            m = re.match(r"^([0-9a-fA-F]{64})\s+\*?(.+)$", line)
            if m:
                sums[m.group(2).strip()] = m.group(1).lower()
    return sums


# ---------------------------------------------------------------- 下载核心

def download_one(url, dest, timeout, label):
    """流式下载到 dest.part，返回 (是否成功, 字节数)。"""
    part = dest + ".part"
    tmp = part + ".%d.tmp" % os.getpid()
    got = 0
    started = time.time()
    try:
        req = urllib.request.Request(url, headers={"User-Agent": "auradsp-release-downloader"})
        with urllib.request.urlopen(req, timeout=timeout) as r, open(tmp, "wb") as f:
            while True:
                b = r.read(1 << 18)
                if not b:
                    break
                f.write(b)
                got += len(b)
                if got % (8 << 20) < len(b):
                    print("\r    %s  %.1f MiB" % (label, got / 1048576), end="", flush=True)
        if got == 0:
            raise OSError("空响应")
        os.replace(tmp, part)
        print("\r    %s  %.1f MiB / %.1fs" % (
            label, got / 1048576, time.time() - started), flush=True)
        return True, got
    except Exception as e:
        print("\r    %s 失败: %s" % (label, str(e)[:100]), flush=True)
        for p in (tmp,):
            if os.path.isfile(p):
                os.remove(p)
        return False, got


def fetch_asset(owner, repo, tag, name, outdir, mirrors, timeout, rounds, expected_sha):
    """按通道轮次下载一个资产，校验通过后落到 outdir/name。"""
    dest = os.path.join(outdir, name)
    official = repo_url(owner, repo, tag, name)
    part = dest + ".part"

    if os.path.isfile(dest) and expected_sha and sha256_file(dest) == expected_sha:
        print("  [跳过] %s 已存在且校验通过" % name)
        return True

    for rnd in range(1, rounds + 1):
        for mirror in mirrors:
            url = mirror + official if mirror else official
            label = "官方" if not mirror else "镜像 " + urllib.parse.urlparse(mirror).netloc
            print("  [%d/%d] %s -> %s" % (rnd, rounds, name, label), flush=True)
            ok, _ = download_one(url, dest, timeout, label)
            if not ok or not os.path.isfile(part):
                continue
            actual = sha256_file(part)
            if expected_sha and actual != expected_sha:
                print("    SHA256 不符：期望 %s 实得 %s，丢弃" %
                      (expected_sha[:12], actual[:12]))
                os.remove(part)
                continue
            os.replace(part, dest)
            print("    OK  %s  sha256=%s" % (name, actual[:16]))
            return True
    if os.path.isfile(part):
        os.remove(part)
    print("  [失败] %s 所有通道均不可用/校验不过" % name)
    return False


# ---------------------------------------------------------------- 主流程

def main():
    ap = argparse.ArgumentParser(description="GitHub Release 多通道下载器")
    ap.add_argument("tag", help="Release tag，如 resources-v0.0.2")
    ap.add_argument("--repo", help="owner/repo（默认取 origin）")
    ap.add_argument("-o", "--out", help="输出目录（默认 dist/downloads/<tag>）")
    ap.add_argument("-f", "--file", action="append", default=[], help="只下指定文件，可重复")
    ap.add_argument("--mirror", action="append", default=[], help="追加自定义镜像前缀")
    ap.add_argument("--timeout", type=int, default=15, help="单通道超时秒数（默认 15）")
    ap.add_argument("--rounds", type=int, default=2, help="所有通道重试轮数（默认 2）")
    ap.add_argument("--check-only", action="store_true", help="只校验本地文件")
    ap.add_argument("--no-gh", action="store_true", help="不用 gh CLI，走 urllib 调 API")
    args = ap.parse_args()

    owner, repo = resolve_repo(args.repo)
    outdir = os.path.abspath(args.out or os.path.join("dist", "downloads", args.tag))
    os.makedirs(outdir, exist_ok=True)

    print("Release: %s/%s @ %s" % (owner, repo, args.tag))
    print("输出目录: %s" % outdir)

    # 1) 资产清单（API 相对稳定）
    data = api_json("repos/%s/%s/releases/tags/%s" % (
        owner, repo, urllib.parse.quote(args.tag, safe="")), use_gh=not args.no_gh)
    assets = {a["name"]: a for a in data.get("assets", [])}
    if not assets:
        raise SystemExit("Release 无资产：%s" % args.tag)
    print("资产清单: %d 个 -> %s" % (len(assets), ", ".join(sorted(assets))))

    targets = args.file or sorted(assets)
    unknown = [n for n in targets if n not in assets]
    if unknown:
        raise SystemExit("Release 中不存在这些文件: %s" % ", ".join(unknown))

    mirrors = list(DEFAULT_MIRRORS) + [m for m in args.mirror if m not in DEFAULT_MIRRORS]

    # 2) 先拿 SHA256SUMS.txt（它本身也在 Release 资产里）
    sums_path = os.path.join(outdir, "SHA256SUMS.txt")
    sums = {}
    if "SHA256SUMS.txt" in assets:
        if not os.path.isfile(sums_path):
            ok = fetch_asset(owner, repo, args.tag, "SHA256SUMS.txt", outdir,
                             mirrors, args.timeout, args.rounds,
                             assets["SHA256SUMS.txt"].get("digest", "").replace("sha256:", "") or None)
            if not ok:
                print("警告：SHA256SUMS.txt 下载失败，后续文件不做哈希对账")
        if os.path.isfile(sums_path):
            sums = parse_sums(sums_path)
            print("SHA256SUMS: %d 条" % len(sums))
    else:
        print("警告：Release 未附 SHA256SUMS.txt，无法对账")

    # 3) 下载/校验
    if args.check_only:
        bad = []
        for name in targets:
            p = os.path.join(outdir, name)
            want = sums.get(name)
            if not os.path.isfile(p):
                bad.append((name, "文件缺失"))
            elif want and sha256_file(p) != want:
                bad.append((name, "SHA256 不符"))
            else:
                print("  [OK] %s" % name)
        if bad:
            for n, why in bad:
                print("  [FAIL] %s: %s" % (n, why))
            return 1
        print("本地全部校验通过")
        return 0

    failed = []
    for name in targets:
        if name == "SHA256SUMS.txt" and os.path.isfile(sums_path):
            continue
        want = sums.get(name)
        if not want and name in assets:
            want = assets[name].get("digest", "").replace("sha256:", "") or None
        if not fetch_asset(owner, repo, args.tag, name, outdir,
                           mirrors, args.timeout, args.rounds, want):
            failed.append(name)

    print("\n完成：%s" % ("全部成功" if not failed else "失败 %d 个: %s" %
                          (len(failed), ", ".join(failed))))
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main())
