/*
 * plugin_cache_bundles_test.dart — 缓存必须保留一包多插件的全部条目（2026-12-07）
 *
 * 业主实测：LSP 的 .clap 展开成 198 项后，重启（或任何一次 saveCache）
 * 又变回单条，列表看不到包裹。
 *
 * 根因：缓存唯一键是 `<path>\0<format>`，而同包条目共享 path——落盘与
 * 读盘都会把 198 条压成 1 条。本测试钉住「缓存往返不丢包内条目」。
 */
import 'dart:convert';
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _entry(String path, String id, String name) => {
  'id': id,
  'name': name,
  'bundleName': 'lsp-plugins-clap-win',
  'vendor': 'LSP',
  'format': 'CLAP',
  'path': path,
  'is64Bit': true,
};

void main() {
  late Directory tempDir;
  const path = r'D:\plugins\lsp-plugins-clap-win.clap';

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('auradsp_cache_bundle');
    ConfigManager.baseDirOverride = tempDir.path;
    // 缓存要校验文件存在；建一个真的空文件占位即可（不做加载）。
    final f = File(path);
    try {
      f.createSync(recursive: true);
    } catch (_) {
      // 非 Windows 或权限受限：跳过磁盘存在性校验相关断言。
    }
  });

  tearDown(() {
    ConfigManager.baseDirOverride = null;
    tempDir.deleteSync(recursive: true);
  });

  test('saveCache 后同包 3 条全部保留（不被 path 去重压成 1 条）', () async {
    final manager = PluginManager();
    manager.onPluginScanned(
      3,
      jsonEncode([
        _entry(path, 'lsp.a', 'Plugin A'),
        _entry(path, 'lsp.b', 'Plugin B'),
        _entry(path, 'lsp.c', 'Plugin C'),
      ]),
    );
    await manager.saveCache();

    final cacheFile = File(
      '${tempDir.path}${Platform.pathSeparator}plugins'
      '${Platform.pathSeparator}plugin_cache.json',
    );
    expect(cacheFile.existsSync(), isTrue, reason: '缓存文件应已写出');

    final decoded = jsonDecode(await cacheFile.readAsString()) as Map;
    final list = (decoded['plugins'] as List).cast<Map>();
    final lsp = list
        .where((e) => (e['path'] as String).contains('lsp'))
        .toList();
    expect(lsp.length, 3, reason: '同包三条必须都进缓存');
    expect(
      lsp.map((e) => e['id']).toSet().length,
      3,
      reason: 'id 不同即不同条目，不能被合并',
    );
  });

  test('唯一键含 id：同 path 不同 id 视为不同条目', () {
    final a = PluginMetadata(
      id: 'lsp.a',
      name: 'A',
      format: PluginFormat.clap,
      path: path,
    );
    final b = PluginMetadata(
      id: 'lsp.b',
      name: 'B',
      format: PluginFormat.clap,
      path: path,
    );
    expect(pluginCacheKey(a), isNot(pluginCacheKey(b)));

    // 对照组：同 path 同 id 才是同一条。
    final a2 = PluginMetadata(
      id: 'lsp.a',
      name: 'A renamed',
      format: PluginFormat.clap,
      path: path,
    );
    expect(pluginCacheKey(a), pluginCacheKey(a2));
  });
}
