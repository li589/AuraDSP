#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_shadow_publish_contract.py — 影子槽指针发布源码契约（PLT-01 / P-085）。

liveprog/ddc/comp/reverb 四处影子槽的活动指针此前是裸指针读写，
注释以「x86-64 对齐指针存即原子」论证。单拷贝原子不等于发布语义：
弱序架构（Android ARM64）允许影子槽字段写与指针写重排，RT 可见
新指针 + 旧字段（已释放的 codehandle / sosPointer）。mEQ 已在
P-064 用 acquire/release 收口，本 smoke 钉住其余四处同口径：

  1. jdsp_header.h 提供 aura_ptr_load_acquire / aura_ptr_store_release
     （Win32 Interlocked / POSIX __atomic ACQUIRE/RELEASE）；
  2. 四个活动指针（eel / ddcActive / compActive / reverbActive）
     在各自实现文件与 engine_chain.cpp 中不存在裸读写形态；
  3. PATCHES.md 有 P-085 登记。
纯源码扫描，任意平台可跑。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HDR = os.path.join(ROOT, "engine", "legacy", "jdsp", "jdsp_header.h")
PATCHES = os.path.join(ROOT, "engine", "legacy", "PATCHES.md")
FILES = {
    "eel": os.path.join(ROOT, "engine", "legacy", "jdsp", "Effects",
                        "liveprogWrapper.c"),
    "ddcActive": os.path.join(ROOT, "engine", "legacy", "jdsp", "Effects",
                              "vdc.c"),
    "compActive": os.path.join(ROOT, "engine", "legacy", "jdsp", "Effects",
                               "dynamic.c"),
    "reverbActive": os.path.join(ROOT, "engine", "legacy", "jdsp", "Effects",
                                 "reverb.c"),
}
CHAIN = os.path.join(ROOT, "engine", "chain", "engine_chain.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


hdr = open(HDR, encoding="utf-8").read()
patches = open(PATCHES, encoding="utf-8").read()

check("aura_ptr_load_acquire 定义在位",
      "aura_ptr_load_acquire" in hdr and "__ATOMIC_ACQUIRE" in hdr)
check("aura_ptr_store_release 定义在位",
      "aura_ptr_store_release" in hdr and "__ATOMIC_RELEASE" in hdr)
check("Win32 走 Interlocked 指针交换",
      "_InterlockedCompareExchangePointer" in hdr and
      "_InterlockedExchangePointer" in hdr)
check("PATCHES.md 登记 P-085", "P-085" in patches)

# 裸读写形态：jdsp->FIELD 后跟赋值/分号/括号/比较等直接使用，
# 而不是作为 aura_ptr_* 的参数（&jdsp->FIELD）。
def strip_comments(src):
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    return re.sub(r"//[^\n]*", "", src)


for field, path in FILES.items():
    src = strip_comments(open(path, encoding="utf-8").read())
    bare = re.findall(r"jdsp->%s(?![\w])" % field, src)
    guarded = re.findall(r"&jdsp->%s(?![\w])" % field, src)
    check("%s 无裸读写（%d 处全经助手）" % (field, len(guarded)),
          len(bare) == len(guarded) and len(guarded) > 0,
          "bare=%d guarded=%d" % (len(bare), len(guarded)))

chain = open(CHAIN, encoding="utf-8").read()
check("engine_chain 读 eel 经助手",
      "aura_ptr_load_acquire" in chain and
      not re.search(r"=\s*h->jdsp\.eel\s*;", chain))

print()
if FAIL:
    print("FAILED: %d" % len(FAIL))
    sys.exit(1)
print("shadow publish contract: all checks passed")
