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
import 'dart:ffi';
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// 假引擎的 `auradsp_plugin_probe`，严格按 plugin_abi.cpp 的实现口径：
/// 容量够则写入 JSON（含 NUL）、err 置空串，回 1；不够则 err 写
/// `buffer-too-small` 回 0。成功路径也必须给 err 落终止符——调用方先读
/// err 再判 rc，引擎正是这么保证的（`err_out[0] = '\0'`）。
PluginProbeFn _fakeProbe(
  String json, {
  List<int>? caps,
  List<String>? paths,
}) =>
    (h, path, out, outCap, err, errCap) {
      caps?.add(outCap);
      paths?.add(path.toDartString());
      final bytes = utf8.encode(json);
      if (bytes.length + 1 > outCap) {
        _writeCStr(err, errCap, 'buffer-too-small');
        return 0;
      }
      _writeCStr(out, outCap, json);
      _writeCStr(err, errCap, '');
      return 1;
    };

/// 假引擎恒回某个失败原因（不写 out）。
PluginProbeFn _failingProbe(String reason, {List<int>? caps}) =>
    (h, path, out, outCap, err, errCap) {
      caps?.add(outCap);
      _writeCStr(err, errCap, reason);
      return 0;
    };

void _writeCStr(Pointer<Uint8> p, int cap, String s) {
  final bytes = utf8.encode(s);
  expect(bytes.length + 1, lessThanOrEqualTo(cap),
      reason: '测试桩自身越界：写入长度超过缓冲容量');
  p.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
}

/// 给每条包内条目塞一段长描述，把 JSON 顶到指定量级（纯 ASCII，字符数 = 字节数）。
String _padJson(List<Map<String, dynamic>> entries, int pad) {
  for (final e in entries) {
    e['description'] = 'x' * pad;
  }
  return jsonEncode(entries);
}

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

  // ---- TST2-21：预检扩容真根因与展开边界 ----
  // 根因（文件头）是「固定 64 KiB 预检缓冲 + 引擎回 buffer-too-small」，
  // 修法是按需扩容。阶梯此前只有下面的函数体守卫（钉字样），因为
  // AuraDspLib 是 final class、构造器私有、pluginProbe 为 late FFI 字段，
  // 注入不了假引擎。现把阶梯本体拆成 probePluginWith（探针函数作参，
  // probePluginPath 只是薄封装），后半段用假引擎按引擎契约真跑阶梯。
  test('预检缓冲按需扩容阶梯在位（64KiB 起步、4 倍重试、4MiB 上限）', () {
    final body = extractBodyAfter(
        readRepoSource('lib/engine/audio_isolate.dart'),
        'probePluginWith(');
    expect(body, contains('var outCap = 64 * 1024;'));
    expect(body, contains("err == 'buffer-too-small'"));
    expect(body, contains('outCap *= 4;'));
    expect(body, contains('const maxCap = 4 * 1024 * 1024;'));
    expect(body, contains('outCap < maxCap'),
        reason: '超上限必须放弃重试而不是无限扩容');
  });

  group('TST2-21 扩容阶梯（行为级，假引擎按引擎契约回 buffer-too-small）', () {
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    const k64k = 64 * 1024;
    const k256k = 256 * 1024;
    const k1m = 1024 * 1024;
    const k4m = 4 * 1024 * 1024;

    test('64 KiB 装得下：一次成功，不重试', () {
      final caps = <int>[];
      final r = probePluginWith(_fakeProbe(_padJson(expandedEntries(path, 8), 64), caps: caps), nullptr, path);
      expect(r.ok, isTrue, reason: r.err);
      expect(r.plugins.length, 8);
      expect(caps, [k64k]);
    });

    test('业主实测形态：约 122 KiB → 扩到 256 KiB 成功，198 条完整解码', () {
      final json = _padJson(expandedEntries(path, 198), 512);
      expect(json.length, greaterThan(k64k), reason: '前置条件：必须真超旧固定缓冲');
      expect(json.length, lessThanOrEqualTo(k256k), reason: '前置条件：一档就该装下');
      final caps = <int>[];
      final paths = <String>[];
      final r = probePluginWith(_fakeProbe(json, caps: caps, paths: paths), nullptr, path);
      expect(r.ok, isTrue, reason: r.err);
      expect(r.plugins.length, 198, reason: '扩容后必须整包拿到，不能截断');
      expect((r.plugins.first as Map)['id'], 'in.lsp-plug.plugin_0');
      expect((r.plugins.last as Map)['id'], 'in.lsp-plug.plugin_197');
      expect(caps, [k64k, k256k], reason: '64KiB 起步、4 倍一档');
      expect(paths, everyElement(path), reason: '重试必须带同一个 path');
    });

    test('超过 256 KiB：继续按 4 倍阶梯扩到 1 MiB', () {
      final json = _padJson(expandedEntries(path, 900), 512);
      expect(json.length, greaterThan(k256k));
      expect(json.length, lessThanOrEqualTo(k1m));
      final caps = <int>[];
      final r = probePluginWith(_fakeProbe(json, caps: caps), nullptr, path);
      expect(r.ok, isTrue, reason: r.err);
      expect(r.plugins.length, 900);
      expect(caps, [k64k, k256k, k1m]);
    });

    test('恰好装进 4 MiB 上限：最后一档成功', () {
      // JSON 字节数 + NUL == maxCap（`[` `"` x… `"` `]` 共占 4 个字符）：
      // 上限档本身必须被允许。
      final json = '[${'"${'x' * (k4m - 5)}"'}]';
      expect(utf8.encode(json).length + 1, k4m);
      final caps = <int>[];
      final r = probePluginWith(_fakeProbe(json, caps: caps), nullptr, path);
      expect(r.ok, isTrue, reason: r.err);
      expect(caps, [k64k, k256k, k1m, k4m]);
    });

    test('超过 4 MiB 上限：如实放弃，4 次调用后返回，不无限扩容', () {
      final json = _padJson(expandedEntries(path, 1000), 8192);
      expect(json.length, greaterThan(k4m), reason: '前置条件：必须真超上限');
      final caps = <int>[];
      final r = probePluginWith(_fakeProbe(json, caps: caps), nullptr, path);
      expect(r.ok, isFalse);
      expect(r.err, 'buffer-too-small');
      expect(r.plugins, isEmpty);
      expect(caps, [k64k, k256k, k1m, k4m],
          reason: '到顶即止：不得再申请 16 MiB');
    });

    test('引擎报其它失败（host-crashed）：原样透传，不触发扩容重试', () {
      final caps = <int>[];
      final r = probePluginWith(_failingProbe('host-crashed', caps: caps), nullptr, path);
      expect(r.ok, isFalse);
      expect(r.err, 'host-crashed',
          reason: '调用方据 host-crashed 登记隔离名单，文案不得被改写');
      expect(caps, [k64k], reason: '非容量问题不得重试');
    });

    test('回 1 但 JSON 畸形：降级为失败，不抛出、不吞成空展开', () {
      final r = probePluginWith(_fakeProbe('[{"id": "in.lsp.plug.a",'), nullptr, path);
      expect(r.ok, isFalse, reason: '畸形载荷不得当成功');
      expect(r.plugins, isEmpty);
      expect(r.err, startsWith('probe-exception:'));
    });

    test('回 1 但不是数组：算成功、零条展开（调用方按「无展开」继续加载）', () {
      final r = probePluginWith(_fakeProbe('{"plugins": []}'), nullptr, path);
      expect(r.ok, isTrue, reason: r.err);
      expect(r.plugins, isEmpty);
    });
  });

  test('大 JSON 展开结果（>64 KiB）完整消费不截断', () {
    final manager = PluginManager();
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));
    // 每条塞长描述把总 JSON 顶过旧 64 KiB 固定缓冲（LSP 实测约 122 KiB）。
    final entries = expandedEntries(path, 198);
    for (final e in entries) {
      e['description'] = 'x' * 512;
    }
    expect(jsonEncode(entries).length, greaterThan(64 * 1024),
        reason: '前置条件：展开 JSON 必须真的超过旧固定缓冲');
    manager.onPluginProbeExpanded(path, entries);
    expect(manager.plugins.length, 198);
    expect(manager.plugins.map((p) => p.id).toSet().length, 198);
  });

  test('空展开/非列表/畸形条目不破坏现有列表', () {
    final manager = PluginManager();
    const path = r'D:\plugins\a.clap';
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));
    expect(manager.plugins.length, 1);

    manager.onPluginProbeExpanded(path, const []);
    expect(manager.plugins.length, 1, reason: '空展开不得清空列表');
    manager.onPluginProbeExpanded(path, 'not-a-list');
    expect(manager.plugins.length, 1, reason: '非列表载荷应被拒绝');
    manager.onPluginProbeExpanded(path, const [
      'junk',
      42,
      {'id': 123}, // id 类型错误：fromJson 抛错应被单条吞掉
    ]);
    expect(manager.plugins.length, 1,
        reason: '全部畸形时不得用空结果替换现有条目');
    expect(manager.plugins.first.id, isEmpty);
  });

  test('loadedId 不在展开结果中：插槽元数据保持原样', () {
    final manager = PluginManager();
    const path = r'D:\plugins\lsp-plugins-clap-win.clap';
    manager.onPluginScanned(1, jsonEncode([quickEntry(path)]));
    final slotStatus = PluginHostStatus.fromJson({
      'hasActive': true,
      'plugin': quickEntry(path),
    });
    manager.onPluginSlotStatus(0, jsonEncode(slotStatus.toJson()), 3);

    manager.onPluginProbeExpanded(path, expandedEntries(path, 3),
        loadedId: 'in.lsp-plug.does-not-exist');
    expect(manager.plugins.length, 3);
    expect(manager.getSlotPlugin(0)!.id, isEmpty,
        reason: 'loadedId 无匹配时不得把插槽改写成任意一条');
  });

  test('bundle 前缀误匹配：同名前缀的兄弟路径不被替换', () {
    final manager = PluginManager();
    manager.onPluginScanned(
      1,
      jsonEncode([
        quickEntry(r'D:\plugins\Bundle.vst3.backup'),
        quickEntry(r'D:\plugins\Bundle.vst3'),
      ]),
    );
    expect(manager.plugins.length, 2);

    manager.onPluginProbeExpanded(
      r'D:\plugins\Bundle.vst3\Contents\x86_64-win\Bundle.vst3',
      expandedEntries(
          r'D:\plugins\Bundle.vst3\Contents\x86_64-win\Bundle.vst3', 2),
    );
    // Bundle.vst3 目录条目被展开的 2 条替换，.backup 兄弟条目保留。
    expect(manager.plugins.length, 3);
    expect(
        manager.plugins.any((p) => p.path.endsWith('Bundle.vst3.backup')),
        isTrue,
        reason: '前缀相同但非父子关系的路径不得被误判同源');
  });
}
