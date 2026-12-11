/*
 * plugin_probe_expand_test.dart — 挂载前预检展开成包裹（2026-12-07）
 *
 * 业主实测：一包多插件在快扫下只有一条文件级条目，点挂载后列表不展开，
 * 看起来"就当成仅此一个插件了"，必须深扫才出包裹。
 *
 * 根因不在展开逻辑本身，而在预检缓冲固定 64 KiB：LSP 的 .clap 有 198 个
 * 插件、JSON 约 122 KiB，引擎回 buffer-too-small，调用方按"继续原加载"
 * 降级，展开事件根本不会发出。缓冲区已改为按需扩容。
 *
 * 本测试锁的是展开后的列表状态：旧条目必须被替换（而不是并存），重复
 * 事件必须幂等，路径比较要能吃下 Windows 的大小写与斜杠差异。
 */
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('auradsp_probe_expand');
    ConfigManager.baseDirOverride = tempDir.path;
  });

  tearDown(() {
    ConfigManager.baseDirOverride = null;
    tempDir.deleteSync(recursive: true);
  });

  /// 一条快扫产生的「文件级」条目：id 为空、名字是文件名。
  Map<String, dynamic> quickEntry(String path) => {
    'id': '',
    'name': 'lsp-plugins-clap-win',
    'bundleName': 'lsp-plugins-clap-win',
    'vendor': 'assets',
    'format': 'CLAP',
    'path': path,
    'is64Bit': true,
    'binaryPlatform': 'windows',
    'fromQuickScan': true,
  };

  /// 预检返回的包内条目：同一 path、id 各不相同。
  List<Map<String, dynamic>> expandedEntries(String path, int count) => [
    for (var i = 0; i < count; i++)
      {
        'id': 'in.lsp-plug.plugin_$i',
        'name': 'LSP Plugin $i',
        'bundleName': 'lsp-plugins-clap-win',
        'vendor': 'LSP',
        'format': 'CLAP',
        'path': path,
        'isCompatible': true,
        'is64Bit': true,
        'fromQuickScan': false,
      },
  ];

  test('预检展开：文件级条目被 198 条包内条目替换', () {
    final manager = PluginManager();
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));
    expect(manager.plugins.length, 1);
    expect(manager.plugins.first.id, isEmpty, reason: '快扫条目无 id');

    manager.onPluginProbeExpanded(path, expandedEntries(path, 198));

    expect(manager.plugins.length, 198);
    // 文件级旧条目必须消失，否则列表里会同时出现「文件条目 + 包裹」两份。
    expect(manager.plugins.any((p) => p.id.isEmpty), isFalse);
    expect(manager.lastNotice, contains('198'));
  });

  test('包级厂商归一：同包条目不会被目录名兜底拆到两个分组', () {
    final manager = PluginManager();
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));

    // 模拟深扫：198 条真厂商 + 1 条落到目录名兜底（assets）。
    final entries = expandedEntries(path, 3)
      ..[1] = (expandedEntries(path, 1).first
        ..['vendor'] = 'assets'
        ..['id'] = 'in.lsp-plug.plugin_1');

    manager.onPluginProbeExpanded(path, entries);

    // 同包必须只有一个厂商，且是真值而不是目录名。
    final vendors = manager.plugins.map((p) => p.vendor).toSet();
    expect(vendors.length, 1, reason: '同包厂商必须归一，否则被拆组');
    expect(vendors.first, 'LSP', reason: '取出现次数最多的真实厂商');
  });

  test('展开后插槽元数据同步为包内条目（否则显不出已挂载）', () {
    final manager = PluginManager();
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));

    // 引擎回执：挂载成功，状态里的 plugin 仍是快扫文件级元数据（id 为空）。
    final slotStatus = PluginHostStatus.fromJson({
      'hasActive': true,
      'plugin': quickEntry(path),
    });
    manager
      ..onPluginSlotBusy(0, true)
      ..onPluginSlotLoaded(0, path, 1, jsonEncode(slotStatus.toJson()), 3);

    final loadedId = 'in.lsp-plug.plugin_0';
    manager.onPluginProbeExpanded(
      path,
      expandedEntries(path, 198),
      loadedId: loadedId,
    );

    // 已加载的那条在列表里必须被识别为「本槽已挂载」。
    final slotPlugin = manager.getSlotPlugin(0);
    expect(slotPlugin, isNotNull);
    expect(
      slotPlugin!.id,
      loadedId,
      reason: '插槽元数据必须换成包内条目，否则 path+id 相等性判定失败',
    );
    final listed = manager.plugins.firstWhere((p) => p.id == loadedId);
    expect(listed == slotPlugin, isTrue, reason: '列表条目与插槽条目必须相等（列表才显示已挂载）');
  });

  test('同包两槽挂不同条目：展开其中一个不得改写另一个槽的归属', () {
    final manager = PluginManager();
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    final entries = expandedEntries(path, 3);
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));

    for (var slot = 0; slot < 2; slot++) {
      final status = PluginHostStatus.fromJson({
        'hasActive': true,
        'plugin': entries[slot],
      });
      manager.onPluginSlotStatus(slot, jsonEncode(status.toJson()), 3);
    }
    expect(manager.getSlotPlugin(0)!.id, entries[0]['id']);
    expect(manager.getSlotPlugin(1)!.id, entries[1]['id']);

    // 预检/展开槽 0 时只带本次实际加载的 loadedId。
    manager.onPluginProbeExpanded(
      path,
      entries,
      loadedId: entries[0]['id'] as String,
    );

    expect(manager.getSlotPlugin(0)!.id, entries[0]['id']);
    expect(
      manager.getSlotPlugin(1)!.id,
      entries[1]['id'],
      reason:
          '只按 path 匹配会把同包另一个槽也改写成 entries[0]，'
          '导致持久化/恢复时加载错插件',
    );
  });

  test('预检崩溃提示指向真实的二次点击强制重试，而不是不存在的设置页', () {
    final commands = <Map<String, dynamic>>[];
    final manager = PluginManager(commandSender: commands.add);
    const path = r'D:\plugins\crash.clap';
    const id = 'plugin-a';
    manager.onPluginProbeCrashed(path, id, 'host-crashed', -1);
    final meta = PluginMetadata.fromJson({
      'id': id,
      'name': 'Crash Plugin',
      'format': 'CLAP',
      'path': path,
      'is64Bit': true,
    });
    commands.clear();

    manager.loadPlugin(meta, slot: 0);
    expect(manager.lastError, contains('再次点击「载入」'));
    expect(manager.lastError, isNot(contains('设置')));
    expect(commands.where((c) => c['cmd'] == 'pluginSlotLoad'), isEmpty);

    // 同一插件第二次点击即强制尝试：这就是文案所指的真实出口。
    manager.loadPlugin(meta, slot: 0);
    final loads = commands.where((c) => c['cmd'] == 'pluginSlotLoad').toList();
    expect(loads, hasLength(1));
    expect(loads.single['path'], path);
    expect(loads.single['id'], id);
  });

  test('重复的展开事件是幂等的（每次挂载都会预检一次）', () {
    final manager = PluginManager();
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));

    manager.onPluginProbeExpanded(path, expandedEntries(path, 5));
    expect(manager.plugins.length, 5);

    manager.onPluginProbeExpanded(path, expandedEntries(path, 5));
    expect(manager.plugins.length, 5, reason: '同一份结果不应被追加两次');
  });

  test('路径大小写与斜杠差异不影响替换（Windows 口径）', () {
    final manager = PluginManager();
    manager.onPluginScanned(
      1,
      jsonEncode([quickEntry(r'D:\Plugins\LSP\lsp-plugins-clap-win.clap')]),
    );

    // 宿主回传的路径常见为反斜杠 + 不同盘符大小写。
    manager.onPluginProbeExpanded(
      'd:/plugins/lsp/lsp-plugins-clap-win.clap',
      expandedEntries('D:/plugins/LSP/lsp-plugins-clap-win.clap', 3),
    );

    expect(manager.plugins.length, 3);
    expect(manager.plugins.any((p) => p.id.isEmpty), isFalse);
  });

  test('bundle 目录与内部二进制视为同一来源（VST3 形态）', () {
    final manager = PluginManager();
    const bundleDir = r'D:\plugins\Bundle.vst3';
    manager.onPluginScanned(1, jsonEncode([quickEntry(bundleDir)]));

    manager.onPluginProbeExpanded(
      r'D:\plugins\Bundle.vst3\Contents\x86_64-win\Bundle.vst3',
      expandedEntries(
        r'D:\plugins\Bundle.vst3\Contents\x86_64-win\Bundle.vst3',
        2,
      ),
    );

    expect(manager.plugins.length, 2, reason: 'bundle 目录层级的旧条目也要被替换，不能残留成第三条');
  });
}
