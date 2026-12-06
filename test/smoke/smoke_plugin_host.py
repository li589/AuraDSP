# -*- coding: utf-8 -*-
"""
smoke_plugin_host.py — 验证 M1 VST3/CLAP 64位插件宿主与扫描器

测试点：
1. auradsp_plugin_scan 扫描系统标准 VST3 / CLAP 目录，返回发现的插件数；
2. auradsp_plugin_get_all 获取完整 JSON，验证元数据字段完整性；
3. 加载系统真实 VST3/CLAP 插件（例如 KV-Element-FX.vst3 或 ValhallaSupermassive.vst3）；
4. 验证 auradsp_process 音频链路在插件激活、旁路 (bypass)、卸载状态下的正确性；
5. 验证状态回读 auradsp_plugin_get_status 与延迟探测。
"""
import ctypes
import json
import os
import sys
import time

# S1 迁移（2026-11-01）：路径统一走 test/engine_artifact 解析
import os as _os, sys as _sys
_sys.path.insert(0, _os.path.dirname(_os.path.dirname(_os.path.abspath(__file__))))
from engine_artifact import engine_lib_path as _elp, REPO_ROOT as _RR  # noqa: E402
dll_path = _elp()
assert os.path.exists(dll_path), f"Engine DLL not found: {dll_path}"
dll = ctypes.CDLL(dll_path)

# ABI signatures
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
dll.auradsp_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_float), ctypes.POINTER(ctypes.c_float), ctypes.c_int]

dll.auradsp_plugin_scan.restype = ctypes.c_int
dll.auradsp_plugin_scan.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]

dll.auradsp_plugin_get_count.restype = ctypes.c_int
dll.auradsp_plugin_get_count.argtypes = [ctypes.c_void_p]

dll.auradsp_plugin_get_item.restype = ctypes.c_int
dll.auradsp_plugin_get_item.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int]

dll.auradsp_plugin_get_all.restype = ctypes.c_int
dll.auradsp_plugin_get_all.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]

dll.auradsp_plugin_load.restype = ctypes.c_int
dll.auradsp_plugin_load.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_char_p]

dll.auradsp_plugin_unload.restype = ctypes.c_int
dll.auradsp_plugin_unload.argtypes = [ctypes.c_void_p]

dll.auradsp_plugin_set_bypass.restype = ctypes.c_int
dll.auradsp_plugin_set_bypass.argtypes = [ctypes.c_void_p, ctypes.c_int]

dll.auradsp_plugin_get_bypass.restype = ctypes.c_int
dll.auradsp_plugin_get_bypass.argtypes = [ctypes.c_void_p]

dll.auradsp_plugin_get_latency.restype = ctypes.c_uint32
dll.auradsp_plugin_get_latency.argtypes = [ctypes.c_void_p]

dll.auradsp_plugin_get_status.restype = ctypes.c_int
dll.auradsp_plugin_get_status.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]

def wait_bypass_settled(handle, expected, timeout=2.0):
    """set_bypass 异步发布（df92e8be/b950f62b）：解旁路的 bypassReady 由
    控制线程异步置回；立即处理音频会把槽当成仍在旁路。门禁显式等就绪。"""
    deadline = time.time() + timeout
    while dll.auradsp_plugin_get_bypass(handle) != expected:
        if time.time() >= deadline:
            raise AssertionError(
                "bypass state did not settle to %d within %.1fs" % (expected, timeout))
        time.sleep(0.002)

print("=== [1] 创建引擎实例 ===")
h = dll.auradsp_create(48000.0, 1024)
assert h is not None, "Failed to create auradsp engine handle"

print("=== [2] 执行插件扫描 (快速扫描) ===")
count = dll.auradsp_plugin_scan(h, b"", 0)
print(f"Scanned {count} plugins")
assert count > 0, "Expected at least 1 plugin found in system directories"

buf = ctypes.create_string_buffer(65536)
len_all = dll.auradsp_plugin_get_all(h, buf, 65536)
assert len_all > 0, "Failed to get all scanned plugins json"
plugins_json = json.loads(buf.value.decode('utf-8'))
print(f"Retrieved {len(plugins_json)} plugin metadata entries:")
for i, p in enumerate(plugins_json[:5]):
    print(f"  [{i+1}] {p['name']} ({p['format']}) - {p['path']}")

# Check item lookup
item_buf = ctypes.create_string_buffer(4096)
dll.auradsp_plugin_get_item(h, 0, item_buf, 4096)
item_0 = json.loads(item_buf.value.decode('utf-8'))
assert item_0['name'] == plugins_json[0]['name']

print("=== [3] 状态初始校验 (未加载插件) ===")
status_buf = ctypes.create_string_buffer(4096)
dll.auradsp_plugin_get_status(h, status_buf, 4096)
status_init = json.loads(status_buf.value.decode('utf-8'))
assert not status_init['hasActive']
assert status_init['plugin'] is None

print("=== [4] 测试插件加载与音频处理 ===")
# Find a test plugin to load
target_plugin = None
for p in plugins_json:
    # 优先真实处理类插件（Convology/Valhalla 会改变 DC 电平，可断言输出≠输入）；
    # KV-Element-FX 空图属合法直通，仅作后备。
    if "Convology" in p['name'] or "Valhalla" in p['name']:
        target_plugin = p
        break
if not target_plugin:
    for p in plugins_json:
        if "KV-Element-FX" in p['name']:
            target_plugin = p
            break
if not target_plugin:
    target_plugin = plugins_json[0]

print(f"Attempting to load plugin: {target_plugin['name']} from {target_plugin['path']}")
load_rc = dll.auradsp_plugin_load(h, target_plugin['path'].encode('utf-8'), b"")
print(f"Load result: rc = {load_rc}")
assert load_rc == 1, f"Failed to load plugin {target_plugin['name']}"
# P-041 挂载即旁路（2026-10-28）：显式解旁路恢复本测试「加载即激活」前提。
assert dll.auradsp_plugin_set_bypass(h, 0) == 1, "un-bypass after load failed"
wait_bypass_settled(h, 0)

dll.auradsp_plugin_get_status(h, status_buf, 4096)
status_loaded = json.loads(status_buf.value.decode('utf-8'))
print(f"Active status: hasActive={status_loaded['hasActive']}, latency={status_loaded['latency']}")
assert status_loaded['hasActive'], "Expected hasActive=true after load"
assert status_loaded['plugin'] is not None

print("=== [5] 验证音频 process() 处理与直通旁路 ===")
# Feed DC 0.5 over multiple blocks and require the plugin to actually WRITE output.
# 历史回归（2026-10-19）：未显式 activateBus 时 FabFilter/Convology 类插件
# process() 恒返回 kResultOk 但从不写输出——分离缓冲路径残留毒值 -777，
# in-place 路径表现为位精确直通（与合法 passthrough 插件难以区分）。
frames = 256
blocks = 24
in_samples = [0.5] * (frames * 2)
in_arr = (ctypes.c_float * len(in_samples))(*in_samples)
out_arr = (ctypes.c_float * len(in_samples))()

expect_processing = ("Convology" in target_plugin['name'] or "Valhalla" in target_plugin['name'])
last_out = None
for _ in range(blocks):
    dll.auradsp_process(h, in_arr, out_arr, frames)
    last_out = list(out_arr)

# 毒值检测：未被写入的分离缓冲区会保留哨兵 -777
assert not any(abs(v) == 777.0 for v in last_out), \
    "output buffer was never written (poison -777 detected)"
if expect_processing:
    assert any(abs(v) > 1e-6 for v in last_out), "processing plugin produced pure silence"
    maxdiff = max(abs(v - 0.5) for v in last_out)
    print(f"Processed {blocks} x {frames} frames, DC 0.5: max|out-in| = {maxdiff:.6f}")
    assert maxdiff > 1e-3, f"plugin returned bit-exact passthrough (max|out-in|={maxdiff:.6f})"
else:
    print(f"Processed {blocks} x {frames} frames (passthrough-class plugin, "
          f"in-place output not asserted against input)")

# Bypass：必须位精确直通
dll.auradsp_plugin_set_bypass(h, 1)
wait_bypass_settled(h, 1)
assert dll.auradsp_plugin_get_bypass(h) == 1
dll.auradsp_process(h, in_arr, out_arr, frames)
print(f"Bypassed 256 frames, sample 0: out={out_arr[0]:.4f}")
assert out_arr[0] == in_arr[0] and out_arr[200] == in_arr[200], \
    "bypass must be bit-exact passthrough"

# Unbypass
dll.auradsp_plugin_set_bypass(h, 0)
wait_bypass_settled(h, 0)
assert dll.auradsp_plugin_get_bypass(h) == 0

print("=== [6] 插件卸载与销毁 ===")
unload_rc = dll.auradsp_plugin_unload(h)
assert unload_rc == 1
dll.auradsp_plugin_get_status(h, status_buf, 4096)
status_unloaded = json.loads(status_buf.value.decode('utf-8'))
assert not status_unloaded['hasActive']

dll.auradsp_destroy(h)
print("ALL TESTS PASSED: M1 VST3/CLAP Plugin Host & Scanner smoke test 100% OK!")
