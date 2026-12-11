#!/usr/bin/env python3
# tools/gates/abi_consistency.py — C ABI / .def 导出 / Dart FFI 绑定 / viz 帧布局一致性检查
#
# E4（docs/插件模块深度改良方案-2026-10-12.md §4.6-7）：E1 的 show_editor
# 签名漂移（Dart 3 参 vs C 2 参，标题被静默丢弃）暴露了三处清单靠人肉
# 同步的脆弱性。本脚本逐条比对：
#   1. auradsp_engine.def   —— 实际导出符号
#   2. auradsp_engine.h     —— 头文件声明（函数名 + 形参数）
#   3. auradsp_ffi.dart     —— Dart lookup 绑定（符号名 + NativeFunction 形参数）
# 任何"导出未绑定 / 绑定了不存在的符号 / 元数不一致"都判 FAIL。
#
# §7-1（全量审查 2026-10-24）：补 viz 帧布局的门禁。审查的 A1/A2/A3 三处缓冲
# 越界全部来自同一条通道——`auradsp_viz_frame` 的 Python 镜像在 tools/ 与 test/
# 下有 8 份彼此独立的手抄件，改头文件时漏改一份，那个脚本就按旧尺寸申请缓冲、
# 引擎按新尺寸写，静默堆越界。三项检查：
#   M1 镜像单源：tools/ 与 test/ 下不许再出现第二份 VizFrame 定义
#   M2 字段级对齐：解析 auradsp_engine.h 的结构体，用 ctypes 重建期望布局，
#      与 tools/bin/viz_frame.py 逐字段比对 **名称 / 偏移 / 尺寸**
#      （只查 sizeof 不够：字段顺序错但总长凑巧相同仍会读到错位数据）
#   M3 版本联动：头文件的尺寸哨兵仍在，且 AURADSP_ABI 与 Python 侧一致
#
# §7-5（全量审查 2026-10-24）：补三座桥（asio/vaio/vb）的清单一致性。
#   每座桥有三处清单靠人肉同步——.def 导出、头文件声明、Dart lookup——实测
#   三桥全漂且方向不同（asio/vaio 少导出 slot_{set,get}_channels，Dart 硬
#   lookup 会抛；vb 的 auto_protect/protect_test 只在 .def 里，头文件没声明）。
#   B1 .def ↔ 头文件 1:1（双向都查）/ B2 Dart 硬绑定符号必须真的导出 /
#   B3 Dart typedef 元数 vs C 声明元数
#
# 用法：python tools/gates/abi_consistency.py（退出码 0 = 一致）
#      python tools/gates/abi_consistency.py --viz-only（只跑 §7-1 三项）
#      python tools/gates/abi_consistency.py --bridges-only（只跑 §7-5 三项）
#
# S4（Linux 方案 §5.1，2026-11-01）：补第 4 处清单 —— Linux 的
# auradsp_engine.map（version script）global 符号集必须与 .def 恒等。
# .map 由 gen_engine_map.py 从 .def 生成（其 --check 管生成新鲜度），
# 本检查管符号集语义恒等：.def 改了而 .map 没跟上、或 .map 被手改，
# Linux .so 的导出集就会与 Windows 漂移，这里直接判 FAIL。

import argparse
import ctypes
import re
import sys
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = Path(__file__).resolve().parent.parent.parent
DEF_PATH = ROOT / "engine/auradsp_engine.def"
MAP_PATH = ROOT / "engine/auradsp_engine.map"
H_PATH = ROOT / "engine/auradsp_engine.h"
INTERNAL_H = ROOT / "engine/engine_internal.h"
DART_PATH = ROOT / "app/auradsp_app/lib/engine/auradsp_ffi.dart"
# 唯一 Python 镜像的**实现位置**。P1 重构（2026-12-12）把实现从 tools/bin/
# 移到 tools/lib/，tools/bin/viz_frame.py 降为兼容转发；门禁必须以实现处为准，
# 否则会把 tools/lib/ 里唯一的真定义误判成「第二份定义」。
VIZ_MIRROR = ROOT / "tools/lib/viz_frame.py"

# ctypes 类型映射（本工程结构体只用这几类定长整数/浮点）
C_TYPE_MAP = {
    "uint64_t": ctypes.c_uint64, "uint32_t": ctypes.c_uint32,
    "uint16_t": ctypes.c_uint16, "uint8_t": ctypes.c_uint8,
    "int64_t": ctypes.c_int64, "int32_t": ctypes.c_int32,
    "int16_t": ctypes.c_int16, "int8_t": ctypes.c_int8,
    "double": ctypes.c_double, "float": ctypes.c_float,
    "int": ctypes.c_int, "unsigned": ctypes.c_uint, "char": ctypes.c_char,
}


def parse_def(path: Path) -> set[str]:
    """.def EXPORTS 段：每行一个导出名（可能带 @ordinal / PRIVATE，本工程不用 ordinal）。"""
    exports = set()
    in_exports = False
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        s = line.strip()
        if s.upper() == "EXPORTS":
            in_exports = True
            continue
        if not in_exports or not s or s.startswith(";"):
            continue
        m = re.match(r"^([A-Za-z_]\w*)\s*(?:@\d+)?(?:\s+(?:PRIVATE|DATA))?\s*$", s)
        if m:
            exports.add(m.group(1))
    return exports


def parse_map(path: Path) -> set[str]:
    """version script 的 global: 段符号集（每行 `name;`）。

    段外（local: * 等）不收；C 风格注释先剥掉（文件头注释里有
    `.def` 等字样，不能误收）。"""
    text = re.sub(r"/\*.*?\*/", "", path.read_text(encoding="utf-8"),
                  flags=re.S)
    syms = set()
    in_global = False
    for line in text.splitlines():
        s = line.strip()
        if s == "global:":
            in_global = True
            continue
        if s.endswith(":"):  # local: 等其它段开始
            in_global = False
            continue
        if in_global:
            m = re.match(r"^([A-Za-z_]\w*);$", s)
            if m:
                syms.add(m.group(1))
    return syms


def parse_header(path: Path) -> dict[str, int]:
    """engine.h 声明：返回 {函数名: 形参数}。

    声明可能跨行（如 auradsp_probe_eq_response），先合并空白再匹配。
    匹配形如 `int auradsp_xxx(...);` 的整段。
    """
    # TLS-03：先剥注释/清空字面量，注释里的声明文本不登记
    text = re.sub(r"\s+", " ", strip_c_comments(
        path.read_text(encoding="utf-8", errors="replace")))
    decls = {}
    # 形参表内不含 ';'（本工程无函数指针形参），按此分段。
    for m in re.finditer(
        r"([A-Za-z_]\w*(?:\s*\*)?)\s+(auradsp_\w+)\s*\(([^;]*?)\)\s*;", text
    ):
        name = m.group(2)
        params = m.group(3).strip()
        if params in ("", "void"):
            arity = 0
        else:
            # 顶层逗号计数：本工程形参均为标量/指针，无模板或函数指针。
            arity = len([p for p in params.split(",") if p.strip()])
        if name in decls and decls[name] != arity:
            raise ValueError("同一符号两种元数：%s %d/%d"
                             % (name, decls[name], arity))
        decls[name] = arity
    return decls


def parse_ffi(path: Path) -> dict[str, int]:
    """auradsp_ffi.dart 绑定：返回 {符号名: NativeFunction 形参数}。

    lookup 调用跨多行，先折叠空白。形参表同样按顶层逗号计数
    （Pointer<Float> 等泛型不含逗号于顶层——Int32, Float 等按逗号分隔）。
    """
    text = re.sub(r"\s+", " ", path.read_text(encoding="utf-8", errors="replace"))
    binds = {}
    # 返回类型可能是泛型（Pointer<Void>/Pointer<Utf8>），用 <...> 组兼容。
    for m in re.finditer(
        r"lookup<\s*NativeFunction<\s*\w+(?:\s*<[^>]*>)?\s*\*?\s+Function\s*\(([^)]*)\)\s*>>"
        r"\s*\(\s*'(auradsp_\w+)'\s*\)",
        text,
    ):
        params = m.group(1).strip()
        arity = 0 if params in ("", "void") else len([p for p in params.split(",") if p.strip()])
        if m.group(2) in binds and binds[m.group(2)] != arity:
            raise ValueError("同一符号两种元数：%s %d/%d"
                             % (m.group(2), binds[m.group(2)], arity))
        binds[m.group(2)] = arity
    return binds


# ------------------------------------------------------------------ §7-1 viz 布局


def strip_c_comments(text: str) -> str:
    """单趟状态机剥注释并清空字符串/字符字面量内容（TLS-03）。

    旧实现引号分支首轮即 break，字符串未被消费：字符串里的 // 会
    吞掉后续真声明，注释里的声明文本又被当真声明登记。清空字面量
    内容（保留引号与长度量级）使声明正则永不命中字面量内部。"""
    out, i, n = [], 0, len(text)
    while i < n:
        two = text[i:i + 2]
        if two == "//":
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif two == "/*":
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
        elif text[i] in "\"'":
            q = text[i]
            out.append(q)
            i += 1
            while i < n:
                c = text[i]
                if c == "\\" and i + 1 < n:
                    i += 2
                    continue
                i += 1
                if c == q or c == "\n":
                    break
            out.append(q)
        else:
            out.append(text[i])
            i += 1
    return "".join(out)


def parse_defines(text: str) -> dict[str, int]:
    return {m.group(1): int(m.group(2))
            for m in re.finditer(r"^\s*#\s*define\s+([A-Z_]\w*)\s+(\d+)\b", text, re.M)}


def parse_c_struct(text: str, name: str):
    """解析 `typedef struct <name> { ... } <name>;` 的字段表。

    返回 [(字段名, ctypes 类型)]，数组维度里的宏已解析。
    解析不了的一律抛 ValueError——宁可门禁报错，也不要静默跳过一段字段。
    """
    defines = parse_defines(text)
    cleaned = strip_c_comments(text)
    m = re.search(r"typedef\s+struct\s+" + name + r"\s*\{(.*?)\}\s*" + name + r"\s*;",
                  cleaned, re.S)
    if not m:
        raise ValueError("找不到结构体定义：%s" % name)
    body = m.group(1)
    fields = []
    for raw in body.split(";"):
        decl = " ".join(raw.split())
        if not decl:
            continue
        dm = re.match(r"^([A-Za-z_]\w*(?:\s+(?:int|long|char))?)\s+([A-Za-z_]\w*)"
                      r"((?:\s*\[\s*[A-Za-z_0-9]+\s*\])*)$", decl)
        if not dm:
            raise ValueError("无法解析字段声明：%r" % decl)
        ctype_name, field, dims = dm.group(1), dm.group(2), dm.group(3)
        if ctype_name not in C_TYPE_MAP:
            raise ValueError("未知 C 类型 %r（字段 %s）——请在 C_TYPE_MAP 里登记"
                             % (ctype_name, field))
        ctype = C_TYPE_MAP[ctype_name]
        for d in re.findall(r"\[\s*([A-Za-z_0-9]+)\s*\]", dims):
            n = int(d) if d.isdigit() else defines.get(d)
            if n is None:
                raise ValueError("数组维度 %r 未定义（字段 %s）" % (d, field))
            ctype = ctype * n
        fields.append((field, ctype))
    if not fields:
        raise ValueError("结构体 %s 解析出 0 个字段" % name)
    return fields


def layout_of(fields):
    """用 ctypes 重建布局，返回 [(字段名, 偏移, 尺寸)] 与总尺寸。"""
    T = type("ExpectedFrame", (ctypes.Structure,), {"_fields_": fields})
    return [(n, getattr(T, n).offset, ctypes.sizeof(t)) for n, t in fields], ctypes.sizeof(T)


def check_geometry(problems: list[str]) -> int:
    """H2 几何快照：C 与 Dart 的字段顺序/宽度必须保持 16B ABI。"""
    expected = [("generation", 0, 8, "Uint64"),
                ("channels", 8, 4, "Int32"),
                ("mode", 12, 4, "Int32")]
    try:
        header_text = H_PATH.read_text(encoding="utf-8", errors="replace")
        fields = parse_c_struct(header_text, "auradsp_geometry")
        layout, size = layout_of(fields)
    except ValueError as e:
        problems.append("[G1] 解析 auradsp_geometry 失败：%s" % e)
        return 0
    if len(layout) != len(expected):
        problems.append("[G1] auradsp_geometry 字段数 %d != 3" % len(layout))
    for i, (name, offset, field_size) in enumerate(layout):
        if i >= len(expected):
            break
        want_name, want_offset, want_size, _ = expected[i]
        if (name, offset, field_size) != (want_name, want_offset, want_size):
            problems.append("[G1] 几何字段 %d 为 %s/off=%d/size=%d，期望 %s/off=%d/size=%d"
                            % (i, name, offset, field_size,
                               want_name, want_offset, want_size))
    if size != 16:
        problems.append("[G1] sizeof(auradsp_geometry)=%d != 16" % size)

    dart_text = re.sub(r"\s+", " ", DART_PATH.read_text(
        encoding="utf-8", errors="replace"))
    match = re.search(
        r"final class AuraDspGeometry extends Struct\s*\{(.*?)\}", dart_text)
    if not match:
        problems.append("[G2] Dart 缺少 AuraDspGeometry Struct")
        return size
    dart_fields = re.findall(
        r"@(\w+)\(\)\s+external int (\w+)\s*;", match.group(1))
    want_dart = [(annotation, name) for name, _off, _size, annotation in expected]
    if dart_fields != want_dart:
        problems.append("[G2] Dart 几何字段 %r 与 C 期望 %r 不一致"
                        % (dart_fields, want_dart))
    return size


def load_viz_mirror():
    """导入 VIZ_MIRROR 指向的 Python 镜像（默认 tools/lib/viz_frame.py）。

    返回 (模块, 字段表[(名, 尺寸)], 总尺寸, ABI)。

    用 importlib 按**文件路径**加载而不是 `import viz_frame`：
      调用方（如 smoke_g7_1）常把 tools/bin 留在 sys.path 里，而 P1 起
      tools/bin/viz_frame.py 只是转发层。按名字导入可能拿到转发层或旧缓存，
      反向自检（把 VIZ_MIRROR 指向 tmpdir 的篡改件）还会因此读不到篡改内容。
      按路径加载永远命中当前 VIZ_MIRROR，语义确定。
    """
    import importlib.util
    sys.modules.pop("viz_frame", None)  # TLS-06：不拿旧模块
    spec = importlib.util.spec_from_file_location("viz_frame", str(VIZ_MIRROR))
    mod = importlib.util.module_from_spec(spec)
    sys.modules["viz_frame"] = mod
    spec.loader.exec_module(mod)
    fields = [(n, ctypes.sizeof(t)) for n, t in mod.VizFrame._fields_]
    return mod, fields, ctypes.sizeof(mod.VizFrame), mod.AURADSP_ABI


def _bracket_region(text: str, start: int, open_ch: str = "[", close_ch: str = "]"):
    """从 text[start] 处的开括号起，返回配对闭括号之后的下标；失败返回 -1。
    TLS-06：字符串字面量内的括号不参与配对。"""
    depth = 0
    i = start
    while i < len(text):
        c = text[i]
        if c in "\"'":
            q = c
            i += 1
            while i < len(text):
                if text[i] == "\\":
                    i += 2
                    continue
                if text[i] == q:
                    break
                i += 1
        elif c == open_ch:
            depth += 1
        elif c == close_ch:
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return -1


# 判据用的字段元组：`("stage_ch_levels", ...)`。取最后追加的这个字段是因为它
# 只在 ABI v2 之后存在——v1 的镜像即使存在也不会有它，而我们要抓的正是「还在
# 按旧尺寸/旧形状定义」的那些。
VIZ_FIELD_TUPLE = re.compile(r"\(\s*[\"']stage_ch_levels[\"']\s*,")


def defines_viz_frame(text: str) -> bool:
    """纯判据：这段 Python 源码是否手抄了 VizFrame 的字段表。

    TLS-06：不再要求字面 `ctypes.Structure`（from-import 形态可绕），
    `_fields_ = [...]` / `VizFrame._fields_ = [...]` /
    `_fields_ = list([...])` 三种赋值形态都查；只在赋值方括号区域内
    匹配字段元组，说明文字引用字段名不会自命中。"""
    for m in re.finditer(r"_fields_\s*=\s*(?:list\s*\(\s*)?\[", text):
        start = m.end() - 1
        end = _bracket_region(text, start)
        if end < 0:
            continue
        if VIZ_FIELD_TUPLE.search(text[start:end]):
            return True
    return False


def find_duplicate_mirrors() -> list[str]:
    """M1：扫描 tools/ 与 test/ 下是否还有第二份 VizFrame 定义。

    改造前这里有 8 份彼此独立的手抄件，A1/A2/A3 三处缓冲越界全部源于漏改其中
    一份——头文件 sizeof 变了，漏改的脚本仍按旧尺寸申请缓冲、引擎按新尺寸写。
    """
    hits = []
    # 用「仓库里真实实现位置」排除，而不是可被反向自检临时覆盖的 VIZ_MIRROR：
    # smoke_g7_1 的 D2/D5 会把 VIZ_MIRROR 指向 tmpdir 做篡改实验，若这里跟着走，
    # tools/lib/ 里那份真定义就会被误判成「第二份定义」。
    canonical = (ROOT / "tools/lib/viz_frame.py").resolve()
    for base in ("tools", "test", "installer"):
        for p in (ROOT / base).rglob("*.py"):
            if p.resolve() in (canonical, VIZ_MIRROR.resolve()):
                continue
            t = p.read_text(encoding="utf-8", errors="replace")
            if defines_viz_frame(t):
                hits.append(str(p.relative_to(ROOT)).replace("\\", "/"))
    return sorted(set(hits))


def check_viz(problems: list[str]) -> tuple[int, int]:
    """§7-1 三项。返回 (帧字节数, 字段数)；失败时往 problems 里追加。"""
    if not H_PATH.exists():
        problems.append("[M1] 缺少 %s" % H_PATH)
        return 0, 0
    header_text = H_PATH.read_text(encoding="utf-8", errors="replace")

    # ---- M1 镜像单源 ----
    dup = find_duplicate_mirrors()
    for d in dup:
        problems.append("[M1] 发现第二份 VizFrame 定义：%s（应改为 "
                        "from viz_frame import VizFrame）" % d)
    if not VIZ_MIRROR.exists():
        problems.append("[M1] 缺少唯一镜像 %s" % VIZ_MIRROR)

    # ---- M2 字段级对齐 ----
    try:
        c_fields = parse_c_struct(header_text, "auradsp_viz_frame")
    except ValueError as e:
        problems.append("[M2] 解析 C 结构体失败：%s" % e)
        return 0, 0
    c_layout, c_size = layout_of(c_fields)

    py_mod, py_fields, py_size, py_abi = None, None, None, None
    try:
        py_mod, py_fields, py_size, py_abi = load_viz_mirror()
    except Exception as e:
        # 镜像自己带 import 期 sizeof 哨兵。它先炸说明镜像已经错了——这时不能
        # 让门禁带着 traceback 崩掉（崩溃也算红，但看不出是"哪一项"错的）。
        problems.append("[M2] 导入 Python 镜像失败：%s: %s" % (type(e).__name__, e))
        return c_size, len(c_fields)

    c_names = [n for n, _off, _sz in c_layout]
    py_names = [n for n, _ in py_fields]
    if c_names != py_names:
        # 逐位指出第一个不一致处，便于定位
        for i, (a, b) in enumerate(zip(c_names, py_names)):
            if a != b:
                problems.append("[M2] 字段顺序/名称在第 %d 项分叉：C 是 %r，"
                                "Python 镜像 %r" % (i, a, b))
                break
        if len(c_names) != len(py_names):
            problems.append("[M2] 字段数不一致：C %d 个，Python %d 个"
                            % (len(c_names), len(py_names)))
    else:
        # 名称对齐后逐字段比 尺寸 与 偏移（只比总长不够：字段顺序错但总长
        # 凑巧相同，仍然会读到错位数据）
        # 注意：循环变量不能叫 c_size——Python 的 for 变量泄漏到函数作用域，
        # 会把外层的总尺寸覆盖掉（第一版就是这么错的，门禁报出 "C 1024 字节"）。
        for (name, c_off, c_fsize), (_pyname, py_fsize) in zip(c_layout, py_fields):
            if c_fsize != py_fsize:
                problems.append("[M2] 字段 %s 尺寸不一致：C %d 字节，Python %d 字节"
                                % (name, c_fsize, py_fsize))
            py_off = getattr(py_mod.VizFrame, name).offset
            if py_off != c_off:
                problems.append("[M2] 字段 %s 偏移不一致：C %d，Python %d"
                                % (name, c_off, py_off))

    if c_size != py_size:
        problems.append("[M2] 总尺寸不一致：C %d 字节，Python %d 字节"
                        % (c_size, py_size))

    # ---- M3 版本/尺寸联动 ----
    # 哨兵两种合法形态：64 位直写 `== 1600`；或按指针宽度条件式
    # `== (sizeof(void*) == 8 ? 1600 : 1596)`（二期双宿主阶段五：
    # 32 位尾填充差 4B，字段偏移一致，哨兵取本架构期望尺寸）。
    # TLS-05：哨兵锚定 typedef 数组检查的完整形态（注释已剥），
    # 32 位期望值必须恰为 64 位尺寸-4（尾填充差），不许任意数字。
    stripped = strip_c_comments(header_text)
    sentinel_ok = False
    sm = re.search(
        r"auradsp_viz_frame_abi_size_check\s*\[(.*?)\]\s*;",
        stripped, re.S)
    if sm:
        body = sm.group(1)
        vals = [int(v) for v in re.findall(
            r"sizeof\s*\(\s*auradsp_viz_frame\s*\)\s*==\s*(\d+)", body)]
        cond = re.search(
            r"sizeof\s*\(\s*void\s*\*\s*\)\s*==\s*8\s*\?\s*(\d+)\s*:\s*(\d+)",
            body)
        if cond:
            sentinel_ok = (int(cond.group(1)) == c_size
                           and int(cond.group(2)) == c_size - 4)
        elif vals:
            sentinel_ok = (vals[0] == c_size
                           and all(v == c_size - 4 for v in vals[1:]))
    if not sentinel_ok:
        problems.append("[M3] 头文件缺少锚定的 viz 帧尺寸编译期哨兵"
                        "（auradsp_viz_frame_abi_size_check 期望 %d/%d）"
                        % (c_size, c_size - 4))
    if py_mod.VIZ_FRAME_SIZE != c_size:
        problems.append("[M3] viz_frame.VIZ_FRAME_SIZE=%d 与 C 实际 %d 不一致"
                        % (py_mod.VIZ_FRAME_SIZE, c_size))
    if INTERNAL_H.exists():
        t = INTERNAL_H.read_text(encoding="utf-8", errors="replace")
        m = re.search(r"^\s*#\s*define\s+AURADSP_ABI\s+(\d+)\b", t, re.M)
        if not m:
            problems.append("[M3] engine_internal.h 找不到 AURADSP_ABI 定义")
        elif int(m.group(1)) != py_abi:
            problems.append("[M3] ABI 版本不一致：engine_internal.h=%s，"
                            "viz_frame.py=%d" % (m.group(1), py_abi))
    else:
        problems.append("[M3] 缺少 %s" % INTERNAL_H)

    return c_size, len(c_fields)


# ------------------------------------------------------------------ §7-5 桥导出
#
# 审查 §7-5（原报告只点了 asio/vaio 各漏 2 项，这里把三座桥一并纳管）：
#   三座桥 DLL（auraasio_bridge / auravaio_bridge / auravm_bridge）各有三处清单
#   需要彼此对应——.def 导出、头文件声明、Dart lookup——靠人肉同步。实测三座桥
#   全部漂移，且漂移方向不同：
#     asio  头文件 28 项 / .def 26 项 → 少导出 slot_{set,get}_channels
#     vaio  头文件 27 项 / .def 25 项 → 同上
#     vb    .def 40 项 / 头文件 38 项  → 多导出 vb_plugin_auto_protect、
#            vb_protect_test（cpp 里都有实现，唯独头文件没声明）
#
# 前两座桥的漏导出**不是"少个功能"，而是会抛异常**：bridge_plugin_ffi.dart 的
# 构造函数对 *_plugin_slot_{set,get}_channels 做的是硬 lookup（不像 _g 系列那
# 6 个走 try/catch 置 null），asio/vaio 后端下一碰插件槽就 ArgumentError，再被
# 上层 catch 静默吞掉 → 插件功能整块不可用且无痕。

BRIDGE_DIR = ROOT / "core/desktop/windows-drivers/bridge"
BRIDGE_FFI = ROOT / "app/auradsp_app/lib/engine/bridge_plugin_ffi.dart"
PUMP_CORE_H = ROOT / "core/desktop/windows-drivers/02_voicemeeter_client/VmPumpCore.h"
# P5（统一桥契约）：三桥共用的 ab_* 声明在 common/aurabridge.h，而非各自头文件。
# 不能把它的声明并进各桥头文件（那又是一份手抄件）——这里作为第三个声明源参与
# B1 的双向比对：任一桥 .def 漏了某个 ab_* 导出，B1 立刻点名。
AB_COMMON_H = BRIDGE_DIR / "common/aurabridge.h"

BRIDGES = [
    ("asio", BRIDGE_DIR / "asio_bridge/AsioBridge.h",
     BRIDGE_DIR / "asio_bridge/AsioBridge.def"),
    ("vaio", BRIDGE_DIR / "vaio_bridge/VaioBridge.h",
     BRIDGE_DIR / "vaio_bridge/VaioBridge.def"),
    ("vb", BRIDGE_DIR / "vm_bridge/VmBridge.h",
     BRIDGE_DIR / "vm_bridge/VmBridge.def"),
]


def _arity(params: str) -> int:
    params = params.strip()
    return 0 if params in ("", "void") else len([p for p in params.split(",") if p.strip()])


def parse_bridge_header(path: Path) -> dict[str, int]:
    """桥头文件 / 统一契约头的导出声明 → {符号: 形参数}。

    先剥注释：三座桥的头文件里有大段带引号的 JSON 示例注释，不剥会误匹配。
    TLS-03：声明必须带返回类型/导出宏前缀（语句以类型 token 开头），
    内联函数体内的调用 `return asio_fake(1);` 不再被当声明登记。
    """
    text = strip_c_comments(path.read_text(encoding="utf-8", errors="replace"))
    # 预处理行（#define/#include）不是语句边界，剥掉再锚定
    text = re.sub(r"^\s*#.*$", "", text, flags=re.M)
    decls = {}
    for m in re.finditer(
            r"(?:^|[;{}])\s*([A-Za-z_][\w\s\*]*?)\b"
            r"((?:asio|vaio|vb|ab)_\w+)\s*\(([^;{}]*)\)\s*;",
            text, re.M):
        prefix, name = m.group(1).strip(), m.group(2)
        if not prefix or prefix.split()[-1] in (
                "return", "if", "while", "for", "sizeof", "case"):
            continue
        ar = _arity(m.group(3))
        if name in decls and decls[name] != ar:
            raise ValueError("同一符号两种元数：%s %d/%d" % (name, decls[name], ar))
        decls[name] = ar
    return decls


def parse_bridge_ffi(path: Path) -> tuple[dict[str, int], dict[str, int]]:
    """bridge_plugin_ffi.dart 的 `${prefix}<suffix>` 绑定。

    返 (必需, 可选)。判据：
      · 字段声明为 `late final X? _f;`（可空）+ 走 `_lookupYyy(...)` 帮助函数
        → 可选：老桥 DLL 没这个导出时 lookup 抛 ArgumentError 被 helper 吃掉，
        调用方回落。`_g` 系列 6 个属于这一类。
      · 其余 `late final X _f;` + 直接 `dylib.lookupFunction<...>` → 必需，
        少一个符号构造就抛。
    元数取自对应的 C 侧 typedef（`typedef _XxxC = Int32 Function(...)`），
    这样能和头文件声明直接比——Dart 签名漂移（E1 那类）也能被抓到。
    """
    raw = path.read_text(encoding="utf-8", errors="replace")
    flat = re.sub(r"\s+", " ", raw)

    arity_of = {}
    for m in re.finditer(r"typedef\s+(\w+)C\s*=\s*\w+(?:\s*<[^>]*>)?\s+Function\s*\(([^)]*)\)\s*;",
                         flat):
        arity_of[m.group(1)] = _arity(m.group(2))

    optional_fields = set(re.findall(r"late final[\w<>,\s]*?\?\s+(_\w+)\s*;", raw))

    required, optional = {}, {}
    # 直接 lookup：_f = dylib.lookupFunction<_SlotLoadC, _SlotLoadDart>('${prefix}xxx');
    for m in re.finditer(
            r"(_\w+)\s*=\s*dylib\.lookupFunction\s*<\s*(\w+)C\s*,\s*(\w+)Dart\s*>\s*"
            r"\(\s*'\$\{prefix\}([A-Za-z_0-9]+)'\s*\)", flat):
        field, ctype, suffix = m.group(1), m.group(2), m.group(4)
        target = optional if field in optional_fields else required
        target[suffix] = arity_of.get(ctype, -1)
    # 帮助函数形式：_f = _lookupXxx('${prefix}xxx');（一律可空）
    for m in re.finditer(r"(_\w+)\s*=\s*_lookup\w+\s*\(\s*'\$\{prefix\}([A-Za-z_0-9]+)'\s*\)",
                         flat):
        suffix = m.group(2)
        optional[suffix] = -1     # 帮助函数未暴露 C typedef，元数另比对
    return required, optional


def check_bridges(problems: list[str]) -> tuple[int, int]:
    """§7-5 三项：.def ↔ 头文件 1:1、Dart 必需符号齐全、元数一致。

    §7-2（P-028）追加两项：
      B4 桥侧期望 ABI 常量（kEngineAbiExpected）与引擎头 AURADSP_ABI 联动
         ——引擎升版忘改桥 → 桥启动时全量拒绝（宁可显式红不让静默错位）。
      B5 三桥 cpp 必须真的调用 auradsp_abi 做加载校验（防"清单齐了、校验没了"）。

    返回 (桥数, 总符号数)。失败时往 problems 里追加。
    """
    for p in (BRIDGE_FFI, PUMP_CORE_H):
        if not p.exists():
            problems.append("[B0] 缺少 %s" % p)
            return 0, 0
    required, optional = parse_bridge_ffi(BRIDGE_FFI)
    total = 0

    # B4：桥侧期望 ABI == 引擎 ABI（双头都读到才算数，缺一头照报）
    pump_text = strip_c_comments(
        PUMP_CORE_H.read_text(encoding="utf-8", errors="replace"))
    pump_vals = re.findall(r"kEngineAbiExpected\s*=\s*(\d+)", pump_text)
    m_eng = re.search(r"#define\s+AURADSP_ABI\s+(\d+)",
                      INTERNAL_H.read_text(encoding="utf-8", errors="replace"))
    if not pump_vals or not m_eng:
        problems.append("[B4] 找不到 ABI 常量定义（VmPumpCore.h kEngineAbiExpected "
                        "或 engine_internal.h AURADSP_ABI）")
    elif any(v != m_eng.group(1) for v in pump_vals):
        # TLS-05：全部定义逐个校验，不取首个匹配
        problems.append("[B4] 桥期望 ABI %s != 引擎 AURADSP_ABI %s"
                        "（引擎升版必须同步三桥并重建）"
                        % (pump_vals, m_eng.group(1)))

    for prefix, h_path, def_path in BRIDGES:
        if not h_path.exists() or not def_path.exists():
            problems.append("[B1] %s 桥缺少 %s 或 %s"
                            % (prefix, h_path.name, def_path.name))
            continue
        # B5：桥实现必须引用 auradsp_abi（加载后强校验，§7-2 P-028）
        cpp_path = h_path.with_suffix(".cpp")
        # TLS-05：剥注释后必须真的调用 auradsp_abi( 或经
        # GetProcAddress("auradsp_abi") 解析，注释/裸子串不算
        _cpp_raw = cpp_path.read_text(encoding="utf-8", errors="replace") \
            if cpp_path.exists() else ""
        _cpp_nocomment = re.sub(r"/\*.*?\*/", "", _cpp_raw, flags=re.S)
        _cpp_nocomment = re.sub(r"//[^\n]*", "", _cpp_nocomment)
        if not (re.search(r"\bauradsp_abi\s*\(",
                          strip_c_comments(_cpp_raw))
                or re.search(r'GetProcAddress\s*\([^)]*"auradsp_abi"',
                             _cpp_nocomment)):
            problems.append("[B5] %s 桥实现（%s）未引用 auradsp_abi ——"
                            "加载引擎后的 ABI 强校验丢失" % (prefix, cpp_path.name))
        try:
            header = parse_bridge_header(h_path)
            if AB_COMMON_H.exists():
                header.update(parse_bridge_header(AB_COMMON_H))  # ab_* 统一契约
        except ValueError as e:
            problems.append("[B1] %s 桥头文件解析失败：%s" % (prefix, e))
            continue
        exports = parse_def(def_path)
        total += len(exports)

        # B1：.def ↔ 头文件 1:1，双向都查（两个方向的漏法表现完全不同）
        for name in sorted(header.keys() - exports):
            problems.append("[B1] %s.def 漏导出 %s（头文件已声明，Dart 可能已在调用）"
                            % (prefix, name))
        for name in sorted(exports - header.keys()):
            problems.append("[B1] %s.def 导出了 %s，但头文件没有声明"
                            "（调用方 include 本头拿不到原型）" % (prefix, name))

        # B2：Dart 硬绑定的符号必须真的导出（少一个 → 构造抛 ArgumentError）
        for suffix, dart_ar in sorted(required.items()):
            sym = prefix + suffix
            if sym not in exports:
                problems.append("[B2] Dart 硬绑定 %s 在 %s.def 里没有导出"
                                "（asio/vaio 这类桥下插件槽会直接抛 ArgumentError）"
                                % (sym, prefix))
                continue
            # B3：元数一致（Dart typedef vs C 声明）
            if sym in header and dart_ar >= 0 and header[sym] != dart_ar:
                problems.append("[B3] 元数不一致 %s：头文件 %d 参 vs Dart %d 参"
                                % (sym, header[sym], dart_ar))

        # 可选符号（_g 系列）不存在不算错——那正是 ABI 协商的回落路径；
        # 存在性/元数已由 B1 的 1:1 检查覆盖，这里不再单查。

    return len(BRIDGES), total


def main() -> int:
    # TLS-02：argparse 严格解析——未知参数报错，双 only 互斥
    # （旧实现双传时零检查假绿、拼写错误静默忽略）。
    ap = argparse.ArgumentParser(
        description="C ABI / .def / Dart FFI / viz 帧布局一致性检查")
    group = ap.add_mutually_exclusive_group()
    group.add_argument("--viz-only", action="store_true",
                       help="只跑 viz 帧布局三项")
    group.add_argument("--bridges-only", action="store_true",
                       help="只跑三座桥清单三项")
    args = ap.parse_args()
    viz_only = args.viz_only
    bridges_only = args.bridges_only
    problems: list[str] = []
    n_exports = 0
    geometry_size = 0

    if not viz_only and not bridges_only:
        for p in (DEF_PATH, H_PATH, DART_PATH):
            if not p.exists():
                print(f"[FAIL] missing source: {p}")
                return 1

        exports = parse_def(DEF_PATH)
        try:
            header = parse_header(H_PATH)
            ffi = parse_ffi(DART_PATH)
        except ValueError as e:
            print(f"[FAIL] 声明解析失败：{e}")
            return 1
        n_exports = len(exports)

        # 1) .def 与 engine.h：每个导出必须有头声明，且元数一致
        for name in sorted(exports):
            if name not in header:
                problems.append(f".def 导出 {name} 在 auradsp_engine.h 无声明")
        for name in sorted(header):
            if name not in exports:
                problems.append(f"engine.h 声明 {name} 未列入 .def 导出")

        # 2) Dart FFI 与 .def：绑定集合必须与导出集合一一对应
        for name in sorted(exports):
            if name not in ffi:
                problems.append(f"导出 {name} 在 auradsp_ffi.dart 无绑定")
        for name in sorted(ffi):
            if name not in exports:
                problems.append(f"Dart 绑定 {name} 不是 .def 导出符号")

        # 3) 元数一致：engine.h 声明 vs Dart NativeFunction（E1 类漂移的机器防线）
        for name in sorted(set(header) & set(ffi)):
            if header[name] != ffi[name]:
                problems.append(
                    f"元数不一致 {name}: engine.h {header[name]} 参 vs "
                    f"ffi.dart {ffi[name]} 参"
                )

        # 3b) S4：version script（Linux .map）global 集与 .def 恒等
        n_map = 0
        if not MAP_PATH.exists():
            problems.append(f"version script 缺失：{MAP_PATH}")
        else:
            map_syms = parse_map(MAP_PATH)
            n_map = len(map_syms)
            for name in sorted(exports - map_syms):
                problems.append(f".def 导出 {name} 未列入 .map global")
            for name in sorted(map_syms - exports):
                problems.append(f".map global {name} 不是 .def 导出（多导出）")
        geometry_size = check_geometry(problems)

    # 4) §7-1 viz 帧布局
    frame_size, n_fields = 0, 0
    if not bridges_only:
        frame_size, n_fields = check_viz(problems)

    # 5) §7-5 三座桥：.def ↔ 头文件 ↔ Dart 必需/可选符号
    n_bridges, n_bridge_syms = 0, 0
    if not viz_only:
        n_bridges, n_bridge_syms = check_bridges(problems)

    if problems:
        if viz_only:
            scope = "viz 帧"
        elif bridges_only:
            scope = "三座桥 %d 个符号" % n_bridge_syms
        else:
            scope = f"导出 {n_exports} 个 + viz 帧 + 三座桥 {n_bridge_syms} 个符号"
        print(f"[FAIL] ABI 不一致（{scope}，问题 {len(problems)} 项）：")
        for p in problems:
            print(f"  - {p}")
        return 1

    if bridges_only:
        print(f"[PASS] 三座桥 ABI 一致：{n_bridge_syms} 个导出与头文件声明 1:1，"
              f"Dart 硬绑定符号齐全、元数一致")
        return 0
    print(f"[PASS] ABI 一致：.def/engine.h/ffi.dart 三处 {n_exports} 个符号逐一对应，"
          f"元数全部一致")
    print(f"[PASS] version script 一致：.map global 符号集与 .def 恒等"
          f"（{n_exports} 个）")
    print(f"[PASS] 几何快照布局一致：C/Dart 3 字段 / {geometry_size} 字节")
    print(f"[PASS] viz 帧布局一致：{n_fields} 字段 / {frame_size} 字节，"
          f"C 头 ↔ Python 镜像逐字段对齐，无重复镜像")
    print(f"[PASS] 三座桥 ABI 一致：{n_bridges} 座桥共 {n_bridge_syms} 个导出与头文件"
          f"声明 1:1，Dart 硬绑定符号齐全、元数一致")
    return 0


if __name__ == "__main__":
    sys.exit(main())
