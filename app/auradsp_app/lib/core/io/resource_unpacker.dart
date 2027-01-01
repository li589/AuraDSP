// resource_unpacker.dart — 首启解包随 APK 内置的轻量资源包（Android M-A2 第一步）。
//
// 背景：桌面端资源以安装目录 `resources/` 形式存在，`BuiltinDirs` 读该目录下
// `builtin_dirs.json` 得到四类资源位置。Android 没有安装目录概念，只能把资源
// 打进 APK assets，首启解到应用私有目录 `<filesDir>/auradsp_resources`，再写
// 一份同格式登记文件，让 `BuiltinDirs` 无需感知平台差异即可命中。
//
// 职责切分：
// - 原生 `ResourceBridge`：只负责"把 zip 安全解到目标目录"（路径穿越/体积上限/
//   先解到 .tmp 再整体替换），不判定业务完整性；
// - 本文件：判定版本戳、调用原生解包、校验目录结构、写 `builtin_dirs.json`。
//   校验失败不写版本戳 → 下次启动自动重试，绝不把半包当成完整资源。
//
// 平台口径：不做 `Platform.is*` 判定。只有注入了 `builtinResourcesDir`
// （仅 Android 的 `AndroidAppStorage` 会注入）时才执行，桌面端天然跳过。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../platform/platform_profile.dart';
import '../error_sink.dart';

/// 资源包内容版本：随包资源发生变化时必须 +1，否则老设备不会重新解包。
/// 2：2026-12-07 core 包剔除桌面 CLAP 插件二进制（Android 不加载）。
/// 5：2027-01-01 第 9 轮口径——内置全量 MilkDrop/VDC/LiveProg 脚本 + 轻量卷积 IR。
const int kResourceBundleVersion = 5;

/// APK 内资源包路径。zip 放 `android/app/src/main/assets/resources/`（AGP
/// 直接打进 APK assets，不做 Flutter 全平台资产——否则桌面发行包白背
/// 11.7MB，review-83caf966 finding-9）。`context.assets.open` 的路径相对
/// APK assets 根，故不带 `assets/` 前缀。
const List<String> kResourcePackAssets = <String>[
  'resources/auradsp-resource-core.zip',
  'resources/auradsp-addon-headphone-ddc.zip',
];

/// 解包后必须存在的资源类别（与 `BuiltinDirs.kinds` 对齐，拿 core 包的实际结构定）。
const List<String> kResourceRequiredKinds = <String>[
  'convolver',
  'ddc',
  'liveprog',
  'plugins',
  'milkdrop',
];

const String kResourceStampFileName = '.bundle_version';
const String kResourceRegistryFileName = 'builtin_dirs.json';

enum ResourceUnpackStatus {
  /// 非 Android（未注入私有资源根），无需处理。
  skipped,

  /// 已有完整资源且版本一致。
  alreadyCurrent,

  /// 本次完成解包。
  unpacked,

  /// 解包或校验失败，已回退到"下次重试"状态。
  failed,
}

class ResourceUnpackResult {
  const ResourceUnpackResult(this.status, {this.rootDir, this.fileCount = 0, this.error});

  final ResourceUnpackStatus status;
  final String? rootDir;
  final int fileCount;
  final Object? error;

  bool get ok =>
      status == ResourceUnpackStatus.skipped ||
      status == ResourceUnpackStatus.alreadyCurrent ||
      status == ResourceUnpackStatus.unpacked;

  @override
  String toString() =>
      'ResourceUnpackResult($status, root=$rootDir, files=$fileCount, error=$error)';
}

/// 解包通道抽象：生产走 MethodChannel，测试注入假实现以便在无设备环境下验证。
abstract interface class ResourceUnpackChannel {
  Future<int> unpack(List<String> assets, String destDir);
}

final class MethodChannelResourceUnpacker implements ResourceUnpackChannel {
  const MethodChannelResourceUnpacker([this.channel = const MethodChannel('com.auradsp/resources')]);

  final MethodChannel channel;

  @override
  Future<int> unpack(List<String> assets, String destDir) async {
    final count = await channel.invokeMethod<int>('unpack', <String, Object?>{
      'assets': assets,
      'destDir': destDir,
    });
    return count ?? 0;
  }
}

class ResourceUnpacker {
  const ResourceUnpacker._();

  /// `builtin_dirs.json` 内容：`rel` 相对资源根的**父目录**（`BuiltinDirs` 的
  /// 解析口径是 `Directory(resRoot).parent` + rel），故带上资源根目录名。
  static String registryJsonFor(String rootDirName) {
    final dirs = <Map<String, String>>[
      for (final kind in kResourceRequiredKinds)
        <String, String>{'kind': kind, 'rel': '$rootDirName/$kind'},
    ];
    return const JsonEncoder.withIndent(' ').convert(<String, Object?>{
      'version': 1,
      'dirs': dirs,
    });
  }

  /// 返回缺失或为空的资源类别；空列表表示结构完整。
  static List<String> missingKinds(Directory root) {
    final missing = <String>[];
    for (final kind in kResourceRequiredKinds) {
      final dir = Directory('${root.path}${Platform.pathSeparator}$kind');
      if (!dir.existsSync()) {
        missing.add(kind);
        continue;
      }
      final hasFile = dir
          .listSync(recursive: true, followLinks: false)
          .any((e) => e is File);
      if (!hasFile) missing.add(kind);
    }
    return missing;
  }

  static File _stampFile(Directory root) =>
      File('${root.path}${Platform.pathSeparator}$kResourceStampFileName');

  static File _registryFile(Directory root) =>
      File('${root.path}${Platform.pathSeparator}$kResourceRegistryFileName');

  static bool _stampIsCurrent(Directory root) {
    try {
      final f = _stampFile(root);
      if (!f.existsSync()) return false;
      return f.readAsStringSync().trim() == '$kResourceBundleVersion';
    } catch (e, st) {
      swallow(e, st);
      return false;
    }
  }

  /// 幂等入口：已是最新则直接返回；否则解包 + 校验 + 写登记与版本戳。
  ///
  /// 失败不会抛给启动链（资源缺失只影响默认资源库，不影响 App 起得来），
  /// 但会清掉版本戳让下次启动重试。
  static Future<ResourceUnpackResult> ensureUnpacked({
    String? rootDir,
    ResourceUnpackChannel channel = const MethodChannelResourceUnpacker(),
    bool force = false,
  }) async {
    final rootPath = (rootDir ?? PlatformProfile.builtinResourcesDirOverride)?.trim();
    if (rootPath == null || rootPath.isEmpty) {
      return const ResourceUnpackResult(ResourceUnpackStatus.skipped);
    }
    final root = Directory(rootPath);
    try {
      if (!force && _stampIsCurrent(root) && missingKinds(root).isEmpty) {
        return ResourceUnpackResult(
          ResourceUnpackStatus.alreadyCurrent,
          rootDir: rootPath,
        );
      }

      final count = await channel.unpack(kResourcePackAssets, rootPath);
      final missing = missingKinds(root);
      if (missing.isNotEmpty) {
        // 结构不完整：不写版本戳，下次启动重解。
        // 原生解包是"整体替换目录"，版本戳通常已随旧目录消失，故必须判存在再删，
        // 否则 deleteSync 会抛 PathNotFoundException 把真实原因（缺哪类资源）吞掉。
        final stamp = _stampFile(root);
        if (stamp.existsSync()) stamp.deleteSync();
        return ResourceUnpackResult(
          ResourceUnpackStatus.failed,
          rootDir: rootPath,
          fileCount: count,
          error: 'missing resource kinds: ${missing.join(',')}',
        );
      }

      final rootName = root.uri.pathSegments
          .where((s) => s.isNotEmpty)
          .last;
      final registry = _registryFile(root);
      registry.writeAsStringSync(registryJsonFor(rootName), flush: true);
      _stampFile(root).writeAsStringSync('$kResourceBundleVersion', flush: true);

      return ResourceUnpackResult(
        ResourceUnpackStatus.unpacked,
        rootDir: rootPath,
        fileCount: count,
      );
    } catch (e, st) {
      swallow(e, st);
      try {
        final stamp = _stampFile(root);
        if (stamp.existsSync()) stamp.deleteSync();
      } catch (e2, st2) {
        swallow(e2, st2);
      }
      return ResourceUnpackResult(
        ResourceUnpackStatus.failed,
        rootDir: rootPath,
        error: e,
      );
    }
  }
}
