#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_capture_auto_channels.py — 自动档统一生效值源码契约。

为何是源码契约：自动档的生效声道横跨状态层（Dart UI 进程）与
isolate 泵（音频进程内回调）的派发链，运行时复现需要真实
WASAPI 设备对与模式切换序列，批处理/CI 环境无法复现；按仓内
先例（smoke_vb_viz_merge_gate 等）钉结构。

背景/定罪（2026-12-03，user 真机实报 + 源码定罪）：管线链
自动档此前没有统一生效值真相——选项块「自动协商」文案读
channelsCount 镜像（WASAPI 链无人回写、恒停默认 2），isolate
泵按 localEngineChannels 自选宽度（实跑 7.1），状态层 min
只喂显示钳制与手动派发。显示 2 而实际 7.1、min 不驱动引擎。

user 裁定（2026-12-03，APO 式）：自动档由状态层算 eff =
min{输入实际, 输出实际} 并真正下发，选项块跑回 eff 显示，
手动值不参与自动档。

契约：
1. 状态层有 autoEffectiveChannelCount：仅自动档 + 管线
   capture/vaio 链非空，取 _capabilityChForMode 归一值。
2. _sendChCap 在自动档下把 eff 经 setInt('channels.count')
   真正下发（且按 _autoEffChSent 去重、不回写 channelsCount）。
3. 显示合成 displayChannelCount 在自动档优先 eff。
4. 设置页「自动协商」文案读 autoEffectiveChannelCount。
5. isolate 泵自动档自选宽度只对非捕获源（本地文件）成立：
   捕获源（WindowsCaptureSource）走派发宽（手动同路）。
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
FAIL = []


def check(name, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + name + (("  " + detail) if detail else ""))
    if not ok:
        FAIL.append(name)


def func_body(src, signature):
    i = src.find(signature)
    if i < 0:
        return ""
    j = src.find("{", i)
    if j < 0:
        return ""
    depth = 0
    for k in range(j, len(src)):
        c = src[k]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
    return ""


sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from state_source import state_library_source  # noqa: E402

# B3 把自动声道与管线方法拆到 state_audio_pipeline part：按 state.dart 的
# part 指令合并读取（review-83caf966 finding-6），不要求代码留在旧文件。
modes = state_library_source(ROOT / "app/auradsp_app/lib")
tab = (ROOT / "app/auradsp_app/lib/features/settings/settings_audio_tab.dart").read_text(encoding="utf-8")
iso = (ROOT / "app/auradsp_app/lib/engine/audio_isolate.dart").read_text(encoding="utf-8")

# 1. autoEffectiveChannelCount getter shape
g = func_body(modes, "int? get autoEffectiveChannelCount")
check("auto eff getter exists", bool(g))
check("auto eff gated on auto mode", "channelsCountMode != 0" in g)
check("auto eff sourced from capability", "_capabilityChForMode()" in g)
check("auto eff scoped to capture/vaio chains",
      "PipelineChain.capture" in g and "PipelineChain.vaio" in g)

# 2. _sendChCap dispatches eff in auto
s = func_body(modes, "void _sendChCap()")
check("_sendChCap dispatches auto eff",
      "autoEffectiveChannelCount" in s and "setInt('channels.count'" in s)
check("_sendChCap dedupes auto dispatch", "_autoEffChSent" in s)

# 3. display synthesis prefers eff in auto
d = func_body(modes, "int get displayChannelCount")
check("display prefers auto eff", "autoEffectiveChannelCount" in d)

# 4. settings label reads eff
check("settings label reads auto eff",
      "channelCountAutoDesc" in tab and "autoEffectiveChannelCount" in tab)

# 5. pump auto self-selection excludes capture sources
check("pump auto branch excludes capture source",
      "countMode == 0 && source is! WindowsCaptureSource" in iso)

print()
if FAIL:
    print("FAILED:", len(FAIL))
    sys.exit(1)
print("ALL PASS")
