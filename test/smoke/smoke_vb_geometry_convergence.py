#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_vb_geometry_convergence.py — VB 桥几何代际必收敛契约。

为何是源码契约而非运行时判别：卡死是控制面竞态（Dart FFI 线程的
几何事务 × worker 线程的组生命周期重建），复现需要 Voicemeeter
在线 + 精确时序，CI/开发机均无此环境（宾机 2026-12-01 实证：
VB 模式设置页有电平、全软件无可视化且无声；切几次 APO 再切回
VB 自愈——桥重启使代际重对齐）。收敛靠结构保证，本 smoke 钉住：

背景（宾机复测缺陷①，2026-12-01 定罪）：泵的几何门是 fail-closed
——任一组 active != 桥存 requested 即整块静音、零输入推进激活。
推进只认存量 requested：若某组的 stored requested 成为活句柄永远
到不了的值（既非其 active、亦非其 pending），process_geometry
恒回 E_STATE，该组永不收敛、全桥永久静音，只有模式循环（全桥
重建）能救。分歧来源是控制面交错（几何事务 × 组生命周期重建的
发布顺序），且发布点无法加句柄复验（建组协议先请求后发布句柄），
故收敛必须靠「防分歧（回滚完整性）+ 分歧自愈（看门狗）」两层。

契约：
  1. 建组协议「先请求几何、后发布句柄」不得被破坏：CreateGroup-
     EngineLocked 必须先 MirrorReplayOne（内含 RequestGroupGeometry）
     后 InterlockedExchangePointer 发布句柄；VmRequestGroupGeometry
     不得加句柄复验（vm_parallel_test ReplaceGroup 已钉住该顺序，
     复验曾实测把 geometry 场景打红——2026-12-01 修复轮教训）。
  2. VmApplyWorkGeometry 回滚时，旧声道数非法（0=从未请求过）必须
     回落到创建默认 2 再发回滚请求，不得静默跳过留下新几何；
  3. 桥内有几何看门狗：由 GroupLoadWorker 周期驱动；仅在泵报告
     未就绪且分歧持续超过阈值后，才以当前工作几何重发一笔
     ApplyWorkGeometry 事务自愈（引擎对相同 pending 的重请求返回
     当前代际，stored 由此被修正），正常瞬态收敛不被打扰。
运行时侧由宾机复测（VB 模式冷启 + 声道切换）兜底。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PUMP = os.path.join(ROOT, "core", "desktop", "windows-drivers",
                    "02_voicemeeter_client", "VmPumpCore.h")
VM = os.path.join(ROOT, "core", "desktop", "windows-drivers", "bridge",
                  "vm_bridge", "VmBridge.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def func_body(src, signature):
    i = src.find(signature)
    if i < 0:
        return ""
    j = src.find("{", i)
    if j < 0:
        return ""
    depth = 0
    for k in range(j, len(src)):
        c = src[k]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
    return ""


pump = open(PUMP, encoding="utf-8").read()
vm = open(VM, encoding="utf-8").read()

# 1. 建组协议顺序：先请求（含于 MirrorReplayOne）后发布句柄
body = func_body(vm, "static bool CreateGroupEngineLocked(int g, float sr)")
check("CreateGroupEngineLocked 先回放请求后发布句柄",
      0 <= body.find("MirrorReplayOne") <
      body.find("InterlockedExchangePointer"))
body = func_body(pump, "inline bool VmRequestGroupGeometry(PumpCtx* c, int g,")
check("VmRequestGroupGeometry 无句柄复验（协议不兼容）",
      "c->eng[g] != engine" not in body)

# 2. 回滚旧声道数回落
body = func_body(pump, "inline int VmApplyWorkGeometry(PumpCtx* c,")
check("VmApplyWorkGeometry 回滚旧声道数有合法回落",
      "rbCh" in body and "oldChannels[g]" in body)

# 3. 几何看门狗
check("看门狗阈值常量在位", "kGeometryWatchdogMs" in vm)
body = func_body(vm, "GeometryWatchdogTick() {")
check("GeometryWatchdogTick 定义在位", len(body) > 0)
check("看门狗以未就绪为门", "curGeometryReady" in body)
check("看门狗以 ApplyWorkGeometry 自愈", "ApplyWorkGeometry" in body)
check("看门狗比重对 active 与 stored", "getActiveGeometry" in body)
body = func_body(vm, "static void GroupLoadWorker()")
check("GroupLoadWorker 驱动看门狗", "GeometryWatchdogTick" in body)

# 4. M16：几何事务串行化、固定锁序与句柄原子读
check("g_geomMut 独立几何锁在位", "static std::mutex g_geomMut;" in vm)
body = func_body(vm, "int ApplyWorkGeometry(")
eng_lock = body.find("std::lock_guard<std::mutex> eng(g_engineMut)")
geom_lock = body.find("std::lock_guard<std::mutex> geom(g_geomMut)")
check("ApplyWorkGeometry 先锁引擎再锁几何",
      0 <= eng_lock < geom_lock)
check("ApplyWorkGeometry 调用 vmcore::VmApplyWorkGeometry",
      "vmcore::VmApplyWorkGeometry" in body)
body = func_body(vm, "int32_t RequestedWorkChannels()")
check("RequestedWorkChannels 原子读句柄",
      "InterlockedCompareExchangePointer" in body)
body = func_body(vm, "int32_t RequestedWorkMode()")
check("RequestedWorkMode 原子读句柄",
      "InterlockedCompareExchangePointer" in body)
body = func_body(vm, "static void GeometryWatchdogTick() {")
check("GeometryWatchdogTick 锁内快照后锁外应用",
      "applyCh" in body and "ApplyWorkGeometry(applyCh, applyMode)" in body)
body = func_body(vm, "void SyncWorkChFromMirror(")
check("SyncWorkChFromMirror 持镜像锁快照", "g_mirrorMutex" in body)
body = func_body(vm, "int vb_set_param(")
check("vb_set_param 几何刷新失败不判参数失败",
      "(void)ApplyWorkGeometry(reqCh, reqMode);" in body and
      "if (refreshGeometry && ApplyWorkGeometry" not in body)
body = func_body(pump, "inline int VmLiveEngineCount(")
check("VmLiveEngineCount 原子读句柄",
      "InterlockedCompareExchangePointer" in body)

print()
if FAIL:
    print("smoke_vb_geometry_convergence: %d FAIL" % len(FAIL))
    sys.exit(1)
print("smoke_vb_geometry_convergence: ALL PASS")
