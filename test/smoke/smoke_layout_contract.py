#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_layout_contract — tools/ 与 test/ 顶层结构契约（2026-12-12）。

为什么需要本门禁
----------------
这两个目录经过多轮整理才收敛到现在的形态（tools/ 根级 3 个文件、test/ 根级
3 个文件）。若不钉住，下一次「随手放个脚本」「临时建个目录」就会回潮，
而且这类退化**没有任何现成门禁会红**——直到某天又变成上百个散落文件。

本门禁用白名单固定：
  * 顶层**只允许**列出的条目；
  * 根级**只允许**列出的文件（不能再有散落脚本）；
  * 子目录里不允许出现 `.py`/`.ps1` 等脚本直接躺在不该有的位置。

允许的新增方式：把它加进下面的白名单**并在提交信息里说明理由**。
（这不是为了阻止演进，而是让新增成为一个「决定」，不是「顺手」。）

用法：python test/smoke/smoke_layout_contract.py
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FAILS = []


def check(ok, msg):
    print(("  PASS " if ok else "  FAIL ") + msg)
    if not ok:
        FAILS.append(msg)


# ---------------------------------------------------------------------------
# 契约定义
# ---------------------------------------------------------------------------

TOOLS_TOP_DIRS = {
    "archive",   # 历史归档（gitignore）
    "build",     # 构建与同步编排 + toolchain.ps1
    "data",      # 运行数据（gitignore）
    "gates",     # 门禁扫描器
    "gen",       # 生成器（含 uitest/）
    "lib",       # 共享模块（viz_frame、toolchain）
    "logs",      # 运行日志（gitignore）
    "probes",    # 诊断探针（含 debug/）
    "recovery",  # 恢复与急救
    "remote",    # 远程 / VM（含 agentd/）
    "tests",     # 工具自身测试
    "themes",    # 主题工具（calibration / resource_pipeline）
    "__pycache__",  # Python 字节码缓存（gitignore，允许存在）
}

TOOLS_TOP_FILES = {
    "run.py",         # 唯一对外入口
    "registry.json",  # 工具注册表
    "README.md",
}

TEST_TOP_DIRS = {
    "archive",    # 下载物归档（gitignore）
    "binaries",   # 测试二进制集中区（gitignore，含 <platform>/）
    "build",      # 编译验证临时树（gitignore）
    "data",       # 测试输入数据
    "date",       # 历史任务归档
    "fixtures",   # 微型测试插件源码
    "prebuilt",   # 第三方预置二进制
    "smoke",      # 引擎冒烟
    "ui",         # UI 自动化（含 uispec/）
    "vm",         # 虚拟机执行器
    "vst2",       # VST2 探针插件构建产物（gitignore；x64/x86/bad）
    "__pycache__",
}

TEST_TOP_FILES = {
    "runner.py",           # 唯一入口
    "engine_artifact.py",  # 测试二进制路径解析器
    "README.md",
}

# 仓库根必须存在的关键文件（散落回归的高发区）
ROOT_REQUIRED_FILES = {"toolchain.json"}
ROOT_FORBIDDEN_SCRIPTS = {"toolchain.py"}  # 已迁入 tools/lib/，不许回来


def top_entries(base: Path):
    """返回 (目录集合, 文件集合)，跳过隐藏项。"""
    dirs, files = set(), set()
    for p in base.iterdir():
        if p.name.startswith("."):
            continue
        (dirs if p.is_dir() else files).add(p.name)
    return dirs, files


def check_tree(name: str, base: Path, allow_dirs: set, allow_files: set):
    if not base.is_dir():
        check(False, f"{name}/ 目录不存在")
        return
    dirs, files = top_entries(base)

    extra_dirs = sorted(dirs - allow_dirs)
    check(not extra_dirs,
          f"{name}/ 顶层目录合契约" + (f"  多出={extra_dirs}" if extra_dirs else ""))

    extra_files = sorted(files - allow_files)
    check(not extra_files,
          f"{name}/ 顶层文件合契约" + (f"  多出={extra_files}" if extra_files else ""))

    missing = sorted(allow_files - files)
    check(not missing,
          f"{name}/ 顶层文件无缺失" + (f"  缺少={missing}" if missing else ""))


def check_root():
    """仓库根：关键文件在位、已迁走的脚本不许回来。"""
    missing = [f for f in ROOT_REQUIRED_FILES if not (ROOT / f).is_file()]
    check(not missing, "仓库根关键文件在位" + (f"  缺={missing}" if missing else ""))

    back = [f for f in ROOT_FORBIDDEN_SCRIPTS if (ROOT / f).exists()]
    check(not back,
          "已迁入 tools/lib/ 的脚本未回流到仓库根"
          + (f"  回流={back}" if back else ""))


def check_no_stray_in_lib():
    """tools/lib 只放被 import 的模块，不该出现可执行入口。"""
    lib = ROOT / "tools" / "lib"
    if not lib.is_dir():
        return
    # toolchain.py 自带 __main__ 是有意的（便于人工核对），故只检查不该出现的名字
    stray = [p.name for p in lib.glob("*")
             if p.is_file() and p.suffix in (".ps1", ".bat", ".cmd", ".sh")]
    check(not stray, "tools/lib 无 shell 脚本"
                     + (f"  意外={stray}" if stray else ""))


def main() -> int:
    print("=" * 64)
    print("  tools/ 与 test/ 顶层结构契约")
    print("=" * 64)

    check_tree("tools", ROOT / "tools", TOOLS_TOP_DIRS, TOOLS_TOP_FILES)
    check_tree("test", ROOT / "test", TEST_TOP_DIRS, TEST_TOP_FILES)
    check_root()
    check_no_stray_in_lib()

    print("=" * 64)
    if FAILS:
        print(f"smoke_layout_contract: FAIL ({len(FAILS)})")
        print("  新增顶层目录/文件是允许的，但必须同时更新本门禁的白名单，")
        print("  让新增成为一个「决定」而不是「顺手」。")
        return 1
    print("smoke_layout_contract: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
