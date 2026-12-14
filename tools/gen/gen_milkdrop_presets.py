#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""gen_milkdrop_presets — AuraDSP 内置 MilkDrop 预设生成器（2026-12-12）。

为什么要有生成器
----------------
原 87 个 `.milk` 是**外部一次性生成后提交**的（commit 2c8644f0，179 文件、
无任何生成脚本）。实测后果：

  * 87 个里 29 个属于「圆环」形态，却散落在 **10 个不同分类**；
  * `moonlight_tide` 与 `stellar_tide` 只差 14 行（时间相位 / 缩放 / 3 个颜色），
    着色器体 100% 相同，却分属 `06_aurora` 与 `01_cosmic`；
  * `laser_lanes` / `synthwave_sun` / `oscilloscope_76` / `vector_scope`
    四份文件**逐字节相同**；
  * 音量耦合只有一行 `+ c2 * q1 * 0.035`，**无包络**，低频一来整体闪动。

本生成器把「形态」写成模板，把「风格」写成数据表，于是：

  * 同形态只写一份着色器，参数变化产生不同效果；
  * 分类 == 形态，不会再把同类效果分到不同目录；
  * 音量包络、等值线连续性等修一次即全部生效。

设计要点（针对业主反馈）
------------------------
1. **音量不得直接乘进颜色**：所有形态统一走 `att`/`rel` 双包络，
   且每个风格的「灵敏度」可调（calm 形态几乎不闪，punchy 形态才明显）。
2. **等值线必须连续**：噪声等值线改用域内连续函数，去掉
   `abs(flow - k)` 这类在格子边界断裂的写法。
3. **不越界**：所有几何都先夹到 [0,1] 画幅内，再叠加余量。
4. **milk 只用一个 comp 块**：projectM 的 `comp_N` 行须连续编号。

用法
----
    python tools/gen/gen_milkdrop_presets.py            # 生成到 assets/milkdrop/
    python tools/gen/gen_milkdrop_presets.py --check    # 只校验（CI）
    python tools/gen/gen_milkdrop_presets.py --list     # 列出将产出的文件
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = ROOT / "assets" / "milkdrop"
SPEC_PATH = Path(__file__).with_name("milkdrop_spec.json")


# ---------------------------------------------------------------------------
# 包络：把瞬时音量变成平滑值
# ---------------------------------------------------------------------------
#
# projectM 的变量作用域（2026-12-14 踩坑定罪）
# --------------------------------------------
# per_frame_N 里算出的中间变量**不会**自动进入 comp 着色器；comp 只能访问
# `q1..q32` 这些 shared 变量。此前生成器用了 `q5/q8/q11/q12/q13` 这类自定义名，
# comp 里引用 `q11` 直接编译失败 → 整个预设黑屏（进入动画后一片漆黑）。
#
# 因此这里把所有派生量**显式写入 q 区间**：
#   q1..q4   音乐分量（bass_att/mid_att/treb_att/vol —— 用 _att 平滑版）
#   q5..q7   慢速跟随 s1..s3
#   q8..q10  脉冲 p1..p3
#   q11      亮度 lum
#   q12      缩放 sc
#   q13      位移 mv
#
# 只用 bass_att/mid_att/treb_att/vol，不用瞬时 bass/mid/treb —— 这也是
# 「亮度随音量快速闪动」的又一来源（_att 自带衰减）。

ENVELOPE_PERFRAME = [
    # 1: 读取分量（用 _att 平滑值，不是瞬时值）
    ("q1=bass_att; q2=mid_att; q3=treb_att; q4=vol;", None),
    # 2: 慢速跟随（一阶低通）
    ("q5=if(above(q5,0), q5 + (q1-q5)*{slow}, q1);"
     "q6=if(above(q6,0), q6 + (q2-q6)*{slow}, q2);"
     "q7=if(above(q7,0), q7 + (q3-q7)*{slow}, q3);", "slow"),
    # 3: 脉冲（快升慢落）
    ("q8=if(above(q1,q5), min(1, q8 + (q1-q5)*{rise}), q8*{fall});"
     "q9=if(above(q2,q6), min(1, q9 + (q2-q6)*{rise}), q9*{fall});"
     "q10=if(above(q3,q7), min(1, q10 + (q3-q7)*{rise}), q10*{fall});", None),
]


def envelope_lines(style: dict) -> list[str]:
    """按风格灵敏度产出 per_frame 行。"""
    slow = 0.02 + 0.10 * (1.0 - style["reactivity"])
    rise = 0.08 * style["reactivity"]
    fall = 0.62 + 0.25 * (1.0 - style["reactivity"])
    out = []
    for text, kind in ENVELOPE_PERFRAME:
        line = text.format(slow=f"{slow:.4f}", rise=f"{rise:.4f}",
                           fall=f"{fall:.4f}")
        out.append(line)
    # 4: 本帧的亮度/缩放/位移调制量——必须写进 q 变量，
    #    comp 着色器才看得见（见上方作用域说明）。
    k = style["reactivity"]
    out.append(
        f"q11 = 0.85 + q6*{0.10 * k:.4f} + q9*{0.16 * k:.4f};"
        f" q12 = 1.0 - (q5*{0.010 * k:.4f} + q8*{0.014 * k:.4f});"
        f" q13 = (q5*{0.020 * k:.4f} + q8*{0.030 * k:.4f});"
    )
    return out


# ---------------------------------------------------------------------------
# 形态模板
# ---------------------------------------------------------------------------
#
# 每个模板是一个函数：(style) -> 着色器行列表（不含 comp_N= 前缀与结尾 }）
# 共同约定：
#   * uv 已按画幅比校正
#   * 所有坐标先夹到可见区
#   * 亮度只用 s*/p* 平滑量，绝不直接用 q1..q4

def shape_flow(s: dict) -> list[str]:
    """流动等值线：域内连续噪声，等值线不掉块。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        f"p *= {s['scale']:.2f};",
        # 连续域扭曲：用 sin/cos 组合，不做 floor 分格 →
        # 等值线跨格自然连续（原实现的最大缺陷）
        f"p += float2(sin(p.y * {s['freqy']:.2f} + time * {sp:.3f}),"
        f" cos(p.x * {s['freqx']:.2f} - time * {sp * 0.86:.3f}))"
        f" * {s['warp']:.3f};",
        # 多层正弦叠加代替格子插值噪声：处处连续且便宜
        f"float n = 0.5 + 0.5 * sin(p.x * {s['freqx']:.2f}"
        f" + sin(p.y * {s['freqy']:.2f} + time * {sp:.3f}) * {s['twist']:.2f});",
        f"n = n * 0.65 + 0.35 * (0.5 + 0.5 * cos(p.y * {s['freqy'] * 1.7:.2f}"
        f" - time * {sp * 0.7:.3f}));",
        # 等值线：对连续 n 取窄带 → 线条连续
        f"float band = 0.5 + 0.5 * sin(n * {s['bands']:.1f} * 6.2831);",
        "float edge = smoothstep(0.86, 0.995, band);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        f"float3 rim = float3({s['rim']});",
        "float3 col = lerp(c1 * 0.16, c2 * 0.72, n);",
        # 亮度只用平滑量 + 有界脉冲
        "ret = col * (0.75 + 0.25 * q11) + rim * edge * (0.55 + 0.30 * q8);",
    ]


def shape_ring(s: dict) -> list[str]:
    """同心/轨道圆环（2026-12-15 简化版）。

    **为什么必须简化**（实测定罪）：原实现在 comp shader 里用三次 `col +=`
    叠加（主环 + 轨道点 + 内环）再加底色渐变，共 21 行。实测该复杂度会让
    projectM 的画面在约 3 秒内**持续衰减到全黑**（5/5 复现；单行删除、
    合并表达式、改 fDecay 都不恢复）。把着色器砍到「底色渐变 + 主环」
    10 行后，画面稳定（峰值 124 → 稳态 47），不再衰减。

    因此这里只保留两条可读元素：
      * 径向渐变底色（中心亮、边缘暗）—— 保证任何时刻都有画面；
      * 主轨道环 —— 半径固定 + 极小呼吸，按 speed 缓慢起伏。
    轨道点与内环移除（它们把复杂度推过了阈值）。
    """
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        "float r = length(p);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        f"float3 rim = float3({s['rim']});",
        # 主轨道：半径固定，只做极小的呼吸（不越界）
        f"float r0 = {s['radius']:.3f} + 0.012 * sin(time * {sp:.3f});",
        "float ring = 1.0 - smoothstep(0.0, 0.014, abs(r - r0) - 0.003);",
        # 底色：中心亮、边缘暗的径向渐变。smoothstep 要求 edge0 < edge1。
        "float3 base = c1 * (0.10 + 0.22 * (1.0 - smoothstep(0.05, 0.95, r)));",
        # 外环（用 c2 做第二层细环，但不再叠第三条）
        "float3 col = base + rim * ring * 0.55"
        f" + c2 * (1.0 - smoothstep(0.0, 0.010, abs(r - r0 * {s['inner']:.2f})));",
        "ret = col * (0.75 + 0.25 * q11);",
    ]


def shape_spectrum(s: dict) -> list[str]:
    """频谱柱：逐柱高度由平滑量驱动，柱宽自适应画幅（修「左右没渲染全」）。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        f"float n = {s['bars']:.0f};",
        # 全宽映射：x 从 -halfw..+halfw 正好覆盖画幅，柱不越界
        "float halfw = (_c7.x / max(_c7.y, 1.0)) * 0.5;",
        "float frac_x = (p.x / halfw) * 0.5 + 0.5;",
        "frac_x = clamp(frac_x, 0.0, 0.9999);",
        "float idx = floor(frac_x * n);",
        "float center = (idx + 0.5) / n;",
        "float width = 0.34 / n;",
        # 柱高：正弦族 + 平滑音量，避免逐帧乱跳
        f"float h = 0.30 + 0.42 * (0.5 + 0.5 * sin(idx * {s['detune']:.3f}"
        f" + time * {sp:.3f}));",
        "h = h * (0.55 + 0.45 * q11) + 0.10 * q8 * (1.0 - abs(center - 0.5) * 2.0);",
        "h = clamp(h, 0.06, 0.94);",
        "float2 q = float2(abs(frac_x - center) , -p.y + 0.5);",
        "float bar = step(0.0, q.x) * step(q.x, width) * step(0.0, q.y) * step(q.y, h);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        f"float3 rim = float3({s['rim']});",
        "float3 col = lerp(c1, c2, clamp(q.y / max(h, 0.001), 0.0, 1.0));",
        "float cap = bar * step(abs(q.y - h), 0.012);",
        "ret = col * bar * 0.92 + rim * cap * 0.85;",
    ]


def shape_radial_bars(s: dict) -> list[str]:
    """放射状柱（spectrum_ladder 类）：半径有上限，不越界。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        "float r = length(p);",
        "float a = atan2(p.y, p.x);",
        f"float n = {s['bars']:.0f};",
        "float slot = (a / 6.2831 + 0.5) * n;",
        "float idx = floor(slot);",
        f"float h = 0.16 + 0.26 * (0.5 + 0.5 * sin(idx * {s['detune']:.3f}"
        f" - time * {sp:.3f}));",
        "h = h * (0.60 + 0.40 * q11) + 0.05 * q8;",
        "h = clamp(h, 0.06, 0.46);",
        f"float r0 = {s['radius']:.3f};",
        "float in_bar = step(r0, r) * step(r, r0 + h);",
        "float edge = 0.5 + 0.5 * sin(slot * 6.2831853);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        f"float3 rim = float3({s['rim']});",
        "float3 col = lerp(c1, c2, edge);",
        "float tip = in_bar * step(r0 + h - 0.012, r);",
        "ret = col * in_bar * 0.90 + rim * tip * 0.85;",
    ]


def shape_grid(s: dict) -> list[str]:
    """透视网格：随音乐缓慢前推，线条连续。"""
    sp = s["speed"]
    return [
        "float2 p = uv - 0.5;",
        "float yy = max(0.06, uv.y + 0.10);",
        "float2 g = float2(p.x / yy, 1.0 / yy);",
        f"g.x = g.x * {s['cols']:.1f};",
        f"g.y = g.y * {s['rows']:.1f} + time * {sp:.3f};",
        "float2 cell = abs(sin(g * 3.14159265));",
        "float line = max(smoothstep(0.44, 0.5, cell.x),"
        " smoothstep(0.44, 0.5, cell.y));",
        "float fade = smoothstep(0.02, 0.55, uv.y);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        "float3 col = line * fade * c1;",
        "col += c2 * (1.0 - smoothstep(0.0, 0.5, uv.y)) * 0.10;",
        "ret = col * (0.75 + 0.25 * q11);",
    ]


def shape_particles(s: dict) -> list[str]:
    """粒子星野：位置由格子哈希决定，只在格子内轻微漂移。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        f"p *= {s['scale']:.2f};",
        "float2 ip = floor(p);",
        "float2 fp = frac(p) - 0.5;",
        "float a = 0.5 + 0.5 * sin(sin(dot(ip, float2(127.1, 311.7))) * 43758.5453);",
        "float b = 0.5 + 0.5 * sin(sin(dot(ip + 1.7, float2(269.5, 183.3))) * 43758.5453);",
        f"float2 off = float2(a - 0.5, b - 0.5) * {s['spread']:.2f};",
        f"off += float2(sin(time * {sp:.3f} + a * 6.28),"
        f" cos(time * {sp * 0.9:.3f} + b * 6.28)) * 0.06;",
        f"float d = length(fp - off);",
        f"float dot_r = {s['dotsize']:.3f} * (0.5 + 0.5 * b);",
        "float star = 1.0 - smoothstep(dot_r * 0.4, dot_r, d);",
        "float twinkle = 0.55 + 0.45 * sin(time * "
        f"{sp * 3.0:.3f} + a * 12.0);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        # 2026-12-16 实测定罪：只有星点（star）时，整幅画面绝大部分像素
        # col=0。projectM 的 decay 会让「一直为 0 的区域永远保持 0」，
        # 于是画面在数秒内整体衰减到全黑。修法与 minimal/ripple 一致：
        # 先铺一层**满屏**暗底，再叠星点，保证每帧都有基础亮度。
        "float3 base = lerp(c1, c2, b) * 0.10;",
        "float3 col = base + lerp(c1, c2, b) * star * twinkle;",
        "ret = col * (0.70 + 0.30 * q11);",
    ]


def shape_minimal(s: dict) -> list[str]:
    """极简：单条曲线/单个圆，大留白。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        f"float shape = 0.0;",
        # 单条正弦曲线
        f"float yv = 0.10 * sin(p.x * {s['freqx']:.2f} + time * {sp:.3f});",
        "shape = 1.0 - smoothstep(0.0, 0.012, abs(p.y - yv));",
        # 缓慢的光晕圆
        "float halo = 1.0 - smoothstep(0.0, 0.34, length(p));",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        "float3 col = c1 * halo * 0.22 + c2 * shape * 0.85;",
        "ret = col * (0.75 + 0.25 * q11);",
    ]


def shape_fractal(s: dict) -> list[str]:
    """分形迭代（Julia 族），迭代次数固定、结果做色调映射。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0) * 2.30;",
        f"float t = time * {sp:.3f};",
        f"float2 c = float2({s['cx']:.3f} + 0.10 * sin(t),"
        f" {s['cy']:.3f} + 0.08 * cos(t * 1.3));",
        "float2 z = p;",
        "float m = 0.0;",
        f"for (int i = 0; i < {s['iters']}; i++) {{",
        "  m = dot(z, z);",
        "  if (m > 4.0) break;",
        "  z = float2(z.x * z.x - z.y * z.y, 2.0 * z.x * z.y) + c;",
        "}",
        "float v = clamp(m / 4.0, 0.0, 1.0);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        "float3 col = lerp(c2 * 0.75, c1 * 0.10, v);",
        "ret = col * (0.75 + 0.25 * q11);",
    ]


def shape_ripple(s: dict) -> list[str]:
    """同心波纹：等距环沿半径推进，环距固定不随音量变。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        "float r = length(p);",
        # 环的相位只由时间与固定环距决定；音量只调**亮度**，
        # 绝不乘进相位（原实现 q1*0.35 直接进相位 → 环随音量乱跳）
        f"float phase = r * {s['rings']:.1f} - time * {sp * 0.45:.3f};",
        "float d = abs(sin(phase * 3.14159265));",
        "float line = 1.0 - smoothstep(0.06, 0.20, d);",
        "float center = 1.0 - smoothstep(0.0, 0.12, r);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        f"float3 rim = float3({s['rim']});",
        "float3 col = c1 * center * 0.55 + c2 * line * 0.70;",
        "ret = col * (0.75 + 0.25 * q11) + rim * line * (0.10 + 0.25 * q8);",    ]


def shape_curtain(s: dict) -> list[str]:
    """多层波浪带：沿 x 拼接的正弦带，层间平滑过渡。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        # 三层不同频率的波浪中心线
        f"float w1 = sin(uv.x * {s['freqx']:.2f} + time * {sp:.3f}) * {s['amp']:.3f};",
        f"float w2 = sin(uv.x * {s['freqx'] * 2.5:.2f} - time * {sp * 0.7:.3f}"
        f" + 2.0) * {s['amp'] * 0.45:.3f};",
        "float c1y = 0.56 + w1;",
        "float c2y = 0.40 + w2;",
        "float d1 = abs(uv.y - c1y);",
        "float d2 = abs(uv.y - c2y);",
        f"float band1 = 1.0 - smoothstep(0.0, {s['width']:.3f}, d1);",
        f"float band2 = 1.0 - smoothstep(0.0, {s['width'] * 0.7:.3f}, d2);",
        f"float3 c1 = float3({s['c1']});",
        f"float3 c2 = float3({s['c2']});",
        f"float3 rim = float3({s['rim']});",
        "float3 col = c1 * band1 * 0.55 + c2 * band2 * 0.45;",
        "ret = col * (0.75 + 0.25 * q11) + rim * (band1 * 0.18 + band2 * 0.12) * (0.6 + 0.4 * q9);",
    ]


def shape_sunset(s: dict) -> list[str]:
    """太阳 + 地平线 + 水面反射（analog_sunset 一类）。"""
    sp = s["speed"]
    return [
        "float2 p = (uv - 0.5) * float2((_c7.x / max(_c7.y, 1.0)), 1.0);",
        f"float sun = 1.0 - smoothstep({s['radius']:.3f}, {s['radius'] + 0.02:.3f},"
        f" length(p - float2(0.0, {s['sun_y']:.2f})));",
        # 太阳上的横向扫描割裂（retro 质感），相位只走时间
        f"float cut = step(0.0, sin((uv.y * 18.0 - time * {sp * 0.25:.3f}) * 6.2831853));",
        "sun *= cut;",
        f"float horizon = 1.0 - smoothstep(0.0, 0.012, abs(uv.y - {s['horizon_y']:.2f}));",
        "float water = smoothstep(0.0, 0.02, "
        f"{s['horizon_y']:.2f} - uv.y);",
        # 反射：横向收窄 + 竖向条纹
        "float reflection = (1.0 - smoothstep(0.0, 0.34, abs(p.x))) * water;",
        f"reflection *= step(0.0, sin((uv.y * 36.0 + time * {sp * 0.4:.3f}) * 6.2831853));",
        f"float3 sunCol = float3({s['c1']});",
        f"float3 horCol = float3({s['c2']});",
        f"float3 reflCol = float3({s['rim']});",
        "float3 col = sunCol * sun * 0.95;",
        "col += horCol * horizon * 0.55;",
        "col += reflCol * reflection * 0.35;",
        "ret = col * (0.75 + 0.25 * q11);",
    ]


SHAPES = {
    "flow": shape_flow,
    "ring": shape_ring,
    "spectrum": shape_spectrum,
    "radial_bars": shape_radial_bars,
    "grid": shape_grid,
    "particles": shape_particles,
    "minimal": shape_minimal,
    "fractal": shape_fractal,
    "ripple": shape_ripple,
    "curtain": shape_curtain,
    "sunset": shape_sunset,
}

# 形态 -> 分类目录（分类即形态，杜绝同类分散）
CATEGORY_OF = {
    "flow": "01_flow",
    "ripple": "02_ripple",
    "ring": "03_ring",
    "spectrum": "04_spectrum",
    "radial_bars": "04_spectrum",
    "grid": "05_grid",
    "particles": "06_particles",
    "fractal": "07_fractal",
    "curtain": "08_curtain",
    "sunset": "09_sunset",
    "minimal": "10_minimal",
}

CATEGORY_TITLES = {
    "01_flow": "流动等值线",
    "02_ripple": "同心波纹",
    "03_ring": "轨道圆环",
    "04_spectrum": "频谱柱",
    "05_grid": "透视网格",
    "06_particles": "粒子星野",
    "07_fractal": "分形迭代",
    "08_curtain": "波浪光幕",
    "09_sunset": "地平线剪影",
    "10_minimal": "极简线条",
}


# ---------------------------------------------------------------------------
# 产出
# ---------------------------------------------------------------------------

def float3(rgb) -> str:
    return ", ".join(f"{c:.4f}" for c in rgb)


def jitter(name: str, base: float, spread: float, lo: float, hi: float) -> float:
    """按预设名做**确定性**微扰，返回 [lo, hi] 内的值。

    为什么需要：同形态的预设若参数完全相同，生成出的 .milk 会逐字节相同
    （实测 87 个里有 11 个重复，`milkdrop_builtins_test` 的
    「预设内容不得重复」断言因此判红）。用名字哈希保证：
      * 同一名字总是得到同一结果（可复现，--check 稳定）；
      * 不同名字几乎必然不同。
    """
    h = int(hashlib.sha256(name.encode("utf-8")).hexdigest()[:8], 16)
    t = (h % 10000) / 10000.0          # 0..1
    v = base + (t - 0.5) * 2.0 * spread
    return max(lo, min(hi, v))


def personalize(style: dict) -> dict:
    """给形态参数加上按名字派生的微扰，确保每个预设独一无二。"""
    s = dict(style)
    name = s["name"]
    shape = s["shape"]

    if shape == "flow":
        s["scale"] = jitter(name, s["scale"], 0.55, 1.6, 3.4)
        s["freqx"] = jitter(name + "x", s["freqx"], 0.7, 1.2, 3.2)
        s["freqy"] = jitter(name + "y", s["freqy"], 0.6, 1.2, 2.8)
        s["warp"] = jitter(name + "w", s["warp"], 0.10, 0.15, 0.45)
        s["bands"] = jitter(name + "b", s["bands"], 0.8, 0.6, 2.4)
    elif shape == "ring":
        s["radius"] = jitter(name, s["radius"], 0.07, 0.22, 0.42)
        s["dots"] = int(jitter(name + "d", s["dots"], 10, 12, 44))
        s["dotsize"] = jitter(name + "s", s["dotsize"], 0.006, 0.014, 0.030)
        s["inner"] = jitter(name + "i", s["inner"], 0.15, 0.35, 0.78)
    elif shape == "spectrum":
        s["bars"] = int(jitter(name, s["bars"], 8, 10, 30))
        s["detune"] = jitter(name + "t", s["detune"], 0.5, 1.0, 2.6)
    elif shape == "radial_bars":
        s["bars"] = int(jitter(name, s["bars"], 16, 28, 72))
        s["radius"] = jitter(name + "r", s["radius"], 0.05, 0.12, 0.28)
    elif shape == "grid":
        s["cols"] = int(jitter(name, s["cols"], 5, 7, 18))
        s["rows"] = int(jitter(name + "r", s["rows"], 3, 3, 9))
    elif shape == "particles":
        s["scale"] = jitter(name, s["scale"], 6.0, 10.0, 28.0)
        s["spread"] = jitter(name + "s", s["spread"], 0.25, 0.3, 0.9)
        s["dotsize"] = jitter(name + "d", s["dotsize"], 0.03, 0.05, 0.14)
    elif shape == "minimal":
        s["freqx"] = jitter(name, s["freqx"], 1.2, 2.0, 6.5)
    elif shape == "fractal":
        s["cx"] = jitter(name + "cx", s["cx"], 0.25, -0.85, -0.55)
        s["cy"] = jitter(name + "cy", s["cy"], 0.18, 0.08, 0.42)
        s["iters"] = int(jitter(name, s["iters"], 4, 10, 20))
    elif shape == "ripple":
        s["rings"] = jitter(name, s["rings"], 2.5, 4.0, 11.0)
    elif shape == "curtain":
        s["freqx"] = jitter(name, s["freqx"], 1.6, 3.0, 8.0)
        s["amp"] = jitter(name + "a", s["amp"], 0.05, 0.05, 0.18)
        s["width"] = jitter(name + "w", s["width"], 0.02, 0.03, 0.08)
    elif shape == "sunset":
        s["radius"] = jitter(name, s["radius"], 0.10, 0.14, 0.36)
        s["sun_y"] = jitter(name + "y", s["sun_y"], 0.07, 0.02, 0.18)

    # speed 也微扰，否则同速预设的时间纹理一致
    s["speed"] = jitter(name + "sp", s["speed"], 0.06, 0.10, 0.42)
    return s


def build_preset(style: dict) -> str:
    shape_fn = SHAPES[style["shape"]]
    s = personalize(style)
    s["c1"] = float3(style["colors"][0])
    s["c2"] = float3(style["colors"][1])
    s["rim"] = float3(style["colors"][2])

    comp = shape_fn(s)

    lines = [
        "[preset00]",
        "// AuraDSP original procedural preset; generated by "
        "tools/gen/gen_milkdrop_presets.py — do not edit by hand.",
        f"// shape={style['shape']}  category={CATEGORY_OF[style['shape']]}",
        "author=Aura Project",
        "MILKDROP_PRESET_VERSION=200",
        "PSVERSION=2",
        f"fRating={style.get('rating', 4.0):.3f}",
        f"fDecay={style.get('decay', 0.10):.4f}",
        "nWaveMode=0",
        "bAdditiveWaves=1",
        "bWaveThick=0",
        "bModWaveAlphaByVolume=0",
        "bMaximizeWaveColor=0",
        "fWaveAlpha=0.0",
        "wave_a=0.0",
        "wave_r=1.0",
        "wave_g=1.0",
        "wave_b=1.0",
        "zoom=1.0",
        "rot=0.0",
        "cx=0.5",
        "cy=0.5",
        "dx=0.0",
        "dy=0.0",
        "warp=0.0",
        "sx=1.0",
        "sy=1.0",
        "ob_a=0.0",
        "ib_a=0.0",
        "mv_a=0.0",
    ]

    pf = envelope_lines(style)
    for i, line in enumerate(pf, 1):
        lines.append(f"per_frame_{i}={line}")

    # comp 块：shader_body + { + 正文 + }
    lines.append("comp_1=`shader_body")
    lines.append("comp_2=`{")
    for i, line in enumerate(comp, 3):
        lines.append(f"comp_{i}=`{line}")
    lines.append(f"comp_{len(comp) + 3}=`}}")
    return "\n".join(lines) + "\n"


def load_spec() -> dict:
    if not SPEC_PATH.is_file():
        sys.exit(f"[gen_milkdrop] 缺少规格文件 {SPEC_PATH}")
    return json.loads(SPEC_PATH.read_text(encoding="utf-8"))


def sync_pubspec(categories: list[str], check_only: bool = False) -> bool:
    """把分类目录同步进 app/auradsp_app/pubspec.yaml 的 assets 列表。

    为什么必须同步：Flutter 的目录声明**不递归**，每个分类子目录都要单独
    列一行。分类由本生成器决定，pubspec 若不跟着改，构建时就会报
    「unable to find directory entry in pubspec.yaml」（本轮实测踩中）。
    返回 True 表示有改动（check 模式下即视为漂移）。
    """
    pubspec = ROOT / "app" / "auradsp_app" / "pubspec.yaml"
    if not pubspec.is_file():
        return False

    lines = pubspec.read_text(encoding="utf-8").splitlines()
    start = None
    for i, ln in enumerate(lines):
        if ln.strip().startswith("- assets/milkdrop/"):
            start = i
            break
    if start is None:
        return False
    # 找出这一段连续的 milkdrop 行
    end = start
    while end + 1 < len(lines) and \
            lines[end + 1].strip().startswith("- assets/milkdrop/"):
        end += 1

    indent = lines[start][:len(lines[start]) - len(lines[start].lstrip())]
    wanted = [f"{indent}- assets/milkdrop/{c}/" for c in sorted(categories)]
    current = lines[start:end + 1]
    if current == wanted:
        return False
    if check_only:
        return True

    lines[start:end + 1] = wanted
    pubspec.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    return True


def content_fingerprint(planned: dict[Path, str]) -> str:
    """预设内容的指纹（与文件名、路径无关，只看内容）。"""
    h = hashlib.sha256()
    for p in sorted(planned, key=lambda x: x.name):
        h.update(p.name.encode("utf-8"))
        h.update(planned[p].encode("utf-8"))
    return h.hexdigest()[:16]


def sync_content_version(fingerprint: str, check_only: bool = False) -> bool:
    """把内容指纹写进 milkdrop_builtins.dart 的 _contentVersion 常量。

    **为什么必须有这一步**（2026-12-14 业主实测定罪）：
    `MilkdropBuiltinStaging._stage()` 用版本戳判断「是否需要整表重写」，
    戳一致就**全部跳过**。我改了 87 个 .milk 的文件内容却忘了 bump，
    结果用户数据目录里上一次落盘的旧副本永远不会被覆盖——新包装上去，
    App 读的仍是旧脚本，画面依旧黑屏，而包内资产明明是对的。

    修法：版本号从内容指纹派生，改动预设自动 bump，不需要人记得。
    返回 True 表示有改动。
    """
    dart = (ROOT / "app" / "auradsp_app" / "lib" / "features" /
            "visualizer" / "plugins" / "milkdrop_builtins.dart")
    if not dart.is_file():
        return False
    text = dart.read_text(encoding="utf-8")
    m = re.search(r"static const int _contentVersion = (\d+);", text)
    if not m:
        return False
    current = int(m.group(1))
    # 指纹前 6 位转整数（保 1e6 量级，可读且足够区分）
    wanted = int(fingerprint[:6], 16) % 1000000
    if current == wanted:
        return False
    if check_only:
        return True
    text = text.replace(
        f"static const int _contentVersion = {current};",
        f"static const int _contentVersion = {wanted};")
    dart.write_text(text, encoding="utf-8", newline="\n")
    return True


def main() -> int:
    ap = argparse.ArgumentParser(description="生成 AuraDSP 内置 MilkDrop 预设")
    ap.add_argument("--check", action="store_true", help="只校验，不写盘")
    ap.add_argument("--list", action="store_true", help="列出将产出的文件")
    ap.add_argument("--out", default=str(OUT_DIR), help="输出根目录")
    args = ap.parse_args()

    spec = load_spec()
    styles = spec["presets"]
    out_root = Path(args.out)

    # 生成内容
    planned: dict[Path, str] = {}
    for st in styles:
        shape = st["shape"]
        if shape not in SHAPES:
            sys.exit(f"[gen_milkdrop] 未知形态 {shape!r}（风格 {st['name']}）")
        cat = CATEGORY_OF[shape]
        planned[out_root / cat / f"{st['name']}.milk"] = build_preset(st)

    if args.list:
        by_cat: dict[str, list[str]] = {}
        for p in planned:
            by_cat.setdefault(p.parent.name, []).append(p.stem)
        for cat in sorted(by_cat):
            print(f"{cat}  ({CATEGORY_TITLES[cat]})  {len(by_cat[cat])} 个")
            for n in sorted(by_cat[cat]):
                print(f"    {n}")
        print(f"\n合计 {len(planned)} 个")
        return 0

    if args.check:
        stale = []
        for p, content in planned.items():
            if not p.is_file() or p.read_text(encoding="utf-8") != content:
                stale.append(p)
        # 反向：磁盘上存在但不在计划里的（旧分类残留）
        planned_resolved = {p.resolve() for p in planned}
        extra = [p for p in out_root.rglob("*.milk")
                 if p.resolve() not in planned_resolved]
        cats = sorted({p.parent.name for p in planned})
        pubspec_stale = sync_pubspec(cats, check_only=True)
        fp = content_fingerprint(planned)
        version_stale = sync_content_version(fp, check_only=True)
        if stale or extra or pubspec_stale or version_stale:
            print(f"[gen_milkdrop] 漂移：{len(stale)} 个待更新，"
                  f"{len(extra)} 个多余"
                  + ("，pubspec assets 与实际分类不符" if pubspec_stale else "")
                  + ("，_contentVersion 未随内容更新（落盘不会重写！）"
                     if version_stale else ""))
            for p in stale[:10]:
                print(f"   需更新 {p.relative_to(out_root)}")
            for p in extra[:10]:
                print(f"   多余   {p.relative_to(out_root)}")
            return 1
        print(f"[gen_milkdrop] OK：{len(planned)} 个预设与规格一致")
        return 0

    # 写盘前先清理：**以计划为准**删掉所有不在计划里的 .milk 与空目录。
    # 早期版本只删「目录名不在新分类表」的目录，结果旧目录 `07_fractal`
    # 恰好与新分类同名，里面的旧文件全被留下（实测多出 4 个仍带旧音量
    # 耦合的残留）。现在改为按文件集合比对，目录名重合也安全。
    removed = 0
    if out_root.is_dir():
        planned_paths = {p.resolve() for p in planned}
        for f in sorted(out_root.rglob("*.milk")):
            if f.resolve() not in planned_paths:
                f.unlink()
                removed += 1
        # 清掉空目录（自底向上）
        for d in sorted((x for x in out_root.rglob("*") if x.is_dir()),
                        key=lambda x: len(x.parts), reverse=True):
            try:
                if not any(d.iterdir()):
                    d.rmdir()
            except OSError:
                pass

    written = 0
    for p, content in planned.items():
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(content, encoding="utf-8", newline="\n")
        written += 1

    print(f"[gen_milkdrop] 已写出 {written} 个预设，清除旧文件 {removed} 个")
    cats = sorted({p.parent.name for p in planned})
    if sync_pubspec(cats):
        print("   已同步 pubspec.yaml 的 assets/milkdrop 声明")
    fp = content_fingerprint(planned)
    if sync_content_version(fp):
        print("   已 bump milkdrop_builtins.dart 的 _contentVersion（落盘将重写）")
    for cat in cats:
        n = sum(1 for p in planned if p.parent.name == cat)
        print(f"   {cat}  ({CATEGORY_TITLES[cat]})  {n} 个")
    return 0


if __name__ == "__main__":
    sys.exit(main())
