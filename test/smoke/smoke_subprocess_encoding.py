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
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCAN_DIRS = ("test", "tools")
# test/date/** 是按日期归档的历史快照，不是活门禁，不纳入扫描。
SKIP_DIRS = ("date",)

CALL_NAMES = ("run", "Popen", "check_output", "check_call", "call",
              "getoutput", "getstatusoutput")
# encoding 字面量须属 UTF-8 家族（Python 子进程）或显式系统码页（原生工具，
# 仅 mbcs 这一显式写法）；gbk/cp936/locale 等一律判违规——它们正是事故形态。
UTF8_ENCODINGS = {"utf-8", "utf8", "utf-8-sig", "utf_8", "utf_8_sig"}
NATIVE_ENCODINGS = UTF8_ENCODINGS | {"mbcs", "ascii"}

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


def _const_str(node):
    return node.value if isinstance(node, ast.Constant) and isinstance(node.value, str) else None


def scan_text(text):
    """返回 (r1, r2) 违规列表；语法错误本身计一条 R1（不得静默放行）。

    覆盖绕过形态（TST1-09）：encoding='gbk'/None、命令先赋变量、
    from subprocess import run、import subprocess as sp、**kwargs 传
    text/encoding、check_call/call、text 非字面量真值。保守口径：
    无法静态证明合规（变量命令、**kwargs、非字面量 encoding）即判违规，
    除非同文件内变量赋值可追溯到合规字面量/命令列表。
    """
    try:
        tree = ast.parse(text)
    except SyntaxError as exc:
        return [(exc.lineno or 0, "语法错误无法扫描：%s" % exc.msg)], []
    # 模块别名与 from-import 名
    mod_aliases, func_aliases = {"subprocess"}, {}
    # 简单赋值追溯：name -> RHS 节点（后写覆盖，与执行序近似）
    assigns = {}
    for node in sorted(ast.walk(tree), key=lambda n: getattr(n, "lineno", 0)):
        if isinstance(node, ast.Import):
            for a in node.names:
                if a.name == "subprocess":
                    mod_aliases.add(a.asname or "subprocess")
        elif isinstance(node, ast.ImportFrom) and node.module == "subprocess":
            for a in node.names:
                if a.name in CALL_NAMES:
                    func_aliases[a.asname or a.name] = a.name
        elif isinstance(node, ast.Assign) and len(node.targets) == 1 \
                and isinstance(node.targets[0], ast.Name):
            assigns.setdefault(node.targets[0].id, []).append(node.value)
        elif isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) \
                and node.value is not None:
            assigns.setdefault(node.target.id, []).append(node.value)

    def resolve(node, depth=0):
        while isinstance(node, ast.Name) and node.id in assigns and depth < 5:
            node = assigns[node.id][-1]
            depth += 1
        return node

    def var_evidence(name):
        """变量全部赋值点的文本证据（任一赋值像 Python 即按 Python 判）。"""
        return " ".join(ast.dump(v) for v in assigns.get(name, []))

    def is_python_cmd(node):
        """命令节点是否指向 Python 子进程；无法判定返回 None。"""
        if isinstance(node, ast.Name):
            ev = var_evidence(node.id)
            if "executable" in ev or ".py" in ev:
                return True
            node = resolve(node)
        src = ast.dump(node)
        if "executable" in src or ".py" in src:
            return True
        if isinstance(node, (ast.List, ast.Tuple)) and node.elts:
            first = node.elts[0]
            if isinstance(first, ast.Name):
                ev = var_evidence(first.id)
                if "executable" in ev or ".py" in ev:
                    return True
                # 首元素变量的赋值/名字带原生可执行证据（.exe/which/编译器）
                if any(t in ev for t in (".exe", "which", "g++", "clang", "dart",
                                         "flutter", "powershell", "schtasks")):
                    return False
                if re.search(r"(?i)(^|_)exe($|_)|compiler|cxx|powershell|adb",
                             first.id):
                    return False
                return None
            lit = _const_str(resolve(first))
            if lit is not None:
                return lit.endswith(".py") or "python" in lit.lower()
            return None
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            return ".py" in node.value or "python" in node.value.lower()
        return None

    r1, r2 = [], []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        fn = node.func
        if isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name) \
                and fn.value.id in mod_aliases and fn.attr in CALL_NAMES:
            pass
        elif isinstance(fn, ast.Name) and fn.id in func_aliases:
            pass
        else:
            continue
        kws = {k.arg: k.value for k in node.keywords if k.arg}
        star_kw = [k.value for k in node.keywords if k.arg is None]
        # **kwargs：展开 dict 字面量/可追溯变量，否则保守视为含 text 且无编码
        opaque_kwargs = False
        for sk in star_kw:
            d = resolve(sk)
            if isinstance(d, ast.Call) and isinstance(d.func, ast.Name) \
                    and d.func.id == "dict" and not d.args:
                for k in d.keywords:
                    if k.arg:
                        kws.setdefault(k.arg, k.value)
                    else:
                        opaque_kwargs = True
            elif isinstance(d, ast.Dict):
                for kk, vv in zip(d.keys, d.values):
                    key = _const_str(kk) if kk is not None else None
                    if key:
                        kws.setdefault(key, vv)
                    else:
                        opaque_kwargs = True
            else:
                opaque_kwargs = True
        text_node = kws.get("text", kws.get("universal_newlines"))
        # encoding 本身即开启文本模式（subprocess 语义）
        text_mode = "encoding" in kws or "errors" in kws or opaque_kwargs
        if text_node is not None:
            t = resolve(text_node)
            if isinstance(t, ast.Constant):
                text_mode = text_mode or bool(t.value)
            else:
                text_mode = True  # 非字面量：保守按文本模式
        if not text_mode:
            continue
        py_cmd = is_python_cmd(node.args[0]) if node.args else None
        enc_node = resolve(kws["encoding"]) if "encoding" in kws else None
        enc = _const_str(enc_node) if enc_node is not None else None
        if enc is not None:
            enc_norm = enc.lower().replace("_", "-")
            if enc_norm in {e.replace("_", "-") for e in UTF8_ENCODINGS}:
                continue
            if py_cmd is not False:
                r2.append((node.lineno,
                           "Python/未知子进程 encoding=%r 非 UTF-8" % enc))
            elif enc_norm not in {e.replace("_", "-") for e in NATIVE_ENCODINGS}:
                r1.append((node.lineno,
                           "原生子进程 encoding=%r 非显式系统码页口径" % enc))
            continue
        if enc_node is not None:
            # encoding=None / 变量：None 等于跟系统码页走；变量无法证明
            r1.append((node.lineno, "encoding 非 UTF-8 字面量（None/变量）"))
            if py_cmd is not False:
                r2.append((node.lineno, "Python/未知子进程未显式 encoding='utf-8'"))
            continue
        # 无 encoding：errors= 只对可证明的原生命令满足 R1
        if "errors" in kws and py_cmd is not True:
            # errors= 显式给出解码口径满足 R1；R2 只在有 Python 正证据时
            # 触发（变量命令经赋值追溯，见 is_python_cmd）。完全不透明的
            # 参数型命令无正证据不误报——其调用方若传 Python 脚本，
            # 在调用点以字面量/赋值形态出现时仍会被追溯命中。
            continue
        r1.append((node.lineno, "文本模式未给 encoding=/errors="))
        if py_cmd is not False:
            r2.append((node.lineno, "Python/未知子进程未显式 encoding='utf-8'"))
    return r1, r2


def main() -> int:
    total_files = 0
    all_r1, all_r2 = [], []
    unreadable = []
    for path in iter_sources():
        try:
            with open(path, "rb") as fh:
                raw = fh.read()
            text = raw.decode("utf-8-sig")
        except (OSError, UnicodeDecodeError) as exc:
            # 读不出/解不出不得静默跳过：那正是扫描面真空真（TST1-09/36）。
            unreadable.append("%s: %s" % (os.path.relpath(path, ROOT), exc))
            continue
        total_files += 1
        r1, r2 = scan_text(text)
        rel = os.path.relpath(path, ROOT).replace("\\", "/")
        for ln, why in r1:
            all_r1.append("%s:%d %s" % (rel, ln, why))
        for ln, why in r2:
            all_r2.append("%s:%d %s" % (rel, ln, why))

    check("扫描面非空（test+tools 应数百文件）", total_files >= 200,
          "共 %d 个" % total_files)
    check("全部源文件可读可解码", not unreadable, "; ".join(unreadable[:5]))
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
            "r2 = subprocess.run(['tool.exe'], capture_output=True, text=True, errors='replace')\n"
            "r3 = subprocess.run(['tool.exe'], capture_output=True)  # bytes 模式合规\n")
    gr1, gr2 = scan_text(good)
    check("反向自检：合规写法不误报", not gr1 and not gr2,
          "r1=%d r2=%d" % (len(gr1), len(gr2)))
    # TST1-09 绕过形态逐一必须被检出（变异自检）。
    bypasses = {
        "encoding='gbk'": "import subprocess,sys\nsubprocess.run([sys.executable,'x.py'],text=True,encoding='gbk')\n",
        "encoding=None": "import subprocess\nsubprocess.run(['t.exe'],text=True,encoding=None)\n",
        "命令先赋变量": "import subprocess\ncmd=[__import__('sys').executable,'x.py']\nsubprocess.run(cmd,text=True,errors='replace')\n",
        "from-import": "from subprocess import run\nrun(['t.exe'],text=True)\n",
        "模块别名": "import subprocess as sp\nsp.run(['t.exe'],text=True)\n",
        "**kwargs 传 text": "import subprocess\nkw={'text':True}\nsubprocess.run(['t.exe'],**kw)\n",
        "不透明 **kwargs": "import subprocess\nsubprocess.run(['t.exe'],**opts)\n",
        "check_call": "import subprocess\nsubprocess.check_call(['t.exe'],text=True)\n",
        "语法错误文件": "import subprocess\ndef broken(:\n",
        "encoding 变量": "import subprocess,sys\nsubprocess.run([sys.executable,'x.py'],text=True,encoding=enc)\n",
    }
    for label, src in bypasses.items():
        vr1, vr2 = scan_text(src)
        check("反向自检（绕过形态）：%s 被检出" % label, bool(vr1 or vr2),
              "r1=%s r2=%s" % (vr1, vr2))

    print("RESULT: " + ("PASS" if not FAIL else "FAIL"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
