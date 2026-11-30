#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_freeverb_width_contract.py — freeverb.width 双路径口径契约（ENG-2）。

背景（H-06① 残留）：参数表与 UI 的 freeverb.width 语义域是
[0.2, 2.0]，两条混响路径的可达范围不同——
  - MC FDN 路径（dsp_mc_reverb.cpp）：全域生效，湿声 M/S 侧增益
    side*width，width>1 真加宽；
  - 立体声 vendor 路径（Progenitor2，engine_chain.cpp）：vendor 的
    width 域只有 0..1，>1 在主宽度上饱和为 1.0，仅 erefwidth 公式
    部分补偿（0.7 + 0.3*(width-1)，早期反射宽度）。
立体声真加宽已经用户裁定实施（2026-11-30，P-071）：vendor 仍按
width=1.0 渲染，stage_reverb 对混响差值（湿声贡献）的 M/S 侧分量按
真实 width 补放大，与 MC 的「只加宽湿声」语义一致；width<=1 不启用。
本 smoke 钉住双路径口径，防任一侧静默漂移：
  1. 参数表范围 [0.2, 2.0] 不变；
  2. 立体声路径入参钳制 [0.2, 2.0]（旧 0..1 钳制已除）；
  3. 立体声主宽度饱和映射与 erefwidth 补偿公式在位（vendor 侧不变）；
  4. P-071 真加宽在位：auraFvWidth 真值字段 + auraWidthSnap 快照 +
     stage_reverb 差值侧分量放大；apply_reverb 写真值、预设路径复位；
  5. MC 路径 [0.2, 2.0] 钳制 + side*width 真加宽在位。
  运行时行为由 smoke_freeverb_width_widen.py 实测钉住。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TABLE = os.path.join(ROOT, "engine", "engine_param_table.h")
CHAIN = os.path.join(ROOT, "engine", "chain", "engine_chain.cpp")
MC = os.path.join(ROOT, "engine", "dsp", "dsp_mc_reverb.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


table = open(TABLE, encoding="utf-8").read()
chain = open(CHAIN, encoding="utf-8").read()
mc = open(MC, encoding="utf-8").read()

check("参数表 freeverb.width 范围 [0.2, 2.0]",
      'PARAM_FLOAT("freeverb.width", fv_width, 0.2f, 2.0f' in table)

check("立体声路径 fv_width 钳制 [0.2, 2.0]",
      "clamp_f(h->p.fv_width.load(std::memory_order_relaxed), 0.2f, 2.0f)"
      in chain)

check("立体声主宽度饱和映射（vendor 域 0..1）在位",
      "np.width = width > 1.0f ? 1.0f : width;" in chain)

check("立体声 erefwidth 补偿公式在位",
      "np.erefwidth = width > 1.0f ? 0.7f + 0.3f * (width - 1.0f) : 0.7f;"
      in chain)

HEADER = os.path.join(ROOT, "engine", "legacy", "jdsp", "jdsp_header.h")
CTRL = os.path.join(ROOT, "engine", "legacy", "jdsp", "jdspController.c")
header = open(HEADER, encoding="utf-8").read()
ctrl = open(CTRL, encoding="utf-8").read()

check("P-071 auraFvWidth 真值字段在位",
      "float auraFvWidth;" in header)

check("P-071 auraWidthSnap 快照字段在位",
      "float *auraWidthSnap[2];" in header)

check("P-071 stage_reverb 差值加宽在位（快照 + 侧分量按 w 放大）",
      "jdsp->auraWidthSnap[0]" in ctrl and "side * w" in ctrl)

check("apply_reverb 自定义路径写 auraFvWidth 真值",
      "j->auraFvWidth = width;" in chain)

check("apply_reverb 预设路径复位 auraFvWidth=1.0",
      "j->auraFvWidth = 1.0f;" in chain)

check("MC 路径 fv_width 钳制 [0.2, 2.0]",
      "mc_clampf(h->p.fv_width.load(std::memory_order_relaxed), 0.2f, 2.0f)"
      in mc)

check("MC 路径 side*width 真加宽在位",
      "(wetv[a] - wetv[b]) * 0.5f * width" in mc)

print("smoke_freeverb_width_contract: %s" % ("FAIL" if FAIL else "PASS"))
sys.exit(1 if FAIL else 0)
