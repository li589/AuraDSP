#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ui_perf_report.py — 把调试录制（JSONL）里的性能事件汇总成基线报告。

定位：UI 测试体系 S6（性能基线）的「报告」一半。设计文档
（docs/20-执行/UI交互录制与坐标化UI测试体系-设计-2026-12-07.md §8/§9.1）
把 S6 定为「性能基线采集 + 报告」：采集端 2026-12-07 就绪
（debug_trace.dart 的 frameSample / interactionLatency / paramAck，
main.dart 的 addTimingsCallback 采样），缺的是把一段真实运行数据读成数
的工具——本脚本补这一半。基线数值本身必须来自真实运行（§12.2）。

只做事实汇总，不做通过/失败判定（§8.3：初版只记录不判定，基线稳定后
再加预算断言）。要对比两次运行，用 --json 存下汇总再 --compare。

汇总四块（§8.1 的四项）：
  1. 帧性能（frame.sample）：按 route 分组 + 全局。均值按帧数加权
     （每条样本的帧数 = fps × windowMs）；分位数是样本级、不加权——
     一条样本就是一个数据点，口径是「最差的那个采样窗口有多糟」。
     另给「交互窗口内」子集：采样时刻前后 active-window-ms 内发生过
     control.hit 的样本。空闲时的帧性能说明不了拖滑块卡不卡。
  2. 交互延迟（interaction.latency）：指针按下 → 控件提交改动的耗时；
     全局与逐控件（按 p95 排序，列出最慢的若干个）。
  3. 引擎回执（engine.ack）：参数命令发出 → 引擎确认的往返耗时，只统计
     成功回执；失败（rc≠0）单独计数并按 id 列出。tookMs=-1 是采集端
     「没有配对的发送时间戳」哨兵，不是耗时，不计入分布。
  4. 录制覆盖率（ui.control.register 对 ui.control.hit）：S2 完成定义里
     「点遍全页 ≥ 90%」那一项的算法。登记了但整个会话没点到的控件逐个列出。
  5. WASAPI 泵诊断（wasapi.stats，批 I 2026-12-24）：音频 isolate 每 10s /
     收尾上报的欠载/饿死/泵迟到计数、泵间隔与写入间隔分布、缓冲水位。
     只测量不修复；没有快照（非 Windows 本地输出或未开调试）时如实说明。

用法：
  python tools/gen/uitest/ui_perf_report.py --trace <auradsp_debug_trace.jsonl> \
      [--session <id>] [--json out.json] [--compare baseline.json] \
      [--active-window-ms 600] [--top 10] [--require-perf]
  python tools/gen/uitest/ui_perf_report.py --self-test

退出码：0 正常；1 带 --require-perf 而录制里没有性能事件；2 输入错误。
"""
from __future__ import annotations

import argparse
import bisect
import importlib.util
import json
import math
import sys
from pathlib import Path

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding='utf-8')
    except Exception:
        pass

# 会话切分 / 坏行跳过与采集器同口径，直接复用同目录的 ui_trace_collect
# （smoke 也是用这个方式加载工具脚本的）。
_COLLECT_PATH = Path(__file__).with_name('ui_trace_collect.py')
_spec = importlib.util.spec_from_file_location('ui_trace_collect', _COLLECT_PATH)
ui_trace_collect = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ui_trace_collect)

# 落盘行的 action 不带类别前缀（前缀在 cat 字段里）：`"cat":"perf",
# "action":"frame.sample"`。这四个名字与 debug_trace.dart 逐字对应，
# smoke_ui_perf_report.py 拿 Dart 源码对账。
ACTION_FRAME = 'frame.sample'
ACTION_LATENCY = 'interaction.latency'
ACTION_ACK = 'ack'
ACTION_REGISTER = 'control.register'
ACTION_HIT = 'control.hit'
ACTION_WASAPI = 'wasapi.stats'

NO_ROUTE = '(未标注)'
NO_ID = '(无 id)'


def _num(v):
    """把 JSON 里的数值读成有限 float；不是数或非有限（NaN/Inf）返回 None。"""
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    x = float(v)
    return x if math.isfinite(x) else None


def percentile(values, q):
    """最近秩分位数（nearest-rank）。[values] 须已升序；空表返回 None。"""
    if not 0.0 <= q <= 1.0:
        raise ValueError(f'分位点须在 [0, 1]：{q!r}')
    if not values:
        return None
    k = max(1, math.ceil(q * len(values)))
    return values[k - 1]


def _dist(values):
    """一组样本的分布摘要：n / 均值 / p50 / p95 / 最小 / 最大。"""
    if not values:
        return {'n': 0, 'mean': None, 'p50': None, 'p95': None,
                'min': None, 'max': None}
    s = sorted(values)
    return {
        'n': len(s),
        'mean': sum(s) / len(s),
        'p50': percentile(s, 0.50),
        'p95': percentile(s, 0.95),
        'min': s[0],
        'max': s[-1],
    }


def frame_stats(samples):
    """帧样本汇总。[samples] 是 frame.sample 的 data（已剔除坏样本）。"""
    empty = {
        'samples': 0, 'frames': 0, 'durationMs': 0.0, 'fpsMean': None,
        'fpsP05': None, 'fpsMin': None, 'buildMs': _dist([]),
        'rasterMs': _dist([]), 'jankFrames': 0, 'jankRatio': None,
    }
    if not samples:
        for d in (empty['buildMs'], empty['rasterMs']):
            d['weightedMean'] = None
        return empty
    # 采集端 fps 保留一位小数，fps × windowMs 是帧数的还原值，取整才是帧数
    # （59.9 fps × 0.5 s = 29.95 → 30 帧；截断会系统性少算）。
    frames = [max(1, round(d['fps'] * d['windowMs'] / 1000.0)) for d in samples]
    total_frames = sum(frames)
    total_ms = sum(d['windowMs'] for d in samples)
    jank = sum(d['jankFrames'] for d in samples)

    def weighted(field):
        # build / raster 的均值按帧数加权：长窗口、高帧率的样本更有分量。
        return (sum(d[field] * f for d, f in zip(samples, frames)) / total_frames
                if total_frames else None)

    build = _dist([d['buildMs'] for d in samples])
    raster = _dist([d['rasterMs'] for d in samples])
    build['weightedMean'] = weighted('buildMs')
    raster['weightedMean'] = weighted('rasterMs')
    fps_sorted = sorted(d['fps'] for d in samples)
    return {
        'samples': len(samples),
        'frames': total_frames,
        'durationMs': float(total_ms),
        'fpsMean': (total_frames / (total_ms / 1000.0)) if total_ms else None,
        'fpsP05': percentile(fps_sorted, 0.05),
        'fpsMin': fps_sorted[0],
        'buildMs': build,
        'rasterMs': raster,
        'jankFrames': jank,
        'jankRatio': (jank / total_frames) if total_frames else None,
    }


def _clean_frame(data):
    """frame.sample 的 data → 可计算的样本；缺字段或含非有限数返回 None。"""
    fps = _num(data.get('fps'))
    build = _num(data.get('buildMs'))
    raster = _num(data.get('rasterMs'))
    window = _num(data.get('windowMs'))
    jank = data.get('jankFrames')
    if None in (fps, build, raster, window) or window <= 0 or fps < 0:
        return None
    if build < 0 or raster < 0:
        return None
    if not isinstance(jank, int) or isinstance(jank, bool) or jank < 0:
        return None
    route = data.get('route')
    return {
        'fps': fps, 'buildMs': build, 'rasterMs': raster,
        'windowMs': window, 'jankFrames': jank,
        'route': route if isinstance(route, str) and route else NO_ROUTE,
    }


def _clean_latency(data):
    commit = _num(data.get('pointerToCommitMs'))
    if commit is None or commit < 0:
        return None
    ack = _num(data.get('pointerToAckMs'))
    ctrl = data.get('id')
    return {
        'id': ctrl if isinstance(ctrl, str) and ctrl else NO_ID,
        'commitMs': commit,
        'ackMs': ack if ack is not None and ack >= 0 else None,
    }


def _clean_ack(data):
    """engine.ack 的 data → {id, rc, tookMs}。tookMs=-1（无配对发送时间戳）
    与缺失都记成 None，不算坏样本；rc 不是整数才是坏样本。"""
    rc = data.get('rc')
    if not isinstance(rc, int) or isinstance(rc, bool):
        return None
    took = _num(data.get('tookMs'))
    ctrl = data.get('id')
    return {
        'id': ctrl if isinstance(ctrl, str) and ctrl else NO_ID,
        'rc': rc,
        'tookMs': took if took is not None and took >= 0 else None,
    }


_WASAPI_INT_KEYS = ('polls', 'writes', 'framesWritten', 'underruns',
                    'starved', 'stalls')


def _clean_wasapi(data):
    """wasapi.stats 快照清洗：计数必须是非负整数，分布/水位必须是 dict。"""
    out = {}
    for k in _WASAPI_INT_KEYS:
        v = data.get(k)
        if isinstance(v, bool) or not isinstance(v, int) or v < 0:
            return None
        out[k] = v
    for k in ('pumpIntervalMs', 'writeGapMs', 'bufferLevel'):
        v = data.get(k)
        if not isinstance(v, dict):
            return None
        out[k] = v
    for k in ('bufferFrames', 'bufferMs'):
        v = data.get(k)
        if isinstance(v, bool) or not isinstance(v, (int, float)) or v < 0:
            return None
        out[k] = v
    return out


def _near_any(ts, sorted_ts, window):
    """[ts] 前后 [window] 秒内是否存在 sorted_ts 里的时刻。"""
    if ts is None or not sorted_ts:
        return False
    i = bisect.bisect_left(sorted_ts, ts)
    return ((i < len(sorted_ts) and sorted_ts[i] - ts <= window) or
            (i > 0 and ts - sorted_ts[i - 1] <= window))


def summarize(rows, active_window_ms=600):
    """一个会话的事件 → 汇总字典（可直接 json.dumps）。

    [active_window_ms] <= 0 表示不区分「交互窗口内」。
    """
    frames, bad_frames = [], 0
    lat, bad_lat = [], 0
    acks, bad_acks = [], 0
    wasapi_snaps, bad_wasapi = [], 0
    registered, hit = [], []
    registered_set, hit_set = set(), set()
    hit_ts = []
    ts_all = []
    for r in rows:
        action = r.get('action')
        data = r.get('data')
        if not isinstance(data, dict):
            data = {}
        t = ui_trace_collect._ts_seconds(r)
        if t is not None:
            ts_all.append(t)
        if action == ACTION_FRAME:
            s = _clean_frame(data)
            if s is None:
                bad_frames += 1
            else:
                s['ts'] = t
                frames.append(s)
        elif action == ACTION_LATENCY:
            s = _clean_latency(data)
            if s is None:
                bad_lat += 1
            else:
                lat.append(s)
        elif action == ACTION_ACK:
            s = _clean_ack(data)
            if s is None:
                bad_acks += 1
            else:
                acks.append(s)
        elif action == ACTION_REGISTER:
            cid = data.get('id')
            if isinstance(cid, str) and cid and cid not in registered_set:
                registered_set.add(cid)
                registered.append(cid)
        elif action == ACTION_HIT:
            cid = data.get('id')
            if isinstance(cid, str) and cid and cid not in hit_set:
                hit_set.add(cid)
                hit.append(cid)
            if t is not None:
                hit_ts.append(t)
        elif action == ACTION_WASAPI:
            s = _clean_wasapi(data)
            if s is None:
                bad_wasapi += 1
            else:
                wasapi_snaps.append(s)
    hit_ts.sort()

    by_route = {}
    for s in frames:
        by_route.setdefault(s['route'], []).append(s)
    active = None
    if active_window_ms is not None and active_window_ms > 0:
        w = active_window_ms / 1000.0
        active = frame_stats([s for s in frames if _near_any(s['ts'], hit_ts, w)])

    by_id = {}
    for s in lat:
        by_id.setdefault(s['id'], []).append(s['commitMs'])

    ack_ok = [a for a in acks if a['rc'] == 0]
    ack_fail = [a for a in acks if a['rc'] != 0]
    fail_by_id = {}
    for a in ack_fail:
        fail_by_id[a['id']] = fail_by_id.get(a['id'], 0) + 1

    # 「命中」只数已登记的控件：分子分母同口径。没登记过的命中单独列出，
    # 正常不该出现（controlHit 先 register 再上报），出现说明 register 行丢了。
    hit_registered = hit_set & registered_set
    return {
        'events': len(rows),
        'spanSec': (max(ts_all) - min(ts_all)) if len(ts_all) >= 2 else 0.0,
        'activeWindowMs': active_window_ms if active is not None else None,
        'frames': {
            'all': frame_stats(frames),
            'active': active,
            'byRoute': {name: frame_stats(group) for name, group in by_route.items()},
            'badSamples': bad_frames,
        },
        'latency': {
            'commitMs': _dist([s['commitMs'] for s in lat]),
            'ackMs': _dist([s['ackMs'] for s in lat if s['ackMs'] is not None]),
            'byId': {cid: _dist(v) for cid, v in by_id.items()},
            'badSamples': bad_lat,
        },
        'ack': {
            'total': len(acks),
            'ok': len(ack_ok),
            'failed': len(ack_fail),
            'tookMs': _dist([a['tookMs'] for a in ack_ok if a['tookMs'] is not None]),
            'noTimestamp': sum(1 for a in ack_ok if a['tookMs'] is None),
            'failById': fail_by_id,
            'badSamples': bad_acks,
        },
        'coverage': {
            'registered': len(registered),
            'hit': len(hit_registered),
            'unregisteredHits': [cid for cid in hit if cid not in registered_set],
            'ratio': (len(hit_registered) / len(registered)) if registered else None,
            'missed': [cid for cid in registered if cid not in hit_set],
        },
        'wasapi': {
            'snapshots': len(wasapi_snaps),
            'latest': wasapi_snaps[-1] if wasapi_snaps else None,
            'badSamples': bad_wasapi,
        },
    }


def _fmt(v, digits=1, unit=''):
    return '—' if v is None else f'{v:.{digits}f}{unit}'


def _pct(v):
    return '—' if v is None else f'{v * 100:.1f}%'


def _signed(v, digits=1, unit=''):
    return '—' if v is None else f'{v:+.{digits}f}{unit}'


def _frame_lines(title, st, indent='  '):
    out = [f'{indent}{title}：{st["samples"]} 个采样窗口 / {st["frames"]} 帧 / '
           f'{_fmt(st["durationMs"] / 1000.0, 1, " s")}']
    if not st['samples']:
        return out
    b, r = st['buildMs'], st['rasterMs']
    out.append(f'{indent}    fps   均值 {_fmt(st["fpsMean"])}  '
               f'最差 5% {_fmt(st["fpsP05"])}  最低 {_fmt(st["fpsMin"])}')
    out.append(f'{indent}    build 均值 {_fmt(b["weightedMean"], 2, " ms")}  '
               f'p95 {_fmt(b["p95"], 2, " ms")}  最差 {_fmt(b["max"], 2, " ms")}')
    out.append(f'{indent}    raster 均值 {_fmt(r["weightedMean"], 2, " ms")}  '
               f'p95 {_fmt(r["p95"], 2, " ms")}  最差 {_fmt(r["max"], 2, " ms")}')
    out.append(f'{indent}    卡顿帧 {st["jankFrames"]}（占 {_pct(st["jankRatio"])}；'
               f'单帧 build+raster 超过刷新预算即计）')
    return out


def render(summary, top):
    """汇总字典 → 人读报告（多行文本）。"""
    out = []
    fr, la, cov, ack = summary['frames'], summary['latency'], summary['coverage'], summary['ack']
    out.append(f'会话 {summary["session"]}：{summary["events"]} 条事件，'
               f'跨度 {_fmt(summary["spanSec"], 1, " s")}')
    out.append('')
    out.append('帧性能（frame.sample）')
    out.extend(_frame_lines('全局', fr['all']))
    if fr['active'] is not None:
        out.extend(_frame_lines(
            f'交互窗口内（±{summary["activeWindowMs"]} ms 有 control.hit）', fr['active']))
    for name in sorted(fr['byRoute'], key=lambda n: (-fr['byRoute'][n]['frames'], n)):
        out.extend(_frame_lines(f'route {name}', fr['byRoute'][name], indent='    '))
    if fr['badSamples']:
        out.append(f'  （剔除 {fr["badSamples"]} 条坏样本：缺字段或含 NaN/Inf）')
    out.append('')
    c = la['commitMs']
    out.append('交互延迟（interaction.latency：指针按下 → 控件提交改动）')
    out.append(f'  全局 {c["n"]} 次  均值 {_fmt(c["mean"], 1, " ms")}  '
               f'p50 {_fmt(c["p50"], 1, " ms")}  p95 {_fmt(c["p95"], 1, " ms")}  '
               f'最差 {_fmt(c["max"], 1, " ms")}')
    if la['ackMs']['n']:
        a = la['ackMs']
        out.append(f'  按下 → 引擎回执 {a["n"]} 次  p50 {_fmt(a["p50"], 1, " ms")}  '
                   f'p95 {_fmt(a["p95"], 1, " ms")}  最差 {_fmt(a["max"], 1, " ms")}')
    if la['badSamples']:
        out.append(f'  （剔除 {la["badSamples"]} 条坏样本）')
    ranked = sorted(la['byId'].items(),
                    key=lambda kv: (-(kv[1]['p95'] or 0.0), kv[0]))
    for cid, d in ranked[:top]:
        out.append(f'    {cid}  n={d["n"]}  p50 {_fmt(d["p50"], 1, " ms")}  '
                   f'p95 {_fmt(d["p95"], 1, " ms")}')
    if len(ranked) > top:
        out.append(f'    …另有 {len(ranked) - top} 个控件（--top 调整）')
    out.append('')
    t = ack['tookMs']
    out.append('引擎回执（engine.ack：参数命令发出 → 引擎确认的往返，只算成功回执）')
    if not ack['total']:
        out.append('  本会话没有 ack 事件（没发过参数命令，或录制不在调试模式）')
    else:
        out.append(f'  成功 {ack["ok"]} 次，其中有配对时间戳的 {t["n"]} 次  '
                   f'p50 {_fmt(t["p50"], 0, " ms")}  p95 {_fmt(t["p95"], 0, " ms")}  '
                   f'最差 {_fmt(t["max"], 0, " ms")}')
        if ack['noTimestamp']:
            out.append(f'  另 {ack["noTimestamp"]} 次成功回执没有配对的发送时间戳'
                       f'（tookMs=-1，不计入）')
        if ack['failed']:
            worst = sorted(ack['failById'].items(), key=lambda kv: (-kv[1], kv[0]))
            shown = ', '.join(f'{cid} ×{n}' for cid, n in worst[:top])
            more = '' if len(worst) <= top else f' …另有 {len(worst) - top} 个'
            out.append(f'  失败 {ack["failed"]} 次（rc≠0）：{shown}{more}')
        if ack['badSamples']:
            out.append(f'  （剔除 {ack["badSamples"]} 条坏样本）')
    out.append('')
    out.append('WASAPI 泵诊断（wasapi.stats：只测量不修复）')
    w = summary.get('wasapi') or {}
    latest = w.get('latest')
    if not latest:
        out.append('  本会话没有 wasapi.stats 快照（非 Windows 本地输出，或录制不在调试模式）')
    else:
        out.append(f'  快照 {w.get("snapshots", 0)} 条；最近一段 polls={latest["polls"]} '
                   f'writes={latest["writes"]} frames={latest["framesWritten"]} '
                   f'缓冲 {latest["bufferFrames"]} 帧 / {_fmt(latest["bufferMs"], 1, " ms")}')
        out.append(f'  欠载 underruns={latest["underruns"]}  饿死 starved={latest["starved"]}  '
                   f'泵迟到 stalls={latest["stalls"]}')
        for title, key in (('泵间隔', 'pumpIntervalMs'), ('写入间隔', 'writeGapMs')):
            d = latest[key]
            out.append(f'  {title} ms：n={d.get("n")} 均值 {_fmt(d.get("meanMs"), 2)}  '
                       f'p50 {_fmt(d.get("p50Ms"), 2)}  p95 {_fmt(d.get("p95Ms"), 2)}  '
                       f'p99 {_fmt(d.get("p99Ms"), 2)}  最差 {_fmt(d.get("maxMs"), 2)}')
            b = d.get('bucketsMs') or {}
            if b:
                out.append('    直方图 ms：' + '  '.join(f'{k}={v}' for k, v in b.items()))
        lvl = latest['bufferLevel']
        out.append(f'  缓冲水位 frames：min {lvl.get("minFrames")}  '
                   f'avg {_fmt(lvl.get("avgFrames"), 1)}  max {lvl.get("maxFrames")}'
                   f'（占缓冲 min {_fmt(lvl.get("minPct"), 1, "%")}  '
                   f'avg {_fmt(lvl.get("avgPct"), 1, "%")}  '
                   f'max {_fmt(lvl.get("maxPct"), 1, "%")}）')
        h = lvl.get('histogram') or {}
        if h:
            out.append('    水位直方图：' + '  '.join(f'{k}={v}' for k, v in h.items()))
        if w.get('badSamples'):
            out.append(f'  （剔除 {w["badSamples"]} 条坏样本）')
    out.append('')
    out.append('录制覆盖率（S2：点遍全页 ≥ 90%）')
    if not cov['registered']:
        out.append('  本会话没有 control.register 事件（录制里没打开过带登记的页面）')
    else:
        out.append(f'  登记控件 {cov["registered"]} 个，命中 {cov["hit"]} 个，'
                   f'覆盖率 {_pct(cov["ratio"])}')
        if cov['unregisteredHits']:
            out.append(f'  有 {len(cov["unregisteredHits"])} 个命中的控件没有登记记录'
                       f'（register 行丢失，未计入分子）')
        if cov['missed']:
            shown = cov['missed'][:top]
            out.append(f'  登记了但没点到（{len(cov["missed"])} 个，列前 {len(shown)} 个）：')
            out.extend(f'    {cid}' for cid in shown)
        else:
            out.append('  没有漏点的控件')
    return '\n'.join(out)


def compare(summary, base):
    """与基线逐指标求差，返回 (行列表, 是否有可比项)。不做通过/失败判定。"""
    rows = []
    comparable = False

    def frames(title, a, b):
        nonlocal comparable
        if not a or not b or not a.get('samples') or not b.get('samples'):
            return
        comparable = True
        rows.append(
            f'  {title}：fps 均值 {_fmt(b["fpsMean"])} → {_fmt(a["fpsMean"])}'
            f'（{_signed(a["fpsMean"] - b["fpsMean"])}）；'
            f'build p95 {_fmt(b["buildMs"]["p95"], 2)} → {_fmt(a["buildMs"]["p95"], 2)} ms'
            f'（{_signed(a["buildMs"]["p95"] - b["buildMs"]["p95"], 2)}）；'
            f'卡顿率 {_pct(b["jankRatio"])} → {_pct(a["jankRatio"])}'
            f'（{_signed(((a["jankRatio"] or 0) - (b["jankRatio"] or 0)) * 100, 1, " pp")}）')

    def took(title, a, b, digits):
        nonlocal comparable
        if not a or not b or not a.get('n') or not b.get('n'):
            return
        comparable = True
        rows.append(
            f'  {title} p95：{_fmt(b["p95"], digits, " ms")} → {_fmt(a["p95"], digits, " ms")}'
            f'（{_signed(a["p95"] - b["p95"], digits, " ms")}）；样本 {b["n"]} → {a["n"]} 次')

    took('交互延迟', summary['latency']['commitMs'],
         (base.get('latency') or {}).get('commitMs') or {}, 1)
    took('引擎回执', summary['ack']['tookMs'],
         (base.get('ack') or {}).get('tookMs') or {}, 0)
    frames('全局帧', summary['frames']['all'], (base.get('frames') or {}).get('all'))
    frames('交互窗口帧', summary['frames']['active'],
           (base.get('frames') or {}).get('active'))
    wa = (summary.get('wasapi') or {}).get('latest')
    wb = (base.get('wasapi') or {}).get('latest')
    if wa and wb:
        comparable = True
        rows.append(
            f'  WASAPI 欠载/饿死/迟到：{wb["underruns"]}/{wb["starved"]}/{wb["stalls"]} → '
            f'{wa["underruns"]}/{wa["starved"]}/{wa["stalls"]}'
            f'（{_signed(wa["underruns"] - wb["underruns"], 0)}/'
            f'{_signed(wa["starved"] - wb["starved"], 0)}/'
            f'{_signed(wa["stalls"] - wb["stalls"], 0)}）')
        pa, pb = wa['pumpIntervalMs'], wb['pumpIntervalMs']
        ga, gb = wa['writeGapMs'], wb['writeGapMs']
        la, lb = wa['bufferLevel'], wb['bufferLevel']
        rows.append(
            f'  WASAPI 泵间隔 p95：{_fmt(pb.get("p95Ms"), 2, " ms")} → '
            f'{_fmt(pa.get("p95Ms"), 2, " ms")}；写入间隔 p95：'
            f'{_fmt(gb.get("p95Ms"), 2, " ms")} → {_fmt(ga.get("p95Ms"), 2, " ms")}；'
            f'水位 min：{lb.get("minFrames")} → {la.get("minFrames")} 帧')
    return rows, comparable


def _self_test():
    """自检：纯函数按手算期望逐项比对，再用临时文件把命令行入口各退出码走一遍。
    任何一项不符返回 False。"""
    import contextlib
    import io
    import tempfile

    failed = []

    def eq(name, got, want, tol=1e-9):
        if isinstance(want, float):
            good = got is not None and abs(got - want) <= tol
        else:
            good = got == want
        if not good:
            failed.append(name)
        print(f'{"PASS" if good else "FAIL"}  {name}：得 {got!r}，期望 {want!r}')

    def close(name, got, want, tol):
        good = got is not None and abs(got - want) <= tol
        if not good:
            failed.append(name)
        print(f'{"PASS" if good else "FAIL"}  {name}：得 {got!r}，期望 {want}±{tol}')

    eq('percentile 空表', percentile([], 0.5), None)
    eq('percentile 最近秩 n=4 q=0.5', percentile([1, 2, 3, 4], 0.5), 2)
    eq('percentile 最近秩 n=4 q=0.95', percentile([1, 2, 3, 4], 0.95), 4)
    eq('percentile n=20 q=0.95', percentile(list(range(1, 21)), 0.95), 19)
    try:
        percentile([1], 1.5)
        eq('percentile 越界须抛 ValueError', '未抛错', 'ValueError')
    except ValueError:
        eq('percentile 越界须抛 ValueError', 'ValueError', 'ValueError')
    eq('_num 拒绝 bool', _num(True), None)
    eq('_num 拒绝 NaN', _num(float('nan')), None)
    eq('_num 拒绝 Inf', _num(float('inf')), None)

    def one(fps, window, build=1.0, raster=1.0, jank=0):
        return {'fps': fps, 'buildMs': build, 'rasterMs': raster,
                'windowMs': window, 'jankFrames': jank}

    eq('帧数还原要取整：59.9 fps × 0.5 s = 29.95 → 30',
       frame_stats([one(59.9, 500)])['frames'], 30)
    eq('不足一帧的窗口至少算 1 帧', frame_stats([one(0.4, 500)])['frames'], 1)
    eq('空样本集不抛错', frame_stats([])['frames'], 0)

    def f(ts, fps, build, raster, jank, window, route=''):
        return {'ts': ts, 'cat': 'perf', 'action': ACTION_FRAME,
                'data': {'fps': fps, 'buildMs': build, 'rasterMs': raster,
                         'jankFrames': jank, 'windowMs': window, 'route': route}}

    def hit(ts, cid):
        return {'ts': ts, 'cat': 'ui', 'action': ACTION_HIT,
                'data': {'id': cid, 'widget': 'slider'}}

    def reg(cid):
        return {'ts': '2026-12-13T10:00:00.000', 'cat': 'ui',
                'action': ACTION_REGISTER, 'data': {'id': cid, 'kind': 'slider'}}

    def lat(ts, cid, ms, ack=None):
        d = {'id': cid, 'pointerToCommitMs': ms, 'frameCount': 0}
        if ack is not None:
            d['pointerToAckMs'] = ack
        return {'ts': ts, 'cat': 'perf', 'action': ACTION_LATENCY, 'data': d}

    def ack(ts, cid, rc, took):
        return {'ts': ts, 'cat': 'engine', 'action': ACTION_ACK,
                'data': {'id': cid, 'rc': rc, 'tookMs': took}}

    WASAPI_SNAP = {
        'polls': 100, 'writes': 90, 'framesWritten': 21600,
        'underruns': 2, 'starved': 1, 'stalls': 3,
        'bufferFrames': 1920, 'bufferMs': 40.0,
        'pumpIntervalMs': {
            'n': 99, 'window': 99, 'meanMs': 5.2, 'p50Ms': 5.0,
            'p95Ms': 12.0, 'p99Ms': 20.0, 'maxMs': 25.0,
            'bucketsMs': {'0-5': 80, '5-10': 10, '10-20': 5, '20-40': 4,
                          '40-80': 0, '80-160': 0, '160-320': 0, '320+': 0}},
        'writeGapMs': {
            'n': 89, 'window': 89, 'meanMs': 5.1, 'p50Ms': 5.0,
            'p95Ms': 8.0, 'p99Ms': 45.0, 'maxMs': 50.0,
            'bucketsMs': {'0-5': 70, '5-10': 15, '10-20': 2, '20-40': 1,
                          '40-80': 1, '80-160': 0, '160-320': 0, '320+': 0}},
        'bufferLevel': {
            'minFrames': 0, 'avgFrames': 1500.0, 'maxFrames': 1920,
            'minPct': 0.0, 'avgPct': 78.1, 'maxPct': 100.0,
            'availMinFrames': 0, 'availAvgFrames': 420.0,
            'availMaxFrames': 1920,
            'histogram': {'0': 2, '0-25%': 3, '25-50%': 5,
                          '50-75%': 20, '75-100%': 70}},
    }

    # 两个 route：effects 两个窗口（0.5 s × 60 fps = 30 帧；1 s × 30 fps = 30 帧），
    # plugins 一个窗口（0.5 s × 120 fps = 60 帧）。加权均值等手算如下。
    rows = [
        reg('param.eq.enable'), reg('param.eq.q'), reg('param.eq.gain'),
        f('2026-12-13T10:00:00.100', 60, 4.0, 2.0, 1, 500, 'effects'),
        hit('2026-12-13T10:00:00.200', 'param.eq.enable'),
        lat('2026-12-13T10:00:00.220', 'param.eq.enable', 10.0, 14.0),
        ack('2026-12-13T10:00:00.230', 'param.eq.enable', 0, 4),
        f('2026-12-13T10:00:00.700', 30, 8.0, 4.0, 3, 1000, 'effects'),
        # 与采集端一致：延迟事件之前必有同控件的 control.hit。
        hit('2026-12-13T10:00:00.750', 'param.eq.q'),
        lat('2026-12-13T10:00:00.800', 'param.eq.q', 30.0),
        lat('2026-12-13T10:00:00.900', 'param.eq.q', 50.0),
        ack('2026-12-13T10:00:00.910', 'param.eq.q', 0, 9),
        ack('2026-12-13T10:00:00.950', 'param.eq.q', 0, 1),
        f('2026-12-13T10:00:02.000', 120, 1.0, 1.0, 0, 500, 'plugins'),
        # 坏样本：缺字段 / NaN / 负值，必须被剔除并计数。
        {'ts': '2026-12-13T10:00:02.100', 'cat': 'perf', 'action': ACTION_FRAME,
         'data': {'fps': 60}},
        f('2026-12-13T10:00:02.200', float('nan'), 1.0, 1.0, 0, 500),
        {'ts': '2026-12-13T10:00:02.300', 'cat': 'perf', 'action': ACTION_LATENCY,
         'data': {'id': 'x', 'pointerToCommitMs': -1}},
        hit('2026-12-13T10:00:02.400', 'param.eq.enable'),
        # 回执：一条没有配对时间戳（哨兵 -1）、一条失败、一条坏样本。
        ack('2026-12-13T10:00:02.500', 'param.eq.gain', 0, -1),
        ack('2026-12-13T10:00:02.600', 'param.lpCode', 5, 120),
        {'ts': '2026-12-13T10:00:02.700', 'cat': 'engine', 'action': ACTION_ACK,
         'data': {'id': 'x', 'tookMs': 3}},
        # 没有登记记录的命中：不计入分子，单独列出。
        hit('2026-12-13T10:00:09.000', 'legacy.control'),
        # 批 I：WASAPI 泵诊断快照（一条有效 + 一条缺字段坏样本）。
        {'ts': '2026-12-13T10:00:03.000', 'cat': 'perf',
         'action': ACTION_WASAPI, 'data': WASAPI_SNAP},
        {'ts': '2026-12-13T10:00:03.100', 'cat': 'perf',
         'action': ACTION_WASAPI, 'data': {'polls': 1}},
    ]
    s = summarize(rows, 600)
    a = s['frames']['all']
    eq('全局帧数 = 30+30+60', a['frames'], 120)
    eq('全局时长 = 2000 ms', a['durationMs'], 2000.0)
    eq('全局 fps 均值按帧数加权 = 120/2', a['fpsMean'], 60.0)
    eq('全局 fps 最低 = 30', a['fpsMin'], 30.0)
    eq('全局 fps 最差 5%（n=3 → 最小值）', a['fpsP05'], 30.0)
    eq('全局卡顿帧 = 1+3', a['jankFrames'], 4)
    close('全局卡顿率 = 4/120', a['jankRatio'], 4 / 120, 1e-12)
    # build 加权均值 = (4×30 + 8×30 + 1×60) / 120 = 3.5（不加权是 13/3 ≈ 4.33）
    eq('build 加权均值', a['buildMs']['weightedMean'], 3.5)
    close('build 不加权均值 = 13/3', a['buildMs']['mean'], 13 / 3, 1e-12)
    eq('build p95（样本级，n=3 → 最大值）', a['buildMs']['p95'], 8.0)
    eq('raster 加权均值 = (2×30+4×30+1×60)/120', a['rasterMs']['weightedMean'], 2.0)
    eq('全局坏样本计数 = 2', s['frames']['badSamples'], 2)
    e = s['frames']['byRoute']['effects']
    eq('route=effects 帧数', e['frames'], 60)
    eq('route=effects fps 均值 = 60/1.5', e['fpsMean'], 40.0)
    eq('route=plugins 帧数', s['frames']['byRoute']['plugins']['frames'], 60)
    # 交互窗口 ±600 ms：命中时刻 0.2 / 0.75 / 2.4 / 9.0 s。0.1 s（距 0.1）、
    # 0.7 s（距 0.05）、2.0 s（距 2.4 s 有 0.4）三个样本都算交互中。
    eq('交互窗口内样本数 = 3', s['frames']['active']['samples'], 3)
    # 窗口收到 200 ms：0.1 s（距 0.2 s 命中 100 ms）与 0.7 s（距 0.75 s 命中
    # 50 ms）仍在内；2.0 s 距最近的命中（2.4 s）有 400 ms，落出去。
    eq('交互窗口 200 ms 时只剩 2 个样本',
       summarize(rows, 200)['frames']['active']['samples'], 2)
    eq('交互窗口放宽到 300 ms 也不够（2.0 s 距命中 400 ms）',
       summarize(rows, 300)['frames']['active']['samples'], 2)
    # 不贴着 400 ms 的边界取窗口：浮点上 2.4 − 2.0 略大于 0.4，贴边断言不稳。
    eq('交互窗口 450 ms 时 2.0 s 样本回来',
       summarize(rows, 450)['frames']['active']['samples'], 3)
    eq('关掉交互窗口区分', summarize(rows, 0)['frames']['active'], None)
    c = s['latency']['commitMs']
    eq('延迟样本数（坏样本已剔除）', c['n'], 3)
    eq('延迟均值 = (10+30+50)/3', c['mean'], 30.0)
    eq('延迟 p50', c['p50'], 30.0)
    eq('延迟 p95（n=3 → 最大）', c['p95'], 50.0)
    eq('回执延迟样本数 = 1', s['latency']['ackMs']['n'], 1)
    eq('回执延迟 p95 = 14', s['latency']['ackMs']['p95'], 14.0)
    eq('延迟坏样本计数 = 1', s['latency']['badSamples'], 1)
    eq('逐控件 p95：param.eq.q = 50', s['latency']['byId']['param.eq.q']['p95'], 50.0)
    k = s['ack']
    eq('回执总数', k['total'], 5)
    eq('成功回执数', k['ok'], 4)
    eq('失败回执数', k['failed'], 1)
    eq('失败按 id 计数', k['failById'], {'param.lpCode': 1})
    # 成功且有配对时间戳的耗时 = [4, 9, 1]；失败（120）与哨兵（-1）都不进分布。
    eq('回执往返样本数 = 3', k['tookMs']['n'], 3)
    eq('回执往返 p50 = 4', k['tookMs']['p50'], 4)
    eq('回执往返 p95 = 9', k['tookMs']['p95'], 9)
    eq('回执均值 = 14/3', k['tookMs']['mean'], 14 / 3)
    eq('无配对时间戳的成功回执 = 1', k['noTimestamp'], 1)
    eq('回执坏样本计数 = 1（缺 rc）', k['badSamples'], 1)
    cov = s['coverage']
    eq('登记控件数', cov['registered'], 3)
    eq('命中已登记控件数 = 2', cov['hit'], 2)
    close('覆盖率 = 2/3', cov['ratio'], 2 / 3, 1e-12)
    eq('未命中清单', cov['missed'], ['param.eq.gain'])
    eq('未登记的命中单独列出', cov['unregisteredHits'], ['legacy.control'])
    eq('WASAPI 快照数 = 1（坏样本剔除）', s['wasapi']['snapshots'], 1)
    eq('WASAPI 欠载计数', s['wasapi']['latest']['underruns'], 2)
    eq('WASAPI 坏样本计数 = 1', s['wasapi']['badSamples'], 1)
    text = render(dict(s, session='s1'), 10)
    eq('报告含未命中控件', 'param.eq.gain' in text, True)
    eq('报告含覆盖率数字', '66.7%' in text, True)
    eq('报告含卡顿率', '3.3%' in text, True)
    eq('报告含失败回执的 id', 'param.lpCode ×1' in text, True)
    eq('报告含无配对时间戳提示', 'tookMs=-1' in text, True)
    eq('报告含 WASAPI 欠载计数', 'underruns=2' in text, True)
    base = {'session': 's0', 'frames': {'all': dict(a, fpsMean=50.0), 'active': None},
            'latency': {'commitMs': dict(c, p95=40.0, n=5)},
            'ack': {'tookMs': dict(k['tookMs'], p95=6, n=9)},
            'wasapi': {'latest': dict(WASAPI_SNAP, underruns=5, starved=2, stalls=1)}}
    lines, comparable = compare(s, base)
    eq('与基线可比', comparable, True)
    eq('fps 差 = +10.0 且在输出里', any('+10.0' in ln for ln in lines), True)
    eq('延迟 p95 差 = +10.0 ms', any('+10.0 ms' in ln for ln in lines), True)
    eq('回执 p95 差 = +3 ms', any('+3 ms' in ln for ln in lines), True)
    eq('WASAPI 对比行存在', any('WASAPI 欠载' in ln for ln in lines), True)
    eq('无可比基线时返回 False', compare(summarize([]), {})[1], False)
    empty = summarize([])
    eq('空会话不抛错且帧数为 0', empty['frames']['all']['frames'], 0)
    eq('空会话覆盖率为 None', empty['coverage']['ratio'], None)
    eq('汇总可 JSON 序列化', isinstance(json.dumps(s), str), True)

    # ---- 命令行入口：临时文件 + 两个会话，逐个退出码走一遍 ----
    def run(*argv):
        buf = io.StringIO()
        err = io.StringIO()
        with contextlib.redirect_stdout(buf), contextlib.redirect_stderr(err):
            rc = main(list(argv))
        return rc, buf.getvalue(), err.getvalue()

    with tempfile.TemporaryDirectory(prefix='ui_perf_report_') as tmp:
        tmp_path = Path(tmp)
        trace = tmp_path / 'trace.jsonl'
        later = f('2026-12-13T11:00:00.100', 90, 2.0, 2.0, 0, 500, 'plugins')
        lines_out = [json.dumps(dict(r, session='sA')) for r in rows]
        lines_out.append('{"ts":"2026-12-13T10:00:03.000","sess')  # 被强杀的半行
        lines_out.append(json.dumps(dict(later, session='sB')))
        trace.write_text('\n'.join(lines_out) + '\n', encoding='utf-8')
        out_json = tmp_path / 'summary.json'

        rc, out, _ = run('--trace', str(trace), '--json', str(out_json), '--require-perf')
        eq('有性能样本 + --require-perf → 0', rc, 0)
        saved = json.loads(out_json.read_text(encoding='utf-8'))
        eq('默认取最后一个会话', saved['session'], 'sB')
        eq('半行被跳过、只统计该会话：1 个样本', saved['frames']['all']['samples'], 1)

        rc, out, _ = run('--trace', str(trace), '--session', 'sA')
        eq('--session 指定会话 → 0', rc, 0)
        eq('报告头写出会话名', '会话 sA：' in out, True)
        eq('sA 的帧数 = 120', '120 帧' in out, True)
        eq('sA 的覆盖率写进了报告', '66.7%' in out, True)

        rc, out, _ = run('--trace', str(trace), '--session', 'sA', '--compare', str(out_json))
        eq('--compare → 0', rc, 0)
        eq('对比段落存在', '与基线对比' in out, True)
        # 基线是 sB（45 帧、fps 90），本次是 sA（120 帧、fps 60）：fps 差 -30。
        eq('fps 差 = -30.0', '-30.0' in out, True)

        rc, out, _ = run('--trace', str(trace), '--session', 'nope')
        eq('会话不存在 → 2（输入错误）', rc, 2)
        rc, out, _ = run()
        eq('缺 --trace → 2', rc, 2)
        rc, out, _ = run('--trace', str(tmp_path / 'missing.jsonl'))
        eq('录制文件不存在 → 2', rc, 2)
        empty_file = tmp_path / 'empty.jsonl'
        empty_file.write_text('', encoding='utf-8')
        rc, out, _ = run('--trace', str(empty_file))
        eq('空文件 → 2', rc, 2)
        rc, out, _ = run('--trace', str(trace), '--top', '-1')
        eq('--top 为负 → 2', rc, 2)
        bad_base = tmp_path / 'base.json'
        bad_base.write_text('not json', encoding='utf-8')
        rc, out, _ = run('--trace', str(trace), '--compare', str(bad_base))
        eq('基线不是 JSON → 2', rc, 2)

        quiet = tmp_path / 'quiet.jsonl'
        quiet.write_text(json.dumps(dict(hit('2026-12-13T12:00:00.000', 'a'),
                                          session='sC')) + '\n', encoding='utf-8')
        rc, out, _ = run('--trace', str(quiet), '--require-perf')
        eq('没有性能样本 + --require-perf → 1', rc, 1)
        rc, out, _ = run('--trace', str(quiet))
        eq('没有性能样本、不带 --require-perf → 0', rc, 0)

    if failed:
        print(f'自检失败 {len(failed)} 项：{failed}')
    return not failed


def _load(path):
    return json.loads(Path(path).read_text(encoding='utf-8'))


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description='UI 录制 JSONL → 性能基线报告')
    ap.add_argument('--trace', help='录制文件（JSONL）')
    ap.add_argument('--session', default=None, help='只取该会话（默认最后一个）')
    ap.add_argument('--json', dest='json_out',
                    help='把汇总写成 JSON（可作 --compare 的基线）')
    ap.add_argument('--compare', dest='compare_base', help='与这份基线 JSON 逐指标对比')
    ap.add_argument('--active-window-ms', type=int, default=600,
                    help='采样时刻前后多少 ms 内有 control.hit 算「交互窗口内」（<=0 关闭）')
    ap.add_argument('--top', type=int, default=10, help='逐控件 / 未命中清单最多列几条')
    ap.add_argument('--require-perf', action='store_true',
                    help='录制里没有 frame.sample 时返回 1（给基线采集脚本用）')
    ap.add_argument('--self-test', action='store_true', help='跑自检后退出')
    args = ap.parse_args(argv)

    if args.self_test:
        return 0 if _self_test() else 1
    if not args.trace:
        ap.print_usage(sys.stderr)
        print('[perf-report] 缺少 --trace', file=sys.stderr)
        return 2
    if args.top < 0 or args.active_window_ms < 0:
        print('[perf-report] --top 与 --active-window-ms 不得为负', file=sys.stderr)
        return 2

    trace_path = Path(args.trace)
    if not trace_path.exists():
        print(f'[perf-report] 录制文件不存在: {trace_path}', file=sys.stderr)
        return 2
    rows = ui_trace_collect.read_jsonl(trace_path)
    if not rows:
        print('[perf-report] 录制文件为空', file=sys.stderr)
        return 2
    try:
        sid, session_rows = ui_trace_collect.pick_session(
            ui_trace_collect.group_by_session(rows), args.session)
    except SystemExit as exc:
        # 采集器用 SystemExit 报「会话不存在」；在本工具的口径里那是输入错误。
        print(f'[perf-report] {exc.code}', file=sys.stderr)
        return 2

    summary = summarize(session_rows, args.active_window_ms)
    summary['session'] = sid
    print(render(summary, args.top))

    if args.compare_base:
        try:
            base = _load(args.compare_base)
        except (OSError, ValueError) as exc:
            print(f'[perf-report] 基线读不了：{exc}', file=sys.stderr)
            return 2
        print('')
        print(f'与基线对比（{args.compare_base}，基线会话 {base.get("session", "?")}；'
              f'正数 = 本次更大）：')
        lines, comparable = compare(summary, base)
        if comparable:
            for ln in lines:
                print(ln)
        else:
            print('  没有可比的指标（两边至少要各有一条 frame.sample、延迟或回执样本）')

    if args.json_out:
        out_path = Path(args.json_out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(summary, ensure_ascii=False, indent=2),
                            encoding='utf-8')
        print('')
        print(f'[perf-report] 汇总已写入 {out_path}')

    if args.require_perf and summary['frames']['all']['samples'] == 0:
        print('[perf-report] 录制里没有可用的 frame.sample（性能采样没开或全程无帧）',
              file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
