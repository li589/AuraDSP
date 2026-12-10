# 校验脚本：按 AOCI 配额算 Entry 的 rune/token，避免提交被拒。
# 用法: python tools/probe/aoci_entry_lint.py < entries.txt
import re
import sys

LIMITS = {
    "R": {1: 200, 5: 360, 8: 360, 9: 360},   # 字/项上限（统一按最严档展示）
    "A": {1: 400, 5: 400, 8: 400, 9: 400},
}
S_LIMIT = {1: 50, 5: 200, 7: 200, 8: 600, 9: 600}
F_LIMIT = 160
R_MAX_ITEMS = 8
A_MAX_ITEMS = 6


def tokens(text: str) -> int:
    return (len(text.encode("utf-8")) + 2) // 3


def check_line(line: str) -> list[str]:
    line = line.strip()
    if not line or line.startswith("#"):
        return []
    errs = []
    # 文件名可含 '.' 与 '/'，标签固定三位 A+B+C 形态，故用非贪婪 + 锚定
    m = re.match(
        r"^(?P<name>.+?)\[(?P<a>[A-Z])(?P<b>[A-Z])(?P<c>\d)(?P<e>[A-Z])\]: "
        r"F:(?P<f>.*?) \| R:(?P<r>.*?) \| A:(?P<ao>.*?) \| S:(?P<s>.*)$",
        line,
    )
    if not m:
        return ["格式不匹配: " + line[:80]]
    d = m.groupdict()
    name, a, c, e = d["name"], d["a"], int(d["c"]), d["e"]
    f, r, ao, s = d["f"], d["r"], d["ao"], d["s"]
    if len(f) > F_LIMIT:
        errs.append(f"F {len(f)}>{F_LIMIT}")
    r_items = [] if r.strip() == "-" else [x for x in r.split(",") if x.strip()]
    if len(r_items) > R_MAX_ITEMS:
        errs.append(f"R 项数 {len(r_items)}>{R_MAX_ITEMS}")
    r_cap = 360 if c >= 5 else 200
    if len(r) > r_cap:
        errs.append(f"R {len(r)}>{r_cap}")
    for it in r_items:
        if not (it.startswith("code:") or it.startswith("database://")):
            errs.append(f"R 非规范身份: {it}")
    a_items = [] if ao.strip() == "-" else [x for x in ao.split(";") if x.strip()]
    if len(a_items) > A_MAX_ITEMS:
        errs.append(f"A 项数 {len(a_items)}>{A_MAX_ITEMS}")
    if len(ao) > 400:
        errs.append(f"A {len(ao)}>400")
    # S 配额按 C 分档（口径取自 aoci.meta.txt：#S配额 C9-8≤600 C7-4≤200 C3-1≤50）
    if c >= 8:
        s_cap = 600
    elif c >= 4:
        s_cap = 200
    else:
        s_cap = 50
    if s.strip() != "-" and len(s) > s_cap:
        errs.append(f"S {len(s)}>{s_cap} (C{c})")
    return errs


def main() -> int:
    bad = 0
    n = 0
    for line in sys.stdin.read().splitlines():
        if not line.strip() or line.strip().startswith("#"):
            continue
        n += 1
        errs = check_line(line)
        if errs:
            bad += 1
            head = line[:60].replace("\n", " ")
            print(f"[FAIL] {head} ... :: " + "; ".join(errs))
    print(f"checked={n} failed={bad}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
