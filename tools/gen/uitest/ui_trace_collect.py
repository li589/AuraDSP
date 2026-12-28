#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ui_trace_collect.py — 把调试录制（JSONL）编译成「UI 场景脚本」。

定位：录制 → 场景脚本 → 测试生成（ui_case_gen.py）三段的第一段。
本脚本只做**事实转换**，不做断言设计：把绝对像素坐标归一化成相对视口的
比例值，按会话切分，丢掉无控件归属的原始指针事件。

为什么必须归一化：绝对坐标跨分辨率不可复用（1280 下 x=412 在 1600 下是
另一块区域）。比例值 + 容差才是可跨尺寸回归的形态。

用法：
  python tools/gen/uitest/ui_trace_collect.py \
      --trace %TEMP%/auradsp_debug_trace.jsonl \
      --out   test/ui/uispec/plugins_bundle.json \
      [--session <session-id>] [--scenario <name>]

输出：场景脚本 JSON（格式见 docs/20-执行/UI交互录制与坐标化UI测试体系-设计-2026-12-07.md §6.2）
"""
from __future__ import annotations

import argparse
import json
import sys
from collections import OrderedDict
from datetime import datetime, timezone
from pathlib import Path

# 几何字段的最小契约。缺任一字段就无法归一化，事件必须丢弃并计数上报。
REQUIRED_GEO = ('rect', 'viewport', 'dpr')

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding='utf-8')
    except Exception:
        pass

# TLS-123：repeat/drag 合并只限短间隔连续命中；跨时间/跨事件
# 的点击是独立操作，合并会丢开关奇偶性与操作语义。
MERGE_GAP_S = 2.0


def _ts_seconds(row: dict) -> float | None:
    ts = row.get('ts')
    if not isinstance(ts, str):
        return None
    try:
        return datetime.fromisoformat(ts).timestamp()
    except ValueError:
        return None


def read_jsonl(path: Path) -> list[dict]:
    """逐行读 JSONL，跳过坏行（录制中途被杀会留下半行）。"""
    rows: list[dict] = []
    with path.open('r', encoding='utf-8', errors='replace') as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                # 半行是录制被强杀的正常残留，不是错误。
                continue
            if isinstance(obj, dict):
                rows.append(obj)
    return rows


def group_by_session(rows: list[dict]) -> dict[str, list[dict]]:
    """按 session 字段切分。

    为什么必须切：录制文件跨进程会话追加写（每次启动 append），不切会把
    两次不同窗口尺寸的操作混成一个场景，归一化基准就错了。
    """
    groups: dict[str, list[dict]] = OrderedDict()
    for r in rows:
        sid = r.get('session') or 'anonymous'
        groups.setdefault(sid, []).append(r)
    return groups


def pick_session(groups: dict[str, list[dict]], wanted: str | None) -> tuple[str, list[dict]]:
    if wanted:
        if wanted not in groups:
            raise SystemExit(f'[collect] 指定的会话不存在: {wanted}\n'
                             f'可用会话: {", ".join(groups) or "(空)"}')
        return wanted, groups[wanted]
    if not groups:
        raise SystemExit('[collect] 录制文件里没有任何事件')
    # 默认取最后一个会话（最近一次录制）。
    sid = list(groups)[-1]
    return sid, groups[sid]


def norm_rect(rect: dict, viewport: dict) -> dict | None:
    """绝对矩形 → 相对视口比例。"""
    try:
        vw = float(viewport['w'])
        vh = float(viewport['h'])
        if vw <= 0 or vh <= 0:
            return None
        return {
            'x': round(float(rect['x']) / vw, 4),
            'y': round(float(rect['y']) / vh, 4),
            'w': round(float(rect['w']) / vw, 4),
            'h': round(float(rect['h']) / vh, 4),
        }
    except (KeyError, TypeError, ValueError):
        return None


def norm_anchor(local: dict, rect: dict) -> dict | None:
    """控件内点击点 → 相对控件比例（0~1）。"""
    try:
        w = float(rect['w'])
        h = float(rect['h'])
        if w <= 0 or h <= 0:
            return None
        ax = float(local['x']) / w
        ay = float(local['y']) / h
        # 越界说明点击落在控件外（事件冒泡），夹到边界并标记。
        return {'x': round(min(max(ax, 0.0), 1.0), 4),
                'y': round(min(max(ay, 0.0), 1.0), 4)}
    except (KeyError, TypeError, ValueError):
        return None


def build_steps(rows: list[dict], stats: dict) -> list[dict]:
    steps: list[dict] = []
    last_id = ''
    last_ts: float | None = None
    for r in rows:
        action = r.get('action')
        data = r.get('data') or {}
        if action != 'control.hit':
            # 跨事件不合并：中间发生过别的操作。派生事件（param/engine/
            # command/perf/lifecycle/debug 与构建期 control.register、指针
            # 按下）不是独立操作，不能打断同一次点击/拖动的合并。
            passive = (
                action in ('control.register', 'pointer')
                or r.get('cat') in ('param', 'engine', 'command', 'perf',
                                    'lifecycle', 'debug')
            )
            if not passive:
                last_id = ''
                last_ts = None

        if action == 'control.hit':
            cid = data.get('id') or ''
            if not cid:
                stats['skipped_no_id'] += 1
                continue
            geo = data.get('geo') or {}
            if not isinstance(geo, dict):
                stats['skipped_no_geo'] += 1
                continue
            missing = [k for k in REQUIRED_GEO if k not in geo]
            if missing:
                # geometry: unavailable / error 会走到这里。
                stats['skipped_no_geo'] += 1
                continue

            rel = norm_rect(geo['rect'], geo['viewport'])
            if rel is None:
                stats['skipped_bad_rect'] += 1
                continue
            anchor = norm_anchor(geo.get('localPoint') or {}, geo['rect'])

            step = OrderedDict()
            step['kind'] = 'tap'
            step['id'] = cid
            step['widget'] = data.get('widget') or 'param'
            if data.get('section'):
                step['section'] = data['section']
            if data.get('label'):
                step['label'] = data['label']
            # 引擎参数 id（参数绑定控件才有）：生成器据此在回放后断言模型
            # 状态确实发生变化（不要求等于录制值），避免「点空/点错也能过」。
            param = data.get('param')
            if isinstance(param, str) and param:
                step['param'] = param
            step['rel'] = rel
            # 2026-12-16：记录录制当时控件的**绝对像素宽度**。
            #
            # 为什么需要：控件几何可能随前序步骤改变的状态变化（典型是
            # 导航轨折叠 shell.railToggle：折叠前 railNav.* 宽 184px，
            # 折叠后 64px，中心点随之左移）。rel 是「录制那一刻的比例
            # 值」，回放时若状态已变，中心点断言报「偏移超限」属于误导。
            # 生成器据此在断言前先比宽度，给出「布局状态与录制不同」的
            # 清晰理由（见 test/_ui_probe.dart 的 expectRelRect）。
            rect = geo.get('rect') or {}
            try:
                wpx = float(rect['w'])
                if wpx > 0:
                    step['wpx'] = round(wpx, 1)
            except (KeyError, TypeError, ValueError):
                pass
            # 起始值：拖动判据要比对 value 是否变化，点击则用不上。
            if data.get('value') is not None:
                step['valueFrom'] = data['value']
            if anchor:
                step['anchor'] = anchor
            step['dpr'] = geo.get('dpr')
            if geo.get('screen'):
                step['screen'] = geo['screen']

            # 连续同 id 事件的归类（2026-12-07 修正）：
            #
            # 此前一律合并成「点击 N 次」，但实测录制里 gate.threshold 的
            # 88 次命中 localPoint.x 全为 495、value 持续变化——那是**拖动**，
            # 不是点击。把它写成连点 88 次，回放语义就反了。
            #
            # 判据：同 id、同 localPoint、value 单调变化 → drag；
            #        同 id、同 localPoint、value 不变 → repeat tap。
            ts = _ts_seconds(r)
            gap_ok = (ts is not None and last_ts is not None
                      and 0 <= ts - last_ts <= MERGE_GAP_S)
            if cid == last_id and steps and steps[-1].get('id') == cid \
                    and gap_ok:
                prev = steps[-1]
                same_point = (prev.get('anchor') == anchor)
                # 只有连续型控件（slider）才可能拖动。开关点一次就变值，
                # 把它写成 drag 会让生成器产出拖拽手势——实测踩到过：
                # gate.enable 被误判成 drag，samples=3。
                is_continuous = (prev.get('widget') == 'slider')
                if is_continuous and same_point and \
                        data.get('value') != prev.get('lastValue'):
                    # 值变了：这是拖动的中间帧。记录起止值与采样数，
                    # 生成器据此产出 drag 而非 tap。
                    prev['kind'] = 'drag'
                    prev['dragSamples'] = prev.get('dragSamples', 1) + 1
                    prev['valueTo'] = data.get('value')
                    prev['lastValue'] = data.get('value')
                    stats['merged_drags'] += 1
                    last_ts = ts
                    continue
                if same_point:
                    prev['repeat'] = prev.get('repeat', 1) + 1
                    # 合并后 lastValue 必须是最后一次点击后的值（旧实现保留
                    # 首次值，repeat 偶数次时生成器等值断言会拿到过期值）。
                    prev['lastValue'] = data.get('value')
                    stats['merged_repeats'] += 1
                    last_ts = ts
                    continue
            step['lastValue'] = data.get('value')
            steps.append(step)
            last_id = cid
            last_ts = ts

        elif action == 'scroll':
            # 2026-12-16：滚动事件（DebugTrace.scroll）。滚动后所有控件的
            # geo.rect 都是「滚动后的坐标」——回放时要先重现这个滚动，
            # 否则后续 expectRelRect 会逐条错位那个滚动量。
            sid_id = data.get('id') or ''
            off = data.get('offset')
            if sid_id and isinstance(off, (int, float)):
                step = OrderedDict()
                step['kind'] = 'scroll'
                step['id'] = sid_id
                step['offset'] = round(float(off), 1)
                if isinstance(data.get('maxExtent'), (int, float)):
                    step['maxExtent'] = round(float(data['maxExtent']), 1)
                if data.get('axis'):
                    step['axis'] = data['axis']
                if isinstance(data.get('viewport'), dict):
                    step['viewport'] = data['viewport']
                if data.get('dpr') is not None:
                    step['dpr'] = data['dpr']
                steps.append(step)
                stats['scrolls'] = stats.get('scrolls', 0) + 1
                last_id = ''
                last_ts = None

        elif action == 'session.header':
            # 会话头作为 env 记录，不进 steps。
            stats['has_header'] = True

    return steps


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description='录制 JSONL → UI 场景脚本')
    ap.add_argument('--trace', required=True, help='录制文件（JSONL）')
    ap.add_argument('--out', required=True, help='输出场景脚本路径')
    ap.add_argument('--session', default=None, help='只取该会话（默认最后一个）')
    ap.add_argument('--scenario', default=None, help='场景名（默认取输出文件名）')
    args = ap.parse_args(argv)

    trace_path = Path(args.trace)
    if not trace_path.exists():
        print(f'[collect] 录制文件不存在: {trace_path}', file=sys.stderr)
        return 2

    rows = read_jsonl(trace_path)
    if not rows:
        print('[collect] 录制文件为空', file=sys.stderr)
        return 2

    groups = group_by_session(rows)
    sid, session_rows = pick_session(groups, args.session)

    header = next(
        (r['data'] for r in session_rows
         if r.get('action') == 'session.header' and isinstance(r.get('data'), dict)),
        None,
    )

    stats = {
        'skipped_no_id': 0,
        'skipped_no_geo': 0,
        'skipped_bad_rect': 0,
        'merged_repeats': 0,
        'merged_drags': 0,
        'has_header': False,
    }
    steps = build_steps(session_rows, stats)

    scenario = args.scenario or Path(args.out).stem
    doc = OrderedDict()
    doc['scenario'] = scenario
    doc['session'] = sid
    doc['collectedAt'] = datetime.now(timezone.utc).isoformat(timespec='seconds')
    doc['env'] = header or {}
    doc['stats'] = stats
    doc['steps'] = steps

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding='utf-8')

    print(f'[collect] 会话 {sid}：{len(session_rows)} 条事件 → {len(steps)} 个步骤')
    if not stats['has_header']:
        print('[collect] 警告：该会话没有 session.header，'
              '回放时无法对齐 dpr/视口，坐标可能偏移', file=sys.stderr)
    for k, v in stats.items():
        if k != 'has_header' and v:
            print(f'[collect]   {k}: {v}')
    print(f'[collect] 已写入 {out}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
