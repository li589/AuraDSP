# 全量校验：所有生成的 .milk 是否符合 projectM comp shader 的作用域规则。
#
# 规则（2026-12-14 踩坑定罪）：
#   1. comp 里出现的标识符必须是 builtin / 本地声明 / q 变量；
#   2. per_frame 里的自定义中间变量**不会**跨到 comp，必须写进 qN；
#   3. comp_1 必须是 shader_body，comp_2 是 `{`，最后一行是 `}`；
#   4. PSVERSION 必须为 2（comp shader 需要）。
import pathlib
import re
import sys

# 本文件在 tools/gen/ -> 上跳两层是仓库根
ROOT = pathlib.Path(__file__).resolve().parents[2]
MILK = ROOT / "assets" / "milkdrop"

BUILTINS = {
    "float", "float2", "float3", "float4", "int", "bool", "for", "if",
    "return", "ret", "uv", "time", "texsize", "shader_body", "fragColor",
    "sin", "cos", "tan", "atan", "atan2", "asin", "acos", "length", "abs",
    "min", "max", "smoothstep", "step", "clamp", "lerp", "mix", "frac",
    "fract", "floor", "ceil", "dot", "pow", "sqrt", "exp", "log", "mod",
    "sign", "true", "false", "break", "continue", "else", "while", "const",
    # 成员访问 .x/.y/.z/.w 的右侧不是独立标识符
    "x", "y", "z", "w", "xy", "xyz", "zw",
    # projectM comp shader 的 uniform（来自 PresetShaderHeaderGlsl330.inc）
    "rand_frame", "rand_preset", "uv_orig", "hue_shader",
}
# _c0.._c13 是 projectM 提供的通用常量槽；_c7.xy ≈ 屏幕分辨率
BUILTINS |= {f"_c{i}" for i in range(14)}


def check(path: pathlib.Path) -> list[str]:
    text = path.read_text(encoding="utf-8", errors="replace")
    problems = []

    keys = {}
    comp = []
    for ln in text.splitlines():
        m = re.match(r"^([A-Za-z_][\w]*)=(.*)$", ln)
        if m:
            keys[m.group(1)] = m.group(2)
        m2 = re.match(r"^comp_(\d+)=`(.*)$", ln)
        if m2:
            comp.append((int(m2.group(1)), m2.group(2)))

    if keys.get("PSVERSION") != "2":
        problems.append(f"PSVERSION={keys.get('PSVERSION', '缺')}（应为 2）")
    if not comp:
        return problems + ["没有 comp 块"]

    comp.sort()
    if comp[0][1].strip() != "shader_body":
        problems.append(f"comp_1 应为 shader_body，实际 {comp[0][1]!r}")
    if comp[1][1].strip() != "{":
        problems.append(f"comp_2 应为 '{{'，实际 {comp[1][1]!r}")
    if comp[-1][1].strip() != "}":
        problems.append(f"最后一行 comp 应为 '}}'，实际 {comp[-1][1]!r}")

    # 连续性：comp_N 编号必须从 1 连续
    idx = [i for i, _ in comp]
    if idx != list(range(1, len(idx) + 1)):
        problems.append(f"comp 编号不连续：{idx[:5]}...")

    body = "\n".join(c for _, c in comp[2:-1] if c.strip())
    declared = set()
    for ln in body.splitlines():
        for m in re.finditer(r"\b(?:float[234]?|int|bool)\s+(\w+)", ln):
            declared.add(m.group(1))

    # projectM 在 comp shader 开头用 #define 注入这些名字，
    # 局部变量再用同名会被预处理器替换成语法错误（`float ang = …` →
    # `float _rad_ang.y = …`），整个预设渲染成纯色。
    # 2026-12-14 实测：ring 模板用了 ang，17 个预设因此黑屏。
    RESERVED = {"uv", "uv_orig", "rad", "ang", "hue_shader"}
    for ln in body.splitlines():
        for m in re.finditer(r"\b(?:float[234]?|int|bool)\s+(\w+)\s*=", ln):
            if m.group(1) in RESERVED:
                problems.append(
                    f"局部变量用了 projectM 保留名 {m.group(1)!r}（会被 #define 破坏）")

    used = set(re.findall(r"\b([A-Za-z_]\w*)\b", body))
    undeclared = sorted(
        u for u in used
        if u not in declared and u not in BUILTINS
        and not re.fullmatch(r"q\d+", u) and not u.isdigit())
    if undeclared:
        problems.append(f"comp 引用未定义标识符：{undeclared}")

    # texsize 在 comp shader 里**不存在**（只在 warp 侧），引用即编译失败。
    if "texsize" in body:
        problems.append("comp 引用了 texsize（comp 域无此 uniform，应用 _c7.xy）")

    # 2026-12-16 实测定罪（黑屏第二批根因）：
    #   * fract() 会让整幅画面约 1.6 秒后归零；
    #   * step() 驱动的 mix() 硬切换（高频不连续）同样会衰减到 0。
    # 两者都已在生成器里改成 sin / 纯加法，这里静态拦截防止回潮。
    if re.search(r"\bfract\s*\(", body):
        problems.append(
            "comp 用了 fract()（实测会让画面数秒后归零，改用 sin 写法）")
    if re.search(r"\bmix\s*\(", body) and re.search(r"\bstep\s*\(", body):
        problems.append(
            "comp 同时用了 mix() 与 step()（hard switch 会衰减到 0，改纯加法）")

    return problems


def main() -> int:
    bad = 0
    total = 0
    for f in sorted(MILK.rglob("*.milk")):
        total += 1
        probs = check(f)
        if probs:
            bad += 1
            if bad <= 10:
                print(f"  FAIL {f.relative_to(MILK)}")
                for p in probs:
                    print(f"        {p}")
    print(f"\n总计 {total} 个，问题 {bad} 个")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
