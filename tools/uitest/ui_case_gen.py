#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ui_case_gen.py — 场景脚本 → 可运行的 Flutter UI 测试（dart）。

三段流水线的第三段。设计约束：

1. **只产相对坐标断言**：绝对像素写进测试必然在别的分辨率上失效。
2. **语义为主、坐标为辅**：先断言控件存在（find.byKey），再断言它在哪。
   这样文案改动不会让测试红，布局挪位才会。
3. **容差显式**：默认 2% 视口（跨分辨率），`--strict` 收紧到 2px。
4. **产出可读**：生成的 dart 必须 `dart format` 不再改动，便于 code review。

用法：
  python tools/uitest/ui_case_gen.py --spec test/uispec/plugins_bundle.json \
      --out app/auradsp_app/test/generated/plugins_bundle_test.dart \
      [--strict]
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

HEADER = '''/*
 * {name}_test.dart — 由录制生成，请勿手改（改动会被下次生成覆盖）。
 *
 * 场景：{scenario}
 * 会话：{session}
 * 采集：{collected}
 *
 * 断言口径：先按 ValueKey 确认控件存在（语义），再按相对视口坐标确认它在哪
 * （布局）。相对坐标跨分辨率有效；文案改动不会让本用例失败。
 */
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// 生成器要求被测控件带 ValueKey，命名约定见
// docs/20-执行/UI交互录制与坐标化UI测试体系-设计-2026-12-07.md §6.4
import '../_ui_probe.dart';

void main() {{'''

FOOTER = '''}
'''

CASE_TPL = '''
  testWidgets('{scenario} / {w}x{h} / step{n}', (tester) async {{
    await pumpAuraApp(
      tester,
      size: const Size({w}, {h}),
      dpr: {dpr},
      page: AuraTestPage.{page},
      effectsCategory: {category},
    );
{body}    expect(tester.takeException(), isNull, reason: '该步不应引发布局溢出');
  }});
'''


CARD_CATEGORY = {
    'arbmag': 'core',
    'bass': 'core',
    'bass_shaping': 'front',
    'comp': 'core',
    'convolver': 'stereo_only',
    'crossfeed': 'stereo_only',
    'ddc': 'stereo_only',
    'dyneq': 'core',
    'eq': 'core',
    'exciter': 'late',
    'filter': 'front',
    'gate': 'front',
    'haas': 'stereo_only',
    'input': 'front',
    'loudness': 'core',
    'post': 'late',
    'reverb': 'spatial',
    'spatial': 'spatial',
    'stereo': 'stereo_only',
    'tube': 'late',
}

def dart_str(v):
    """Python 值 → Dart 字面量。None 必须写成 null，repr 会给 'None'。"""
    return 'null' if v is None else "'" + str(v) + "'"


def category_of(step: dict) -> str | None:
    """section 即卡片 id；查表得到它属于哪一类。查不到就返回 None（不设分类）。

    效果器页是**单选分类过滤**，一次只渲染一类。录制跨 gate(core) 与
    exciter(late) 时，若不按类分别加载，后者的控件根本不渲染。
    """
    sec = (step.get('section') or '').lower()
    return CARD_CATEGORY.get(sec)


def page_of(step: dict) -> str:
    """判断回放要加载哪一页。

    坑（2026-12-07 实测）：录制的 section 是 **DSP 分节名**（gate/shelf/
    stereo/comp…），不是页面名。按 section 里有没有 'effect' 来判断，会让
    所有参数控件都落到插件页，然后 find.byKey 全部找不到。

    正确判据是控件类型：参数类（slider/switch/autogain/choice）都在
    效果器页；只有显式标了 plugins/settings/liveprog/chain 的才换页。
    """
    sec = (step.get('section') or '').lower()
    widget = (step.get('widget') or '').lower()
    for name in ('plugins', 'settings', 'liveprog', 'chain'):
        if name in sec:
            return name if name != 'plugins' else 'plugins'
    if widget in ('slider', 'switch', 'autogain', 'choice', 'labeledchoice'):
        return 'effects'
    return 'effects'


def rel_literal(rel: dict) -> str:
    return ("const Rect.fromLTWH({x}, {y}, {w}, {h})"
            .format(x=rel['x'], y=rel['y'], w=rel['w'], h=rel['h']))


def anchor_literal(anchor: dict | None) -> str:
    if not anchor:
        return 'null'
    return ("Offset({x}, {y})"
            .format(x=anchor['x'], y=anchor['y']))


def build_body(step: dict, idx: int, strict: bool) -> str:
    key = step['id']
    rel = rel_literal(step['rel'])
    anchor = anchor_literal(step.get('anchor'))
    tol = '2.0' if strict else '0.02'
    tol_kind = 'px' if strict else 'rel'

    lines = []
    label = step.get('label', key)
    widget = step.get('widget', 'param')
    # 定位 key 与录制 id 可能不同源（2026-12-07）：
    # 录制早于 key 统一的版本里，参数控件的 id 是裸 'gate.enable'，而控件
    # 实际挂在 'param.gate.enable' 上（KeyedSubtree 包一层）。这里做兼容
    # 映射，让旧录制不因改 key 而作废；新录制的 id 已与 key 同源，映射是
    # 恒等。映射规则必须显式，不做"猜前缀"——猜错就是静默找不到控件。
    find_key = key
    if widget in ('slider', 'switch', 'autogain') and not key.startswith('param.'):
        find_key = f'param.{key}'
    lines.append(f'    // 步骤 {idx + 1}: {label}（{widget}）\n')
    lines.append(
        f"    final finder{idx} = find.byKey(const ValueKey('{find_key}'));\n"
    )
    lines.append(
        f"    expect(finder{idx}, findsOneWidget, "
        f"reason: '控件未出现：{find_key}');\n"
    )
    # 位置断言：相对视口的矩形必须落在录制位置附近。
    lines.append(
        f'    expectRelRect(\n'
        f'      tester,\n'
        f'      finder{idx},\n'
        f'      {rel},\n'
        f"      tolerance: {tol},\n"
        f"      toleranceKind: '{tol_kind}',\n"
        f"      reason: '{key} 位置偏离录制位置',\n"
        f'    );\n'
    )
    # 交互步骤。拖动与点击必须分开生成（2026-12-07）：
    # 录制里 slider 的 88 条同点命中是**一次拖动的中间帧**，按点击回放
    # 会变成"在同一点连点 88 次"，语义完全相反。
    kind = step.get('kind', 'tap')
    if kind == 'drag':
        samples = step.get('dragSamples', 1)
        lines.append(
            f'    // 录制为一次拖动（{samples} 个采样帧），'
            f'回放拖到同一终点。\n'
        )
        # 竖排形式：横排会超过 80 列，dart format 会重排，生成物就与
        # format 结果不一致（门禁要求两者相同）。
        lines.append(
            f'    await dragControl(\n'
            f'      tester,\n'
            f'      finder{idx},\n'
            f'      anchor: {anchor if anchor != "null" else "const Offset(0.5, 0.5)"},\n'
            f'      valueFrom: {step.get("valueFrom")},\n'
            f'      valueTo: {step.get("valueTo")},\n'
            f'    );\n'
        )
        return ''.join(lines)

    repeat = step.get('repeat', 1)
    if repeat > 1:
        lines.append(f'    // 录制里该控件连续点击 {repeat} 次，合并为一次操作。\n')
    if anchor != 'null':
        lines.append(
            f'    await tapControl(tester, finder{idx}, anchor: {anchor});\n'
        )
    else:
        lines.append(f'    await tapControl(tester, finder{idx});\n')
    return ''.join(lines)


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description='场景脚本 → Flutter UI 测试')
    ap.add_argument('--spec', required=True, help='场景脚本（ui_trace_collect 产出）')
    ap.add_argument('--out', required=True, help='输出 dart 测试路径')
    ap.add_argument('--strict', action='store_true',
                    help='严格容差（2px，仅同分辨率回归可用）')
    args = ap.parse_args(argv)

    spec_path = Path(args.spec)
    if not spec_path.exists():
        print(f'[gen] 场景脚本不存在: {spec_path}', file=sys.stderr)
        return 2
    spec = json.loads(spec_path.read_text(encoding='utf-8'))

    steps = spec.get('steps') or []
    if not steps:
        print('[gen] 场景里没有可生成的步骤（录制可能全是无控件归属的指针事件）',
              file=sys.stderr)
        return 2

    env = spec.get('env') or {}
    # 视口：优先录制时的逻辑尺寸；缺失则拒绝生成——尺寸错了坐标全错。
    logical = env.get('logicalSize') or env.get('viewport') or {}
    try:
        vw = int(round(float(logical['w'])))
        vh = int(round(float(logical['h'])))
    except (KeyError, TypeError, ValueError):
        print('[gen] 场景 env 缺少 logicalSize/viewport，无法确定回放视口',
              file=sys.stderr)
        return 2
    dpr = float(env.get('dpr') or 1.0)

    scenario = spec.get('scenario') or spec_path.stem
    # 文件名规整：去掉已带的 _test 后缀，避免出现 xxx_test_test.dart。
    stem = Path(args.out).stem
    name = stem[:-5] if stem.endswith('_test') else stem

    out = [HEADER.format(
        name=name,
        scenario=scenario,
        session=spec.get('session', ''),
        collected=spec.get('collectedAt', ''),
    )]
    for i, step in enumerate(steps):
        out.append(CASE_TPL.format(
            scenario=scenario, w=vw, h=vh, dpr=dpr, id=step['id'],
            n=i + 1,
            page=page_of(step),
            category=dart_str(category_of(step)),
            body=build_body(step, i, args.strict),
        ))
    out.append(FOOTER)

    dst = Path(args.out)
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(''.join(out), encoding='utf-8')
    print(f'[gen] {len(steps)} 个步骤 → {dst}（视口 {vw}x{vh} @{dpr}x）')
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
