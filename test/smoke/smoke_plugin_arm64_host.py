# -*- coding: utf-8 -*-
"""smoke_plugin_arm64_host — PLG-57 ARM64 原生宿主与架构路由门禁（2026-12-28）。

锁四件事：
  1. 引擎/宿主/扫描/构建/分发清单具备 ARM64 架构识别与路由；
  2. Windows 上合成 ARM64/x64/x86 PE 与 arm64-win bundle 的扫描行为：
     ARM64 插件必须 binaryArch=arm64、is64Bit=true；无 ARM64 宿主可运行
     （非 ARM64 Windows，或 ARM64 Windows 缺 plugin_host_arm64.exe）时
     isCompatible=false 且文案点名 ARM64 宿主，加载返回 0；
  3. 若 plugin_host_arm64.exe 在位，必须是 ARM64 PE (0xAA64)；x64 构建机
     缺失该可选产物不判红；
  4. Dart 侧 binaryArch / archUnsupported / 三语文案与 bundle 解析同步。

平台分类 PLATFORM_ANY：源码/清单检查任意平台可跑；引擎行为段仅在
Windows 且引擎 DLL 在位时执行，缺失时显式 SKIP 该段。
"""

import ctypes
import json
import os
import struct
import sys
import tempfile

TEST_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT = os.path.dirname(TEST_DIR)
sys.path.insert(0, TEST_DIR)

FAILS = []


def check(cond, msg):
    print(("  PASS " if cond else "  FAIL ") + msg)
    if not cond:
        FAILS.append(msg)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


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


def make_fake_pe(path, machine):
    e_lfanew = 0x40
    buf = bytearray(128)
    buf[0:2] = b"MZ"
    struct.pack_into("<I", buf, 0x3C, e_lfanew)
    buf[e_lfanew:e_lfanew + 4] = b"PE\x00\x00"
    struct.pack_into("<H", buf, e_lfanew + 4, machine)
    with open(path, "wb") as f:
        f.write(buf)


def engine_arch(dll_path):
    """引擎 DLL 自身架构（= 加载它的进程架构），不读 OS 环境变量：
    ARM64 Windows 上 x64 进程加载 x64 引擎时，宿主架构仍是 x64。"""
    m = pe_machine(dll_path)
    if m == 0xAA64:
        return "arm64"
    if m == 0x8664:
        return "x64"
    if m == 0x14C:
        return "x86"
    return ""


def os_native_arch():
    """OS 原生架构（GetNativeSystemInfo）：ARM64 Windows 上的 x64 进程
    仍返回 arm64，用于判断能否拉起 ARM64 宿主。"""
    if not sys.platform.startswith("win"):
        return ""
    import ctypes

    class SYSTEM_INFO(ctypes.Structure):
        _fields_ = [
            ("wProcessorArchitecture", ctypes.c_ushort),
            ("wReserved", ctypes.c_ushort),
            ("dwPageSize", ctypes.c_uint32),
            ("lpMinimumApplicationAddress", ctypes.c_void_p),
            ("lpMaximumApplicationAddress", ctypes.c_void_p),
            ("dwActiveProcessorMask", ctypes.c_void_p),
            ("dwNumberOfProcessors", ctypes.c_uint32),
            ("dwProcessorType", ctypes.c_uint32),
            ("dwAllocationGranularity", ctypes.c_uint32),
            ("wProcessorLevel", ctypes.c_ushort),
            ("wProcessorRevision", ctypes.c_ushort),
        ]

    si = SYSTEM_INFO()
    ctypes.windll.kernel32.GetNativeSystemInfo(ctypes.byref(si))
    return {12: "arm64", 9: "x64", 0: "x86"}.get(
        si.wProcessorArchitecture, "")


def source_checks():
    print("=== [1] 源码/构建/分发清单不变量 ===")
    arch_h = os.path.join(ROOT, "engine", "plugins", "api", "plugin_host_arch.h")
    win_h = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "win32_util.h")
    win_cpp = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "win32_util.cpp")
    posix_h = os.path.join(ROOT, "engine", "plugins", "platform", "posix", "win32_util.h")
    posix_cpp = os.path.join(ROOT, "engine", "plugins", "platform", "posix", "plugin_util_posix.cpp")
    client_h = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "host", "plugin_host_client.h")
    client_cpp = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "host", "plugin_host_client.cpp")
    posix_client = os.path.join(ROOT, "engine", "plugins", "platform", "posix", "host", "plugin_host_client_posix.cpp")
    scanner = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_scanner.cpp")
    host_h = os.path.join(ROOT, "engine", "plugins", "api", "plugin_host.h")
    json_cpp = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_json.cpp")
    bundle_cpp = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_bundle.cpp")
    cmake = os.path.join(ROOT, "core", "desktop", "windows", "CMakeLists.txt")
    presets = os.path.join(ROOT, "CMakePresets.json")
    sync = os.path.join(ROOT, "tools", "build", "sync_artifacts.py")
    models = os.path.join(ROOT, "app", "auradsp_app", "lib", "core", "plugins", "plugin_models.dart")
    listing = os.path.join(ROOT, "app", "auradsp_app", "lib", "features", "plugins", "plugins_list.dart")
    manager = os.path.join(ROOT, "app", "auradsp_app", "lib", "core", "plugins", "plugin_manager.dart")
    profile = os.path.join(ROOT, "app", "auradsp_app", "lib", "platform", "platform_profile.dart")
    arb_zh = os.path.join(ROOT, "app", "auradsp_app", "lib", "l10n", "app_zh.arb")
    arb_en = os.path.join(ROOT, "app", "auradsp_app", "lib", "l10n", "app_en.arb")
    arb_ja = os.path.join(ROOT, "app", "auradsp_app", "lib", "l10n", "app_ja.arb")

    check(os.path.isfile(arch_h), "plugin_host_arch.h 存在")
    if os.path.isfile(arch_h):
        ah = read(arch_h)
        check("enum class PluginBinaryArch" in ah and "Arm64" in ah,
              "公共头定义 PluginBinaryArch（含 Arm64）")
        check("enum class HostArch" in ah and "hostNativeHostArch" in ah,
              "公共头定义 HostArch 与 hostNativeHostArch")

    wh = read(win_h)
    wc = read(win_cpp)
    check("pluginBinaryArch" in wh and "hostNativeArch" in wh and "hostArchRunnable" in wh,
          "Win32 头声明架构探测接口")
    check("IMAGE_FILE_MACHINE_ARM64" in wc and "PluginBinaryArch::Arm64" in wc,
          "Win32 实现识别 IMAGE_FILE_MACHINE_ARM64")
    check("hostArchRunnable" in wc, "Win32 实现宿主可运行性判定")
    check("arm64-win" in wc, "Win32 vendor 提取跳过 arm64-win 目录")

    ph = read(posix_h)
    pc = read(posix_cpp)
    check("pluginBinaryArch" in ph and "hostNativeArch" in ph and "hostArchRunnable" in ph,
          "POSIX 头声明架构探测接口")
    check("pluginBinaryArch" in pc and "183" in pc,
          "POSIX 实现按 ELF e_machine 识别 AArch64")
    check("hostArchRunnable" in pc, "POSIX 实现宿主可运行性判定")

    ch = read(client_h)
    cc = read(client_cpp)
    pcc = read(posix_client)
    check("hostClientArchRunnable" in ch, "客户端头声明 hostClientArchRunnable")
    check("plugin_host_arm64.exe" in cc and "HostArch::Arm64" in cc,
          "Win32 客户端定位 plugin_host_arm64.exe")
    check("plugin_host_arm64" in pcc and "HostArch::Arm64" in pcc,
          "POSIX 客户端定位 plugin_host_arm64")
    check("hostNativeHostArch" in cc and "hostNativeHostArch" in pcc,
          "客户端按本机架构区分原生/跨架构启动语义")

    sc = read(scanner)
    hh = read(host_h)
    check("fillArchIncompatible" in sc and "archHostAvailable" in sc,
          "扫描器具备架构不兼容条目与宿主可用性判定")
    check("ARM64 插件需要" in sc and "plugin_host_arm64" in sc,
          "扫描器 ARM64 不兼容文案点名宿主")
    check("binaryArch" in hh and "setArchHostAvailable" in hh,
          "PluginMetadata/PluginScanner 暴露 binaryArch 与架构宿主可用性")
    check("std::array<std::shared_ptr<PluginHostClient>, 3>" in hh,
          "管理器按三架构保存宿主客户端")
    check("binaryArch" in read(json_cpp), "JSON 序列化输出 binaryArch")
    check("arm64-win" in read(bundle_cpp), "bundle 解析包含 arm64-win")

    cm = read(cmake)
    check("plugin_host_arm64" in cm and "AURADSP_TARGET_ARCH" in cm,
          "CMake 按目标架构选择 plugin_host_arm64 目标")
    try:
        pj = json.loads(read(presets))
        names = {p.get("name") for p in pj.get("configurePresets", [])}
        bnames = {p.get("name") for p in pj.get("buildPresets", [])}
        check("windows-arm64" in names, "CMakePresets 包含 windows-arm64 配置 preset")
        check("windows-arm64-release" in bnames and "windows-arm64-debug" in bnames,
              "CMakePresets 包含 windows-arm64 构建 preset")
    except ValueError as e:
        check(False, f"CMakePresets.json 解析失败: {e}")
    check("plugin_host_arm64.exe" in read(sync),
          "sync_artifacts Windows 源清单包含 plugin_host_arm64.exe")

    dm = read(models)
    dl = read(listing)
    check("final String binaryArch;" in dm, "Dart PluginMetadata 有 binaryArch 字段")
    check("archUnsupported" in dm, "Dart PluginCompatIssue 有 archUnsupported")
    check("PluginCompatIssue.archUnsupported" in dl and
          "plugArchIncompatibleBadge" in dl,
          "插件列表按架构不兼容分派角标")
    check("hostArch" in read(profile), "PlatformProfile 暴露 hostArch")
    check("arm64-win" in read(manager), "Dart bundle 解析包含 arm64-win")
    for label, path in (("zh", arb_zh), ("en", arb_en), ("ja", arb_ja)):
        arb = read(path)
        check("plugArchIncompatibleBadge" in arb and "plugArchIncompatibleHint" in arb,
              f"{label} l10n 包含架构不兼容文案")


def behavior_checks():
    print("\n=== [2] 合成 PE 扫描与加载行为 ===")
    if not sys.platform.startswith("win"):
        print("  SKIP: 非 Windows 平台，跳过引擎行为段")
        return
    from engine_artifact import engine_lib_path
    dll_path = engine_lib_path()
    if not os.path.isfile(dll_path):
        print(f"  SKIP: 引擎 DLL 未就绪: {dll_path}")
        return

    dll = ctypes.CDLL(dll_path)
    dll.auradsp_create.restype = ctypes.c_void_p
    dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
    dll.auradsp_plugin_scan.restype = ctypes.c_int
    dll.auradsp_plugin_scan.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    dll.auradsp_plugin_get_all.restype = ctypes.c_int
    dll.auradsp_plugin_get_all.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    dll.auradsp_plugin_slot_load.restype = ctypes.c_int
    dll.auradsp_plugin_slot_load.argtypes = [
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_char_p]

    engine_dir = os.path.dirname(os.path.abspath(dll_path))
    host_x86 = os.path.join(engine_dir, "plugin_host_x86.exe")
    host_x64 = os.path.join(engine_dir, "plugin_host_x64.exe")
    host_arm64 = os.path.join(engine_dir, "plugin_host_arm64.exe")
    arch = engine_arch(dll_path)
    os_arch = os_native_arch()
    # ARM64 插件可加载：ARM64 原生引擎（进程内/原生宿主），或 ARM64 Windows
    # 上的非 ARM64 引擎 + 在位 plugin_host_arm64.exe（跨架构远程宿主）。
    arm64_compatible = (arch == "arm64") or (
        os_arch == "arm64" and os.path.isfile(host_arm64))

    root = tempfile.mkdtemp(prefix="auradsp_arm64_")
    h = None
    try:
        make_fake_pe(os.path.join(root, "Arm64.clap"), 0xAA64)
        make_fake_pe(os.path.join(root, "X64.clap"), 0x8664)
        make_fake_pe(os.path.join(root, "X86.clap"), 0x014C)
        bundle_dir = os.path.join(root, "Arm64Bundle.vst3", "Contents", "arm64-win")
        os.makedirs(bundle_dir, exist_ok=True)
        make_fake_pe(os.path.join(bundle_dir, "Arm64Bundle.vst3"), 0xAA64)
        both_dir = os.path.join(root, "Both.vst3", "Contents")
        os.makedirs(os.path.join(both_dir, "x86_64-win"), exist_ok=True)
        os.makedirs(os.path.join(both_dir, "arm64-win"), exist_ok=True)
        make_fake_pe(os.path.join(both_dir, "x86_64-win", "Both.vst3"), 0x8664)
        make_fake_pe(os.path.join(both_dir, "arm64-win", "Both.vst3"), 0xAA64)

        h = dll.auradsp_create(48000.0, 1024)
        check(bool(h), "引擎可创建")
        if not h:
            return

        for deep in (0, 1):
            label = "深扫" if deep else "快扫"
            dll.auradsp_plugin_scan(h, root.encode("utf-8"), deep)
            buf = ctypes.create_string_buffer(1 << 20)
            dll.auradsp_plugin_get_all(h, buf, len(buf))
            items = json.loads(buf.value.decode("utf-8"))
            mine = [p for p in items
                    if root.lower().replace("\\", "/") in
                    p["path"].lower().replace("\\", "/")]
            by_name = {p["name"]: p for p in mine}

            arm = by_name.get("Arm64")
            check(arm is not None, f"{label}: Arm64.clap 被发现")
            if arm:
                check(arm["binaryArch"] == "arm64",
                      f"{label}: Arm64.clap binaryArch=arm64（实测 {arm['binaryArch']!r}）")
                check(arm["is64Bit"] is True, f"{label}: Arm64.clap is64Bit=true")
                check(arm["binaryPlatform"] == "windows",
                      f"{label}: Arm64.clap binaryPlatform=windows")
                if arm64_compatible:
                    check(arm["isCompatible"] is True,
                          f"{label}: ARM64 可运行环境上 Arm64.clap 兼容")
                else:
                    check(arm["isCompatible"] is False,
                          f"{label}: 无 ARM64 宿主时 Arm64.clap 不兼容")
                    check("ARM64" in arm["errorMessage"] and
                          ("plugin_host_arm64" in arm["errorMessage"] or
                           "无法运行 ARM64 宿主" in arm["errorMessage"]),
                          f"{label}: Arm64.clap 文案点名 ARM64 宿主：{arm['errorMessage']!r}")

            x64 = by_name.get("X64")
            check(x64 is not None and x64["binaryArch"] == "x64",
                  f"{label}: X64.clap binaryArch=x64")
            if x64:
                if arch == "x64":
                    check(x64["isCompatible"] is True,
                          f"{label}: x64 宿主上 X64.clap 兼容")
                elif arch == "arm64":
                    if os.path.isfile(host_x64):
                        check(x64["isCompatible"] is True,
                              f"{label}: ARM64 宿主 + x64 模拟宿主时 X64.clap 兼容")
                    else:
                        check(x64["isCompatible"] is False and
                              "plugin_host_x64" in x64["errorMessage"],
                              f"{label}: ARM64 宿主缺 x64 宿主时 X64.clap 不兼容")

            x86 = by_name.get("X86")
            check(x86 is not None and x86["binaryArch"] == "x86",
                  f"{label}: X86.clap binaryArch=x86")
            if x86:
                check(x86["is64Bit"] is False, f"{label}: X86.clap is64Bit=false")
                if arch == "x86" or os.path.isfile(host_x86):
                    check(x86["isCompatible"] is True,
                          f"{label}: 位桥在位时 X86.clap 兼容")
                else:
                    check(x86["isCompatible"] is False and
                          "plugin_host_x86" in x86["errorMessage"],
                          f"{label}: 位桥缺失时 X86.clap 不兼容")

            arm_bundle = by_name.get("Arm64Bundle")
            check(arm_bundle is not None and arm_bundle["binaryArch"] == "arm64",
                  f"{label}: arm64-win bundle 被发现且 binaryArch=arm64")
            if arm_bundle:
                if arm64_compatible:
                    check(arm_bundle["isCompatible"] is True,
                          f"{label}: ARM64 可运行环境上 arm64-win bundle 兼容")
                else:
                    check(arm_bundle["isCompatible"] is False,
                          f"{label}: 无 ARM64 宿主时 arm64-win bundle 不兼容")

            both = by_name.get("Both")
            check(both is not None, f"{label}: 双架构 bundle 被发现")
            if both:
                expected = "arm64" if arch == "arm64" else (
                    "x86" if arch == "x86" else "x64")
                check(both["binaryArch"] == expected,
                      f"{label}: 双架构 bundle 按宿主架构优先（期望 {expected}，"
                      f"实测 {both['binaryArch']!r}）")

        if not arm64_compatible:
            rc = dll.auradsp_plugin_slot_load(
                h, 0, os.path.join(root, "Arm64.clap").encode("utf-8"), None)
            check(rc == 0, f"无 ARM64 宿主时加载 ARM64 插件被拒绝（rc={rc}）")

        if os.path.isfile(host_arm64):
            m = pe_machine(host_arm64)
            check(m == 0xAA64,
                  f"plugin_host_arm64.exe 是 ARM64 PE (0x{m:x})")
        else:
            print(f"  INFO: plugin_host_arm64.exe 未构建（可选产物）: {host_arm64}")
    finally:
        if h:
            dll.auradsp_destroy(h)
        import shutil
        shutil.rmtree(root, ignore_errors=True)


def main():
    source_checks()
    behavior_checks()
    print()
    if FAILS:
        print(f"smoke_plugin_arm64_host: FAIL ({len(FAILS)})")
        for f in FAILS:
            print(f"  - {f}")
        return 1
    print("smoke_plugin_arm64_host: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
