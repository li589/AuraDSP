#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""bootstrap_apo_slots.py — 从当前生成的 ApoParamIndex.h 反推槽位清单。

B1 一次性迁移工具（勿当常规校验/再生手段，RV22-TLS-15；常规一致性
由 gen_apo_param_layout.py --check 守）：读取 `kApoNumParamIds` / `kApoNumParamTypes`
（数组长度 = APO_VALUES_CAPACITY），写出 tools/gen/apo_numeric_slots.json，
作为后续「显式槽位 + 容量预留 + 退役占位」的唯一真相。

- active 槽必须与 ApoParamIndex.h 的 id/类型一致；
- retired 槽（生成物里的 `__retired_<slot>`）从现有清单保留，不因重生丢失；
- `--check` 只校验一致性，不写文件。

用法：python3 tools/gen/bootstrap_apo_slots.py [--check]
"""
import json
import os
import re
import argparse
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
RETIRED_PREFIX = '__retired_'


def parse_index():
    src = open(INDEX_H, encoding='utf-8').read()
    count = int(re.search(r'#define APO_NUM_PARAM_COUNT (\d+)', src).group(1))
    capacity_match = re.search(r'#define APO_VALUES_CAPACITY (\d+)', src)
    capacity = int(capacity_match.group(1)) if capacity_match else CAPACITY
    ids_match = re.search(
        r'kApoNumParamIds\[(?:APO_NUM_PARAM_COUNT|APO_VALUES_CAPACITY)\]'
        r'\s*=\s*\{([^}]*)\}', src)
    ids_block = ids_match.group(1) if ids_match else ''
    tokens = [m.group(1) for m in
              re.finditer(r'"([^"]*)"|nullptr', ids_block)]
    assert len(tokens) == capacity, (len(tokens), capacity)
    active = {}
    retired_placeholders = set()
    for slot, token in enumerate(tokens):
        if token is None:
            continue
        if token.startswith(RETIRED_PREFIX):
            retired_placeholders.add(slot)
            continue
        assert slot < count, f'active 槽越过 numCount: {slot}'
        active[slot] = token
    type_block = re.search(
        r'kApoNumParamTypes\[(?:APO_NUM_PARAM_COUNT|APO_VALUES_CAPACITY)\]'
        r'\s*=\s*\{([^}]*)\}', src)
    types = ([int(x) for x in re.findall(r'\d+', type_block.group(1))]
             if type_block else [])
    assert len(types) == capacity, (len(types), capacity)
    assert active, 'ApoParamIndex.h 中没有任何 active id'
    assert len(active) == len(set(active.values())), 'duplicate numeric id'
    return active, types, capacity, retired_placeholders


def load_retired():
    if not os.path.exists(MANIFEST):
        return {}
    data = json.load(open(MANIFEST, encoding='utf-8'))
    return {e['slot']: e for e in data['slots']
            if e.get('state') == 'retired'}


def build_manifest(active, types, capacity, retired):
    allocated = max(set(active) | set(retired)) + 1
    slots = []
    for slot in range(allocated):
        if slot in active:
            entry = {'slot': slot, 'id': active[slot],
                     'type': TYPE_NAMES[types[slot]], 'state': 'active'}
        elif slot in retired:
            entry = dict(retired[slot])
            entry['slot'] = slot
            entry['state'] = 'retired'
            # 保留 retired 原 type（RV22-TLS-15）：生成器对 retired 恒写
            # 0=float，拿它覆盖会把原 int32/bool 退役槽改写成 float。
            if entry.get('type') not in TYPE_NAMES.values():
                entry['type'] = TYPE_NAMES[types[slot]]
        else:
            raise AssertionError(f'槽 {slot} 既非 active 也非 retired')
        slots.append(entry)
    return {'version': 1, 'capacity': capacity, 'slots': slots}


def validate_manifest_slots(data, capacity):
    """清单结构校验（RV22-TLS-15）：返回 (slots_by_slot, 错误串或 None)。

    重复 slot 不得被 dict 静默覆盖；slot 须 0..allocated-1 连续、
    为 int（bool 不算）；state/type 须合法（含 retired 的 type）。"""
    slots = {}
    for entry in data.get('slots') or []:
        slot = entry.get('slot')
        if type(slot) is not int or not 0 <= slot < capacity:
            return None, f'manifest slot 非法: {slot!r}'
        if slot in slots:
            return None, f'manifest slot 重复: {slot}'
        if entry.get('state') not in ('active', 'retired'):
            return None, f"manifest state 非法: {entry.get('state')!r} (slot {slot})"
        if entry.get('type') not in TYPE_NAMES.values():
            return None, f"manifest type 非法: {entry.get('type')!r} (slot {slot})"
        slots[slot] = entry
    allocated = max(slots) + 1 if slots else 0
    missing = [i for i in range(allocated) if i not in slots]
    if missing:
        return None, f'manifest 槽不连续，缺: {missing}'
    return slots, None


def render(manifest):
    lines = ['{', '  "version": 1,', f'  "capacity": {manifest["capacity"]},',
             '  "slots": [']
    entries = manifest['slots']
    for i, entry in enumerate(entries):
        comma = ',' if i + 1 < len(entries) else ''
        pid = 'null' if entry.get('id') is None else json.dumps(
            entry['id'], ensure_ascii=False)
        lines.append(
            '    {"slot": %d, "id": %s, "type": "%s", "state": "%s"}%s'
            % (entry['slot'], pid, entry['type'], entry['state'], comma))
    lines += ['  ]', '}', '']
    return '\n'.join(lines)


def main():
    _ap = argparse.ArgumentParser(
        description='一次性迁移工具：由 ApoParamIndex.h 反推槽位清单，'
                    '勿当常规校验/再生手段（RV22-TLS-15）')
    _ap.add_argument('--check', action='store_true', help='只校验不写盘')
    check = _ap.parse_args().check
    active, types, capacity, retired_placeholders = parse_index()
    if check:
        data = json.load(open(MANIFEST, encoding='utf-8'))
        if data.get('capacity') != capacity:
            print('DRIFT: manifest capacity 与 APO_VALUES_CAPACITY 不一致')
            return 1
        slots, err = validate_manifest_slots(data, capacity)
        if err:
            print(f'DRIFT: {err}')
            return 1
        for slot, pid in active.items():
            entry = slots.get(slot)
            if entry is None or entry.get('state') != 'active' \
                    or entry.get('id') != pid:
                print(f'DRIFT: manifest active 槽 {slot} 与产物不一致')
                return 1
            if entry.get('type') != TYPE_NAMES[types[slot]]:
                print(f'DRIFT: manifest 槽 {slot} 类型不一致')
                return 1
        for slot, entry in slots.items():
            if entry.get('state') == 'active' and slot not in active:
                print(f'DRIFT: manifest 多出 active 槽 {slot}')
                return 1
            if entry.get('state') == 'retired' and slot in active:
                print(f'DRIFT: manifest 槽 {slot} 标 retired 但产物为 active')
                return 1
            if entry.get('state') == 'retired' and slot not in retired_placeholders:
                print(f'DRIFT: manifest retired 槽 {slot} 未见于产物占位')
                return 1
        allocated = max(set(active) | set(slots)) + 1
        if allocated != int(re.search(r'#define APO_NUM_PARAM_COUNT (\d+)',
                                      open(INDEX_H, encoding='utf-8').read()).group(1)):
            print('DRIFT: manifest 已分配槽数与 numCount 不一致')
            return 1
        print(f'OK: {len(active)} active, capacity={capacity}')
        return 0
    manifest = build_manifest(active, types, capacity, load_retired())
    content = render(manifest)
    with open(MANIFEST, 'w', encoding='utf-8', newline='\n') as f:
        f.write(content)
    print(f'WROTE: {os.path.relpath(MANIFEST, ROOT)} '
          f'({len(manifest["slots"])} slots, capacity={capacity})')
    return 0


if __name__ == '__main__':
    sys.exit(main())
