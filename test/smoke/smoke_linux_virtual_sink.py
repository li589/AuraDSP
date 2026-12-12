#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_linux_virtual_sink —— Linux virtual 模式的平台机制门禁（S5a）。

验证 ADR-012 D-5 virtual 模式依赖的 PulseAudio 机制本身：
null-sink 虚拟设备可加载、其 monitor 源可被 pa_simple 采集、且能采到
注入 sink 的信号。App 侧的 pa_context 加载路径（pulse_context.dart）
与采集路径（audio_in_linux.dart）由 Dart 侧 E2E 验证覆盖，本门禁守的
是「平台机制在当前 PA 服务上成立」这一层。

环境：需要 PulseAudio 服务在跑（CI J3 已起服务 + auradsp_ci sink；
本地需 XDG_RUNTIME_DIR 指向已启动服务的 runtime 目录）。
缺 pactl 或服务不可用 → 自 SKIP（exit 0 并打印 SKIP）。不污染环境：
加载的模块在结束时卸载，注入的信号只进本门禁自建的 sink。

判据：向 auradsp_gate_virtual sink 注入 440Hz 正弦 0.6s，同时从其
monitor 源采集，均方根 > 0.03（注入幅度 0.3，monitor 为直通）。
"""
import ctypes
import math
import shutil
import struct
import subprocess
import sys
import time

SINK = "auradsp_gate_virtual"
MONITOR = SINK + ".monitor"
RATE = 48000


def skip(msg):
    print(f"SKIP smoke_linux_virtual_sink: {msg}")
    sys.exit(0)


def pactl(*args):
    return subprocess.run(["pactl"] + list(args), capture_output=True,
                          text=True, errors="replace", timeout=15)


def _sink_exists():
    """精确名匹配（子串会把 auradsp_gate_virtual2 之类误判为已存在）。"""
    for line in pactl("list", "short", "sinks").stdout.splitlines():
        parts = line.split("\t")
        if len(parts) >= 2 and parts[1] == SINK:
            return True
    return False


class _GateFail(Exception):
    pass


def main():
    if shutil.which("pactl") is None:
        skip("pactl not available")
    if pactl("info").returncode != 0:
        skip("PulseAudio server not reachable")

    # 只卸自建模块（TST1-07）：sink 已存在（App/用户/上轮残留）时
    # loaded_idx 保持 None，finally 绝不按名卸载任何模块。
    loaded_idx = None
    if not _sink_exists():
        r = pactl("load-module", "module-null-sink", f"sink_name={SINK}")
        if r.returncode != 0:
            print(f"FAIL: load-module null-sink: {r.stderr.strip()}")
            return 1
        loaded_idx = r.stdout.strip()
        if not loaded_idx.isdigit():
            # 拿不到自建模块号就无法安全卸载；宁可报 FAIL 也不按名乱卸。
            print(f"FAIL: load-module 未返回模块号（{loaded_idx!r}），"
                  "无法确认自建模块身份，不按名卸载")
            return 1

    result = 1
    try:
        lib = ctypes.CDLL("libpulse-simple.so.0")

        class Spec(ctypes.Structure):
            _fields_ = [("format", ctypes.c_int32), ("rate", ctypes.c_uint32),
                        ("channels", ctypes.c_uint8)]

        class Attr(ctypes.Structure):
            _fields_ = [(n, ctypes.c_uint32) for n in
                        ("maxlength", "tlength", "prebuf", "minreq", "fragsize")]

        # 全签名（TST1-06）：句柄 64 位指针，无 argtypes 时 int 句柄截断。
        lib.pa_simple_new.restype = ctypes.c_void_p
        lib.pa_simple_new.argtypes = [
            ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p,
            ctypes.c_char_p, ctypes.POINTER(Spec), ctypes.c_void_p,
            ctypes.POINTER(Attr), ctypes.POINTER(ctypes.c_int)]
        lib.pa_simple_write.restype = ctypes.c_int
        lib.pa_simple_write.argtypes = [ctypes.c_void_p, ctypes.c_void_p,
                                        ctypes.c_size_t,
                                        ctypes.POINTER(ctypes.c_int)]
        lib.pa_simple_read.restype = ctypes.c_int
        lib.pa_simple_read.argtypes = [ctypes.c_void_p, ctypes.c_void_p,
                                       ctypes.c_size_t,
                                       ctypes.POINTER(ctypes.c_int)]
        lib.pa_simple_free.restype = None
        lib.pa_simple_free.argtypes = [ctypes.c_void_p]
        spec = Spec(5, RATE, 2)  # FLOAT32LE
        all_max = 0xFFFFFFFF
        err = ctypes.c_int(0)

        play = None
        rec = None
        captured = []
        try:
            play_attr = Attr(all_max, 2048 * 8, all_max, all_max, all_max)
            play = lib.pa_simple_new(None, b"gate-producer", 1,
                                     SINK.encode(), b"gate tone",
                                     ctypes.byref(spec), None,
                                     ctypes.byref(play_attr), ctypes.byref(err))
            if not play:
                raise _GateFail(f"pa_simple_new(playback) err={err.value}")

            rec_attr = Attr(all_max, all_max, all_max, all_max, 512 * 8)
            rec = lib.pa_simple_new(None, b"gate-capture", 2,
                                    MONITOR.encode(), b"gate capture",
                                    ctypes.byref(spec), None,
                                    ctypes.byref(rec_attr), ctypes.byref(err))
            if not rec:
                raise _GateFail(
                    f"pa_simple_new(record {MONITOR}) err={err.value}")

            block = 1024
            frames_total = int(RATE * 0.6)
            phase = 0.0

            def produce(n):
                nonlocal phase
                out = []
                for _ in range(n):
                    v = math.sin(phase) * 0.3
                    phase += 2 * math.pi * 440.0 / RATE
                    out += [v, v]
                return struct.pack(f"<{len(out)}f", *out)

            # 先注一段，再边注边采（monitor 是实时流，采集滞后于注入）。
            buf = ctypes.create_string_buffer(block * 8)
            sent = 0
            got = 0
            while got < frames_total:
                if sent < frames_total:
                    data = produce(block)
                    rc = lib.pa_simple_write(play, data, len(data),
                                             ctypes.byref(err))
                    if rc < 0:
                        raise _GateFail(f"pa_simple_write err={err.value}")
                    sent += block
                rc = lib.pa_simple_read(rec, buf, block * 8, ctypes.byref(err))
                if rc < 0:
                    raise _GateFail(f"pa_simple_read err={err.value}")
                captured.extend(struct.unpack(f"<{block * 2}f", buf.raw))
                got += block
        finally:
            # 先释放两流再卸模块（创建/读写失败路径同样走这里）。
            if rec:
                lib.pa_simple_free(rec)
            if play:
                lib.pa_simple_free(play)

        if not captured:
            raise _GateFail("captured nothing from monitor source")
        rms = math.sqrt(sum(v * v for v in captured) / len(captured))
        print(f"monitor capture: frames={len(captured) // 2} rms={rms:.4f}")
        if rms <= 0.03:
            raise _GateFail(
                f"monitor RMS too low ({rms:.4f}); injected tone "
                "did not reach the monitor source")
        print(f"PASS smoke_linux_virtual_sink (rms={rms:.3f})")
        result = 0
    except _GateFail as e:
        print(f"FAIL: {e}")
        result = 1
    finally:
        if loaded_idx is not None:
            r = pactl("unload-module", loaded_idx)
            if r.returncode != 0:
                print(f"FAIL: unload-module {loaded_idx} rc={r.returncode}: "
                      f"{r.stderr.strip()}")
                result = 1
    return result


if __name__ == "__main__":
    sys.exit(main())
