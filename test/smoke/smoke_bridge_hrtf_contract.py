#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W-07：Windows 三桥用户 HRIR profile 下发/重建重放契约。

两半：
  1. 源码契约：ab_hrtf_load/ab_hrtf_clear 在公共头/实现与三桥 .def 导出；
     三桥加载 auradsp_hrtf_load/auradsp_hrtf_clear 可选导出、在引擎创建/
     重建后调用 ApplyHrtfToEngine；Dart 桥管理器/控制 worker/音频 isolate
     的 HRIR 缓存与桥切换重放链路在位。
  2. 主机行为（有 C++ 编译器时）：直接编译 BridgeHrtfStore.h，验证校验、
     快照拷贝、应用到引擎成功/失败回退、清除语义。无编译器时 SKIP。
"""
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FAILS = []


def check(cond, label):
    print(("PASS " if cond else "FAIL ") + label)
    if not cond:
        FAILS.append(label)


def read(rel):
    with open(os.path.join(ROOT, rel), encoding="utf-8", errors="replace") as f:
        return f.read()


def source_invariants():
    store = read("core/desktop/windows-drivers/bridge/common/BridgeHrtfStore.h")
    check("struct HrtfStore" in store and "ApplyToEngine" in store
          and "kMaxDirections = 32" in store and "kMaxTaps = 128" in store,
          "BridgeHrtfStore 提供有界缓存与 ApplyToEngine")
    check("if (!std::isfinite(" in store and "clearFn(engine)" in store,
          "HrtfStore 校验有限值且引擎拒绝时清除半套 staging")

    header = read("core/desktop/windows-drivers/bridge/common/aurabridge.h")
    impl = read("core/desktop/windows-drivers/bridge/common/aurabridge_impl.h")
    check("AB_API int ab_hrtf_load(" in header and "AB_API int ab_hrtf_clear(void)" in header,
          "aurabridge.h 声明 ab_hrtf_load/ab_hrtf_clear")
    check("AB_OLD(_hrtf_load)" in impl and "AB_OLD(_hrtf_clear)" in impl
          and "g_abHrtfMutex" in impl,
          "aurabridge_impl.h 转发到各桥实现并串行化 HRTF 写入")

    for name, rel, def_rel, prefix in (
        ("vm", "core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp",
         "core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.def", "vb"),
        ("vaio", "core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp",
         "core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.def", "vaio"),
        ("asio", "core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp",
         "core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.def", "asio"),
    ):
        src = read(rel)
        deff = read(def_rel)
        check("ab_hrtf_load" in deff and "ab_hrtf_clear" in deff,
              f"{name}: .def 导出 ab_hrtf_load/ab_hrtf_clear")
        check('"auradsp_hrtf_load"' in src and '"auradsp_hrtf_clear"' in src,
              f"{name}: 动态探测引擎 auradsp_hrtf_load/clear（旧引擎降级）")
        check(f"int {prefix}_hrtf_load(" in src and f"int {prefix}_hrtf_clear(" in src,
              f"{name}: 实现桥前缀 hrtf_load/hrtf_clear")
        check("ApplyHrtfToEngine(" in src and src.count("ApplyHrtfToEngine(") >= 2,
              f"{name}: 引擎创建/重建后重放 HRIR（含定义至少 2 处）")
        check("g_hrtfStore.Load(" in src and "g_hrtfStore.Clear()" in src,
              f"{name}: hrtf_load/clear 维护桥内 profile 缓存")

    vm = read("core/desktop/windows-drivers/bridge/vm_bridge/VmBridge.cpp")
    check("g_hrtfStore.ApplyToEngine(e" in vm and "for (int g = 0; g < PumpCtx::kMaxGroups; ++g)" in vm,
          "vm: hrtf_load 应用到全部活组句柄")
    asio = read("core/desktop/windows-drivers/bridge/asio_bridge/AsioBridge.cpp")
    check(asio.count("ApplyHrtfToEngine(g_b.engine)") >= 2,
          "asio: 初次创建与缓冲重建两处都重放 HRIR")
    vaio = read("core/desktop/windows-drivers/bridge/vaio_bridge/VaioBridge.cpp")
    check("ApplyHrtfToEngine(g_vaio.pEngine)" in vaio,
          "vaio: 引擎创建后重放 HRIR")

    bm = read("app/auradsp_app/lib/engine/bridge_manager.dart")
    check("'ab_hrtf_load'" in bm and "'ab_hrtf_clear'" in bm
          and "int hrtfLoad(" in bm and "int hrtfClear()" in bm,
          "Dart AudioBridgeCore 绑定可选 ab_hrtf_load/clear（旧桥 -3）")
    worker = read("app/auradsp_app/lib/engine/isolate/audio_control_worker.dart")
    check("storeHrtf(" in worker and "clearStoredHrtf()" in worker
          and "applyStoredHrtfToBridge(" in worker
          and "bridge.hrtfLoad(" in worker and "bridge.hrtfClear()" in worker,
          "控制 worker 缓存 HRIR 并在桥切换/重放时下发")
    iso = read("app/auradsp_app/lib/engine/audio_isolate.dart")
    check("hrtfCountCache" in iso and "'hrtf':" in iso
          and "bridge.hrtfLoad(hrtfDirsCache!" in iso,
          "音频 isolate 缓存 HRIR 并在 worker 重放/同步回退两条路径重放")


HOST_TEST = r'''
#include <cmath>
#include <cstdio>
#include <cstring>
#include "BridgeHrtfStore.h"

static int fails = 0;
static void check(bool ok, const char* what) {
    std::printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) ++fails;
}

int main() {
    using aurabridge::HrtfStore;
    HrtfStore store;
    float dirs[4] = {0.0f, 0.0f, 90.0f, 0.0f};
    float left[32], right[32];
    for (int i = 0; i < 32; ++i) { left[i] = 0.01f * (i + 1); right[i] = -0.02f * (i + 1); }
    check(store.Load(dirs, left, right, 2, 16, 48000) == 0, "valid profile loads");
    check(store.Has(), "profile cached");

    float od[4], ol[32], orr[32];
    int c = 0, t = 0, r = 0;
    check(store.Snapshot(od, ol, orr, &c, &t, &r) && c == 2 && t == 16 && r == 48000
          && std::memcmp(dirs, od, sizeof(dirs)) == 0
          && std::memcmp(left, ol, sizeof(left)) == 0
          && std::memcmp(right, orr, sizeof(right)) == 0,
          "snapshot returns exact cached values");

    float badLeft[32]; std::memcpy(badLeft, left, sizeof(left));
    badLeft[3] = NAN;
    check(store.Load(dirs, badLeft, right, 2, 16, 48000) == -2, "NaN rejected");
    check(store.Load(dirs, left, right, 0, 16, 48000) == -2, "zero directions rejected");
    check(store.Load(dirs, left, right, 2, 4, 48000) == -2, "too few taps rejected");
    check(store.Load(dirs, left, right, 2, 16, 7000) == -2, "low rate rejected");
    check(store.Has() && store.Snapshot(od, ol, orr, &c, &t, &r) && t == 16,
          "failed load keeps previous profile");

    struct Eng { int applied; int cleared; int fail; } eng{0, 0, 0};
    auto loadOk = [](void* e, const float*, const float*, const float*, int cc, int tt, int rr) -> int {
        Eng* p = (Eng*)e;
        if (p->fail) return -5;
        p->applied = cc * 1000 + tt * 10 + (rr == 48000 ? 1 : 0);
        return 0;
    };
    auto clearFn = [](void* e) -> int { ((Eng*)e)->cleared++; return 0; };
    check(store.ApplyToEngine(&eng, loadOk, clearFn) == 1 && eng.applied == 2161,
          "ApplyToEngine loads cached profile");
    eng.fail = 1;
    check(store.ApplyToEngine(&eng, loadOk, clearFn) == -1 && eng.cleared == 1,
          "engine reject returns -1 and clears staging");
    check(store.ApplyToEngine(nullptr, loadOk, clearFn) == 0,
          "null engine is a no-op");
    store.Clear();
    check(!store.Has() && store.ApplyToEngine(&eng, loadOk, clearFn) == 0,
          "clear removes cached profile");
    std::printf("%s (fail=%d)\n", fails ? "FAILED" : "ALL PASS", fails);
    return fails ? 1 : 0;
}
'''


def host_behavior():
    compiler = None
    for name in ("g++", "clang++", "c++"):
        path = shutil.which(name)
        if path:
            compiler = path
            break
    if not compiler:
        print("SKIP 无 C++ 编译器，跳过 HrtfStore 主机行为测试")
        return
    inc = os.path.join(ROOT, "core", "desktop", "windows-drivers", "bridge", "common")
    with tempfile.TemporaryDirectory(prefix="bridge_hrtf_") as td:
        src = os.path.join(td, "host_test.cpp")
        exe = os.path.join(td, "host_test.exe" if os.name == "nt" else "host_test")
        with open(src, "w", encoding="utf-8") as f:
            f.write(HOST_TEST)
        cp = subprocess.run([compiler, "-std=c++17", "-O2", "-I", inc, src, "-o", exe],
                            capture_output=True, text=True)
        if cp.returncode != 0:
            check(False, "BridgeHrtfStore 主机夹具编译失败: " + cp.stderr.strip()[:400])
            return
        run = subprocess.run([exe], capture_output=True, text=True, timeout=30)
        print(run.stdout.strip())
        if run.returncode != 0:
            check(False, "BridgeHrtfStore 主机夹具断言失败")


def main():
    source_invariants()
    host_behavior()
    print("smoke_bridge_hrtf_contract: " + ("FAIL" if FAILS else "PASS"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
