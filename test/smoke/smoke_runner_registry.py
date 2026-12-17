#!/usr/bin/env python3
"""登记完整性门禁（2026-11-24 审查 F-1）：test/smoke 磁盘文件、runner 的
平台分类集与执行清单 smoke_files 三者必须对齐。

事故背景：r47/r49 的 8 条 smoke 只登记进 PLATFORM_ANY 分类、从未进
smoke_files 执行清单，自登记日起从未被任何门禁跑过（静默假绿），且在
PLATFORM_ANY 里逐字重复登记了两遍。

TST1-04（2026-12-12）扩面——原门禁自身有盲区：只查 smoke_*.py
（test_*.py 漏登不报）、不查 PLATFORM_LINUX、不要求恰属一个平台
集合（重叠时 required_platform 静默取胜、3 项无集合靠默认 any）、
非 smoke 清单条目幽灵不查、deploy_hygiene 不在 ANDROID_SMOKES。
现钉死：

1. test/smoke/ 下每个 .py 都必须在 smoke_files 里，白名单 helper 与
   明示豁免除外（豁免必须写理由，见 EXEMPT）；
2. smoke_files 每个条目（不限 smoke_ 前缀）都必须在磁盘上存在；
3. PLATFORM_ANY / PLATFORM_WINDOWS / PLATFORM_LINUX / ANDROID_SMOKES
   成员必须全部在 smoke_files 里且字面量无重复；
4. smoke_files 无重复条目；
5. 每个清单条目恰属一个平台集合（ANY/WINDOWS/LINUX 三选一，
   不许无集合靠默认、也不许重叠）；
6. ANDROID_SMOKES 必须是 PLATFORM_ANY 的子集（主机可跑的静态
   门禁，不能借 Android 分组把 Linux CI 的覆盖偷偷跳过），且
   Android 静态门（含 deploy_hygiene）必须登记进 ANDROID_SMOKES，
   否则 --android 子集漏跑。

纯源码/文件系统检查，任意平台可跑。
"""
import ast
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(
    os.path.abspath(__file__))))
RUNNER = os.path.join(ROOT, "test", "runner.py")
SMOKE_DIR = os.path.join(ROOT, "test", "smoke")

# 非门禁的共用 helper（被 smoke import，本身不执行断言）。
HELPERS = {
    "_tmpcleanup.py",    # 临时目录健壮清理
    "_skip.py",          # T11 整脚本跳过 helper（不执行断言）
    "bridge_compat.py",  # 桥旧前缀别名兼容层
    "state_source.py",   # AppModel 状态库合并读取器
}
# 明示豁免：不在执行清单内，但必须在此登记理由，不得静默漏登。
EXEMPT = {
    # TST1-25：未登记、无断言、DLL 硬编码开发机路径；登记+PLATFORM_
    # WINDOWS 或删除需裁定，裁定前明示豁免（不得假装已覆盖）。
    "test_iem_and_fabfilter.py": "TST1-25 待裁定（登记或删除）",
}
# Android 静态门全集：--android 子集必须覆盖（TST1-04）。
ANDROID_REQUIRED = {
    "smoke_android_source_table.py",
    "smoke_android_capture.py",
    "smoke_android_resource_pack.py",
    "smoke_android_runtime_base.py",
    "smoke_android_installer_contract.py",
    "smoke_android_hal_contract.py",
    "smoke_android_hal_engine_host.py",
    "smoke_android_hal_lock_model.py",
    "smoke_android_jni_geometry.py",
    "smoke_android_deploy_hygiene.py",
    # AND-01（2026-12-13）：守护进程对端鉴权 + 入库 dex 新鲜度代理。
    "smoke_android_daemon_peer_auth.py",
}
PLATFORM_SETS = ("PLATFORM_ANY", "PLATFORM_WINDOWS", "PLATFORM_LINUX")

failures = []


def check(label, ok, detail=""):
    if ok:
        print(f"  PASS {label}")
    else:
        failures.append(label)
        print(f"  FAIL {label} {detail}")


def _str_elts(node):
    return [e.value for e in node.elts if isinstance(e, ast.Constant)
            and isinstance(e.value, str)]


def main():
    tree = ast.parse(open(RUNNER, encoding="utf-8").read())
    smoke_files = None
    platform_sets = {}
    for node in ast.walk(tree):
        if not isinstance(node, ast.Assign) or not node.targets:
            continue
        name = getattr(node.targets[0], "id", "")
        if name == "smoke_files" and isinstance(node.value, ast.List):
            smoke_files = _str_elts(node.value)
        elif name in PLATFORM_SETS + ("ANDROID_SMOKES",) \
                and isinstance(node.value, ast.Set):
            platform_sets[name] = _str_elts(node.value)

    check("runner 可解析且五份清单齐全",
          smoke_files is not None
          and set(PLATFORM_SETS + ("ANDROID_SMOKES",))
          <= set(platform_sets))
    if smoke_files is None or len(platform_sets) < 4:
        return 1
    listed = set(smoke_files)
    disk = sorted(f for f in os.listdir(SMOKE_DIR) if f.endswith(".py"))

    missing = [f for f in disk
               if f not in listed and f not in HELPERS and f not in EXEMPT]
    check("磁盘 .py 全部在执行清单内（helper/明示豁免除外）",
          not missing, f"missing={missing}")
    stale_exempt = sorted((HELPERS | set(EXEMPT)) - set(disk))
    check("helper/豁免白名单无过期条目", not stale_exempt,
          f"stale={stale_exempt}")
    ghost = sorted(f for f in listed if f not in disk)
    check("执行清单全部条目在磁盘存在（不限 smoke_ 前缀）",
          not ghost, f"ghost={ghost}")
    for name, members in sorted(platform_sets.items()):
        outside = sorted(set(members) - listed)
        check(f"{name} 成员全部在执行清单内", not outside,
              f"outside={outside}")
        check(f"{name} 字面量无重复登记",
              len(members) == len(set(members)),
              f"dup={[m for m in set(members) if members.count(m) > 1]}")
    check("smoke_files 无重复条目", len(smoke_files) == len(listed),
          f"dup={[m for m in listed if smoke_files.count(m) > 1]}")

    membership = {f: [name for name in PLATFORM_SETS
                      if f in set(platform_sets[name])] for f in listed}
    no_set = sorted(f for f, sets in membership.items() if not sets)
    check("每个清单条目至少属一个平台集合（不靠默认 any）",
          not no_set, f"no_platform={no_set}")
    multi = {f: sets for f, sets in membership.items() if len(sets) > 1}
    check("每个清单条目恰属一个平台集合（不重叠）",
          not multi, f"multi={multi}")

    outside_any = sorted(set(platform_sets["ANDROID_SMOKES"])
                         - set(platform_sets["PLATFORM_ANY"]))
    check("ANDROID_SMOKES 均为 PLATFORM_ANY（不得借分组跳过 Linux CI）",
          not outside_any, f"outside={outside_any}")
    android_missing = sorted(ANDROID_REQUIRED
                             - set(platform_sets["ANDROID_SMOKES"]))
    check("Android 静态门全部登记 ANDROID_SMOKES（--android 不漏跑）",
          not android_missing, f"missing={android_missing}")

    if failures:
        print(f"smoke_runner_registry: {len(failures)} FAIL")
        return 1
    print("smoke_runner_registry: all checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
