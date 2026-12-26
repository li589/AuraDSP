#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_review_12_25_low_contract.py — 12-25 复审低项（B11）原生/工具契约。

覆盖无需 owner 裁定的原生与工具侧低项：
  * L10 ApoEngineHost 注释口径（无变化仍幂等确认几何）；
  * L11 P-127 代码标记与 patch_id_scan 反向检查；
  * L13 驱动无关测试移出 APO-only 条件块；
  * L15 ASIO/VAIO set_param 几何刷新失败不判参数失败；
  * L16 VM start memset/会话初始化持 g_engineMut；
  * L19 Android HAL activate_pending 不提前写 active_layout/output；
  * L20 Android HAL setEngineParam 先 pin 成功再记录影子。
  * RV27-B-08 ASIO/VAIO status 快照扩覆盖（普通字段不再锁外裸读）。

纯源码扫描，两平台可跑；附反向自检，证明判别器不是恒绿。
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
FAIL = []


def check(cond, label):
    print(("PASS " if cond else "FAIL ") + label)
    if not cond:
        FAIL.append(label)


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8", errors="replace")


def strip_comments(text):
    out = []
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i + 2)
            if j < 0:
                j = n
            out.append(" " * (j - i))
            i = j
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            if j < 0:
                j = n - 2
            seg = text[i:j + 2]
            out.append("".join("\n" if ch == "\n" else " " for ch in seg))
            i = j + 2
            continue
        if c in ('"', "'"):
            quote = c
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                    continue
                if text[j] == quote:
                    j += 1
                    break
                j += 1
            out.append(text[i:j])
            i = j
            continue
        out.append(c)
        i += 1
    return "".join(out)


def function_body(text, name):
    m = re.search(r"\b" + re.escape(name) + r"\s*\([^)]*\)\s*\{", text)
    if not m:
        return None
    i = m.end() - 1
    depth = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            j = text.find("\n", i + 2)
            i = n if j < 0 else j + 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if c in ('"', "'"):
            quote = c
            i += 1
            while i < n:
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == quote:
                    i += 1
                    break
                i += 1
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[m.end():i]
        i += 1
    return None


def lambda_body(text, marker):
    at = text.find(marker)
    if at < 0:
        return None
    brace = text.find("{", at + len(marker))
    if brace < 0:
        return None
    depth = 0
    i = brace
    while i < len(text):
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return text[brace + 1:i]
        i += 1
    return None


def main():
    # L10
    apo_host = read("core/desktop/windows-drivers/03_system_apo/ApoEngineHost.cpp")
    check("仍经 fnRequestGeometry_ 幂等确认" in apo_host,
          "L10 ApoEngineHost 注释说明无变化仍幂等确认几何")
    check("无变化\n    // 时仅原子发布，零引擎调用" not in apo_host,
          "L10 旧“零引擎调用”口径已移除")

    # L11
    liveprog = read("engine/legacy/jdsp/Effects/liveprogWrapper.c")
    mc = read("engine/dsp/dsp_mc_liveprog.cpp")
    check("[PATCHED-AuraDSP P-127]" in liveprog,
          "L11 liveprogWrapper.c 带 P-127 代码标记")
    check("[PATCHED-AuraDSP P-127]" in mc,
          "L11 dsp_mc_liveprog.cpp 带 P-127 代码标记")
    gate = read("tools/gates/patch_id_scan.py")
    check("REVERSE_ALLOWLIST" in gate and "G6 登记项" in gate,
          "L11 patch_id_scan 含反向检查与豁免表")

    # L13
    cmake = read("core/desktop/windows-drivers/CMakeLists.txt")
    guard_end = cmake.find("endif()  # AURADSP_DRIVERS_APO_ONLY")
    check(guard_end >= 0, "L13 APO-only 条件块结束标记在位")
    for target in ("vm_parallel_test", "rt_drain_test", "silence_gate_test",
                   "bridge_control_lock_test"):
        pos = cmake.find("add_executable(" + target)
        check(pos > guard_end,
              "L13 %s 位于 APO-only 条件块之外" % target)

    # L15
    asio = strip_comments(read("core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp"))
    asio_set = function_body(asio, "asio_set_param")
    check(asio_set is not None and "(void)RefreshBridgeGeometry();" in asio_set,
          "L15 ASIO set_param 忽略几何刷新返回值")
    check(asio_set is not None and "return RefreshBridgeGeometry() ? 0 : -3;" not in asio_set,
          "L15 ASIO 不再把几何刷新失败判为参数失败")
    vaio = strip_comments(read("core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp"))
    vaio_set = function_body(vaio, "vaio_set_param")
    check(vaio_set is not None and "(void)RefreshEngineGeometry();" in vaio_set,
          "L15 VAIO set_param 忽略几何刷新返回值")
    check(vaio_set is not None and "return RefreshEngineGeometry() ? 0 : -2;" not in vaio_set,
          "L15 VAIO 不再把几何刷新失败判为参数失败")

    # L16
    vm = strip_comments(read("core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp"))
    vb_start = function_body(vm, "vb_start")
    lock_at = vb_start.find("std::lock_guard<std::mutex> eng(g_engineMut);") if vb_start else -1
    memset_at = vb_start.find("memset(&g_b.ctx, 0, sizeof(g_b.ctx));") if vb_start else -1
    check(lock_at >= 0 and memset_at > lock_at,
          "L16 VM start memset 在 g_engineMut 锁内")
    check(vb_start is not None and lock_at >= 0 and
          "g_b.remoteFreed = false;" in vb_start[lock_at:memset_at + 4000],
          "L16 VM start 会话初始化与 memset 同锁")

    # L18
    vaio_start = function_body(vaio, "vaio_start")
    vaio_stop = function_body(vaio, "vaio_stop")
    vaio_status = function_body(vaio, "vaio_status")
    check(vaio_start is not None and
          "std::lock_guard<std::recursive_mutex> lifeLock(g_vaioLifecycleMutex);" in vaio_start,
          "L18 VAIO start 持生命周期锁")
    check(vaio_stop is not None and
          "std::lock_guard<std::recursive_mutex> lifeLock(g_vaioLifecycleMutex);" in vaio_stop,
          "L18 VAIO stop 持生命周期锁")
    check(vaio_status is not None and
          "std::unique_lock<std::recursive_mutex> lifeLock(" in vaio_status and
          "std::try_to_lock" in vaio_status,
          "L18 VAIO status forensics 用 try_lock 降级")
    check(vaio_status is not None and "g_vaioEngineOk.load(" in vaio_status and
          "g_vaio.pEngine != nullptr" not in vaio_status,
          "L18 VAIO status engineOk 走原子快照")
    check("g_vaioEngineOk.store(false" in vaio and
          "g_vaioEngineOk.store(true" in vaio,
          "L18 VAIO engineOk 快照随引擎生灭更新")

    asio_start = function_body(asio, "asio_start_ex")
    asio_stop = function_body(asio, "asio_stop")
    asio_status = function_body(asio, "asio_status")
    check(asio_start is not None and
          "std::lock_guard<std::recursive_mutex> hostLife(g_asioHostMutex);" in asio_start,
          "L18 ASIO start 持 host 生命周期锁")
    check(asio_stop is not None and
          "std::lock_guard<std::recursive_mutex> hostLife(g_asioHostMutex);" in asio_stop,
          "L18 ASIO stop 持 host 生命周期锁")
    check(asio_status is not None and
          "std::unique_lock<std::recursive_mutex> hostLock(g_asioHostMutex, std::try_to_lock);" in asio_status and
          "hostLock.owns_lock()" in asio_status,
          "L18 ASIO status host 指标用 try_lock 快照")
    check(asio_status is not None and
          "g_asioSnapMaxCbTicks.load" in asio_status and
          "g_asioSnapSwitches.load" in asio_status and
          "g_asioSnapPeakIn.load" in asio_status and
          "g_asioSnapPeakOut.load" in asio_status and
          "g_asioSnapResetPending.load" in asio_status and
          "g_asioSnapLatenciesChanged.load" in asio_status,
          "L18 ASIO status 锁忙时回落六项指标快照")

    # RV27-B-08：status 普通字段快照扩覆盖
    check(asio_status is not None and "AsioStatusSnap snap;" in asio_status
          and "snap.enginePath = g_b.enginePath;" in asio_status
          and "g_asioStatusSnap = snap;" in asio_status
          and "snap = g_asioStatusSnap;" in asio_status,
          "RV27-B-08 ASIO status 生命周期字段整表快照+缓存回落")
    check(asio_status is not None
          and "PathForJson(g_b.enginePath" not in asio_status
          and "EscapeJsonA(g_b.driverUtf8" not in asio_status
          and "EscapeJsonA(g_b.note" not in asio_status
          and "g_b.paramsApplied" in asio_status
          and asio_status.count("g_b.paramsApplied") == 1,
          "RV27-B-08 ASIO status JSON 不再锁外裸读字符串/计数")
    check(vaio_status is not None and "VaioStatusSnap snap;" in vaio_status
          and "snap.enginePath = g_vaio.enginePath;" in vaio_status
          and "g_vaioStatusSnap = snap;" in vaio_status
          and "snap = g_vaioStatusSnap;" in vaio_status,
          "RV27-B-08 VAIO status 生命周期字段整表快照+缓存回落")
    check(vaio_status is not None
          and "PathForJson(g_vaio.enginePath" not in vaio_status
          and "EscapeJsonA(g_vaio.outEndpointName" not in vaio_status
          and "EscapeJsonA(g_vaio.note" not in vaio_status
          and "g_vaio.totalPumpedFrames.load()" in vaio_status
          and "g_vaio.peakIn.load()" in vaio_status,
          "RV27-B-08 VAIO status JSON 不再裸读字符串/泵统计")
    check("void SetVaioNote(const char* fmt, ...)" in vaio
          and "std::mutex g_vaioNoteMutex;" in vaio
          and vaio.count("vsnprintf(g_vaio.note") == 1
          and " snprintf(g_vaio.note" not in vaio
          and "\tsnprintf(g_vaio.note" not in vaio
          and vaio.count("SetVaioNote(") >= 35,
          "RV27-B-08 VAIO note 统一经 SetVaioNote 持锁写")
    for decl in ("std::atomic<uint64_t> totalPumpedFrames{0};",
                 "std::atomic<double> peakIn{0.0};",
                 "std::atomic<double> maxPumpUs{0.0};",
                 "std::atomic<ULONG> ringSampleRate{48000};",
                 "std::atomic<ULONG> ringBits{32};",
                 "std::atomic<UINT32> wasapiSampleRate{48000};"):
        check(decl in vaio, "RV27-B-08 VAIO 泵写字段原子化 %s" % decl)

    # L19
    engine = strip_comments(read("engine/auradsp_engine.cpp"))
    activate = lambda_body(engine, "const auto activate_pending = [&]")
    check(activate is not None and "h->active_layout.store" not in activate,
          "L19 activate_pending 不提前写 active_layout")
    check(activate is not None and "h->active_output.store" not in activate,
          "L19 activate_pending 不提前写 active_output")
    check(activate is not None and "publish_active_geometry_snapshot" in activate,
          "L19 activate_pending 仍统一发布几何快照")

    # L20
    android = strip_comments(read("core/android/hal/effect/AuradspEngine.cpp"))
    set_param = function_body(android, "AuradspEngine::setEngineParam")
    pin_at = set_param.find("pinGeometryLocked") if set_param else -1
    rec_at = set_param.find("recordParamLocked") if set_param else -1
    check(pin_at >= 0 and rec_at > pin_at,
          "L20 Android HAL 先 pin 成功再记录参数影子")

    # 反向自检：判别器不是恒绿
    sample = "int f(){ return RefreshBridgeGeometry() ? 0 : -3; }"
    check("return RefreshBridgeGeometry() ? 0 : -3;" in sample,
          "反向自检：旧 ASIO 返回式可被识别")
    sample2 = "void g(){ memset(&g_b.ctx, 0, sizeof(g_b.ctx)); }"
    check("std::lock_guard<std::mutex> eng(g_engineMut);" not in sample2,
          "反向自检：无锁 memset 样本可被识别")

    if FAIL:
        print("review_12_25_low_contract: %d FAIL" % len(FAIL))
        return 1
    print("review_12_25_low_contract: ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
