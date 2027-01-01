# -*- coding: utf-8 -*-
"""smoke_vm_parallel.py — Z17 组间并行处理验收（不依赖 Voicemeeter 在线）。

驱动 vm_parallel_test.exe：两个同初态 PumpCtx 喂同一段确定性输入块序列，
分别走串行/并行路径（唯一实现 ProcessGroupVm），逐块位级比对输出缓冲 +
遥测终值精确相等 + 末块语义断言（变换/透传/mask/空指针组）+ 墙钟验证
（8 组 × 250µs 假插件成本：并行应 <60% 串行）+ B2 straggler 场景（worker
卡死 → fan-in 2ms 截止 → 冻结 → 恢复，回调墙钟有界 / 无引擎重入 /
parallelOn 不被 RT 改动 / 恢复后逐位一致）。

机器无关性：位级/语义断言与核数无关；单核（workers==0）时并行退化为串行，
exe 自动跳过墙钟与 straggler 断言只报 note——门禁仍应 PASS（降级路径本身
被验证）。

负载敏感（2026-12-14 A5 S3 实测）：geometry 场景的**前置**要求某个 worker
在 2 ms fan-in 窗口内认领 g7；机器忙时可能错过（单跑 3/3 过、全量套件内
偶发红）。exe 整体重试至多 3 次，只在前置未满足时重跑——retention 断言
本身不放宽；三次都错过才判红。
"""
import json
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EXE = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers', 'out', 'Release',
                   'vm_parallel_test.exe')

FAIL = []


def check(name, cond, detail=''):
    print(('PASS  ' if cond else 'FAIL  ') + name + ('  ' + detail if detail and not cond else ''))
    if not cond:
        FAIL.append(name)


# WIN-09/10/14/44 源码契约（quarantine 泄漏保命口径）
_pump = open(os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
             '02_voicemeeter_client', 'VmPumpCore.h'), encoding='utf-8').read()
_bridge = open(os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
               'bridge', 'vm_bridge', 'VmBridge.cpp'), encoding='utf-8').read()
check('WIN-09 shutdown checks join result + quarantine',
      'wr != WAIT_OBJECT_0' in _pump and 'parallelQuarantined' in _pump)
check('WIN-09 init refuses quarantined pool',
      'if (c->parallelQuarantined) return false;' in _pump)
check('WIN-10 DestroyEngines checks drain + stuck',
      'const bool drained = vmcore::WaitRtDrained' in _bridge and
      'engines-busy-leak' in _bridge)
check('WIN-14 start CAS + quarantine refuse',
      'g_starting.compare_exchange_strong' in _bridge and
      'bridge-quarantined' in _bridge)
check('WIN-44 monitor create checked',
      'monitor-create-failed' in _bridge)

check('vm_parallel_test.exe exists', os.path.exists(EXE), EXE)
if not os.path.exists(EXE):
    print('VMPARALLEL FAILURES:', FAIL)
    sys.exit(1)

def _run_once():
    """跑一次 exe，返回 (r, d, err)。err 非空 = 这次连结果都没拿到。"""
    try:
        r = subprocess.run([EXE], capture_output=True, text=True, errors="replace",
                           encoding="utf-8", timeout=180)
    except subprocess.TimeoutExpired:
        return None, None, 'timeout 180s — fan-in 挂死？'
    try:
        d = json.loads(r.stdout.strip().splitlines()[-1])
    except (ValueError, IndexError) as ex:
        return r, None, 'bad JSON: %s' % ex
    return r, d, None


# 重试只针对「场景前置」：geo 场景需要 worker 在 2 ms fan-in 窗口内认领 g7，
# 机器忙时会错过（此时 geoOk=false、geoNote 带「did not claim」）。retention
# 断言本身不放宽——前置没满足就重跑整只 exe，三次都错过才判红。
_ATTEMPTS = 3
r = d = None
err = None
for _attempt in range(1, _ATTEMPTS + 1):
    r, d, err = _run_once()
    if err:
        break
    if d.get('geoRan') is False or d.get('geoOk') is True:
        if _attempt > 1:
            print('NOTE geo 前置第 %d 次才满足（2ms fan-in 负载敏感）' % _attempt)
        break
    print('NOTE geo 前置未满足（第 %d/%d 次）：%s'
          % (_attempt, _ATTEMPTS, d.get('geoNote', '?')))

if err:
    check('exe finished (no deadlock)', False, err)
    print('VMPARALLEL FAILURES:', FAIL)
    sys.exit(1)

check('exit code 0', r.returncode == 0,
      'rc=%d err=%s' % (r.returncode, r.stderr.strip()[:200]))
check('valid JSON dict', isinstance(d, dict))

if d is not None:
    if not d.get('ran'):
        print('NOTE parallel skipped: %s' % d.get('note', '?'))
    else:
        # 位级一致 + 语义断言 + 遥测相等（exe 内 8 场景汇总，含 WIN-48 旁路/idle 测试信号）
        check('all scenarios ok (bit-exact/semantics/telemetry)', d.get('allOk') is True,
              'detail=%s' % d.get('detail', ''))
        check('perf assert ok', d.get('perfOk') is True,
              'note=%s' % (d.get('note', ''),))
        cores = d.get('cores', 0)
        workers = d.get('workers', 0)
        check('worker pool sane', isinstance(workers, int) and 0 <= workers <= 7,
              'workers=%s cores=%s' % (workers, cores))
        if cores >= 2:
            check('multi-core machine has workers', workers >= 1,
                  'workers=%s cores=%s' % (workers, cores))
        else:
            print('NOTE single-core: workers=%s，并行退化串行（exe 自跳墙钟断言）' % workers)
        ser = d.get('serUs', 0)
        par = d.get('parUs', 0)
        if workers >= 1:
            check('parallel wall < serial (real speedup)',
                  isinstance(ser, (int, float)) and isinstance(par, (int, float))
                  and par < ser,
                  'ser=%s par=%s' % (ser, par))

        # ---- 几何 ABI 与 B2 straggler ----
        check('geometry ABI transitions/rollback/lifecycle ok',
              d.get('geoCoreOk') is True,
              'note=%s' % (d.get('geoCoreNote', ''),))
        if d.get('geoRan'):
            check('geometry snapshot retention ok',
                  d.get('geoOk') is True,
                  'note=%s' % (d.get('geoNote', ''),))
        else:
            print('NOTE geometry snapshot skipped: %s' % d.get('geoNote', '?'))

        if d.get('stRan'):
            check('straggler all ok', d.get('stOk') is True,
                  'note=%s' % (d.get('stNote', ''),))
            # 核心断言：fan-in 2ms 截止——回调墙钟有界（pre-B2 的 4×10^8
            # 自旋 ≈ 4-12s / 卡死自愈 5s，反向验证据此判红）。4ms 期望值
            # （RT 自认领 ~4 组 × 500µs + 2ms 截止），100ms 留 25× 裕量。
            mx = d.get('stMaxCbMs', 0)
            check('straggler fan-in bounded (max callback <100ms)',
                  isinstance(mx, (int, float)) and 0 < mx < 100.0,
                  'maxCbMs=%s' % (mx,))
            check('straggler no engine re-entry', d.get('stReentered') is False)
            check('straggler parallelOn intact (RT not mutate)',
                  d.get('stParOn') == 1)
            check('straggler hung group resumed', d.get('stResume') is True)
        else:
            print('NOTE straggler skipped: %s' % d.get('stNote', '?'))

if FAIL:
    print('VMPARALLEL FAILURES:', FAIL)
    sys.exit(1)
print('VMPARALLEL ALL PASSED')
