# 从 aoci_maintain 回执构造 aoci_update_entry 参数。
# 哈希一律程序读取、绝不手抄（2026-12-08 教训：手抄 64 位 sha256 丢字符导致三次拒绝）。
#
# 用法:
#   python tools/probes/aoci_build_update.py <maintain_receipt.json> <entries.txt> <out.json>
#
# maintain_receipt.json : aoci_maintain 的 MCP 结果（可含外层 JSON-RPC 信封）
# entries.txt           : 每行一条完整 Entry，顺序须与回执 candidates 一致
import json
import sys

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass


def unwrap(raw: str) -> dict:
    obj = json.loads(raw)
    if isinstance(obj, dict) and "result" in obj and "content" in obj.get("result", {}):
        return json.loads(obj["result"]["content"][0]["text"])
    return obj


def main() -> int:
    receipt_path, entries_path, out_path = sys.argv[1:4]
    with open(receipt_path, "r", encoding="utf-8-sig") as fh:
        receipt = unwrap(fh.read())
    with open(entries_path, "r", encoding="utf-8-sig") as fh:
        entries = [ln.rstrip("\r\n") for ln in fh if ln.strip()]

    cands = receipt["candidates"]
    if len(entries) != len(cands):
        print(f"ERROR: entries={len(entries)} candidates={len(cands)}")
        return 1

    out = {
        "code_batch_id": receipt["code_plan"]["batch_id"],
        "entries": [],
    }
    for entry, cand in zip(entries, cands):
        assert len(cand["source_sha256"]) == 64, cand["object_ref"]
        assert len(cand["candidate_id"]) == 64, cand["object_ref"]
        out["entries"].append({
            "path": cand["path"],
            "new_entry": entry,
            "source_sha256": cand["source_sha256"],
            "candidate_id": cand["candidate_id"],
        })
    with open(out_path, "w", encoding="utf-8") as fh:
        # ensure_ascii=True：路径与 Entry 全转 \uXXXX 纯 ASCII 载荷。
        # 中文路径若以原始字节经 PowerShell 写 stdin 会被转成本地代码页
        # （2026-12-10 实测：docs/30-审查/... 到达服务端已成 GBK 乱码，
        # 被判定 path 与候选不一致）。
        json.dump(out, fh, ensure_ascii=True, indent=2)
    print(f"built {len(out['entries'])} entries for batch {out['code_batch_id'][:12]}...")
    return 0


if __name__ == "__main__":
    sys.exit(main())
