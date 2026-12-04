#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_vb_replace_backfill.py — VB 桥插件替换的逐组身份契约。

为何是源码契约而非运行时判别：缺陷的运行时复现需要 Voicemeeter
在线 + 两个真实插件（其一为重型 VST3）+ 多总线组拓扑，CI 与开发机
均无此环境（宾机 2026-12-01 实证）。分歧的消除靠结构保证，本
smoke 钉住该结构：

背景（宾机复测缺陷③，2026-12-01 定罪）：VB 桥每组一个引擎实例，
槽位加载 = 代表路同步 + 其余路后台补挂。旧账本 g_grpLoaded 位图
只记「槽里有插件」、不记是哪个——替换加载时其余路因位已置被
EnqueueGroupLoads 跳过，旧插件在那些路上永久留守并继续处理，
而槽位状态只读代表路 → 显示新插件、实载旧插件、零提示。完全
卸载再挂则正常（卸载清位，补挂按缺槽重排）。

契约：
  1. 桥内有逐 (组,槽) 的装载身份账（path/id）与其记/清/比对助手；
  2. 三处「已装跳过」判定（EnqueueGroupLoads、BackfillGroupsForMask、
     GroupLoadWorker 的两条 job 路径）都必须经身份比对，不得再以
     位图单独跳过；
  3. 三处装载落位（LoadGroupForSlot、vb_plugin_slot_load 同步路、
     ReplayPluginsForEnabledGroups 回放）成功后必须记身份；
  4. LoadGroupForSlot 失败必须清身份（引擎同步加载先毁旧再装新，
     失败后槽为空，身份留旧会让后续补挂误判已集齐）；
  5. 卸载（vb_plugin_slot_unload）与组引擎销毁（DestroyGroupEngineLocked）
     必须清身份。
运行时侧由宾机复测（VB 模式 LSP CLAP → Ozone 12 替换）兜底。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
VM = os.path.join(ROOT, "core", "desktop", "windows-drivers", "bridge",
                  "vm_bridge", "VmBridge.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def func_body(src, signature):
    """按签名定位函数并以大括号配平提取函数体；找不到返回空串。"""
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


src = open(VM, encoding="utf-8").read()

# 1. 身份账与助手在位
for token in ("g_grpIdentPath", "g_grpIdentId",
              "NoteGroupPlugin", "ClearGroupPlugin", "GroupPluginMatches"):
    check("身份账要素 %s 在位" % token, token in src)

# 2. 三处跳过判定必须经身份比对
body = func_body(src, "static bool EnqueueGroupLoads(int g)")
check("EnqueueGroupLoads 经身份比对跳过",
      "GroupPluginMatches" in body)
body = func_body(src, "static void BackfillGroupsForMask(int added)")
check("BackfillGroupsForMask 经身份比对跳过",
      "GroupPluginMatches" in body)
body = func_body(src, "static void GroupLoadWorker()")
check("GroupLoadWorker 两条 job 路径经身份比对",
      body.count("GroupPluginMatches") >= 2,
      "count=%d" % body.count("GroupPluginMatches"))

# 3. 装载落位记身份
body = func_body(src, "static bool LoadGroupForSlot(int g, int slot,")
check("LoadGroupForSlot 成功记身份", "NoteGroupPlugin" in body)
check("LoadGroupForSlot 失败清身份", "ClearGroupPlugin" in body)
body = func_body(src, "int vb_plugin_slot_load(int slot,")
check("vb_plugin_slot_load 同步路记身份", "NoteGroupPlugin" in body)
body = func_body(src, "void ReplayPluginsForEnabledGroups()")
check("ReplayPluginsForEnabledGroups 回放记身份",
      "NoteGroupPlugin" in body)

# 4. 卸载/销毁清身份
body = func_body(src, "int vb_plugin_slot_unload(int slot)")
check("vb_plugin_slot_unload 清身份", "ClearGroupPlugin" in body)
body = func_body(src, "static void DestroyGroupEngineLocked(int g)")
check("DestroyGroupEngineLocked 清身份", "ClearGroupPlugin" in body)

print()
if FAIL:
    print("smoke_vb_replace_backfill: %d FAIL" % len(FAIL))
    sys.exit(1)
print("smoke_vb_replace_backfill: ALL PASS")
