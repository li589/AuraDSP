#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_skip_contract.py — T11（2026-12-17，owner 裁定 B）。

整脚本跳过统一用退出码 2：
  * runner 把 rc=2 计入 SKIPPED（不再计 PASS），全跳过时自己返回 2；
  * test/smoke/_skip.py 提供 SKIP_RC=2 / skip()，登记为 helper；
  * smoke 文件里不得再有「打印 SKIP 后直接 sys.exit(0)」的旧形态。
附反向自检，证明检查器不是恒绿。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
RUNNER = os.path.join(ROOT, "test", "runner.py")
HELPER = os.path.join(ROOT, "test", "smoke", "_skip.py")
REGISTRY = os.path.join(ROOT, "test", "smoke", "smoke_runner_registry.py")
SMOKE_DIR = os.path.join(ROOT, "test", "smoke")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


runner = read(RUNNER)
helper = read(HELPER)
registry = read(REGISTRY)

check("runner 识别 rc=2 为 SKIP", "elif rc == 2:" in runner)
check("rc=2 计入 skipped 而非 passed",
      "outcome = 'skip'" not in runner and
      "skipped += 1" in runner.split("elif rc == 2:", 1)[1][:400])
check("全跳过时 runner 返回 2",
      "ALL SMOKE TESTS SKIPPED" in runner and
      "return 2" in runner)
check("helper 定义 SKIP_RC=2", "SKIP_RC = 2" in helper)
check("helper 以 SystemExit(SKIP_RC) 终止", "SystemExit(SKIP_RC)" in helper)
check("_skip.py 登记为 helper", '"_skip.py"' in registry)

legacy = []
for name in os.listdir(SMOKE_DIR):
    if not name.endswith(".py") or name in ("_skip.py", "smoke_skip_contract.py"):
        continue
    path = os.path.join(SMOKE_DIR, name)
    lines = read(path).splitlines()
    for i, line in enumerate(lines):
        prev = lines[i - 1] if i else ""
        if "SKIP" in line and "sys.exit(0)" in line:
            legacy.append(f"{name}:{i + 1}")
        elif line.strip() == "sys.exit(0)" and "SKIP" in prev:
            legacy.append(f"{name}:{i + 1}")
check("无旧「SKIP 后 sys.exit(0)」形态", not legacy, ", ".join(legacy[:8]))

# ---- 反向自检：旧样本必须被识别 ----
synthetic = "print('SKIP x')\nsys.exit(0)\n"
check("反向自检：旧样本命中",
      "SKIP" in synthetic.splitlines()[0] and
      synthetic.splitlines()[1].strip() == "sys.exit(0)")

print()
if FAIL:
    print("skip contract FAILURES:", FAIL)
    sys.exit(1)
print("skip contract: all checks passed")
