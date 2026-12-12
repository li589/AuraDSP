"""smoke_android_source_table.py — Android App 引擎编译闭包与 NDK 合约门禁（B1-T2）。

契约：
  1. 源表从 CMake 真实派生：core/android/engine/CMakeLists.txt +
     engine/core_sources.cmake + engine/cmake/auradsp_engine_core.cmake；
  2. 强制关闭桌面插件（AURADSP_ENABLE_PLUGINS OFF / AURADSP_NO_PLUGINS=1）并
     编入双 stub（plugin_chain_adapter_stub / plugin_abi_stub）；
  3. 编入全部 4 个 Android 端口实现（fs/env/log/module_android.cpp），且不得
     混入 platform/windows、platform/linux 或 plugins/platform/win32；
  4. 排除 legacy/jamesdsp.c（App 内置 C ABI 版禁带 HAL constructor/AELI）
     与 eel2/cpthread.c；
  5. 严禁将 legacy/jdsp/Effects/eel2/ 加入 include 搜索路径（防止其
     Windows 桩 dirent.h 遮蔽 bionic <dirent.h>）；
  6. 强制 16KB 页对齐（max-page-size=16384）与 --version-script=auradsp_engine.map
     导出控制，且 .map 与 .def 符号表一致；
  7. 真实闭包 TU 及其可达本地头零无守卫 Win32 头泄漏（含反向自检）。
"""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ENGINE = os.path.join(ROOT, "engine")
ANDROID_CMAKE = os.path.join(ROOT, "core", "android", "engine", "CMakeLists.txt")
CORE_SOURCES = os.path.join(ENGINE, "core_sources.cmake")
CORE_CMAKE = os.path.join(ENGINE, "cmake", "auradsp_engine_core.cmake")

sys.path.insert(0, os.path.join(ROOT, "tools", "gates"))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gen_engine_map  # noqa: E402
import smoke_linux_source_table as linux_gate  # noqa: E402

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def read(path):
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def main():
    cmake_text = read(ANDROID_CMAKE) if os.path.exists(ANDROID_CMAKE) else ""
    core_text = read(CORE_SOURCES) if os.path.exists(CORE_SOURCES) else ""
    core_cmake_text = read(CORE_CMAKE) if os.path.exists(CORE_CMAKE) else ""
    merged = cmake_text + "\n" + core_cmake_text

    check("Android engine CMake 存在且可解析", bool(cmake_text))
    check("core_sources.cmake 存在且可解析", bool(core_text))
    check("auradsp_engine_core.cmake 存在且可解析", bool(core_cmake_text))
    if not (cmake_text and core_text and core_cmake_text):
        print("----")
        print("FAIL  smoke_android_source_table: 源表缺失")
        return 1

    # 核心排除规则：cpthread.c + jamesdsp.c（EXCLUDE_JAMESDSP_C）
    exclude_patterns = []
    for text in (core_text, core_cmake_text):
        for raw in re.findall(r'FILTER\s+\w+\s+EXCLUDE\s+REGEX\s+"([^"]+)"', text):
            exclude_patterns.append(raw.replace("\\\\", "\\"))
    legacy = linux_gate.legacy_sources(exclude_patterns)
    core_cxx = linux_gate.parse_core_cmake(core_text)
    stubs = set(re.findall(r'"\$\{engine_dir\}/(plugins/integration/[^"]+_stub\.cpp)"', core_cmake_text))
    android_ports = set(re.findall(r'"\$\{API\}/(platform/android/[^"]+\.cpp)"', cmake_text))

    check("Android CMake 强制禁用插件宿主（OFF）",
          bool(re.search(r"set\s*\(\s*AURADSP_ENABLE_PLUGINS\s+OFF\b", cmake_text)))
    check("Android CMake 定义 AURADSP_NO_PLUGINS=1", "AURADSP_NO_PLUGINS=1" in cmake_text)
    check("Android CMake 使用 EXCLUDE_JAMESDSP_C", "EXCLUDE_JAMESDSP_C" in cmake_text)
    check("Android 端口实现齐全（5 件）",
          android_ports == {
              "platform/android/audio_pump_android.cpp",
              "platform/android/fs_android.cpp",
              "platform/android/env_android.cpp",
              "platform/android/log_android.cpp",
              "platform/android/module_android.cpp",
          },
          str(sorted(android_ports)))
    check("Android 使用双插件 stub",
          stubs == {
              "plugins/integration/plugin_chain_adapter_stub.cpp",
              "plugins/integration/plugin_abi_stub.cpp",
          },
          str(sorted(stubs)))

    closure = set(core_cxx) | set(legacy) | android_ports | stubs
    check("闭包非空（%d 文件）" % len(closure), len(closure) > 90)
    missing = [p for p in sorted(closure)
               if not os.path.isfile(os.path.join(ENGINE, p.replace("/", os.sep)))]
    check("闭包内全部源文件真实存在", not missing, str(missing[:8]))

    check("闭包不含 legacy/jamesdsp.c", not any(p.endswith("legacy/jamesdsp.c") for p in closure))
    check("闭包不含 eel2/cpthread.c", not any(p.endswith("eel2/cpthread.c") for p in closure))
    check("闭包不含 platform/windows 或 platform/linux",
          not any(p.startswith(("platform/windows/", "platform/linux/")) for p in closure))

    # 严禁将 legacy/jdsp/Effects/eel2 加入 include 搜索路径（dirent.h 遮蔽风险）
    no_comments = re.sub(r"#[^\n]*", "", merged)
    check("CMake 未将 Effects/eel2 加入 include 目录",
          not re.search(r"Effects/eel2", no_comments))

    # Win32 头零泄漏（仅在真实非 Win32 闭合中检查，排除 _WIN32 条件分支）
    tu_violations = []
    for rel in sorted(closure):
        full = os.path.join(ENGINE, rel.replace("/", os.sep))
        for ln, frag in linux_gate.unguarded_win_includes(read(full)):
            tu_violations.append("%s:%d %s" % (rel, ln, frag))
    check("真实闭包 TU 零无守卫 Win32 头引用", not tu_violations, "; ".join(tu_violations[:6]))

    hdrs = set()
    for rel in sorted(closure):
        hdrs |= linux_gate.reachable_headers(rel)
    hdr_violations = []
    for rel in sorted(hdrs):
        full = os.path.join(ENGINE, rel.replace("/", os.sep))
        if not os.path.isfile(full):
            continue
        for ln, frag in linux_gate.unguarded_win_includes(read(full)):
            hdr_violations.append("%s:%d %s" % (rel, ln, frag))
    check("可达本地头零无守卫 Win32 头引用（%d 头）" % len(hdrs),
          not hdr_violations, "; ".join(hdr_violations[:6]))

    # 反向自检
    check("反向自检：守卫外 windows.h 判红",
          bool(linux_gate.unguarded_win_includes("#include <windows.h>\n")))
    check("反向自检：#ifdef _WIN32 内 windows.h 放行",
          not linux_gate.unguarded_win_includes("#ifdef _WIN32\n#include <windows.h>\n#endif\n"))

    # 构建合约
    check("含 -include stdint.h", "-include stdint.h" in merged)
    check("含 gcc/clang shim 前置注入",
          "auradsp_gcc_shim.h" in merged and "-include" in merged)
    check("强制 16KB 页对齐 max-page-size=16384",
          "max-page-size=16384" in cmake_text)
    check("含 --version-script=auradsp_engine.map",
          "--version-script=" in cmake_text and "auradsp_engine.map" in cmake_text)

    symbols = gen_engine_map.parse_def_symbols(gen_engine_map.DEF_PATH)
    have = read(gen_engine_map.MAP_PATH) if os.path.exists(gen_engine_map.MAP_PATH) else None
    check("auradsp_engine.map 存在且与 .def 同源一致（%d 符号）" % len(symbols),
          have == gen_engine_map.render_map(symbols))

    print("----")
    if FAIL:
        print("FAIL  smoke_android_source_table: %d 项未过" % len(FAIL))
        return 1
    print("PASS  smoke_android_source_table: 全部通过（闭包 %d 文件 / 可达头 %d）"
          % (len(closure), len(hdrs)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
