# -*- coding: utf-8 -*-
"""smoke_asio_string_params.py - cross-process string parameter contract (2026-12-11).

Background: the ASIO driver parses the shared parameter string with a
"does the value contain '.'/'e'/'E'" heuristic to tell float from int;
everything else is sent as 4-byte int32. A string-valued parameter
(graph.order etc.) that falls into that numeric branch is parsed by
atoi() and rejected by the engine setter as malformed, so the parameter
is dropped with no visible error. Measured 2026-12-11: the signal chain
order set inside the App never reached the DAW-side engine on the ASIO
path (fixed in 528e435c, generalised here into a list-driven channel).

This smoke pins the three-way contract:
  1. engine string carrier set   - APO string slots, 03_system_apo/ApoParamIndex.h
  2. driver loader string id list - 04_asio_driver/AuraAsioEngineLoader.h
  3. App-side string ids mirrored into the ASIO payload
     - app/auradsp_app/lib/engine/audio_isolate_asio.dart
Required: loader list superset-of App payload ids subset-of engine carrier
set, and every such id must travel through the NUL-terminated
(strlen+1) string channel. Any drift (App mirrors a new string id the
loader does not know, or the string branch is folded back into the
numeric one) turns this smoke red.

It also pins why the other three bridges (ASIO client / VAIO / VM) stay
outside this contract: their id=value string only ever carries numeric
ids, while strings travel through their dedicated setParamStr channel.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

LOADER = "core/desktop/windows-drivers/04_asio_driver/AuraAsioEngineLoader.h"
APO_IDX = "core/desktop/windows-drivers/03_system_apo/ApoParamIndex.h"
DART_ASIO = "app/auradsp_app/lib/engine/audio_isolate_asio.dart"
DART_ISO = "app/auradsp_app/lib/engine/audio_isolate.dart"
DART_VAIO = "app/auradsp_app/lib/engine/audio_vaio_bridge.dart"
DART_VB = "app/auradsp_app/lib/engine/audio_vbridge.dart"
BRIDGE_CLIENT = "core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp"
BRIDGE_VAIO = "core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp"
BRIDGE_VM = "core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp"

fails = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (f" ({detail})" if detail and not cond else ""))
    if not cond:
        fails.append(name)


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


def quoted_ids(text, array_name):
    # 须以 }; 收尾（首个 } 截断会漏掉后半清单，TST1-36）
    m = re.search(array_name + r"\s*\[[^\]]*\]\s*=\s*\{(.*?)\}\s*;", text, re.S)
    if not m:
        return None
    return re.findall(r'"([^"]+)"', m.group(1))


loader = read(LOADER)
apo_idx = read(APO_IDX)
dart_asio = read(DART_ASIO)
dart_iso = read(DART_ISO)
dart_vaio = read(DART_VAIO)
dart_vb = read(DART_VB)

loader_ids = quoted_ids(loader, "kStringParamIds")
engine_ids = quoted_ids(apo_idx, "kApoStrSlotIds")

# Slice the payload builder body (its parameter list ends with "}) {",
# so a "first closing brace" match would stop inside the signature).
_start = dart_asio.find("String serializeAsioParamPayload(")
_end = dart_asio.find("\n}\n", _start)
_body = dart_asio[_start:_end] if _start >= 0 and _end > _start else ""
app_ids = re.findall(r"strMirror\?\['([^']+)'\]", _body) if _body else None

check("loader declares a string parameter id list",
      loader_ids is not None and len(loader_ids) > 0, f"ids={loader_ids}")
check("engine exposes a string carrier set (APO string slots)",
      engine_ids is not None and len(engine_ids) > 0, f"ids={engine_ids}")
check("App ASIO payload mirrors a non-empty string id set",
      app_ids is not None and len(app_ids) > 0, f"ids={app_ids}")


def violations(app, loader_list, engine):
    v = []
    for i in (loader_list or []):
        if engine is not None and i not in engine:
            v.append("loader id not in engine carrier set: " + i)
    for i in (app or []):
        if i not in (loader_list or []):
            v.append("app payload string id not registered in loader: " + i)
    return v


check("id 清单无重复（重复会掩盖缺项计数）",
      len(set(loader_ids or [])) == len(loader_ids or [])
      and len(set(engine_ids or [])) == len(engine_ids or [])
      and len(set(app_ids or [])) == len(app_ids or []))
check("contract holds: loader ids superset-of app ids subset-of engine ids",
      not violations(app_ids, loader_ids, engine_ids),
      "; ".join(violations(app_ids, loader_ids, engine_ids)))

check("loader routes string params through a list-driven branch",
      "IsStringParam(id)" in loader and "kStringParamIds" in loader)
check("loader no longer hardcodes a single string id special case",
      'strcmp(id, "graph.order")' not in loader)
check("loader sends string params as NUL-terminated text (strlen+1)",
      "strlen(vs) + 1" in loader)

for label, path in (("ASIO client", BRIDGE_CLIENT),
                    ("VAIO", BRIDGE_VAIO),
                    ("VM", BRIDGE_VM)):
    check(f"{label} bridge does not special-case string params in its numeric parser",
          "graph.order" not in read(path))

check("App replays bridge string params through the dedicated string channel",
      "paramsStr: paramStrMirror" in dart_iso
      and "setParamStr" in dart_vaio and "setParamStr" in dart_vb)

# Reverse self-check: synthetic drift must be reported, so the gate above
# is not vacuous.
check("reverse self-check: app mirrors an id the loader does not know -> violation",
      violations(app_ids + ["eq.curve"], loader_ids, engine_ids) != [])
check("reverse self-check: loader drops a registered id -> violation",
      violations(app_ids, [i for i in (loader_ids or []) if i != "graph.order"], engine_ids) != [])
check("reverse self-check: loader id outside the engine carrier set -> violation",
      violations(app_ids, (loader_ids or []) + ["not.engine.param"], engine_ids) != [])

print("RESULT: " + ("PASS" if not fails else f"FAIL ({len(fails)})"))
sys.exit(0 if not fails else 1)
