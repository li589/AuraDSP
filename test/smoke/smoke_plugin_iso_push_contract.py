#!/usr/bin/env python3
"""smoke_plugin_iso_push_contract.py — PLG-04 隔离编辑器推送契约（纯源码）。

2026-12-12 owner 裁定：隔离编辑器打开时若状态推送失败，旧实现只降级
（影子实例以默认状态开窗），随后 sync step 用空 lastAppliedState 把影子
默认状态拉回主实例，静默覆盖用户已调好的参数。现要求：

  1. 推送失败必须重试 2 次（共 3 次尝试）后再放弃；
  2. 最终仍失败则拒绝打开（不 showEditor、unload）；
  3. 置一次性 editorPushFailed，供 UI 底栏 notice 告知用户参数未改动；
  4. 只有成功推送后才记录 lastAppliedState（sync 不得拿空快照回拉）。
"""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
failures = []


def check(cond, msg):
    if not cond:
        failures.append(msg)


mgr = (ROOT / "engine/plugins/driver/plugin_host_manager.cpp").read_text(
    encoding="utf-8", errors="replace")

# 1) 重试：循环 3 次尝试（首次 + 重试 2 次）
check("attempt < 3" in mgr, "push retry loop (attempt < 3) missing")
check("sleep_for(std::chrono::milliseconds(120))" in mgr,
      "push retry backoff missing")

# 2) 最终失败拒绝打开：unload + return false，且不进入 showEditor
push_block_start = mgr.find("if (!pushed) {")
push_block_end = mgr.find("if (!client->showEditor", push_block_start)
check(push_block_start > 0 and push_block_end > push_block_start,
      "push-failure reject block not found before showEditor")
if push_block_start > 0 and push_block_end > push_block_start:
    reject_block = mgr[push_block_start:push_block_end]
    check("return false" in reject_block,
          "push failure must return false (refuse to open)")
    check("unload" in reject_block,
          "push failure must unload the shadow instance")

# 3) 一次性失败标志上报 UI
check("pushFailed.store(true" in mgr,
      "pushFailed flag not set on push failure")
check('\\"editorPushFailed\\"' in mgr,
      "editorPushFailed not exposed in status JSON")

# 4) 只有成功后记录 lastAppliedState（打开路径必须用 pushedBytes；
#    sync step 的 if(applied) 路径用 bytes 是正确语义，不在此断言范围）
check("session.lastAppliedState = std::move(pushedBytes)" in mgr,
      "lastAppliedState must be set only from successfully pushed bytes")
open_fn_start = mgr.find("openIsolatedEditorLocked")
open_fn_end = mgr.find("closeIsolatedEditorLocked", open_fn_start)
if open_fn_start > 0 and open_fn_end > open_fn_start:
    open_fn = mgr[open_fn_start:open_fn_end]
    check("session.lastAppliedState = std::move(bytes)" not in open_fn,
          "open path still records lastAppliedState without push success")

if failures:
    print("FAIL smoke_plugin_iso_push_contract:")
    for f in failures:
        print(f"  - {f}")
    sys.exit(1)

print("PASS smoke_plugin_iso_push_contract")
