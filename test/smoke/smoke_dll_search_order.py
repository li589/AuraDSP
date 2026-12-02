#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""smoke_dll_search_order.py — 产品自有 DLL 统一搜索口径的源码契约。

为何是源码契约而非运行时判别：候选口径的运行时判别需要「驱动住
driver\ 子目录、引擎在 App 根目录、Program Files 无安装」的便携
布局真机各装载器逐一复现（开发机 2026-12-02 实证过 ASIO 一例），
CI 无此布局。口径靠结构统一保证，本 smoke 钉住该结构；运行时侧
由开发机复测（撤掉 driver\ 引擎副本后重启 REAPER）兜底。

背景（2026-12-02 定罪，user 裁定统一口径）：ASIO 驱动旧候选只有
「驱动同目录 + 写死 C:\Program Files\AuraDSP（及 \bin）」；便携解压
版把驱动注册在 staging 的 driver\ 子目录、引擎在根目录，两处皆空
→ 驱动 fail-closed 直通（声道模式无效、电平恒 FL/FR、频谱全灭）。
VM 桥的候选还留着开发树相对路径与同样的写死字面量。

user 裁定口径（2026-12-02）：布局上 driver\ 只放驱动、桥与引擎放
App 同目录；找 DLL/SO 一律以 App 目录为锚（组件住 driver\ 时锚点
取父级），依次 ① 系统默认安装路径（%ProgramFiles% 推导、不写死
字面量）→ ② App 同目录 → ③ App 同目录下的 driver\。

契约：
  1. 共享实现 common/DllSearch.h 存在，候选顺序为系统安装路径在
     锚点之前、driver\ 子目录在锚点之后，且含 driver 叶名锚点上提
     与 ProgramFiles 环境推导；
  2. DllSearch.h 内无任何盘符字面量（C:\ 一类硬植入路径）；
  3. ASIO 驱动引擎加载器改走 auradll::LibraryCandidates，且不再
     含写死 Program Files 路径字面量与 \bin 候选；
  4. vmcore::TryLoadEngine（VmPumpCore.h）与 VmAudioCallback.cpp 的
     同名副本都改走 auradll::LibraryCandidates，且不再含开发树相对
     候选（..\..\..\windows\out）与写死 Program Files 路径字面量。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DRV = os.path.join(ROOT, "core", "desktop", "windows-drivers")
DLLSEARCH = os.path.join(DRV, "common", "DllSearch.h")
ASIO_LOADER = os.path.join(DRV, "04_asio_driver", "AuraAsioEngineLoader.h")
PUMP_CORE = os.path.join(DRV, "02_voicemeeter_client", "VmPumpCore.h")
AUDIO_CB = os.path.join(DRV, "02_voicemeeter_client", "VmAudioCallback.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read()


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
        if src[k] == "{":
            depth += 1
        elif src[k] == "}":
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
    return ""


def main():
    check("DllSearch.h 存在", os.path.isfile(DLLSEARCH))
    if not os.path.isfile(DLLSEARCH):
        print(f"\n{len(FAIL)} FAIL")
        return 1
    ds = read(DLLSEARCH)

    # 契约 1：顺序与机制。
    i_sys = ds.find("SystemInstallDir()")
    i_anchor = ds.find("anchor")
    i_order = ds.find("bases[3]")
    check("候选表由 SystemInstallDir + anchor + driver 三段构成",
          i_order >= 0 and "SystemInstallDir()" in ds[i_order:i_order + 200]
          and "anchor + L\"\\\\driver\"" in ds)
    check("系统安装路径由 ProgramFiles 环境变量推导",
          "GetEnvironmentVariableW" in ds and "L\"ProgramFiles\"" in ds)
    check("锚点含 driver 叶名上提父级（LeafIsDriver + ParentDir）",
          "LeafIsDriver" in ds and "ParentDir" in ds
          and "AnchorAppDir" in ds)

    # 契约 2：共享头无盘符字面量。
    check("DllSearch.h 无盘符字面量", "C:\\\\" not in ds and "C:/" not in ds)

    # 契约 3：ASIO 加载器。
    asio = read(ASIO_LOADER)
    check("ASIO 加载器 include DllSearch.h", "common/DllSearch.h" in asio)
    check("ASIO 加载器走 auradll::LibraryCandidates",
          "auradll::LibraryCandidates" in asio)
    check("ASIO 加载器无写死 Program Files 路径字面量",
          "L\"C:" not in asio)
    check("ASIO 加载器无 \\bin 候选", "\\\\bin\\\\auradsp_engine.dll" not in asio)

    # 契约 4：两份 TryLoadEngine（只查函数体——VmAudioCallback.cpp 里
    # Voicemeeter Remote 的第三方安装路径字面量不在本口径内）。
    for label, path in (("VmPumpCore.h", PUMP_CORE), ("VmAudioCallback.cpp", AUDIO_CB)):
        body = func_body(read(path), "TryLoadEngine(const std::string& hint")
        check(f"{label} TryLoadEngine 函数体可定位", bool(body))
        check(f"{label} 走 auradll::LibraryCandidates",
              "auradll::LibraryCandidates" in body)
        check(f"{label} 无开发树相对候选",
              "..\\\\..\\\\..\\\\windows" not in body)
        check(f"{label} 无写死 Program Files 路径字面量",
              "L\"C:" not in body)

    print()
    if FAIL:
        print(f"{len(FAIL)} FAIL")
        return 1
    print("ALL PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
