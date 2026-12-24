#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_apo_loadengine_clear.py — APO 引擎卸载后函数指针全清（APO-4 契约）。

背景：ApoEngineHost::LoadEngine 的 ABI/符号不符分支只清了 7 个函数
指针就 FreeLibrary，fnRequestGeometry_ / fnGetActiveGeometry_ /
fnLastError_ 与全部 9 个插件指针残留指向已卸载 DLL；TryStart 的
create 失败尾部与 ReleaseResources 同样只清不清/只清一个。现被
engine_/active_ 状态守卫挡住无活路径，属潜伏 UAF 陷阱——audiodg
进程里任何后续守卫疏漏都会变成宿主崩溃。

双段夹具 DLL（好→坏重载）成本高且本机无 stub 引擎接缝，故以源码
契约钉清零清单（登记时已定此口径）：
  1. 存在统一清理入口 ClearEngineFnPointers（头声明 + 源定义）；
  2. 其函数体把 20 个 fn 成员逐个置空并关 pluginsOk_（清单全量）；
  3. 调用点齐全：LoadEngine ABI 失败分支 1 + TryStart create 失败
     尾部 3 + ReleaseResources 1，共 5 处；
  4. ABI 失败分支的旧手工部分清零序列已消失（不得与统一入口并存
     出第二个事实源）；
  5. ENG-03 阶段2：fnStreamBoundary_ 为可选符号（照 fnGetParam_
     范式）——LoadEngine 解析 auradsp_stream_boundary 但不入必备门，
     TryStartInner 已活跃同率同声道短路 return true 前守卫调用
     （fnStreamBoundary_ && engine_ && !fault_），全文件仅此一处调用。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
HDR = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "03_system_apo",
    "ApoEngineHost.h")
CPP = os.path.join(
    ROOT, "core", "desktop", "windows-drivers", "03_system_apo",
    "ApoEngineHost.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


hdr = open(HDR, encoding="utf-8").read()
cpp = open(CPP, encoding="utf-8").read()

FN_MEMBERS = [
    "fnCreate_", "fnDestroy_", "fnProcessGeometry_", "fnRequestGeometry_",
    "fnGetActiveGeometry_", "fnSetParam_", "fnGetParam_",
    "fnStreamBoundary_", "fnLastError_",
    "fnLatency_", "fnVizRead_", "fnSlotLoad_", "fnSlotUnload_",
    "fnSlotBypass_", "fnSlotStage_", "fnSlotChannels_", "fnSlotLoadPreset_",
    "fnSlotStatus_", "fnSetPdc_", "fnChainEnabled_",
]

check("头文件声明 ClearEngineFnPointers",
      "void ClearEngineFnPointers();" in hdr)

m = re.search(r"void ApoEngineHost::ClearEngineFnPointers\(\) \{(.*?)\n\}",
              cpp, re.S)
check("源文件定义 ClearEngineFnPointers", m is not None)
body = m.group(1) if m else ""
missing = [f for f in FN_MEMBERS if ("%s = nullptr;" % f) not in body]
check("清理体逐个置空 20 个 fn 成员", not missing,
      "缺失: %s" % ", ".join(missing))
check("清理体关闭 pluginsOk_", "pluginsOk_ = false;" in body)

calls = cpp.count("ClearEngineFnPointers();")
check("调用点齐全（ABI 失败 1 + create 失败 3 + ReleaseResources 1 = 5）",
      calls == 5, "实得 %d" % calls)

old_partial = ("        fnCreate_ = nullptr;\n"
               "        fnDestroy_ = nullptr;\n"
               "        fnProcessGeometry_ = nullptr;\n"
               "        fnSetParam_ = nullptr;")
check("ABI 分支旧手工部分清零序列已移除", old_partial not in cpp)

# WIN-08: 控制面/worker/Latency/Destroy 引擎调用全进 SEH，fault 后停调用。
check("WIN-08 TryStart SEH guard", "return TryStartInner(rate, streamChannels, ep);" in cpp)
check("WIN-08 worker tick SEH + fault gate",
      "WorkerTickGuarded(snap.data())" in cpp and
      "if (fault_.load(std::memory_order_relaxed)) continue;" in cpp)
check("WIN-08 destroy guarded + DLL leak on fault",
      "DestroyEngineGuarded()" in cpp and "if (destroyOk) FreeLibrary" in cpp)
check("WIN-08 SEH sites >= 5", cpp.count("__except") >= 5,
      "count=%d" % cpp.count("__except"))

# ENG-03 阶段2：APO host 流边界接线（可选符号范式，同 fnGetParam_）。
check("ENG-03 头文件 FnStreamBoundary 类型 + 成员",
      "using FnStreamBoundary = auradsp_status (*)(auradsp_handle);" in hdr and
      "FnStreamBoundary fnStreamBoundary_ = nullptr;" in hdr)
check("ENG-03 LoadEngine 可选解析 auradsp_stream_boundary",
      re.search(r"fnStreamBoundary_ = \(FnStreamBoundary\)GetProcAddress\(\s*"
                r"h, \"auradsp_stream_boundary\"\);", cpp) is not None)
gate = re.search(r"if \(fnAbi && fnAbi\(\) == 2 &&(.*?)fnVizRead_\) \{",
                 cpp, re.S)
check("ENG-03 解析不入必备门（旧引擎缺符号不拒载）",
      gate is not None and "fnStreamBoundary_" not in gate.group(1) and
      "fnGetParam_" not in gate.group(1))
check("ENG-03 同几何短路 return true 前守卫调用",
      re.search(r"if \(fnStreamBoundary_ && engine_ &&\s*"
                r"!fault_\.load\(std::memory_order_relaxed\)\) \{\s*"
                r"\(void\)fnStreamBoundary_\(engine_\);\s*\}\s*return true;",
                cpp) is not None)
check("ENG-03 fnStreamBoundary_ 调用点仅一处",
      cpp.count("fnStreamBoundary_(engine_)") == 1,
      "实得 %d" % cpp.count("fnStreamBoundary_(engine_)"))

print("smoke_apo_loadengine_clear: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
