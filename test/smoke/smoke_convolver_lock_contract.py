#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_convolver_lock_contract.py — T2（2026-12-17，owner 裁定 A）。

convolver.mix / convolver.enable 的写侧必须与 RT 同持 jdsp_lock：
  * set_convolver_mix 的三字段写（auraConvWet/Dry/MixUsed）；
  * set_convolver_enable / clear_convolver_loaded / set_convolver_ir_path
    调用 apply_convolver 的前后。
而 apply_convolver 内部**不得**加锁（create 的 apply_params_locked 路径
无需锁，jdsp_lock 非递归，内部加锁会重入死锁）。

本门禁为纯源码契约；附反向自检，证明检查器不是恒绿。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PARAM = os.path.join(ROOT, "engine", "engine_param_table.h")
CHAIN = os.path.join(ROOT, "engine", "chain", "engine_chain.cpp")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def body_of(text, signature):
    i = text.find(signature)
    if i < 0:
        return ""
    b = text.find("{", i)
    if b < 0:
        return ""
    depth = 0
    for j in range(b, len(text)):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return text[i:j + 1]
    return ""


def locked_around(body, token):
    """token 出现在 jdsp_lock(...) 与 jdsp_unlock(...) 之间。"""
    at = body.find(token)
    if at < 0:
        return False
    lock = body.rfind("jdsp_lock(", 0, at)
    unlock = body.find("jdsp_unlock(", at)
    return lock >= 0 and unlock > at


def balanced(body):
    return body.count("jdsp_lock(") == body.count("jdsp_unlock(")


param = read(PARAM)
chain = read(CHAIN)

mix = body_of(param, "static auradsp_status set_convolver_mix")
check("set_convolver_mix 找到函数体", bool(mix))
check("mix: auraConvWet 在 jdsp_lock 区内", locked_around(mix, "auraConvWet ="))
check("mix: auraConvDry 在 jdsp_lock 区内", locked_around(mix, "auraConvDry ="))
check("mix: auraConvMixUsed 在 jdsp_lock 区内", locked_around(mix, "auraConvMixUsed ="))
check("mix: lock/unlock 配对", balanced(mix))

enable = body_of(param, "static auradsp_status set_convolver_enable")
check("set_convolver_enable 找到函数体", bool(enable))
check("enable: apply_convolver 在 jdsp_lock 区内",
      locked_around(enable, "apply_convolver(h)"))
check("enable: lock/unlock 配对", balanced(enable))

clear = body_of(param, "static void clear_convolver_loaded")
check("clear_convolver_loaded 找到函数体", bool(clear))
check("clear: apply_convolver 在 jdsp_lock 区内",
      locked_around(clear, "apply_convolver(h)"))
check("clear: lock/unlock 配对", balanced(clear))

ir = body_of(param, "static auradsp_status set_convolver_ir_path")
check("set_convolver_ir_path 找到函数体", bool(ir))
check("ir: apply_convolver 在 jdsp_lock 区内",
      locked_around(ir, "apply_convolver(h)"))

apply_body = body_of(chain, "void apply_convolver(auradsp_handle h)")
check("apply_convolver 找到函数体", bool(apply_body))
check("apply_convolver 内部不加锁（防非递归重入）",
      "jdsp_lock(" not in apply_body)

# ---- 反向自检：去掉锁必须判红 ----
synthetic_unlocked = (
    "static void f() {\n  apply_convolver(h);\n}\n")
check("反向自检：无锁样本判定为未保护",
      not locked_around(synthetic_unlocked, "apply_convolver(h)"))
synthetic_locked = (
    "static void f() {\n  jdsp_lock(&h->jdsp);\n  apply_convolver(h);\n"
    "  jdsp_unlock(&h->jdsp);\n}\n")
check("反向自检：有锁样本判定为已保护",
      locked_around(synthetic_locked, "apply_convolver(h)"))

print()
if FAIL:
    print("convolver lock contract FAILURES:", FAIL)
    sys.exit(1)
print("convolver lock contract: all checks passed")
