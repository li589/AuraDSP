#!/usr/bin/env python3
# smoke_audit_rulings_contract.py — 2026-11-22 全量审查裁定契约门
#
# 断言 user 对审查 N1/N4/N5 的裁定在源码层持续成立（防回归）：
#   N1 APO 共享块 SDDL 不含 Everyone(WD)、含交互用户(IU)——C 宏、
#      心跳字面量、Dart 发布者三处同口径；
#   N1 插件路径中转围栏：ApoEngineHost 加载插件前过
#      IsUnderTransitRoot，发布侧经 ApoTransit.transitPluginPathFor；
#   N4 ASIO 驱动引擎加载无环境变量覆盖、无裸名回落；
#   N5 私有 future() 选择子按裁定拆分：控制类已删、只读诊断类保留。
# 纯源码契约（不构建），与 smoke_asio_* 同风格。
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
failures = []


def check(cond, msg):
    if not cond:
        failures.append(msg)


def read(rel):
    return (ROOT / rel).read_text(encoding="utf-8", errors="replace")


# --- N1: SDDL 三处同口径（WD 出、IU 入） ---
apo_shared = read("core/desktop/windows-drivers/03_system_apo/ApoShared.h")
check("GA;;;WD" not in apo_shared, "ApoShared.h SDDL still grants Everyone")
check("GA;;;IU" in apo_shared, "ApoShared.h SDDL missing Interactive User")
aura_apo = read("core/desktop/windows-drivers/03_system_apo/AuraApo.cpp")
check("GA;;;WD" not in aura_apo, "AuraApo.cpp heartbeat SDDL still grants Everyone")
# WIN-07：心跳 SDDL 已从 AuraApo.cpp 的字面量上移到 ApoShared.h 宏
# （AURA_APO_HEARTBEAT_SDDL），此处校验它引用该宏而非旧字面量；
# IU/OW 的具体 GA 断言由上方 ApoShared.h 检查覆盖。
check("AURA_APO_HEARTBEAT_SDDL" in aura_apo,
      "AuraApo.cpp heartbeat does not use AURA_APO_HEARTBEAT_SDDL")
dart_apo = read("app/auradsp_app/lib/engine/audio_isolate_apo.dart")
check("GA;;;WD" not in dart_apo, "Dart _apoSharedSddl still grants Everyone")

asio_drv = read("core/desktop/windows-drivers/04_asio_driver/AuraAsioDriver.cpp")
check("GA;;;WD" not in asio_drv, "ASIO telemetry SDDL still grants Everyone")
check("GA;;;IU" in asio_drv, "ASIO telemetry SDDL missing Interactive User")
dart_asio = read("app/auradsp_app/lib/engine/audio_isolate_asio.dart")
check("GA;;;WD" not in dart_asio, "Dart _asioSharedSddl still grants Everyone")
check("GA;;;IU" in dart_asio, "Dart _asioSharedSddl missing Interactive User")

# --- 2026-11-23: OW (OWNER RIGHTS) must ride along: tokens without
# IU (SSH / CI service logons) otherwise cannot even open the
# objects they created (apo_engine_test err=5, CI J5b red).
for _name, _blob in (("ApoShared.h", apo_shared),
                     ("Dart apo", dart_apo), ("ASIO driver", asio_drv),
                     ("Dart asio", dart_asio)):
    check("GA;;;OW" in _blob, f"{_name} SDDL missing Owner Rights (OW)")
# AuraApo.cpp 的 SDDL 已上移为 ApoShared.h 的宏，OW 在宏里覆盖。

check("GA;;;IU" in dart_apo, "Dart _apoSharedSddl missing Interactive User")

# --- WIN-07 (2026-12-12 裁定): 两个 LPAC 包 SID 不得再获 GA ---
# 参数块/telemetry/心跳对 S-1-15-2-1 / S-1-15-2-2 只给 GR（读），否则
# 任意沙箱应用可写参数块注入 EEL、或抢占 telemetry 座位/伪造 fault。
for _pack in ("S-1-15-2-1", "S-1-15-2-2"):
    # 2026-12-17 复核：Dart 侧 SDDL 是第二份手抄件，此前只查 C 宏，
    # GA 漂移（App 提权先建块时写入面扩大）就从这里漏过。
    for _blob_name, _blob in (("ApoShared.h", apo_shared),
                              ("Dart apo", dart_apo)):
        check(f"GA;;;{_pack}" not in _blob,
              f"{_blob_name} still grants GA to LPAC package {_pack}")
        check(f"GR;;;{_pack}" in _blob,
              f"{_blob_name} missing GR for LPAC package {_pack}")

# --- N1: 插件围栏（宿主校验 + 发布侧中转） ---
host = read("core/desktop/windows-drivers/03_system_apo/ApoEngineHost.cpp")
load_pos = host.find("fnSlotLoad_(engine_")
fence_pos = host.find("IsUnderTransitRoot(path)")
check(load_pos > 0 and 0 < fence_pos < load_pos,
      "ApplyPlugins does not fence plugin paths with IsUnderTransitRoot")
transit = read("app/auradsp_app/lib/engine/apo_transit.dart")
check("transitPluginPathFor" in transit,
      "ApoTransit.transitPluginPathFor missing")
check("transitPluginPathFor" in dart_apo,
      "ApoPluginPublisher does not transit plugin paths")

# --- N4: ASIO 驱动引擎加载纪律 ---
loader = read("core/desktop/windows-drivers/04_asio_driver/AuraAsioEngineLoader.h")
check("AURADSP_ENGINE_DLL" not in loader,
      "engine loader still honors the env-var override")
check('candidates.push_back(L"auradsp_engine.dll")' not in loader,
      "engine loader still has the bare-name fallback")
check("windows\\\\out\\\\Release" not in loader,
      "engine loader still has development-tree relative paths")

# --- N5: future() 选择子按裁定拆分（控制删、诊断留） ---
guid = read("core/desktop/windows-drivers/04_asio_driver/AuraAsioDriverGuid.h")
driver = read("core/desktop/windows-drivers/04_asio_driver/AuraAsioDriver.cpp")
CONTROL = ["SetBypass", "GetBypass", "SetParam", "GetParam",
           "ApplyParamsString", "SetChannels", "GetChannels"]
for name in CONTROL:
    check(f"kAuraAsioFuture{name}" not in guid,
          f"control selector {name} back in AuraAsioDriverGuid.h")
    check(f"case kAuraAsioFuture{name}" not in driver,
          f"control selector {name} back in future()")
DIAG = ["GetWasapiRenderedFrames", "GetWasapiTargetRate", "IsWasapiOpen",
        "IsDspLoaded", "GetDspProcessedFrames", "CopyLastOutputBlock"]
for name in DIAG:
    check(f"kAuraAsioFuture{name}" in guid,
          f"diagnostic selector {name} missing from Guid header")
    check(f"case kAuraAsioFuture{name}" in driver,
          f"diagnostic selector {name} missing from future()")

if failures:
    print("FAIL smoke_audit_rulings_contract:")
    for f in failures:
        print(f"  - {f}")
    sys.exit(1)
print("PASS smoke_audit_rulings_contract")
