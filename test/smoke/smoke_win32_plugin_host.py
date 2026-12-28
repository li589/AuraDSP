# -*- coding: utf-8 -*-
"""smoke_win32_plugin_host — Windows 插件双宿主与 32 位位桥门禁（2026-11-02）。

包含三大阶段验证：
  1. 架构与产物不变量：
     - core/desktop/windows/CMakeLists.txt 包含 plugin_host_x64 与 plugin_host_x86 目标；
     - 引擎输出目录及 test/ 目录下存在 64 位宿主 plugin_host_x64.exe 与 32 位桥宿主 plugin_host_x86.exe；
     - PE 头校验：plugin_host_x64.exe 为 0x8664 (AMD64)，plugin_host_x86.exe 为 0x14c (i386)；
  2. 32 位位桥活体全链（AURA_PLUGIN_HOST_MODE=process）：
     - 编译/就绪 32 位 CLAP 插件 probe_gain_x86.clap (IMAGE_FILE_MACHINE_I386)；
     - 通过 C ABI 调用 slot_load 加载 32 位插件；
     - 验证双宿主路由准确命中 plugin_host_x86.exe 子进程；
     - 验证 status 报告：remoteMode=true, is64Bit=false, isCompatible=true；
     - 跨位数音频处理验证：输入 0.8，经 32 位位桥（增益 0.5）后输出 0.4；
  3. 卸载与资源回收。
"""

import ctypes
import json
import os
import glob
import math
import struct
import subprocess
import sys
import tempfile
import time

TEST_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TEST_DIR)

sys.path.insert(0, TEST_DIR)
import engine_artifact  # noqa: E402

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def pe_machine(path):
    if not os.path.isfile(path):
        return 0
    with open(path, "rb") as f:
        buf = f.read(1024)
    if len(buf) < 64:
        return 0
    e_lfanew = struct.unpack_from("<I", buf, 0x3C)[0]
    if len(buf) < e_lfanew + 6:
        return 0
    return struct.unpack_from("<H", buf, e_lfanew + 4)[0]


def find_vcvarsall():
    """定位 vcvarsall.bat：环境变量 → vswhere → 常规安装 glob。
    不再硬编码某个 VS 版本/版次路径。"""
    for env in ("VCINSTALLDIR", "VSINSTALLDIR"):
        base = os.environ.get(env)
        if base:
            cand = os.path.join(base, "Auxiliary", "Build", "vcvarsall.bat")
            if os.path.isfile(cand):
                return cand
            cand = os.path.join(base, "VC", "Auxiliary", "Build",
                                "vcvarsall.bat")
            if os.path.isfile(cand):
                return cand
    vswhere = os.path.join(
        os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"),
        "Microsoft Visual Studio", "Installer", "vswhere.exe")
    if os.path.isfile(vswhere):
        try:
            r = subprocess.run(
                [vswhere, "-latest", "-products", "*",
                 "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
                 "-property", "installationPath"],
                capture_output=True, text=True, encoding="utf-8",
                errors="replace", timeout=30)
            for line in (r.stdout or "").splitlines():
                cand = os.path.join(line.strip(), "VC", "Auxiliary",
                                    "Build", "vcvarsall.bat")
                if os.path.isfile(cand):
                    return cand
        except (OSError, subprocess.SubprocessError):
            pass
    for pat in (r"C:\Program Files\Microsoft Visual Studio\*\*\VC\Auxiliary\Build\vcvarsall.bat",
                r"C:\Program Files (x86)\Microsoft Visual Studio\*\*\VC\Auxiliary\Build\vcvarsall.bat"):
        hits = sorted(glob.glob(pat))
        if hits:
            return hits[-1]
    return None


def get_status(dll, h, slot):
    buf = ctypes.create_string_buffer(65536)
    rc = dll.auradsp_plugin_slot_get_status(h, slot, buf, 65536)
    check(rc > 0 and rc <= 65536, f"slot {slot} get_status rc={rc}")
    if rc <= 0 or rc > 65536:
        return {}
    try:
        return json.loads(buf.value[:rc].decode("utf-8"))
    except ValueError as e:
        check(False, f"slot {slot} get_status bad JSON: {e}")
        return {}


def test_invariants():
    print("=== [1] 双宿主源码与构建不变量 ===")
    cmake_path = os.path.join(ROOT, "core", "desktop", "windows", "CMakeLists.txt")
    with open(cmake_path, encoding="utf-8") as f:
        cmake = f.read()
    check("plugin_host_x64" in cmake, "CMakeLists.txt 包含 plugin_host_x64 目标")
    check("plugin_host_x86" in cmake, "CMakeLists.txt 包含 plugin_host_x86 目标")
    check("plugin_host_arm64" in cmake, "CMakeLists.txt 包含 plugin_host_arm64 目标")
    check("auradsp_test_vst3" in cmake and "ProbeVST3" in cmake,
          "CMakeLists.txt 包含自建 VST3 探针目标 auradsp_test_vst3")

    client_cpp = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "host", "plugin_host_client.cpp")
    with open(client_cpp, encoding="utf-8") as f:
        client = f.read()
    check("plugin_host_x86.exe" in client and "plugin_host_x64.exe" in client,
          "plugin_host_client.cpp 包含 x86 与 x64 宿主路径分派")
    check("plugin_host_arm64.exe" in client,
          "plugin_host_client.cpp 包含 ARM64 宿主路径分派")
    shared_cpp = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "host", "plugin_shared_region.cpp")
    with open(shared_cpp, encoding="utf-8") as f:
        shared = f.read()
    check("ERROR_ALREADY_EXISTS" in shared and "hostPid.store(0" in shared,
          "PLG-14 Win32 共享区已存在失败关闭并重置宿主状态")
    check("hostPid.load" in client,
          "PLG-14 客户端 Hello 后核对共享头 hostPid")
    check(r'dir + L"\\..\\"' not in client,
          "PLG-15 Win32 宿主 exe 定位不含 .. 父目录候选")

    scanner_cpp = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_scanner.cpp")
    with open(scanner_cpp, encoding="utf-8") as f:
        scanner = f.read()
    check("remoteClientFor" in scanner, "plugin_scanner.cpp 包含 remoteClientFor 位数路由")

    engine_out = os.path.join(ROOT, "core", "desktop", "windows", "out", "Release")
    h64 = os.path.join(engine_out, "plugin_host_x64.exe")
    h86 = os.path.join(engine_out, "plugin_host_x86.exe")
    check(os.path.isfile(h64), f"64 位宿主已就绪: {h64}")
    check(os.path.isfile(h86), f"32 位桥宿主已就绪: {h86}")

    m64 = pe_machine(h64)
    m86 = pe_machine(h86)
    check(m64 == 0x8664, f"plugin_host_x64.exe 是 AMD64 PE (0x{m64:x})")
    check(m86 == 0x14c, f"plugin_host_x86.exe 是 i386 PE (0x{m86:x})")

    # PLG-57：ARM64 宿主在 x64 构建机上是可选产物（需 VS ARM64 工具链）；
    # 在位时必须确为 ARM64 PE，缺失不判红。
    harm64 = os.path.join(engine_out, "plugin_host_arm64.exe")
    if os.path.isfile(harm64):
        m_arm64 = pe_machine(harm64)
        check(m_arm64 == 0xAA64,
              f"plugin_host_arm64.exe 是 ARM64 PE (0x{m_arm64:x})")
    else:
        print(f"  INFO: plugin_host_arm64.exe 未构建（可选产物）: {harm64}")


def test_32bit_bridge():
    print("\n=== [2] 32 位位桥活体全链测试 ===")
    lib_path = engine_artifact.engine_lib_path()
    if not os.path.isfile(lib_path):
        print(f"  SKIP: 引擎动态库未就绪: {lib_path}")
        return "skip"

    # 32 位 probe 每次现编进临时目录：不复用仓库内陈旧产物
    # （源码变更后旧 .clap 仍被测）、不把产物/中间文件写进仓库。
    with tempfile.TemporaryDirectory(prefix="auradsp_win32_probe_",
                                     ignore_cleanup_errors=True) as tmp:
        return _test_32bit_bridge(lib_path, tmp)


def _test_32bit_bridge(lib_path, tmp):
    clap_path = os.path.join(tmp, "probe_gain_x86.clap")
    src_c = os.path.join(TEST_DIR, "smoke", "probe_gain.c")
    vcvars = find_vcvarsall()
    check(vcvars is not None,
          "定位 vcvarsall.bat（env/vswhere/glob，不硬编码 VS 版次）")
    if not vcvars:
        return "fail"
    # /utf-8 不能省（2026-12-13）：probe_gain.c 是 UTF-8、带中文注释。MSVC 在
    # CP936 机器上按本地代码页读它，行尾多字节字符的末字节被当成双字节首
    # 字节，把下一行并进注释——第 6 行注释就这样吞掉了紧随的
    # #include <clap/clap.h>，编译报 probe_gain.c(174) C2513（行号也因前面
    # 被吞的行而错位）。工程内的目标由 CMake 统一给 /utf-8，这条现场编译
    # 漏了。
    cmd = (
        f'cmd /c ""{vcvars}" x86 >nul && '
        f'cl /nologo /utf-8 /LD /O2 /I "{os.path.join(ROOT, "vendor", "plugin-api")}" '
        f'"{src_c}" /Fo:"{os.path.join(tmp, "probe_gain.obj")}" '
        f'/link /OUT:"{clap_path}" /IMPLIB:"{os.path.join(tmp, "probe_gain.lib")}"'
        f'"'
    )
    try:
        r = subprocess.run(cmd, shell=True, capture_output=True,
                           text=True, encoding="utf-8", errors="replace",
                           timeout=300, cwd=tmp)
    except subprocess.TimeoutExpired:
        check(False, "32 位 probe 编译超时")
        return "fail"
    check(r.returncode == 0 and os.path.isfile(clap_path),
          "probe_gain_x86.clap 现场编译成功"
          + ("" if r.returncode == 0
             else f"（rc={r.returncode} {(r.stdout or '')[-300:]!r}）"))
    if r.returncode != 0 or not os.path.isfile(clap_path):
        return "fail"
    m_clap = pe_machine(clap_path)
    check(m_clap == 0x14c, f"probe_gain_x86.clap 是 32 位 i386 二进制 (0x{m_clap:x})")

    # 启用进程外双宿主模式
    os.environ["AURA_PLUGIN_HOST_MODE"] = "process"

    dll = ctypes.CDLL(lib_path)
    dll.auradsp_create.restype = ctypes.c_void_p
    dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
    dll.auradsp_process.argtypes = [
        ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
        ctypes.POINTER(ctypes.c_float), ctypes.c_int
    ]
    dll.auradsp_plugin_slot_load.restype = ctypes.c_int
    dll.auradsp_plugin_slot_load.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_char_p
    ]
    dll.auradsp_plugin_slot_set_bypass.restype = ctypes.c_int
    dll.auradsp_plugin_slot_set_bypass.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    dll.auradsp_plugin_slot_get_status.restype = ctypes.c_int
    dll.auradsp_plugin_slot_get_status.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int
    ]

    h = dll.auradsp_create(48000.0, 4096)
    check(bool(h), "auradsp_create 成功")
    if not h:
        return "fail"

    try:
        # 1. 加载 32 位插件到 slot 0
        rc = dll.auradsp_plugin_slot_load(
            h, 0, clap_path.encode("utf-8"), b"com.auradsp.probe.gain")
        check(rc == 1, f"32 位插件 slot_load 成功 (rc={rc})")

        # 2. 状态断言
        st = get_status(dll, h, 0)
        check(st.get("hasActive") is True, "status.hasActive == true")
        check(st.get("remoteMode") is True, "status.remoteMode == true")
        plug = st.get("plugin", {})
        check(plug.get("is64Bit") is False, "plugin.is64Bit == false (正确识别为 32 位)")
        check(plug.get("isCompatible") is True, "plugin.isCompatible == true (位桥支持兼容)")
        check(plug.get("name") == "Probe Gain", f"plugin.name == 'Probe Gain' (got {plug.get('name')})")

        # 3. 验证宿主进程在位且确为 plugin_host_x86.exe（父 PID 匹配）
        try:
            import psutil
            children = psutil.Process(os.getpid()).children()
            host_86 = [c for c in children if c.name().lower() == "plugin_host_x86.exe"]
        except ImportError:
            script = (
                "Get-CimInstance Win32_Process | "
                "Where-Object { $_.Name -eq 'plugin_host_x86.exe' } | "
                "Select-Object ProcessId,ParentProcessId | ConvertTo-Json -Compress")
            result = subprocess.run(
                ["powershell", "-NoProfile", "-Command", script],
                capture_output=True, text=True, encoding="utf-8",
                errors="replace", timeout=20)
            check(result.returncode == 0,
                  f"PowerShell 宿主探测 rc={result.returncode}")
            data = []
            if result.returncode == 0 and result.stdout.strip():
                try:
                    data = json.loads(result.stdout)
                except ValueError:
                    check(False, "PowerShell 宿主探测 JSON 不可解析")
            if isinstance(data, dict):
                data = [data]
            host_86 = [x for x in data
                       if int(x.get("ParentProcessId", 0)) == os.getpid()]
        check(len(host_86) >= 1, f"宿主子进程为 plugin_host_x86.exe (匹配到 {len(host_86)} 个)")

        # 4. 音频处理断言（增益 0.5）
        bp = dll.auradsp_plugin_slot_set_bypass(h, 0, 0)
        check(bp == 1, "auradsp_plugin_slot_set_bypass(0, 0) 解除旁路成功")

        frames = 256
        in_samples = [0.8] * (frames * 2)
        in_arr = (ctypes.c_float * len(in_samples))(*in_samples)
        out_arr = (ctypes.c_float * len(in_samples))()

        for _ in range(10):
            dll.auradsp_process(h, in_arr, out_arr, frames)
            time.sleep(0.005)

        out_list = list(out_arr)
        peak = max(abs(x) for x in out_list)
        check(abs(peak - 0.4) < 1e-3, f"32 位位桥音频处理输出峰值 = {peak:.4f} (期望 0.4000)")

    finally:
        dll.auradsp_destroy(h)
        time.sleep(0.1)
    return "ran"

def _run_real_format(dll, h, slot, path, fmt):
    """单格式真实插件：加载→状态→解旁路→正弦处理量级+processCalls。

    3BandEQ 默认平直：0.4 幅 997Hz 正弦输出峰值应同量级
    （0.13..1.2），直通与真处理靠 processCalls/hasActive 区分，
    不再只验 peak>0。"""
    rc = dll.auradsp_plugin_slot_load(h, slot, path.encode("utf-8"), b"")
    check(rc == 1, f"真实 32 位 {fmt} slot_load 成功 (rc={rc})")
    if rc != 1:
        return
    st = get_status(dll, h, slot)
    plug = st.get("plugin", {})
    check(plug.get("format") == fmt, f"{fmt} 格式正确")
    check(plug.get("is64Bit") is False, f"{fmt} is64Bit == false")
    check(plug.get("name") == "3 Band EQ",
          f"{fmt} name == '3 Band EQ' (got {plug.get('name')})")
    check(st.get("hasActive") is True, f"{fmt} hasActive == true")
    calls0 = st.get("processCalls", 0)
    check(dll.auradsp_plugin_slot_set_bypass(h, slot, 0) == 1,
          f"{fmt} set_bypass(0) 成功")
    frames = 256
    in_samples = []
    for i in range(frames):
        v = 0.4 * math.sin(2.0 * math.pi * 997.0 * i / 48000.0)
        in_samples.extend((v, v))
    in_arr = (ctypes.c_float * len(in_samples))(*in_samples)
    out_arr = (ctypes.c_float * len(in_samples))()
    for _ in range(20):
        dll.auradsp_process(h, in_arr, out_arr, frames)
        time.sleep(0.005)
    out_list = list(out_arr)
    peak = max(abs(x) for x in out_list)
    check(all(math.isfinite(x) for x in out_list),
          f"真实 32 位 {fmt} 输出有限")
    check(0.13 <= peak <= 1.2,
          f"真实 32 位 {fmt} 音频峰值同量级 (peak={peak:.4f}, 期望 ~0.4)")
    st = get_status(dll, h, slot)
    check(st.get("processCalls", 0) > calls0,
          f"{fmt} processCalls 前进 ({calls0} -> {st.get('processCalls')})")
    check(st.get("bypassed") is False, f"{fmt} 解旁路后 bypassed == false")


def test_real_32bit_plugins():
    """返回 (ran, skipped) 格式清单，供汇总如实标注覆盖面。"""
    print("\n=== [3] 真实 32 位 CLAP 与 VST3 外部插件验证 ===")
    lib_path = engine_artifact.engine_lib_path()
    clap_path = os.path.join(ROOT, "test", "clap", "3BandEQ.clap")
    vst_path = os.path.join(ROOT, "test", "vst", "3BandEQ.vst3")
    formats = [("CLAP", clap_path, os.path.isfile(clap_path)),
               ("VST3", vst_path, os.path.isdir(vst_path))]
    ran = [fmt for fmt, _p, present in formats if present]
    skipped = [fmt for fmt, _p, present in formats if not present]
    for fmt in skipped:
        print(f"  SKIP [{fmt}]: 真实 32 位 {fmt} 插件未就绪")
    if not ran:
        return ran, skipped
    if not os.path.isfile(lib_path):
        check(False, f"真实插件在位但引擎 DLL 缺失: {lib_path}")
        return ran, skipped

    os.environ["AURA_PLUGIN_HOST_MODE"] = "process"
    dll = ctypes.CDLL(lib_path)
    dll.auradsp_create.restype = ctypes.c_void_p
    dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
    dll.auradsp_process.argtypes = [
        ctypes.c_void_p, ctypes.POINTER(ctypes.c_float),
        ctypes.POINTER(ctypes.c_float), ctypes.c_int
    ]
    dll.auradsp_plugin_slot_load.restype = ctypes.c_int
    dll.auradsp_plugin_slot_load.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_char_p
    ]
    dll.auradsp_plugin_slot_set_bypass.restype = ctypes.c_int
    dll.auradsp_plugin_slot_set_bypass.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    dll.auradsp_plugin_slot_get_status.restype = ctypes.c_int
    dll.auradsp_plugin_slot_get_status.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int
    ]

    h = dll.auradsp_create(48000.0, 4096)
    check(bool(h), "auradsp_create 成功（真实插件节）")
    if not h:
        return ran, skipped
    try:
        for slot, (fmt, path, present) in enumerate(formats):
            if present:
                _run_real_format(dll, h, slot, path, fmt)
    finally:
        dll.auradsp_destroy(h)
        time.sleep(0.1)
    return ran, skipped

def main():
    test_invariants()
    bridge = test_32bit_bridge()
    ran, skipped = test_real_32bit_plugins()
    if FAILS:
        print(f"\nFAILED: {len(FAILS)} checks failed")
        return 1
    # 覆盖面如实标注：单格式/桥节 SKIP 不得冒充全绿。
    partial = []
    if bridge != "ran":
        partial.append("32 位位桥活体 SKIP")
    if skipped:
        partial.append("真实插件未跑格式: " + ",".join(skipped))
    if partial:
        print("\nPARTIAL PASS（已跑部分全过）: " + "; ".join(partial))
    else:
        print("\nALL PASS: Windows 插件双宿主与 32 位位桥门禁全绿"
              f"（真实格式 {','.join(ran)}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())

