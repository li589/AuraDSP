#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""整脚本跳过约定（T11，2026-12-17）。

smoke 脚本只有在**整脚本没有任何断言执行**时才可跳过；退出码 2 表示
整脚本 SKIP，runner 会把它计入 SKIPPED 而不是 PASS。部分段落跳过
（其余断言照跑）仍以 0 返回。
"""
import sys

SKIP_RC = 2


def skip(message):
    """打印跳过原因并以 SKIP_RC 终止整脚本。"""
    print(message)
    raise SystemExit(SKIP_RC)
