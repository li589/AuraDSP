# -*- coding: utf-8 -*-
"""smoke_subprocess_encoding — 子进程输出解码口径门禁（2026-12-11）。

背景：2026-12-11 升级前基线跑批暴露两条假红——smoke_geometry_pin.py 与
smoke_ui_trace_contract.py——根因不是被测代码，而是**父进程按系统 ANSI 码页
解码子进程的 UTF-8 输出**：test/runner.py:23 全局设了
PYTHONIOENCODING=utf-8，子进程确实吐 UTF-8；而调用点只写 text=True 没写
encoding，于是 communicate() 的读线程抛 UnicodeDecodeError，输出被丢、
断言拿到 None、用例退化成超时。

同一类隐患散布在 test/ 与 tools/ 共 70 个调用点。本门禁守住两条规则：

  R1  文本模式的 subprocess 调用必须显式给 encoding= 或 errors=
      （不给就跟系统码页走，中文 Windows 上必抛 UnicodeDecodeError）。
  R2  子进程是 Python 脚本（sys.executable 或 .py）时必须显式
      encoding="utf-8"——这类子进程的输出含中文，断言按中文匹配，
      只有 UTF-8 解码才对得上。

原生二进制（编译器、仓库自建 exe、regsvr32/pactl 之类系统工具）按系统
码页解码即可，只要求 R1（errors="replace"）：不能因为强制 UTF-8 把原本
按 GBK 正确解码的中文改坏。

反向自检：脚本用一段合成违规文本证明扫描器真的会判红（非恒真门禁）。
"""
import ast
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCAN_DIRS = ("test", "tools")
# test/date/** 是按日期归档的历史快照，不是活门禁，不纳入扫描。
SKIP_DIRS = ("date",)

CALL_NAMES = ("run", "Popen", "check_output")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def iter_sources():
    for d in SCAN_DIRS:
        base = os.path.join(ROOT, d)
        for dirpath, dirnames, filenames in os.walk(base):
            rel = os.path.relpath(dirpath, ROOT).replace("\\", "/")
            parts = rel.split("/")
            if any(p in SKIP_DIRS for p in parts):
                dirnames[:] = []
                continue
            dirnames[:] = [n for n in dirnames if n not in ("__pycache__",)]
            for fn in filenames:
                if fn.endswith(".py"):
                    yield os.path.join(dirpath, fn)


def scan_text(text):
    """返回 (r1_violations, r2_violations)；每项是 (行号, 说明)。"""
    try:
        tree = ast.parse(text)
    except SyntaxError:
        return [], []
    lines = text.splitlines()
    r1, r2 = [], []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        fn = node.func
        name = fn.attr if isinstance(fn, ast.Attribute) else getattr(fn, "id", "")
        if name not in CALL_NAMES:
            continue
        if not (isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name)
                and fn.value.id == "subprocess"):
            continue
        kws = {k.arg: k for k in node.keywords if k.arg}
        if "text" not in kws and "universal_newlines" not in kws:
            continue
        if "encoding" in kws or "errors" in kws:
            # R2 单独查：Python 子进程必须显式 UTF-8。
            if "encoding" not in kws:
                args_src = ""
                if node.args:
                    a = node.args[0]
                    seg = lines[a.lineno - 1:a.end_lineno]
                    args_src = "\n".join(seg)
                if "sys.executable" in args_src or ".py" in args_src:
                    r2.append((node.lineno, "Python 子进程未显式 encoding="))
            continue
        args_src = ""
        if node.args:
            a = node.args[0]
            args_src = "\n".join(lines[a.lineno - 1:a.end_lineno])
        r1.append((node.lineno, "文本模式未给 encoding=/errors="))
        if "sys.executable" in args_src or ".py" in args_src:
            r2.append((node.lineno, "Python 子进程未显式 encoding="))
    return r1, r2


def main() -> int:
    total_files = 0
    all_r1, all_r2 = [], []
    for path in iter_sources():
        try:
            with open(path, "rb") as fh:
                raw = fh.read()
            text = raw.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError):
            continue
        total_files += 1
        r1, r2 = scan_text(text)
        rel = os.path.relpath(path, ROOT).replace("\\", "/")
        for ln, why in r1:
            all_r1.append("%s:%d %s" % (rel, ln, why))
        for ln, why in r2:
            all_r2.append("%s:%d %s" % (rel, ln, why))

    check("扫描到 python 文件", total_files > 0, "共 %d 个" % total_files)
    check("R1 文本模式 subprocess 均显式给编码口径",
          not all_r1, "违规 %d 处：%s" % (len(all_r1), "; ".join(all_r1[:5])))
    check("R2 Python 子进程均显式 encoding=",
          not all_r2, "违规 %d 处：%s" % (len(all_r2), "; ".join(all_r2[:5])))

    # 反向自检：合成违规文本必须被判红，证明扫描器不是恒真。
    bad = (
        "import subprocess, sys\n"
        "r = subprocess.run([sys.executable, 'x.py'], capture_output=True, text=True)\n"
        "r2 = subprocess.run(['tool.exe'], capture_output=True, text=True)\n"
    )
    br1, br2 = scan_text(bad)
    check("反向自检：文本模式缺编码被判红", len(br1) == 2, "实得 %d" % len(br1))
    check("反向自检：Python 子进程缺 UTF-8 被判红", len(br2) == 1, "实得 %d" % len(br2))
    good = ("import subprocess, sys\n"
            "r = subprocess.run([sys.executable, 'x.py'], capture_output=True, text=True,\n"
            "                   encoding='utf-8', errors='replace')\n"
            "r2 = subprocess.run(['tool.exe'], capture_output=True, text=True, errors='replace')\n")
    gr1, gr2 = scan_text(good)
    check("反向自检：合规写法不误报", not gr1 and not gr2,
          "r1=%d r2=%d" % (len(gr1), len(gr2)))

    print("RESULT: " + ("PASS" if not FAIL else "FAIL"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
