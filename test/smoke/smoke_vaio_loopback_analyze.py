# smoke_vaio_loopback_analyze.py — VAIO 环回分析脚本口径门（C4/B7 验收判据）。
#
# 背景（2026-12-13 复核 VAIO 未竟任务 1「端到端回读与抓波分析」的验收
# 判据时定罪）：
#   ① 判据写的 ac1 ≥ 0.999 对 1 kHz 在定义上不可达——分析脚本的 ac1 是
#      滞后一个采样的归一化自相关，纯正弦恒等于 cos(2πf/fs)，1000Hz@48k
#      的上限是 0.99145（实测 0.991 已经顶到上限，不是保真度不够）；
#   ② 判据的另一半 THD+N ≤ -80 dB 此前无法判：分析脚本没有 THD+N 口径，
#      只报了 11k/19k 两个频点。机器上也没有留存阶段 4.2 的原始录音。
# 分析脚本已补 ac1 理论上限与正弦扣除法的 THD+N/THD，并带 --self-test。
# 本门转跑该自检，钉住三件事：已知失真读数准、判据边界（-80 dB）读数
# 准、字节序颠倒（白噪声专项定罪的 r∈{1,3} 旋转，指纹 ac1≈-0.528）必须
# 被判红——保证「拿它验收 C4/B7」这件事本身可信。纯 Python，两平台可跑。
import os
import subprocess
import sys

try:
    sys.stdout.reconfigure(errors='replace')
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOL = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers', 'tools',
                    'vaio_bridge_loopback_analyze.py')


def judge(returncode, out):
    """自检输出的判据（纯函数，便于反向自检）。"""
    problems = []
    if returncode != 0:
        problems.append(f'退出码 {returncode}')
    if 'self-test: PASS' not in out:
        problems.append('缺少 self-test: PASS 终判行')
    if 'FAIL' in out:
        problems.append('输出含 FAIL')
    # 反向对照必须以 PASS 形态出现在场（防「对照被删掉后恒绿」）。
    # 空白归一后再匹配：工具对缩进的断言行用可变宽度对齐。
    flat = ' '.join(out.split())
    for needle in ('REVERSE control: byte-swapped tone fails the -80 dB criterion',
                   'REVERSE control: ac1 far below its theoretical ceiling',
                   'ac1 ceiling for 1 kHz @ 48k is 0.99145',
                   'thdn within 0.4 dB of -80.00'):
        if ('PASS ' + needle) not in flat:
            problems.append(f'缺少 PASS：{needle}')
    return problems


def self_check():
    """judge() 的反向自检：三类坏输出都必须被判红，好输出必须判绿。"""
    ok = True
    good = ('PASS  thdn within 0.4 dB of -80.00\n'
            'PASS  REVERSE control: byte-swapped tone fails the -80 dB criterion\n'
            'PASS  REVERSE control: ac1 far below its theoretical ceiling\n'
            'PASS  ac1 ceiling for 1 kHz @ 48k is 0.99145\n'
            'vaio_bridge_loopback_analyze self-test: PASS\n')
    bad_cases = [
        ('非零退出码', 1, good),
        ('缺终判行', 0, good.replace('self-test: PASS', 'self-test: FAIL')),
        ('对照缺失', 0, '\n'.join(line for line in good.split('\n')
                                   if 'REVERSE control' not in line)),
        ('对照未过', 0, good.replace('PASS  REVERSE control: byte-swapped',
                                      'FAIL  REVERSE control: byte-swapped')),
    ]
    if judge(0, good):
        print('FAIL  judge() 对好输出判红')
        ok = False
    else:
        print('PASS  judge() 对好输出判绿')
    for name, rc, out in bad_cases:
        hit = bool(judge(rc, out))
        print(('PASS  ' if hit else 'FAIL  ') + f'反向自检：{name} 必须判红')
        ok &= hit
    return ok


def check(cond, detail):
    print(('PASS  ' if cond else 'FAIL  ') + detail)
    return cond


def main():
    ok = self_check()

    if not os.path.isfile(TOOL):
        print(f'smoke_vaio_loopback_analyze: FAIL (missing {TOOL})')
        return 1

    env = dict(os.environ)
    env['PYTHONIOENCODING'] = 'utf-8'
    try:
        proc = subprocess.run([sys.executable, TOOL, '--self-test'],
                              capture_output=True, text=True, encoding='utf-8',
                              errors='replace', env=env, timeout=600)
    except subprocess.TimeoutExpired:
        print('smoke_vaio_loopback_analyze: FAIL (self-test timed out)')
        return 1
    out = (proc.stdout or '') + (proc.stderr or '')
    sys.stdout.write(out)
    problems = judge(proc.returncode, out)
    for p in problems:
        ok &= check(False, f'自检判读：{p}')
    if not problems:
        ok &= check(True, '自检判读：口径全部成立（已知失真/边界/反向对照）')

    print('smoke_vaio_loopback_analyze: ' + ('PASS' if ok else 'FAIL'))
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
