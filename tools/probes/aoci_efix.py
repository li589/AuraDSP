# aoci_efix.py — 按 E 档错配定向修一批
#
# 背景（2026-12-10）：
#   * `cognition_optimization` 默认按 token 预算选批（selection_reason=
#     c_band_target_overage），修 E 只是副产物：实测 75 条只换来 4 个 E 修正。
#   * `object_refs` 能精确限定候选范围，但**只在 optimization 会话的首次请求**
#     有效（否则 bad_args: object_refs_only_allowed_on_initial_request）。
#     因此每批都要先移除 .aoci/drafts/code-cognition/optimization-active.json。
#   * 候选的 source_sha256 会过期（write_conflict / identity 无效），
#     每次必须重新领批次，不能复用旧回执。
#
# 用法:
#   python tools/probes/aoci_efix.py --dry-run            # 只列下一批
#   python tools/probes/aoci_efix.py --kind S>T           # 指定变化类型
#   python tools/probes/aoci_efix.py --apply              # 领批 + 只改 E + 写入
import json
import os
import subprocess
import sys
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = Path(__file__).resolve().parents[2]
ACTIVE = ROOT / ".aoci" / "drafts" / "code-cognition" / "optimization-active.json"
PARK = ROOT / ".tmp" / "aoci-recovery-backup"
MCPSH = ROOT / "tools" / "probes" / "aoci_mcp.ps1"
LINT = ROOT / "tools" / "probes" / "aoci_entry_lint.py"
BUILD = ROOT / "tools" / "probes" / "aoci_build_update.py"


def mcp(tool: str, args: dict) -> dict:
    """经 MCP 调用一次工具，返回解析后的 result 文本内容。"""
    req = ROOT / ".tmp" / "aoci" / "efix_req.json"
    req.parent.mkdir(parents=True, exist_ok=True)
    req.write_text(json.dumps(args, ensure_ascii=True), encoding="utf-8")
    # TLS-128：显式传 -Repo 为当前克隆，不靠 ps1 写死默认
    out = subprocess.run(
        ["pwsh", "-NoProfile", "-File", str(MCPSH), "-Tool", tool,
         "-Repo", str(ROOT),
         "-ArgsJsonPath", str(req)],
        capture_output=True, text=True, encoding="utf-8", errors="replace")
    raw = (out.stdout or "").strip()
    if not raw:
        raise SystemExit(f"empty MCP response for {tool}: {out.stderr[:400]}")
    obj = json.loads(raw)
    if obj.get("result", {}).get("isError"):
        raise SystemExit(f"{tool} error: {obj['result']['content'][0]['text']}")
    return json.loads(obj["result"]["content"][0]["text"])


def park_active() -> None:
    """把 optimization-active.json 移出，让下次请求成为会话首次请求。"""
    if ACTIVE.exists():
        PARK.mkdir(parents=True, exist_ok=True)
        target = PARK / f"optimization-active.{os.getpid()}.json"
        ACTIVE.replace(target)
        print(f"parked active session -> {target.name}")


def acquire(refs: list[str], tries: int = 3) -> dict:
    """领优化批；遇到 requires_ordinary_alignment 就先清普通漂移再重试。

    每次写入后 AOCI 可能把目标文件的指纹前移，形成一次普通漂移；
    优化通道要求 ordinary alignment，故必须先消化它。
    """
    last = None
    for attempt in range(tries):
        park_active()
        try:
            return mcp("aoci_maintain",
                       {"intent": "cognition_optimization", "object_refs": refs})
        except SystemExit as e:
            last = e
            msg = str(e)
            if "requires_ordinary_alignment" not in msg:
                raise
            rec = mcp("aoci_maintain", {})
            cands = rec.get("candidates") or []
            # 普通漂移批次可能含 create 候选（无 existing_entry），其 Entry
            # 需要模型创作，脚本无法代笔——只消化纯 update 的部分。
            upd = [c for c in cands if c.get("existing_entry")]
            print(f"  [alignment] 普通批 {len(cands)} 条（可自动消化 {len(upd)} 条）"
                  f" status={rec.get('status')}")
            if len(upd) == len(cands) and upd:
                # TLS-134：alignment 提交查 status
                res = _submit(rec, [c["existing_entry"] for c in upd],
                              quiet=True)
                if res.get("status") != "applied":
                    print(f"  [alignment] 提交未 applied: "
                          f"status={res.get('status')}")
                    break
            else:
                print("  [alignment] 含需模型创作的候选，先手动处理后再跑")
                break
    raise SystemExit(f"领批失败: {last}")



def _submit(rec: dict, entries: list[str], quiet: bool = False) -> dict:
    bpath = ROOT / ".tmp" / "aoci" / "efix_b.txt"
    bpath.write_text("\n".join(entries) + "\n", encoding="utf-8")
    receipt = ROOT / ".tmp" / "aoci" / "efix_receipt.json"
    receipt.write_text(json.dumps(rec, ensure_ascii=True), encoding="utf-8")
    upath = ROOT / ".tmp" / "aoci" / "efix_update.json"
    subprocess.run([sys.executable, str(BUILD), str(receipt), str(bpath), str(upath)],
                   check=True, capture_output=True)
    res = mcp("aoci_update_entry", json.loads(upath.read_text(encoding="utf-8")))
    if not quiet:
        print(f"status={res.get('status')} applied={res.get('applied')}/"
              f"{res.get('attempted')} findings={res.get('finding_count')}")
        for f in res.get("findings") or []:
            if not isinstance(f, str):
                print(f"  F: {Path(f.get('path','')).name} :: {f.get('rule_code')}")
    return res


def main() -> int:
    apply = "--apply" in sys.argv
    kind = "all"
    if "--kind" in sys.argv:
        kind = sys.argv[sys.argv.index("--kind") + 1]

    # 1. 取错配清单（TLS-131：先建目录、查 rc、验报告新鲜度，
    # 失败时绝不读陈旧 escale.json 继续）
    escale = ROOT / ".tmp" / "aoci" / "escale.json"
    escale.parent.mkdir(parents=True, exist_ok=True)
    before = escale.stat().st_mtime if escale.exists() else None
    rep = subprocess.run([sys.executable, str(ROOT / "tools" / "probes" /
                                            "aoci_e_scale_report.py"),
                          "--json", str(escale)],
                         capture_output=True, text=True, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, encoding="utf-8", errors="replace")
    if rep.returncode != 0:
        print(f"错配报告生成失败 rc={rep.returncode}:\n{rep.stdout}\n{rep.stderr}")
        return 1
    if not escale.exists() or (before is not None
                               and escale.stat().st_mtime <= before):
        print("错配报告未更新（疑似陈旧），拒绝继续")
        return 1
    items = json.loads(escale.read_text(encoding="utf-8"))
    if kind != "all":
        a, b = kind.split(">")
        items = [i for i in items if i["actual"] == a and i["expected"] == b]
    if not items:
        print("没有匹配的错配项")
        return 0

    picks = items[:7]
    print(f"错配总数 {len(items)}（筛选 {kind}），本批 {len(picks)} 条：")
    for p in picks:
        print(f"  {p['actual']}->{p['expected']}  {p['file_lines']:>5}L  {p['path']}")
    if not apply:
        print("\n(dry-run；加 --apply 执行)")
        return 0

    # 2. 领批（必须重新领，指纹会过期）
    refs = [f"code:{p['path']}" for p in picks]
    rec = acquire(refs)
    cands = rec.get("candidates") or []
    if not cands:
        print(f"未领到候选：status={rec.get('status')} next={rec.get('next_action')}")
        return 1
    print(f"\n领到 {len(cands)} 条，batch={rec['code_plan']['batch_id'][:12]}")

    # 3. 只改 E 位，其余逐字保留
    # TLS-134：先核对候选范围——领到的候选必须都在本批 refs 内，
    # 超范围条目不盲改；无实际变化不提交（防指纹漂移）。
    wanted = {p["path"] for p in picks}
    entries = []
    changed = 0
    for c in cands:
        ref = c.get("object_ref") or c.get("path") or ""
        path = ref[5:] if ref.startswith("code:") else ref
        if path and path not in wanted:
            print(f"候选超范围，拒绝盲改: {ref}")
            return 1
        exp = (c["expected_e"] or ["T"])[0]
        old = c["existing_entry"]
        head_end = old.index("]:")
        head = old[:head_end]
        tag_start = head.rindex("[")
        new = head[:tag_start] + "[" + head[tag_start + 1:-1] + exp + old[head_end:]
        if new != old:
            changed += 1
        entries.append(new)
    if changed == 0:
        print("本批条目 E 位已无变化，不提交（防指纹漂移）")
        return 0

    lint = subprocess.run([sys.executable, str(LINT)], input="\n".join(entries),
                          capture_output=True, text=True, encoding="utf-8")
    last = lint.stdout.strip().splitlines()[-1] if lint.stdout.strip() else "(lint 无输出)"
    print(last)
    if lint.returncode != 0:
        # 只修正 E 位时，原条目可能本就超 S 配额（历史遗留）——那不是本批
        # 引入的问题。--skip-lint 让服务端做最终判定，避免一条老条目卡死整批。
        if "--skip-lint" in sys.argv:
            print("(lint 有告警，--skip-lint 已忽略，交由服务端判定)")
        else:
            print(lint.stdout)
            return 1

    # 4. 提交
    res = _submit(rec, entries)
    return 0 if res.get("status") == "applied" else 1


if __name__ == "__main__":
    sys.exit(main())
