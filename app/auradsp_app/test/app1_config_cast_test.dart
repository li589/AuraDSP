// APP1-31/32/40/51（38 为源码契约）。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/liveprog/equalizer_apo_parser.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/vaio_boot_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('APP1-31 config 类型损坏的合法 JSON 不抛、逐字段回落', () {
    final cfg = AppConfig.fromJson({
      'audio': 'oops',
      'ui': {'locale': 42, 'closeToTray': 'yes'},
      'visualizer': [1, 2],
      'safety': {'maxFileSizeMb': 'big'},
      'paths': {'pluginScanDirs': 'x', 'customScriptDirs': 'y'},
    });
    expect(cfg.locale, 'zh');
    expect(cfg.sampleRate, 48000);
    final cfg2 = AppConfig.fromJson({
      'audio': {'sampleRate': 'fast', 'channelsCount': 6, 'asioDriver': 7},
    });
    expect(cfg2.sampleRate, 48000);
    expect(cfg2.channelsCount, 6, reason: '好字段保留');
    expect(cfg2.asioDriver, '');
  });

  test('APP1-32 ParamSpec.cast/clamp 全函数', () {
    final specs = ParamRegistry.allParams;
    final floatSpec = specs.firstWhere((s) => s.type == ParamType.float);
    expect(floatSpec.cast('NaN'), floatSpec.defaultValue);
    expect(floatSpec.cast(double.nan), floatSpec.defaultValue);
    expect(floatSpec.cast('Infinity'), floatSpec.defaultValue);
    final intSpec = specs.firstWhere((s) => s.type == ParamType.int32);
    expect(intSpec.cast(double.nan), intSpec.defaultValue);
    expect(intSpec.cast(double.infinity), intSpec.defaultValue);
    final blobSpecs = specs.where((s) => s.type == ParamType.blob).toList();
    final blobSpec = blobSpecs.isEmpty ? null : blobSpecs.first;
    if (blobSpec != null) {
      expect(blobSpec.cast([1, 'x', null]), blobSpec.defaultValue);
      expect(blobSpec.cast([1, 2.5]), [1.0, 2.5]);
    }
  });

  test('APP1-40 EqualizerAPO 多条 Preamp 累加', () {
    final r = EqualizerApoParser.parse('''
Preamp: -6 dB
Preamp: -3 dB
Channel: L
Preamp: -1 dB
Preamp: -2 dB
''');
    expect(r.globalPreamp, -9);
    expect(r.leftPreamp, -3);
  });

  test('APP1-51 标记删不掉仍判跳闸', () {
    final dir = Directory.systemTemp.createTempSync('vaio_guard_');
    addTearDown(() => dir.deleteSync(recursive: true));
    // 用目录冒充标记文件：exists 为真、deleteSync 抛错。
    Directory('${dir.path}/${VaioBootGuard.markerName}').createSync();
    expect(VaioBootGuard.consume(dir.path), isTrue,
        reason: '删不掉时返回 false 会让本会话仍自动起桥');
    expect(VaioBootGuard.consume('${dir.path}/none'), isFalse);
  });

  test('APP1-38 tables 失败不置已加载（源码契约）', () {
    final src = File('lib/core/plugins/plugin_manager_tables.dart')
        .readAsStringSync();
    final body = src.substring(src.indexOf('Future<void> loadPluginTables()'),
        src.indexOf('List<String> get closeQuarantine'));
    expect(body.indexOf('_tablesLoaded = true'),
        greaterThan(body.indexOf('defaults = null')),
        reason: '资产失败播种空名单且永不重试是原缺陷');
  });
}
