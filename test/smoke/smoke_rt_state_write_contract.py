# -*- coding: utf-8 -*-
"""smoke_rt_state_write_contract.py — 控制线程不得直写 RT 独占状态（H-3，2026-12-18）。

背景（审查 2026-12-18 H-3）：`set_spatial_late_send` 在 `late_send -> 0` 时由
控制线程直接调 `spatial_late_reset()`（清 4×8192 延迟线），`set_spatial_motion`
直接写 `spat_motion_phase`；这两块内存同时被音频线程读-改-写，属数据竞争（UB），
违反 P-047/RT-Safe 的「控制侧只置请求位、RT 块首消费」范式。

契约（纯源码，不需要 DLL）：
  1. engine_param_table.h 的两个空间 setter 只置请求位，不得直接调
     spatial_late_reset() / 写 spat_motion_phase；
  2. engine_internal.h 定义 kResetSpatLate = 1u << 5、kResetSpatMotion = 1u << 6；
  3. engine/chain/engine_chain.cpp 的块首消费函数处理两位（RT 侧才清状态），
     且立体声/离散两条链块首都调用该消费函数；
  4. 反向自检：把「直写」合成样本喂给同一判别函数必须判违规（门禁不得空转）。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

PARAM_TABLE = "engine/engine_param_table.h"
INTERNAL = "engine/engine_internal.h"
CHAIN = "engine/chain/engine_chain.cpp"

fails = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (f" ({detail})" if detail and not cond else ""))
    if not cond:
        fails.append(name)


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


def masked(text):
    """把注释与字符串内容替换为空格（保留换行与下标），避免注释误命中。"""
    out = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                out.append(" ")
                i += 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            out.append("  ")
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            if i + 1 < n:
                out.append("  ")
                i += 2
            continue
        if c in "\"'":
            q = c
            out.append(" ")
            i += 1
            while i < n:
                if text[i] == "\\":
                    out.append("  ")
                    i += 2
                    continue
                if text[i] == q:
                    out.append(" ")
                    i += 1
                    break
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def func_body(masked_text, name):
    """取 `name(` 之后第一个 `{...}` 的函数体（含花括号），找不到返回空串。"""
    at = masked_text.find(name + "(")
    if at < 0:
        return ""
    b = masked_text.find("{", at)
    if b < 0:
        return ""
    depth = 0
    i = b
    while i < len(masked_text):
        if masked_text[i] == "{":
            depth += 1
        elif masked_text[i] == "}":
            depth -= 1
            if depth == 0:
                return masked_text[b:i + 1]
        i += 1
    return ""


def late_setter_violations(text):
    body = func_body(masked(text), "set_spatial_late_send")
    v = []
    if not body:
        return ["set_spatial_late_send body not found"]
    if "spatial_late_reset(" in body:
        v.append("control thread calls spatial_late_reset directly")
    if "kResetSpatLate" not in body or "request_rt_state_reset" not in body:
        v.append("missing kResetSpatLate request bit")
    return v


def motion_setter_violations(text):
    body = func_body(masked(text), "set_spatial_motion")
    v = []
    if not body:
        return ["set_spatial_motion body not found"]
    if "spat_motion_phase" in body:
        v.append("control thread writes spat_motion_phase directly")
    if "kResetSpatMotion" not in body or "request_rt_state_reset" not in body:
        v.append("missing kResetSpatMotion request bit")
    return v


def consumer_violations(text):
    body = func_body(masked(text), "front_state_reset_rt")
    v = []
    if not body:
        return ["front_state_reset_rt body not found"]
    if re.search(r"if\s*\(bits\s*&\s*kResetSpatLate\)\s*\{[^}]*spatial_late_reset\s*\(",
                 body, re.S) is None:
        v.append("kResetSpatLate bit is not consumed in the RT block head")
    if re.search(r"if\s*\(bits\s*&\s*kResetSpatMotion\)\s*\{[^}]*spat_motion_phase\s*=\s*0",
                 body, re.S) is None:
        v.append("kResetSpatMotion bit is not consumed in the RT block head")
    return v


param_src = read(PARAM_TABLE)
internal_src = read(INTERNAL)
chain_src = read(CHAIN)

check("late_send setter only requests the RT-side reset",
      not late_setter_violations(param_src),
      "; ".join(late_setter_violations(param_src)))
check("motion setter only requests the RT-side reset",
      not motion_setter_violations(param_src),
      "; ".join(motion_setter_violations(param_src)))

_im = masked(internal_src)
check("kResetSpatLate is bit 5",
      re.search(r"kResetSpatLate\s*=\s*1u\s*<<\s*5", _im) is not None)
check("kResetSpatMotion is bit 6",
      re.search(r"kResetSpatMotion\s*=\s*1u\s*<<\s*6", _im) is not None)

check("RT consumer drains both spatial bits",
      not consumer_violations(chain_src),
      "; ".join(consumer_violations(chain_src)))
check("both processing chains call the block-head consumer",
      masked(chain_src).count("front_state_reset_rt(h);") >= 2,
      f"count={masked(chain_src).count('front_state_reset_rt(h);')}")

# ---- 反向自检：直写样本必须被同一判别函数判违规（防门禁空转） ----
_synth_late = ("static void set_spatial_late_send() { "
               "if (v <= 0.0001f) spatial_late_reset(h); }")
_synth_motion = ("static void set_spatial_motion() { "
                 "h->spat_motion_phase = 0.0; }")
_synth_chain = ("static void front_state_reset_rt(auradsp_handle h) { "
                "if (bits & kResetFrontGate) {} }")
check("reverse self-check: direct late reset sample -> violation",
      late_setter_violations(_synth_late) != [])
check("reverse self-check: direct phase write sample -> violation",
      motion_setter_violations(_synth_motion) != [])
check("reverse self-check: consumer without spatial bits -> violation",
      consumer_violations(_synth_chain) != [])

print()
if fails:
    print("rt state write contract FAILURES:", fails)
    sys.exit(1)
print("rt state write contract: all checks passed")
