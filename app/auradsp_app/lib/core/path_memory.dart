/*
 * path_memory.dart — 外部文件选取路径记忆（统一 JSON）
 *
 * 所有「打开外部文件/文件夹」的选取器共享这一个 json
 * （ConfigManager.baseDir/file_paths.json），按 slot 分槽记忆上次目录：
 *
 *   convolverIr     卷积 IR（irs/wav/flac）
 *   ddcVdc          DDC 表（vdc）
 *   arbmagGraphicEq 任意响应导入（txt/csv）
 *   testAudioFile   测试音频文件（WAV/MP3 同一槽：都是测试音选取）
 *   liveprogScript  liveprog 脚本浏览器当前目录
 *   lyricsLrc       可视化歌词层「本地 LRC」选择目录
 *
 * 保存频率与触发条件（2026-10-16 定）：
 *   - 选取成功（file_selector 返回路径）→ 立即写盘（选取是低频人工动作，
 *     小文件原子写，无需防抖）；
 *   - 浏览器目录导航（liveprog）→ 立即写盘（用户 paced，频率有界）；
 *   - 失败/取消 → 不写（保持上次记忆）。
 * 单一事实源：各 UI 不再自持 _dir 静态字段，一律经 PathMemory 读写。
 */
import 'dart:convert';
import 'dart:io';

import 'config.dart';
import 'error_sink.dart';
import 'io/document_store.dart';
import 'io/resource_gate.dart';
import 'io/resource_locator.dart';

abstract final class PathMemory {
  static const String filePathsJson = 'file_paths.json';
  static const int version = 1;

  // slot 名常量（避免各处散落魔法字符串）
  static const String slotConvolverIr = 'convolverIr';
  static const String slotDdcVdc = 'ddcVdc';
  static const String slotArbmag = 'arbmagGraphicEq';
  static const String slotTestAudio = 'testAudioFile';
  static const String slotLiveprogScript = 'liveprogScript';
  static const String slotLiveprogImportEel = 'liveprogImportEel';
  static const String slotLiveprogAddDir = 'liveprogAddDir';
  static const String slotLiveprogSelectedDir = 'liveprogSelectedDir';
  // 本地 LRC 歌词文件（可视化歌词层）
  static const String slotLyricsLrc = 'lyricsLrc';
  // MilkDrop 预设与目录（可视化层）
  static const String slotMilkdropPreset = 'milkdropPreset';
  static const String slotMilkdropDir = 'milkdropDir';
  /// 用户添加的 MilkDrop 目录列表（JSON 数组）。无旧用户，直接多值槽。
  static const String slotMilkdropDirs = 'milkdropDirs';
  /// 用户单独添加的 .milk 脚本列表（JSON 数组，归入 Common 分类）。
  static const String slotMilkdropFiles = 'milkdropFiles';
  // 文本输入式「添加目录」对话框的上次输入（播种 TextField）
  static const String slotLastScriptDir = 'lastScriptDir';
  static const String slotLastPluginDir = 'lastPluginDir';

  static const Map<String, String> _fallbackDir = {
    slotConvolverIr: '',
    slotDdcVdc: '',
    slotArbmag: '',
    slotTestAudio: '',
    slotLiveprogScript: 'liveprog', // ConfigManager.path 的相对子目录
    slotLiveprogImportEel: '',
    slotLiveprogAddDir: '',
    slotLyricsLrc: '',
  };

  static Map<String, String> _dirs = {};
  static bool _loaded = false;

  static String get _path => ConfigManager.path(filePathsJson);

  /// 懒加载：进程内只读一次盘。测试沙箱下 baseDir 在临时目录，天然隔离。
  static void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    final read = DocumentStore.readJson(_path);
    if (!read.ok) {
      // 整档损坏（badJson/unreadable/tooLarge 等）与 config.json 同口径：
      // 先改名隔离留证再以空记忆启动，避免下次启动继续拿坏档当「无记忆」；
      // 首次运行（missing）不产生隔离文件。隔离失败不阻塞（swallow 后继续）。
      if (read.issue != ResourceIssue.missing) {
        try {
          final bad = File(_path);
          if (bad.existsSync()) {
            bad.renameSync('$_path.corrupt-'
                '${DateTime.now().millisecondsSinceEpoch}');
          }
        } catch (e, st) {
          swallow(e, st);
        }
      }
      _dirs = {};
      return;
    }
    final d = read.data!['dirs'];
    if (d is Map) {
      _dirs = d.map((k, v) => MapEntry(k.toString(), v.toString()));
    }
  }

  /// 取某 slot 记忆目录；无记忆时返回 null（调用方自行决定初始目录）。
  static String? dirFor(String slot) {
    _ensureLoaded();
    final v = _dirs[slot];
    if (v == null || v.isEmpty) return null;
    // 目录已消失（盘符卸载等）→ 视为无记忆
    return ResourceGate.directoryExists(v) ? v : null;
  }

  /// 取某 slot 原始记录路径（不强求该目录当前必须在磁盘存在）
  static String? rawDirFor(String slot) {
    _ensureLoaded();
    final v = _dirs[slot];
    return (v == null || v.isEmpty) ? null : v;
  }

  /// 记录一次成功选取：写 filePath 所在目录。
  static bool recordPick(String slot, String filePath) {
    final dir = File(filePath).parent.path;
    return setDir(slot, dir);
  }

  /// 直接设置 slot 目录（浏览器导航等场景）。
  static bool setDir(String slot, String dir) {
    if (dir.isEmpty) return false;
    _ensureLoaded();
    if (_dirs[slot] == dir) return true; // 无变化不写盘
    final previous = _dirs[slot];
    _dirs[slot] = dir;
    if (_flush()) return true;
    // 落盘失败：回滚内存，避免「内存已改、盘上未落」的假成功。回滚后
    // 同一槽同值再次调用会重新尝试写盘，而不是在无变化短路里返回 true。
    if (previous == null) {
      _dirs.remove(slot);
    } else {
      _dirs[slot] = previous;
    }
    return false;
  }

  /// 用户添加的 MilkDrop 目录列表；损坏/缺失一律当空表。
  static List<String> milkdropDirs() => _readListSlot(slotMilkdropDirs);

  /// 写回列表。空表写入 "[]" 而不是清空槽位（setDir 拒绝空串）。
  static bool setMilkdropDirs(List<String> dirs) =>
      setDir(slotMilkdropDirs, jsonEncode(dirs));

  /// 用户单独添加的 .milk 脚本列表；损坏/缺失一律当空表。
  static List<String> milkdropFiles() => _readListSlot(slotMilkdropFiles);

  static bool setMilkdropFiles(List<String> files) =>
      setDir(slotMilkdropFiles, jsonEncode(files));

  static List<String> _readListSlot(String slot) {
    final raw = rawDirFor(slot);
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [for (final v in decoded) if (v is String && v.isNotEmpty) v];
    } catch (e, st) {
      swallow(e, st);
      return const [];
    }
  }

  /// slot 的兜底初始目录（无记忆时）：统一由 ResourceLocator 探测
  /// 安装包/运行目录资源库、配置中心与工程 assets。
  static String? fallbackDir(String slot) {
    final subFolder = switch (slot) {
      slotConvolverIr => 'convolver',
      slotDdcVdc => 'ddc',
      slotLiveprogScript => 'liveprog',
      _ => _fallbackDir[slot] ?? '',
    };

    if (subFolder.isNotEmpty) {
      final found = ResourceLocator.firstExistingDirectory(
        ResourceLocator.candidateDirs(subFolder),
      );
      if (found != null) return found;
    }

    final rel = _fallbackDir[slot];
    if (rel == null || rel.isEmpty) return null;
    final p = ConfigManager.path(rel);
    return ResourceGate.directoryExists(p) ? p : null;
  }

  static bool _flush() => DocumentStore.writeJson(_path, {
        'version': version,
        'dirs': _dirs,
      });

  /// 测试辅助：重置内存态（不删盘）。
  static void resetForTest() {
    _dirs = {};
    _loaded = false;
  }
}
