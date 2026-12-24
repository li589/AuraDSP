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
def returns_slot_client(body):
    """扫描分派退回共享（槽位）client 即违规。"""
    return "return m_remoteClient;" in body or "return m_remoteClientX86;" in body


def creates_dedicated_scan_client(body):
    """ensureScanClient 新建独立 client，并以「仅扫描」方式启动。

    RV18-ENG-13（2026-12-18）：64 位扫描宿主尊重 inproc 深扫退出口径后，
    启动参数由字面量 start(true) 变为 start(allowScanOnly)（32 位恒真）。
    契约认「以扫描专用方式启动」的语义，不再钉字面量——旧写法钉 start(true)
    自 ENG-13 起在 HEAD 上恒红。
    """
    return ("make_shared<PluginHostClient>" in body and
            ("start(true)" in body or
             ("start(allowScanOnly)" in body and
              "allowScanOnly = (bits == 32) || deepScanHostEnabled()" in body)))


check("扫描分派不再返回槽位 x64 client",
      "return m_remoteClient;" not in scan)
check("扫描分派不再返回槽位 x86 client",
      "return m_remoteClientX86;" not in scan)
check("管理头声明独立 scan client",
      "m_scanClient" in header and "m_scanClientX86" in header)
check("ensureScanClient 新建独立 client",
      creates_dedicated_scan_client(ensure))
check("ensureScanClient 按存活复用/死亡重建",
      "alive()" in ensure)

# ---- 反向自检（L-12，2026-12-19）：必须调用真判别器 ----
# 旧写法 `"return m_remoteClient;" in synthetic_shared` 是字面量自比（恒真），
# 判别器被改坏也不会红。这里用同一批函数判合成样本。
synthetic_shared = (
    "std::shared_ptr<PluginHostClient> f(const std::string&) {\n"
    "    if (bits == 64) return m_remoteClient;\n"
    "    return nullptr;\n}\n")
check("反向自检：共享槽位 client 的样本判定为违规",
      returns_slot_client(synthetic_shared))
check("反向自检：真实扫描分派不判违规",
      not returns_slot_client(scan))
synthetic_no_start = (
    "std::shared_ptr<PluginHostClient> f(int bits) {\n"
    "    auto c = std::make_shared<PluginHostClient>(arch);\n"
    "    return c;\n}\n")
check("反向自检：新建但不启动的样本判定为违规",
      not creates_dedicated_scan_client(synthetic_no_start))
synthetic_start_true = (
    "auto c = std::make_shared<PluginHostClient>(arch);\n"
    "if (!c->start(true)) return nullptr;\n")
check("反向自检：旧写法 start(true) 仍判合规（语义等价）",
      creates_dedicated_scan_client(synthetic_start_true))

print()
if FAIL:
    print("plugin scan host isolation FAILURES:", FAIL)
    sys.exit(1)
print("plugin scan host isolation: all checks passed")
