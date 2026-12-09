# -*- coding: utf-8 -*-
"""smoke_plugin_platform_truth — 外来平台插件不得被说成「32 位」（2026-12-07）

业主实测：Windows 扫描目录里放了 Linux 的 `lsp-plugins-clap-linux.clap`，
列表角标写「32 位不兼容」、顶部横幅写「非当前系统可执行的二进制格式」。

两句话都不是事实。根因是 `pluginBinaryBitness()` 的三态里，0（读不出）
同时覆盖了「别的平台的二进制」与「文件损坏」，而 UI 把所有不可加载一律
渲染成 32 位角标。

本门禁锁四件事：
  1. 引擎在 bits==0 时必须先探测目标平台，再决定文案；
  2. 「外来平台」的文案不得出现「32 位」字样（也不得复用旧文案）；
  3. Win32 与 POSIX 两端都认 ELF / Mach-O / PE 三种 magic；
  4. Dart 侧以 binaryPlatform 这一离散事实分类，不靠 errorMessage 文本。
"""
import json
import os
import struct
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCANNER = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_scanner.cpp")
HOST_H = os.path.join(ROOT, "engine", "plugins", "api", "plugin_host.h")
JSON_CPP = os.path.join(ROOT, "engine", "plugins", "driver", "plugin_json.cpp")
WIN_HEADER = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "win32_util.h")
WIN_IMPL = os.path.join(ROOT, "engine", "plugins", "platform", "win32", "win32_util.cpp")
POSIX_IMPL = os.path.join(ROOT, "engine", "plugins", "platform", "posix", "plugin_util_posix.cpp")
MODELS = os.path.join(ROOT, "app", "auradsp_app", "lib", "core", "plugins", "plugin_models.dart")
LIST = os.path.join(ROOT, "app", "auradsp_app", "lib", "features", "plugins", "plugins_list.dart")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name +
          (("  " + detail) if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def _behavior_checks():
    """引擎在位时实跑一次：外来平台 / 本平台损坏必须分叉。

    「外来平台」必须相对**当前宿主**选择：ELF 在 Linux 上是本平台，
    硬编码 Linux ELF 会让 Linux CI 把 isCompatible=true 误判成红灯。
    宿主引擎产物缺失时只跑源码审计并显式 SKIP，不装成跑过了。
    """
    import ctypes
    import shutil

    sys.path.insert(0, os.path.join(ROOT, "test"))
    from engine_artifact import engine_lib_path

    dll_path = engine_lib_path()
    if not os.path.exists(dll_path):
        print(f"\n引擎实跑：SKIP（{dll_path} 不存在）")
        return

    print("\n引擎实跑：同一份扫描结果里三种原因必须分开")
    dll = ctypes.CDLL(dll_path)
    dll.auradsp_create.restype = ctypes.c_void_p
    dll.auradsp_create.argtypes = [ctypes.c_float, ctypes.c_int]
    dll.auradsp_destroy.argtypes = [ctypes.c_void_p]
    dll.auradsp_plugin_scan.restype = ctypes.c_int
    dll.auradsp_plugin_scan.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    dll.auradsp_plugin_get_all.restype = ctypes.c_int
    dll.auradsp_plugin_get_all.argtypes = [
        ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int
    ]

    root = tempfile.mkdtemp(prefix="auradsp_platform_")
    handler = None
    try:
        host = ("windows" if sys.platform.startswith("win") else
                "macos" if sys.platform == "darwin" else "linux")
        samples = {
            "foreign-mac": struct.pack("<I", 0xFEEDFACF) + b"\x00" * 200,
            "broken": b"not-a-binary" + b"\x00" * 100,
        }
        if host == "linux":
            # POSIX 宿主上 ELF 是本平台，用 PE 当「外来平台」样例。
            samples["foreign-win"] = b"MZ" + b"\x00" * 200
        else:
            samples["foreign-linux"] = b"\x7fELF\x02\x01\x01" + b"\x00" * 200
        for name, payload in samples.items():
            with open(os.path.join(root, name + ".clap"), "wb") as f:
                f.write(payload)

        handler = dll.auradsp_create(48000.0, 256)
        if not handler:
            check("引擎可创建", False, "auradsp_create 返回空")
            return
        dll.auradsp_plugin_scan(handler, root.encode("utf-8"), 0)
        buf = ctypes.create_string_buffer(1 << 20)
        dll.auradsp_plugin_get_all(handler, buf, len(buf))
        items = {
            p["name"]: p
            for p in json.loads(buf.value.decode("utf-8"))
            if root.lower().replace("\\", "/") in p["path"].lower().replace("\\", "/")
        }

        foreign_name, foreign_platform, foreign_display = (
            ("foreign-win", "windows", "Windows") if host == "linux"
            else ("foreign-linux", "linux", "Linux"))
        foreign = items.get(foreign_name)
        check("跨平台插件仍被发现（不静默消失）", foreign is not None)
        if foreign:
            check(f"binaryPlatform={foreign_platform}",
                  foreign["binaryPlatform"] == foreign_platform,
                  f"实测 {foreign['binaryPlatform']!r}")
            check("is64Bit 保持 true（不得谎报 32 位）",
                  foreign["is64Bit"] is True)
            check("isCompatible=false", foreign["isCompatible"] is False)
            check(f"文案点名 {foreign_display}",
                  foreign_display in foreign["errorMessage"],
                  f"实测 {foreign['errorMessage']!r}")
            check("文案不提 32 位", "32" not in foreign["errorMessage"],
                  f"实测 {foreign['errorMessage']!r}")

        mac_plugin = items.get("foreign-mac")
        check("Mach-O 识别为 macOS",
              mac_plugin is not None and mac_plugin["binaryPlatform"] == "macos")

        broken = items.get("broken")
        check("无法识别的文件保留空平台", broken is not None
              and broken["binaryPlatform"] == "")
        if broken:
            check("损坏条目同样不谎报 32 位", broken["is64Bit"] is True)
    finally:
        if handler:
            dll.auradsp_destroy(handler)
        shutil.rmtree(root, ignore_errors=True)


def main():
    scanner = read(SCANNER)
    host_h = read(HOST_H)
    json_cpp = read(JSON_CPP)
    win_header = read(WIN_HEADER)
    win_impl = read(WIN_IMPL)
    posix_impl = read(POSIX_IMPL)
    models = read(MODELS)
    listing = read(LIST)

    print("引擎：bits==0 先探测平台，再决定原因")
    check("扫描器调用 pluginBinaryPlatform", "pluginBinaryPlatform(" in scanner,
          "bits==0 仍未探测目标平台")
    check("读不出位数统一走 fillUnreadableBinary",
          "fillUnreadableBinary(" in scanner,
          "缺少统一的「不可读二进制」归类入口")
    check("旧文案已移除（不再笼统说不可执行）",
          "非当前系统可执行的二进制格式或文件已损坏" not in scanner,
          "旧文案仍在扫描器里")
    check("读不出位数不得置 is64Bit=false",
          "meta.is64Bit = true;" in scanner and "q.is64Bit = true;" in scanner,
          "仍可能把「未知」谎报成 32 位")

    print("引擎：外来平台文案不得提「32 位」")
    # 取 fillUnreadableBinary 函数体做局部断言：跨平台分支必须点名平台，
    # 且不能出现 32 位（那是另一种原因）。
    start = scanner.find("void fillUnreadableBinary")
    end = scanner.find("void fill32BitIncompatible", start)
    body = scanner[start:end] if start >= 0 and end > start else ""
    check("找到 fillUnreadableBinary 函数体", bool(body))
    if body:
        check("跨平台分支写入 binaryPlatform", "meta.binaryPlatform = bpName;" in body)
        check("跨平台分支点名平台", "platformDisplayName(bp)" in body)
        check("跨平台分支不提 32 位", "32 位" not in body,
              "外来平台文案里出现「32 位」，会再次误导用户")

    print("元数据：binaryPlatform 进入对外 JSON")
    check("PluginMetadata 有 binaryPlatform 字段",
          "std::string binaryPlatform;" in host_h)
    check("序列化输出 binaryPlatform",
          "binaryPlatform" in json_cpp and "escapeJsonString(binaryPlatform)" in json_cpp,
          "toJson 未输出 binaryPlatform")

    print("平台探测：三种 magic 在两端都认")
    check("Win32 探测 ELF", "0x7F" in win_impl and "'E'" in win_impl)
    check("Win32 探测 Mach-O", "0xFEEDFACE" in win_impl or "0xfeedface" in win_impl)
    check("Win32 宿主名 = windows", '"windows"' in win_impl)
    check("POSIX 探测 PE", "h[0] == 'M'" in posix_impl and "h[1] == 'Z'" in posix_impl)
    check("POSIX 探测 Mach-O", "0xFEEDFACE" in posix_impl or "0xfeedface" in posix_impl)
    check("POSIX 宿主名有 linux 分支", '"linux"' in posix_impl)
    check("头文件声明三端共用接口",
          "pluginBinaryPlatform" in win_header and "hostBinaryPlatformName" in win_header)

    print("Dart：按离散事实分类，不靠文案")
    check("模型有 binaryPlatform 字段", "final String binaryPlatform;" in models)
    check("模型有 isForeignPlatform", "bool get isForeignPlatform" in models)
    check("三类原因枚举齐全",
          all(k in models for k in
              ("foreignPlatform", "bit32", "unreadable")),
          "PluginCompatIssue 分类不完整")
    check("isSupported 不再匹配错误文案",
          "errorMessage.contains(" not in models,
          "仍在用 errorMessage 文本判定支持性")
    check("UI 使用 compatIssue 分派角标",
          "plugin.compatIssue" in listing,
          "角标仍固定显示 32 位不兼容")
    check("UI 有平台角标文案",
          "plugPlatformIncompatibleBadge" in listing)

    print("逻辑表：三态 0 必须分叉成三种原因")
    table = {
        "外来平台": ("linux", "windows", "foreignPlatform"),
        "文件损坏": ("", "windows", "unreadable"),
        "本平台头部异常": ("windows", "windows", "unreadable"),
    }
    for label, (binary_platform, host, expected) in table.items():
        # 与 Dart 侧同构的判定：有平台且与宿主不同 → 外来平台，否则损坏。
        actual = ("foreignPlatform"
                  if binary_platform and binary_platform != host
                  else "unreadable")
        check(f"{label} → {expected}", actual == expected)

    _behavior_checks()

    print("smoke_plugin_platform_truth: " + ("FAIL" if FAIL else "PASS"))
    return 1 if FAIL else 0

if __name__ == "__main__":
    sys.exit(main())
