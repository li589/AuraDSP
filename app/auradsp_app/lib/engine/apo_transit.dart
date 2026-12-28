// apo_transit.dart — APO 文件中转（资源计划 Part C / P4；设计
// 骨架 = APO 计划书 Part III，2026-11-10 定稿、2026-11-12 业主
// 裁定沿用中转根）。
//
// 问题：audiodg 以 LocalService 身份运行，读不到用户任意选址
// 的 IR/VDC 文件（用户目录 ACL 无 LocalService 读权，第十轮已
// 实证）。解法：文件被引用时按内容哈希复制进中转根
// %ProgramData%\AuraDSP\apo-assets\（LocalService 可读），参数
// 通道只传中转路径；引擎侧（ApoEngineHost）围栏校验路径必须
// 在中转根下，防任意路径下发。UI 始终显示原始路径（业主 Q3
// 裁定：界面保留现状，内部处理走副本）。
//
// 本类只被 APO 参数发布者（audio_isolate_apo）使用：非 APO 模
// 式的引擎在 App 进程内、直接读原路径，永不经此。文件中转失败
// 吞错并留日志，发布者写空路径（引擎卸载该文件）；插件中转则返回
// 带原因的结构化失败，经现有槽位终态事件呈现，绝不假装可用。

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../platform/platform_profile.dart';
import '../platform/windows_system_factory.dart';
import 'debug_log.dart';

final class ApoFileTransitResult {
  const ApoFileTransitResult({
    this.path,
    this.errorMessage,
    this.rootPrepared = false,
    this.sourceSize,
    this.sourceModifiedUs,
    this.sourceChangedUs,
  });

  final String? path;
  final String? errorMessage;
  final bool rootPrepared;
  final int? sourceSize;
  final int? sourceModifiedUs;
  final int? sourceChangedUs;
}

final class ApoPluginTransitResult {
  const ApoPluginTransitResult({this.path, this.errorMessage});

  final String? path;
  final String? errorMessage;
}

final class _BundleManifest {
  const _BundleManifest(this.files, this.directories);

  final Map<String, String> files;
  final Set<String> directories;

  int get fileCount => files.length;

  bool matches(_BundleManifest other) {
    if (fileCount != other.fileCount) return false;
    if (directories.length != other.directories.length) return false;
    if (!directories.containsAll(other.directories)) return false;
    for (final entry in files.entries) {
      if (other.files[entry.key] != entry.value) return false;
    }
    return true;
  }
}

abstract final class ApoTransit {
  static bool _rootReady = false;

  /// 已落盘副本的 mtime 账本（RV22-APP-06）：键为中转目标路径，值为
  /// 上次校验通过时目标的 mtime（微秒）。缓存命中时先验 size，mtime
  /// 与账本不符（被覆写/截断后恢复等）再重验内容哈希——只验存在性会
  /// 让坏副本长期命中。残余：同尺寸覆写且 mtime 被精确恢复到账本值
  /// 时不可检出（与源 stamp 同口径）。
  static final Map<String, int> _copiedMtimeUs = {};
  static final Map<String, Future<void>> _publicationTails = {};
  static final Random _nonceRandom = Random.secure();
  static int _nonceCounter = 0;

  /// 中转根：%ProgramData%\AuraDSP\apo-assets（ProgramData 环境
  /// 变量缺失时回退到固定盘符口径）。
  static String get root {
    final pd = Platform.environment['ProgramData'] ?? r'C:\ProgramData';
    return '$pd${Platform.pathSeparator}AuraDSP'
        '${Platform.pathSeparator}apo-assets';
  }

  static bool isTransitPath(String path, {String? rootOverride}) {
    final norm = path.replaceAll('/', r'\').toLowerCase();
    // A ".." segment would resolve outside the root while passing
    // the prefix test; the host fence canonicalizes, this side
    // rejects outright so such a path is re-copied, not trusted.
    if (norm.split(r'\').contains('..')) return false;
    final r = (rootOverride ?? root).replaceAll('/', r'\').toLowerCase();
    if (norm != r && !norm.startsWith('$r\\')) return false;
    // 词法命中不等于可用：副本被删/被换成目录或链接时不得继续发布悬空路径。
    return FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.file;
  }

  /// 中转文件名中的内容哈希（`<64 hex>[.ext]`），非哈希名返回 null。
  static String? _hashStem(String path) {
    final name = path.replaceAll('/', r'\').split(r'\').last;
    final match = RegExp(r'^([0-9a-f]{64})(?:\.|$)').firstMatch(name);
    return match?.group(1);
  }

  static void _recordCopied(String dest) {
    try {
      _copiedMtimeUs[dest] =
          File(dest).statSync().modified.microsecondsSinceEpoch;
    } catch (e) {
      // swallow: stat 失败时删除 mtime 账本，后续按重验哈希处理
      _copiedMtimeUs.remove(dest);
    }
  }

  /// 校验中转副本仍可信（RV22-APP-06）：普通文件 + 文件名是内容哈希 +
  /// （给了 [expectedSize] 时）size 相符 + mtime 未变或重验哈希相符。
  /// 校验通过时刷新 mtime 账本；不通过时清账，调用方应重新中转自愈。
  static bool verifyTransitCopy(
    String path, {
    String? rootOverride,
    int? expectedSize,
  }) {
    if (!isTransitPath(path, rootOverride: rootOverride)) return false;
    final stem = _hashStem(path);
    if (stem == null) return false;
    try {
      final st = File(path).statSync();
      if (expectedSize != null && st.size != expectedSize) {
        _copiedMtimeUs.remove(path);
        return false;
      }
      final mtimeUs = st.modified.microsecondsSinceEpoch;
      if (_copiedMtimeUs[path] == mtimeUs) return true;
      // mtime 变化或无账本：重验哈希（大小闸先行，防把任意大文件读进内存）。
      if (st.size > maxFileEffectBytes) {
        _copiedMtimeUs.remove(path);
        return false;
      }
      final actual = sha256.convert(File(path).readAsBytesSync()).toString();
      if (actual != stem) {
        _copiedMtimeUs.remove(path);
        return false;
      }
      _copiedMtimeUs[path] = mtimeUs;
      return true;
    } catch (e) {
      // swallow: 副本 stat/读哈希失败视为不可信，清账并返回 false
      _copiedMtimeUs.remove(path);
      return false;
    }
  }

  /// 源已在中转根内时是否可直通（RV22-APP-06）：文件名必须等于内容
  /// 哈希且不超大小闸，否则走正常复制落到哈希名（冒充副本不直通）。
  static bool _isVerifiedInRootSource(
    String source, {
    String? rootOverride,
    required int maxBytes,
  }) {
    if (!isTransitPath(source, rootOverride: rootOverride)) return false;
    final stem = _hashStem(source);
    if (stem == null) return false;
    try {
      final st = File(source).statSync();
      if (st.size > maxBytes) return false;
      final mtimeUs = st.modified.microsecondsSinceEpoch;
      if (_copiedMtimeUs[source] == mtimeUs) return true;
      final actual =
          sha256.convert(File(source).readAsBytesSync()).toString();
      if (actual != stem) return false;
      _copiedMtimeUs[source] = mtimeUs;
      return true;
    } catch (e) {
      // swallow: 源 stat/读哈希失败视为不可验证，返回 false
      return false;
    }
  }

  /// 文件效果源的身份戳：用于缓存命中前判断同路径文件是否被覆盖/删除。
  /// 只接受普通文件（与 transit 源围栏一致），stat 失败返回 null。
  static ({int size, int modifiedUs, int changedUs})? sourceStamp(String path) {
    if (path.isEmpty) return null;
    try {
      // RV22-APP-14：symlink 源解析到真实文件再取戳（与中转入口同口径），
      // 否则链接路径的 IR 恒无戳、缓存永不命中且复制后判「源变化」。
      final resolved = _resolveSourceFile(path);
      if (resolved == null) return null;
      final st = File(resolved).statSync();
      return (
        size: st.size,
        modifiedUs: st.modified.microsecondsSinceEpoch,
        changedUs: st.changed.microsecondsSinceEpoch,
      );
    } catch (e) {
      // swallow: 源路径不存在/断链/无权限时无身份戳，返回 null
      return null;
    }
  }

  /// 文件效果（IR/DDC）中转源大小硬上限。中转发生在音频 isolate 的
  /// 控制路径上，必须在读取前闸住；引擎侧还有 gate.maxFileMb，但会话
  /// 可绕过 UI 的文件闸门直接给任意路径。
  static const int maxFileEffectBytes = 64 * 1024 * 1024;

  /// 只保留允许的扩展名；目录名里的点、`..`、路径分隔符不得进入目标名。
  static const Set<String> _allowedEffectExtensions = {
    '.irs',
    '.wav',
    '.flac',
    '.vdc',
  };

  static String _safeEffectExtension(String source) {
    final name = source.replaceAll('\\', '/').split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return '';
    final ext = name.substring(dot).toLowerCase();
    return _allowedEffectExtensions.contains(ext) ? ext : '';
  }

  /// RV22-APP-14：源路径解析——普通文件原样；symlink 解析到真实
  /// 文件（真实目标仍须是普通文件）；其余（目录/不存在/断链）null。
  /// 解析后走与普通源完全相同的大小/扩展名/哈希围栏，不放宽。
  static String? _resolveSourceFile(String source) {
    try {
      final type = FileSystemEntity.typeSync(source, followLinks: false);
      if (type == FileSystemEntityType.file) return source;
      if (type != FileSystemEntityType.link) return null;
      final real = File(source).resolveSymbolicLinksSync();
      return FileSystemEntity.typeSync(real, followLinks: false) ==
              FileSystemEntityType.file
          ? real
          : null;
    } catch (e) {
      // swallow: 路径不可解析或断链时视为无有效源，返回 null
      return null;
    }
  }

  /// RV22-APP-14：有界读——最多读 maxBytes+1 字节，源在 stat 后
  /// 增长也破不了上限（整读无复验的 TOCTOU）；超限返回 null。
  static List<int>? _readBoundedSync(String path, int maxBytes) {
    final raf = File(path).openSync();
    try {
      final length = raf.lengthSync();
      if (length > maxBytes) return null;
      final bytes = raf.readSync(length);
      // 读期间又增长：再探一字节，仍有数据即超限/已变化，拒收。
      if (raf.readSync(1).isNotEmpty) return null;
      return bytes;
    } finally {
      raf.closeSync();
    }
  }

  /// 目标必须仍在同一中转根下（扩展名已白名单，作为第二道防线）。
  static bool _isUnderRoot(String root, String target) {
    String norm(String p) {
      var s = p.replaceAll('\\', '/');
      if (!s.endsWith('/')) s = '$s/';
      return s.toLowerCase();
    }

    return norm(target).startsWith(norm(root));
  }

  /// 确保中转根存在且 LocalService 可读：目录创建走当前用户
  /// 身份（ProgramData 下用户可建目录）；ACL 授予走平台层端口
  /// （WindowsSystemPort.grantDirReadToLocalService——icacls 按
  /// SID 授予，语言无关；第十八轮 CI 附带项：原先在此直连进程
  /// 调用触 F9/F10 平台隔离门，收回平台层。本类运行于音频隔
  /// 离体、无 AppModel 装配，经端口工厂 createWindowsSystemPort
  /// 取实现，与隔离体直调 createAudioOut 工厂同例。）每进程只做一次。
  static bool _ensureRoot(
    String? rootOverride, {
    bool rootPrepared = false,
    bool log = true,
  }) {
    if (rootOverride == null && _rootReady) return true;
    try {
      final target = rootOverride ?? root;
      final d = Directory(target);
      final existed = d.existsSync();
      if (!existed) d.createSync(recursive: true);
      if (rootOverride == null && (!rootPrepared || !existed)) {
        if (!createWindowsSystemPort().grantDirReadToLocalService(target)) {
          if (log) dbgLog('apo transit: LocalService read grant failed: $target');
          return false;
        }
      }
      if (rootOverride == null) _rootReady = true;
      // Isolated tests use rootOverride and must never grant a real ACL.
      return true;
    } catch (e) {
      if (rootOverride == null) _rootReady = false;
      if (log) dbgLog('apo transit: root prepare failed: $e');
      return false;
    }
  }

  static const String pluginUnsupportedMessage = '当前版本不支持在系统 APO 内加载第三方插件';

  /// APO 插件入口失败关闭：空路径仍用于显式卸载；任何非空插件路径
  /// 都返回带明确原因的失败结果，让现有槽位终态事件把“不支持”传给
  /// 状态消费方。不得复制后再返回路径，把生产宿主禁止的能力伪装成可用。
  static Future<ApoPluginTransitResult> transitPluginPathForAsync(
    String source,
  ) {
    if (source.isEmpty) {
      return Future.value(ApoPluginTransitResult(path: source));
    }
    dbgLog('apo transit: $pluginUnsupportedMessage: $source');
    return Future.value(
      const ApoPluginTransitResult(errorMessage: pluginUnsupportedMessage),
    );
  }

  static String _newNonce() {
    final random = List<int>.generate(
      16,
      (_) => _nonceRandom.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${DateTime.now().microsecondsSinceEpoch}-'
        '${_nonceCounter++}-$random';
  }

  static String _uniqueSiblingPath(String destinationPath) {
    while (true) {
      final candidate = '$destinationPath.tmp-${_newNonce()}';
      if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
        return candidate;
      }
    }
  }

  static String _publicationKey(String path) => PlatformProfile.os == 'windows'
      ? path.replaceAll('/', r'\').toLowerCase()
      : path;

  /// Serializes the check-and-commit section for one destination in this
  /// isolate. Temp writes remain independent and use unique sibling paths.
  static Future<void> _serializePublication(
    String destinationPath,
    Future<void> Function() publish,
  ) {
    final key = _publicationKey(destinationPath);
    final previous = _publicationTails[key] ?? Future<void>.value();
    final done = Completer<void>();
    _publicationTails[key] = done.future;
    return () async {
      try {
        await previous;
        await publish();
      } finally {
        done.complete();
        if (identical(_publicationTails[key], done.future)) {
          _publicationTails.remove(key);
        }
      }
    }();
  }

  static String _hashFromDestination(FileSystemEntity destination) {
    final name = destination.path.replaceAll('/', r'\').split(r'\').last;
    if (!RegExp(r'^[0-9a-f]{64}(?:\.|$)').hasMatch(name)) {
      throw ArgumentError.value(
        destination.path,
        'destination',
        'not a hash path',
      );
    }
    return name.substring(0, 64);
  }

  static Future<void> _deleteTempFile(File temp) async {
    try {
      if (await temp.exists()) await temp.delete();
    } catch (e) {
      dbgLog('apo transit: temp cleanup failed for ${temp.path}: $e');
    }
  }

  static Future<void> _deleteTempBundle(Directory temp) async {
    try {
      if (await temp.exists()) await temp.delete(recursive: true);
    } catch (e) {
      dbgLog('apo transit: temp bundle cleanup failed for ${temp.path}: $e');
    }
  }

  /// The temp file must already be flushed by the caller. The hash path is
  /// derived from [destination]; publication happens only after the temp bytes
  /// match it. File.rename provides replace-existing-file semantics on Windows
  /// and atomic same-volume rename on POSIX.
  static Future<void> _atomicWriteFile(File temp, File destination) {
    return _serializePublication(destination.path, () async {
      try {
        final expectedHash = _hashFromDestination(destination);
        final actualHash = sha256.convert(await temp.readAsBytes()).toString();
        if (actualHash != expectedHash) {
          throw StateError('APO transit temp hash mismatch: ${temp.path}');
        }
        if (await destination.exists()) {
          final existingHash = sha256
              .convert(await destination.readAsBytes())
              .toString();
          if (existingHash == expectedHash) {
            await _deleteTempFile(temp);
            return;
          }
        }
        await temp.rename(destination.path);
      } catch (e) {
        await _deleteTempFile(temp);
        rethrow;
      }
    });
  }

  static void _atomicWriteFileSync(
    File temp,
    File destination, {
    bool log = true,
  }) {
    try {
      final key = _publicationKey(destination.path);
      if (_publicationTails.containsKey(key)) {
        throw StateError(
          'APO transit async publication pending for destination: '
          '${destination.path}',
        );
      }
      final expectedHash = _hashFromDestination(destination);
      final actualHash = sha256.convert(temp.readAsBytesSync()).toString();
      if (actualHash != expectedHash) {
        throw StateError('APO transit temp hash mismatch: ${temp.path}');
      }
      if (destination.existsSync()) {
        final existingHash = sha256
            .convert(destination.readAsBytesSync())
            .toString();
        if (existingHash == expectedHash) {
          _deleteTempFileSync(temp, log: log);
          return;
        }
      }
      temp.renameSync(destination.path);
    } catch (e) {
      _deleteTempFileSync(temp, log: log);
      rethrow;
    }
  }

  static void _deleteTempFileSync(File temp, {bool log = true}) {
    try {
      if (temp.existsSync()) temp.deleteSync();
    } catch (e) {
      if (log) dbgLog('apo transit: temp cleanup failed for ${temp.path}: $e');
    }
  }

  static String _relativeBundlePath(Directory root, FileSystemEntity entity) {
    final rootPath = root.absolute.path.replaceAll('/', r'\');
    final prefix = rootPath.endsWith(r'\') ? rootPath : rootPath + r'\';
    final entityPath = entity.absolute.path.replaceAll('/', r'\');
    if (!entityPath.startsWith(prefix)) {
      throw FileSystemException(
        'Bundle entry escaped source root',
        entity.path,
      );
    }
    final relative = entityPath.substring(prefix.length).replaceAll(r'\', '/');
    if (relative.isEmpty ||
        relative.split('/').any((part) => part.isEmpty || part == '..')) {
      throw FileSystemException('Invalid bundle relative path', entity.path);
    }
    return relative;
  }

  static String _bundlePath(Directory root, String relative) {
    final parts = relative.split('/');
    if (parts.any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw ArgumentError.value(relative, 'relative', 'unsafe bundle path');
    }
    return '${root.path}${Platform.pathSeparator}'
        '${parts.join(Platform.pathSeparator)}';
  }

  static Future<_BundleManifest> _bundleManifest(Directory directory) async {
    final files = <String, String>{};
    final directories = <String>{};
    await for (final entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      final relative = _relativeBundlePath(directory, entity);
      if (entity is File) {
        files[relative] = sha256.convert(await entity.readAsBytes()).toString();
      } else if (entity is Directory) {
        directories.add(relative);
      } else {
        throw FileSystemException('Unsupported bundle entry', entity.path);
      }
    }
    return _BundleManifest(files, directories);
  }

  static String? _findBundleModule(_BundleManifest manifest) {
    final String extension;
    final String preferredDirectory;
    final os = PlatformProfile.os;
    if (os == 'windows') {
      extension = '.vst3';
      preferredDirectory = 'contents/x86_64-win/';
    } else if (os == 'linux') {
      extension = '.so';
      preferredDirectory = 'contents/x86_64-linux/';
    } else if (os == 'macos') {
      extension = '.dylib';
      preferredDirectory = 'contents/macos/';
    } else {
      return null;
    }

    final paths = manifest.files.keys.toList()..sort();
    String? preferred;
    String? platformModule;
    for (final path in paths) {
      final lower = path.toLowerCase();
      if (!lower.endsWith(extension)) continue;
      platformModule ??= path;
      if (lower.startsWith(preferredDirectory) &&
          !lower.substring(preferredDirectory.length).contains('/')) {
        preferred ??= path;
      }
    }
    // Sorted fallback is deterministic, but an unrelated resource file is
    // never a substitute for a recognized platform module.
    return preferred ?? platformModule;
  }

  static Future<void> _copyBundleTree(
    Directory source,
    Directory temp,
    _BundleManifest manifest,
  ) async {
    final directories = manifest.directories.toList()
      ..sort((a, b) => a.split('/').length.compareTo(b.split('/').length));
    for (final relative in directories) {
      await Directory(_bundlePath(temp, relative)).create(recursive: true);
    }
    for (final entry in manifest.files.entries) {
      await File(_bundlePath(temp, entry.key)).writeAsBytes(
        await File(_bundlePath(source, entry.key)).readAsBytes(),
        flush: true,
      );
    }
  }

  static Future<void> _atomicPublishBundle(
    Directory temp,
    Directory destination,
  ) {
    return _serializePublication(destination.path, () async {
      try {
        final expectedHash = _hashFromDestination(destination);
        final manifest = await _bundleManifest(temp);
        final module = _findBundleModule(manifest);
        if (module == null) {
          throw StateError(
            'APO transit bundle has no main module: ${temp.path}',
          );
        }
        if (manifest.files[module] != expectedHash) {
          throw StateError(
            'APO transit bundle module hash mismatch: ${temp.path}',
          );
        }
        if (await destination.exists()) {
          final existing = await _bundleManifest(destination);
          if (!existing.matches(manifest)) {
            throw StateError(
              'APO transit bundle manifest mismatch: ${destination.path}',
            );
          }
          await _deleteTempBundle(temp);
          return;
        }
        await temp.rename(destination.path);
      } catch (e) {
        await _deleteTempBundle(temp);
        rethrow;
      }
    });
  }

  /// [transitPathFor] 的异步孪生（文件效果中转，与同步版共用同一份
  /// 已复制缓存）。[rootOverride] 仅供隔离测试，不授予真实根 ACL。
  static Future<String?> transitPathForAsync(
    String source, {
    String? rootOverride,
    int maxBytes = maxFileEffectBytes,
  }) async {
    try {
      if (source.isEmpty) return source;
      if (!_ensureRoot(rootOverride)) return null;
      if (_isVerifiedInRootSource(
        source,
        rootOverride: rootOverride,
        maxBytes: maxBytes,
      )) {
        return source;
      }
      final resolved = _resolveSourceFile(source);
      if (resolved == null) {
        dbgLog('apo transit: source is not a regular file: $source');
        return null;
      }
      final ext = _safeEffectExtension(source).isNotEmpty
          ? _safeEffectExtension(source)
          : _safeEffectExtension(resolved);
      if (ext.isEmpty) {
        // RV22-APP-14：未知扩展名不再剥除后假装成功——引擎按扩展名
        // 识别，剥除只会让失败原因不明。结构化拒绝并留真因日志。
        dbgLog('apo transit: unsupported file extension: $source');
        return null;
      }
      final size = File(resolved).statSync().size;
      if (size > maxBytes) {
        dbgLog(
          'apo transit: source too large ($size > $maxBytes): $source',
        );
        return null;
      }
      _ensureRoot(rootOverride);
      final bytes = _readBoundedSync(resolved, maxBytes);
      if (bytes == null) {
        dbgLog('apo transit: source grew past limit while reading: $source');
        return null;
      }
      final hash = sha256.convert(bytes).toString();
      final dest =
          '${rootOverride ?? root}'
          '${Platform.pathSeparator}$hash$ext';
      final rootPath = rootOverride ?? root;
      if (!_isUnderRoot(rootPath, dest)) {
        dbgLog('apo transit: refused destination outside root: $dest');
        return null;
      }
      if (_copiedMtimeUs.containsKey(dest) &&
          verifyTransitCopy(
            dest,
            rootOverride: rootOverride,
            expectedSize: bytes.length,
          )) {
        return dest;
      }
      final df = File(dest);
      final temp = File(_uniqueSiblingPath(dest));
      try {
        await temp.writeAsBytes(bytes, flush: true);
        await _atomicWriteFile(temp, df);
      } catch (e, st) {
        await _deleteTempFile(temp);
        Error.throwWithStackTrace(e, st);
      }
      _recordCopied(dest);
      dbgLog('apo transit: copied $source -> $dest (${bytes.length} B)');
      return dest;
    } catch (e) {
      dbgLog('apo transit: copy failed for $source: $e');
      return null;
    }
  }

  /// Generic VST3 bundle staging primitive. The production plugin entry remains
  /// fail-closed in [transitPluginPathForAsync]; this method does not publish a
  /// plugin path to the engine by itself.
  static Future<String?> transitBundlePathForAsync(
    String source, {
    String? rootOverride,
  }) async {
    try {
      final dir = Directory(source);
      if (!await dir.exists()) return null;
      _ensureRoot(rootOverride);
      final sourceManifest = await _bundleManifest(dir);
      final module = _findBundleModule(sourceManifest);
      if (module == null) {
        dbgLog('apo transit: plugin bundle empty: $source');
        return null;
      }
      final hash = sourceManifest.files[module]!;
      final dest =
          '${rootOverride ?? root}'
          '${Platform.pathSeparator}$hash.vst3';
      final destination = Directory(dest);
      final temp = Directory(_uniqueSiblingPath(dest));
      try {
        await temp.create(recursive: true);
        await _copyBundleTree(dir, temp, sourceManifest);
        final stagedManifest = await _bundleManifest(temp);
        if (stagedManifest.fileCount != sourceManifest.fileCount ||
            !stagedManifest.matches(sourceManifest)) {
          throw StateError(
            'APO transit bundle full-tree mismatch: ${temp.path}',
          );
        }
        if (stagedManifest.files[module] != hash) {
          throw StateError(
            'APO transit bundle module hash mismatch: ${temp.path}',
          );
        }
        await _atomicPublishBundle(temp, destination);
      } catch (e, st) {
        await _deleteTempBundle(temp);
        Error.throwWithStackTrace(e, st);
      }
      dbgLog('apo transit: bundle copied $source -> $dest');
      return dest;
    } catch (e) {
      dbgLog('apo transit: bundle copy failed for $source: $e');
      return null;
    }
  }

  /// Compatibility wrapper for isolated transit tests and callers that only
  /// need the path. The APO publisher uses [transitFileEffect] so a nullable
  /// path never erases the user-visible ACL/source/copy failure reason.
  static String? transitPathFor(String source, {String? rootOverride}) =>
      transitFileEffect(source, rootOverride: rootOverride).path;

  /// Returns either the staged path or a structured failure. An intentional
  /// empty source is a successful explicit unload and has no error message.
  static ApoFileTransitResult transitFileEffect(
    String source, {
    String? rootOverride,
    int maxBytes = maxFileEffectBytes,
  }) {
    return _transitFileEffectImpl(
      source,
      rootOverride: rootOverride,
      maxBytes: maxBytes,
    );
  }

  /// 音频 isolate 控制路径专用：把整个文件效果中转（stat/有界读/哈希/
  /// 落盘/复验）放到一次性 worker isolate 执行，事件循环全程让给音频泵。
  /// [rootPrepared] 为真表示调用方已确认生产中转根与 ACL 就绪，worker
  /// 跳过 icacls 授予；结果里的 [ApoFileTransitResult.rootPrepared] 回传
  /// 本次是否已确认根就绪，供调用方缓存。
  static Future<ApoFileTransitResult> transitFileEffectOffThread(
    String source, {
    String? rootOverride,
    int maxBytes = maxFileEffectBytes,
    bool rootPrepared = false,
    String? cachedEffective,
    int? cachedSize,
    int? cachedModifiedUs,
    int? cachedChangedUs,
  }) async {
    final args = <String, Object?>{
      'source': source,
      'rootOverride': rootOverride,
      'maxBytes': maxBytes,
      'rootPrepared': rootPrepared,
      'cachedEffective': cachedEffective,
      'cachedSize': cachedSize,
      'cachedModifiedUs': cachedModifiedUs,
      'cachedChangedUs': cachedChangedUs,
    };
    final result = await Isolate.run(() => _transitFileEffectWorker(args));
    return ApoFileTransitResult(
      path: result['path'] as String?,
      errorMessage: result['errorMessage'] as String?,
      rootPrepared: result['rootPrepared'] as bool? ?? false,
      sourceSize: result['sourceSize'] as int?,
      sourceModifiedUs: result['sourceModifiedUs'] as int?,
      sourceChangedUs: result['sourceChangedUs'] as int?,
    );
  }

  static ApoFileTransitResult _transitFileEffectImpl(
    String source, {
    String? rootOverride,
    int maxBytes = maxFileEffectBytes,
    bool rootPrepared = false,
    bool log = true,
  }) {
    void logLine(String message) {
      if (log) dbgLog(message);
    }

    var rootReady = false;
    try {
      if (source.isEmpty) return ApoFileTransitResult(path: source);
      if (!_ensureRoot(rootOverride, rootPrepared: rootPrepared, log: log)) {
        return const ApoFileTransitResult(
          errorMessage: 'transit root creation/LocalService ACL grant failed',
        );
      }
      rootReady = rootOverride == null && _rootReady;
      if (_isVerifiedInRootSource(
        source,
        rootOverride: rootOverride,
        maxBytes: maxBytes,
      )) {
        return ApoFileTransitResult(path: source, rootPrepared: rootReady);
      }
      final resolved = _resolveSourceFile(source);
      if (resolved == null) {
        logLine('apo transit: source is not a regular file: $source');
        return ApoFileTransitResult(
          errorMessage: 'source is not a regular file',
          rootPrepared: rootReady,
        );
      }
      final ext = _safeEffectExtension(source).isNotEmpty
          ? _safeEffectExtension(source)
          : _safeEffectExtension(resolved);
      if (ext.isEmpty) {
        logLine('apo transit: unsupported file extension: $source');
        return ApoFileTransitResult(
          errorMessage: 'unsupported file extension '
              '(expected .irs/.wav/.flac/.vdc)',
          rootPrepared: rootReady,
        );
      }
      final size = File(resolved).statSync().size;
      if (size > maxBytes) {
        logLine('apo transit: source too large ($size > $maxBytes): $source');
        return ApoFileTransitResult(
          errorMessage: 'source file too large ($size > $maxBytes bytes)',
          rootPrepared: rootReady,
        );
      }
      final bytes = _readBoundedSync(resolved, maxBytes);
      if (bytes == null) {
        return ApoFileTransitResult(
          errorMessage: 'source file grew past the size limit while reading',
          rootPrepared: rootReady,
        );
      }
      final hash = sha256.convert(bytes).toString();
      final dest =
          '${rootOverride ?? root}'
          '${Platform.pathSeparator}$hash$ext';
      final rootPath = rootOverride ?? root;
      if (!_isUnderRoot(rootPath, dest)) {
        logLine('apo transit: refused destination outside root: $dest');
        return ApoFileTransitResult(
          errorMessage: 'transit destination escapes root',
          rootPrepared: rootReady,
        );
      }
      if (_copiedMtimeUs.containsKey(dest) &&
          verifyTransitCopy(
            dest,
            rootOverride: rootOverride,
            expectedSize: bytes.length,
          )) {
        return ApoFileTransitResult(path: dest, rootPrepared: rootReady);
      }
      final df = File(dest);
      final temp = File(_uniqueSiblingPath(dest));
      try {
        temp.writeAsBytesSync(bytes, flush: true);
        _atomicWriteFileSync(temp, df, log: log);
      } catch (e, st) {
        _deleteTempFileSync(temp, log: log);
        Error.throwWithStackTrace(e, st);
      }
      _recordCopied(dest);
      logLine('apo transit: copied $source -> $dest (${bytes.length} B)');
      return ApoFileTransitResult(path: dest, rootPrepared: rootReady);
    } catch (e) {
      logLine('apo transit: copy failed for $source: $e');
      return ApoFileTransitResult(
        errorMessage: 'source read/transit copy failed: $e',
        rootPrepared: rootReady,
      );
    }
  }

  /// 中转孤儿回收（2026-11-23 后续小项轮）：中转根只进不出，
  /// 用户换 IR/DDC/插件后旧副本永久滞留。发布者把「当前参数
  /// 块与插件块实际引用的中转路径集合」交给本方法：不在集合
  /// 内、且最后修改时间早于 [minAge]（默认 7 天）的条目（文件
  /// 或 bundle 目录）删除。双条件是安全垫：audiodg 可能仍持
  /// 有旧参数块引用近期被替换的文件，刚复制尚未下发的副本
  /// mtime 即当前——只删「无引用且足够老」的。逐项失败吞掉
  /// 留日志（与本类既有口径一致），返回实际删除条数。
  /// [rootOverride]/[nowOverride] 仅供测试注入。
  static int collectOrphans(
    Set<String> referenced, {
    Duration minAge = const Duration(days: 7),
    String? rootOverride,
    DateTime? nowOverride,
    bool log = true,
  }) {
    final dir = Directory(rootOverride ?? root);
    List<FileSystemEntity> entries;
    try {
      if (!dir.existsSync()) return 0;
      entries = dir.listSync();
    } catch (e) {
      // An unguarded listing failure would abort the whole pass
      // and surface only as a generic isolate trace.
      if (log) dbgLog('apo transit GC: cannot list ${dir.path}: $e');
      return 0;
    }
    final now = nowOverride ?? DateTime.now();
    String norm(String p) => p.replaceAll('/', r'\').toLowerCase();
    final keep = referenced.map(norm).toSet();
    var removed = 0;
    for (final e in entries) {
      try {
        if (keep.contains(norm(e.path))) continue;
        if (now.difference(e.statSync().modified) < minAge) continue;
        if (e is Directory) {
          e.deleteSync(recursive: true);
        } else {
          e.deleteSync();
        }
        removed++;
        _copiedMtimeUs.remove(e.path);
        if (log) dbgLog('apo transit: orphan removed ${e.path}');
      } catch (err) {
        if (log) dbgLog('apo transit: orphan collect failed for ${e.path}: $err');
      }
    }
    if (removed > 0 && log) {
      dbgLog('apo transit: orphan collect removed $removed entries');
    }
    return removed;
  }

  /// 音频 isolate 控制路径专用：孤儿回收的目录枚举/stat/删除全部放到
  /// 一次性 worker isolate；完成后清本 isolate 的 mtime 账本（副本可能
  /// 已被删，后续校验必须重新 stat/哈希）。
  static Future<int> collectOrphansOffThread(
    Set<String> referenced, {
    Duration minAge = const Duration(days: 7),
    String? rootOverride,
    DateTime? nowOverride,
  }) async {
    final args = <String, Object?>{
      'referenced': referenced.toList(growable: false),
      'minAgeMs': minAge.inMilliseconds,
      'rootOverride': rootOverride,
      'nowUs': nowOverride?.microsecondsSinceEpoch,
    };
    try {
      return await Isolate.run(() => _collectOrphansWorker(args));
    } finally {
      _copiedMtimeUs.clear();
    }
  }
}

Map<String, Object?> _transitFileEffectWorker(Map<String, Object?> args) {
  final source = args['source'] as String;
  final rootOverride = args['rootOverride'] as String?;
  final maxBytes = args['maxBytes'] as int;
  var rootPrepared = args['rootPrepared'] as bool? ?? false;
  if (source.isEmpty) {
    return {
      'path': source,
      'errorMessage': null,
      'rootPrepared': rootPrepared,
    };
  }
  if (!ApoTransit._ensureRoot(
    rootOverride,
    rootPrepared: rootPrepared,
    log: false,
  )) {
    return {
      'path': null,
      'errorMessage': 'transit root creation/LocalService ACL grant failed',
      'rootPrepared': false,
    };
  }
  rootPrepared =
      rootPrepared || (rootOverride == null && ApoTransit._rootReady);
  final cachedEffective = args['cachedEffective'] as String?;
  final cachedSize = args['cachedSize'] as int?;
  final cachedModifiedUs = args['cachedModifiedUs'] as int?;
  final cachedChangedUs = args['cachedChangedUs'] as int?;
  if (cachedEffective != null &&
      cachedEffective.isNotEmpty &&
      cachedSize != null &&
      cachedModifiedUs != null &&
      cachedChangedUs != null) {
    final stamp = ApoTransit.sourceStamp(source);
    if (stamp != null &&
        stamp.size == cachedSize &&
        stamp.modifiedUs == cachedModifiedUs &&
        stamp.changedUs == cachedChangedUs &&
        stamp.size <= maxBytes &&
        ApoTransit.verifyTransitCopy(
          cachedEffective,
          rootOverride: rootOverride,
          expectedSize: stamp.size,
        )) {
      return {
        'path': cachedEffective,
        'errorMessage': null,
        'rootPrepared': rootPrepared,
        'sourceSize': stamp.size,
        'sourceModifiedUs': stamp.modifiedUs,
        'sourceChangedUs': stamp.changedUs,
      };
    }
  }
  var before = ApoTransit.sourceStamp(source);
  for (var attempt = 0; attempt < 2; attempt++) {
    final result = ApoTransit._transitFileEffectImpl(
      source,
      rootOverride: rootOverride,
      maxBytes: maxBytes,
      rootPrepared: rootPrepared,
      log: false,
    );
    rootPrepared = rootPrepared || result.rootPrepared;
    final after = ApoTransit.sourceStamp(source);
    if (result.path == null) {
      return {
        'path': null,
        'errorMessage': result.errorMessage,
        'rootPrepared': rootPrepared,
      };
    }
    if (before != null && after != null && before == after) {
      return {
        'path': result.path,
        'errorMessage': null,
        'rootPrepared': rootPrepared,
        'sourceSize': after.size,
        'sourceModifiedUs': after.modifiedUs,
        'sourceChangedUs': after.changedUs,
      };
    }
    before = after;
  }
  return {
    'path': null,
    'errorMessage': 'source changed during transit',
    'rootPrepared': rootPrepared,
  };
}

int _collectOrphansWorker(Map<String, Object?> args) {
  final referenced = (args['referenced'] as List).cast<String>().toSet();
  final minAge = Duration(milliseconds: args['minAgeMs'] as int);
  final rootOverride = args['rootOverride'] as String?;
  final nowUs = args['nowUs'] as int?;
  return ApoTransit.collectOrphans(
    referenced,
    minAge: minAge,
    rootOverride: rootOverride,
    nowOverride:
        nowUs == null ? null : DateTime.fromMicrosecondsSinceEpoch(nowUs),
    log: false,
  );
}
