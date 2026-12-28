#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_bridge_plugin_slot_lock_contract.py — 三桥插件槽导出与 stop 互斥契约。

H1（2026-12-25 复审）：桥插件 worker 的原生调用若与桥 stop 销毁引擎并发，
会踩已释放的引擎句柄/模块。修复口径：
  * ASIO/VAIO 所有 *_plugin_slot_* 导出统一持有 g_pluginControlMutex，
    且 running 检查与引擎/插件函数指针访问都在锁内（ASIO 经
    PluginSessionGuard 持锁并复检会话代际+running，RV27-B-02）；
  * VM 所有 vb_plugin_slot_* 导出统一持有 PluginOpGuard（独立
    g_pluginControlMutex + g_engineLifecycle 共享锁；B-10 起不再长时间占
    g_engineMut，避免阻塞 vb_set_param/几何看门狗；group_ready 仅读原子
    位图，不碰引擎，明确豁免），running 检查在锁内；
  * 三桥 stop 销毁路径用 try_lock 同一把锁，拿不到即 quarantine；
  * DestroyEngine/DestroyEngines 清空 g_pluginFns，避免卸载模块后残留
    悬空函数指针。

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


def function_body(text, name):
    """Extract a C++ function body by brace matching, skipping comments/strings."""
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


def slot_violations(body, mutex_decl, running_expr, engine_tokens):
    """Return violations for one plugin-slot export body."""
    out = []
    lock_pos = body.find(mutex_decl)
    if lock_pos < 0:
        out.append("missing-lock")
        return out
    if body.count(mutex_decl) != 1:
        out.append("duplicate-lock")
    run_pos = body.find(running_expr)
    if run_pos < 0:
        out.append("missing-running-check")
    elif run_pos < lock_pos:
        out.append("running-check-outside-lock")
    for tok in engine_tokens:
        pos = body.find(tok)
        if pos >= 0 and pos < lock_pos:
            out.append("engine-use-outside-lock:" + tok)
    return out


def slot_names(text, prefix):
    return re.findall(r"\b((?:" + prefix + r")_plugin_slot_\w+)\s*\([^)]*\)\s*\{",
                      text)


asio = read("core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp")
vaio = read("core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp")
vm = read("core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp")

asio_lock = "PluginSessionGuard guard;"
vaio_lock = "std::lock_guard<std::mutex> lock(g_pluginControlMutex);"
vm_lock = "PluginOpGuard op;"

asio_names = slot_names(asio, "asio")
vaio_names = slot_names(vaio, "vaio")
vm_names = [n for n in slot_names(vm, "vb")
            if n != "vb_plugin_slot_group_ready"]

check(len(asio_names) >= 15, "ASIO 插件槽导出数量完整 (%d)" % len(asio_names))
check(len(vaio_names) >= 15, "VAIO 插件槽导出数量完整 (%d)" % len(vaio_names))
check(len(vm_names) >= 19, "VM 插件槽导出数量完整 (%d)" % len(vm_names))

for name in asio_names:
    body = function_body(asio, name)
    bad = slot_violations(
        body or "", asio_lock,
        "guard.ok()",
        ("g_b.engine", "g_pluginFns", "auraplugin::Slot"))
    check(not bad, "ASIO %s 锁内检查/访问 (%s)" % (name, ",".join(bad) or "ok"))

for name in vaio_names:
    body = function_body(vaio, name)
    bad = slot_violations(
        body or "", vaio_lock,
        "InterlockedCompareExchange(&g_vaio.running, 0, 0)",
        ("g_vaio.pEngine", "g_pluginFns", "auraplugin::Slot"))
    check(not bad, "VAIO %s 锁内检查/访问 (%s)" % (name, ",".join(bad) or "ok"))

for name in vm_names:
    body = function_body(vm, name)
    bad = slot_violations(
        body or "", vm_lock,
        "InterlockedCompareExchange(&g_b.running, 0, 0)",
        ("PluginEngine", "g_pluginFns", "auraplugin::Slot", "g_b.ctx.eng"))
    check(not bad, "VM %s 锁内检查/访问 (%s)" % (name, ",".join(bad) or "ok"))

# PluginSessionGuard 本体必须真持 g_pluginControlMutex 且 ok() 复检
# running+代际，否则上面的 token 判别会被空守卫骗过。
check("lock(g_pluginControlMutex)" in asio
      and "g_pluginSessionGen" in asio
      and "InterlockedCompareExchange(&g_b.running, 0, 0) != 0" in asio,
      "ASIO PluginSessionGuard 持锁且复检 running/代际")

# group_ready 明确豁免：只读原子位图，不碰引擎；不得偷偷引入引擎访问。
group_ready = function_body(vm, "vb_plugin_slot_group_ready") or ""
check("PluginEngine" not in group_ready and "g_b.ctx.eng" not in group_ready
      and "g_pluginFns" not in group_ready,
      "VM vb_plugin_slot_group_ready 仅读原子状态（豁免锁）")

# stop 路径必须 try_lock 同一把锁，拿不到即 quarantine。
asio_stop = function_body(asio, "asio_stop") or ""
vaio_stop = function_body(vaio, "vaio_stop") or ""
vm_destroy = function_body(vm, "DestroyEngines") or ""
check("std::unique_lock<std::mutex> pluginLock(g_pluginControlMutex," in asio_stop
      and "std::try_to_lock" in asio_stop,
      "ASIO stop try_lock g_pluginControlMutex")
check("std::unique_lock<std::mutex> pluginLock(g_pluginControlMutex," in vaio_stop
      and "std::try_to_lock" in vaio_stop,
      "VAIO stop try_lock g_pluginControlMutex")
check("std::unique_lock<std::mutex> eng(g_engineMut, std::try_to_lock)" in vm_destroy,
      "VM DestroyEngines try_lock g_engineMut")
check("std::unique_lock<std::shared_mutex> life(g_engineLifecycle," in vm_destroy
      and "std::try_to_lock" in vm_destroy,
      "VM DestroyEngines try_lock g_engineLifecycle")
check("lock_guard<std::mutex> plugin" in vm
      and "shared_lock<std::shared_mutex> life" in vm
      and "g_pluginControlMutex" in vm and "g_engineLifecycle" in vm,
      "VM PluginOpGuard 持插件控制锁 + 生命周期共享锁")
for name in ("vb_plugin_slot_load", "vb_plugin_slot_unload"):
    body = function_body(vm, name) or ""
    check("g_engineMut" not in body,
          "VM %s 不再长时间持 g_engineMut（B-10）" % name)
load_group = function_body(vm, "LoadGroupForSlot") or ""
check("PluginOpGuard op;" in load_group
      and "std::lock_guard<std::mutex> eng(g_engineMut)" not in load_group,
      "VM LoadGroupForSlot 走 PluginOpGuard 不占 g_engineMut（B-10）")

# 销毁引擎后清空插件函数指针，避免模块卸载后残留悬空指针。
asio_destroy = function_body(asio, "DestroyEngine") or ""
vaio_destroy = function_body(vaio, "DestroyEngine") or ""
check("g_pluginFns.Resolve(nullptr);" in asio_destroy,
      "ASIO DestroyEngine 清空 g_pluginFns")
check("g_pluginFns.Resolve(nullptr);" in vaio_destroy,
      "VAIO DestroyEngine 清空 g_pluginFns")
check("g_pluginFns.Resolve(nullptr);" in vm_destroy,
      "VM DestroyEngines 清空 g_pluginFns")

# ---- 反向自检：判别器必须能抓住缺锁/锁后访问/重复锁 ----
good = "void f() {\n  PluginSessionGuard guard;\n" \
       "  if (!guard.ok()) return 0;\n" \
       "  return g_b.engine ? 1 : 0;\n}\n"
bad_missing = "void f() {\n  if (!guard.ok()) return 0;\n" \
              "  return g_b.engine ? 1 : 0;\n}\n"
bad_order = "void f() {\n  if (!guard.ok()) return 0;\n" \
            "  PluginSessionGuard guard;\n" \
            "  return g_b.engine ? 1 : 0;\n}\n"
bad_use = "void f() {\n  int x = g_b.engine ? 1 : 0;\n" \
          "  PluginSessionGuard guard;\n" \
          "  if (!guard.ok()) return 0;\n" \
          "  return x;\n}\n"
check(not slot_violations(good, asio_lock, "guard.ok()", ("g_b.engine",)),
      "反向自检：合规样本不报违规")
check("missing-lock" in slot_violations(bad_missing, asio_lock, "guard.ok()",
                                        ("g_b.engine",)),
      "反向自检：缺锁样本判违规")
check("running-check-outside-lock" in slot_violations(bad_order, asio_lock,
                                                      "guard.ok()",
                                                      ("g_b.engine",)),
      "反向自检：running 检查在锁外判违规")
check("engine-use-outside-lock:g_b.engine" in slot_violations(bad_use, asio_lock,
                                                              "guard.ok()",
                                                              ("g_b.engine",)),
      "反向自检：引擎访问在锁外判违规")
print()
if FAIL:
    print("bridge plugin slot lock contract FAILURES:", FAIL)
    sys.exit(1)
print("bridge plugin slot lock contract: all checks passed")
