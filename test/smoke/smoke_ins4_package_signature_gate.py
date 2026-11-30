#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_ins4_package_signature_gate.py — build_windows.ps1 -Package 直压
路径不得绕过驱动签名门（INS-4 源码契约）。

背景：-Package 路径此前只调 pack.py --mode staging（签名检查恒
warn-only）便直接 Compress-Archive 出 zip，全程无非 warn 验签——
2026-11-29 未签名包正是这条路径出的（release.py 路径有门、不受
影响）。修复口径：packkit 新增 verify 模式（对 staging 的 driver/
跑 check_driver_payload_signed(warn_only=False)），ps1 在压缩前
调用且失败即中止。

断言：
  1. modes.py 注册 verify 模式且其实现以 warn_only=False 调用
     check_driver_payload_signed；
  2. build_windows.ps1 在 Compress-Archive 之前调用 --mode verify；
  3. verify 调用与 Compress-Archive 之间有 $LASTEXITCODE 失败处理
     （调用了但不看结果等于没门）。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PS1 = os.path.join(ROOT, "tools", "windows", "build_windows.ps1")
MODES = os.path.join(ROOT, "installer", "packkit", "windows", "modes.py")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


modes = open(MODES, encoding="utf-8").read()
check("MODE_FUNCS 注册 verify 模式",
      re.search(r'"verify"\s*:\s*mode_verify', modes) is not None)
m = re.search(r"def mode_verify\(.*?(?=\ndef |\Z)", modes, re.S)
check("mode_verify 以 warn_only=False 跑签名门",
      m is not None and "check_driver_payload_signed" in m.group(0)
      and "warn_only=False" in m.group(0))

ps1 = open(PS1, encoding="utf-8").read()
verify_at = ps1.find("--mode verify")
zip_at = ps1.find("Compress-Archive")
check("ps1 存在 --mode verify 调用", verify_at >= 0)
check("verify 调用在 Compress-Archive 之前",
      verify_at >= 0 and zip_at >= 0 and verify_at < zip_at)
between = ps1[verify_at:zip_at] if 0 <= verify_at < zip_at else ""
check("verify 失败有 $LASTEXITCODE 中止处理",
      "$LASTEXITCODE" in between)

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
