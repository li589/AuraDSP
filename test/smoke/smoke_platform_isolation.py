"""smoke_platform_isolation.py — M1/M2 平台隔离门禁（2026-10-29）。

验收标准（方案《跨平台基础框架与平台依赖剥离方案-2026-10-29》F1 + M2）：
  1. 引擎可移植核心（engine 根文件 / chain / dsp / plugins/integration）内
     零 OS 头（windows.h 等）与零 Win32 符号（_WIN32 / WINAPI / _wfopen /
     MultiByteToWideChar / OutputDebugString / GetEnvironmentVariableA）。
     排除：engine/legacy/**（上游移植）、engine/platform/**（适配层）、
     engine/plugins/{api,driver,formats,platform,tests}（M2 已按平台归类）。
  2. 端口头（engine/platform/port/*.h）保持纯声明：自身不得 include OS 头。
  3. 正向断言：port 头与 Windows 实现文件必须存在（防"删了实现留下声明"）。
  4. M2 结构断言：远程宿主只在 plugins/platform/win32/host/；Win32 模块泵
     只在 platform/win32/；formats 不再直接 LoadLibrary/GetProcAddress/FreeLibrary。
  5. R6（M6 审查遗留，2026-10-30）CMake 分层文本断言：auradsp_core 源表零
     platform/ 源；engine 目标编入全部 4 个 Windows 端口实现（经
     auradsp_wincompat + fs/env/log）；AURADSP_PLUGIN_HOST_SOURCES 含模块
     实现且 engine/宿主/插件测试目标均引用该源表；
     AURADSP_PLUGIN_HOST_REMOTE=OFF 分支自洽（清空 remote 源 + INPROC 门控）。
  6. CP-12/CP-16（2026-11-01）：`plugins/driver/` 不得直接包含 OS 头
     （Win32 入口须经 `plugins/platform/win32` 或 `platform/port`）；
     `port/time.h` 纳入端口头纯声明检查。

反向自检：脚本用一段合成违规文本证明扫描器真的会判红（非恒真门禁）。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
ENGINE = os.path.join(ROOT, "engine")
CMAKE_FILE = os.path.join(ROOT, "core", "desktop", "windows", "CMakeLists.txt")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


OS_INCLUDE = re.compile(
    r'#\s*include\s*[<"](windows\.h|winsock2?\.h|mmdeviceapi\.h|audioclient\.h|processthreadsapi\.h)[>"]',
    re.IGNORECASE)
OS_SYMBOL = re.compile(
    r'\b_WIN32\b|\bWINAPI\b|\b_wfopen\b|\bMultiByteToWideChar\b|'
    r'\bOutputDebugString[AW]?\b|\bGetEnvironmentVariable[AW]?\b')

# 可移植核心的扫描面（相对 engine/）
SCAN_DIRS = ("", "chain", "dsp", os.path.join("plugins", "integration"))
SRC_EXTS = (".c", ".cc", ".cpp", ".h", ".hpp")

PORT_HEADERS = ("fs.h", "env.h", "log.h", "module.h", "time.h")
WIN_IMPLS = ("win_compat.cpp", "fs_win.cpp", "env_win.cpp", "log_win.cpp")

# M2：远程宿主与 Win32 模块加载的唯一归属地（相对 engine/）
M2_HOST_DIR = os.path.join("plugins", "platform", "win32", "host")
M2_HOST_FILES = (
    "auradsp_plugin_host_main.cpp",
    "plugin_host_client.cpp",
    "plugin_host_client.h",
    "plugin_ipc_protocol.h",
    "plugin_shared_region.cpp",
    "plugin_shared_region.h",
    "process_plugin_proxy.cpp",
    "process_plugin_proxy.h",
)
DIRECT_MODULE_LOAD = re.compile(
    r"\bLoadLibrary(?:ExW|ExA|W|A)?\s*\(|\bGetProcAddress\s*\(|\bFreeLibrary\s*\(")


def iter_core_files():
    for rel in SCAN_DIRS:
        base = os.path.join(ENGINE, rel)
        if not os.path.isdir(base):
            check(f"核心扫描目录存在: {rel or '.'}", False, base)
            continue
        for fn in sorted(os.listdir(base)):
            fp = os.path.join(base, fn)
            if os.path.isfile(fp) and fn.endswith(SRC_EXTS):
                yield fp


def strip_comments(src):
    """词法感知去注释：字符串内的 // 与 /* */ 不当注释（TST1-36，
    旧版 line.split("//") 会吞掉字符串后同行的真违规）。等长替换。"""
    out = list(src)
    i, n = 0, len(src)
    while i < n:
        if src[i] in "\"'":
            q = src[i]; i += 1
            while i < n and src[i] != q:
                i += 2 if src[i] == "\\" else 1
            i += 1
        elif src.startswith("//", i):
            while i < n and src[i] != "\n":
                out[i] = " "; i += 1
        elif src.startswith("/*", i):
            end = src.find("*/", i + 2)
            end = n if end < 0 else end + 2
            for k in range(i, end):
                if out[k] != "\n":
                    out[k] = " "
            i = end
        else:
            i += 1
    return "".join(out)


def core_scan():
    inc_hits, sym_hits = [], []
    files = list(iter_core_files())
    check("核心扫描面非空（扫 0 文件不得 PASS）", len(files) >= 30,
          "共 %d 个" % len(files))
    for fp in files:
        rel = os.path.relpath(fp, ENGINE).replace(os.sep, "/")
        try:
            src = open(fp, encoding="utf-8", errors="replace").read()
        except OSError as exc:
            check(f"核心源可读: {rel}", False, str(exc))
            continue
        lines = strip_comments(src).splitlines()
        for n, code in enumerate(lines, 1):
            if OS_INCLUDE.search(code):
                inc_hits.append(f"{rel}:{n}")
            if OS_SYMBOL.search(code):
                sym_hits.append(f"{rel}:{n}")
    check("核心零 OS 头（windows/winsock/mmdeviceapi/audioclient）", not inc_hits,
          "; ".join(inc_hits[:6]))
    check("核心零 Win32 符号（_WIN32/WINAPI/_wfopen/MultiByteToWideChar/...）",
          not sym_hits, "; ".join(sym_hits[:6]))


def port_purity():
    port_dir = os.path.join(ENGINE, "platform", "port")
    for name in PORT_HEADERS:
        fp = os.path.join(port_dir, name)
        if not os.path.isfile(fp):
            check(f"端口头存在: {name}", False, fp)
            continue
        src = open(fp, encoding="utf-8", errors="replace").read()
        check(f"端口头纯声明: {name}", not OS_INCLUDE.search(src), fp)


def impl_presence():
    win_dir = os.path.join(ENGINE, "platform", "windows")
    for name in WIN_IMPLS:
        fp = os.path.join(win_dir, name)
        check(f"Windows 实现存在: {name}", os.path.isfile(fp), fp)


def m2_layout():
    legacy_host = os.path.join(ENGINE, "plugins", "host")
    check("M2 远程宿主已迁出 plugins/host", not os.path.isdir(legacy_host), legacy_host)
    host_dir = os.path.join(ENGINE, M2_HOST_DIR)
    for name in M2_HOST_FILES:
        fp = os.path.join(host_dir, name)
        check(f"M2 远程宿主文件位于 platform/win32/host: {name}", os.path.isfile(fp), fp)
    check("M2 模块泵位于 platform/win32",
          os.path.isfile(os.path.join(ENGINE, "plugins", "platform", "win32", "module_pump.h")),
          "plugins/platform/win32/module_pump.h")
    check("M2 模块泵已从 driver 移除",
          not os.path.isfile(os.path.join(ENGINE, "plugins", "driver", "module_pump.h")),
          "plugins/driver/module_pump.h")
    module_impl = os.path.join(ENGINE, "plugins", "platform", "win32", "plugin_module.cpp")
    check("M2 模块加载端口 Windows 实现存在", os.path.isfile(module_impl), module_impl)

    # formats 的模块加载必须走 port/module.h，不得直接调 Win32 模块 API
    hits = []
    fmt_root = os.path.join(ENGINE, "plugins", "formats")
    check("formats 目录存在", os.path.isdir(fmt_root), fmt_root)
    fmt_files = 0
    for dirpath, _dirnames, filenames in os.walk(fmt_root):
        for fn in sorted(filenames):
            if not fn.endswith(SRC_EXTS):
                continue
            fmt_files += 1
            fp = os.path.join(dirpath, fn)
            rel = os.path.relpath(fp, ENGINE).replace(os.sep, "/")
            src = strip_comments(open(fp, encoding="utf-8", errors="replace").read())
            for n, code in enumerate(src.splitlines(), 1):
                if DIRECT_MODULE_LOAD.search(code):
                    hits.append(f"{rel}:{n}")
    check("formats 扫描面非空", fmt_files >= 5, "共 %d 个" % fmt_files)
    check("M2 formats 零直接模块加载 API（LoadLibrary/GetProcAddress/FreeLibrary）",
          not hits, "; ".join(hits[:6]))


def driver_os_isolation():
    """CP-12/CP-16：driver 层不得直接包含 OS 头（Win32 入口须经 platform/win32）。
    历史上 windows.h 藏在 plugin_host_manager.cpp，F1 因扫描面排除 driver 而漏检；
    该文件已改走 port/time.h，此断言防回潮。"""
    driver_dir = os.path.join(ENGINE, "plugins", "driver")
    hits = []
    check("driver 目录存在", os.path.isdir(driver_dir), driver_dir)
    driver_files = 0
    if os.path.isdir(driver_dir):
        for dirpath, _dirnames, filenames in os.walk(driver_dir):
            for fn in sorted(filenames):
                if not fn.endswith(SRC_EXTS):
                    continue
                driver_files += 1
                fp = os.path.join(dirpath, fn)
                rel = os.path.relpath(fp, ENGINE).replace(os.sep, "/")
                src = strip_comments(open(fp, encoding="utf-8", errors="replace").read())
                for n, code in enumerate(src.splitlines(), 1):
                    if OS_INCLUDE.search(code):
                        hits.append(f"{rel}:{n}")
    check("driver 扫描面非空", driver_files >= 5, "共 %d 个" % driver_files)
    check("CP-12 driver 零直接 OS 头（Win32 入口须经 platform/win32/port）",
          not hits, "; ".join(hits[:6]))


LINUX_ANDROID_PAIRS = ("env", "fs", "log", "module")


def _normalize_platform_pair(name, platform, src):
    """把 Linux/Android 成对实现归一成可比较文本。

    允许的差异只有：文件头注释、#error 里的文件名、log 的输出通道。
    其余代码逐行归一（去空行、压空白）后必须完全一致。"""
    code = strip_comments(src)
    code = re.sub(r'#error\s+"[^"]*"', '#error "<platform>"', code)
    if name == "log":
        if platform == "linux":
            code = re.sub(
                r'char out\[640\];\s*snprintf\(out, sizeof\(out\), '
                r'"\[AuraDSP\]\[%s:%d\] %s\\n", base, line, msg \? msg : ""\);'
                r'\s*fputs\(out, stderr\);',
                "LOG_CHANNEL;", code)
        else:
            code = code.replace("#include <android/log.h>", "")
            code = re.sub(
                r"const int prio = .*?__android_log_print\([^;]*\);",
                "LOG_CHANNEL;", code, flags=re.DOTALL)
    lines = [re.sub(r"\s+", " ", line).strip() for line in code.splitlines()]
    return "\n".join(line for line in lines if line)


def linux_android_parity():
    """PLT-21（2026-12-28）：Linux/Android 平台成对实现一致性门禁。"""
    base = os.path.join(ENGINE, "platform")
    for name in LINUX_ANDROID_PAIRS:
        lf = os.path.join(base, "linux", f"{name}_linux.cpp")
        af = os.path.join(base, "android", f"{name}_android.cpp")
        if not os.path.isfile(lf) or not os.path.isfile(af):
            check(f"PLT-21 成对实现存在: {name}", False, f"{lf} / {af}")
            continue
        lsrc = open(lf, encoding="utf-8", errors="replace").read()
        asrc = open(af, encoding="utf-8", errors="replace").read()
        ln = _normalize_platform_pair(name, "linux", lsrc)
        an = _normalize_platform_pair(name, "android", asrc)
        check(f"PLT-21 {name} Linux/Android 归一后一致", ln == an,
              f"{name}_linux.cpp 与 {name}_android.cpp 出现未登记差异")
        if name == "log":
            check("PLT-21 log Linux 通道为 stderr",
                  "fputs(out, stderr);" in strip_comments(lsrc))
            check("PLT-21 log Android 通道为 logcat tag AURADSP",
                  "__android_log_print" in strip_comments(asrc)
                  and '"AURADSP"' in strip_comments(asrc)
                  and "#include <android/log.h>" in strip_comments(asrc))


def negative_self_test():
    bad = '#include <windows.h>\n#ifdef _WIN32\n'
    check("自检：扫描器能判红 OS 头", bool(OS_INCLUDE.search(bad)))
    check("自检：扫描器能判红 Win32 符号", bool(OS_SYMBOL.search(bad)))
    sneaky = 'const char* u = "http://x";\n#include <windows.h>\n'
    check("自检：字符串含 // 后同行/下行违规不被吞",
          bool(OS_INCLUDE.search(strip_comments(sneaky))))
    commented = "// #include <windows.h>\n"
    check("自检：注释里的 OS 头不误报",
          not OS_INCLUDE.search(strip_comments(commented)))
    base = "int f() { return 0; }\n"
    check("自检：PLT-21 归一后相同放行",
          _normalize_platform_pair("env", "linux", base)
          == _normalize_platform_pair("android", "env", base))
    check("自检：PLT-21 归一后差异判红",
          _normalize_platform_pair("env", "linux", base)
          != _normalize_platform_pair("android", "env", "int f() { return 1; }\n"))


def _cmake_call_block(src, start_pat):
    """取 start_pat 起的 CMake 调用块（如 add_library(...) / set(...)，
    自首个 '(' 起深度配对到 ')'）。入参 src 应已去 # 注释。"""
    m = re.search(start_pat, src)
    if not m:
        return ""
    op = src.find("(", m.start())
    if op < 0:
        return ""
    depth = 0
    for i in range(op, len(src)):
        if src[i] == "(":
            depth += 1
        elif src[i] == ")":
            depth -= 1
            if depth == 0:
                return src[op:i + 1]
    return ""


_IF_TOKEN = re.compile(r"\bif\s*\(|\bendif\b", re.IGNORECASE)


def _cmake_if_blocks(src, cond_pat):
    """返回所有匹配 cond_pat 的 if 条件块（条件头 + 嵌套体到配对 endif）。
    同一条件可能出现多次（如 NOT AURADSP_PLUGIN_HOST_REMOTE），全部返回。"""
    blocks = []
    for m in re.finditer(cond_pat, src):
        # 跳过条件头本身的 '(' ... ')'，进入块体。
        op = src.find("(", m.start())
        depth = 0
        i = op
        header_end = -1
        while i < len(src):
            if src[i] == "(":
                depth += 1
            elif src[i] == ")":
                depth -= 1
                if depth == 0:
                    header_end = i + 1
                    break
            i += 1
        if header_end < 0:
            continue
        body_depth = 1
        end = -1
        for tok in _IF_TOKEN.finditer(src, header_end):
            if tok.group(0).lower().startswith("if"):
                body_depth += 1
            else:
                body_depth -= 1
                if body_depth == 0:
                    end = tok.end()
                    break
        blocks.append(src[m.start():end if end > 0 else len(src)])
    return blocks


def cmake_layering():
    """R6：F1 门禁补 CMake 分层文本断言（M3 分层回归防护）。"""
    if not os.path.isfile(CMAKE_FILE):
        check("R6 CMakeLists 存在", False, CMAKE_FILE)
        return
    raw = open(CMAKE_FILE, encoding="utf-8", errors="replace").read()
    src = re.sub(r"#[^\n]*", "", raw)

    # 1. auradsp_core 源表零 platform/ 源（可移植核心不编任何平台适配）。
    #    CP-27（2026-11-01）：源表抽到 engine/core_sources.cmake，需同样零 platform/。
    core_sources = os.path.join(ENGINE, "core_sources.cmake")
    check("CP-27 核心源表 engine/core_sources.cmake 存在", os.path.isfile(core_sources),
          core_sources)
    if os.path.isfile(core_sources):
        css = open(core_sources, encoding="utf-8", errors="replace").read()
        css = re.sub(r"#[^\n]*", "", css)  # 注释里的“不得含 platform/”说明不算源
        check("CP-27 核心源表零 platform/ 源", "platform/" not in css,
              "core_sources.cmake 出现 platform/ 路径")
        check("CP-27 核心源表含 chain/dsp 关键源",
              "chain/engine_chain.cpp" in css and "dsp/dsp_dyneq.cpp" in css)
    core_block = _cmake_call_block(src, r"add_library\s*\(\s*auradsp_core\b")
    check("R6 auradsp_core 源表存在", bool(core_block))
    check("R6 auradsp_core 零 platform/ 源",
          "platform/" not in core_block,
          "core 源表出现 platform/ 路径")

    # 2. engine 目标编入全部 4 个 Windows 端口实现：
    #    win_compat 经 auradsp_wincompat（OBJECT 库）+ fs/env/log 直编。
    engine_block = _cmake_call_block(src, r"add_library\s*\(\s*auradsp_engine\b")
    check("R6 auradsp_engine 源表存在", bool(engine_block))
    check("R6 engine 链入 auradsp_wincompat（CreateFile2 回退）",
          "auradsp_wincompat" in engine_block
          or "auradsp_wincompat" in _cmake_call_block(
              src, r"target_link_libraries\s*\(\s*auradsp_engine\b"),
          "auradsp_engine 未引用 auradsp_wincompat")
    for impl in ("fs_win.cpp", "env_win.cpp", "log_win.cpp"):
        check(f"R6 engine 编入 {impl}", impl in engine_block)

    # 3. 模块实现唯一归属 win32 且进入共享源表（宿主/测试复用）；
    #    CP-02（2026-11-01）：引擎改经 AURADSP_ENGINE_PLUGIN_SOURCES 间接引用，
    #    ON = host+integration(+remote)，OFF = 两个 stub（导出集不变）。
    host_sources = _cmake_call_block(src, r"set\s*\(\s*AURADSP_PLUGIN_HOST_SOURCES\b")
    check("R6 AURADSP_PLUGIN_HOST_SOURCES 含 plugin_module.cpp",
          "plugin_module.cpp" in host_sources)
    check("R6 engine 引用 AURADSP_ENGINE_PLUGIN_SOURCES",
          "${AURADSP_ENGINE_PLUGIN_SOURCES}" in engine_block,
          "engine 未引用插件源表开关变量")
    plugin_blocks = _cmake_if_blocks(src, r"if\s*\(\s*AURADSP_ENABLE_PLUGINS\b")
    switch_blocks = [b for b in plugin_blocks if "AURADSP_ENGINE_PLUGIN_SOURCES" in b]
    check("R6 插件源表开关分支存在", bool(switch_blocks))
    switch_body = "\n".join(switch_blocks)
    check("R6 插件 ON 分支引用 host+integration 源表",
          "${AURADSP_PLUGIN_HOST_SOURCES}" in switch_body
          and "${AURADSP_PLUGIN_INTEGRATION_SOURCES}" in switch_body)
    check("R6 插件 OFF 分支使用 ABI/链阶段 stub",
          "plugin_chain_adapter_stub.cpp" in switch_body
          and "plugin_abi_stub.cpp" in switch_body)
    no_plug_blocks = _cmake_if_blocks(src, r"if\s*\(\s*NOT\s+AURADSP_ENABLE_PLUGINS\b")
    check("R6 插件 OFF 置 AURADSP_NO_PLUGINS",
          any("AURADSP_NO_PLUGINS" in b for b in no_plug_blocks),
          "OFF 分支未定义 AURADSP_NO_PLUGINS")
    targets_with_host_src = (
        "test_plugin_direct", "test_plugin_chain", "test_host_quarantine",
    )
    for tgt in targets_with_host_src:
        call = _cmake_call_block(
            src, rf"(?:add_library|add_executable)\s*\(\s*{re.escape(tgt)}\b")
        check(f"R6 {tgt} 编入 AURADSP_PLUGIN_HOST_SOURCES",
              "${AURADSP_PLUGIN_HOST_SOURCES}" in call,
              f"{tgt} 目标定义块未引用插件共享源表")

    host_call = _cmake_call_block(
        src, r"(?:add_library|add_executable)\s*\(\s*(?:\$\{HOST_EXE_TARGET_NAME\}|auradsp_plugin_host|plugin_host_x64|plugin_host_x86)")
    check("R6 auradsp_plugin_host 编入 AURADSP_PLUGIN_HOST_SOURCES",
          bool(host_call) and "${AURADSP_PLUGIN_HOST_SOURCES}" in host_call,
          "宿主目标定义块未引用插件共享源表")

    # 4. REMOTE=OFF 分支自洽：清空 remote 源（源表级）+ 引擎 INPROC 门控，
    #    两处 NOT 分支都要覆盖；ON 块内构建宿主且仅在块内定义。
    off_blocks = _cmake_if_blocks(src, r"if\s*\(\s*NOT\s+AURADSP_PLUGIN_HOST_REMOTE\b")
    check("R6 REMOTE=OFF 分支存在（≥1）", len(off_blocks) >= 1)
    check("R6 REMOTE=OFF 清空 AURADSP_PLUGIN_REMOTE_SOURCES",
          any(re.search(r'set\s*\(\s*AURADSP_PLUGIN_REMOTE_SOURCES\s+""\s*\)', b)
              for b in off_blocks),
          "所有 OFF 分支均未清空 remote 源")
    check("R6 REMOTE=OFF 引擎置 AURADSP_HOST_INPROC",
          any("AURADSP_HOST_INPROC" in b for b in off_blocks),
          "OFF 分支未门控 AURADSP_HOST_INPROC")
    on_blocks = _cmake_if_blocks(
        src, r"if\s*\(\s*AURADSP_ENABLE_PLUGINS\s+AND\s+AURADSP_PLUGIN_HOST_REMOTE\b")
    on_body = "\n".join(on_blocks)
    check("R6 REMOTE=ON 块构建宿主目标",
          "add_executable" in on_body and ("${HOST_EXE_TARGET_NAME}" in on_body or "plugin_host_x64" in on_body))
    # 宿主目标的 add_executable 必须落在 ON 块内（块外不得再定义同名目标）。
    outside_def = _cmake_call_block(
        src.replace(on_body, ""), r"add_executable\s*\(\s*(?:\${HOST_EXE_TARGET_NAME}|plugin_host_x64|auradsp_plugin_host)\b")
    check("R6 宿主目标仅在 REMOTE=ON 块内定义",
          not outside_def,
          "ON 块外存在 add_executable")


if __name__ == "__main__":
    core_scan()
    port_purity()
    impl_presence()
    m2_layout()
    driver_os_isolation()
    cmake_layering()
    linux_android_parity()
    negative_self_test()
    if FAIL:
        print(f"\n{len(FAIL)} FAIL: {FAIL}")
        sys.exit(1)
    print("\nALL PASS")
