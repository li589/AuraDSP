# smoke_ui_perf_report.py — UI 录制性能基线汇总器口径门（UI 测试体系 S6）。
#
# 背景（2026-12-13 处理「S6 性能基线」时定）：设计文档把 S6 定为
# 「性能基线采集 + 报告」，采集端 2026-12-07 就绪，缺的是把一段真实运行
# 数据读成数的工具。tools/gen/uitest/ui_perf_report.py 补这一半。汇总器
# 出错不会报错，只会给出一份看着合理的错数，之后再拿它当基线、当「覆盖率
# ≥ 90%」的判据——所以本门钉三件事：
#
#  ① 事件名对得上发射端：工具按 action 匹配 frame.sample /
#     interaction.latency / ack / control.register / control.hit，落盘行的
#     action 不带类别前缀（前缀在 cat 里）。Dart 侧改名或工具写错前缀，
#     结果都是「全部读成 0 条」且退出码 0——不报错的坏。
#  ② 工具自检没被掏空：转跑 --self-test，要求关键手算项在场且为 PASS。
#  ③ 命令行端到端：按真实行格式造一段录制，期望值在本文件里独立手算，
#     不调用工具的任何函数；并核对各退出码与工具登记。
#
# 纯 Python 标准库，无设备、无编译器，两平台可跑。
import json
import os
import re
import subprocess
import sys
import tempfile

try:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOL = os.path.join(ROOT, 'tools', 'gen', 'uitest', 'ui_perf_report.py')
TRACE_DART = os.path.join(ROOT, 'app', 'auradsp_app', 'lib', 'core', 'debug',
                          'debug_trace.dart')
MAIN_DART = os.path.join(ROOT, 'app', 'auradsp_app', 'lib', 'main.dart')
EVENTS_DART = os.path.join(ROOT, 'app', 'auradsp_app', 'lib', 'core', 'state',
                           'state_events.dart')
WASAPI_STATS_DART = os.path.join(ROOT, 'app', 'auradsp_app', 'lib', 'engine',
                                 'audio_out', 'wasapi_pump_stats.dart')
REGISTRY = os.path.join(ROOT, 'tools', 'registry.json')

# 发射端事件：(类别, action, data 里必须出现的键, 最少调用点数)。
EMITTERS = (
    ('ui', 'control.register', ('id', 'kind'), 1),
    ('ui', 'control.hit', ('id', 'widget', 'param'), 2),
    ('perf', 'frame.sample',
     ('fps', 'buildMs', 'rasterMs', 'jankFrames', 'windowMs', 'route'), 1),
    ('perf', 'interaction.latency', ('id', 'pointerToCommitMs', 'pointerToAckMs'), 1),
    ('engine', 'ack', ('id', 'rc', 'tookMs'), 1),
    ('perf', 'wasapi.stats', (), 1),
)

# 自检里必须以 PASS 在场的关键手算项（防「自检被删得只剩空壳」）。
SELFTEST_NEEDLES = (
    'percentile 最近秩 n=4 q=0.5：得 2，期望 2',
    '帧数还原要取整：59.9 fps × 0.5 s = 29.95 → 30：得 30，期望 30',
    'build 加权均值：得 3.5，期望 3.5',
    'build 不加权均值 = 13/3：得 4.333333333333333，期望 4.333333333333333±1e-12',
    '全局卡顿率 = 4/120：得 0.03333333333333333，期望 0.03333333333333333±1e-12',
    '交互窗口内样本数 = 3：得 3，期望 3',
    '交互窗口 200 ms 时只剩 2 个样本：得 2，期望 2',
    '回执往返 p95 = 9：得 9.0，期望 9',
    '无配对时间戳的成功回执 = 1：得 1，期望 1',
    '失败按 id 计数：得 {\'param.lpCode\': 1}，期望 {\'param.lpCode\': 1}',
    '未登记的命中单独列出：得 [\'legacy.control\']，期望 [\'legacy.control\']',
    '覆盖率 = 2/3：得 0.6666666666666666，期望 0.6666666666666666±1e-12',
    '与基线可比：得 True，期望 True',
    '无可比基线时返回 False：得 False，期望 False',
    '会话不存在 → 2（输入错误）：得 2，期望 2',
    '没有性能样本 + --require-perf → 1：得 1，期望 1',
    'WASAPI 快照数 = 1（坏样本剔除）：得 1，期望 1',
    'WASAPI 欠载计数：得 2，期望 2',
    'WASAPI 坏样本计数 = 1：得 1，期望 1',
    '报告含 WASAPI 欠载计数：得 True，期望 True',
    'WASAPI 对比行存在：得 True，期望 True',
)


def judge_selftest(returncode, out):
    """自检输出的判据（纯函数，便于反向自检）。"""
    problems = []
    if returncode != 0:
        problems.append(f'退出码 {returncode}')
    if re.search(r'(?m)^FAIL', out):
        problems.append('输出含 FAIL 行')
    if 'Traceback' in out:
        problems.append('自检抛了未捕获异常')
    flat = ' '.join(out.split())
    for needle in SELFTEST_NEEDLES:
        if ('PASS ' + needle) not in flat:
            problems.append(f'缺少 PASS：{needle}')
    return problems


def self_check():
    """judge_selftest() 的反向自检：坏输出必须判红，好输出必须判绿。"""
    ok = True
    good = 'smoke placeholder\n' + ''.join('PASS  ' + n + '\n' for n in SELFTEST_NEEDLES)

    def expect(name, cond):
        nonlocal ok
        print(('PASS  ' if cond else 'FAIL  ') + name)
        ok &= cond

    problems = judge_selftest(0, good)
    expect('judge() 对好输出判绿', not problems)
    bad_cases = [
        ('非零退出码', 1, good),
        ('缺一项关键手算项', 0, ''.join(
            line + '\n' for line in good.split('\n')
            if line and 'build 加权均值' not in line)),
        ('关键项在场但未过', 0, good.replace('PASS  build 加权均值', 'FAIL  build 加权均值')),
        ('自检抛异常', 0, good + 'Traceback (most recent call last):\n'),
    ]
    for name, rc, out in bad_cases:
        hit = bool(judge_selftest(rc, out))
        expect(f'反向自检：{name} 必须判红', hit)
    return ok


def check(cond, detail):
    print(('PASS  ' if cond else 'FAIL  ') + detail)
    return bool(cond)


def near(got, want, tol=1e-9):
    return isinstance(got, (int, float)) and not isinstance(got, bool) and abs(got - want) <= tol


def read(path):
    with open(path, 'r', encoding='utf-8') as f:
        return f.read()


def tail(text, lines=12):
    """工具输出的末尾几行：失败时带出来定位，免得只剩一句「退出码不对」。"""
    kept = text.rstrip().splitlines()[-lines:]
    return '\n'.join('      | ' + ln[:200] for ln in kept)


def emitter_blocks(src, cat, action):
    """Dart 里 event(cat, action, …) 各调用点之后的一小段源码。"""
    pat = re.compile(r"event\(\s*'%s',\s*'%s'," % (re.escape(cat), re.escape(action)))
    return [src[m.end():m.end() + 700] for m in pat.finditer(src)]


def source_contract(tool_src):
    """① 事件名与字段对得上发射端。"""
    ok = True
    dart = read(TRACE_DART)
    actions = dict(re.findall(r"(?m)^ACTION_(\w+) = '([^']+)'", tool_src))
    wanted = {'FRAME': 'frame.sample', 'LATENCY': 'interaction.latency',
              'ACK': 'ack', 'REGISTER': 'control.register', 'HIT': 'control.hit',
              'WASAPI': 'wasapi.stats'}
    ok &= check(actions == wanted, f'工具的 action 常量 = {wanted}（实际 {actions}）')
    ok &= check(not any('/' in a for a in actions.values()),
                '工具的 action 不带类别前缀（落盘行的前缀在 cat 字段）')
    # 落盘行：action 原样写出、类别单独一列——工具按不带前缀的 action 匹配据此成立。
    row_ok = (re.search(r"'cat':\s*cat,", dart) and re.search(r"'action':\s*action,", dart))
    ok &= check(bool(row_ok), 'DebugTrace.event 落盘行分开写 cat 与 action')
    for cat, action, keys, min_sites in EMITTERS:
        sites = emitter_blocks(dart, cat, action)
        ok &= check(len(sites) >= min_sites,
                    f'发射端有 event(\'{cat}\', \'{action}\')（{len(sites)} 处，应 ≥ {min_sites}）')
        for key in keys:
            has = sites and all(re.search(r"'%s'\s*:" % re.escape(key), s) for s in sites)
            ok &= check(bool(has), f'event(\'{cat}\', \'{action}\') 的 data 含 \'{key}\'')
    # wasapi.stats 的字段由 wasapi_pump_stats.dart 的 snapshot() 产出；
    # 工具读的键必须都在那里（发射端只做 data: stats 透传）。
    stats_src = read(WASAPI_STATS_DART)
    for key in ('polls', 'writes', 'framesWritten', 'underruns', 'starved',
                'stalls', 'pumpIntervalMs', 'writeGapMs', 'bufferLevel'):
        ok &= check(bool(re.search(r"'%s'\s*:" % key, stats_src)),
                    f'wasapi.stats 的 data 含 \'{key}\'（wasapi_pump_stats.dart）')
    # 帧数还原依赖的两条采集口径：fps = 帧数 / 窗口秒数；fps 保留一位小数。
    main_src = read(MAIN_DART)
    ok &= check(bool(re.search(r"fps:\s*n\s*/\s*\(spanMs\s*/\s*1000\.0\)", main_src)),
                'frame.sample 的 fps = 帧数 / 窗口秒数（帧数 = fps × windowMs 的还原据此成立）')
    ok &= check(bool(re.search(r"'fps':\s*_r\(fps\)", dart)),
                'frame.sample 的 fps 保留一位小数（还原帧数必须取整而非截断）')
    ok &= check(bool(re.search(r"windowMs:\s*spanMs\.round\(\)", main_src)),
                'frame.sample 的 windowMs 取整')
    # tookMs=-1 是「没有配对的发送时间戳」哨兵，不是耗时。
    ok &= check(bool(re.search(r"tookMs = t0 == null\s*\?\s*-1\s*:", read(EVENTS_DART))),
                'engine.ack 的 tookMs=-1 是无配对时间戳的哨兵')
    # 覆盖率的分母是 control.register：发射端必须只有这一条登记通道，且登记
    # 的 id 就是 control.hit 上报的 id。旧通道 uiControl 另按裸引擎参数 id 登记，
    # 那些条目永远等不到命中——合并前特效页点遍也到不了 90%。
    ok &= check('void uiControl(' not in dart,
                'ui 控件事件只有一条通道：旧通道 uiControl 已删')
    ok &= check(bool(re.search(r"registerControl\(id, kind: widget\);\s*_hitSeen\.add\(id\);",
                               dart)),
                'controlHit 登记的就是它上报的 id，并计入命中集合')
    return ok


def build_trace():
    """按真实行格式造录制：会话 e2e（完整）+ quiet（无性能事件）+ later（最后）。
    期望值见 assert_summary。"""
    seq = [0]

    def row(ts, session, cat, action, data):
        seq[0] += 1
        return {'ts': '2026-12-13' + ts, 'seq': seq[0], 'session': session,
                'cat': cat, 'action': action, 'data': data}

    def frame(ts, fps, build, raster, jank, window, route):
        return row(ts, 'e2e', 'perf', 'frame.sample',
                   {'fps': fps, 'buildMs': build, 'rasterMs': raster,
                    'jankFrames': jank, 'windowMs': window, 'route': route})

    rows = [row('T10:00:00.000', 'e2e', 'lifecycle', 'session.header', {'dpr': 1.5})]
    for cid, kind in (('param.eq.enable', 'auraSwitch'), ('param.eq.q', 'slider'),
                      ('param.eq.gain', 'slider'), ('plug.filter.all', 'pill')):
        rows.append(row('T10:00:00.010', 'e2e', 'ui', 'control.register',
                        {'id': cid, 'kind': kind}))
    frames = [
        frame('T10:00:00.100', 60.0, 2.0, 1.0, 0, 500, 'effects'),     # 30 帧
        frame('T10:00:00.700', 30.0, 10.0, 4.0, 2, 1000, 'effects'),   # 30 帧
        frame('T10:00:02.000', 120.0, 1.0, 1.0, 0, 500, 'plugins'),    # 60 帧
        frame('T10:00:02.100', float('nan'), 1.0, 1.0, 0, 500, ''),    # 坏：NaN
        frame('T10:00:02.150', 60.0, 1.0, 1.0, 0, 500, 'effects'),     # 有效：30 帧
        # 坏：缺 rasterMs
        row('T10:00:02.200', 'e2e', 'perf', 'frame.sample',
            {'fps': 60.0, 'buildMs': 1.0, 'jankFrames': 0, 'windowMs': 500, 'route': ''}),
        frame('T10:00:02.250', 59.9, 3.0, 1.0, 0, 500, ''),            # 29.95 → 30 帧，未标注 route
    ]
    rows += frames
    # 旧的 uiControl 事件（action='control'，无几何）：不是 control.hit，不得计入命中。
    rows.append(row('T10:00:02.260', 'e2e', 'ui', 'control',
                    {'id': 'param.eq.gain', 'widget': 'param', 'value': 1.0}))
    for ts, cid in (('T10:00:00.200', 'param.eq.enable'), ('T10:00:00.750', 'param.eq.q'),
                    ('T10:00:09.000', 'legacy.control')):
        rows.append(row(ts, 'e2e', 'ui', 'control.hit', {'id': cid, 'widget': 'slider'}))
    lat = [
        ('T10:00:00.220', 'param.eq.enable', 10.0, 14.0),
        ('T10:00:00.800', 'param.eq.q', 30.0, None),
        ('T10:00:00.900', 'param.eq.q', 50.0, None),
        ('T10:00:00.950', 'x', -1.0, None),  # 坏：负值
    ]
    for ts, cid, commit, ack in lat:
        data = {'id': cid, 'pointerToCommitMs': commit, 'frameCount': 0}
        if ack is not None:
            data['pointerToAckMs'] = ack
        rows.append(row(ts, 'e2e', 'perf', 'interaction.latency', data))
    acks = [
        ('T10:00:00.230', 'param.eq.enable', 0, 4),
        ('T10:00:00.810', 'param.eq.q', 0, 9),
        ('T10:00:00.960', 'param.eq.q', 0, 1),
        ('T10:00:03.000', 'param.eq.gain', 0, -1),      # 哨兵：无配对时间戳
        ('T10:00:03.100', 'param.lpCode', 5, 120),       # 失败
        ('T10:00:03.200', 'x', None, 3),                 # 坏：缺 rc
    ]
    for ts, cid, rc, took in acks:
        data = {'id': cid, 'tookMs': took}
        if rc is not None:
            data['rc'] = rc
        rows.append(row(ts, 'e2e', 'engine', 'ack', data))
    rows.append(row('T10:00:03.300', 'e2e', 'perf', 'wasapi.stats', {
        'polls': 100, 'writes': 90, 'framesWritten': 21600,
        'underruns': 2, 'starved': 1, 'stalls': 3,
        'bufferFrames': 1920, 'bufferMs': 40.0,
        'pumpIntervalMs': {'n': 99, 'window': 99, 'meanMs': 5.2, 'p50Ms': 5.0,
                           'p95Ms': 12.0, 'p99Ms': 20.0, 'maxMs': 25.0,
                           'bucketsMs': {'0-5': 80, '5-10': 10, '10-20': 5,
                                         '20-40': 4, '40-80': 0, '80-160': 0,
                                         '160-320': 0, '320+': 0}},
        'writeGapMs': {'n': 89, 'window': 89, 'meanMs': 5.1, 'p50Ms': 5.0,
                       'p95Ms': 8.0, 'p99Ms': 45.0, 'maxMs': 50.0,
                       'bucketsMs': {'0-5': 70, '5-10': 15, '10-20': 2,
                                     '20-40': 1, '40-80': 1, '80-160': 0,
                                     '160-320': 0, '320+': 0}},
        'bufferLevel': {'minFrames': 0, 'avgFrames': 1500.0, 'maxFrames': 1920,
                        'minPct': 0.0, 'avgPct': 78.1, 'maxPct': 100.0,
                        'availMinFrames': 0, 'availAvgFrames': 420.0,
                        'availMaxFrames': 1920,
                        'histogram': {'0': 2, '0-25%': 3, '25-50%': 5,
                                      '50-75%': 20, '75-100%': 70}}}))
    rows.append(row('T10:00:03.400', 'e2e', 'perf', 'wasapi.stats',
                    {'polls': 1}))  # 坏：缺字段
    rows.append(row('T10:00:12.000', 'quiet', 'ui', 'control.hit',
                    {'id': 'quiet.btn', 'widget': 'button'}))
    rows.append(row('T11:00:00.100', 'later', 'perf', 'frame.sample',
                    {'fps': 90.0, 'buildMs': 2.0, 'rasterMs': 2.0,
                     'jankFrames': 0, 'windowMs': 500, 'route': 'plugins'}))  # 45 帧
    lines = [json.dumps(r, ensure_ascii=False) for r in rows]
    lines.insert(5, '{"ts":"2026-12-13T10:00:00.015","seq":99,"sess')  # 被强杀的半行
    lines.insert(6, 'not json at all')
    return '\n'.join(lines) + '\n'


def run_tool(*args):
    env = dict(os.environ)
    env['PYTHONIOENCODING'] = 'utf-8'
    proc = subprocess.run([sys.executable, TOOL, *args], capture_output=True,
                          text=True, encoding='utf-8', errors='replace',
                          env=env, timeout=300)
    return proc.returncode, (proc.stdout or '') + (proc.stderr or '')


def load_summary(path):
    """读 --json 写出的汇总；没写出或不是合法 JSON 时返回 None。"""
    try:
        with open(path, 'r', encoding='utf-8') as f:
            return json.load(f)
    except (OSError, ValueError):
        return None


def assert_summary(s):
    """对汇总 JSON 的独立手算断言（不调用工具的任何函数）。"""
    ok = True
    # 帧数：60×0.5 + 30×1.0 + 120×0.5 + 60×0.5 + round(59.9×0.5) = 30+30+60+30+30
    frames = 30 + 30 + 60 + 30 + 30
    duration_ms = 500 + 1000 + 500 + 500 + 500
    a = s['frames']['all']
    ok &= check(a['samples'] == 5, f'有效帧样本 5 条（坏样本已剔除；实际 {a["samples"]}）')
    ok &= check(s['frames']['badSamples'] == 2, f'坏帧样本计数 2（实际 {s["frames"]["badSamples"]}）')
    ok &= check(a['frames'] == frames, f'帧数 = {frames}（实际 {a["frames"]}）')
    ok &= check(near(a['durationMs'], duration_ms), f'时长 = {duration_ms} ms（实际 {a["durationMs"]}）')
    ok &= check(near(a['fpsMean'], frames / (duration_ms / 1000.0)),
                f'fps 均值 = {frames}/{duration_ms / 1000.0:.1f} = {frames / (duration_ms / 1000.0)}'
                f'（实际 {a["fpsMean"]}）')
    ok &= check(a['jankFrames'] == 2 and near(a['jankRatio'], 2 / frames),
                f'卡顿帧 2、卡顿率 2/{frames}（实际 {a["jankFrames"]} / {a["jankRatio"]}）')
    # build 加权均值 = (2×30 + 10×30 + 1×60 + 1×30 + 3×30) / 180 = 540 / 180
    ok &= check(near(a['buildMs']['weightedMean'], 540 / frames),
                f'build 按帧数加权均值 = 540/{frames}（实际 {a["buildMs"]["weightedMean"]}）')
    ok &= check(near(a['buildMs']['mean'], 17 / 5),
                f'build 样本均值 = 17/5（实际 {a["buildMs"]["mean"]}）')
    ok &= check(a['buildMs']['p95'] == 10.0, f'build p95 = 10（实际 {a["buildMs"]["p95"]}）')
    routes = s['frames']['byRoute']
    ok &= check(sorted(routes) == ['(未标注)', 'effects', 'plugins'],
                f'按 route 分三组，空 route 记作「未标注」（实际 {sorted(routes)}）')
    ok &= check(routes.get('effects', {}).get('frames') == 90
                and routes.get('plugins', {}).get('frames') == 60
                and routes.get('(未标注)', {}).get('frames') == 30,
                '各 route 帧数 = effects 90 / plugins 60 / 未标注 30')
    # 交互窗口 ±600 ms：命中在 0.2 s 与 0.75 s → 只有 0.1 s 与 0.7 s 两个样本在内。
    act = s['frames']['active']
    ok &= check(act['samples'] == 2 and act['frames'] == 60,
                f'交互窗口内样本 2 条 / 60 帧（实际 {act["samples"]} / {act["frames"]}）')
    ok &= check(near(act['fpsMean'], 40.0), f'交互窗口内 fps 均值 = 40（实际 {act["fpsMean"]}）')

    la = s['latency']
    c = la['commitMs']
    ok &= check(c['n'] == 3 and near(c['mean'], 30.0) and c['p50'] == 30.0 and c['p95'] == 50.0,
                f'交互延迟 n=3、均值 30、p50 30、p95 50（实际 {c}）')
    ok &= check(la['badSamples'] == 1, f'坏延迟样本计数 1（实际 {la["badSamples"]}）')
    ok &= check(la['ackMs']['n'] == 1 and la['ackMs']['p95'] == 14.0,
                f'按下→引擎回执 n=1、p95 14（实际 {la["ackMs"]}）')
    ok &= check(la['byId'].get('param.eq.q', {}).get('p95') == 50.0
                and la['byId'].get('param.eq.enable', {}).get('p95') == 10.0,
                f'逐控件 p95：param.eq.q 50 / param.eq.enable 10（实际 {la["byId"]}）')

    k = s['ack']
    # 坏回执（缺 rc）单独计数，不进总数。
    ok &= check(k['total'] == 5 and k['ok'] == 4 and k['failed'] == 1,
                f'回执 总数 5 / 成功 4 / 失败 1（实际 {k["total"]}/{k["ok"]}/{k["failed"]}）')
    # 成功且有配对时间戳的耗时 = [4, 9, 1]；失败（120）与哨兵（-1）不进分布。
    ok &= check(k['tookMs']['n'] == 3 and k['tookMs']['p50'] == 4 and k['tookMs']['p95'] == 9,
                f'回执往返 n=3、p50 4、p95 9（实际 {k["tookMs"]}）')
    ok &= check(k['noTimestamp'] == 1 and k['failById'] == {'param.lpCode': 1}
                and k['badSamples'] == 1,
                f'无配对时间戳 1 / 失败按 id 计数 / 坏样本 1'
                f'（实际 {k["noTimestamp"]}/{k["failById"]}/{k["badSamples"]}）')

    cov = s['coverage']
    ok &= check(cov['registered'] == 4 and cov['hit'] == 2 and near(cov['ratio'], 0.5),
                f'覆盖率 登记 4 / 命中 2 / 50%（实际 {cov["registered"]}/{cov["hit"]}/{cov["ratio"]}）')
    ok &= check(cov['missed'] == ['param.eq.gain', 'plug.filter.all'],
                f'未命中清单含 param.eq.gain 与 plug.filter.all；旧 uiControl 事件不算命中'
                f'（实际 {cov["missed"]}）')
    ok &= check(cov['unregisteredHits'] == ['legacy.control'],
                f'未登记的命中单独列出（实际 {cov["unregisteredHits"]}）')

    wa = s['wasapi']
    ok &= check(wa['snapshots'] == 1 and wa['badSamples'] == 1
                and wa['latest']['underruns'] == 2
                and wa['latest']['starved'] == 1
                and wa['latest']['stalls'] == 3,
                f'WASAPI 快照 1 条 / 坏样本 1 / 欠载 2 / 饿死 1 / 迟到 3'
                f'（实际 {wa["snapshots"]}/{wa["badSamples"]}/'
                f'{wa["latest"]["underruns"]}/{wa["latest"]["starved"]}/'
                f'{wa["latest"]["stalls"]}）')
    return ok


def end_to_end():
    """③ 命令行端到端。工具中途崩掉时也要给出 FAIL 行，而不是让本门自己
    抛异常、丢掉终判行。"""
    ok = True
    tmp_ctx = tempfile.TemporaryDirectory(prefix='smoke_ui_perf_')
    try:
        tmp = tmp_ctx.name
        trace = os.path.join(tmp, 'trace.jsonl')
        with open(trace, 'w', encoding='utf-8') as f:
            f.write(build_trace())
        summary_path = os.path.join(tmp, 'summary.json')

        rc, out = run_tool('--trace', trace, '--session', 'e2e',
                           '--json', summary_path, '--require-perf')
        ok &= check(rc == 0, f'完整会话 + --require-perf → 0（实际 {rc}）\n{tail(out)}')
        summary = load_summary(summary_path)
        if not check(isinstance(summary, dict),
                     f'汇总 JSON 已写出且是合法 JSON\n{tail(out)}'):
            # 后面的数值断言都读这份 JSON，没有它就无从判起。
            return False
        try:
            ok &= assert_summary(summary)
        except (KeyError, TypeError, AttributeError, IndexError) as exc:
            ok &= check(False, f'汇总 JSON 的结构与约定不符：{type(exc).__name__}: {exc}')

        for needle in ('会话 e2e：', '覆盖率 50.0%', '卡顿帧 2（占 1.1%',
                       'route (未标注)', 'param.lpCode ×1', 'tookMs=-1',
                       'plug.filter.all', 'underruns=2', 'WASAPI 泵诊断'):
            ok &= check(needle in out, f'报告文本含「{needle}」')

        rc, out = run_tool('--trace', trace, '--json', summary_path)
        ok &= check(rc == 0, f'不带 --require-perf → 0（实际 {rc}）\n{tail(out)}')
        last = load_summary(summary_path)
        if not check(isinstance(last, dict), f'默认会话的汇总 JSON 已写出\n{tail(out)}'):
            return False
        ok &= check(last.get('session') == 'later'
                    and last.get('frames', {}).get('all', {}).get('frames') == 45,
                    f'默认取最后一个会话且只统计该会话（实际会话 {last.get("session")}、'
                    f'帧数 {last.get("frames", {}).get("all", {}).get("frames")}，'
                    f'期望 later / 45）')

        rc, out = run_tool('--trace', trace, '--session', 'e2e', '--compare', summary_path)
        ok &= check(rc == 0 and '与基线对比' in out,
                    f'--compare → 0 且有对比段落（实际 {rc}）\n{tail(out)}')
        # later：45 帧 / 0.5 s → fps 90；e2e：fps 60。差 -30.0。
        ok &= check('-30.0' in out, '对比行给出 fps 差 -30.0（基线 90 → 本次 60）')

        rc, out = run_tool('--trace', trace, '--session', 'quiet', '--require-perf')
        ok &= check(rc == 1, f'无性能事件的会话 + --require-perf → 1（实际 {rc}）')
        rc, out = run_tool('--trace', trace, '--session', 'quiet')
        ok &= check(rc == 0, f'无性能事件的会话、不带 --require-perf → 0（实际 {rc}）')
        rc, out = run_tool('--trace', trace, '--session', 'no-such-session')
        ok &= check(rc == 2, f'会话不存在 → 2（实际 {rc}）')
        rc, out = run_tool('--trace', os.path.join(tmp, 'missing.jsonl'))
        ok &= check(rc == 2, f'录制文件不存在 → 2（实际 {rc}）')
        rc, out = run_tool()
        ok &= check(rc == 2, f'缺 --trace → 2（实际 {rc}）')
    finally:
        tmp_ctx.cleanup()
    return ok


def registration():
    """工具登记：没登记 run.py 调不到。"""
    try:
        with open(REGISTRY, 'r', encoding='utf-8') as f:
            entries = json.load(f)
    except (OSError, ValueError) as exc:
        return check(False, f'registry.json 读不了：{exc}')
    if isinstance(entries, dict):
        entries = entries.get('tools') or entries.get('entries') or []
    hits = [e for e in entries if isinstance(e, dict) and e.get('name') == 'ui-perf-report']
    if not check(len(hits) == 1, 'tools/registry.json 恰有一条 ui-perf-report'):
        return False
    path = hits[0].get('path')
    on_disk = os.path.isfile(os.path.join(ROOT, 'tools', path or ''))
    return check(path == 'gen/uitest/ui_perf_report.py' and on_disk,
                 f'ui-perf-report 指向 gen/uitest/ui_perf_report.py（实际 {path}）')


def main():
    ok = self_check()
    ok &= registration()
    if not os.path.isfile(TOOL):
        print(f'smoke_ui_perf_report: FAIL (missing {TOOL})')
        return 1
    try:
        ok &= source_contract(read(TOOL))

        rc, out = run_tool('--self-test')
        sys.stdout.write(out)
        problems = judge_selftest(rc, out)
        for p in problems:
            ok &= check(False, f'自检判读：{p}')
        if not problems:
            ok &= check(True, f'自检判读：通过，{len(SELFTEST_NEEDLES)} 项关键手算项在场')

        ok &= end_to_end()
    except Exception as exc:  # noqa: BLE001 — 本门跑的是外部工具代码，崩了也要给终判行
        stack = getattr(exc, '__traceback__', None)
        where = ''
        while stack is not None:
            where = f'{os.path.basename(stack.tb_frame.f_code.co_filename)}:{stack.tb_lineno}'
            stack = stack.tb_next
        ok &= check(False, f'本门自身在 {where} 抛了异常：{type(exc).__name__}: {exc}')

    print('smoke_ui_perf_report: ' + ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
