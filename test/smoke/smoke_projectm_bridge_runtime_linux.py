#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_projectm_bridge_runtime_linux.py — projectM 桥 Linux 运行时实证（PM-LNX-1 P4）

为何是独立文件而非扩展 Windows 版：Windows 版钉的是 WGL 隐藏窗口
口径且自述「仅 Windows 有意义」；Linux 桥走 GLX 离屏上下文
（projectm_bridge.cpp 的 __linux__ 分支），需要一份在 Xvfb 或桌面
会话下实跑的活体契约。契约点与 Windows 版的核心子集对齐：

  1. has_current_gl_context 报告 GLX 平台层在位；
  2. create 成功（桥自持上下文，宿主不提供）；
  3. 喂入合法 PCM 返回 0、NaN 样本返回 -1；
  4. 渲染线程持续产帧：render_pixels 在超时内返回 0 且帧尺寸对；
  5. load_preset：合法 .milk 返回 0，损坏 .milk 返回 -3；
  6. resize 后新尺寸帧可取；destroy 返回 0。

产物经环境变量 AURADSP_PM_BRIDGE_SO 定位，未设置时回退仓库构建
产物 build/projectm-bridge-linux/auradsp_projectm_bridge.so；两者
都缺失时自 SKIP 退出 0（仓库惯例）。无 X 显示（DISPLAY 未设置）
同样 SKIP——CI J8 的 Xvfb 口径下实跑。
"""
import ctypes
import math
import os
import sys
import tempfile
import time

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


MINIMAL_MILK = """[preset00]
fRating=3.000
fGammaAdj=1.000
fDecay=0.980
fVideoEchoZoom=1.000
fVideoEchoAlpha=0.000
nVideoEchoOrientation=0
nWaveMode=0
bAdditiveWaves=0
bWaveDots=0
bWaveThick=1
bModWaveAlphaByVolume=0
bMaximizeWaveColor=1
bTexWrap=1
bDarkenCenter=0
bRedBlueStereo=0
bBrighten=0
bDarken=0
bSolarize=0
bInvert=0
fWaveAlpha=0.800
fWaveScale=1.000
fWaveSmoothing=0.750
fWaveParam=0.000
fModWaveAlphaStart=0.750
fModWaveAlphaEnd=0.950
fWarpAnimSpeed=1.000
fWarpScale=1.000
"""


def _bridge_path():
    env = os.environ.get("AURADSP_PM_BRIDGE_SO")
    if env:
        return env
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    cand = os.path.join(root, "build", "projectm-bridge-linux",
                        "auradsp_projectm_bridge.so")
    return cand if os.path.exists(cand) else None


def main():
    if not os.environ.get("DISPLAY"):
        print("SKIP: DISPLAY 未设置（需 Xvfb 或桌面会话）")
        return 2
    path = _bridge_path()
    if not path:
        print("SKIP: 未找到 auradsp_projectm_bridge.so"
              "（设 AURADSP_PM_BRIDGE_SO 或先跑 pack.sh --build）")
        return 2
    print(f"bridge: {path}")
    try:
        lib = ctypes.CDLL(path)
    except OSError:
        # 开发树形态：桥在 build/projectm-bridge-linux、libprojectM 在
        # SDK 安装目录，两件不同目录，桥的 $ORIGIN 找不到核心库。
        # 先以 RTLD_GLOBAL 预载 SDK 份再重试（bundle 形态下两件同
        # 置 lib/，不会走到这里）。
        root = os.path.abspath(os.path.join(os.path.dirname(__file__),
                                            "..", ".."))
        sdk_lib = os.path.join(root, "build", "projectm-sdk", "linux-x64",
                               "install", "lib", "libprojectM-4.so.4")
        if not os.path.exists(sdk_lib):
            raise
        ctypes.CDLL(sdk_lib, mode=ctypes.RTLD_GLOBAL)
        lib = ctypes.CDLL(path)
    V = ctypes.c_void_p
    lib.auradsp_projectm_has_current_gl_context.restype = ctypes.c_int
    lib.auradsp_projectm_has_current_gl_context.argtypes = []
    lib.auradsp_projectm_create.restype = V
    lib.auradsp_projectm_create.argtypes = [ctypes.c_int, ctypes.c_int,
                                            ctypes.c_float]
    lib.auradsp_projectm_destroy.restype = ctypes.c_int
    lib.auradsp_projectm_destroy.argtypes = [V]
    lib.auradsp_projectm_resize.restype = ctypes.c_int
    lib.auradsp_projectm_resize.argtypes = [V, ctypes.c_int, ctypes.c_int]
    lib.auradsp_projectm_feed_pcm.restype = ctypes.c_int
    lib.auradsp_projectm_feed_pcm.argtypes = [V, ctypes.POINTER(ctypes.c_float),
                                              ctypes.c_int, ctypes.c_int]
    lib.auradsp_projectm_load_preset.restype = ctypes.c_int
    lib.auradsp_projectm_load_preset.argtypes = [V, ctypes.c_char_p]
    lib.auradsp_projectm_render_pixels.restype = ctypes.c_int
    lib.auradsp_projectm_render_pixels.argtypes = [V, ctypes.POINTER(ctypes.c_ubyte)]

    check(lib.auradsp_projectm_has_current_gl_context() != 0,
          "has_current_gl_context 报告 GLX 平台层在位")

    w, h = 320, 240
    handle = lib.auradsp_projectm_create(w, h, 30.0)
    check(handle is not None, "create 成功")
    if not handle:
        print(f"FAIL: {len(FAILS)} 项失败")
        return 1

    frames = 1024
    pcm = (ctypes.c_float * (frames * 2))()
    for i in range(frames):
        s = 0.5 * math.sin(2.0 * math.pi * 440.0 * i / 48000.0)
        pcm[2 * i] = s
        pcm[2 * i + 1] = s
    rc = lib.auradsp_projectm_feed_pcm(handle, pcm, frames, 2)
    check(rc == 0, f"合法 PCM 喂入返回 0（实得 {rc}）")
    pcm[0] = float("nan")
    rc = lib.auradsp_projectm_feed_pcm(handle, pcm, frames, 2)
    check(rc == -1, f"NaN 样本返回 -1（实得 {rc}）")
    pcm[0] = 0.0

    buf = (ctypes.c_ubyte * (w * h * 4))()
    rc = -3
    deadline = time.time() + 15.0
    while time.time() < deadline:
        # 持续喂 PCM 让波形有内容可画
        lib.auradsp_projectm_feed_pcm(handle, pcm, frames, 2)
        rc = lib.auradsp_projectm_render_pixels(handle, buf)
        if rc == 0:
            break
        time.sleep(0.1)
    check(rc == 0, f"render_pixels 在超时内返回 0（实得 {rc}）")
    nonzero = sum(1 for b in buf if b != 0)
    check(nonzero > 0, f"帧内容非全零（非零字节 {nonzero}）")

    with tempfile.TemporaryDirectory() as tmp:
        good = os.path.join(tmp, "minimal.milk")
        with open(good, "w", encoding="utf-8") as f:
            f.write(MINIMAL_MILK)
        rc = lib.auradsp_projectm_load_preset(handle, good.encode("utf-8"))
        check(rc == 0, f"合法 .milk 加载返回 0（实得 {rc}）")
        cn_dir = os.path.join(tmp, "首选预设")
        os.makedirs(cn_dir, exist_ok=True)
        cn_good = os.path.join(cn_dir, "minimal.milk")
        with open(cn_good, "w", encoding="utf-8") as f:
            f.write(MINIMAL_MILK)
        rc = lib.auradsp_projectm_load_preset(handle, cn_good.encode("utf-8"))
        check(rc == 0, f"中文目录 .milk 加载返回 0（实得 {rc}）")
        bad = os.path.join(tmp, "corrupt.milk")
        with open(bad, "wb") as f:
            # 与 Windows 版同款二进制垃圾：纯文本行会被 projectM 的
            # 宽容解析器逐行忽略、误判为合法空预设（Linux 实测 rc=0），
            # 含 NUL 的二进制内容才真正触发加载失败回调。
            f.write(b"\x89PNG not a preset \x00\x01\x02" * 16)
        rc = lib.auradsp_projectm_load_preset(handle, bad.encode("utf-8"))
        check(rc == -3, f"损坏 .milk 加载返回 -3（实得 {rc}）")
        rc = lib.auradsp_projectm_load_preset(handle, good.encode("utf-8"))
        check(rc == 0, f"损坏后重新加载合法预设返回 0（实得 {rc}）")

    rc = lib.auradsp_projectm_resize(handle, 160, 120)
    check(rc == 0, f"resize 返回 0（实得 {rc}）")
    buf2 = (ctypes.c_ubyte * (160 * 120 * 4))()
    rc = -3
    deadline = time.time() + 10.0
    while time.time() < deadline:
        rc = lib.auradsp_projectm_render_pixels(handle, buf2)
        if rc == 0:
            break
        time.sleep(0.1)
    check(rc == 0, f"resize 后新尺寸帧可取（实得 {rc}）")

    rc = lib.auradsp_projectm_destroy(handle)
    check(rc == 0, f"destroy 返回 0（实得 {rc}）")

    if FAILS:
        print(f"FAIL: {len(FAILS)} 项失败")
        return 1
    print("PASS: smoke_projectm_bridge_runtime_linux 全项通过")
    return 0


if __name__ == "__main__":
    rc = main()
    sys.stdout.flush()
    # 桥的渲染线程是进程级 detached 单例，解释器退出阶段会与 GLX/
    # mesa 静态析构相撞（Linux 实测：检查全跑完后进程挂死在退出路
    # 径，须 timeout 杀）。结果已落盘打印，直接 _exit 交还退出码。
    os._exit(rc)
