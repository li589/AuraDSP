#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""viz_frame.py — 兼容转发（P1 重构）：实现在 tools/lib/viz_frame.py。

保留本文件的原因：`test/smoke/` 下 18 处脚本以「向上查找 tools/bin/viz_frame.py
→ 把该目录插进 sys.path → from viz_frame import VizFrame」的方式引用本模块，
且 `smoke_g7_1_viz_mirror.py` 用 KNOWN_IMPORTERS 清单钉住这些导入点。
直接删会让 18 个 smoke 同时 ImportError。

为什么用 importlib 而不是 `from viz_frame import *`：
  引用方把 tools/bin 插进 sys.path 后再 `import viz_frame`，此时模块名就是
  `viz_frame` 本身；转发文件若再写 `from viz_frame import ...`，会导回自己，
  得到「partially initialized module」循环导入。按**文件路径**加载
  tools/lib/viz_frame.py 并给一个不同的模块名，即可避开名字冲突。

迁移路径（tools 重构方案 §4 P1）：
  1. 【现在】实现移到 tools/lib/，本文件转发，引用方零改动；
  2. 【P2-b】把引用方改为 `from lib.viz_frame import`，并同步
     smoke_g7_1_viz_mirror 的 KNOWN_IMPORTERS；
  3. 【P3 之后一轮】删除本文件（业主裁定：兼容层保留到 P3 完成后一轮）。
"""
import importlib.util
import os
import sys

_IMPL = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                     "lib", "viz_frame.py")
_spec = importlib.util.spec_from_file_location("_aura_viz_frame_impl", _IMPL)
_impl = importlib.util.module_from_spec(_spec)
sys.modules["_aura_viz_frame_impl"] = _impl
_spec.loader.exec_module(_impl)

# 导出真实实现的全部公有符号，使 `from viz_frame import VizFrame` 保持原样可用。
VizFrame = _impl.VizFrame
for _n in dir(_impl):
    if not _n.startswith("_"):
        globals().setdefault(_n, getattr(_impl, _n))
del _n, _spec, _IMPL
