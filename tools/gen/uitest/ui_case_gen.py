#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""ui_case_gen.py — 场景脚本 → 可运行的 Flutter UI 测试（dart）。

三段流水线的第三段。设计约束：

1. **只产相对坐标断言**：绝对像素写进测试必然在别的分辨率上失效。
2. **语义为主、坐标为辅**：先断言控件存在（find.byKey），再断言它在哪。
   这样文案改动不会让测试红，布局挪位才会。
3. **容差显式**：默认 2% 视口（跨分辨率），`--strict` 收紧到 2px。
4. **一场景一个 testWidgets**：步骤共享同一个 tester/App，跨步骤保留开关
   等运行时状态；每步开始前显式导航到该步所在页。
5. **产出可读**：生成的 dart 必须 `dart format` 不再改动，便于 code review。

用法：
  python tools/gen/uitest/ui_case_gen.py --spec test/ui/uispec/plugins_bundle.json \
      --out app/auradsp_app/test/generated/plugins_bundle_test.dart \
      [--strict]
"""
from __future__ import annotations

import argparse
import json
import math
import shutil
import subprocess
import sys

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding='utf-8')
    except Exception:
        pass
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
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// 生成器要求被测控件带 ValueKey，命名约定见
// docs/20-执行/UI交互录制与坐标化UI测试体系-设计-2026-12-07.md §6.4
import '../_ui_probe.dart';

void main() {{'''

FOOTER = '''}
'''

# 一场景只有一个 testWidgets；{body} 内按步骤顺序执行。
SCENARIO_TPL = '''
  testWidgets({scenario}, (tester) async {{
    final model = await pumpAuraApp(
      tester,
      size: const Size({w}, {h}),
      dpr: {dpr},
      page: AuraTestPage.{first_page},
      effectsCategory: {first_category},
      locale: {locale},{target_platform}
    );
{body}  }});
'''


CARD_CATEGORY = {
    'arbmag': 'core',
    'bass': 'core',
    'bass_shaping': 'front',
    'bassmono': 'front',
    'comp': 'core',
    'convolver': 'stereo_only',
    'crossfeed': 'stereo_only',
    'ddc': 'stereo_only',
    'deesser': 'front',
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
    'shelf': 'front',
    'stereo': 'stereo_only',
    'tube': 'late',
}


def dart_str(v) -> str:
    """Python 值 → 合法 Dart 单引号字符串字面量；None → null。

    除引号与反斜杠外还必须转义 ``$``，否则录制文本里的 ``${...}`` 会被
    Dart 当成插值。CR/LF/控制字符不能直接进入源码。
    """
    if v is None:
        return 'null'
    out = []
    for ch in str(v):
        code = ord(ch)
        if ch == '\\':
            out.append('\\\\')
        elif ch == "'":
            out.append("\\'")
        elif ch == '$':
            out.append('\\$')
        elif ch == '\r':
            out.append('\\r')
        elif ch == '\n':
            out.append('\\n')
        elif ch == '\t':
            out.append('\\t')
        elif code < 0x20 or 0x7F <= code <= 0x9F:
            out.append(f'\\u{code:04x}')
        else:
            out.append(ch)
    return "'" + ''.join(out) + "'"


def comment_text(v) -> str:
    """清理 HEADER/行注释中的换行与控制字符，避免注释逃逸或提前结束。"""
    if v is None:
        return ''
    text = str(v).replace('*/', '* /')
    return ''.join(
        ' ' if (ord(ch) < 0x20 or 0x7F <= ord(ch) <= 0x9F) else ch
        for ch in text
    )


def _number(value, label: str, *, integer: bool = False,
            minimum: float | None = None) -> int | float:
    """把 JSON 数值（或数字字符串）解析为有限数；拒绝 bool/NaN/Inf。"""
    if value is None or isinstance(value, bool):
        raise ValueError(f'{label} 必须是数值，实际为 {value!r}')
    if isinstance(value, str):
        value = value.strip()
        if not value:
            raise ValueError(f'{label} 不能为空')
    try:
        number = float(value)
    except (TypeError, ValueError, OverflowError) as exc:
        raise ValueError(f'{label} 不是合法数值: {value!r}') from exc
    if not math.isfinite(number):
        raise ValueError(f'{label} 必须是有限数值，实际为 {value!r}')
    if minimum is not None and number < minimum:
        raise ValueError(f'{label} 必须 >= {minimum}，实际为 {value!r}')
    if integer:
        if not number.is_integer():
            raise ValueError(f'{label} 必须是整数，实际为 {value!r}')
        return int(number)
    return number


def _num_literal(value, label: str, *, minimum: float | None = None) -> str:
    number = _number(value, label, minimum=minimum)
    return repr(float(number))


def _int_value(value, label: str, *, default: int = 1) -> int:
    if value is None:
        value = default
    return int(_number(value, label, integer=True, minimum=1))


def category_of(step: dict) -> str | None:
    """section 即卡片 id；查表得到它属于哪一类。查不到就返回 None（不设分类）。

    效果器页是**单选分类过滤**，一次只渲染一类。录制跨 gate(core) 与
    exciter(late) 时，若不按类分别加载，后者的控件根本不渲染。
    """
    sec = str(step.get('section') or '').lower()
    return CARD_CATEGORY.get(sec)


def page_of(step: dict) -> str:
    """判断回放要加载哪一页。

    坑（2026-12-07 实测）：录制的 section 是 **DSP 分节名**（gate/shelf/
    stereo/comp…），不是页面名。按 section 里有没有 'effect' 来判断，会让
    所有参数控件都落到插件页，然后 find.byKey 全部找不到。

    正确判据是控件类型：参数类（slider/switch/autogain/choice）都在
    效果器页；只有显式标了 plugins/settings/liveprog/chain 的才换页。
    """
    sec = str(step.get('section') or '').lower()
    widget = str(step.get('widget') or '').lower()
    for name in ('plugins', 'settings', 'liveprog', 'chain'):
        if name in sec:
            return name
    if widget in ('slider', 'switch', 'autogain', 'choice', 'labeledchoice'):
        return 'effects'
    return 'effects'


def rel_literal(rel: dict) -> str:
    if not isinstance(rel, dict):
        raise ValueError('rel 必须是对象')
    values = {
        key: _num_literal(rel[key], f'rel.{key}')
        for key in ('x', 'y', 'w', 'h')
    }
    for key in ('w', 'h'):
        if float(values[key]) <= 0:
            raise ValueError(f'rel.{key} 必须大于 0')
    return ('const Rect.fromLTWH({x}, {y}, {w}, {h})'
            .format(**values))


def anchor_literal(anchor: dict | None) -> str:
    if anchor is None:
        return 'null'
    if not isinstance(anchor, dict):
        raise ValueError('anchor 必须是对象或 null')
    x = _num_literal(anchor['x'], 'anchor.x')
    y = _num_literal(anchor['y'], 'anchor.y')
    return f'Offset({x}, {y})'


def _optional_value_literal(value, label: str) -> str:
    if value is None:
        return 'null'
    return _num_literal(value, label)


def dart_literal(value, label: str) -> str:
    """JSON 值 → Dart 字面量（bool / 数值 / 字符串 / null）。"""
    if value is None:
        return 'null'
    if isinstance(value, bool):
        return 'true' if value else 'false'
    if isinstance(value, (int, float)):
        return _num_literal(value, label)
    if isinstance(value, str):
        return dart_str(value)
    raise ValueError(f'{label} 必须是 bool/数值/字符串/null，实际为 {value!r}')


def _tap_expected(step: dict, widget: str, repeat: int):
    """点击类参数控件操作后的期望值；无法确定时返回 None（退回变化断言）。

    开关的 control.hit value 是点按后的新值（AuraSwitch 传 !value）：
    - 单次点击：期望值就是录制值（lastValue 优先，缺省 valueFrom）；
    - 连续 repeat 次：valueFrom 是第一次点击后的值，第 N 次后为
      valueFrom（N 奇）或 !valueFrom（N 偶）。旧采集器合并 repeat 时
      不更新 lastValue，故不能直接拿 lastValue 当最终值。
    滑块点击只录到命中值、没有可映射的终点（controlHit 的 localPoint
    是控件中心而非真实点击点），保留「发生变化」断言。
    """
    if widget == 'slider':
        return None
    value_from = step.get('valueFrom')
    last_value = step.get('lastValue')
    if widget in ('auraSwitch', 'switch') and isinstance(value_from, bool):
        if repeat > 1:
            return value_from if repeat % 2 == 1 else (not value_from)
        return last_value if isinstance(last_value, bool) else value_from
    if last_value is not None:
        return last_value
    return value_from


def _format_dart(text: str, dst: Path) -> str:
    """可用时以仓库同款 dart format 归一化，保证 --output=none 门禁零差异。

    无 dart 的环境仍产出合法 Dart；smoke 会明确 SKIP 格式实跑。格式化只作用
    于刚生成的内容，失败必须报错，不能把未格式化/语法错误静默写盘。
    """
    dart = shutil.which('dart')
    if not dart:
        return text
    # 内容经 stdin 传入，不产生额外临时文件；语言版本由当前 Dart 决定，与
    # 门禁 `dart format <file>` 的默认行为一致。
    proc = subprocess.run(
        [dart, 'format', '--output=show'],
        input=text, capture_output=True, text=True, encoding='utf-8',
        errors='replace', timeout=60, check=False,
        cwd=str(dst.parent),
    )
    if proc.returncode != 0:
        raise ValueError('dart format 失败：' +
                         ((proc.stderr or proc.stdout).strip()[-800:]))
    return proc.stdout


def _build_body(step: dict, idx: int, strict: bool) -> str:
    if not isinstance(step, dict):
        raise ValueError('步骤必须是 JSON 对象')
    key = step.get('id')
    if not isinstance(key, str) or not key:
        raise ValueError('id 必须是非空字符串')

    # 2026-12-16：滚动 step（DebugTrace.scroll）——没有 rel/控件，
    # 只需「滚到某个 offset」。生成前先回到该页（ensureAuraTestPage），
    # 再用 applyPageScroll 设该页面主滚动的像素位置。
    if str(step.get('kind', '')) == 'scroll':
        off = step.get('offset')
        if not isinstance(off, (int, float)):
            raise ValueError(f'步骤 {idx + 1} scroll 缺 offset')
        page = page_of(step)
        category = dart_str(category_of(step) or 'front')
        return ''.join([
            '      await ensureAuraTestPage(\n',
            '        tester,\n',
            '        model,\n',
            f'        page: AuraTestPage.{page},\n',
            f'        effectsCategory: {category},\n',
            '      );\n',
            f'      // 步骤 {idx + 1}: 滚动 {dart_str(key)} → '
            f'{float(off):.1f}px\n',
            '      await applyPageScroll(tester, '
            f'{float(off):.1f});\n',
        ])

    widget = str(step.get('widget') or 'param')
    label = step.get('label') or key
    rel = rel_literal(step['rel'])
    anchor = anchor_literal(step.get('anchor'))
    tol = '2.0' if strict else '0.02'
    tol_kind = 'px' if strict else 'rel'
    page = page_of(step)
    # 旧实现每步重启 App，category_of=None 时使用 AppModel 的默认 front。
    # 场景改为共享 App 后必须显式复位，不能让前序 core/late 过滤残留。
    category = dart_str(category_of(step) or 'front')

    lines = []
    # 每步先导航/设分类，再查找控件。ensureAuraTestPage 对已在当前页、
    # 已打开 settings 的情况是 no-op，不会重建 App。
    lines.append('      await ensureAuraTestPage(\n')
    lines.append('        tester,\n')
    lines.append('        model,\n')
    lines.append(f'        page: AuraTestPage.{page},\n')
    lines.append(f'        effectsCategory: {category},\n')
    lines.append('      );\n')
    lines.append(
        f'      // 步骤 {idx + 1}: {comment_text(label)}'
        f'（{comment_text(widget)}）\n'
    )

    # 定位 key 与录制 id 可能不同源（2026-12-07）：
    # 录制早于 key 统一的版本里，参数控件的 id 是裸 'gate.enable'，而控件
    # 实际挂在 'param.gate.enable' 上（KeyedSubtree 包一层）。这里做兼容
    # 映射，让旧录制不因改 key 而作废；新录制的 id 已与 key 同源，映射是
    # 恒等。映射规则必须显式，不做"猜前缀"——猜错就是静默找不到控件。
    # TLS-122：无 ValueKey 的控件生成必红测试——生成时就报错/
    # 警告并指明控件，不让录制者到运行时才发现。
    if widget == 'rawSlider':
        raise ValueError(
            f'步骤 {idx + 1} 控件 {key} 是 rawSlider（无 ValueKey），'
            '生成测试无法定位；请给控件补 ValueKey 后重录')
    if widget == 'autogain':
        print(f'[gen] 警告：步骤 {idx + 1} autogain 控件 {key} 的 '
              'ValueKey 覆盖不完整，生成测试可能定位不到',
              file=sys.stderr)
    find_key = key
    if widget in ('slider', 'switch', 'autogain') and not key.startswith('param.'):
        find_key = f'param.{key}'
    lines.append('      final finder{idx} = find.byKey(\n'.format(idx=idx))
    lines.append(f'        const ValueKey({dart_str(find_key)}),\n')
    lines.append('      );\n')
    lines.append('      expect(\n')
    lines.append(f'        finder{idx},\n')
    lines.append('        findsOneWidget,\n')
    lines.append(f'        reason: {dart_str("控件未出现：" + find_key)},\n')
    lines.append('      );\n')
    # 位置断言：相对视口的矩形必须落在录制位置附近。
    lines.append('      expectRelRect(\n')
    lines.append('        tester,\n')
    lines.append(f'        finder{idx},\n')
    lines.append(f'        {rel},\n')
    lines.append(f'        tolerance: {tol},\n')
    lines.append(f'        toleranceKind: {dart_str(tol_kind)},\n')
    # 2026-12-16：录制当时控件的绝对像素宽度。控件几何可能随前序步骤
    # 改变的状态变化（如导航轨折叠 184px -> 64px），回放时中心点会偏。
    # 传入宽度后，expectRelRect 先比宽度，给出「布局状态与录制不同」的
    # 清晰理由而不是误导性的「横向偏移超限」。
    wpx = step.get('wpx')
    if isinstance(wpx, (int, float)) and wpx > 0:
        lines.append(f'        expectedWidthPx: {float(wpx):.1f},\n')
    lines.append(f'        reason: {dart_str(key + " 位置偏离录制位置")},\n')
    lines.append('      );\n')

    # 交互步骤。拖动与点击必须分开生成（2026-12-07）：
    # 录制里 slider 的 88 条同点命中是**一次拖动的中间帧**，按点击回放
    # 会变成"在同一点连点 88 次"，语义完全相反。
    kind = step.get('kind', 'tap')
    if kind not in ('tap', 'drag'):
        # TLS-123：未知 kind 报错，不静默按 tap 处理
        raise ValueError(f'步骤 {idx + 1} 未知 kind: {kind!r}')

    # 参数绑定控件（录制带 param 字段）在回放后断言模型状态：
    # - 开关/选项等点击类：恢复「等于录制值」断言；开关初态由 render_spec 预置。
    # - 滑块拖动：先预置录制初态 valueFrom，再按 valueTo 精确拖到终点并断言等值。
    # - 无录制值或滑块点击（无终点映射）：退回「操作前后发生变化」断言。
    param = step.get('param')
    if param is not None and not isinstance(param, str):
        raise ValueError('param 必须是字符串')
    if param == '':
        param = None
    param_changed_in_loop = False
    param_expected = None

    if kind == 'drag':
        samples = _int_value(step.get('dragSamples'), 'dragSamples')
        value_from = _optional_value_literal(step.get('valueFrom'), 'valueFrom')
        value_to = _optional_value_literal(step.get('valueTo'), 'valueTo')
        lines.append(
            f'      // 录制为一次拖动（{samples} 个采样帧），'
            '回放拖到同一终点。\n'
        )
        # 滑块预置初态：先写回录制起点值，再按轨道位置拖到录制终点。
        if param is not None and value_from != 'null':
            lines.append(
                f'      setParamValue(model, {dart_str(param)}, {value_from});\n'
            )
            lines.append('      await tester.pumpAndSettle();\n')
        # 竖排形式：横排会超过 80 列，dart format 会重排，生成物就与
        # format 结果不一致（门禁要求两者相同）。
        if param is not None and value_to == 'null':
            lines.append(
                f'      final before{idx} = readParamValue(model, {dart_str(param)});\n'
            )
        lines.append('      await dragControl(\n')
        lines.append(f'        tester,\n')
        lines.append(f'        finder{idx},\n')
        lines.append(
            '        anchor: '
            f'{anchor if anchor != "null" else "const Offset(0.5, 0.5)"},\n'
        )
        lines.append(f'        valueFrom: {value_from},\n')
        lines.append(f'        valueTo: {value_to},\n')
        lines.append('      );\n')
        if param is not None and value_to != 'null':
            param_expected = step.get('valueTo')
    else:
        repeat = _int_value(step.get('repeat'), 'repeat')
        if repeat < 1:
            raise ValueError(f'步骤 {idx + 1} repeat 必须 >= 1')
        if param is not None:
            param_expected = _tap_expected(step, widget, repeat)
        if anchor != 'null':
            tap = ('      await tapControl(\n'
                   '        tester,\n'
                   f'        finder{idx},\n'
                   f'        anchor: {anchor},\n'
                   '      );\n')
        else:
            tap = f'      await tapControl(tester, finder{idx});\n'
        if repeat > 1:
            # TLS-123：repeat 逐次回放保留开关奇偶性（旧实现合并
            # 为一次，开-关-开 变开）
            lines.append(
                f'      // 录制里该控件连续点击 {repeat} 次，逐次回放。\n'
                f'      for (var i{idx} = 0; i{idx} < {repeat}; i{idx}++) {{\n'
            )
            if param is not None:
                lines.append(
                    f'        final before{idx} = readParamValue(model, {dart_str(param)});\n'
                )
            lines.append('  ' + tap.replace('\n', '\n  ').rstrip() + '\n')
            lines.append('        await tester.pumpAndSettle();\n')
            if param is not None:
                lines.append('        expectParamChanged(\n')
                lines.append('          model,\n')
                lines.append(f'          {dart_str(param)},\n')
                lines.append(f'          before{idx},\n')
                lines.append(
                    f'          reason: {dart_str(f"步骤 {idx + 1} 操作后模型参数 {param} 未发生变化")},\n'
                )
                lines.append('        );\n')
                param_changed_in_loop = True
            lines.append('      }\n')
        else:
            if param is not None and param_expected is None:
                lines.append(
                    f'      final before{idx} = readParamValue(model, {dart_str(param)});\n'
                )
            lines.append(tap)

    # 同一场景继续下一步前 settled，并立即取走本步异常，避免异常累积到
    # 测试末尾才爆炸、无法定位是哪一步。
    lines.append('      await tester.pumpAndSettle();\n')
    lines.append('      expect(\n')
    lines.append('        tester.takeException(),\n')
    lines.append('        isNull,\n')
    lines.append(
        f'        reason: {dart_str(f"步骤 {idx + 1} 不应引发布局溢出")},\n'
    )
    lines.append('      );\n')
    if param is not None:
        if param_expected is not None:
            lines.append('      expectParamValue(\n')
            lines.append('        model,\n')
            lines.append(f'        {dart_str(param)},\n')
            lines.append(
                f'        {dart_literal(param_expected, "param value")},\n'
            )
            lines.append(
                f'        reason: {dart_str(f"步骤 {idx + 1} 操作后模型参数 {param} 未变为录制值")},\n'
            )
            lines.append('      );\n')
        elif not param_changed_in_loop:
            lines.append('      expectParamChanged(\n')
            lines.append('        model,\n')
            lines.append(f'        {dart_str(param)},\n')
            lines.append(f'        before{idx},\n')
            lines.append(
                f'        reason: {dart_str(f"步骤 {idx + 1} 操作后模型参数 {param} 未发生变化")},\n'
            )
            lines.append('      );\n')
    lines.append('\n')
    return ''.join(lines)


def build_body(step: dict, idx: int, strict: bool) -> str:
    """生成单步代码；所有输入错误都带 1-based 步骤号。"""
    try:
        return _build_body(step, idx, strict)
    except (KeyError, TypeError, ValueError, OverflowError) as exc:
        prefix = f'步骤 {idx + 1}: '
        if isinstance(exc, KeyError):
            detail = f'缺少字段 {exc.args[0]!r}'
        else:
            detail = str(exc)
        if detail.startswith(prefix):
            raise
        raise ValueError(prefix + detail) from exc


def render_spec(spec: dict, name: str, strict: bool = False) -> tuple[str, int]:
    if not isinstance(spec, dict):
        raise ValueError('场景 JSON 根必须是对象')
    steps = spec.get('steps') or []
    if not isinstance(steps, list):
        raise ValueError('steps 必须是数组')
    if not steps:
        raise ValueError('场景里没有可生成的步骤（录制可能全是无控件归属的指针事件）')

    env = spec.get('env') or {}
    if not isinstance(env, dict):
        raise ValueError('env 必须是对象')
    # 视口：优先录制时的逻辑尺寸；缺失则拒绝生成——尺寸错了坐标全错。
    logical = env.get('logicalSize') or env.get('viewport') or {}
    if not isinstance(logical, dict):
        raise ValueError('env.logicalSize/viewport 必须是对象')
    try:
        vw = int(round(float(_number(logical['w'], 'env.logicalSize.w',
                                     minimum=1))))
        vh = int(round(float(_number(logical['h'], 'env.logicalSize.h',
                                     minimum=1))))
    except KeyError as exc:
        raise ValueError(
            '场景 env 缺少 logicalSize/viewport，无法确定回放视口'
            f'（缺少 {exc.args[0]!r}）'
        ) from exc
    except OverflowError as exc:
        raise ValueError('env.logicalSize/viewport 超出可表示范围') from exc
    dpr = _num_literal(env.get('dpr', 1.0), 'env.dpr', minimum=0.0001)
    locale = env.get('locale') or 'zh'
    if not isinstance(locale, str):
        raise ValueError('env.locale 必须是字符串')
    # 录制环境 OS → 测试目标平台：flutter_test 默认按 Android 跑，
    # 平台相关的控件/滚动行为与 Windows 录制不同；按录制 OS 覆盖平台，
    # 回放才与录制同平台。
    os_name = str(env.get('os') or '')
    target_platform = ''
    if 'Windows' in os_name:
        target_platform = '\n      targetPlatform: TargetPlatform.windows,'
    elif 'Linux' in os_name:
        target_platform = '\n      targetPlatform: TargetPlatform.linux,'
    elif 'Android' in os_name:
        target_platform = '\n      targetPlatform: TargetPlatform.android,'

    scenario = spec.get('scenario') or name
    bodies = []
    first_page = None
    first_category = None
    for i, step in enumerate(steps):
        if first_page is None:
            try:
                first_page = page_of(step)
                first_category = dart_str(category_of(step) or 'front')
            except (AttributeError, TypeError, ValueError) as exc:
                raise ValueError(f'步骤 1: {exc}') from exc
        bodies.append(build_body(step, i, strict))

    # 回放初始状态：开关的 control.hit value 是点按后的新值（AuraSwitch 传
    # !value），所以首次命中的前态 = !value。录制时若某开关已打开（例如用户
    # 上次会话留下的 deesser.enable=true），卡片展开会改变后续控件坐标；测试
    # 模型从默认值起步就会错位。按首次命中反推前态并预置，回放才与录制同态。
    setup = []
    seen_switches = set()
    for step in steps:
        if not isinstance(step, dict):
            continue
        if step.get('widget') not in ('auraSwitch', 'switch'):
            continue
        param = step.get('param')
        if not isinstance(param, str) or not param or param in seen_switches:
            continue
        value = step.get('valueFrom')
        if not isinstance(value, bool):
            value = step.get('lastValue')
        if not isinstance(value, bool):
            continue
        seen_switches.add(param)
        pre = not value
        setup.append(
            f'    setParamValue(model, {dart_str(param)}, '
            f'{"true" if pre else "false"});\n'
        )
    if setup:
        setup.append('    await tester.pumpAndSettle();\n')

    out = [HEADER.format(
        name=comment_text(name),
        scenario=comment_text(scenario),
        session=comment_text(spec.get('session', '')),
        collected=comment_text(spec.get('collectedAt', '')),
    )]
    out.append(SCENARIO_TPL.format(
        scenario=dart_str(f'{scenario} / {vw}x{vh}'),
        w=vw, h=vh, dpr=dpr,
        first_page=first_page,
        first_category=first_category,
        locale=dart_str(locale),
        target_platform=target_platform,
        body=''.join(setup) + ''.join(bodies),
    ))
    out.append(FOOTER)
    return ''.join(out), len(steps)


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
    try:
        spec = json.loads(spec_path.read_text(encoding='utf-8'))
    except (OSError, UnicodeError, ValueError) as exc:
        print(f'[gen] 无法读取场景 JSON: {exc}', file=sys.stderr)
        return 2

    # 文件名规整：去掉已带的 _test 后缀，避免出现 xxx_test_test.dart。
    stem = Path(args.out).stem
    name = stem[:-5] if stem.endswith('_test') else stem
    try:
        text, count = render_spec(spec, name, args.strict)
    except ValueError as exc:
        print(f'[gen] 输入非法: {exc}', file=sys.stderr)
        return 2

    dst = Path(args.out)
    try:
        dst.parent.mkdir(parents=True, exist_ok=True)
        text = _format_dart(text, dst)
        dst.write_text(text, encoding='utf-8', newline='\n')
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        print(f'[gen] 无法格式化/写出 {dst}: {exc}', file=sys.stderr)
        return 2
    env = spec.get('env') or {}
    logical = env.get('logicalSize') or env.get('viewport') or {}
    print(f'[gen] {count} 个步骤 → {dst}'
          f'（视口 {logical.get("w")}x{logical.get("h")} '
          f'@{env.get("dpr", 1.0)}x）')
    return 0


if __name__ == '__main__':
    raise SystemExit(main(sys.argv[1:]))
