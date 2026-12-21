#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_vst2_cancel_contract.py — VST2 取消路径源码契约（M-16/RV18-ENG-12）。

引擎泵队列满/停止时 postTaskAndWait 可能返回 CancelledBeforeStart：
  * activate 取消：插件状态未变，必须恢复 wasActive；
  * deactivate 取消：插件仍在 processing，必须保持 m_active=true 并 return，
    让重试 deactivate / unload 真正补发停序列（不能谎报已停）；
  * unload：wasActive 为真时必须补发 PROCESS_END + SUSPEND_RESUME(0)。

纯源码扫描，任意平台可跑；带反向自检证明扫描器不是恒绿。
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
SRC = os.path.join(ROOT, "engine", "plugins", "formats", "vst2",
                   "vst2_instance.cpp")
FAILS = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (f"  {detail}" if detail and not cond else ""))
    if not cond:
        FAILS.append(name)


def contract_violations(text):
    """返回违反取消不变量的条目；空列表 = 契约成立。"""
    bad = []
    if "m_active.store(wasActive" not in text:
        bad.append("activate 取消未恢复 wasActive")
    deact = text.split("void deactivate()", 1)
    if len(deact) != 2:
        bad.append("找不到 deactivate()")
    else:
        block = deact[1].split("static constexpr", 1)[0]
        m = re.search(r"CancelledBeforeStart.*?return;", block, re.S)
        false_store = block.find("m_active.store(false")
        if not m or (false_store >= 0 and m.start() > false_store):
            bad.append("deactivate 取消未在置 false 前 return")
    unload = text.split("void unload()", 1)
    if len(unload) != 2:
        bad.append("找不到 unload()")
    else:
        block = unload[1].split("bool activate", 1)[0]
        if not re.search(r"if \(wasActive\)\s*\{.*?PROCESS_END",
                         block, re.S):
            bad.append("unload wasActive 未补 PROCESS_END")
    return bad


def main():
    if not os.path.isfile(SRC):
        print(f"SKIP (vst2_instance.cpp not found: {SRC})")
        return 2
    text = open(SRC, encoding="utf-8").read()
    bad = contract_violations(text)
    check("activate/deactivate/unload 取消不变量成立", not bad,
          ", ".join(bad))

    # 反向自检：分别破坏两条独立不变量，扫描器必须报红。
    check("反向自检：activate 恢复 removed 命中",
          bool(contract_violations(
              text.replace("m_active.store(wasActive",
                           "m_active.store(false", 1))))
    start = text.find("void unload()")
    end = text.find("bool activate", start)
    bad_unload = (text[:start] +
                  text[start:end].replace("if (wasActive) {",
                                          "if (false) {", 1) +
                  text[end:])
    check("反向自检：unload 停序列 removed 命中",
          bool(contract_violations(bad_unload)))

    if FAILS:
        print(f"FAIL  smoke_vst2_cancel_contract ({len(FAILS)} 项)")
        return 1
    print("PASS  smoke_vst2_cancel_contract")
    return 0


if __name__ == "__main__":
    sys.exit(main())
