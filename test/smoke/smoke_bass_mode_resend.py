#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_bass_mode_resend.py — bass.mode 同值重发不得覆写显式谐波（ENG-4）。

背景：bass.mode 是谐波配方宏（0=清零 / 1=0.35,0.5 / 2=0.7,0.7 /
3=自定义不动），由 engine_param_table.h 的 hook_bass_mode 在每次
set_param 时无条件执行——哪怕 mode 值根本没变。于是「先设 mode、
再手调 harmonics、最后某条路径同值重发 mode」会把用户显式值静默
覆写回配方。系统其余三条路径（App 会话/预设回放、APO 优先槽+依赖
重放、UI setBassMode）的口径都是「mode 先行、显式值后发最终获胜」
（P-032），引擎侧唯独不设防。

钉住的语义（2026-11-30 增量审查 ENG-4/APO-5 处置）：
  - mode 真正变化（含首次设置）→ 配方宏生效（既有行为）；
  - mode 同值重发 → hook 不得触碰 harmonics/harmonicblend；
  - mode 3（自定义）→ 任何时候不覆写（既有行为，回归守卫）。

只读回参数字段，不跑音频：hook 写的是 h->p 字段，DSP 在 process
时直读字段（dsp_psycho.cpp），字段级断言即完整口径。
"""
import ctypes
import os
import sys

# --- engine_artifact：引擎产物路径的唯一解析入口（P2，2026-12-12）---
_EA_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if _EA_DIR not in sys.path:
    sys.path.insert(0, _EA_DIR)
import engine_artifact as EA  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DLL = os.environ.get("AURADSP_DLL") or EA.require_engine_lib()

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


if not os.path.exists(DLL):
    print("SKIP（auradsp_engine.dll 不存在：%s）" % DLL)
    sys.exit(2)

dll = ctypes.CDLL(DLL)
dll.auradsp_create.restype = ctypes.c_void_p
dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
dll.auradsp_set_param.restype = ctypes.c_int
dll.auradsp_set_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_get_param.restype = ctypes.c_int
dll.auradsp_get_param.argtypes = [ctypes.c_void_p, ctypes.c_char_p,
                                  ctypes.c_void_p, ctypes.c_uint32]
dll.auradsp_destroy.argtypes = [ctypes.c_void_p]

h = dll.auradsp_create(ctypes.c_float(48000), 512)
check("引擎 create 成功", bool(h))
if not h:
    sys.exit(1)


def set_i(pid, v):
    x = ctypes.c_int32(v)
    rc = dll.auradsp_set_param(h, pid.encode(), ctypes.byref(x), 4)
    check("set %s=%d rc=0" % (pid, v), rc == 0, "rc=%d" % rc)


def set_f(pid, v):
    x = ctypes.c_float(v)
    rc = dll.auradsp_set_param(h, pid.encode(), ctypes.byref(x), 4)
    check("set %s=%s rc=0" % (pid, v), rc == 0, "rc=%d" % rc)


def get_f(pid):
    x = ctypes.c_float(0)
    rc = dll.auradsp_get_param(h, pid.encode(), ctypes.byref(x), 4)
    assert rc == 0, "get %s rc=%d" % (pid, rc)
    return x.value


def expect(pid, want, name):
    got = get_f(pid)
    check(name, abs(got - want) < 1e-6, "%s 实得 %.4f 期望 %.4f" % (pid, got, want))


# 1) 首次设 mode=1 → 配方生效。
set_i("bass.mode", 1)
expect("bass.harmonics", 0.35, "mode=1 首次设置应用配方 harmonics=0.35")
expect("bass.harmonicblend", 0.5, "mode=1 首次设置应用配方 blend=0.5")

# 2) 显式手调后同值重发 mode=1 → 显式值必须保持（ENG-4 红点）。
set_f("bass.harmonics", 0.9)
set_f("bass.harmonicblend", 0.11)
set_i("bass.mode", 1)
expect("bass.harmonics", 0.9, "同值重发 mode=1 不覆写显式 harmonics")
expect("bass.harmonicblend", 0.11, "同值重发 mode=1 不覆写显式 blend")

# 3) mode 真正变化 1→2 → 配方重新生效。
set_i("bass.mode", 2)
expect("bass.harmonics", 0.7, "mode 1→2 变化应用配方 harmonics=0.7")
expect("bass.harmonicblend", 0.7, "mode 1→2 变化应用配方 blend=0.7")

# 4) mode 3 自定义：先手调、切 3、再同值重发，任何时候不覆写。
set_f("bass.harmonics", 0.9)
set_i("bass.mode", 3)
expect("bass.harmonics", 0.9, "mode 2→3 不覆写显式 harmonics")
set_i("bass.mode", 3)
expect("bass.harmonics", 0.9, "同值重发 mode=3 不覆写显式 harmonics")

# 5) mode 3→0：配方清零 harmonics；随后手调 + 同值重发 0 仍须保持。
set_i("bass.mode", 0)
expect("bass.harmonics", 0.0, "mode 3→0 变化应用配方 harmonics=0")
set_f("bass.harmonics", 0.9)
set_i("bass.mode", 0)
expect("bass.harmonics", 0.9, "同值重发 mode=0 不覆写显式 harmonics")

dll.auradsp_destroy(h)
print("smoke_bass_mode_resend: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
