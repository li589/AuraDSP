#!/usr/bin/env python3
"""l10n_freshness.py — l10n 生成物新鲜度门禁（审查 L-10，批 C14，2026-12-20）。

`app/auradsp_app/lib/l10n/gen/*` 由 `flutter gen-l10n` 从 `lib/l10n/app_*.arb`
生成并入库。此前没有任何门禁能发现「改了 arb 忘了重生」：成员集漂移要等编译
才报，文案/占位符漂移则完全不发声。本门禁在**隔离的临时工程**里重生一遍，与
入库产物逐字节比对——工作区零写入。

隔离工程 = pubspec.yaml + l10n.yaml + lib/l10n/app_*.arb 的副本。pubspec 必须
是真件：生成器按依赖声明决定 import（本工程依赖 material_ui，生成的是
`package:material_ui/material_ui.dart`；用最小 pubspec 会差一行 import）。

比对口径：只看 gen 目录下的 `*.dart`；CRLF/LF 归一后逐字节比较（autocrlf
检出不应误报）。多出/缺失的文件同样判 stale（arb 已删的 locale 遗留了类文件，
或新增 locale 没生成）。

check() 返回 (status, lines)，status ∈ {"ok", "stale", "error"}：
  ok     全部一致
  stale  有漂移——真实失败（退出码 1）
  error  重生本身没跑成（flutter 缺失/超时/生成器报错）——未验证（退出码 2），
         不得冒充通过，也不混同为漂移

单独运行：
    python tools/gates/l10n_freshness.py            # 走 run_dart_tests 的钉版解析
    python tools/gates/l10n_freshness.py --flutter <path>
"""

import glob
import os
import shutil
import subprocess
import sys
import tempfile

for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        _stream.reconfigure(encoding="utf-8", errors="replace")

OK = "ok"
STALE = "stale"
ERROR = "error"


def _dart_files(gen_dir):
    """gen 目录下 `*.dart` 的内容表（CRLF → LF 归一）。目录不存在返回空表。"""
    out = {}
    if not os.path.isdir(gen_dir):
        return out
    for path in sorted(glob.glob(os.path.join(glob.escape(gen_dir), "*.dart"))):
        with open(path, "rb") as fh:
            out[os.path.basename(path)] = fh.read().replace(b"\r\n", b"\n")
    return out


def _first_diff_line(a, b):
    """两段文本首个不同的行号（1 基）；一方是另一方的前缀时返回较短长度 + 1。"""
    la, lb = a.split(b"\n"), b.split(b"\n")
    for i in range(min(len(la), len(lb))):
        if la[i] != lb[i]:
            return i + 1
    return min(len(la), len(lb)) + 1


def check(app_dir, flutter, run=None, timeout=300):
    """在隔离工程里重生 l10n 并与入库产物比对。返回 (status, lines)。

    run: subprocess.run 的替身入口（测试注入）；签名与 subprocess.run 一致。
    """
    run = run or subprocess.run
    l10n = os.path.join(app_dir, "lib", "l10n")
    gen = os.path.join(l10n, "gen")
    pubspec = os.path.join(app_dir, "pubspec.yaml")
    l10n_yaml = os.path.join(app_dir, "l10n.yaml")
    arbs = sorted(glob.glob(os.path.join(glob.escape(l10n), "app_*.arb")))
    if not flutter:
        return ERROR, ["[L10N-FRESH] ERROR 没有 flutter 可执行文件，无法重生校验"]
    missing = [p for p in (pubspec, l10n_yaml) if not os.path.isfile(p)]
    if missing or not arbs:
        return ERROR, ["[L10N-FRESH] ERROR 工程缺件：%s"
                       % (missing + ([] if arbs else ["lib/l10n/app_*.arb"]))]
    with tempfile.TemporaryDirectory(prefix="auradsp_l10n_fresh_") as tmp:
        tmp_l10n = os.path.join(tmp, "lib", "l10n")
        os.makedirs(tmp_l10n)
        shutil.copy2(pubspec, os.path.join(tmp, "pubspec.yaml"))
        shutil.copy2(l10n_yaml, os.path.join(tmp, "l10n.yaml"))
        for arb in arbs:
            shutil.copy2(arb, os.path.join(tmp_l10n, os.path.basename(arb)))
        try:
            proc = run([flutter, "gen-l10n"], cwd=tmp, capture_output=True,
                       encoding="utf-8", errors="replace", timeout=timeout)
        except (OSError, subprocess.TimeoutExpired) as exc:
            return ERROR, ["[L10N-FRESH] ERROR 无法运行 flutter gen-l10n：%r" % (exc,)]
        if proc.returncode != 0:
            tail = (proc.stdout or "") + (proc.stderr or "")
            return ERROR, [
                "[L10N-FRESH] ERROR flutter gen-l10n 失败 rc=%s：" % proc.returncode,
                tail.strip()[-1500:],
            ]
        produced = _dart_files(os.path.join(tmp_l10n, "gen"))
    if not produced:
        return ERROR, ["[L10N-FRESH] ERROR flutter gen-l10n 没有产出任何 .dart"]

    committed = _dart_files(gen)
    problems = []
    for name in sorted(set(produced) | set(committed)):
        if name not in committed:
            problems.append("%s：入库产物缺失（arb 有而 gen 没有）" % name)
        elif name not in produced:
            problems.append("%s：入库产物多余（arb 已无此 locale / 遗留文件）" % name)
        elif produced[name] != committed[name]:
            problems.append("%s：与 arb 重生结果不一致（首个差异在第 %d 行）"
                            % (name, _first_diff_line(committed[name], produced[name])))
    if problems:
        return STALE, [
            "[L10N-FRESH] FAIL l10n 生成物与 arb 不同步（改了 arb 忘了重生）：",
        ] + ["    - " + p for p in problems] + [
            "  处置：在 app/auradsp_app 下运行 flutter gen-l10n 并提交 lib/l10n/gen/*",
        ]
    return OK, ["[L10N-FRESH] PASS（%d 个生成文件与 arb 重生结果逐字节一致）"
                % len(produced)]


def _resolve_flutter():
    """与 Dart 门禁同一条解析路径（toolchain 钉版优先，降级打 WARN）。"""
    import importlib.util
    here = os.path.dirname(os.path.abspath(__file__))
    p = os.path.join(here, "run_dart_tests.py")
    if os.path.isfile(p):
        try:
            spec = importlib.util.spec_from_file_location("aura_dart_gate_for_l10n", p)
            mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(mod)
            return mod.FLUTTER
        except Exception:  # noqa: BLE001 —— 解析不了就退回 PATH
            pass
    return shutil.which("flutter") or shutil.which("flutter.bat")


def main(argv=None):
    import argparse
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--flutter", default="", help="flutter 可执行文件路径（缺省走钉版解析）")
    ap.add_argument("--app-dir", default="", help="Flutter 工程目录（缺省 app/auradsp_app）")
    args = ap.parse_args(argv)
    root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    app_dir = os.path.abspath(args.app_dir or os.path.join(root, "app", "auradsp_app"))
    status, lines = check(app_dir, args.flutter or _resolve_flutter())
    for line in lines:
        print(line)
    return {OK: 0, STALE: 1, ERROR: 2}[status]


if __name__ == "__main__":
    sys.exit(main())
