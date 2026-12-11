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
    """去掉 // 与 /* */ 注释，避免注释里的花括号/赋值干扰扫描。"""
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//[^\n]*", " ", text)
    return text


def hook_bodies(text):
    """返回 {hook 名: 函数体}（大括号配平，跳过注释）。"""
    out = {}
    for m in re.finditer(r"static void (hook_[A-Za-z0-9_]*)\s*\([^)]*\)\s*\{", text):
        depth, j = 0, m.end() - 1
        while j < len(text):
            if text[j] == "{":
                depth += 1
            elif text[j] == "}":
                depth -= 1
                if depth == 0:
                    break
            j += 1
        out[m.group(1)] = text[m.start():j + 1]
    return out


def writes_in(body):
    """函数体里对 h->x 的赋值目标。"""
    return set(re.findall(r"h->([A-Za-z_][A-Za-z0-9_]*)\s*(?==[^=]|\+=|-=|\*=|/=)", body))


def scan(table_text, internal_text):
    atomic = set(re.findall(r"std::atomic<[^>]+>\s+([A-Za-z_][A-Za-z0-9_]*)", internal_text))
    bodies = hook_bodies(table_text)
    bad = []
    for name, body in sorted(bodies.items()):
        for w in sorted(writes_in(body)):
            if w in atomic or w in CONTROL_ONLY:
                continue
            bad.append("%s → h->%s" % (name, w))
    return bodies, bad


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
    check("R2 混响 autogain 钩子发复位请求",
          "rev_ag_reset_req" in rev_hook, "未找到 rev_ag_reset_req")
    check("R2 空间 autogain 钩子发复位请求",
          "spat_ag_reset_req" in spa_hook, "未找到 spat_ag_reset_req")
    check("R2 混响钩子不再直写 RT 平滑量",
          not any(("rev_ag_" + s) in writes_in(rev_hook) for s in ("in", "out", "comp")),
          str(sorted(writes_in(rev_hook))))
    check("R2 空间钩子不再直写 RT 平滑量",
          not any(("spat_ag_" + s) in writes_in(spa_hook) for s in ("in", "out", "comp")),
          str(sorted(writes_in(spa_hook))))

    # R3：RT 侧必须消费请求。
    check("R3 混响 RT 侧消费复位请求", "rev_ag_reset_req.exchange(" in strip_comments(reverb))
    check("R3 空间 RT 侧消费复位请求", "spat_ag_reset_req.exchange(" in strip_comments(spatial))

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

    print("RESULT: " + ("PASS" if not FAIL else "FAIL"))
    return 1 if FAIL else 0


if __name__ == "__main__":
    sys.exit(main())
