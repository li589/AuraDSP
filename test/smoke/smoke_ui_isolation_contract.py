#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_ui_isolation_contract.py — UI 自动化隔离/所有权源码契约（T15）。

2026-12-17 测试门禁复审 finding-2/3：
  * UI 用例必须走 ui_test_kit 的会话级隔离（独立 APPDATA/LOCALAPPDATA/TEMP、
    独立实例标题/互斥量、按 PID/Job 清理），不得再读真实 %APPDATA%、不得
    按映像名全局 taskkill/Stop-Process、不得复用用户已有窗口或按旧标题匹配；
  * 未迁移的旧脚本（chain_meter / effects_3d）必须带 AURADSP_UI_ALLOW_LEGACY
    守卫，且不得留在 runner 默认 --ui 清单里；
  * runner 必须给 UI 子进程显式传隔离 env，且不得再有“无 owner 预启动”的
    ensure_running。

本契约是**源码扫描**（跨平台可跑），运行期证据由 Windows UI 实跑提供。
附反向自检，证明扫描器不是恒绿。
"""
import ast
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
UI_DIR = os.path.join(ROOT, "test", "ui")
RUNNER = os.path.join(ROOT, "test", "runner.py")
KIT = os.path.join(UI_DIR, "ui_test_kit.py")

FAIL = []

# 独立的辅助文件：不执行 UI 断言或本身就是基建。
HELPERS = {"ui_test_kit.py", "ui_assert.py"}
# 迁移前允许保留、但必须带显式守卫且默认不在 runner 清单里的旧脚本。
LEGACY_GUARDED = {"ui_verify_chain_meter.py", "ui_verify_effects_3d.py"}

FORBIDDEN = [
    (r"taskkill[^\n]*/IM", "按映像名全局 taskkill"),
    (r"Get-Process\s+auradsp_app", "按进程名枚举/强杀 auradsp_app"),
    (r"Stop-Process[^\n]*-(Name|ProcessName)", "PowerShell 按名 Stop-Process"),
    (r"proc\.terminate\(", "Popen.terminate 无法证明优雅退出/进程所有权"),
    (r'os\.environ\.get\(\s*"APPDATA"', "直接读真实 APPDATA（应走会话数据根）"),
    (r'==\s*"AuraDSP"\s*(and|\))', "按生产标题精确匹配窗口（会复用用户实例）"),
]


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def _mask_doc_and_comments(text):
    """把模块/函数/类 docstring 与整行注释抹成空行（保留行号）。"""
    lines = text.splitlines()
    doc_lines = set()
    try:
        tree = ast.parse(text)
        for node in ast.walk(tree):
            if not isinstance(node, (ast.Module, ast.FunctionDef,
                                     ast.AsyncFunctionDef, ast.ClassDef)):
                continue
            body = getattr(node, "body", [])
            if (body and isinstance(body[0], ast.Expr)
                    and isinstance(body[0].value, ast.Constant)
                    and isinstance(body[0].value.value, str)):
                for ln in range(body[0].lineno, body[0].end_lineno + 1):
                    doc_lines.add(ln)
    except SyntaxError:
        pass
    masked = []
    for i, line in enumerate(lines, start=1):
        if i in doc_lines or line.lstrip().startswith("#"):
            masked.append("")
        else:
            masked.append(line)
    return "\n".join(masked)


def offenders(text):
    text = _mask_doc_and_comments(text)
    hits = []
    for pattern, why in FORBIDDEN:
        for m in re.finditer(pattern, text):
            line = text[:m.start()].count("\n") + 1
            hits.append(f"L{line}:{why}")
    return hits


kit = read(KIT)
runner = read(RUNNER)

# ---- kit 契约 ----
check("kit 定义运行级隔离根", "AURADSP_UI_TEST_ROOT" in kit)
check("kit 提供 child_env 构造函数", "def child_env(" in kit)
check("kit 提供会话产物快照", "def snapshot_state(" in kit)
check("kit 会话预置 closeToTray=false", "closeToTray" in kit and "False" in kit)
check("kit 校验窗口 PID 属于本进程", "window_pid(hwnd) != self.pid" in kit)
check("kit 用 Job 对象兜底清理", "AssignProcessToJobObject" in kit)
check("kit 清理只按 PID 树/Job（无 /IM）",
      not re.search(r"taskkill[^\n]*/IM", kit),
      "kit 内出现按映像名强杀")

# ---- runner 契约 ----
check("runner UI 段给子进程显式传隔离 env",
      "env=run_env" in runner and "ui_test_kit.child_env()" in runner)
check("runner 不再无 owner 预启动 UI 应用",
      "ensure_running" not in runner)
check("runner 结束时清理隔离运行根",
      "cleanup_run_root(run_root)" in runner)
for name in LEGACY_GUARDED:
    check(f"runner 默认清单不含未迁移脚本 {name}",
          f'"{name}"' not in runner, "请先迁移到 ui_test_kit 再加回清单")

# ---- 逐文件扫描 ----
disk = sorted(f for f in os.listdir(UI_DIR) if f.endswith(".py"))
untracked_ui = []
for name in disk:
    text = read(os.path.join(UI_DIR, name))
    if name in LEGACY_GUARDED:
        check(f"{name} 带 AURADSP_UI_ALLOW_LEGACY 守卫",
              "AURADSP_UI_ALLOW_LEGACY" in text and "sys.exit(2)" in text)
        continue
    hits = offenders(text)
    if hits:
        untracked_ui.append(f"{name}: " + "; ".join(hits[:4]))
    if name in HELPERS:
        continue
    if "ui_test_kit" not in text:
        untracked_ui.append(f"{name}: 未使用 ui_test_kit（无隔离/所有权）")

check("UI 用例无禁用模式且都走隔离 kit", not untracked_ui,
      " | ".join(untracked_ui[:6]))

# 迁移后的三个关键脚本必须用快照断言，不得再用 if exists 包裹关键断言
for name, tokens in {
    "ui_verify_preset_and_memory.py": ("snapshot_state()", "graceful"),
    "ui_verify_vst_and_eel.py": ("snapshot_state()", "graceful"),
    "ui_verify_plugins.py": ("snapshot_state()", "graceful"),
}.items():
    text = read(os.path.join(UI_DIR, name))
    missing = [t for t in tokens if t not in text]
    check(f"{name} 使用会话快照与退出质量断言", not missing, ", ".join(missing))

# ---- 反向自检：旧形态必须被识别 ----
synthetic = (
    'subprocess.run(["taskkill", "/F", "/IM", "auradsp_app.exe"])\n'
    'appdata = os.environ.get("APPDATA", "")\n'
    'if b.value == "AuraDSP" and user32.IsWindowVisible(hwnd):\n'
    '    pass\n')
check("反向自检：禁用模式命中", len(offenders(synthetic)) >= 3,
      repr(offenders(synthetic)))

print()
if FAIL:
    print("ui isolation contract FAILURES:", FAIL)
    sys.exit(1)
print("ui isolation contract: all checks passed")
