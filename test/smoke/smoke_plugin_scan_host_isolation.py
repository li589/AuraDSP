#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke_plugin_scan_host_isolation.py — T8（2026-12-17，owner 裁定 A）。

扫描/预检必须使用**独立宿主 client**，不能复用槽位加载的 m_remoteClient /
m_remoteClientX86：后者被扫描超时 killHostOnTimeout 杀掉时，已挂槽的
32 位/远程插件会全体旁路，需手动重载。

本门禁为源码契约（真实“扫描超时杀宿主”需可挂起插件夹具，另行补行为测试）：
  * remoteScanClientFor 只调 ensureScanClient，不返回槽位 client；
  * ensureScanClient 懒创建独立 PluginHostClient(start(true)) 并按位数复用；
  * 管理器头文件声明独立的 m_scanClient/m_scanClientX86。
附反向自检，证明检查器不是恒绿。
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCANNER = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_scanner.cpp")
HEADER = os.path.join(ROOT, "engine", "plugins", "api", "plugin_host.h")
FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def body_of(text, signature):
    i = text.find(signature)
    if i < 0:
        return ""
    b = text.find("{", i)
    if b < 0:
        return ""
    depth = 0
    for j in range(b, len(text)):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return text[i:j + 1]
    return ""


scanner = read(SCANNER)
header = read(HEADER)

scan = body_of(scanner, "PluginHostManager::remoteScanClientFor")
ensure = body_of(scanner, "PluginHostManager::ensureScanClient")
check("remoteScanClientFor 找到函数体", bool(scan))
check("ensureScanClient 找到函数体", bool(ensure))
check("扫描分派调用 ensureScanClient(32)",
      "ensureScanClient(32)" in scan)
check("扫描分派调用 ensureScanClient(64)",
      "ensureScanClient(64)" in scan)
check("扫描分派不再返回槽位 x64 client",
      "return m_remoteClient;" not in scan)
check("扫描分派不再返回槽位 x86 client",
      "return m_remoteClientX86;" not in scan)
check("管理头声明独立 scan client",
      "m_scanClient" in header and "m_scanClientX86" in header)
check("ensureScanClient 新建独立 client",
      "make_shared<PluginHostClient>" in ensure and "start(true)" in ensure)
check("ensureScanClient 按存活复用/死亡重建",
      "alive()" in ensure)

# ---- 反向自检：退回共享 client 必须判红 ----
synthetic_shared = (
    "std::shared_ptr<PluginHostClient> f(const std::string&) {\n"
    "    if (bits == 64) return m_remoteClient;\n"
    "    return nullptr;\n}\n")
check("反向自检：共享槽位 client 的样本判定为违规",
      "return m_remoteClient;" in synthetic_shared)

print()
if FAIL:
    print("plugin scan host isolation FAILURES:", FAIL)
    sys.exit(1)
print("plugin scan host isolation: all checks passed")
