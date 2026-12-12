import ctypes
import json
import math
import os
import sys
import time

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = EA.resolve_engine_lib()
PLUGIN = r"C:\Program Files\Common Files\VST3\FabFilter\FabFilter Pro-Q 4.vst3"

if not os.path.isfile(PLUGIN):
    print(f"[SKIP] Pro-Q 4 not installed: {PLUGIN}")
    sys.exit(0)
if not os.path.isfile(DLL):
    print(f"[FAIL] engine DLL missing: {DLL}")
    sys.exit(1)

lib = ctypes.CDLL(DLL)
lib.auradsp_create.restype = ctypes.c_void_p
lib.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
lib.auradsp_destroy.argtypes = [ctypes.c_void_p]
lib.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
                                ctypes.POINTER(ctypes.c_float), ctypes.c_int]
lib.auradsp_plugin_slot_load.restype = ctypes.c_int32
lib.auradsp_plugin_slot_load.argtypes = [ctypes.c_void_p, ctypes.c_int32,
                                         ctypes.c_char_p, ctypes.c_char_p]
lib.auradsp_plugin_slot_unload.restype = ctypes.c_int32
lib.auradsp_plugin_slot_unload.argtypes = [ctypes.c_void_p, ctypes.c_int32]
lib.auradsp_plugin_slot_set_bypass.restype = ctypes.c_int32
lib.auradsp_plugin_slot_set_bypass.argtypes = [ctypes.c_void_p, ctypes.c_int32,
                                               ctypes.c_int32]
lib.auradsp_plugin_slot_set_insert_stage.restype = ctypes.c_int32
lib.auradsp_plugin_slot_set_insert_stage.argtypes = [ctypes.c_void_p, ctypes.c_int32,
                                                    ctypes.c_int32]
lib.auradsp_plugin_slot_get_status.restype = ctypes.c_int32
lib.auradsp_plugin_slot_get_status.argtypes = [ctypes.c_void_p, ctypes.c_int32,
                                               ctypes.c_char_p, ctypes.c_int32]

def get_status(buf):
    """slot_get_status 并校验 rc：n<=0 或超缓冲即 FAIL 退出，
    不再拿负数切片后 json 崩溃掩盖真因。"""
    n = lib.auradsp_plugin_slot_get_status(h, 0, buf, len(buf))
    if n <= 0 or n > len(buf):
        print(f"[FAIL] slot_get_status rc={n}")
        sys.exit(1)
    try:
        st = json.loads(buf.value[:n].decode("utf-8"))
    except ValueError as e:
        print(f"[FAIL] slot_get_status bad JSON: {e}")
        sys.exit(1)
    if not isinstance(st, dict):
        print("[FAIL] slot_get_status JSON is not an object")
        sys.exit(1)
    return st


def out_rms(out):
    vals = [out[i] for i in range(BLOCK * 2)]
    if not all(math.isfinite(v) for v in vals):
        return float("nan")
    return math.sqrt(sum(v * v for v in vals) / len(vals))


# 输入 0.25 幅正弦 RMS=0.1768；Pro-Q 默认平直，输出 RMS 应同量级。
# 旧阈值 1e-6 衰减千倍仍过；下限取期望的约 1/3、上限 3 倍。
EXPECTED_RMS = 0.25 / math.sqrt(2.0)
RMS_MIN = EXPECTED_RMS / 3.0
RMS_MAX = EXPECTED_RMS * 3.0

BLOCK = 512
STAGES = 5
# 解旁路是异步发布（见下方等待段注释）；上限给足但不无限等。
BYPASS_SETTLE_TIMEOUT_S = 2.0
h = lib.auradsp_create(48000.0, BLOCK)
if not h:
    print("[FAIL] auradsp_create")
    sys.exit(1)

try:
    if lib.auradsp_plugin_slot_load(h, 0, PLUGIN.encode("utf-8"), b"") != 1:
        print("[FAIL] Pro-Q 4 load")
        sys.exit(1)
    # P-041 挂载即旁路：显式解旁路（旁路槽不进路径，stage 处理测不到）。
    if lib.auradsp_plugin_slot_set_bypass(h, 0, 0) != 1:
        print("[FAIL] set_bypass(0)")
        sys.exit(1)

    buf = ctypes.create_string_buffer(4096)

    # 解旁路是**异步发布**：setBypassSlot 只置 bypassReady=false 并唤醒控制线程
    # worker（plugin_host_manager.cpp:1375），真正的 instance->setBypass() 与
    # bypassReady=true 都在 worker 里做（:1531-1559）。就绪前 isBypassedSlot()
    # 恒返回 true（:530-545），processSlot 走直通早退、**不递增 processCalls**
    # （:790-808）；status["bypassed"] 正是该判据（:600）。
    # 故「解旁路后立刻跑几块就断言处理」会整批直通（实测约 2/13）——那不是
    # 产品缺陷，是断言早于控制线程发布。C++ 侧同样先等就绪：
    # engine/plugins/tests/plugin_chain_consistency.cpp 的 WaitBypassSettled()。
    # 等待有界：超时仍未就绪 → 判红（不允许无限等，也不放宽判定）。
    settle_deadline = time.time() + BYPASS_SETTLE_TIMEOUT_S
    settled = False
    while time.time() < settle_deadline:
        st = get_status(buf)
        if not st.get("bypassed"):
            settled = True
            break
        time.sleep(0.002)
    if not settled:
        print(f"[FAIL] bypass never settled within {BYPASS_SETTLE_TIMEOUT_S}s "
              f"(status still bypassed; control worker did not publish bypassReady)")
        sys.exit(1)

    previous_calls = 0
    for stage in range(STAGES):
        if lib.auradsp_plugin_slot_set_insert_stage(h, 0, stage) != 1:
            print(f"[FAIL] stage {stage} set")
            sys.exit(1)

        inp = (ctypes.c_float * (BLOCK * 2))()
        out = (ctypes.c_float * (BLOCK * 2))()
        for i in range(BLOCK):
            v = 0.25 * math.sin(2.0 * math.pi * 997.0 * i / 48000.0)
            inp[i * 2] = v
            inp[i * 2 + 1] = v
        for _ in range(3):
            lib.auradsp_process(h, inp, out, BLOCK)

        status = get_status(buf)
        calls = status.get("processCalls", 0)
        rms = out_rms(out)
        print(f"stage={stage} calls={calls} outRms={status.get('outRms')} "
              f"bufRms={rms:.6f} frames={status.get('lastFrames')} "
              f"latency={status.get('latency')}")
        if not status.get("hasActive"):
            print(f"[FAIL] stage {stage}: plugin inactive")
            sys.exit(1)
        if status.get("insertStage") != stage:
            print(f"[FAIL] stage {stage}: insertStage={status.get('insertStage')}")
            sys.exit(1)
        if calls <= previous_calls:
            print(f"[FAIL] stage {stage}: processCalls did not advance")
            sys.exit(1)
        if status.get("lastFrames") != BLOCK:
            print(f"[FAIL] stage {stage}: lastFrames={status.get('lastFrames')}")
            sys.exit(1)
        # 量级断言：自报 outRms 与实际输出缓冲 RMS 都须同量级，
        # 只读自报字段或 1e-6 阈值都挡不住路由/增益回归。
        if not (RMS_MIN <= status.get("outRms", 0) <= RMS_MAX):
            print(f"[FAIL] stage {stage}: outRms={status.get('outRms')} "
                  f"outside [{RMS_MIN:.4f}, {RMS_MAX:.4f}]")
            sys.exit(1)
        if not (RMS_MIN <= rms <= RMS_MAX):
            print(f"[FAIL] stage {stage}: output buffer RMS={rms} "
                  f"outside [{RMS_MIN:.4f}, {RMS_MAX:.4f}]")
            sys.exit(1)
        previous_calls = calls

    # F-8a 回归守卫：遥测测量已改为按块抽取（kTelemetryDecimation=8）。
    # 长跑 40 块（=5 个抽取周期）后遥测必须仍在刷新——若门控计数器卡死
    # （永远不再归零），此处 outRms 会滞留下次采样前的陈旧值乃至初值。
    # 注意：本断言对「逐块测量」的旧构建同样通过（无失败面），价值在于
    # 防止抽取机制自身的未来回归，而非修复前的红。
    for _ in range(40):
        lib.auradsp_process(h, inp, out, BLOCK)
    status = get_status(buf)
    calls_after = status.get("processCalls", 0)
    print(f"long-run: calls={calls_after} (+{calls_after - previous_calls}) "
          f"outRms={status.get('outRms')} bufRms={out_rms(out):.6f}")
    if calls_after < previous_calls + 40:
        print(f"[FAIL] long-run: processCalls advanced only {calls_after - previous_calls}")
        sys.exit(1)
    if not (RMS_MIN <= status.get("outRms", 0) <= RMS_MAX):
        print(f"[FAIL] long-run: telemetry gate stuck, outRms={status.get('outRms')}")
        sys.exit(1)
    if not (RMS_MIN <= out_rms(out) <= RMS_MAX):
        print(f"[FAIL] long-run: output buffer RMS={out_rms(out)}")
        sys.exit(1)

    if lib.auradsp_plugin_slot_unload(h, 0) != 1:
        print("[FAIL] slot_unload")
        sys.exit(1)
finally:
    lib.auradsp_destroy(h)

print("PASS  Pro-Q 4 telemetry on all five insert stages")
