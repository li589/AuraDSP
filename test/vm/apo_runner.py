# -*- coding: utf-8 -*-
"""ASCII-safe wrapper for apo_config on VMs (ssh codepage bypass).

Usage:
  python apo_runner.py endpoints
  python apo_runner.py install  \\u626c\\u58f0\\u5668   (escaped substring, real unicode inside)
  python apo_runner.py uninstall \\u626c\\u58f0\\u5668
  python apo_runner.py heartbeat [seconds]
All non-ASCII output is backslash-escaped so ssh transport stays clean.
校验失败一律 JSON 错误回包 + rc=2（TST1-61），不抛 traceback。
"""
import math
import re
import sys, json, os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
try:
    import apo_config as ac
except Exception as _import_err:  # 宾机上 apo_config 缺失/损坏时结构化报错
    ac = None
    _IMPORT_ERROR = _import_err
else:
    _IMPORT_ERROR = None

_U_ESCAPE = re.compile(r"\\u([0-9a-fA-F]{4})(?:\\u([0-9a-fA-F]{4}))?")


def esc(s):
    if s is None:
        return ''
    if isinstance(s, bytes):
        s = s.decode('utf-8', 'replace')
    return s.encode('ascii', 'backslashreplace').decode('ascii')


def dec(arg):
    """只解 \\uXXXX 转义（TST1-61），其余透传。

    旧实现 unicode_escape 二次解码：非转义中文被误解、字面反斜杠
    （如路径 C:\\temp、\\n）被吞成控制字符，端点子串匹配随之错位。
    代理对 \\uD83D\\uDE00 合并为单个码点；孤代理原样保留为对应码元。
    """
    def repl(m):
        hi = int(m.group(1), 16)
        if m.group(2) is not None:
            lo = int(m.group(2), 16)
            if 0xD800 <= hi <= 0xDBFF and 0xDC00 <= lo <= 0xDFFF:
                return chr(0x10000 + ((hi - 0xD800) << 10) + (lo - 0xDC00))
            return chr(hi) + chr(lo)
        return chr(hi)
    return _U_ESCAPE.sub(repl, arg)


def _err(code):
    print(json.dumps({'ok': False, 'error': code}, ensure_ascii=True))
    return 2


def main():
    if len(sys.argv) < 2:
        return _err('usage:endpoints|install|uninstall|heartbeat')
    cmd = sys.argv[1]
    if cmd not in ('endpoints', 'install', 'uninstall', 'heartbeat'):
        return _err('unknown_cmd:' + esc(cmd))
    if ac is None:
        print(json.dumps({'ok': False,
                          'error': 'apo_config_import:' + esc(repr(_IMPORT_ERROR))},
                         ensure_ascii=True))
        return 1
    try:
        if cmd == 'endpoints':
            out = []
            for e in ac.find_endpoints():
                out.append({
                    'dir': e.get('dir'),
                    'name': esc(e.get('name')),
                    'friendly': esc(e.get('friendlyName')),
                    'id': esc((e.get('id') or '')[:48]),
                })
            print(json.dumps(out, ensure_ascii=True))
            return 0
        if cmd in ('install', 'uninstall'):
            if len(sys.argv) < 3:
                return _err('missing_substr')
            sub = dec(sys.argv[2])
            force = '--force' in sys.argv
            mode = 'sfx-efx'
            if '--mode' in sys.argv:
                idx = sys.argv.index('--mode')
                if idx + 1 >= len(sys.argv) or not sys.argv[idx + 1] \
                        or sys.argv[idx + 1].startswith('--'):
                    return _err('missing_mode_value')
                mode = sys.argv[idx + 1]
            if cmd == 'install':
                r = ac.cmd_install(sub, mode=mode, force=force, as_json=True)
            else:
                r = ac.cmd_uninstall(sub, as_json=True)
            print(esc(r) if isinstance(r, str)
                  else json.dumps(r, ensure_ascii=True, default=esc))
            return 0
        # heartbeat
        seconds = 5.0
        if len(sys.argv) > 2:
            try:
                seconds = float(sys.argv[2])
            except ValueError:
                return _err('bad_heartbeat_seconds:' + esc(sys.argv[2]))
            if not math.isfinite(seconds) or seconds < 0:
                return _err('bad_heartbeat_seconds:' + esc(sys.argv[2]))
        r = ac.read_heartbeat(seconds)
        print(json.dumps(r, ensure_ascii=True, default=esc))
        return 0
    except Exception as e:
        print(json.dumps({'ok': False, 'error': esc(repr(e))},
                         ensure_ascii=True))
        return 1


if __name__ == '__main__':
    sys.exit(main())
