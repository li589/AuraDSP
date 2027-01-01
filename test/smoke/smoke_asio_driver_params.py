# -*- coding: utf-8 -*-
"""smoke_asio_driver_params.py — ASIO 参数块跨进程契约（r61 S4/S5）。

定罪背景（2026-11-20）：DAW 进程内的 AuraDSP Driver 引擎实例
与 App 互不可见，恒跑默认参数——App 侧调参从未到达声音；App
还自开一份自家驱动空会话（假会话）显示假状态。S4 接通参数块
Local\\AuraDSP_AsioDriverParams（App 写、驱动读、seq 触发应
用）并删除假会话（虚拟形态 = isolate 控制模式、本地链停摆）。

本冒烟是纯源码契约钉：契约头常量、驱动只读打开 + 奇偶
seqlock 门（奇数=写入中不采信）+ 稳定复核 + 块缺席重试、
Dart 发布者写序（seq 先奇后偶包住载荷）、channels.count
排除与 graph.order 单带、isolate 虚拟分支不起桥会话、
泵的控制模式停链门。任一处被改回去（假会话复活、奇偶
门删除、写序颠倒）本冒烟必红。两平台可跑。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8") as f:
        return f.read()


SHARED = "core/desktop/windows-drivers/04_asio_driver/AsioDriverShared.h"
SHARED_SLOTS = "core/desktop/windows-drivers/04_asio_driver/AsioStringSlots.generated.h"
DRIVER = "core/desktop/windows-drivers/04_asio_driver/AuraAsioDriver.cpp"
LOADER = "core/desktop/windows-drivers/04_asio_driver/AuraAsioEngineLoader.h"
BRIDGE = "core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp"
DART_ASIO = "app/auradsp_app/lib/engine/audio_isolate_asio.dart"
DART_ISO = "app/auradsp_app/lib/engine/audio_isolate.dart"
DART_CONTROL = "app/auradsp_app/lib/engine/isolate/audio_control_worker.dart"
DART_EVENTS = "app/auradsp_app/lib/core/state/state_events.dart"

fails = []


def func_body(src, marker):
    """marker 起的函数体（花括号配对；切到 EOF/首个 } 曾让存在性
    断言被无关代码满足，TST1-36）。注释先 blank。"""
    code = []
    i, n = 0, len(src)
    while i < n:
        if src.startswith("//", i):
            j = src.find("\n", i); j = n if j < 0 else j
            code.append(" " * (j - i)); i = j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2); j = n if j < 0 else j + 2
            code.append("".join("\n" if c == "\n" else " " for c in src[i:j])); i = j
        elif src[i] in "\"'":
            q = src[i]; j = i + 1
            while j < n and src[j] != q:
                j += 2 if src[j] == "\\" else 1
            j = min(j + 1, n)
            code.append(src[i:j]); i = j
        else:
            code.append(src[i]); i += 1
    code = "".join(code)
    pos = code.find(marker)
    if pos < 0:
        return ""
    i = code.find("{", pos)
    if i < 0:
        return ""
    depth, start = 0, i
    while i < len(code):
        if code[i] == "{":
            depth += 1
        elif code[i] == "}":
            depth -= 1
            if depth == 0:
                return code[start:i + 1]
        i += 1
    return ""


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (f" ({detail})" if detail and not cond else ""))
    if not cond:
        fails.append(name)


shared = read(SHARED)
shared_slots = read(SHARED_SLOTS)
driver = read(DRIVER)
loader = read(LOADER)
bridge = read(BRIDGE)
dart_asio = read(DART_ASIO)
dart_iso = read(DART_ISO)
dart_control = read(DART_CONTROL)
# B3 把 ASIO 令牌重放迁到 state_audio_pipeline part：按 state.dart 的
# part 指令合并读取（review-83caf966 finding-6），不要求留在旧文件。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from state_source import state_library_source  # noqa: E402

dart_modes = state_library_source(
    os.path.join(ROOT, "app", "auradsp_app", "lib"))
dart_events = read(DART_EVENTS)

# ---- 契约头 ----
check("params block name", "AuraDSP_AsioDriverParams" in shared)
check("params magic AADP", "0x50444141" in shared)
check("params version 4 (parity seqlock + expanded string slots)",
      "ASIO_DRIVER_PARAMS_VERSION 4u" in shared)
check("params bytes 1048576", "ASIO_DRIVER_PARAMS_BYTES 1048576u" in shared)
check("payload offset 64", "ASIO_DRIVER_PARAMS_PAYLOAD_OFFSET 64u" in shared)
check("payload cap 8127", "ASIO_DRIVER_PARAMS_PAYLOAD_CAP 8127u" in shared)
check("strings offset 8192", "ASIO_DRIVER_PARAMS_STRINGS_OFFSET 8192u" in shared)
check("string slot count 6", "ASIO_DRIVER_PARAMS_STR_SLOT_COUNT 6u" in shared)
check("string slot ids table",
      '#include "AsioStringSlots.generated.h"' in shared and
      all('"' + name + '"' in shared_slots for name in (
          "eq.curve", "arbmag.string", "liveprog.code", "liveprogmc.code",
          "convolver.ir.path", "ddc.load")) and
      "kAsioStrSlotIds" in shared_slots and "kAsioStrSlotCaps" in shared_slots and
      "kAsioStrSlotOffsets" in shared_slots)
check("header writeSeq field", "volatile long writeSeq;" in shared)
check("header channel request token slot",
      "reserved1[1]" in shared and "offset 28" in shared)
check("header string mask/length slots",
      "ASIO_DRIVER_PARAMS_STR_MASK_SLOT 2u" in shared and
      "ASIO_DRIVER_PARAMS_STR_LEN_SLOT_BASE 3u" in shared)

# ---- 驱动消费侧 ----
check("driver opens params read-only",
      "OpenFileMappingW(FILE_MAP_READ" in driver and
      "ASIO_DRIVER_PARAMS_NAME" in driver)
check("driver seq gate", "m_lastParamSeq" in driver and
      "s1 == m_lastParamSeq" in driver)
check("driver rejects odd write window", "(s1 & 1) != 0" in driver)
check("driver stability re-check", "m_params->writeSeq != s1" in driver)
check("driver version parity guard",
      "m_params->version != ASIO_DRIVER_PARAMS_VERSION" in driver)
check("driver applies via ApplyParamsString",
      "ApplyParamsStringGuarded(&m_engineLoader, m_engine" in driver and
      "snapshot.c_str()" in driver)
check("driver snapshots string slots under seqlock",
      "ASIO_DRIVER_PARAMS_STR_MASK_SLOT" in driver and
      "kAsioStrSlotOffsets" in driver and
      "kAsioStrSlotCaps" in driver and
      "m_pendingStrings" in driver and
      "m_pendingStrMask" in driver)
check("driver applies string slots after payload",
      "ApplyStringSlotsGuarded(&m_engineLoader, m_engine, strMask," in driver and
      "ApplyStringSlotsGuarded(&m_engineLoader, m_engine, strMaskSnapshot," in driver and
      "strSnapshot)" in driver)
check("loader applies string slots with NUL-terminated text",
      "ApplyStringSlots" in loader and
      "kAsioStrSlotIds" in loader and
      "text.size() + 1" in loader and
      "m_appliedStrings" in loader)
# 字符串参数改走列表驱动通道（2026-12-11）：id 清单与引擎字符串承载集
# 的一致性由 smoke_asio_string_params.py 独占断言（跨语言契约 + 反向
# 自检）；此处只钉两个形状要点——按 NUL 结尾的文本下发、成功计数。
check("loader sends string params as NUL-terminated text",
      'IsStringParam(id)' in loader and
      'm_pfnSetParam(handle, id, vs' in loader and
      'strlen(vs) + 1' in loader)
check("loader counts successful string param application",
      'strlen(vs) + 1) == 0' in loader and
      '++applied;' in loader)
check("driver bypass from block",
      "m_bypass.store(bypass != 0" in driver)
check("driver absent-block retry", "m_paramsRetry" in driver)
pump_body = func_body(driver, "DWORD AuraAsioDriver::PumpLoop()")
control_body = func_body(driver, "DWORD AuraAsioDriver::ControlLoop()")
check("non-RT control worker pulls params",
      "PullParamsFromBlock();" in driver and
      "PullParamsFromBlock();" not in pump_body)
check("WIN-54 sink reopen moved to control thread double-buffer handoff",
      "m_sinkHost.Reload();" in control_body and
      "m_sinkHost.Acquire()" in pump_body and
      "m_sinkHost.Release(" in pump_body and
      "m_wasapiSink" not in pump_body and
      "m_sinkReloadReq" not in pump_body)
check("WIN-54 pump tail spin uses YieldProcessor + QPC",
      "YieldProcessor();" in pump_body and
      "WaitForSingleObject(m_hStopEvent, 0) != WAIT_TIMEOUT" in pump_body)
check("MMCSS pump never applies params or requests geometry",
      bool(pump_body) and
      "ApplyParamsString" not in pump_body and
      "SetParam" not in pump_body and
      "RequestGeometry" not in pump_body and
      "PullParamsFromBlock" not in pump_body)
check("MMCSS pump consumes expected active geometry only",
      "GetActiveGeometry" in pump_body and
      "ProcessGeometry" in pump_body and
      "m_engineLoader.Process(" not in pump_body)
check("driver publishes width/mode only from active snapshot",
      "m_engineCh = active.channels;" in pump_body and
      "m_channelMode = active.mode;" in pump_body)
clamp_body = func_body(driver, "int ClampEngineChannels(int ch)")
check("engine width normalization rejects odd tiers",
      "(ch + 1) & ~1" in clamp_body and
      "return 2;" in clamp_body and "return 8;" in clamp_body)
check("loader requires complete geometry ABI",
      all('"' + name + '"' in loader for name in (
          "auradsp_process_geometry", "auradsp_request_geometry",
          "auradsp_get_active_geometry")) and
      "m_pfnProcessGeometry" in loader and "m_pfnRequestGeometry" in loader and
      "m_pfnGetActiveGeometry" in loader)

# ---- ASIO Client bridge: exact ioCh buffers never reach legacy process ----
bridge_sink = func_body(bridge, "void BridgeSink(")
check("bridge sink never calls legacy width-guessed process",
      bool(bridge_sink) and "c->process(" not in bridge_sink)
check("bridge sink processes a complete expected geometry",
      "processGeometry" in bridge_sink and
      "requestedGeometry.Load" in bridge_sink)
check("bridge adapts both width directions with chmap",
      "chmap_gather_discrete" in bridge_sink and
      "chmap_fold" in bridge_sink and
      "chmap_scatter_discrete" in bridge_sink)
check("bridge uses preallocated bounded engine scratch",
      "scratchFrames" in bridge and "engIn" in bridge and "engOut" in bridge and
      "frames > c->scratchFrames" in bridge_sink)

i_init = driver.find("ASIOBool AuraAsioDriver::init")
i_load_channels = driver.find("LoadConfiguredChannels();", i_init)
i_capture_request = driver.find("CaptureChannelRequestSeq();", i_init)
i_load_engine = driver.find("m_engineLoader.Load();", i_init)
check("driver captures request token in init beside registry width",
      0 <= i_capture_request < i_load_channels < i_load_engine,
      f"capture@{i_capture_request} load@{i_load_channels} engine@{i_load_engine}")
start_body = func_body(driver, "ASIOError AuraAsioDriver::start()")
check("same-instance start never recaptures request token",
      bool(start_body) and "CaptureChannelRequestSeq" not in start_body)
capture_body = func_body(driver, "void AuraAsioDriver::CaptureChannelRequestSeq()")
check("init token capture reads reserved1[1]",
      "reserved1[1]" in capture_body)
check("init token capture requires stable even seqlock",
      "(s1 & 1) == 0" in capture_body and
      "writeSeq != s1" in capture_body)
pull_body = func_body(driver, "void AuraAsioDriver::PullParamsFromBlock()")
check("pump never recaptures request token",
      bool(pull_body) and "reserved1[1]" not in pull_body and
      "m_channelRequestSeq =" not in pull_body)

# ---- Dart 发布者 ----
check("publisher creates mapping", "createFileMappingW" in dart_asio)
i_odd = dart_asio.find("_seq = (_seq + 1) | 1;")
i_payload = dart_asio.find("view[_asioParamsPayloadOffset + i]")
i_token = dart_asio.find("_u32![7] = _requestSeq;")
i_even = dart_asio.find("_seq += 1;")
check("publisher brackets payload with odd/even seq",
      0 <= i_odd < i_payload < i_even,
      f"odd@{i_odd} payload@{i_payload} even@{i_even}")
check("publisher writes request token inside odd/even seq",
      0 <= i_odd < i_token < i_even,
      f"odd@{i_odd} token@{i_token} even@{i_even}")
check("publisher carries channels.count (W6 width authority)",
      "if (id == 'channels.count') continue;" not in dart_asio)
check("publisher carries graph.order in payload",
      "strMirror?['graph.order']" in dart_asio)
i_str = dart_asio.find("_u32![8] = strPack.mask;")
check("publisher writes v4 string slots inside odd/even seq",
      0 <= i_odd < i_str < i_even,
      f"odd@{i_odd} strmask@{i_str} even@{i_even}")
check("publisher carries v4 string slots",
      "_packStringSlots()" in dart_asio and
      "_asioStrSlotIds" in dart_asio and
      "packAsioStringSlot" in dart_asio)
check("publisher debounced", "noteChanged" in dart_asio)

# ---- W6 流宽/引擎宽解耦 与 W7 端点热切换（2026-11-24）----
check("driver keeps engine-width shadow", "m_engineCh" in driver)
check("driver keeps channel-mode shadow", "m_channelMode" in driver)
check("driver adapts width via chmap",
      "chmap_gather_discrete" in driver and
      "chmap_scatter_discrete" in driver and "chmap_fold(" in driver)
check("driver no longer pins count to stream width",
      "int nCh = (int)m_channels;\n    m_engineLoader.SetParam" not in driver)
check("driver telemetry in engine order",
      "chmap_stream_pos(engCh, (int)ch, c)" in driver)
check("driver telemetry publishes engine geometry v5",
      "m_telemetry->engineChannels" in driver and
      "m_telemetry->engineMode" in driver and
      "m_telemetry->engineReady" in driver)
check("driver resolves manual engine width from channels.countMode/count",
      "RequestedEngineChannels(" in driver and
      '"channels.countMode"' in driver and
      '"channels.count"' in driver and
      "ClampEngineChannels((int)streamChannels)" in driver)
check("header endpoint seq slot documented", "reserved1[0]" in shared)
check("publisher bumps endpoint seq", "bumpEndpointSeq" in dart_asio)
check("isolate routes endpoint seq command",
      "case 'asioendpointseq'" in dart_iso)
check("isolate routes channel request token command",
      "case 'asioRequestSeq'" in dart_iso and
      "'op': 'asioSetRequestSeq'" in dart_iso and
      "asioPublisher.setRequestSeq" in dart_control)
check("AppModel exposes pending-token replay for a fresh isolate",
      "void _replayAsioVirtualChannelRequest()" in dart_modes and
      "_pendingAsioVirtualRequestCh" in dart_modes)
# 复核 2026-12-17：E1 拆分后 `case 'isoReady':` 在分发器（单行转发）与
# `_onIsoLifecycle`（case 体）各一次；取后者（rfind）才是真 body。
i_iso_ready = dart_events.rfind("case 'isoReady':")
i_ready = dart_events.find("case 'ready':", i_iso_ready)
iso_ready_body = dart_events[i_iso_ready:i_ready]
i_replay = iso_ready_body.find("_replayAsioVirtualChannelRequest();")
i_port = iso_ready_body.find("_toIso = raw['port'] as SendPort;")
check("isoReady replays pending token after binding the new port",
      0 <= i_port < i_replay,
      f"port@{i_port} replay@{i_replay}")

# ---- 总闸静音（r61 验收修复） ----
check("header mute field", "volatile long mute;" in shared)
check("driver reads mute", "m_params->mute" in driver and
      "m_paramsMuted.store(mute != 0" in driver)
check("driver pump zeroes when muted", "if (m_paramsMuted)" in driver)
check("publisher writes mute at i32[5]",
      "_i32![5] = (_muteOf?.call() ?? false) ? 1 : 0;" in dart_asio)
check("isolate tracks asioMuted from asiomode",
      "asioMuted = m['muted'] == true;" in dart_iso)
check("isolate un-mutes before leaving control mode",
      "asioMuted = false;" in dart_iso)

# ---- isolate 控制模式（去假会话） ----
i_virtual = dart_iso.find("if ((m['flavor'] as String?) == 'virtual')")
i_else = dart_iso.find("} else {", i_virtual)
virtual_branch = dart_iso[i_virtual:i_else] if 0 <= i_virtual < i_else else ""
check("virtual branch found", bool(virtual_branch))
check("virtual branch enters control mode",
      "asioControlMode = true" in virtual_branch and
      "'op': 'asioControl'" in virtual_branch and
      "asioTelemetry.start(sendEvent)" in dart_control)
check("virtual branch never starts bridge session",
      "startAsioBridge" not in virtual_branch)
check("virtual branch stops residual client session",
      "stopAsioBridge()" in virtual_branch)
check("pump idles local chain in control mode",
      "if (asioControlMode)" in dart_iso)
check("asiorestart degenerates to re-flush",
      "if (asioControlMode) {\n            syncControlMirrors();\n            fireControl({'op': 'asioFlushAll'});" in dart_iso and
      "op == 'asioFlushAll'" in dart_control)

print("RESULT:", "FAIL " + ",".join(fails) if fails else "PASS")
sys.exit(1 if fails else 0)
