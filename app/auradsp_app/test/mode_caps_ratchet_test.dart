// mode_caps_ratchet_test.dart — APO 托管 I.4「只问能力、不写模式字符串」棘轮。
//
// I.4 原文（docs/10-架构/APO插件托管与安装借鉴及文件类中转计划书-2026-11-10）：
// features 与插件栈只问 ModeCaps、不再写模式字符串判断；计划触及范围内的
// 散点已迁，其余「登记为后续清理项」。本测试把那份登记做成可执行的：
//
//   ModeCaps 已建模的模式 id（sysapo / vbcallback / voicemeeter_api）在
//   lib/features 下不得再做字符串比较，唯一例外是 [_residual] 里逐条写明
//   原因的残留。
//
// 两条方向都守：残留回潮（多出比较）→ 红；豁免过期（残留被清掉而表项
// 没删）→ 也红，免得白名单悄悄变成「随便写」。
//
// 不在管辖内的合法判断（不建模也不 counted）：模式切换检测、Android
// 处理模式分支、按 modeCategory 选面板——它们比较的不是 ModeCaps 建模的
// 附件类模式 id。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// 已登记的残留：包内相对路径 → （处数、为什么还没迁）。
///
/// 2026-12-13 复核：原 5 处中「处理发生在 APO 内」的 2 处（驱动卡主引擎
/// 回读指示灯、APO 引擎状态行）已迁到 `modeCaps.pluginProcessing`；剩下
/// 这一处文件的 3 处是说明文案按「采样率/声道归谁定」选句。
const Map<String, ({int count, String why})> _residual = {
  'lib/features/settings/settings_audio_tab.dart': (
    count: 3,
    why: '采样率卡与声道卡的说明文案按「时钟/几何归属」选句。要迁需要先给 '
        'ModeCaps 加一张归属能力表，而管线各链路（vaio / capture / 虚拟 '
        'ASIO）的归属是产品口径——待 owner 裁定后再迁，不在此顺手定。',
  ),
};

final RegExp _modeCmp = RegExp(
    r"""(?:\baudioMode\s*(?:==|!=)\s*'(sysapo|vbcallback|voicemeeter_api)'"""
    r"""|'(sysapo|vbcallback|voicemeeter_api)'\s*(?:==|!=)\s*[\w.]*audioMode\b)""");

void main() {
  test('I.4 棘轮：features 对 ModeCaps 已建模模式 id 的字符串比较只剩已登记的残留', () {
    final features = Directory('${packageRoot().path}/lib/features');
    final hits = <String, int>{};
    for (final f in features.listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final rel = f.path
          .substring(packageRoot().path.length + 1)
          .replaceAll('\\', '/');
      final src = f.readAsStringSync();
      var n = 0;
      for (final line in src.split('\n')) {
        // 只看代码行；文档注释里引用旧写法不算。
        if (line.trimLeft().startsWith('//')) continue;
        if (_modeCmp.hasMatch(line)) ++n;
      }
      if (n > 0) hits[rel] = n;
    }

    final problems = <String>[];
    for (final e in hits.entries) {
      final allowed = _residual[e.key]?.count ?? 0;
      if (e.value > allowed) {
        problems.add('${e.key}: ${e.value} 处字符串比较，登记只允许 $allowed 处'
            '——改问 model.modeCaps（AudioModes.capsFor），别再写模式 id');
      } else if (e.value < allowed) {
        problems.add('${e.key}: 实际 ${e.value} 处，表里还登记着 $allowed 处'
            '——残留已清就同步删/减 _residual 表项');
      }
    }
    for (final e in _residual.entries) {
      if (!hits.containsKey(e.key)) {
        problems.add('${e.key}: 表里登记 ${e.value.count} 处，实际 0 处'
            '——豁免过期，删表项');
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('I.4 棘轮自身的探针认得新旧两种写法', () {
    for (final s in [
      "if (model.audioMode == 'sysapo')",
      "hint: model.audioMode == 'sysapo' ? a : b",
      "x = model.audioMode != 'vbcallback'",
      "if ('sysapo' == model.audioMode)",
    ]) {
      expect(_modeCmp.hasMatch(s), isTrue, reason: '应命中：$s');
    }
    for (final s in [
      "if (model.audioMode == 'asio')", // 非 ModeCaps 建模的 id
      "if (model.audioMode == _lastAudioMode)",
      "if (model.modeCategory == AudioModes.categoryAsio)",
      "if (m.asioFlavor == AudioModes.asioVirtual)",
    ]) {
      expect(_modeCmp.hasMatch(s), isFalse, reason: '不应命中：$s');
    }
  });
}
