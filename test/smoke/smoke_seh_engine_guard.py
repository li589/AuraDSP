# -*- coding: utf-8 -*-
"""smoke_seh_engine_guard.py — WIN-04 原生引擎调用 SEH 守卫验收。

驱动 seh_engine_guard_test.exe：注入访问违例，验证 aura_seh 包装返回 -1
而不是杀掉进程；正常/失败路径返回 1/0。另钉源码契约：ASIO 驱动泵、
ASIO/VAIO/VM 桥 sink 与控制面均经 aura_seh 守卫并带 engineFault 闩锁。
"""
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EXE = os.path.join(ROOT, "core", "desktop", "windows-drivers", "out", "Release",
                   "seh_engine_guard_test.exe")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


check("seh_engine_guard_test.exe exists", os.path.exists(EXE), EXE)
if os.path.exists(EXE):
    r = subprocess.run([EXE], capture_output=True, text=True, errors="replace",
                       encoding="utf-8", timeout=60)
    check("seh_engine_guard_test exit 0", r.returncode == 0, r.stdout + r.stderr)
    check("seh_engine_guard_test reports PASS",
          "seh_engine_guard_test: PASS" in r.stdout, r.stdout)

driver = read("core/desktop/windows-drivers/04_asio_driver/AuraAsioDriver.cpp")
asio_bridge = read("core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp")
vaio_bridge = read("core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp")
vm_pump = read("core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h")
vm_bridge = read("core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp")

check("ASIO driver guards process/viz/control with SEH",
      "ProcessGeometryGuarded" in driver and "VizReadGuarded" in driver and
      "ApplyParamsStringGuarded" in driver and "m_engineFault" in driver)
check("ASIO bridge guards sink and control with SEH",
      "aura_seh::ProcessGeometry" in asio_bridge and
      "aura_seh::SetParam" in asio_bridge and "engineFault" in asio_bridge)
check("VAIO bridge guards sink and control with SEH",
      "aura_seh::ProcessGeometry" in vaio_bridge and
      "aura_seh::SetParam" in vaio_bridge and "engineFault" in vaio_bridge)
check("VM pump guards process/getActiveGeometry with SEH",
      "aura_seh::ProcessGeometry" in vm_pump and
      "aura_seh::GetActiveGeometry" in vm_pump and "engineFault" in vm_pump)
check("VM bridge guards control with SEH",
      "aura_seh::SetParam" in vm_bridge and "VmSetParam" in vm_bridge and
      "engineFault" in vm_bridge)

print("RESULT: " + ("PASS" if not FAIL else f"FAIL ({len(FAIL)})"))
sys.exit(0 if not FAIL else 1)
