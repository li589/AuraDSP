# -*- coding: utf-8 -*-
"""smoke_rt_state_discipline — 控制侧钩子不得直写 RT 状态（R-03 纪律门禁）。

背景：R-03（登记于《全量代码审查-2026-11-23》R-03 条与闭合报告 §2.4）是
在册未修的纪律不一致项——参数钩子（控制线程）直写 RT 线程每块读改写的
平滑量：

  hook_reverb_autogain → h->rev_ag_in / rev_ag_out / rev_ag_comp
  hook_spatial_autogain → h->spat_ag_in / spat_ag_out / spat_ag_comp

违反 P-047 L-02（控制侧任何结构变更路径必须同持 jdsp_lock / 不得跨线程写
RT 状态）。2026-12-11 已修为「控制线程只发请求、RT 线程消费复位」，形态
与 gate 的 gate_ag_reset_req 一致。

本门禁守住这条纪律，防止回潮：

  R1 引擎参数钩子（engine/engine_param_table.h 的 hook_* 函数）只允许写
     ① engine_internal.h 里声明为 std::atomic<...> 的成员，或
     ② 两枚**控制侧独占**标志（bass_mode_applied / spatial_style_applying，
        RT 线程从不读，已逐处核对）。
  R2 R-03 专项：混响/空间两个 autogain 钩子必须发复位请求，且不得直写
     对应的 RT 平滑量。
  R3 请求必须有人消费：RT 侧（dsp_mc_reverb.cpp / dsp_spatial.cpp）必须
     有对应的 exchange()——否则请求会永远挂着，复位静默失效。
  R4 RT 平滑量在控制侧文件里不得作为赋值目标出现。

反向自检：脚本用一段合成违规钩子证明扫描器真的会判红（非恒真门禁）。
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TABLE = os.path.join(ROOT, "engine", "engine_param_table.h")
INTERNAL = os.path.join(ROOT, "engine", "engine_internal.h")
REVERB = os.path.join(ROOT, "engine", "dsp", "dsp_mc_reverb.cpp")
SPATIAL = os.path.join(ROOT, "engine", "dsp", "dsp_spatial.cpp")

# 控制侧独占标志：RT 线程不读，允许钩子直写（各有注释说明用途）。
CONTROL_ONLY = {
    "bass_mode_applied": "bass 模式是否已下推（控制侧记账，RT 不读）",
    "spatial_style_applying": "空间风格应用中的重入抑制（控制侧标志，RT 不读）",
}

# RT 线程每块读改写的平滑量（控制侧不得直写）。
RT_SMOOTH = ("rev_ag_in", "rev_ag_out", "rev_ag_comp",
             "spat_ag_in", "spat_ag_out", "spat_ag_comp")

FAIL = []


def check(name, cond, detail=""):
    print(("PASS  " if cond else "FAIL  ") + name + ("  " + detail if detail and not cond else ""))
    if not cond:
        FAIL.append(name)


def strip_comments(text):
    """词法感知去注释：字符串/字符字面量内的 // 与 /* */ 不当注释
    （旧正则版会把 `const char* u="http://x"; h->rev_ag_comp=1;` 整行吞掉）。
    注释替换为等长空白，下标不变。"""
    out = list(text)
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch in "\"'":
            i += 1
            while i < n and text[i] != ch:
                i += 2 if text[i] == "\\" else 1
            i += 1
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                out[i] = " "
                i += 1
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            end = n if end < 0 else end + 2
            for k in range(i, end):
                if out[k] != "\n":
                    out[k] = " "
            i = end
        else:
            i += 1
    return "".join(out)


def _body_at(text, brace):
    depth, j = 0, brace
    while j < len(text):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return len(text)


def hook_bodies(text):
    """{hook 名: 函数体}。不限定 static（去掉 static 也曾绕过扫描）。"""
    out = {}
    for m in re.finditer(r"(?:static\s+|inline\s+)*void\s+(hook_[A-Za-z0-9_]*)\s*\([^)]*\)\s*\{", text):
        out[m.group(1)] = text[m.start():_body_at(text, m.end() - 1)]
    return out


def all_function_bodies(text):
    """{函数名: 函数体}（文件内 static/普通函数，helper 传递分析用）。"""
    out = {}
    pat = re.compile(
        r"(?:^|\n)\s*(?:static\s+|inline\s+)*[A-Za-z_][\w:<>,*& ]*?\b"
        r"([A-Za-z_][A-Za-z0-9_]*)\s*\([^;{}]*\)\s*\{")
    for m in pat.finditer(text):
        if m.group(1) in ("if", "while", "for", "switch"):
            continue
        out.setdefault(m.group(1), text[m.start():_body_at(text, m.end() - 1)])
    return out


# 结构体容器根：h->p.* 是参数原子集、h->jdsp.* 是 vendor 结构（既有
# 下推形态，setter 侧同款）；成员写不按根字段判，但根为 RT 平滑量时照判。
STRUCT_ROOTS = {"p", "jdsp"}

_WRITE_RE = re.compile(
    r"(?:\+\+|--)\s*h\s*->\s*([A-Za-z_][A-Za-z0-9_]*)"
    r"|h\s*->\s*([A-Za-z_][A-Za-z0-9_]*)"
    r"(?:\s*\.\s*[A-Za-z_][A-Za-z0-9_]*|\s*\[[^\]]*\])*"
    r"\s*(?:\+\+|--|\+=|-=|\*=|/=|%=|&=|\|=|\^=|<<=|>>=|=(?!=))"
    r"|\b(?:memset|memcpy|memmove|strcpy|strncpy|strcat)\s*\(\s*&?\s*"
    r"h\s*->\s*([A-Za-z_][A-Za-z0-9_]*)"
    r"|\*\s*\(\s*h\s*->\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)\s*=(?!=)")


def writes_in(body):
    """函数体里对 h->x 的写目标根字段：覆盖 =/复合赋值/++/--/成员/下标/
    空格形态/memset 类/解引用写（TST1-10 绕过形态）。"""
    out = set()
    for m in _WRITE_RE.finditer(body):
        out.add(next(g for g in m.groups() if g))
    # 引用别名：auto& r = h->x; r = ... / r++
    for m in re.finditer(r"(?:auto|float|double|int\w*|bool)\s*&\s*(\w+)\s*=\s*h\s*->\s*(\w+)", body):
        alias, field = m.groups()
        if re.search(r"\b%s\s*(?:\+\+|--|\+=|-=|\*=|/=|=(?!=))" % re.escape(alias), body):
            out.add(field)
    return out


def scan(table_text, internal_text):
    atomic = set(re.findall(r"std::atomic<[^>]+>\s+([A-Za-z_][A-Za-z0-9_]*)", internal_text))
    bodies = hook_bodies(table_text)
    helpers = all_function_bodies(table_text)
    bad = []

    def collect(body, seen):
        """本函数写 + 被调用 helper 的传递写（helper 内写曾绕过）。"""
        ws = set(writes_in(body))
        for callee in re.findall(r"\b([A-Za-z_][A-Za-z0-9_]*)\s*\(", body):
            if callee in helpers and callee not in seen and callee not in bodies:
                seen.add(callee)
                ws |= collect(helpers[callee], seen)
        return ws

    for name, body in sorted(bodies.items()):
        for w in sorted(collect(body, set())):
            if w in atomic or w in CONTROL_ONLY or w in STRUCT_ROOTS:
                continue
            bad.append("%s → h->%s" % (name, w))
    return bodies, bad


def exchange_consumed(text, field):
    """exchange(false) 的返回值必须被用（if 条件/赋值/return），
    裸语句 `h->x.exchange(false);` 丢弃结果不算消费。"""
    code = strip_comments(text)
    for m in re.finditer(re.escape(field) + r"\s*\.\s*exchange\s*\(\s*false\b", code):
        before = code[max(0, m.start() - 80):m.start()]
        if re.search(r"(?:if\s*\(|=\s*|return\s+|&&\s*|\|\|\s*|!\s*)$",
                     before.rstrip() + " ") or re.search(
                         r"(?:if\s*\([^;]*|=\s*[^;]*|return\s+[^;]*)$", before):
            return True
    return False


def main() -> int:
    for path in (TABLE, INTERNAL, REVERB, SPATIAL):
        if not os.path.isfile(path):
            check("源文件存在：%s" % os.path.basename(path), False, path)
            return 1

    with open(TABLE, encoding="utf-8") as fh:
        table_raw = fh.read()
    with open(INTERNAL, encoding="utf-8") as fh:
        internal_raw = fh.read()
    with open(REVERB, encoding="utf-8") as fh:
        reverb = fh.read()
    with open(SPATIAL, encoding="utf-8") as fh:
        spatial = fh.read()

    table = strip_comments(table_raw)
    internal = strip_comments(internal_raw)

    bodies, bad = scan(table, internal)
    check("扫描到参数钩子", len(bodies) >= 30, "共 %d 个" % len(bodies))
    check("R1 钩子只写原子成员或控制侧独占标志",
          not bad, "违规 %d 处：%s" % (len(bad), "; ".join(bad[:6])))

    # R2：R-03 专项。
    rev_hook = bodies.get("hook_reverb_autogain", "")
    spa_hook = bodies.get("hook_spatial_autogain", "")
    check("R2 混响 autogain 钩子发复位请求 store(true)",
          re.search(r"rev_ag_reset_req\s*\.\s*store\s*\(\s*true\b", rev_hook) is not None,
          "未找到 rev_ag_reset_req.store(true")
    check("R2 空间 autogain 钩子发复位请求 store(true)",
          re.search(r"spat_ag_reset_req\s*\.\s*store\s*\(\s*true\b", spa_hook) is not None,
          "未找到 spat_ag_reset_req.store(true")
    check("R2 混响钩子不再直写 RT 平滑量",
          not any(("rev_ag_" + s) in writes_in(rev_hook) for s in ("in", "out", "comp")),
          str(sorted(writes_in(rev_hook))))
    check("R2 空间钩子不再直写 RT 平滑量",
          not any(("spat_ag_" + s) in writes_in(spa_hook) for s in ("in", "out", "comp")),
          str(sorted(writes_in(spa_hook))))

    # R3：RT 侧必须消费请求。
    check("R3 混响 RT 侧消费复位请求（exchange(false) 返回值被用）",
          exchange_consumed(reverb, "rev_ag_reset_req"))
    check("R3 空间 RT 侧消费复位请求（exchange(false) 返回值被用）",
          exchange_consumed(spatial, "spat_ag_reset_req"))

    # R4：RT 平滑量在控制侧文件里不得作为赋值目标。
    ctrl_hits = []
    for name, body in bodies.items():
        for w in writes_in(body):
            if w in RT_SMOOTH:
                ctrl_hits.append("%s → h->%s" % (name, w))
    check("R4 RT 平滑量无控制侧赋值", not ctrl_hits, "; ".join(ctrl_hits))

    # 反向自检：合成违规钩子必须被判红。
    fake_table = """
static void hook_bad_example(auradsp_handle h) {
    h->rev_ag_comp = 1.0;
    h->totally_new_rt_field = 2.0;
}
"""
    _, fake_bad = scan(fake_table, internal)
    check("反向自检：违规钩子被判红", len(fake_bad) == 2, "实得 %d：%s" % (len(fake_bad), fake_bad))
    # TST1-10 绕过形态逐一必须被检出。
    bypasses = {
        "h->x++": "static void hook_a(auradsp_handle h){ h->rev_ag_comp++; }",
        "成员写": "static void hook_a(auradsp_handle h){ h->rev_ag_state.comp = 1; }",
        "下标写": "static void hook_a(auradsp_handle h){ h->rev_ag_buf[0] = 1; }",
        "空格形态": "static void hook_a(auradsp_handle h){ h -> rev_ag_comp = 1; }",
        "复合赋值": "static void hook_a(auradsp_handle h){ h->rev_ag_comp += 1; }",
        "helper 内写": ("static void poke(auradsp_handle h){ h->rev_ag_comp = 1; }\n"
                        "static void hook_a(auradsp_handle h){ poke(h); }"),
        "memset": "static void hook_a(auradsp_handle h){ memset(&h->rev_ag_comp,0,4); }",
        "字符串含 // 后同行写": ('static void hook_a(auradsp_handle h){ const char* u="http://x";'
                                 ' h->rev_ag_comp = 1; }'),
        "非 static hook": "void hook_a(auradsp_handle h){ h->rev_ag_comp = 1; }",
        "引用别名写": "static void hook_a(auradsp_handle h){ auto& r = h->rev_ag_comp; r = 1; }",
    }
    for label, src in bypasses.items():
        _, bb = scan(strip_comments(src), internal)
        check("反向自检（绕过形态）：%s 被检出" % label, bool(bb), "bad=%s" % bb)
    check("反向自检：exchange(false) 裸语句丢弃返回值不算消费",
          not exchange_consumed("void f(){ h->rev_ag_reset_req.exchange(false); }",
                                "rev_ag_reset_req"))
    check("反向自检：exchange(false) 在 if 中算消费",
          exchange_consumed("void f(){ if (h->rev_ag_reset_req.exchange(false)) {} }",
                            "rev_ag_reset_req"))

    print("RESULT: " + ("PASS" if not FAIL else "FAIL"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
