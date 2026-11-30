#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_ins1_resume_fail_closed.py — 提权 resume 状态缺失必须在引导壳
源头 fail-closed（INS-1 源码契约）。

背景：bootstrapper 的 resume 分支里，resume_options.json 缺失时
旧代码只是不加 --resume-options 参数、照常启动提权向导；向导见
resumeOptions == null 便保持 InstallOptions 默认值（默认目录、
asio/vaio=true），autoStart 随即以默认选项安装——与提交宣称的
fail-closed 直接矛盾。紧邻的卸载清单分支是 fail-closed 的
（拷不进就 Fail），resume 分支应对齐：缺文件即 Fail。

断言（resume 状态拷贝块内）：
  1. 有 GetFileAttributesW(oldState …) 的缺失检查；
  2. 块内 return Fail 至少两处（缺文件 + 拷贝失败）。
向导侧第二道门由 wizard 的 app_flow_test 守（elevated 无 resume
参数必须报错、不得自动安装）。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
CPP = os.path.join(ROOT, "installer", "windows", "custom_installer",
                   "bootstrapper", "bootstrapper.cpp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


src = open(CPP, encoding="utf-8").read()
at = src.find("std::wstring oldState")
check("resume 状态拷贝块存在", at >= 0)
block = src[at:at + 900] if at >= 0 else ""
check("块内有 oldState 缺失检查（GetFileAttributesW + INVALID_FILE_ATTRIBUTES）",
      "GetFileAttributesW(oldState" in block
      and "INVALID_FILE_ATTRIBUTES" in block)
check("块内 return Fail >= 2（缺文件与拷贝失败都拦截）",
      block.count("return Fail") >= 2,
      f"实际 {block.count('return Fail')}")

print()
if FAIL:
    print("SMOKE FAIL: %d check(s) failed" % len(FAIL))
    sys.exit(1)
print("SMOKE PASS")
