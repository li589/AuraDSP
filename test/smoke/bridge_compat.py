# -*- coding: utf-8 -*-
"""bridge_compat.py — 过渡期清理后的测试侧兼容层（仅 test/smoke 使用）。

2026-10-30 起三桥只导出 ab_*（方案 §8.4）；Python 冒烟脚本仍按旧前缀书写，
保留其历史可读性。本模块把公共面别名到 ab_*，并把旧 start 签名翻译成
ab_start(engine, params, config_json)。**产品代码不要引用本文件。**

ctypes 签名在此统一钉死（TST1-62，口径同 aurabridge.h）：无 argtypes 时
指针/size_t 参数按 C int 传参、64 位高位截断。调用方事后覆盖同名
restype/argtypes 仍可（同一函数对象），但不得再回到无签名状态。
"""
import ctypes
import json
import struct


def write_delta_ir_wav(path, rate=48000, frames=480):
    """写一枚 16-bit 立体声 delta IR（左首样本满幅、其余为 0）。

    APP1-68 空串清除回归用：FileGate 可过、加载后 `convolver.ir.frames`
    == frames；卷积即直通，不改后续电平断言（用例结束前会清掉）。
    """
    data = b"".join(
        struct.pack("<hh", 32767 if i == 0 else 0, 0) for i in range(frames))
    hdr = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVE"
    hdr += b"fmt " + struct.pack("<IHHIIHH", 16, 1, 2, rate, rate * 4, 4, 16)
    hdr += b"data" + struct.pack("<I", len(data))
    with open(path, "wb") as f:
        f.write(hdr + data)

COMMON = ("detect", "stop", "status", "set_param", "set_param_str",
          "get_param", "get_param_str", "viz_read", "test_start",
          "test_stop", "bypass")

# aurabridge.h 公共面签名：suffix -> (restype, [argtypes])
_SIGNATURES = {
    "detect": (ctypes.c_int, [ctypes.c_void_p, ctypes.c_int]),
    "stop": (ctypes.c_int, []),
    "status": (ctypes.c_int, [ctypes.c_void_p, ctypes.c_int]),
    "set_param": (ctypes.c_int,
                  [ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p]),
    "set_param_str": (ctypes.c_int,
                      [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int]),
    "get_param": (ctypes.c_int,
                  [ctypes.c_char_p, ctypes.c_int, ctypes.c_void_p]),
    "get_param_str": (ctypes.c_int,
                      [ctypes.c_char_p, ctypes.c_void_p, ctypes.c_int]),
    "viz_read": (ctypes.c_int, [ctypes.c_void_p, ctypes.c_int]),
    "test_start": (ctypes.c_int, [ctypes.c_int, ctypes.c_void_p,
                                  ctypes.c_int, ctypes.c_int, ctypes.c_int]),
    "test_stop": (ctypes.c_int, []),
    "bypass": (ctypes.c_int, [ctypes.c_int]),
    "start": (ctypes.c_int, [ctypes.c_char_p, ctypes.c_char_p,
                             ctypes.c_char_p]),
}


def _bind(mod, suffix):
    """给 mod.ab_<suffix> 钉签名并返回该函数对象。"""
    fn = getattr(mod, "ab_" + suffix)
    restype, argtypes = _SIGNATURES[suffix]
    fn.restype = restype
    fn.argtypes = list(argtypes)
    return fn


def _text(v):
    if v is None:
        return ""
    if isinstance(v, (bytes, bytearray)):
        return bytes(v).decode("utf-8", "replace")
    return str(v)


def _bytes(v):
    """start 的字符串参数归一为 bytes（c_char_p 不接受 str）。"""
    if v is None or isinstance(v, bytes):
        return v
    return _text(v).encode("utf-8")


def alias_common(mod, prefix):
    """mod.<prefix>_<suffix> = mod.ab_<suffix>（同一 ctypes 函数对象）。"""
    for suffix in COMMON:
        setattr(mod, prefix + "_" + suffix, _bind(mod, suffix))


def start_vm(mod):
    """旧 vb_start(engine, params) → ab_start(engine, params, "{}")。"""
    ab_start = _bind(mod, "start")
    return lambda engine_dll, params_json: ab_start(
        _bytes(engine_dll), _bytes(params_json), b"{}")


def start_asio(mod):
    """旧 asio_start / asio_start_ex → ab_start + config_json。

    旧 5 参入口等价 channels=2；6 参入口显式给 channels。
    """
    ab_start = _bind(mod, "start")

    def start(driver, engine_dll, params_json, buf_size=0, out_pair=0,
              channels=None):
        ch = 2 if channels is None else channels
        cfg = json.dumps({
            "driver": _text(driver),
            "bufSize": int(buf_size),
            "outPair": int(out_pair),
            "channels": int(ch),
        })
        return ab_start(_bytes(engine_dll), _bytes(params_json),
                        cfg.encode("utf-8"))

    return start


def start_vaio(mod):
    """旧 vaio_start(engine, params, endpoint_substr) → ab_start + config_json。"""
    ab_start = _bind(mod, "start")

    def start(engine_dll, params_json, endpoint_substr=b""):
        cfg = json.dumps({"endpoint": _text(endpoint_substr)})
        return ab_start(_bytes(engine_dll), _bytes(params_json),
                        cfg.encode("utf-8"))

    return start
