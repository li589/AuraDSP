# -*- coding: utf-8 -*-
"""summarize_trace.py — 汇总 DebugTrace JSONL，核对 UI→DSP 链路。

用法：
  python tools/probes/debug/summarize_trace.py [trace.jsonl]

输出：
  · 各类事件计数
  · 出现过的参数控件数
  · 有 ui/param 但无 engine.ack 的 id（说明回执缺失）
  · 有 engine.ack 但无 ui 操作的 id（可能是预设/会话恢复下发，非用户操作）

UI 侧的引擎参数 id 取自 `control.hit` 的 `param` 字段（2026-12-13 ui 事件
合并成单通道后，旧的 `ui.control` 事件不再产生；旧录制里的 `ui.control`
行仍兼容读取）。只有拿得到 ParamSpec 的控件才带 `param`：手写控件的录制
id 形如 `param.xxx` 只是命名约定，不拿来当引擎 id，免得报出假的「缺回执」。
"""
import json
import os
import sys
from collections import Counter

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

DEFAULT = os.path.join(os.environ.get('TEMP', os.path.expanduser('~')),
                       'auradsp_debug_trace.jsonl')


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    if not os.path.isfile(path):
        print('未找到调试日志: %s' % path)
        return 2

    rows = []
    with open(path, encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except json.JSONDecodeError:
                pass

    cats = Counter(r.get('cat') for r in rows)
    ui_ids = set()
    param_ids = set()
    ack_ids = set()
    rejected = []
    for r in rows:
        data = r.get('data') or {}
        cat, action = r.get('cat'), r.get('action')
        if cat == 'ui' and action == 'control.hit':
            # 只有拿得到 ParamSpec 的控件才带 param（引擎参数 id）。
            pid = data.get('param')
            if isinstance(pid, str) and pid:
                ui_ids.add(pid)
        rid = data.get('id')
        if not isinstance(rid, str) or not rid:
            continue
        if cat == 'ui' and action == 'control':
            # 旧录制的兼容：单通道合并前 ui.control 的 id 就是引擎参数 id。
            ui_ids.add(rid)
        elif cat == 'param' and action == 'send':
            param_ids.add(rid)
        elif cat == 'engine' and action == 'ack':
            if data.get('rc') == 0:
                ack_ids.add(rid)
            else:
                rejected.append((rid, data.get('rc'), data.get('msg')))
    missing_ack = sorted((ui_ids | param_ids) - ack_ids)
    ack_without_ui = sorted(ack_ids - ui_ids - param_ids)

    print('trace: %s' % path)
    print('events: %d  session: %s' % (len(rows), rows[0].get('session') if rows else '-'))
    print('cats: %s' % dict(cats))
    print('ui controls: %d  param ids: %d  acked: %d' %
          (len(ui_ids), len(param_ids), len(ack_ids)))
    if rejected:
        print('\nengine rejections:')
        for rid, rc, msg in rejected[:20]:
            print('  %-32s rc=%s %s' % (rid, rc, msg or ''))
    if missing_ack:
        print('\nMISSING engine.ack (%d):' % len(missing_ack))
        for rid in missing_ack[:30]:
            print('  ' + rid)
    if ack_without_ui:
        print('\nACK without ui.control.hit (%d, preset/session writes):' % len(ack_without_ui))
        for rid in ack_without_ui[:20]:
            print('  ' + rid)
    print('\nRESULT: %s' % ('PASS (every ui/param id has an ack)' if not missing_ack else 'FAIL'))
    return 0 if not missing_ack else 1


if __name__ == '__main__':
    sys.exit(main())
