# -*- coding: utf-8 -*-
"""smoke_vaio_channel_mode.py — AuraVAIO 桥声道模式协商契约冒烟。

验证 vaio_set_param / vaio_get_param 对 channels.countMode / channels.count 的契约：
1. 未启动引擎时的影子状态：默认 auto(0)、有效档位为合法值；
2. countMode=1（手动）后，channels.count 取 2/4/6/8 立即改变有效档位并回读一致；
3. 手动模式下非法档位（如 5）返回 -1，且不改变当前有效档位；
4. countMode=0（auto）后有效档位回到驱动环声道数；auto 下写 channels.count
   只更新手动影子，不得改变当前有效档位；
5. float / 整型两条取值路径结果一致；
6. channels.mode 写入必须同步桥内泵影子（status 的 chanMode 字段）：
   泵的截断/折叠分流只看该影子（第五十三轮定罪：vaio_set_param 曾漏接
   此参数，运行中切离散不生效、泵恒按矩阵折叠，桥重启回放镜像才自愈）。

说明：本脚本只断言真实 DLL 的对外契约。交织重映射（RemapInterleavedAudio）是
桥内部的 RT 实现，无法从 C ABI 观测，不在 Python 侧仿写自证；其正确性由
真实驱动回环（smoke_vaio_bridge.py）与人工试听保证。
"""
import ctypes
import json
import os
import sys
import time

# --- engine_artifact：测试二进制路径的唯一解析入口（T1，2026-12-12）---
# 二进制已集中到 test/binaries/<platform>/，禁止再拼 test/ 根字面路径。
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CANDS = [
    os.environ.get("AURADSP_VAIO_BRIDGE_DLL", ""),
    # 优先取最新构建产物；test/ 下的副本可能早于本次构建
    os.path.join(ROOT, "core", "desktop", "windows-drivers", "out", "Release",
                 "auravaio_bridge.dll"),
    os.path.join(ROOT, "core", "desktop", "windows-drivers", "out", "Debug",
                 "auravaio_bridge.dll"),
    EA.resolve_binary("auravaio_bridge.dll"),
]
CANDS = [p for p in CANDS if p]

_env_bridge = os.environ.get("AURADSP_VAIO_BRIDGE_DLL", "")
if _env_bridge and not os.path.isfile(_env_bridge):
    print(f"FAIL（AURADSP_VAIO_BRIDGE_DLL 指向不存在文件: {_env_bridge}）")
    sys.exit(1)
path = next((p for p in CANDS if os.path.exists(p)), None)
if not path:
    print("SKIP（auravaio_bridge.dll 不存在，未构建 windows-drivers）")
    sys.exit(0)

print(f"[SMOKE_VAIO_CHANNEL_MODE] Using bridge: {path}")

try:
    b = ctypes.CDLL(path)
except OSError as e:
    # 桥文件在位但加载失败 = 桥损坏，FAIL 而非 SKIP。
    print(f"FAIL（桥 DLL 在位但加载失败: {path}: {e}）")
    sys.exit(1)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bridge_compat import alias_common  # noqa: E402

try:
    alias_common(b, "vaio")
except AttributeError as e:
    print(f"FAIL（桥缺失导出符号，桥损坏/版本不符: {e}）")
    sys.exit(1)

b.vaio_set_param.restype = ctypes.c_int
b.vaio_set_param.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p]
b.vaio_get_param.restype = ctypes.c_int
b.vaio_get_param.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p]
b.vaio_status.restype = ctypes.c_int
b.vaio_status.argtypes = [ctypes.c_char_p, ctypes.c_int]

VALID = (2, 4, 6, 8)
fails = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + (f" ({detail})" if detail else ""))
    if not cond:
        fails.append(name)


def get_int(pid):
    v = ctypes.c_int32(-1)
    rc = b.vaio_get_param(pid, 0, ctypes.byref(v))
    return rc, v.value


def get_float(pid):
    v = ctypes.c_float(-1.0)
    rc = b.vaio_get_param(pid, 1, ctypes.byref(v))
    return rc, v.value


def set_int(pid, val):
    v = ctypes.c_int32(val)
    return b.vaio_set_param(pid, 0, ctypes.byref(v))


def set_float(pid, val):
    v = ctypes.c_float(val)
    return b.vaio_set_param(pid, 1, ctypes.byref(v))


def status_chan_mode():
    """读 vaio_status JSON 的 chanMode（桥内泵影子）；字段缺失返回 None。"""
    import json
    buf = ctypes.create_string_buffer(8192)
    rc = b.vaio_status(buf, 8192)
    if rc <= 0:
        return None
    try:
        return json.loads(buf.value.decode("utf-8")).get("chanMode")
    except Exception:
        return None


# 0. 基线：进程内新加载的桥必须是 auto 模式
check("reset to auto mode", set_int(b"channels.countMode", 0) == 0)
rc, mode = get_int(b"channels.countMode")
check("countMode readback == 0", rc == 0 and mode == 0, f"rc={rc} mode={mode}")
rc, ch = get_int(b"channels.count")
check("default channels.count is a valid tier", rc == 0 and ch in VALID, f"ch={ch}")

# 1. 手动模式：有效档位立即跟随 channels.count
check("set countMode=1", set_int(b"channels.countMode", 1) == 0)
for want in (6, 4, 8, 2):
    rc = set_int(b"channels.count", want)
    check(f"set channels.count={want}", rc == 0, f"rc={rc}")
    rc, got = get_int(b"channels.count")
    check(f"manual channels.count readback == {want}", rc == 0 and got == want, f"got={got}")

# 2. 非法档位拒绝且不改变当前有效值（上一步有效值为 2）
rc = set_int(b"channels.count", 5)
check("reject channels.count=5", rc == -1, f"rc={rc}")
rc, got = get_int(b"channels.count")
check("invalid write leaves effective tier intact", rc == 0 and got == 2, f"got={got}")

# 3. float 取值路径与整型一致
check("set channels.count=6 via float", set_float(b"channels.count", 6.0) == 0)
rc, gotf = get_float(b"channels.count")
check("float channels.count readback == 6", rc == 0 and abs(gotf - 6.0) < 1e-6, f"got={gotf}")

# 4. 回到 auto：有效档位回到驱动环声道数
check("set countMode=0", set_int(b"channels.countMode", 0) == 0)
rc, before = get_int(b"channels.count")
check("auto channels.count is a valid tier", rc == 0 and before in VALID, f"got={before}")
# auto 下写 channels.count 只更新手动影子，不得改变当前有效档位
rc = set_int(b"channels.count", 4 if before != 4 else 8)
check("auto mode accepts channels.count", rc == 0, f"rc={rc}")
rc, after = get_int(b"channels.count")
check("auto mode effective tier unchanged by manual write",
      rc == 0 and after == before, f"before={before} after={after}")

# 5. channels.mode 写入必须同步桥内泵影子（status chanMode），整型/浮点同口径
check("status chanMode defaults to 0 (matrix)", status_chan_mode() == 0,
      f"got={status_chan_mode()}")
check("set channels.mode=1 via int", set_int(b"channels.mode", 1) == 0)
check("status chanMode == 1 after int write", status_chan_mode() == 1,
      f"got={status_chan_mode()}")
check("set channels.mode=0 via float", set_float(b"channels.mode", 0.0) == 0)
check("status chanMode == 0 after float write", status_chan_mode() == 0,
      f"got={status_chan_mode()}")
check("set channels.mode=1 via float", set_float(b"channels.mode", 1.0) == 0)
check("status chanMode == 1 after float write", status_chan_mode() == 1,
      f"got={status_chan_mode()}")
check("restore channels.mode=0", set_int(b"channels.mode", 0) == 0)

# 6. 停止态 → start 回放 → RT 激活连续性（review-83caf966 finding-3）：
#    手动档位在停止态可回读还不够——启动后必须真的落到引擎 active，
#    否则"停止态配置"只是假象。活体段依赖驱动与引擎 DLL，缺失时自 SKIP。
ENG_CANDS = [
    EA.resolve_engine_lib(),
    os.path.join(ROOT, "windows", "out", "Release", "auradsp_engine.dll"),
    os.path.join(ROOT, "core", "desktop", "windows", "out", "Release",
                 "auradsp_engine.dll"),
]
eng_path = next((p for p in ENG_CANDS if os.path.exists(p)), "")

det = {}
detect_error = None
try:
    from bridge_compat import start_vaio  # noqa: E402
    b.ab_start.restype = ctypes.c_int
    b.ab_start.argtypes = [ctypes.c_char_p, ctypes.c_char_p,
                           ctypes.c_char_p]
    b.vaio_start = start_vaio(b)
    b.vaio_detect.restype = ctypes.c_int
    b.vaio_detect.argtypes = [ctypes.c_char_p, ctypes.c_int]
    b.vaio_stop.restype = ctypes.c_int
    b.vaio_stop.argtypes = []
except (ImportError, AttributeError) as e:
    # 桥/兼容层损坏：与「驱动未安装」严格区分，判 FAIL。
    detect_error = f"桥入口准备失败: {e}"
else:
    det_buf = ctypes.create_string_buffer(8192)
    rc_det = b.vaio_detect(det_buf, 8192)
    if rc_det <= 0 or rc_det > 8192:
        detect_error = f"vaio_detect rc={rc_det}"
    else:
        try:
            det = json.loads(det_buf.value[:rc_det].decode("utf-8"))
        except ValueError as e:
            detect_error = f"vaio_detect JSON 不可解析: {e}"
        else:
            if not isinstance(det, dict) or "found" not in det:
                detect_error = f"vaio_detect 结果缺 found 字段: {det!r}"

if detect_error:
    check("活体前置：桥 detect 可用", False, detect_error)
elif not det.get("found"):
    print("SKIP  停止态→start 连续性（驱动未安装，detect found=false）")
elif not eng_path:
    print("SKIP  停止态→start 连续性（驱动在位但引擎 DLL 缺失）")
else:
    check("活体前置：countMode=1 / count=6",
          set_int(b"channels.countMode", 1) == 0 and
          set_int(b"channels.count", 6) == 0)
    rc_live = b.vaio_start(eng_path.encode("utf-8"), b"", b"")
    check("活体 vaio_start rc==0", rc_live == 0, f"rc={rc_live}")
    if rc_live == 0:
        try:
            deadline = time.time() + 4.0
            got_live = None
            while time.time() < deadline:
                rc_g, got_live = get_int(b"channels.count")
                if rc_g == 0 and got_live == 6:
                    break
                time.sleep(0.1)
            check("启动后手动 6.0 落到引擎 active（不被环宽吞掉）",
                  got_live == 6, f"got={got_live}")
            check("运行中 set channels.mode=1",
                  set_int(b"channels.mode", 1) == 0)
            deadline = time.time() + 3.0
            mode_live = None
            while time.time() < deadline:
                mode_live = status_chan_mode()
                if mode_live == 1:
                    break
                time.sleep(0.1)
            check("运行中 status chanMode 跟随为 1", mode_live == 1,
                  f"got={mode_live}")
        finally:
            # 断言失败也 stop + 还原模式，不占驱动槽、不留手动档。
            set_int(b"channels.mode", 0)
            set_int(b"channels.countMode", 0)
            check("活体收尾 vaio_stop rc==0", b.vaio_stop() == 0)

if fails:
    print(f"\nFAILED {len(fails)} checks: {fails}")
    sys.exit(1)

print("\nALL VAIO CHANNEL MODE CHECKS PASSED")
sys.exit(0)
