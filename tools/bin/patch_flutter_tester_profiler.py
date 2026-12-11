#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""patch_flutter_tester_profiler.py — 兼容转发（P2-b 重构）：实现在 tools/build/patch_flutter_tester_profiler.py。

业主裁定：tools/bin/ 的薄转发保留到 P3 完成后一轮（重构方案 §5），
避免尚未更新路径的外部调用方（CI / installer / 脚本）立刻断裂。

新代码请直接用统一入口：
    python tools/run.py <注册名>
或直接引用新路径 tools/build/patch_flutter_tester_profiler.py。
"""
import runpy
import sys
from pathlib import Path

_IMPL = Path(__file__).resolve().parent.parent / "build" / "patch_flutter_tester_profiler.py"
if not _IMPL.is_file():
    sys.exit(f"[tools/bin/patch_flutter_tester_profiler.py] 转发目标不存在：{_IMPL}")

# __name__ = "__main__" 保持原脚本的 main 守卫行为；sys.argv[0] 指向真实实现，
# 让脚本内部的相对路径推导（基于 __file__）与直接运行完全一致。
sys.argv[0] = str(_IMPL)
runpy.run_path(str(_IMPL), run_name="__main__")
