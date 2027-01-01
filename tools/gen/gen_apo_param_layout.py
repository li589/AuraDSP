#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""gen_apo_param_layout.py — System APO 共享参数块的索引布局生成器。

事实源：engine/engine_param_table.h（引擎权威参数表）。
APO 参数块（设计：docs/10-架构/SystemAPO引擎嵌入设计-2026-11-10.md
D4）以「序号槽」承载数值参数：块内第 i 个 u32 槽恒对应第 i 个参数
id，C 侧（AuraApo worker）与 Dart 侧（isolate publisher）必须共用
同一序号表——本脚本从引擎表机械生成两份产物，杜绝手写漂移：

  core/desktop/windows-drivers/03_system_apo/ApoParamIndex.h
    kApoNumParamIds[] / kApoNumParamTypes[]（0=float,1=int,2=bool）
  app/auradsp_app/lib/engine/apo_param_index.dart
    kApoNumParamIndex（id→序号）/ kApoNumParamTypes / 块布局常量

应用顺序元数据（不改变块布局）：bass.mode 的引擎 hook 会写入谐波配方，
因此 worker 必须先应用它，再按序号应用显式 harmonics/harmonicblend，
保证会话/预设保存的显式值最终获胜。优先槽成功变化时还须强制重放其
依赖槽，避免增量快照被 diff 抑制；依赖清单只允许 harmonics/harmonicblend。

收录规则（与设计 D4 对齐）：
  - 静态数值项：表内 PARAM_FLOAT / PARAM_INT / PARAM_BOOL 宏条目
    （custom_set 为空、值走 Params 原子字段的标准路径），按表序；
  - 动态展开项（引擎以 strncmp 分支处理、不在静态表）：stereo.band1..5、
    input.balance.1..8、liveprog.param1..64、liveprogmc.param1..64，
    均为 float，追加在静态项之后（顺序与 gen_param_contract 的
    DYNAMIC_IDS 口径一致并扩到 64）；
  - 自定义 setter 数值项（全面复审 S3 / APO-1，块版本 2 起）：
    PARAM_CUSTOM_SET_STANDARD_GET（类型取声明 ParamType）与
    PARAM_CUSTOM 白名单（值类型经 setter 代码核对），**追加**在
    上述全部序号之后——存量序号永不移位；豁免清单 EXEMPT 与
    分类完备性断言见 parse_numeric_params。
字符串槽（定长，id 与容量在本脚本内登记，属布局契约的一部分）：
  eq.curve 4K / arbmag.string 4K / liveprog.code 1M / graph.order 1K /
  convolver.ir.path 1K / ddc.load 1K（后两槽 v5 起追加在末尾）。
  liveprogmc.code 不入块（设计 §1 非目标）。convolver.ir.path 与
  ddc.load 本是 P4 计划书（2026-11-10）的中转专用通道，但生成器
  一直漏登记——APO 侧围栏与 Dart 侧中转换算俱在、唯独无槽可落，
  文件效果在 sysapo 下静默不生效（2026-11-24 审查 Dart-F1 定罪，
  v5 补登记修复）。

块布局（u32 对齐，两侧共用，改布局必须同步 ApoShared.h 并由
smoke_apo_param_layout 交叉断言）：
  header 64B（magic/version/writeSeq/bypass/numCount/strUsed[6]+预留）
  valid 区：64B 有效位图——bit i 对应数值槽 i，字符串槽 s 的位
    在数值槽总数之后；只有置位的槽会被 APO worker 应用（未置
    位 = 该参数从未被 App 写过，引擎保持其默认值，严禁以块内
    零值覆盖——首帧全量应用若不设此门会把未触碰参数清零）
  values 区：数值槽总数 * 4B（v1=325 槽，v2=339 槽，
    v4=340 槽：channels.count 入块，追加末尾不移位；
    v6=342 槽：convolver.enable / ddc.enable 追加末尾不移位；
    v7=344 槽：comp.threshold / comp.ratio 追加末尾不移位；
    v8..v22 逐版追加末尾不移位，当前 418 槽（deesser.threshold@417）——逐版明细见下方
    「v8（R-G04-1）… v21（RV18-TLS-06）」注释块，勿只读本段旧摘要）
  strings 区：各槽按上表顺序紧密排列
  映射大小：2MiB（v23 起 liveprog.code 槽扩到 1MiB，向上预留）。

用法：python3 tools/gen/gen_apo_param_layout.py [--check]
  --check 只比对不写文件，不一致退出码 1（供 smoke 门调用）。
"""
import hashlib
import json
import os
import re
import argparse
import sys

# TLS-01: pin UTF-8 so Chinese status output cannot crash on
# cp1252/GBK consoles.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))  # tools/gen/<x>.py -> <repo>
PARAM_TABLE = os.path.join(ROOT, 'engine', 'engine_param_table.h')
OUT_C = os.path.join(ROOT, 'core', 'desktop', 'windows-drivers',
                     '03_system_apo', 'ApoParamIndex.h')
OUT_DART = os.path.join(ROOT, 'app', 'auradsp_app', 'lib', 'engine',
                        'apo_param_index.dart')
MANIFEST = os.path.join(ROOT, 'tools', 'gen', 'apo_numeric_slots.json')

TYPE_CODE = {'FLOAT': 0, 'INT': 1, 'BOOL': 2}
# 清单 type → 生成物类型码（与 C 侧 0=float 1=int32 2=bool 对齐）。
MANIFEST_TYPES = {'float': 0, 'int32': 1, 'bool': 2}

# 显式声明为「引擎专属、不入 APO 数值块」的参数。清单 active 之外的
# 引擎数值 id 必须登记在此（分类完备性断言），新增引擎专属参数不影响块。
ENGINE_ONLY_IDS = set()

DYNAMIC_FLOAT_IDS = (
    [f'stereo.band{i}' for i in range(1, 6)]
    + [f'input.balance.{i}' for i in range(1, 9)]
    + [f'liveprog.param{i}' for i in range(1, 65)]
    + [f'liveprogmc.param{i}' for i in range(1, 65)]
)

# (id, cap bytes) —— 顺序即块内排列顺序，属布局契约。
# 新槽只许追加在末尾（存量槽偏移永不移位）。
STRING_SLOTS = (
    ('eq.curve', 4096),
    ('arbmag.string', 4096),
    ('liveprog.code', 1048576),
    ('graph.order', 1024),
    # v5（2026-11-24 审查 Dart-F1）：APO 文件类中转通道（P4 计划书
    # 原定新增、漏登记至今）——路径串 1K 足够（中转副本路径短）。
    ('convolver.ir.path', 1024),
    ('ddc.load', 1024),
)

HEADER_BYTES = 64
MASK_BYTES = 64
MAPPING_BYTES = 2 * 1024 * 1024
# v3 尾段：分端点声道覆写表（TLS-53：提为常量，layout 断言与
# gen_c/gen_dart 共用，不再散落 8*24 魔数）
EP_OVERRIDE_COUNT = 8
EP_OVERRIDE_ENTRY_BYTES = 24
EP_OVERRIDE_BYTES = EP_OVERRIDE_COUNT * EP_OVERRIDE_ENTRY_BYTES


def sha16(path):
    # 摘要必须与检出行尾无关（第六轮 CI 实证）：Windows 检出
    # （autocrlf）把 LF 变 CRLF 时原始字节摘要随之而变，生成
    # 物在 Win 生成、CI（LF）核验必漂移。先归一化 CRLF→LF
    # 再摘要，任何检出口径下摘要恒定。
    data = open(path, 'rb').read().replace(b'\r\n', b'\n')
    return hashlib.sha256(data).hexdigest()[:16]


# 全面复审 S3（APO-1）：此前生成器只收 PARAM_FLOAT/INT/BOOL，
# 自定义 setter 家族（PARAM_CUSTOM_SET_STANDARD_GET 等）的数值参数
# 全部不在块内——APO 模式下改这些参数只动影子引擎（如 comp.mode、
# channels.mode、reverb.preset、bassmono.*、convolver.mix 等 14 项）。
# 收录规则：标准宏 ∪ CSSG（类型取声明 ParamType）∪ PARAM_CUSTOM
# 白名单（值类型经引擎 setter 代码核对）；新收录 id 一律**追加**在
# 既有布局之后（存量序号 0..324 永不移位），块版本升至 2——消费端
# 版本全等校验使旧 DLL 对新块整体拒绝（安全降级，绝不误用错位）。
# v3（第四十一轮）：布局主体不变，尾部（v2 USED_BYTES 起）追加
# 分端点声道覆写表（8 条 × 24B：idHash u64 + mode i32 + fill i32
# + flags u32），USED_BYTES 相应扩大；worker 接受 v2/v3（v2 无表）。
# v5（2026-11-24 审查 Dart-F1）：字符串槽 4→6——convolver.ir.path /
# ddc.load 追加在字符串区末尾（存量槽偏移不变），分端点覆写表随之
# 后移（偏移由本生成器统一计算）；头部 strUsed[4]→[6]（reserved
# 相应 7→5，头仍 64B）。数值槽不变（340）。消费端版本全等校验使
# 旧 DLL 对 v5 块整体拒绝（安全降级）。
# v6（Task 18 / H10）：convolver.enable 与 ddc.enable 追加为数值槽
# 340/341。sysapo 的 ModeCaps.fileEffects 已开放，但旧豁免使开关永远无法
# 到达真实 APO；字符串先应用、enable 后应用才能保证冷启动与恢复可听。
# v7（动态压缩器 Task 1）：comp.threshold 与 comp.ratio 追加为数值槽
# 342/343；参数虽声明在 comp 分组，APO 仍须追加末尾以保持全部旧序号。
# v8（R-G04-1）：exciter.even 追加为数值槽 344；消费端版本全等
# 校验使旧 DLL 对 v8 块整体拒绝（安全降级）。
# v9（P1a）：comp.knee 追加为数值槽 345；旧 0..344 序号不动。
# v10（P1b）：comp.mix 追加为数值槽 346；旧 0..345 序号不动。
# v11（P1c）：comp.attack/release 追加为 347/348；旧 0..346 序号不动。
# v12（P1d）：comp.sc_hpf 追加为 349；旧 0..348 序号不动。
# v13（P2）：comp.mb_enable + 7×7 band 参数追加为 350..399；旧序号不动。
# v14（2026-12-17 空间升级 BUG-S01）：spatial.output 追加为 400；旧序号不动。
# v15（Phase 1）：spatial.headpitch/headroll/distance 追加为 401/402/403。
# v16（Phase 1c）：spatial.late_send 追加为 404。
# v17（Phase 2）：spatial.hrtf 追加为 405。
# v18（高度层 core）：channels.layout 追加为 406。
# v19（声像运动）：spatial.motion/motion_speed 追加为 407/408。
# v20（2026-12-18）：deesser.channels 追加为尾部槽（存量 0..408 不移位）。
# v21（2026-12-18，RV18-TLS-06 补登记）：comp.band1..7.knee 追加为
# 410..416（deesser.channels@409 之后，存量 0..409 不移位，总槽 417）。
# v22（2026-12-21，稳定槽位清单 B1/B2）：槽号改由 apo_numeric_slots.json
# 显式分配（append-only + retired 占位）；数值区按 APO_VALUES_CAPACITY 预留，
# 字符串 valid 位基址固定为 capacity（不再随 numCount 移动）。本版是一次
# 布局协议变更（偏移/位基址变化），存量槽号本身不变（0..416 保持原序）。
# 2026-12-22（L-8）：deesser.threshold 追加为 slot 417；容量预留布局不变，
# 版本保持 22——旧消费端按 capacity 表跳过未知槽，不误用错位数据。
PARAMS_VERSION = 23

CSSG_TYPE = {'kFloat': 0, 'kInt32': 1, 'kBool': 2}

# PARAM_CUSTOM 全自定义行中值类型已核对、可入数值块的白名单。
CUSTOM_NUMERIC = {
    'bass.intensity': 0,     # set_bass_intensity: float
    'gate.maxIrSeconds': 0,  # set_gate_float_param: float
    'gate.maxFileMb': 0,     # set_gate_float_param: float
    'viz.fftSize': 1,        # set_viz_fft_size: int32
    # set_channels_count: int32（第四十七轮 S3 自 EXEMPT 移入：
    # 旧豁免理由「几何由音频流格式唯一决定」已被第四十六轮
    # 生效宽口径推翻——APO 必须消费 channels.count 才能让
    # 声道数量设置在 APO 模式生效；r46 宿主决议分支此前因
    # 本豁免成死代码，宾机实证输出恒为流宽。）
    'channels.count': 1,
    # set/get_channels_mode: int32；几何 pending/active 改造后改用
    # PARAM_CUSTOM，仍须保留原有 APO 数值槽与块布局。
    'channels.mode': 1,
}

# Task 18 v6 新增开关必须在既有 340 槽之后追加，不能按参数表中的
# 声明位置插入而移动 convolver.mix 等既有槽。此处登记顺序即槽序。
FILE_EFFECT_ENABLE_IDS = ('convolver.enable', 'ddc.enable')

# Task 1 v7：真实压缩阈值/比率只许追加在既有 342 槽之后。
COMPRESSOR_LAW_IDS = ('comp.threshold', 'comp.ratio')

# P1a：软拐点只许追加在 v8 的 exciter.even(344) 之后，避免移动 344。
COMPRESSOR_KNEE_IDS = ('comp.knee',)

# P1b：干湿比只许追加在 knee(345) 之后。
COMPRESSOR_MIX_IDS = ('comp.mix',)

# P1c：Attack/Release 只许追加在 mix(346) 之后。
COMPRESSOR_AR_IDS = ('comp.attack', 'comp.release')

# P1d：检波侧链 HPF 只许追加在 release(348) 之后。
COMPRESSOR_SC_IDS = ('comp.sc_hpf',)

# P2：真多段参数只许追加在 sc_hpf(349) 之后。
COMPRESSOR_MB_IDS = ('comp.mb_enable',) + tuple(
    f'comp.band{b}.{key}'
    for b in range(1, 8)
    for key in ('threshold', 'ratio', 'attack', 'release',
                'enable', 'solo', 'mute')
)
COMPRESSOR_BAND_KNEE_IDS = tuple(f'comp.band{b}.knee' for b in range(1, 8))

# R-G04-1 v8：exciter.even 虽声明在 exciter 分组，也只许追加在
# 既有 344 槽之后（345 槽起），存量序号永不移位。
EXCITER_EVEN_IDS = ('exciter.even',)

# 追加在全部既有数值段（含 FILE_EFFECT/COMPRESSOR 系列）之后的尾部名单。
# 新参数必须登记在此，物理声明位置不影响槽序；保证存量 0..399 序号与
# 块偏移永不移位（APO worker / Dart 发布端共用同一序号表）。
TRAILING_NUMERIC_IDS = ('spatial.output', 'spatial.headpitch',
                        'spatial.headroll', 'spatial.distance',
                        'spatial.late_send', 'spatial.hrtf',
                        'channels.layout', 'spatial.motion',
                        'spatial.motion_speed', 'deesser.channels')

# 应用优先级与数值槽序分离：mode hook 先写配方，显式谐波槽随后覆盖。
# 这是顺序契约，不是新槽；现有索引与块版本保持不变。
APPLY_PRIORITY_IDS = ('bass.mode',)

# 优先槽成功应用后必须强制重放的依赖槽。顺序即生成产物中的平坦顺序；
# 每个优先槽的依赖数量另行生成，worker 不得猜测映射。
APPLY_DEPENDENT_IDS = {
    'bass.mode': ('bass.harmonics', 'bass.harmonicblend'),
}

# 明确豁免（不入块）及理由——分类完备性断言要求表中每个 id 必须
# 恰好落入「入块 / 豁免 / 只读 / 字符串槽」之一，新增参数不分类即
# 生成失败，杜绝下一批静默缺席。
EXEMPT = {
    'reverb.engine': '只读派生（getter 由 reverb.preset 计算，setter 占位）',
    'mode.latency': 'ADR-006 墓碑：setter 恒返回 E_PARAM',
    'liveprogmc.code': '字符串通道；多声道脚本由 ModeCaps.mcScript 门控，不入块',
    'convolver.ir.path': '文件路径字符串通道，不入数值块',
    'ddc.load': '文件路径字符串通道（载入命令型），不入数值块',
    'convolver.clear': '命令型 set-only，无值语义',
    'liveprog.unload': '命令型 set-only，无值语义',
    'liveprogmc.unload': '命令型 set-only，无值语义',
    'comp.bandpack': 'ASIO 紧凑段通道（set-only），APO 仍走 49 个标准槽',
}


def _require(cond, msg):
    """关键清单/分类校验的显式 raise（RV22-TLS-14）。

    assert 在 python -O 下被剥离，清单改坏会静默产出错误布局；
    关键校验一律走这里。非关键的逐族声明断言仍用 assert。"""
    if not cond:
        raise ValueError(msg)


def load_manifest():
    """读取稳定槽位清单；返回 (capacity, allocated, by_slot)。

    清单是槽号唯一真相：显式 slot 0..allocated-1，state=active|retired。
    free 槽由「allocated 之后、capacity 之前」的空位表示。"""
    data = json.load(open(MANIFEST, encoding='utf-8'))
    capacity = data['capacity']
    _require(type(capacity) is int and capacity > 0,
             'manifest capacity 非法（bool 不算 int）: %r' % (capacity,))
    by_slot = {}
    for entry in data['slots']:
        slot = entry['slot']
        _require(type(slot) is int and 0 <= slot < capacity,
                 f'manifest slot 越界（bool 不算 int）: {slot!r}')
        _require(slot not in by_slot, f'manifest slot 重复: {slot}')
        state = entry['state']
        _require(state in ('active', 'retired'), f'manifest state 非法: {state}')
        if state == 'active':
            pid = entry.get('id')
            _require(isinstance(pid, str) and pid, f'manifest active id 非法: {slot}')
            _require(entry.get('type') in MANIFEST_TYPES,
                     f'manifest type 非法: {entry.get("type")}')
        else:
            # retired 可保留历史 id（供生成器把引擎表 id 归类为已退役）；
            # 生成物与 App map 都不会暴露它。
            _require(entry.get('id') is None or isinstance(entry.get('id'), str),
                     f'manifest retired id 非法: {slot}')
            _require(entry.get('type') in MANIFEST_TYPES,
                     f'manifest retired type 非法: {entry.get("type")}')
        by_slot[slot] = entry
    _ids = [e['id'] for e in by_slot.values() if e.get('id')]
    _require(len(_ids) == len(set(_ids)),
             'manifest id 重复（active/retired 之间亦不得重）')
    allocated = max(by_slot) + 1 if by_slot else 0
    missing = [i for i in range(allocated) if i not in by_slot]
    _require(not missing, f'manifest 槽不连续，缺: {missing}')
    _require(allocated <= capacity, 'manifest allocated > capacity')
    _require(capacity + len(STRING_SLOTS) <= MASK_BYTES * 8,
             f'mask overflow: capacity {capacity} + {len(STRING_SLOTS)} '
             f'string slots > {MASK_BYTES * 8} bits')
    return capacity, allocated, by_slot


def parse_numeric_params():
    src = open(PARAM_TABLE, encoding='utf-8').read()
    i = src.find('kEngineParamTable[]')
    _require(i > 0, 'kEngineParamTable not found')
    body = src[i:]
    capacity, allocated, by_slot = load_manifest()
    retired_ids = {e['id'] for e in by_slot.values()
                   if e['state'] == 'retired' and e.get('id')}
    numeric = [(m.group(2), TYPE_CODE[m.group(1)])
               for m in re.finditer(r'PARAM_(FLOAT|INT|BOOL)\(\s*"([^"]+)"', body)]
    numeric_ids = [x[0] for x in numeric]
    _require(len(numeric_ids) == len(set(numeric_ids)),
             'duplicate numeric param id')
    declared = dict(numeric)
    missing = set(COMPRESSOR_LAW_IDS) - declared.keys()
    assert not missing, \
        f'COMPRESSOR_LAW_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in COMPRESSOR_LAW_IDS:
        assert declared[pid] == TYPE_CODE['FLOAT'], \
            f'COMPRESSOR_LAW_IDS 必须为 PARAM_FLOAT: {pid}'
    missing = set(EXCITER_EVEN_IDS) - declared.keys()
    assert not missing, \
        f'EXCITER_EVEN_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in EXCITER_EVEN_IDS:
        assert declared[pid] == TYPE_CODE['FLOAT'], \
            f'EXCITER_EVEN_IDS 必须为 PARAM_FLOAT: {pid}'
    missing = set(COMPRESSOR_KNEE_IDS) - declared.keys()
    assert not missing, \
        f'COMPRESSOR_KNEE_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in COMPRESSOR_KNEE_IDS:
        assert declared[pid] == TYPE_CODE['FLOAT'], \
            f'COMPRESSOR_KNEE_IDS 必须为 PARAM_FLOAT: {pid}'
    missing = set(COMPRESSOR_MIX_IDS) - declared.keys()
    assert not missing, \
        f'COMPRESSOR_MIX_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in COMPRESSOR_MIX_IDS:
        assert declared[pid] == TYPE_CODE['FLOAT'], \
            f'COMPRESSOR_MIX_IDS 必须为 PARAM_FLOAT: {pid}'
    missing = set(COMPRESSOR_AR_IDS) - declared.keys()
    assert not missing, \
        f'COMPRESSOR_AR_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in COMPRESSOR_AR_IDS:
        assert declared[pid] == TYPE_CODE['FLOAT'], \
            f'COMPRESSOR_AR_IDS 必须为 PARAM_FLOAT: {pid}'
    missing = set(COMPRESSOR_SC_IDS) - declared.keys()
    assert not missing, \
        f'COMPRESSOR_SC_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in COMPRESSOR_SC_IDS:
        assert declared[pid] == TYPE_CODE['FLOAT'], \
            f'COMPRESSOR_SC_IDS 必须为 PARAM_FLOAT: {pid}'
    missing = set(COMPRESSOR_MB_IDS) - declared.keys()
    assert not missing, \
        f'COMPRESSOR_MB_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in COMPRESSOR_MB_IDS:
        expected = TYPE_CODE['BOOL'] if pid == 'comp.mb_enable' or pid.endswith(
            ('.enable', '.solo', '.mute')) else TYPE_CODE['FLOAT']
        assert declared[pid] == expected, \
            f'COMPRESSOR_MB_IDS 类型错误: {pid}'
    missing = set(COMPRESSOR_BAND_KNEE_IDS) - declared.keys()
    assert not missing, \
        f'COMPRESSOR_BAND_KNEE_IDS 未在引擎参数表声明: {sorted(missing)}'
    for pid in COMPRESSOR_BAND_KNEE_IDS:
        assert declared[pid] == TYPE_CODE['FLOAT'], \
            f'COMPRESSOR_BAND_KNEE_IDS 必须为 PARAM_FLOAT: {pid}'
    # CI-1（2026-11-30 增量审查）：FILE_EFFECT_ENABLE_IDS 此前只被
    # 扫描跳过 + 硬编码 BOOL 追加，从不断言声明存在/类型——删、
    # 改名或改类型后生成物照常产出幽灵槽。与 COMPRESSOR_LAW_IDS
    # 同口径钉死：必须以 PARAM_CUSTOM_SET_STANDARD_GET + kBool
    # 声明在参数表中。
    cssg_declared = {
        m.group(1): m.group(2)
        for m in re.finditer(
            r'PARAM_CUSTOM_SET_STANDARD_GET\(\s*"([^"]+)",\s*\w+,\s*'
            r'ParamType::(kFloat|kInt32|kBool)', body)
    }
    for pid in FILE_EFFECT_ENABLE_IDS:
        assert pid in cssg_declared, \
            f'FILE_EFFECT_ENABLE_IDS 未在引擎参数表声明: {pid}'
        assert cssg_declared[pid] == 'kBool', \
            f'FILE_EFFECT_ENABLE_IDS 必须为 ParamType::kBool: {pid}'
    out = [(pid, typ) for pid, typ in numeric
    if pid not in COMPRESSOR_LAW_IDS and pid not in EXCITER_EVEN_IDS
    and pid not in COMPRESSOR_KNEE_IDS and pid not in COMPRESSOR_MIX_IDS
    and pid not in COMPRESSOR_AR_IDS and pid not in COMPRESSOR_SC_IDS
    and pid not in COMPRESSOR_MB_IDS
    and pid not in COMPRESSOR_BAND_KNEE_IDS]
    ids = [x[0] for x in out]
    for dyn in DYNAMIC_FLOAT_IDS:
        assert dyn not in ids, f'dynamic id collides with static: {dyn}'
        out.append((dyn, 0))
    # —— S3 追加段（存量序号之后，按表中出现顺序）——
    have = set(ids) | set(DYNAMIC_FLOAT_IDS)
    extra = []
    for m in re.finditer(
            'PARAM_CUSTOM_SET_STANDARD_GET\\(\\s*"([^"]+)",\\s*\\w+,\\s*'
            'ParamType::(kFloat|kInt32|kBool)|PARAM_CUSTOM\\(\\s*"([^"]+)"',
            body):
        pid = m.group(1) or m.group(3)
        if pid in FILE_EFFECT_ENABLE_IDS:
            continue
        if pid in EXEMPT or pid in have:
            continue
        if pid in TRAILING_NUMERIC_IDS:
            have.add(pid)
            continue
        if m.group(2):
            extra.append((pid, CSSG_TYPE[m.group(2)]))
        elif pid in CUSTOM_NUMERIC:
            extra.append((pid, CUSTOM_NUMERIC[pid]))
        have.add(pid)
    out.extend(extra)
    out.extend((pid, TYPE_CODE['BOOL']) for pid in FILE_EFFECT_ENABLE_IDS)
    out.extend((pid, TYPE_CODE['FLOAT']) for pid in COMPRESSOR_LAW_IDS)
    out.extend((pid, TYPE_CODE['FLOAT']) for pid in EXCITER_EVEN_IDS)
    out.extend((pid, TYPE_CODE['FLOAT']) for pid in COMPRESSOR_KNEE_IDS)
    out.extend((pid, TYPE_CODE['FLOAT']) for pid in COMPRESSOR_MIX_IDS)
    out.extend((pid, TYPE_CODE['FLOAT']) for pid in COMPRESSOR_AR_IDS)
    out.extend((pid, TYPE_CODE['FLOAT']) for pid in COMPRESSOR_SC_IDS)
    for pid in COMPRESSOR_MB_IDS:
        typ = TYPE_CODE['BOOL'] if pid == 'comp.mb_enable' or pid.endswith(
            ('.enable', '.solo', '.mute')) else TYPE_CODE['FLOAT']
        out.append((pid, typ))
    for pid in TRAILING_NUMERIC_IDS:
        assert pid in cssg_declared, \
            f'TRAILING_NUMERIC_IDS 未在引擎参数表以 CSSG 声明: {pid}'
        out.append((pid, CSSG_TYPE[cssg_declared[pid]]))
    # P-103：每段 knee 追加在既有布局之后，旧槽位全部保持不变。
    out.extend((pid, TYPE_CODE['FLOAT']) for pid in COMPRESSOR_BAND_KNEE_IDS)
    # —— 分类完备性断言 ——
    all_ids = {m.group(1) for m in
               re.finditer(r'PARAM_\w+\(\s*"([^"]+)"', body)}
    get_only = {m.group(1) for m in re.finditer(
        r'PARAM_CUSTOM_GET_ONLY\(\s*"([^"]+)"', body)}
    str_ids = {sid for sid, _ in STRING_SLOTS}
    covered = ({pid for pid, _ in out} | set(EXEMPT) | set(ENGINE_ONLY_IDS)
               | retired_ids | get_only | str_ids)
    unclassified = all_ids - covered
    _require(not unclassified,
             f'未分类参数 id（须入块或登记 EXEMPT）: {sorted(unclassified)}')
    stale = set(EXEMPT) - all_ids
    _require(not stale, f'EXEMPT 登记了表中不存在的 id: {sorted(stale)}')
    # ENGINE_ONLY stale 检查（RV22-TLS-14，与 EXEMPT 同口径）：登记了
    # 表中不存在的 id 说明参数已删/改名，登记必须跟着清，不得陈旧放行。
    stale_engine_only = set(ENGINE_ONLY_IDS) - all_ids
    _require(not stale_engine_only,
             f'ENGINE_ONLY_IDS 登记了表中不存在的 id: '
             f'{sorted(stale_engine_only)}')

    # —— 稳定槽位清单：槽序唯一真相（参数表声明顺序不再决定槽号）——
    legacy = dict(out)  # 引擎数值 id → 类型码（含动态展开项）
    legacy_numeric = set(legacy) - set(ENGINE_ONLY_IDS) - retired_ids
    manifest_slots = {}
    active_ids = set()
    for slot in range(allocated):
        entry = by_slot[slot]
        if entry['state'] != 'active':
            continue
        pid = entry['id']
        _require(pid not in active_ids, f'manifest active id 重复: {pid}')
        active_ids.add(pid)
        typ = MANIFEST_TYPES[entry['type']]
        _require(pid in legacy, f'manifest active id 不在引擎数值表: {pid}')
        _require(legacy[pid] == typ,
                 f'manifest type 与引擎表不一致: {pid} ({legacy[pid]} vs {typ})')
        manifest_slots[slot] = (pid, typ)
    _require(active_ids == legacy_numeric,
             'manifest active 与引擎数值参数集不一致:\n'
             f'  manifest 多出: {sorted(active_ids - legacy_numeric)}\n'
             f'  引擎多出: {sorted(legacy_numeric - active_ids)}')
    params = [(None, 0, 'free') for _ in range(capacity)]
    for slot, (pid, typ) in manifest_slots.items():
        params[slot] = (pid, typ, 'active')
    for slot in range(allocated):
        if by_slot[slot]['state'] == 'retired':
            params[slot] = (None, 0, 'retired')
    return params, capacity, allocated


def apply_priority_indices(params):
    """Resolve priority ids against the stable numeric layout, failing closed."""
    assert len(APPLY_PRIORITY_IDS) == len(set(APPLY_PRIORITY_IDS)), \
        'APPLY_PRIORITY_IDS 必须唯一'
    index_by_id = {pid: i for i, (pid, _typ, state) in enumerate(params)
                   if state == 'active'}
    assert len(index_by_id) == sum(
        1 for _pid, _typ, state in params if state == 'active'), \
        'duplicate numeric param id'
    missing = set(APPLY_PRIORITY_IDS) - index_by_id.keys()
    assert not missing, \
        f'APPLY_PRIORITY_IDS 未在 APO 数值槽声明: {sorted(missing)}'
    return [index_by_id[pid] for pid in APPLY_PRIORITY_IDS]


def apply_dependent_indices(params):
    """Resolve per-priority dependent slots without changing numeric order."""
    assert set(APPLY_DEPENDENT_IDS) == set(APPLY_PRIORITY_IDS), \
        'APPLY_DEPENDENT_IDS 必须与每个优先槽一一对应'
    index_by_id = {pid: i for i, (pid, _typ, state) in enumerate(params)
                   if state == 'active'}
    counts = []
    indices = []
    for pid in APPLY_PRIORITY_IDS:
        dependents = APPLY_DEPENDENT_IDS[pid]
        assert len(dependents) == len(set(dependents)), \
            f'APPLY_DEPENDENT_IDS 依赖槽必须唯一: {pid}'
        assert not set(dependents) & set(APPLY_PRIORITY_IDS), \
            f'APPLY_DEPENDENT_IDS 不得引用优先槽: {pid}'
        missing = set(dependents) - index_by_id.keys()
        assert not missing, \
            f'APPLY_DEPENDENT_IDS 未在 APO 数值槽声明: {sorted(missing)}'
        counts.append(len(dependents))
        indices.extend(index_by_id[did] for did in dependents)
    assert len(indices) == len(set(indices)), \
        'APPLY_DEPENDENT_IDS 不得跨优先槽重复登记依赖槽'
    return counts, indices


def layout(capacity):
    values_off = HEADER_BYTES + MASK_BYTES
    # 容量预留：数值区按 capacity 固定，字符串区偏移不再随参数增删移动。
    strings_off = values_off + 4 * capacity
    slot_offs = []
    p = strings_off
    for _sid, cap in STRING_SLOTS:
        slot_offs.append(p)
        p += cap
    total = p
    # TLS-53：mask 位宽与 v3 尾段纳入断言——参数追加到临界点时
    # 先越界的是 mask（位写入 values 区）或 USED 超映射，
    # 生成器不得产出「合法」的越界布局。
    mask_bits = MASK_BYTES * 8
    _require(capacity + len(STRING_SLOTS) <= mask_bits,
             f'mask overflow: {capacity} capacity + {len(STRING_SLOTS)} '
             f'string slots > {mask_bits} bits')
    _require(total + EP_OVERRIDE_BYTES <= MAPPING_BYTES,
             f'block {total}+tail {EP_OVERRIDE_BYTES} exceeds '
             f'mapping {MAPPING_BYTES}')
    return values_off, strings_off, slot_offs, total


def gen_c(params, capacity, allocated, values_off, strings_off, slot_offs,
          total, digest, priority_indices, dependent_counts,
          dependent_indices):
    total3 = total + EP_OVERRIDE_BYTES  # v3 覆写表尾段
    id_exprs = []
    type_codes = []
    for i, (pid, typ, state) in enumerate(params):
        if state == 'active':
            id_exprs.append(f'"{pid}"')
        elif state == 'retired':
            id_exprs.append(f'"__retired_{i}"')
        else:
            id_exprs.append('nullptr')
        type_codes.append(str(typ))
    ids = ',\n    '.join(id_exprs)
    types = ', '.join(type_codes)
    priority = ', '.join(str(i) for i in priority_indices)
    dependent_counts_s = ', '.join(str(i) for i in dependent_counts)
    dependents = ', '.join(str(i) for i in dependent_indices)
    str_ids = ',\n    '.join(f'"{sid}"' for sid, _ in STRING_SLOTS)
    str_caps = ', '.join(str(c) for _, c in STRING_SLOTS)
    str_offs = ', '.join(str(o) for o in slot_offs)
    return f"""// GENERATED by tools/gen/gen_apo_param_layout.py — do not edit by hand.
// Source: engine/engine_param_table.h sha256[:16]={digest}
// Regenerate: python3 tools/gen/gen_apo_param_layout.py
#pragma once

// APO 参数块序号表（设计 D4 / 稳定槽位清单）：块内第 i 个 u32 数值槽恒对应
// kApoNumParamIds[i]；类型 0=float 1=int32 2=bool（值均占 4B）。
// APO_NUM_PARAM_COUNT = 已分配槽数（块头 numCount）；APO_VALUES_CAPACITY =
// 数值区容量（数组长度与字符串 valid 位基址，新增参数不移动字符串区）。
// 槽位来源：tools/gen/apo_numeric_slots.json；retired 槽生成 "__retired_<i>"，
// 空闲槽为 nullptr，host 一律跳过。
#define APO_NUM_PARAM_COUNT {allocated}
#define APO_VALUES_CAPACITY {capacity}
#define APO_STR_MASK_BASE APO_VALUES_CAPACITY
static const char* const kApoNumParamIds[APO_VALUES_CAPACITY] = {{
    {ids}
}};
static const unsigned char kApoNumParamTypes[APO_VALUES_CAPACITY] = {{
    {types}
}};

// 应用优先槽（不改动上面的数值槽序）：先应用 bass.mode 的引擎配方 hook，
// 再按数值顺序应用显式 harmonics/harmonicblend，确保保存的显式值获胜。
#define APO_PRIORITY_PARAM_COUNT {len(priority_indices)}
static const unsigned int kApoPriorityParamIndices[APO_PRIORITY_PARAM_COUNT] = {{ {priority} }};

// 每个优先槽的依赖数量及平坦依赖槽表：优先槽成功应用后，worker 强制
// 重放有效依赖槽并在普通循环中跳过它们，避免首帧重复应用。
#define APO_DEPENDENT_PARAM_COUNT {len(dependent_indices)}
static const unsigned int kApoPriorityDependentCounts[APO_PRIORITY_PARAM_COUNT] = {{ {dependent_counts_s} }};
static const unsigned int kApoDependentParamIndices[APO_DEPENDENT_PARAM_COUNT] = {{ {dependents} }};

// 字符串定长槽（顺序即块内排列）。
#define APO_STR_SLOT_COUNT {len(STRING_SLOTS)}
static const char* const kApoStrSlotIds[APO_STR_SLOT_COUNT] = {{
    {str_ids}
}};
static const unsigned int kApoStrSlotCaps[APO_STR_SLOT_COUNT] = {{ {str_caps} }};
static const unsigned int kApoStrSlotOffsets[APO_STR_SLOT_COUNT] = {{ {str_offs} }};

// 参数块版本（须与 ApoShared.h 的 APO_PARAMS_VERSION 全等；
// 消费端以版本全等为门，版本不符即整块拒绝——布局演进的安全阀）。
#define APO_PARAM_BLOCK_VERSION {PARAMS_VERSION}

// 块布局常量（与 ApoShared.h / Dart apo_param_index.dart 三方一致，
// smoke_apo_param_layout 交叉断言）。
#define APO_BLOCK_HEADER_BYTES {HEADER_BYTES}
#define APO_BLOCK_MASK_OFFSET {HEADER_BYTES}
#define APO_BLOCK_VALUES_OFFSET {values_off}
#define APO_BLOCK_STRINGS_OFFSET {strings_off}
#define APO_BLOCK_USED_BYTES {total3}
#define APO_BLOCK_MAPPING_BYTES {MAPPING_BYTES}

// v3 尾段：分端点声道覆写表（条目布局见 ApoShared.h
// ApoEndpointOverride；flags bit0=mode 有效 bit1=fill 有效）。
#define APO_EP_OVERRIDE_OFFSET {total}
#define APO_EP_OVERRIDE_COUNT {EP_OVERRIDE_COUNT}
#define APO_EP_OVERRIDE_ENTRY_BYTES {EP_OVERRIDE_ENTRY_BYTES}
"""


def gen_dart(params, capacity, allocated, values_off, strings_off, slot_offs,
             total, digest, priority_indices, dependent_counts,
             dependent_indices):
    total3 = total + EP_OVERRIDE_BYTES  # v3 覆写表尾段
    entries = ',\n  '.join(
        f"'{pid}': {i}" for i, (pid, _typ, state) in enumerate(params)
        if state == 'active')
    types = ', '.join(str(typ) for _pid, typ, _state in params)
    priority = ', '.join(str(i) for i in priority_indices)
    dependent_counts_s = ', '.join(str(i) for i in dependent_counts)
    dependents = ', '.join(str(i) for i in dependent_indices)
    str_entries = ',\n  '.join(
        f"'{sid}': {i}" for i, (sid, _) in enumerate(STRING_SLOTS))
    str_caps = ', '.join(str(c) for _, c in STRING_SLOTS)
    str_offs = ', '.join(str(o) for o in slot_offs)
    return f"""// GENERATED by tools/gen/gen_apo_param_layout.py — do not edit by hand.
// Source: engine/engine_param_table.h sha256[:16]={digest}
// Regenerate: python3 tools/gen/gen_apo_param_layout.py

/// APO 参数块序号表（设计 D4 / 稳定槽位清单）：块内第 i 个 u32 数值槽恒对应
/// kApoNumParamIds 第 i 项（C 侧同名表）；本表只含 active id。
const int kApoNumParamCount = {allocated};
const int kApoValuesCapacity = {capacity};
const int kApoStrMaskBase = {capacity};
const Map<String, int> kApoNumParamIndex = {{
  {entries}
}};

/// 类型码 0=float 1=int32 2=bool（与 C 侧 kApoNumParamTypes 同序，
/// 长度 = kApoValuesCapacity；free/retired 槽为 0）。
const List<int> kApoNumParamTypes = [{types}];

/// 应用优先槽（不改动数值槽序）：bass.mode 先写引擎配方，显式谐波值后覆盖。
const int kApoPriorityParamCount = {len(priority_indices)};
const List<int> kApoPriorityParamIndices = [{priority}];

/// 每个优先槽的依赖数量及平坦依赖槽表；worker 仅在优先槽成功应用后
/// 强制重放有效依赖槽，并在普通循环中跳过已重放槽。
const List<int> kApoPriorityDependentCounts = [{dependent_counts_s}];
const int kApoDependentParamCount = {len(dependent_indices)};
const List<int> kApoDependentParamIndices = [{dependents}];

/// 字符串定长槽：id→槽序号（顺序即块内排列）。
const Map<String, int> kApoStrSlotIndex = {{
  {str_entries}
}};
const List<int> kApoStrSlotCaps = [{str_caps}];
const List<int> kApoStrSlotOffsets = [{str_offs}];

/// 参数块版本（须与 ApoShared.h 的 APO_PARAMS_VERSION 全等）。
const int kApoParamBlockVersion = {PARAMS_VERSION};

/// 块布局常量（与 ApoShared.h / ApoParamIndex.h 三方一致，
/// smoke_apo_param_layout 交叉断言）。
const int kApoBlockHeaderBytes = {HEADER_BYTES};
const int kApoBlockMaskOffset = {HEADER_BYTES};
const int kApoBlockValuesOffset = {values_off};
const int kApoBlockStringsOffset = {strings_off};
const int kApoBlockUsedBytes = {total3};
const int kApoBlockMappingBytes = {MAPPING_BYTES};

/// v3 尾段：分端点声道覆写表（见 ApoShared.h ApoEndpointOverride）。
const int kApoEpOverrideOffset = {total};
const int kApoEpOverrideCount = 8;
const int kApoEpOverrideEntryBytes = 24;
"""


def main():
    _ap = argparse.ArgumentParser(description='APO 参数布局生成器')
    _ap.add_argument('--check', action='store_true', help='只比对不写盘')
    check = _ap.parse_args().check
    params, capacity, allocated = parse_numeric_params()
    priority_indices = apply_priority_indices(params)
    dependent_counts, dependent_indices = apply_dependent_indices(params)
    values_off, strings_off, slot_offs, total = layout(capacity)
    digest = sha16(PARAM_TABLE)
    outs = [
        (OUT_C, gen_c(params, capacity, allocated, values_off, strings_off,
                      slot_offs, total, digest, priority_indices,
                      dependent_counts, dependent_indices)),
        (OUT_DART, gen_dart(params, capacity, allocated, values_off,
                            strings_off, slot_offs, total, digest,
                            priority_indices, dependent_counts,
                            dependent_indices)),
    ]
    rc = 0
    for path, content in outs:
        if check:
            cur = open(path, encoding='utf-8').read() if os.path.exists(path) else None
            if cur != content:
                print(f'DRIFT: {os.path.relpath(path, ROOT)} 与引擎表不一致，请重跑生成器')
                rc = 1
            else:
                print(f'OK: {os.path.relpath(path, ROOT)}')
        else:
            with open(path, 'w', encoding='utf-8', newline='\n') as f:
                f.write(content)
            print(f'WROTE: {os.path.relpath(path, ROOT)}')
    # ENG-35（2026-12-21）：used 需含 TLS-53 尾段（EP_OVERRIDE_BYTES），
    # 旧打印只算 layout 部分、少报 192B。
    print(f'numeric params: {allocated} (capacity {capacity}) '
          f'(dynamic {len(DYNAMIC_FLOAT_IDS)}), '
          f'block used {total + EP_OVERRIDE_BYTES} / {MAPPING_BYTES} bytes '
          f'(layout {total} + tail {EP_OVERRIDE_BYTES})')
    return rc


if __name__ == '__main__':
    sys.exit(main())
