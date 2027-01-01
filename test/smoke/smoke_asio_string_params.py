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
  1. engine string carrier set   - APO string slots, 03_system_apo/ApoParamIndex.h,
     plus explicitly registered custom text params (comp.bandpack compact channel,
     liveprogmc.code which APO does not carry)
  2. driver loader string id list - 04_asio_driver/AuraAsioEngineLoader.h
     (payload strings) and 04_asio_driver/AsioDriverShared.h (v4 string slots)
  3. App-side string ids mirrored into the ASIO payload / string slots
     - app/auradsp_app/lib/engine/audio_isolate_asio.dart
Required: loader payload list superset-of App payload ids subset-of engine
carrier set; shared string-slot ids subset-of engine carrier set and equal
to the App string-slot id list; every such id travels through a
NUL-terminated (strlen+1) string channel. Any drift (App mirrors a new
string id the loader does not know, or the string branch is folded back
into the numeric one) turns this smoke red.

It also pins why the other three bridges (ASIO client / VAIO / VM) stay
outside this contract: their id=value string only ever carries numeric
ids, while strings travel through their dedicated setParamStr channel.

It also pins (APP1-64, 2026-12-13) the wiring that keeps an over-long
payload visible: graph.order travels first so the tail cut never drops
it, and a truncation is reported publisher -> isolate event ->
state-layer notice instead of only being logged.
"""
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

LOADER = "core/desktop/windows-drivers/04_asio_driver/AuraAsioEngineLoader.h"
SHARED = "core/desktop/windows-drivers/04_asio_driver/AsioDriverShared.h"
LOADER_IDS = "core/desktop/windows-drivers/04_asio_driver/AuraAsioStringParams.generated.h"
SHARED_SLOTS = "core/desktop/windows-drivers/04_asio_driver/AsioStringSlots.generated.h"
DART_SLOTS = "app/auradsp_app/lib/engine/audio_isolate_asio_string_slots.g.dart"
GEN_SCRIPT = "tools/gen/gen_asio_string_params.py"
DRIVER = "core/desktop/windows-drivers/04_asio_driver/AuraAsioDriver.cpp"
APO_IDX = "core/desktop/windows-drivers/03_system_apo/ApoParamIndex.h"
ENGINE_PARAM_TABLE = "engine/engine_param_table.h"
DART_ASIO = "app/auradsp_app/lib/engine/audio_isolate_asio.dart"
DART_ISO = "app/auradsp_app/lib/engine/audio_isolate.dart"
DART_CONTROL = "app/auradsp_app/lib/engine/isolate/audio_control_worker.dart"
DART_VAIO = "app/auradsp_app/lib/engine/audio_vaio_bridge.dart"
DART_VB = "app/auradsp_app/lib/engine/audio_vbridge.dart"
DART_STATE = "app/auradsp_app/lib/core/state/state_events.dart"
BRIDGE_CLIENT = "core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp"
BRIDGE_VAIO = "core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp"
BRIDGE_VM = "core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp"

# 不进 APO 字符串槽、但引擎按字符串解析的 custom 参数。必须同时满足：
# ① 已登记在引擎参数表（PARAM_CUSTOM*）；② App 确实把它们写进 ASIO payload
# 或 v4 字符串槽。2026-12-18 审查 H-1：comp.bandpack 正是这类盲区（旧抽取
# 只认 strMirror）；liveprogmc.code 是 APO 不支持的 MC 脚本槽（ENG-14）。
ENGINE_TEXT_CUSTOM_IDS = ["comp.bandpack", "liveprogmc.code"]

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


def int_list(text, array_name):
    m = re.search(array_name + r"\s*\[[^\]]*\]\s*=\s*\{(.*?)\}\s*;", text, re.S)
    if not m:
        return None
    return [int(v) for v in re.findall(r"\d+", m.group(1))]


def dart_string_list(text, name):
    m = re.search(re.escape(name) + r"\s*=\s*\[(.*?)\]\s*;", text, re.S)
    if not m:
        return None
    return re.findall(r"'([^']+)'", m.group(1))


def dart_int_list(text, name):
    m = re.search(re.escape(name) + r"\s*=\s*\[(.*?)\]\s*;", text, re.S)
    if not m:
        return None
    return [int(v) for v in re.findall(r"\d+", m.group(1))]


loader = read(LOADER)
shared = read(SHARED)
loader_ids_text = read(LOADER_IDS)
shared_slots_text = read(SHARED_SLOTS)
dart_slots_text = read(DART_SLOTS)
driver = read(DRIVER)
apo_idx = read(APO_IDX)
engine_table = read(ENGINE_PARAM_TABLE)
dart_asio = read(DART_ASIO)
dart_iso = read(DART_ISO)
dart_control = read(DART_CONTROL)
dart_vaio = read(DART_VAIO)
dart_vb = read(DART_VB)
dart_state = read(DART_STATE)

loader_ids = quoted_ids(loader_ids_text, "kStringParamIds")
shared_ids = quoted_ids(shared_slots_text, "kAsioStrSlotIds")
shared_caps = int_list(shared_slots_text, "kAsioStrSlotCaps")
shared_offsets = int_list(shared_slots_text, "kAsioStrSlotOffsets")
app_slot_ids = dart_string_list(dart_slots_text, "_asioStrSlotIds")
app_slot_caps = dart_int_list(dart_slots_text, "_asioStrSlotCaps")
app_slot_offsets = dart_int_list(dart_slots_text, "_asioStrSlotOffsets")
engine_ids = quoted_ids(apo_idx, "kApoStrSlotIds")

# Slice the payload builder body (its parameter list ends with "}) {",
# so a "first closing brace" match would stop inside the signature).
_start = dart_asio.find("String serializeAsioParamPayload(")
_end = dart_asio.find("\n}\n", _start)
_body = dart_asio[_start:_end] if _start >= 0 and _end > _start else ""
app_ids = None
if _body:
    # strMirror 读出的 id + 字面量 payload id（如 comp.bandpack 的紧凑通道）。
    # 后者不经 strMirror，旧抽取看不见，正是 H-1 的静默盲区。
    app_ids = re.findall(r"strMirror\?\['([^']+)'\]", _body)
    app_ids += re.findall(r"parts\.add\('([A-Za-z0-9_.]+)=", _body)
    app_ids = sorted(set(app_ids))

check("loader declares a string parameter id list",
      loader_ids is not None and len(loader_ids) > 0, f"ids={loader_ids}")
check("loader includes the generated payload string id table",
      '#include "AuraAsioStringParams.generated.h"' in loader
      and "kStringParamIdsCount" in loader)
check("shared includes the generated v4 string slot table",
      '#include "AsioStringSlots.generated.h"' in shared
      and "kAsioStrSlotIds" not in shared)
check("App includes the generated v4 string slot part",
      "part 'audio_isolate_asio_string_slots.g.dart';" in dart_asio
      and "const List<String> _asioStrSlotIds" not in dart_asio
      and "const List<int> _asioStrSlotCaps" not in dart_asio
      and "const List<int> _asioStrSlotOffsets" not in dart_asio)
check("engine exposes a string carrier set (APO string slots)",
      engine_ids is not None and len(engine_ids) > 0, f"ids={engine_ids}")
# [RV18-ENG-31] 负向检查：动态 id 形态不得绕过字面量抽取——
# strMirror 遍历/非字面量索引会让新字符串参数静默进载荷而 loader 未登记。
check("payload builder has no dynamic strMirror access",
      _body != "" and "strMirror.entries" not in _body
      and "strMirror.keys" not in _body
      and "strMirror.values" not in _body
      and re.search(r"strMirror\?\[(?!')", _body) is None,
      "dynamic strMirror access bypasses literal id extraction")

check("App ASIO payload mirrors a non-empty string id set",
      app_ids is not None and len(app_ids) > 0, f"ids={app_ids}")

check("shared declares v4 string slot ids",
      shared_ids is not None and len(shared_ids) > 0, f"ids={shared_ids}")
check("generated ASIO string tables are up to date",
      subprocess.run([sys.executable, os.path.join(ROOT, GEN_SCRIPT), "--check"],
                     cwd=ROOT, capture_output=True, text=True).returncode == 0,
      "run python tools/gen/gen_asio_string_params.py")
check("App declares v4 string slot ids",
      app_slot_ids is not None and len(app_slot_ids) > 0,
      f"ids={app_slot_ids}")
check("App string slot ids match shared contract",
      app_slot_ids == shared_ids,
      f"app={app_slot_ids}, shared={shared_ids}")
check("App string slot caps/offsets match shared contract",
      app_slot_caps == shared_caps and app_slot_offsets == shared_offsets,
      f"caps={app_slot_caps}/{shared_caps}, offs={app_slot_offsets}/{shared_offsets}")
check("string slot caps/offsets are well-formed",
      shared_caps is not None and shared_offsets is not None
      and len(shared_caps) == len(shared_offsets) == len(shared_ids or [])
      and all(c >= 2 for c in shared_caps)
      and all(o >= 8192 for o in shared_offsets)
      and all(shared_offsets[i] + shared_caps[i] <= shared_offsets[i + 1]
              for i in range(len(shared_offsets) - 1))
      and shared_offsets[-1] + shared_caps[-1] <= 4194304,
      f"caps={shared_caps}, offs={shared_offsets}")
check("v5 string slot caps/offsets match engine limits",
      shared_caps == [4096, 262144, 1048576, 1048576, 4096, 4096]
      and shared_offsets == [8192, 12288, 274432, 1323008, 2371584, 2375680],
      f"caps={shared_caps}, offs={shared_offsets}")
check("payload string ids and v4 string slots are disjoint",
      not (set(loader_ids or []) & set(shared_ids or [])),
      f"overlap={sorted(set(loader_ids or []) & set(shared_ids or []))}")

for _pid in ENGINE_TEXT_CUSTOM_IDS:
    check(f"engine registers textual custom param {_pid}",
          re.search(r'PARAM_CUSTOM[A-Z_]*\(\s*"%s"' % re.escape(_pid),
                    engine_table) is not None,
          f"{_pid} missing in engine_param_table.h")

# 引擎真正接受的文本集合：APO 字符串槽 + 显式登记的 custom 文本参数。
engine_carrier = sorted(set(engine_ids or []) | set(ENGINE_TEXT_CUSTOM_IDS))


def violations(app, loader_list, engine):
    v = []
    for i in (loader_list or []):
        if engine is not None and i not in engine:
            v.append("loader id not in engine carrier set: " + i)
    for i in (app or []):
        if i not in (loader_list or []):
            v.append("app payload string id not registered in loader: " + i)
    return v


def slot_violations(app_slots, shared_slots, engine):
    v = []
    for i in (shared_slots or []):
        if engine is not None and i not in engine:
            v.append("shared string slot id not in engine carrier set: " + i)
    for i in (app_slots or []):
        if i not in (shared_slots or []):
            v.append("app string slot id not in shared contract: " + i)
    for i in (shared_slots or []):
        if i not in (app_slots or []):
            v.append("shared string slot id not mirrored by app: " + i)
    return v


check("id 清单无重复（重复会掩盖缺项计数）",
      len(set(loader_ids or [])) == len(loader_ids or [])
      and len(set(shared_ids or [])) == len(shared_ids or [])
      and len(set(app_slot_ids or [])) == len(app_slot_ids or [])
      and len(set(engine_ids or [])) == len(engine_ids or [])
      and len(set(app_ids or [])) == len(app_ids or []))
check("contract holds: loader ids superset-of app ids subset-of engine ids",
      not violations(app_ids, loader_ids, engine_carrier),
      "; ".join(violations(app_ids, loader_ids, engine_carrier)))
check("contract holds: shared string slots subset-of engine ids and mirrored by app",
      not slot_violations(app_slot_ids, shared_ids, engine_carrier),
      "; ".join(slot_violations(app_slot_ids, shared_ids, engine_carrier)))

check("loader routes string params through a list-driven branch",
      "IsStringParam(id)" in loader and "kStringParamIds" in loader)
check("loader no longer hardcodes a single string id special case",
      'strcmp(id, "graph.order")' not in loader)
check("loader sends string params as NUL-terminated text (strlen+1)",
      "strlen(vs) + 1" in loader)
check("loader applies v4 string slots via kAsioStrSlotIds",
      "ApplyStringSlots" in loader and "kAsioStrSlotIds" in loader
      and "text.size() + 1" in loader)
check("driver reads v3 string slots under seqlock",
      "ASIO_DRIVER_PARAMS_STR_MASK_SLOT" in driver
      and "kAsioStrSlotOffsets" in driver and "kAsioStrSlotCaps" in driver
      and "ApplyStringSlotsGuarded(&m_engineLoader, m_engine, strMask," in driver
      and "strSnapshot)" in driver)
check("App publisher writes v4 string slots under seqlock",
      "_packStringSlots()" in dart_asio and "packAsioStringSlot" in dart_asio
      and "_u32![8] = strPack.mask" in dart_asio
      and "_u32![9 + s] = strPack.lengths[s]" in dart_asio
      and "_asioParamsVersion = 5" in dart_asio
      and "_asioParamsBytes = 4194304" in dart_asio
      and "_asioParamsPayloadCap = 8127" in dart_asio
      and "_asioParamsStringsOffset = 8192" in dart_asio)

for label, path in (("ASIO client", BRIDGE_CLIENT),
                    ("VAIO", BRIDGE_VAIO),
                    ("VM", BRIDGE_VM)):
    check(f"{label} bridge does not special-case string params in its numeric parser",
          "graph.order" not in read(path))

check("App replays bridge string params through the dedicated string channel",
      "paramsStr: paramStrMirror" in dart_iso
      and "setParamStr" in dart_vaio and "setParamStr" in dart_vb)

# ---- APP1-64 (2026-12-13): an over-long payload must stay visible ----
# The payload is cut at its tail when it does not fit the 8 KB block. The
# order (graph.order first) and the cut itself are pinned by
# asio_params_payload_size_test.dart; what only source can pin is the wiring
# that keeps the cut from going silent again: publisher -> callback (once per
# truncation episode) -> isolate event -> state-layer notice.


def order_entry_first(text):
    at = text.find("parts.add('graph.order=$order');")
    sort_at = text.find("final ids = mirror.keys.toList()..sort();")
    return at >= 0 and sort_at >= 0 and at < sort_at


def case_posts_notice(text, evt):
    # 复核 2026-12-17：E1 拆分后 case 在分发器（单行转发）与族方法（真 body）
    # 各出现一次；取后者（rfind）才能看到 postNotice。
    at = text.rfind("case '%s':" % evt)
    if at < 0:
        return False
    body = text[at:text.find("break;", at)]
    return "postNotice(" in body and "NoticeLevel.warning" in body


check("App puts graph.order first in the ASIO payload (a tail cut never drops it)",
      order_entry_first(dart_asio))
check("publisher packs through packAsioParamPayload and reports once per episode",
      "packAsioParamPayload(_serialize(), _asioParamsPayloadCap)" in dart_asio
      and "if (change.started) _truncatedOf?.call(change.dropped.length);" in dart_asio)
check("isolate forwards the truncation report as asioPayloadTruncated",
      "truncatedOf: (count) =>" in dart_control
      and "sendEvent({'evt': 'asioPayloadTruncated', 'count': count})" in dart_control)
check("state layer surfaces asioPayloadTruncated as a warning notice",
      case_posts_notice(dart_state, "asioPayloadTruncated"))

# Reverse self-check: synthetic drift must be reported, so the gate above
# is not vacuous.
check("reverse self-check: app mirrors an id the loader does not know -> violation",
      violations(app_ids + ["eq.curve"], loader_ids, engine_carrier) != [])
check("reverse self-check: loader drops a registered id -> violation",
      violations(app_ids, [i for i in (loader_ids or []) if i != "graph.order"],
                 engine_carrier) != [])
check("reverse self-check: loader id outside the engine carrier set -> violation",
      violations(app_ids, (loader_ids or []) + ["not.engine.param"],
                 engine_carrier) != [])
check("reverse self-check: loader drops comp.bandpack -> violation",
      violations(app_ids,
                 [i for i in (loader_ids or []) if i != "comp.bandpack"],
                 engine_carrier) != [])
check("reverse self-check: shared string slot id outside engine carrier -> violation",
      slot_violations(app_slot_ids, (shared_ids or []) + ["not.engine.param"],
                      engine_carrier) != [])
check("reverse self-check: app drops a shared string slot id -> violation",
      slot_violations([i for i in (app_slot_ids or []) if i != "liveprogmc.code"],
                      shared_ids, engine_carrier) != [])
check("reverse self-check: graph.order appended after the numeric ids -> not first",
      not order_entry_first("final ids = mirror.keys.toList()..sort();\n"
                            "parts.add('graph.order=$order');"))
check("reverse self-check: an event case without a notice -> not surfaced",
      not case_posts_notice("case 'asioPayloadTruncated':\n  dbgLog('x');\n  break;",
                            "asioPayloadTruncated"))

print("RESULT: " + ("PASS" if not fails else f"FAIL ({len(fails)})"))
sys.exit(0 if not fails else 1)
