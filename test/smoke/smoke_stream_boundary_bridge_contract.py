#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_stream_boundary_bridge_contract.py — ENG-03 阶段2 桥/驱动接线契约（2026-12-22）。

背景：引擎阶段1 新增附加导出 auradsp_stream_boundary（新流清流级粘滞
判定，ABI 号不变）。阶段2 把通知接进三桥 test_start（测试源是新流）与
虚拟 ASIO 驱动 start()（每次完整启动是新流）。旧引擎 DLL 无此符号时
必须降级跳过——可选解析绝不入任何必备门，否则旧 DLL 会让桥/驱动整
体装载失败，比粘滞不清除严重得多。

契约（纯源码，两平台可跑）：
  1. VmPumpCore.h 定义 FnEngStreamBoundary 类型；三桥各有成员 +
     可选解析（VM 启动与 CHANGE 重建两处解析点都要），虚拟 ASIO
     loader 有类型/成员/可选解析/Unload 清零/包装方法；
  2. streamBoundary 不出现在任一必备门条件里（VM ProcessingAbiReady、
     ASIO/VAIO 桥引擎装载门、loader 装载门与 IsLoaded）；
  3. 调用点：三桥 test_start 内 testKind exchange 之后、带空守卫
     （VM 逐组 eng[g] 至多 kMaxGroups 组）；驱动 start() 在泵线程
     创建之前、且已 started 短路返回在其之前（不重复通知）；
  4. 清零点与既有可选导出同口径（VM ClearProcessingAbi、ASIO
     DestroyEngine + quarantine 重置、VAIO DestroyEngine、loader
     Unload），防模块卸载后悬空指针；
  5. 反向自检：必备门含 streamBoundary、调用缺失/顺序颠倒的合成
     样本必须被同一判别函数判违规（门禁不得空转）。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

PUMP_CORE = "core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h"
VM_BRIDGE = "core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp"
ASIO_BRIDGE = "core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp"
VAIO_BRIDGE = "core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp"
LOADER = "core/desktop/windows-drivers/04_asio_driver/AuraAsioEngineLoader.h"
DRIVER = "core/desktop/windows-drivers/04_asio_driver/AuraAsioDriver.cpp"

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


def func_body(text, sig):
    """取 sig 之后第一个 {...} 的函数体（含花括号），找不到返回空串。"""
    m = masked(text)
    at = m.find(sig)
    if at < 0:
        return ""
    b = m.find("{", at)
    if b < 0:
        return ""
    depth = 0
    i = b
    while i < len(m):
        if m[i] == "{":
            depth += 1
        elif m[i] == "}":
            depth -= 1
            if depth == 0:
                return m[b:i + 1]
        i += 1
    return ""


def if_conditions(text):
    """全部 if (...) 条件文本（平衡括号，注释/字符串已掩码）。"""
    m = masked(text)
    conds = []
    for hit in re.finditer(r"\bif\s*\(", m):
        i = hit.end() - 1
        depth = 0
        j = i
        while j < len(m):
            if m[j] == "(":
                depth += 1
            elif m[j] == ")":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        conds.append(m[i + 1:j])
    return conds


def gate_violations(text, anchor, forbidden):
    """含 anchor 的 if 条件里出现 forbidden 即违规（必备门污染）。"""
    hits = [c for c in if_conditions(text) if anchor in c]
    if not hits:
        return [f"gate condition containing {anchor!r} not found"]
    return [f"mandatory gate mentions {forbidden}: {c.strip()[:80]}"
            for c in hits if forbidden in c]


def parse_count(text):
    """GetProcAddress 解析 auradsp_stream_boundary 的次数（原文查字符串）。"""
    return len(re.findall(
        r"GetProcAddress\([^;]*?\"auradsp_stream_boundary\"\)", text, re.S))


def test_start_violations(text, sig, exchange, call_pat, guard_pat):
    body = func_body(text, sig)
    if not body:
        return [f"{sig} body not found"]
    v = []
    ex = body.find(exchange)
    call = re.search(call_pat, body)
    if ex < 0:
        v.append("testKind exchange not found")
    if call is None:
        v.append("stream boundary call not found")
    elif ex >= 0 and call.start() < ex:
        v.append("stream boundary call precedes testKind exchange")
    if re.search(guard_pat, body) is None:
        v.append("null guard not found")
    return v


pump = read(PUMP_CORE)
vm = read(VM_BRIDGE)
asio = read(ASIO_BRIDGE)
vaio = read(VAIO_BRIDGE)
loader = read(LOADER)
driver = read(DRIVER)

# ---- 1. 类型 / 成员 / 可选解析 ----
check("VmPumpCore defines FnEngStreamBoundary",
      re.search(r"using\s+FnEngStreamBoundary\s*=\s*int\(__cdecl\*\)\(void\*\)",
                masked(pump)) is not None)
check("VM bridge member + both resolve points (start + rebuild)",
      "FnEngStreamBoundary streamBoundary = nullptr" in masked(vm)
      and parse_count(vm) == 2,
      f"parse_count={parse_count(vm)}")
check("ASIO bridge member + optional resolve",
      "FnEngStreamBoundary streamBoundary = nullptr" in masked(asio)
      and parse_count(asio) == 1,
      f"parse_count={parse_count(asio)}")
check("VAIO bridge member + optional resolve",
      "FnEngStreamBoundary fnStreamBoundary = nullptr" in masked(vaio)
      and parse_count(vaio) == 1,
      f"parse_count={parse_count(vaio)}")
check("ASIO loader type + member + optional resolve",
      re.search(r"using\s+FnEngStreamBoundary\s*=\s*auradsp_status",
                masked(loader)) is not None
      and "FnEngStreamBoundary m_pfnStreamBoundary = nullptr" in masked(loader)
      and parse_count(loader) == 1,
      f"parse_count={parse_count(loader)}")

# ---- 2. 不入必备门 ----
check("VM ProcessingAbiReady excludes streamBoundary",
      "streamBoundary" not in func_body(vm, "ProcessingAbiReady()")
      and func_body(vm, "ProcessingAbiReady()") != "")
for name, text, anchor, forbidden in [
        ("ASIO bridge load gate excludes streamBoundary",
         asio, "!g_b.create", "streamBoundary"),
        ("VAIO bridge load gate excludes fnStreamBoundary",
         vaio, "!g_vaio.fnCreate", "fnStreamBoundary"),
        ("loader load gate excludes fnStreamBoundary",
         loader, "abiOk && fnCreate", "fnStreamBoundary")]:
    v = gate_violations(text, anchor, forbidden)
    check(name, not v, "; ".join(v))
check("loader IsLoaded excludes stream boundary",
      "StreamBoundary" not in func_body(loader, "bool IsLoaded()")
      and func_body(loader, "bool IsLoaded()") != "")

# ---- 3. 调用点 ----
v = test_start_violations(
    vm, "int vb_test_start(", "InterlockedExchange(&g_b.ctx.testKind",
    r"g_b\.streamBoundary\(g_b\.ctx\.eng\[g\]\)",
    r"if\s*\(\s*g_b\.streamBoundary\s*\)")
check("VM vb_test_start notifies per group after exchange", not v, "; ".join(v))
check("VM notify loop bounded by kMaxGroups with per-group guard",
      re.search(r"for\s*\(\s*int g = 0;\s*g < PumpCtx::kMaxGroups;",
                func_body(vm, "int vb_test_start(")) is not None
      and "if (g_b.ctx.eng[g])" in func_body(vm, "int vb_test_start("))

v = test_start_violations(
    asio, "int asio_test_start(", "InterlockedExchange(&g_b.tc.testKind",
    r"g_b\.streamBoundary\(g_b\.engine\)",
    r"if\s*\(\s*g_b\.streamBoundary && g_b\.engine\s*\)")
check("ASIO asio_test_start notifies after exchange", not v, "; ".join(v))

v = test_start_violations(
    vaio, "int vaio_test_start(", "InterlockedExchange(&g_vaio.tc.testKind",
    r"g_vaio\.fnStreamBoundary\(g_vaio\.pEngine\)",
    r"if\s*\(\s*g_vaio\.fnStreamBoundary && g_vaio\.pEngine\s*\)")
check("VAIO vaio_test_start notifies after exchange", not v, "; ".join(v))

start_body = func_body(driver, "AuraAsioDriver::start()")
call_at = start_body.find("StreamBoundaryGuarded(&m_engineLoader, m_engine)")
pump_at = start_body.find("AudioPumpThreadProc")
short_at = start_body.find("if (!stopPending) return ASE_OK;")
check("driver start() notifies before pump thread creation",
      0 <= call_at < pump_at,
      f"call_at={call_at} pump_at={pump_at}")
check("driver already-started short-circuit precedes notify",
      0 <= short_at < call_at,
      f"short_at={short_at} call_at={call_at}")
wrap = func_body(loader, "auradsp_status StreamBoundary(void* handle)")
check("loader wrapper guards unbound symbol and null handle",
      "if (m_pfnStreamBoundary && handle)" in wrap
      and "m_pfnStreamBoundary(handle)" in wrap)

# ---- 4. 清零点 ----
check("VM ClearProcessingAbi clears streamBoundary",
      "g_b.streamBoundary = nullptr"
      in func_body(vm, "static void ClearProcessingAbi()"))
check("ASIO DestroyEngine + quarantine clear streamBoundary",
      "g_b.streamBoundary = nullptr"
      in func_body(asio, "void DestroyEngine()")
      and masked(asio).count("g_b.streamBoundary = nullptr") >= 2,
      f"clears={masked(asio).count('g_b.streamBoundary = nullptr')}")
check("VAIO DestroyEngine clears fnStreamBoundary",
      "g_vaio.fnStreamBoundary = nullptr"
      in func_body(vaio, "void DestroyEngine()"))
check("loader Unload clears m_pfnStreamBoundary",
      "m_pfnStreamBoundary = nullptr" in func_body(loader, "void Unload()"))

# ---- 5. 反向自检 ----
_synth_gate = ("if (!g_b.engMod || !g_b.create || !g_b.streamBoundary) "
               "{ return -5; }")
check("reverse self-check: gate mentioning streamBoundary -> violation",
      gate_violations(_synth_gate, "!g_b.create", "streamBoundary") != [])
_synth_early = ("int asio_test_start(int kind) { "
                "if (g_b.streamBoundary && g_b.engine) "
                "g_b.streamBoundary(g_b.engine); "
                "InterlockedExchange(&g_b.tc.testKind, kind); }")
check("reverse self-check: notify before exchange -> violation",
      test_start_violations(
          _synth_early, "int asio_test_start(",
          "InterlockedExchange(&g_b.tc.testKind",
          r"g_b\.streamBoundary\(g_b\.engine\)",
          r"if\s*\(\s*g_b\.streamBoundary && g_b\.engine\s*\)") != [])
_synth_missing = ("int asio_test_start(int kind) { "
                  "InterlockedExchange(&g_b.tc.testKind, kind); }")
check("reverse self-check: missing notify -> violation",
      test_start_violations(
          _synth_missing, "int asio_test_start(",
          "InterlockedExchange(&g_b.tc.testKind",
          r"g_b\.streamBoundary\(g_b\.engine\)",
          r"if\s*\(\s*g_b\.streamBoundary && g_b\.engine\s*\)") != [])

print()
if fails:
    print("stream boundary bridge contract FAILURES:", fails)
    sys.exit(1)
print("stream boundary bridge contract: all checks passed")
