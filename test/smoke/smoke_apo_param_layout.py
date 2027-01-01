# smoke_apo_param_layout.py — APO 共享参数块布局漂移门（设计 D4）
#
# 三方一致性：① 生成器 --check（引擎表 → C/Dart 序号表不漂移）；
# ② 手写 ApoShared.h 的布局常量与生成器常量交叉断言；
# ③ 生成产物自身的哨兵（计数、首末 id、字符串槽表）。
import importlib.util
import copy
import json
import os
import re
import subprocess
import sys
import tempfile

# Windows 控制台多为 cp1252：中文标签 print 会 UnicodeEncodeError
# 让门自杀（2026-11-10 J5 实测）；放宽为 replace 只损字形不损裁定。
try:
    sys.stdout.reconfigure(errors='replace')
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
FAIL = []


def check(cond, label):
    print(('  PASS ' if cond else '  FAIL ') + label)
    if not cond:
        FAIL.append(label)


def read(p):
    with open(os.path.join(ROOT, p), encoding='utf-8') as f:
        return f.read()


def check_compressor_law_ids_declared():
    """Remove each appended id in a temp source and require the real parser to reject it."""
    generator_path = os.path.join(ROOT, 'tools', 'gen', 'gen_apo_param_layout.py')
    spec = importlib.util.spec_from_file_location('gen_apo_param_layout', generator_path)
    generator = importlib.util.module_from_spec(spec)
    old_dont_write_bytecode = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    try:
        spec.loader.exec_module(generator)
    finally:
        sys.dont_write_bytecode = old_dont_write_bytecode

    source = read('engine/engine_param_table.h')
    original_path = generator.PARAM_TABLE
    try:
        with tempfile.TemporaryDirectory(prefix='apo_compressor_ids_') as td:
            for pid in generator.COMPRESSOR_LAW_IDS:
                pattern = (rf'(?m)^[ \t]*PARAM_FLOAT\(\s*"{re.escape(pid)}"'
                           rf'[^\r\n]*(?:\r?\n|$)')
                mutated, count = re.subn(pattern, '', source, count=1)
                check(count == 1, f'幽灵槽回归夹具移除 {pid} 声明')
                if count != 1:
                    continue
                path = os.path.join(td, pid + '.h')
                with open(path, 'w', encoding='utf-8', newline='\n') as f:
                    f.write(mutated)
                generator.PARAM_TABLE = path
                try:
                    generator.parse_numeric_params()
                except AssertionError as exc:
                    check(pid in str(exc),
                          f'生成器必须拒绝缺失的 {pid}，不得追加幽灵槽')
                else:
                    check(False, f'生成器必须拒绝缺失的 {pid}，不得追加幽灵槽')
    finally:
        generator.PARAM_TABLE = original_path


def check_file_effect_enable_ids_declared():
    """CI-1: FILE_EFFECT_ENABLE_IDS 此前只被扫描跳过 + 硬编码 BOOL
    追加，生成器从不断言其声明存在/类型——删/改名/改类型后
    --check 与 smoke 仍全绿（幽灵槽）。与 COMPRESSOR_LAW_IDS
    同口径：删声明或改类型都必须让生成器抛错且消息含 pid。"""
    generator_path = os.path.join(ROOT, 'tools', 'gen', 'gen_apo_param_layout.py')
    spec = importlib.util.spec_from_file_location('gen_apo_param_layout', generator_path)
    generator = importlib.util.module_from_spec(spec)
    old_dont_write_bytecode = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    try:
        spec.loader.exec_module(generator)
    finally:
        sys.dont_write_bytecode = old_dont_write_bytecode

    source = read('engine/engine_param_table.h')
    original_path = generator.PARAM_TABLE
    try:
        with tempfile.TemporaryDirectory(prefix='apo_file_effect_ids_') as td:
            for pid in generator.FILE_EFFECT_ENABLE_IDS:
                line_pat = (rf'(?m)^[ \t]*PARAM_CUSTOM_SET_STANDARD_GET\(\s*"{re.escape(pid)}"'
                            rf'[^\r\n]*(?:\r?\n|$)')
                # (a) 删声明
                mutated, count = re.subn(line_pat, '', source, count=1)
                check(count == 1, f'文件效应夹具移除 {pid} 声明')
                if count == 1:
                    path = os.path.join(td, pid + '.del.h')
                    with open(path, 'w', encoding='utf-8', newline='\n') as f:
                        f.write(mutated)
                    generator.PARAM_TABLE = path
                    try:
                        generator.parse_numeric_params()
                    except AssertionError as exc:
                        check(pid in str(exc),
                              f'生成器必须拒绝缺失的 {pid}，不得追加幽灵槽')
                    else:
                        check(False, f'生成器必须拒绝缺失的 {pid}，不得追加幽灵槽')
                # (b) 改类型 kBool -> kFloat
                mutated2, count2 = re.subn(
                    line_pat,
                    lambda m: m.group(0).replace('ParamType::kBool',
                                                 'ParamType::kFloat'),
                    source, count=1)
                check(count2 == 1, f'文件效应夹具改型 {pid}')
                if count2 == 1:
                    path = os.path.join(td, pid + '.type.h')
                    with open(path, 'w', encoding='utf-8', newline='\n') as f:
                        f.write(mutated2)
                    generator.PARAM_TABLE = path
                    try:
                        generator.parse_numeric_params()
                    except AssertionError as exc:
                        check(pid in str(exc),
                              f'生成器必须拒绝改型的 {pid}（须 kBool）')
                    else:
                        check(False, f'生成器必须拒绝改型的 {pid}（须 kBool）')
    finally:
        generator.PARAM_TABLE = original_path


def check_apply_priority_plan(c_h, dart):
    """The worker must replay the bass mode recipe before explicit harmonics."""
    c_ids_match = re.search(
        r'kApoNumParamIds\[APO_VALUES_CAPACITY\]\s*=\s*\{([^}]*)\}', c_h)
    c_ids = re.findall(r'"([^"]+)"', c_ids_match.group(1)) if c_ids_match else []
    c_priority_match = re.search(
        r'kApoPriorityParamIndices\[APO_PRIORITY_PARAM_COUNT\]\s*=\s*\{([^}]*)\}',
        c_h)
    dart_priority_match = re.search(
        r'kApoPriorityParamIndices\s*=\s*\[([^\]]*)\]', dart)
    c_dependent_counts_match = re.search(
        r'kApoPriorityDependentCounts\[APO_PRIORITY_PARAM_COUNT\]\s*=\s*\{([^}]*)\}',
        c_h)
    dart_dependent_counts_match = re.search(
        r'kApoPriorityDependentCounts\s*=\s*\[([^\]]*)\]', dart)
    c_dependent_match = re.search(
        r'kApoDependentParamIndices\[APO_DEPENDENT_PARAM_COUNT\]\s*=\s*\{([^}]*)\}',
        c_h)
    dart_dependent_match = re.search(
        r'kApoDependentParamIndices\s*=\s*\[([^\]]*)\]', dart)
    c_priority = ([int(x) for x in re.findall(r'\d+', c_priority_match.group(1))]
                  if c_priority_match else [])
    dart_priority = ([int(x) for x in re.findall(r'\d+', dart_priority_match.group(1))]
                     if dart_priority_match else [])
    c_dependent_counts = ([int(x) for x in re.findall(
        r'\d+', c_dependent_counts_match.group(1))]
        if c_dependent_counts_match else [])
    dart_dependent_counts = ([int(x) for x in re.findall(
        r'\d+', dart_dependent_counts_match.group(1))]
        if dart_dependent_counts_match else [])
    c_dependents = ([int(x) for x in re.findall(
        r'\d+', c_dependent_match.group(1))]
        if c_dependent_match else [])
    dart_dependents = ([int(x) for x in re.findall(
        r'\d+', dart_dependent_match.group(1))]
        if dart_dependent_match else [])
    priority_ids = [c_ids[i] for i in c_priority if 0 <= i < len(c_ids)]
    dependent_ids = [c_ids[i] for i in c_dependents if 0 <= i < len(c_ids)]
    check(priority_ids == ['bass.mode'],
          'APO 应用优先计划仅含 bass.mode（不含 harmonics/harmonicblend）')
    check(c_priority == [42] and dart_priority == [42],
          'C/Dart 优先计划将既有 bass.mode 槽 @42 前置')
    check(dependent_ids == ['bass.harmonics', 'bass.harmonicblend'],
          'APO 依赖计划仅含显式 harmonics/harmonicblend')
    check(c_dependent_counts == [2] and dart_dependent_counts == [2]
          and c_dependents == [40, 41] and dart_dependents == [40, 41],
          'C/Dart 依赖元数据将 bass.mode 映射到既有谐波槽 @40/@41')


def check_manifest_slot_mutations(generator):
    """B2 夹具：退役一个槽 / 新增一个槽，既有槽号与偏移都不得移动。

    RV22-TST-08：layout() 只依赖 capacity，单比偏移近乎同义反复；
    变异前后对全槽 (id,type,state) 逐项比对，只许目标槽变化。
    硬编码 416/417/418/480 为当前清单钉值，下一个参数追加时同步改。
    """
    baseline = generator.layout(generator.load_manifest()[0])
    base_params, _cap, _alloc = generator.parse_numeric_params()
    base_manifest = json.load(open(generator.MANIFEST, encoding='utf-8'))
    original_manifest = generator.MANIFEST
    original_table = generator.PARAM_TABLE
    try:
        with tempfile.TemporaryDirectory(prefix='apo_slots_mut_') as td:
            # (a) 退役 416（comp.band7.knee）：槽号保留，偏移不变。
            retired = copy.deepcopy(base_manifest)
            for entry in retired['slots']:
                if entry['slot'] == 416:
                    entry['state'] = 'retired'
                    entry['id'] = 'comp.band7.knee'
            mpath = os.path.join(td, 'retire.json')
            with open(mpath, 'w', encoding='utf-8', newline='\n') as f:
                json.dump(retired, f, ensure_ascii=False, indent=2)
            generator.MANIFEST = mpath
            params, capacity, allocated = generator.parse_numeric_params()
            check(capacity == 480 and allocated == 418,
                  '退役夹具：容量/已分配槽不变')
            check(params[416][2] == 'retired'
                  and params[415][0] == 'comp.band6.knee',
                  '退役夹具：416 变占位、相邻 active 槽不移动')
            moved = [i for i, (a, b) in enumerate(zip(base_params, params))
                     if a != b and i != 416]
            check(not moved and len(params) == len(base_params),
                  '退役夹具：除 416 外全槽 (id,type,state) 不变')
            if moved:
                print(f'    移动槽: {moved[:10]}')
            check(generator.layout(capacity) == baseline,
                  '退役夹具：字符串区/尾段偏移不变')

            # (b) 追加 418：容量内新增不移动既有偏移。
            added = copy.deepcopy(base_manifest)
            added['slots'].append({
                'slot': 418, 'id': 'test.newparam', 'type': 'float',
                'state': 'active',
            })
            apath = os.path.join(td, 'add.json')
            with open(apath, 'w', encoding='utf-8', newline='\n') as f:
                json.dump(added, f, ensure_ascii=False, indent=2)
            table = read('engine/engine_param_table.h')
            tpath = os.path.join(td, 'table.h')
            with open(tpath, 'w', encoding='utf-8', newline='\n') as f:
                f.write(table + '\n    PARAM_FLOAT("test.newparam", '
                        'test_newparam, 0.0f, 1.0f, nullptr),\n')
            generator.PARAM_TABLE = tpath
            generator.MANIFEST = apath
            params, capacity2, allocated2 = generator.parse_numeric_params()
            check(capacity2 == 480 and allocated2 == 419,
                  '新增夹具：容量不变、已分配 +1')
            check(params[418][0] == 'test.newparam',
                  '新增夹具：新槽落在预留位 418')
            moved = [i for i, (a, b) in enumerate(zip(base_params, params))
                     if a != b and i != 418]
            check(not moved and len(params) == len(base_params),
                  '新增夹具：除 418 外全槽 (id,type,state) 不变')
            if moved:
                print(f'    移动槽: {moved[:10]}')
            check(generator.layout(capacity2) == baseline,
                  '新增夹具：既有字符串区/尾段偏移不变')
    finally:
        generator.MANIFEST = original_manifest
        generator.PARAM_TABLE = original_table


def check_host_stable_slot_contract(host_cpp, rules_h):
    """host 必须按 numCount 读取、跳过空/退役槽、用容量位基址。"""
    check('apo_slot_rules::ClampNumCount(hdr[4])' in host_cpp,
          'host 从块头 numCount 读取并经纯规则钳制')
    check('count > kCapacity ? kCapacity : count' in rules_h,
          '规则头实现容量钳制')
    check('i < numLimit' in host_cpp,
          'host 数值循环按动态 numCount 收敛')
    check('apo_slot_rules::IsApplicableSlot(i, numLimit)' in host_cpp,
          'host 用纯规则跳过空闲/退役占位槽')
    check('std::strncmp(id, "__retired_", 10) != 0' in rules_h,
          '规则头识别退役占位前缀')
    check('bitSet(APO_STR_MASK_BASE + s)' in host_cpp,
          'host 字符串位基址=容量')


def main():
    # ① 生成器漂移检查（实跑 --check，以其退出码为准）
    r = subprocess.run(
        [sys.executable, os.path.join(ROOT, 'tools', 'gen', 'gen_apo_param_layout.py'), '--check'],
        capture_output=True, text=True, env={**os.environ, "PYTHONIOENCODING": "utf-8"}, encoding="utf-8", errors="replace")
    check(r.returncode == 0, 'gen_apo_param_layout --check 无漂移')
    for line in r.stdout.splitlines():
        print('    ' + line)

    check_compressor_law_ids_declared()
    check_file_effect_enable_ids_declared()
    generator_path = os.path.join(
        ROOT, 'tools', 'gen', 'gen_apo_param_layout.py')
    spec = importlib.util.spec_from_file_location(
        'gen_apo_param_layout_mut', generator_path)
    generator = importlib.util.module_from_spec(spec)
    old_dont_write_bytecode = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    try:
        spec.loader.exec_module(generator)
    finally:
        sys.dont_write_bytecode = old_dont_write_bytecode
    check_manifest_slot_mutations(generator)

    c_h = read('core/desktop/windows-drivers/03_system_apo/ApoParamIndex.h')
    dart = read('app/auradsp_app/lib/engine/apo_param_index.dart')
    shared = read('core/desktop/windows-drivers/03_system_apo/ApoShared.h')

    # ③ 产物哨兵
    # Task 18：文件路径与文件效果开关必须走同一 APO 闭环。两个 enable
    # 只许追加在既有 340 槽之后，旧索引及全部字符串绝对偏移规则由
    # 生成器统一维护；v5/v6 版本全等门继续让异版宿主安全拒绝。
    # Task 1 v7：threshold/ratio 再追加到 342/343，既有 0..341 序号不动。
    count_c = int(re.search(r'#define APO_NUM_PARAM_COUNT (\d+)', c_h).group(1))
    count_d = int(re.search(r'const int kApoNumParamCount = (\d+);', dart).group(1))
    check(count_c == count_d and count_c >= 400,
          f'C/Dart 数值参数计数一致且覆盖 P2（{count_c}/{count_d}）')
    # v22：容量预留/字符串位基址/偏移公式（B2 稳定槽位）。
    cap_c = int(re.search(r'#define APO_VALUES_CAPACITY (\d+)', c_h).group(1))
    cap_d = int(re.search(r'const int kApoValuesCapacity = (\d+);', dart).group(1))
    base_d = int(re.search(r'const int kApoStrMaskBase = (\d+);', dart).group(1))
    values_off = int(re.search(r'APO_BLOCK_VALUES_OFFSET (\d+)', c_h).group(1))
    strings_off = int(re.search(r'APO_BLOCK_STRINGS_OFFSET (\d+)', c_h).group(1))
    check(cap_c == cap_d == 480 and base_d == cap_d,
          f'v22 容量/字符串位基址两侧一致（{cap_c}/{cap_d}/{base_d}）')
    check(strings_off == values_off + 4 * cap_c,
          f'v22 字符串区偏移按容量固定（{values_off}+4×{cap_c}={strings_off}）')
    check(cap_c + 6 <= 512, 'v22 mask 位宽容纳 capacity + 6 字符串槽')
    ids_block = re.search(
        r'kApoNumParamIds\[APO_VALUES_CAPACITY\]\s*=\s*\{([^}]*)\}', c_h)
    id_count = len(re.findall(r'"[^"]*"|nullptr', ids_block.group(1))) if ids_block else -1
    check(id_count == cap_c, f'kApoNumParamIds 数组长度 = capacity（{id_count}/{cap_c}）')
    check("'convolver.enable': 340" in dart and "'ddc.enable': 341" in dart
          and '"convolver.enable"' in c_h and '"ddc.enable"' in c_h,
          'Task18 文件效果 enable 追加槽（convolver@340 / ddc@341）')
    check("'comp.threshold': 342" in dart and "'comp.ratio': 343" in dart
          and '"comp.threshold"' in c_h and '"comp.ratio"' in c_h,
          'Task1 压缩阈值/比率追加槽（threshold@342 / ratio@343）')
    # 全面复审 S3（APO-1）：追加段哨兵——自定义 setter 家族入块、
    # 存量首槽不移位、块版本三方全等（ApoShared 手写 vs 两生成产物）。
    # 第四十七轮 S3：channels.count 自豁免移入白名单 @335，
    # channels.mode 起尾段移位一格（336 … viz.fftSize@339）。
    check("'channels.count': 335" in dart
          and "'channels.mode': 336" in dart
          and "'viz.fftSize': 339" in dart,
          'S3 追加段入块（channels.count@335 … viz.fftSize@339）')
    ver_c = int(re.search(r'APO_PARAM_BLOCK_VERSION (\d+)', c_h).group(1))
    ver_d = int(re.search(r'const int kApoParamBlockVersion = (\d+);', dart).group(1))
    ver_s = int(re.search(r'#define APO_PARAMS_VERSION (\d+)u', shared).group(1))
    check(ver_c == ver_d == ver_s and ver_s >= 22,
          f'参数块版本三方全等且 ≥v22（{ver_c}/{ver_d}/{ver_s}）')
    # R-G04-1 v8：exciter.even 追加为数值槽 344，存量 0..343 不动。
    check("'exciter.even': 344" in dart and '"exciter.even"' in c_h,
          'R-G04-1 激励器偶次谐波追加槽（exciter.even@344）')
    check("'deesser.threshold': 417" in dart
          and '"deesser.threshold"' in c_h,
          'L-8 去齿音阈值追加槽（deesser.threshold@417，v22 容量内）')
    # P1a v9：comp.knee 追加为数值槽 345，存量 0..344 不动。
    check("'comp.knee': 345" in dart and '"comp.knee"' in c_h,
          'P1a 压缩软拐点追加槽（comp.knee@345）')
    check("'comp.mix': 346" in dart and '"comp.mix"' in c_h,
          'P1b 压缩干湿比追加槽（comp.mix@346）')
    check("'comp.attack': 347" in dart and '"comp.attack"' in c_h
          and "'comp.release': 348" in dart and '"comp.release"' in c_h,
          'P1c 压缩 Attack/Release 追加槽（347/348）')
    sc = int(re.search(r"'comp.sc_hpf': (\d+)", dart).group(1))
    mb = int(re.search(r"'comp.mb_enable': (\d+)", dart).group(1))
    last = int(re.search(r"'comp.band7.mute': (\d+)", dart).group(1))
    check(mb == sc + 1 and last == mb + 49,
          f'P2 段参数连续追加（sc_hpf={sc}, mb={mb}, band7.mute={last}）')
    # 第四十一轮：尾段分端点覆写表常量双侧一致。Task 1 v7 在数值
    # 尾段追加两个 float 槽，字符串区与覆写表各后移 8B；旧槽序号不变。
    ov_c = int(re.search(r'APO_EP_OVERRIDE_OFFSET (\d+)', c_h).group(1))
    ov_d = int(re.search(r'const int kApoEpOverrideOffset = (\d+);', dart).group(1))
    used_c = int(re.search(r'APO_BLOCK_USED_BYTES (\d+)', c_h).group(1))
    used_d = int(re.search(r'const int kApoBlockUsedBytes = (\d+);', dart).group(1))
    check(ov_c == ov_d and used_c == used_d and used_d < 2 * 1024 * 1024,
          f'覆写表尾段常量双侧一致（{ov_c}/{used_c}）')
    str_caps = [int(x) for x in re.search(
        r'kApoStrSlotCaps\s*=\s*\[([^\]]*)\]', dart).group(1).split(',')]
    ep_bytes = 8 * 24
    check(used_d == strings_off + sum(str_caps) + ep_bytes,
          f'used = stringsOff + Σ(caps) + EP 尾段（{used_d}）')
    sha_c = re.search(r'sha256\[:16\]=(\w+)', c_h)
    sha_d = re.search(r'sha256\[:16\]=(\w+)', dart)
    check(sha_c and sha_d and sha_c.group(1) == sha_d.group(1),
          'C/Dart 两产物同源摘要一致')
    # RV18-TLS-03：独立复算引擎表摘要与声明比对（口径同生成器 sha16：
    # CRLF 归一后 sha256[:16]）。只比 C/Dart 两侧相等时，两产物一起
    # 回退旧版仍绿；独立摘要把「产物与当前引擎表同源」钉死。
    import hashlib
    with open(os.path.join(ROOT, 'engine/engine_param_table.h'), 'rb') as f:
        table_sha = hashlib.sha256(
            f.read().replace(b'\r\n', b'\n')).hexdigest()[:16]
    check(sha_c and sha_c.group(1) == table_sha,
          f'声明摘要与引擎表独立复算一致（{table_sha}）')
    check('liveprog.param64' in c_h and 'liveprogmc.param64' in c_h,
          '动态参数族扩到 param64')
    check("'eq.curve': 0" in dart and "'liveprog.code': 2" in dart,
          'Dart 字符串槽序 eq.curve/arbmag/liveprog.code/graph.order')
    check("'convolver.ir.path': 4" in dart and "'ddc.load': 5" in dart
          and '"convolver.ir.path"' in c_h and '"ddc.load"' in c_h,
          'v5 文件中转槽入块（convolver.ir.path@4 / ddc.load@5）')
    check_apply_priority_plan(c_h, dart)
    check_host_stable_slot_contract(read(
        'core/desktop/windows-drivers/03_system_apo/ApoEngineHost.cpp'),
        read('core/desktop/windows-drivers/03_system_apo/'
             'ApoNumericSlotRules.h'))

    # ② ApoShared.h 与生成布局的常量交叉断言
    m = re.search(r'struct ApoParamBlockHeader \{([^}]*)\}', shared)
    check(m is not None and 'writeSeq' in m.group(1) and 'bypass' in m.group(1)
          and 'strUsed[6]' in m.group(1), 'ApoShared 参数头含 seqlock/bypass/strUsed[6]')
    check('sizeof(ApoParamBlockHeader) == 64' in shared, '参数头 64B 静态断言在位')
    check('APO_BLOCK_HEADER_BYTES 64' in c_h, '生成布局头 64B 与手写头一致')
    check('APO_BLOCK_MASK_OFFSET 64' in c_h and
          'const int kApoBlockValuesOffset = 128;' in dart,
          '有效位图区在位（mask@64，values@128）')
    check('AURA_APO_PARAMS_NAME' in shared and 'AURA_APO_TELEMETRY_NAME' in shared,
          '两块共享对象名已登记')
    check('seatState' in shared and 'spectrum[32]' in shared,
          'telemetry 含座位状态与 spectrum[32]')

    print('smoke_apo_param_layout: ' + ('FAIL' if FAIL else 'PASS'))
    return 1 if FAIL else 0


if __name__ == '__main__':
    sys.exit(main())
