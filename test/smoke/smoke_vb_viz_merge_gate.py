#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_vb_viz_merge_gate — VB 跨总线逐声道合并的跳过判据契约（源码契约）。

为何是源码契约：缺陷现场需要 Voicemeeter + 双总线真实路由 + 7.1 节目源，
CI 与开发机批处理会话都复现不了（桥在控制台会话、批处理在 session 0）。
定罪靠真机诊断日志（2026-12-02，380 行 vizdiag），修复的结构在此钉死。

背景/定罪：隔离进程把 ab_viz_channel_peaks 的跨组合并峰值并入帧电平，
旧判据是 frameSilent——只看「所选组帧」的频谱与 L/R。VB 节目走另一条
总线时所选帧常年静音，合并被整段跳过：380 个采样行里 201 行判静音、
其中 101 行合并数据明明带着真环绕信号（-13.7dB 级）仍被丢弃，主页/
可视化/I-O 页的环绕声道柱永不点亮。门控的原意只是防「整桥门控/冻结」
时桥合成的替代静音帧把旧峰值复活（r65 收口），而替代帧本就自带标记：
SilentVizEmitter 写入的 seq 带 kSyntheticVizSeqTag 高位（0xF000...）。

契约（2026-12-02 user 裁定甲案）：
  1. VizSilence.h：kSyntheticVizSeqTag == 0xF000000000000000 且
     SilentVizEmitter::Emit 的 seq 由该标记合成。
  2. VmBridge::vb_viz_read 的两条替代路径（冻结/停滞、整桥门控）都经
     g_silentViz.Emit 出帧——替代帧必带标记，无旁路。
  3. Dart FFI VizFrame.seq 为 Uint64（标记位不丢）。
  4. audio_isolate.dart 的合并门控看 seq 标记（0xF000000000000000 掩码），
     且不再以 frameSilent 作合并判据。
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FAIL = []


def check(name, ok, detail=''):
    print(('PASS' if ok else 'FAIL'), name, detail)
    if not ok:
        FAIL.append(name)


def read(rel):
    return (ROOT / rel).read_text(encoding='utf-8', errors='replace')


def func_body(src, signature):
    i = src.find(signature)
    if i < 0:
        return ''
    j = src.find('{', i)
    if j < 0:
        return ''
    depth = 0
    for k in range(j, len(src)):
        if src[k] == '{':
            depth += 1
        elif src[k] == '}':
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
    return ''


# 1. 标记常量与 Emitter 合成
viz = read('core/desktop/windows-drivers/bridge/common/VizSilence.h')
check('tag constant is 0xF000000000000000',
      'kSyntheticVizSeqTag = 0xF000000000000000ull' in viz)
emit = func_body(viz, 'int Emit(void* out, int index, int channels)')
check('SilentVizEmitter::Emit composes seq from the tag',
      'kSyntheticVizSeqTag |' in emit)

# 2. vb_viz_read 两条替代路径都经 Emitter
bridge = read('core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp')
body = func_body(bridge, 'int vb_viz_read(void* out1600, int count)')
check('vb_viz_read body found', bool(body))
check('vb_viz_read synthetic paths go through g_silentViz.Emit (>=2)',
      body.count('g_silentViz.Emit(') >= 2,
      f"count={body.count('g_silentViz.Emit(')}")
check('vb_viz_read real path reads the engine frame (vizRead)',
      'g_b.vizRead(' in body)

# 2b. 泵冻结签名必须覆盖进料槽全集（2026-12-02 二段定罪）：旧实现只折
# 主对 inL/inR，前置对静音的整段（环绕独奏段）样本恒同被误判冻结，
# peakGrp 清零 + viz 替代静音帧，逐声道显示每段只闪约 0.5s。测试文件
# 实测：L/R 口径最长 158 块连同，全口径最长仅 3 块。
pump = read('core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h')
gi = pump.find('c->sigMark[g]')
gblock = pump[max(0, gi - 1500):gi]
check('pump freeze hash folds the full feed-slot set',
      'base + feedSlots[s]' in gblock)
check('pump freeze hash no longer folds only inL/inR',
      'xa.f = inL[i]' not in gblock)

# 3. Dart FFI seq 宽度
ffi = read('app/auradsp_app/lib/engine/auradsp_ffi.dart')
m = re.search(r'@Uint64\(\)\s*\n\s*external int seq;', ffi)
check('Dart VizFrame.seq is @Uint64', m is not None)

# 4. 隔离进程合并门控
iso = read('app/auradsp_app/lib/engine/audio_isolate.dart')
check('isolate merge gate masks seq with the synthetic tag',
      '0xF000000000000000' in iso and 'frameSynthetic' in iso)
check('isolate no longer gates the merge on frameSilent',
      '!frameSilent' not in iso and 'final frameSilent' not in iso)

print()
if FAIL:
    print('vb_viz_merge_gate FAILURES:', FAIL)
    sys.exit(1)
print('vb_viz_merge_gate: all checks passed')
