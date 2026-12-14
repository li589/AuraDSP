# -*- coding: utf-8 -*-
"""smoke_dll_dirs.py — F1 验收：插件依赖 DLL 搜索目录通用化 + cookie 回收。

背景（审查 F1，P1→边界 P0）：原实现只服务 iZotope——路径含 izotope|ozone 时
加 6 条 `C:\\Program Files\\iZotope\\Ozone 12\\...` 字面量目录；AddDllDirectory
返回的 cookie 直接丢弃、showEditor 每次都再调一次 → 进程搜索路径单调增长，
后续插件解析同名 DLL 可能绑到别人的私有副本（ABI 不匹配 → 崩溃）。

本门禁：
  [1] 驱动 test_dll_dirs.exe（临时目录树，不依赖真插件）：通用化登记 /
      幂等（200 次 setup 不增长）/ 引用计数（共用父目录不误摘）/ 回收
      （全卸载回基线）/ 环境变量 AURADSP_PLUGIN_DLL_DIRS（进程级不回收）。
  [2] 源码不变式：win32_util.cpp 内不得出现厂商名与硬编码安装路径。
  [3] 源码不变式：两个格式的 unload 必须经每实例的 releaseDllDirs() 回收
      cookie，且每实例只持有一次（只加不收 = 搜索路径泄漏；PLG-11 起 setup
      是持有计数）。
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EXE = os.path.join(ROOT, "core", "desktop", "windows", "out", "Release", "test_dll_dirs.exe")
WIN32_UTIL = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "win32_util.cpp")
INSTANCES = [
    os.path.join(ROOT, "engine", "plugins", "formats", "vst3", "vst3_instance.cpp"),
    os.path.join(ROOT, "engine", "plugins", "formats", "clap", "clap_instance.cpp"),
]

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


# ---------------------------------------------------------------- [1] 单元测试
print("=== [1] test_dll_dirs.exe（登记/幂等/引用计数/回收/环境变量） ===")
check("test_dll_dirs.exe exists", os.path.exists(EXE), EXE)
if not os.path.exists(EXE):
    print("DLLDIRS FAILURES:", FAIL)
    sys.exit(1)
try:
    r = subprocess.run([EXE], capture_output=True, text=True, errors="replace", timeout=120)
except subprocess.TimeoutExpired:
    check("exe finished", False, "timeout 120s")
    print("DLLDIRS FAILURES:", FAIL)
    sys.exit(1)
check("exit code 0", r.returncode == 0, "rc=%d err=%s" % (r.returncode, r.stderr.strip()[:200]))
try:
    d = json.loads(r.stdout.strip().splitlines()[-1])
    check("valid JSON dict", isinstance(d, dict))
except (ValueError, IndexError) as ex:
    check("valid JSON dict", False, str(ex)[:120])
    d = {}
check("all C++ assertions ok", d.get("ok") is True, "note=%s" % (d.get("note", ""),))
check("idempotent dir count (afterA==6, 200 calls stable)", d.get("afterA") == 6,
      "afterA=%s" % (d.get("afterA"),))
check("second plugin adds only own dir", d.get("afterA2") == 6 + 1, "afterA2=%s" % (d.get("afterA2"),))
check("recovers to env-only baseline", d.get("afterRelease") == 1, "afterRelease=%s" % (d.get("afterRelease"),))
check("refs baseline restored", d.get("refsAfterRelease") == 1, "refs=%s" % (d.get("refsAfterRelease"),))

# ---------------------------------------------------------------- [2] 源码不应认识厂商
print("=== [2] 源码不变式：不识别任何厂商名 / 无硬编码安装路径 ===")
def strip_comments(src):
    """去掉 // 与 /* */ 注释。注释里写历史厂商名是允许的（patched 留痕需要
    写清"原来特判谁"），代码里出现才是硬置入。"""
    # 词法感知：字符串内的 // 不当注释（TST1-36）
    out = list(src)
    i, n = 0, len(src)
    while i < n:
        if src[i] in "\"'":
            q = src[i]; i += 1
            while i < n and src[i] != q:
                i += 2 if src[i] == "\\" else 1
            i += 1
        elif src.startswith("//", i):
            while i < n and src[i] != "\n":
                out[i] = " "; i += 1
        elif src.startswith("/*", i):
            end = src.find("*/", i + 2)
            end = n if end < 0 else end + 2
            for k in range(i, end):
                if out[k] != "\n":
                    out[k] = " "
            i = end
        else:
            i += 1
    return "".join(out)


txt = open(WIN32_UTIL, encoding="utf-8", errors="replace").read()
code = strip_comments(txt).lower()
banned = ["izotope", "ozone"]
hit = [b for b in banned if b in code]
check("win32_util.cpp 代码内无厂商名", not hit, str(hit))
check("不再有 6 条字面量目录表", "izDirs" not in strip_comments(txt), "仍存在 izDirs")

# ---------------------------------------------------------------- [3] 成对回收
print("=== [3] 源码不变式：卸载路径必须回收 cookie ===")
def _func_body(src, marker):
    code = strip_comments(src)
    pos = code.find(marker)
    if pos < 0:
        return ""
    i = code.find("{", pos)
    if i < 0:
        return ""
    depth, start = 0, i
    while i < len(code):
        if code[i] == "{":
            depth += 1
        elif code[i] == "}":
            depth -= 1
            if depth == 0:
                return code[start:i + 1]
        i += 1
    return ""


for p in INSTANCES:
    check("%s 存在" % os.path.basename(p), os.path.isfile(p), p)
    src = open(p, encoding="utf-8", errors="replace").read()
    name = os.path.basename(p)
    # 回收必须在卸载路径上（全文件子串可被注释/无关代码满足）。PLG-11
    # （0e1dc06f，2026-12-11）起回收经每实例的 releaseDllDirs()：setup 改成
    # 持有计数后，showEditor 反复 acquire 必须由「每实例只持有一次」兜住，
    # acquire / release 成对收进这两个 helper。本规则此前钉死「unload() 体内
    # 逐字调用 releasePluginDllDirectories(m_meta.path)」，与那条并行改动在
    # 3bb091e8 合并后才红——规则过时，回收没有丢（2026-12-13 查清）。
    unload_body = _func_body(src, "void unload()")
    acquire_body = _func_body(src, "void acquireDllDirs(")
    rel_body = _func_body(src, "void releaseDllDirs()")
    check("%s unload() 调用 releaseDllDirs()" % name, "releaseDllDirs(" in unload_body)
    check("%s releaseDllDirs() 调用 releasePluginDllDirectories" % name,
          "releasePluginDllDirectories(" in rel_body)
    check("%s 每实例只持有一次（acquire 见已持有即返回，release 记账后清位）" % name,
          "if (m_dllDirsHeld) return;" in acquire_body
          and "if (!m_dllDirsHeld) return;" in rel_body
          and "m_dllDirsHeld = true;" in acquire_body
          and "m_dllDirsHeld = false;" in rel_body)
    check("%s setup 在实例内" % name, "setupPluginDllDirectories(" in strip_comments(src))

# 反向自检：上面三条对「卸载路径不再回收」的写法必须判红，否则规则空转。
_leased = ("void unload() {\n    releaseDllDirs();\n}\n"
           "void acquireDllDirs(const std::string& path) {\n    if (m_dllDirsHeld) return;\n"
           "    setupPluginDllDirectories(path);\n    m_dllDirsHeld = true;\n}\n"
           "void releaseDllDirs() {\n    if (!m_dllDirsHeld) return;\n    m_dllDirsHeld = false;\n"
           "    releasePluginDllDirectories(m_dllDirsPath);\n}\n")
_leaky = _leased.replace("    releaseDllDirs();\n", "")
check("reverse self-check: unload() without releaseDllDirs() fails the rule",
      "releaseDllDirs(" in _func_body(_leased, "void unload()")
      and "releaseDllDirs(" not in _func_body(_leaky, "void unload()"))

if FAIL:
    print("DLLDIRS FAILURES:", FAIL)
    sys.exit(1)
print("DLLDIRS ALL PASSED")
