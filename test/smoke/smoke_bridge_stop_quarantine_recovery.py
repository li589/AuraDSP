#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_bridge_stop_quarantine_recovery.py — H4/RV27-B-02 三桥 stop quarantine 恢复契约。

H4（2026-12-25 复审）：VAIO/VM stop 在插件控制锁忙时 try_lock 失败会进入
quarantine；旧实现把瞬态锁忙升级成永久 quarantine，Dart stop 清 active 后
没有重试路径，start 永远失败。修复口径：
  * VAIO：start 遇 quarantine 先重试 stop 回收并清 flag；stop 无资源时也清
    flag；Dart stop 失败保留可重试 stop，start 前先 stop。
  * VM：DestroyEngines try_lock 失败只置瞬态 g_engineBusy（不置永久
    g_quarantined）；stop 可重试并返回 -2；start 先重试 stop 清理；LeaveCtl
    清空已卸载模块的函数指针；bg worker 僵尸仍升级永久 quarantine。
  * Dart：stop 失败保留 pending stop，泵循环 2s 重试；start 前先 stop；
    VM 仅对瞬态 -2/busy 重试，永久 quarantine 不空转。
  * ASIO（RV27-B-02）：插件锁忙 stop 置 pluginCleanupPending（瞬态，
    不升级 abandon quarantine）；start 先重试 stop、整个 start 持
    插件锁 try_lock 隔离镜像/函数表；插件入口会话代际复检拒绝
    上一会话排队操作。RT 排空 quarantine 仍走 abandon 重建。

纯源码扫描，两平台可跑。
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


def function_body(text, name):
    m = re.search(r"\b" + re.escape(name) + r"\s*\([^)]*\)\s*(?:async\s*)?\{", text)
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


asio = read("core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp")
vaio = read("core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp")
vm = read("core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp")
iso = read("app/auradsp_app/lib/engine/audio_isolate.dart")

vaio_start = function_body(vaio, "vaio_start") or ""
vaio_stop = function_body(vaio, "vaio_stop") or ""
vm_start = function_body(vm, "vb_start") or ""
vm_stop = function_body(vm, "vb_stop") or ""
vm_destroy = function_body(vm, "DestroyEngines") or ""
vm_leave = function_body(vm, "LeaveCtl") or ""
stop_vb = function_body(iso, "stopVbBridge") or ""
stop_vaio = function_body(iso, "stopVaioBridge") or ""
start_vb = function_body(iso, "startVbBridge") or ""
start_vaio = function_body(iso, "startVaioBridge") or ""

# ---- VAIO 原生 ----
check("vaio_start 遇 quarantine 先重试 stop" in vaio_start
      or ("vaio_stop();" in vaio_start and "g_vaioPluginQuarantine" in vaio_start),
      "VAIO start 遇 quarantine 先重试 stop")
check("g_vaioPluginQuarantine.store(false" in vaio_stop,
      "VAIO stop 无资源/成功路径清 quarantine")
check("std::try_to_lock" in vaio_stop and "return -7;" in vaio_stop,
      "VAIO stop try_lock 失败仍返回 -7 供重试")

# ---- VM 原生 ----
check("g_engineBusy.store(true" in vm_destroy
      and "engine-busy-retry" in vm_destroy,
      "VM DestroyEngines try_lock 失败置瞬态 g_engineBusy")
busy_at = vm_destroy.find("engine-busy-retry")
check(busy_at >= 0
      and "g_quarantined.store(true" not in vm_destroy[busy_at:busy_at + 260],
      "VM try_lock 失败不升级永久 quarantine")
check("g_bgZombie.load" in vm_destroy and "return false;" in vm_destroy,
      "VM bg worker 僵尸仍升级永久 quarantine 并中止销毁")
check("g_b.start = nullptr;" in vm_leave and "g_b.stop = nullptr;" in vm_leave
      and "g_b.unreg = nullptr;" in vm_leave and "g_b.logout = nullptr;" in vm_leave,
      "VM LeaveCtl 清空已卸载模块函数指针")
check("g_engineBusy.load" in vm_stop and "return -2;" in vm_stop
      and "stop-retry: engine busy" in vm_stop,
      "VM stop 瞬态锁忙返回 -2 可重试")
check("g_quarantined.store(false" in vm_stop and "g_engineBusy.store(false" in vm_stop,
      "VM stop 成功清瞬态/永久标志")
check("vb_stop();" in vm_start and "bridge-busy-retry" in vm_start,
      "VM start 先重试 stop 清理 pending 引擎")
check("return -5;" in vm_start and "engine-busy-retry" in vm_start,
      "VM start 清理失败中止启动（不 memset 旧 ctx）")

# ---- ASIO 原生（RV27-B-02）----
asio_start = function_body(asio, "asio_start_ex") or ""
asio_stop = function_body(asio, "asio_stop") or ""
check("pluginCleanupPending" in asio_stop
      and "g_b.quarantined = true;" not in asio_stop.split(
          "plugin control busy")[0].rsplit("try_to_lock", 1)[-1],
      "ASIO stop 插件锁忙置 pluginCleanupPending 不升级 abandon")
check("asio_stop();" in asio_start and "pluginCleanupPending" in asio_start
      and "engine-busy-retry" in asio_start,
      "ASIO start 先重试 stop 清理 pending 会话")
check("std::try_to_lock" in asio_start
      and asio_start.index("try_to_lock") < asio_start.index("host.abandon()"),
      "ASIO start abandon 前先 try_lock 插件锁隔离镜像/函数表")
check("g_pluginSessionGen" in asio and "PluginSessionGuard" in asio
      and asio.count("PluginSessionGuard guard") >= 15,
      "ASIO 插件入口会话代际复检（15 入口）")
check("std::recursive_mutex g_asioHostMutex" in asio,
      "ASIO host 生命周期锁 recursive（start 内重试 stop 不自死锁）")

# ---- Dart ----
check("bool vaioStopRetryPending = false;" in iso
      and "bool vbStopRetryPending = false;" in iso,
      "Dart stop 重试状态字段在位")
check("vaioStopRetryPending = true;" in stop_vaio
      and "vaioStopRetryPending = false;" in stop_vaio,
      "Dart stopVaioBridge 失败保留/成功清重试")
check("vbStopRetryPending = true;" in stop_vb
      and "stopRc == -2" in stop_vb,
      "Dart stopVbBridge 仅瞬态 -2 保留重试")
check("final preStopRc = vaio?.stop() ?? 0;" in start_vaio
      and "if (preStopRc != 0)" in start_vaio,
      "Dart startVaioBridge 启动前先 stop 清 quarantine")
check("final preStopRc = vb?.stop() ?? 0;" in start_vb
      and "if (preStopRc != 0)" in start_vb,
      "Dart startVbBridge 启动前先 stop 清 pending/quarantine")
check("vaiomode: deferred stop retry succeeded" in iso
      and "vbmode: deferred stop retry succeeded" in iso,
      "Dart 泵循环重试 pending stop")
check("vaioStopRetryPending && stopRetryNow >= vaioStopRetryAt" in iso
      and "vbStopRetryPending && stopRetryNow >= vbStopRetryAt" in iso,
      "Dart pending stop 重试有 2s 节流")

# ---- 反向自检：函数体提取器必须能抓住缺失/错误分支 ----
synthetic = "void f() {\n  if (x) { return -2; }\n}\n"
check(function_body(synthetic, "f") is not None
      and "return -2;" in function_body(synthetic, "f"),
      "反向自检：函数体提取器可用")
synthetic_bad = "void f() {\n  g_quarantined.store(true);\n}\n"
check("g_quarantined.store(true" in function_body(synthetic_bad, "f"),
      "反向自检：永久 quarantine 样本可被识别")

print()
if FAIL:
    print("bridge stop quarantine recovery FAILURES:", FAIL)
    sys.exit(1)
print("bridge stop quarantine recovery: all checks passed")
