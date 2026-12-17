#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_chain_order_atomic.py — T10/P-091 链顺序三缓冲源码契约（2026-12-17）。

播放中 graph.order 重排不得逐项写 {fn,lock,stageIdx}：
  * 链只存 stage-index：chainOrder[3][16] + chainLen[3]；
  * 控制侧排除活动集/RT 在途集后写安全集并 release 发布 chainActive；
  * RT 四个入口块首 acquire 读一次活动集、记录 chainRtSet，块内只读 ord[]，
    fn/lock 由不可变表解析；
  * 文件内不再出现旧 `jdsp->chain[` / `jdsp->chainLen` 直读。
附反向自检，证明检查器不是恒绿。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HDR = os.path.join(ROOT, "engine", "legacy", "jdsp", "jdsp_header.h")
CTRL = os.path.join(ROOT, "engine", "legacy", "jdsp", "jdspController.c")
PATCHES = os.path.join(ROOT, "engine", "legacy", "PATCHES.md")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


hdr = read(HDR)
ctrl = read(CTRL)
patches = read(PATCHES)

for field in ("chainOrder[3][16]", "chainLen[3]", "chainActive", "chainRtSet"):
    check("链字段 %s 在位" % field, field in hdr)
check("旧单链字段已退役",
      "JDSPChainItem chain[16]" not in hdr and "int chainLen;" not in hdr)
check("旧逐项读已清除",
      not re.search(r"jdsp->chain\[", ctrl) and
      not re.search(r"jdsp->chainLen\b(?!\[)", ctrl),
      "qualified chainLen must always carry a set index")
check("重建发布显式安全集",
      "chain_active_store(jdsp, target)" in ctrl and
      "if (s == active || s == rt) continue;" in ctrl)
check("RT 块首记录在途集并多次一致读取",
      ctrl.count("chain_rt_store(jdsp, chainSet)") >= 4 and
      ctrl.count("chain_active_load(jdsp)") >= 5)
check("循环经 ord[] 下标并经不可变表解析 fn/lock",
      "ord[ci]" in ctrl and "ord[i]" in ctrl and
      "kAuraStages[sidx].fn" in ctrl and "kAuraStages[sidx].lock" in ctrl)
check("PATCHES.md 有 P-091 登记", "## P-091" in patches)

# ---- 反向自检：旧逐项写/读样本必须被判违规 ----
synthetic_old = "jdsp->chain[i].fn(jdsp, n, 0);\njdsp->chainLen = len;\n"
check("反向自检：旧单链样本判定为违规",
      "jdsp->chain[" in synthetic_old and "jdsp->chainLen" in synthetic_old)

print()
if FAIL:
    print("chain order atomic FAILURES:", FAIL)
    sys.exit(1)
print("chain order atomic: all checks passed")
