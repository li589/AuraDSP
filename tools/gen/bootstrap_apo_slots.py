#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""bootstrap_apo_slots.py — 从当前生成的 ApoParamIndex.h 反推槽位清单。

一次性迁移工具（B1）：读取现有 `kApoNumParamIds` / `kApoNumParamTypes`
（417 槽，顺序即历史布局），写出 tools/gen/apo_numeric_slots.json，
作为后续「显式槽位 + 容量预留 + 退役占位」的唯一真相。

用法：python3 tools/gen/bootstrap_apo_slots.py [--check]
  --check 只校验现有清单与 ApoParamIndex.h 一致，不写文件。
"""
import json
import os
import re
import sys

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
INDEX_H = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
                       '03_system_apo', 'ApoParamIndex.h')
MANIFEST = os.path.join(ROOT, 'tools', 'gen', 'apo_numeric_slots.json')
CAPACITY = 480
TYPE_NAMES = {0: 'float', 1: 'int32', 2: 'bool'}


def parse_index():
    src = open(INDEX_H, encoding='utf-8').read()
    count = int(re.search(r'#define APO_NUM_PARAM_COUNT (\d+)', src).group(1))
    capacity_match = re.search(r'#define APO_VALUES_CAPACITY (\d+)', src)
    capacity = int(capacity_match.group(1)) if capacity_match else CAPACITY
    ids_match = re.search(
        r'kApoNumParamIds\[(?:APO_NUM_PARAM_COUNT|APO_VALUES_CAPACITY)\]'
        r'\s*=\s*\{([^}]*)\}', src)
    ids_block = ids_match.group(1) if ids_match else ''
    ids = re.findall(r'"([^"]+)"', ids_block)
    type_tokens = re.findall(
        r'kApoNumParamTypes\[(?:APO_NUM_PARAM_COUNT|APO_VALUES_CAPACITY)\]'
        r'\s*=\s*\{([^}]*)\}', src)
    types = [int(x) for x in re.findall(r'\d+', type_tokens[0])] if type_tokens else []
    assert len(ids) == count, (len(ids), count)
    assert len(types) in (0, capacity), (len(types), capacity)
    assert len(ids) == len(set(ids)), 'duplicate numeric id in ApoParamIndex.h'
    return ids, types, capacity


def build_manifest(ids, types):
    slots = [
        {'slot': i, 'id': pid,
         'type': TYPE_NAMES[types[i] if i < len(types) else 0],
         'state': 'active'}
        for i, pid in enumerate(ids)
    ]
    return {'version': 1, 'capacity': CAPACITY, 'slots': slots}


def main():
    check = '--check' in sys.argv
    ids, types, capacity = parse_index()
    manifest = build_manifest(ids, types)
    manifest['capacity'] = capacity
    # 一槽一行，便于 diff 与人工核对（json 输出仍由 --check 校验等价）。
    lines = ['{', '  "version": 1,', f'  "capacity": {capacity},',
             '  "slots": [']
    for i, entry in enumerate(manifest['slots']):
        comma = ',' if i + 1 < len(manifest['slots']) else ''
        lines.append(
            '    {"slot": %d, "id": %s, "type": "%s", "state": "active"}%s'
            % (entry['slot'], json.dumps(entry['id'], ensure_ascii=False),
               entry['type'], comma))
    lines += ['  ]', '}', '']
    content = '\n'.join(lines)
    if check:
        data = json.load(open(MANIFEST, encoding='utf-8'))
        slots = {e['slot']: e for e in data['slots']}
        if data.get('capacity') != capacity:
            print('DRIFT: manifest capacity 与 APO_VALUES_CAPACITY 不一致')
            return 1
        for i, pid in enumerate(ids):
            e = slots.get(i)
            if e is None or e.get('id') != pid or e.get('state') != 'active':
                print(f'DRIFT: manifest slot {i} 与 ApoParamIndex.h 不一致')
                return 1
            if i < len(types) and e.get('type') != TYPE_NAMES[types[i]]:
                print(f'DRIFT: manifest slot {i} 类型不一致')
                return 1
        active_extra = [s for s, e in slots.items()
                        if e.get('state') == 'active' and s >= len(ids)]
        if active_extra:
            print(f'DRIFT: manifest 多出 active 槽: {active_extra}')
            return 1
        print(f'OK: {len(ids)} slots, capacity={capacity}')
        return 0
    with open(MANIFEST, 'w', encoding='utf-8', newline='\n') as f:
        f.write(content)
    print(f'WROTE: {os.path.relpath(MANIFEST, ROOT)} '
          f'({len(ids)} slots, capacity={CAPACITY})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
