# E 档错配清单：从 aoci.code.txt 直接算出（index score --dim escale 在
# Volumes v1 布局下被 CLI 写入路径拒绝，只能本地复算）。
#
# 口径必须与 AOCI 校验一致：按文件实际行数映射
#   T < 100 <= S < 200 <= M < 400 <= L
#
# 用法: python tools/probes/aoci_e_scale_report.py [--json out.json]
import json
import re
import sys
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = Path(__file__).resolve().parents[2]
INDEX = ROOT / "aoci.code.txt"


def expected_e(lines: int) -> str:
    if lines >= 400:
        return "L"
    if lines >= 200:
        return "M"
    if lines >= 100:
        return "S"
    return "T"


def parse_index():
    """返回 ([(目录, 文件名, 标签E, 完整行, 行号)], 未解析行数)。
    TLS-132：未解析行计数报告，不静默跳过少报。"""
    cur_dir = ""
    out = []
    unparsed = 0
    for no, line in enumerate(INDEX.read_text(encoding="utf-8").splitlines(), 1):
        if line.startswith("===") and line.endswith("/==="):
            cur_dir = line[3:-4]
            continue
        if not line.strip():
            continue
        m = re.match(r"^(.+?)\[[A-Z]{2}\d([A-Z])\]: ", line)
        if m:
            out.append((cur_dir, m.group(1), m.group(2), line, no))
        elif "[" in line and "]:" in line:
            # 形似条目却解析不了：计数（纯说明行不计）
            unparsed += 1
    return out, unparsed


def resolve_dir(cur_dir: str) -> Path | None:
    """TLS-132：卷头是生成机上的绝对路径，换克隆 relative_to
    必崩。容错：本仓内相对化；否则取能在本仓找到的最长后缀。"""
    if not cur_dir:
        return Path(".")
    p = Path(cur_dir)
    try:
        return p.relative_to(ROOT)
    except ValueError:
        pass
    parts = p.parts
    for i in range(len(parts)):
        cand = Path(*parts[i:])
        if (ROOT / cand).is_dir():
            return cand
    return None


def main() -> int:
    entries, unparsed = parse_index()
    mismatched = []
    missing_files = 0
    unresolved_dirs = 0
    for cur_dir, name, e, line, no in entries:
        rel = resolve_dir(cur_dir)
        if rel is None:
            unresolved_dirs += 1
            continue
        path = rel / name if str(rel) not in ("", ".") else Path(name)
        full = ROOT / path
        if not full.is_file():
            missing_files += 1
            continue
        try:
            lines = sum(1 for _ in full.open("rb"))
        except OSError:
            continue
        exp = expected_e(lines)
        if exp != e:
            mismatched.append({
                "path": path.as_posix(),
                "actual": e,
                "expected": exp,
                "file_lines": lines,
                "index_line": no,
            })

    by_kind = {}
    for it in mismatched:
        key = f"{it['actual']}->{it['expected']}"
        by_kind[key] = by_kind.get(key, 0) + 1

    print(f"entries={len(entries)} mismatched={len(mismatched)} "
          f"missing_files={missing_files} unparsed_lines={unparsed} "
          f"unresolved_dirs={unresolved_dirs}")
    print("按档位变化分布:")
    for k in sorted(by_kind, key=lambda x: -by_kind[x]):
        print(f"  {k:8s} {by_kind[k]}")

    if "--json" in sys.argv:
        out = sys.argv[sys.argv.index("--json") + 1]
        Path(out).write_text(
            json.dumps(mismatched, ensure_ascii=False, indent=2), encoding="utf-8")
        print(f"written {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
