/*
 * visualizer_page.dart — 可视化聚合入口页：多风格渲染舞台 + 三档全屏 + 实时声学仪表
 *
 * 显示档位（单一状态机，替代旧的「舞台最大化 + OS 全屏」双布尔）：
 *   restore   还原：页头 + 舞台 + 电平表，保留应用导航与顶栏
 *   stage     软件全屏：舞台铺满应用窗口，隐藏页头/电平表，窗口不变
 *   immersive 仅视效全屏：再隐藏左栏导航与顶栏（shell 协作），桌面端进入 OS 全屏
 *
 * 快捷键：F11 循环三档；Esc 逐级回退（沉浸 → 软件全屏 → 还原）。
 *
 * 模块化拆分目录：
 *   - models/      : VisualizerConfig, VisualizerStyle, VisualizerColorTheme
 *   - controllers/ : PeakPhysicsEngine, WaveformSynthesizer
 *   - styles/      : SpectrumBars, Oscilloscope, Goniometer, CyberGrid, PulseOrb,
 *                    FluidDynamics, ParticleTornado, GpuShader, Milkdrop, Atmosphere
 *   - views/       : VisualizerStage, VisualizerHud, VisualizerDrawer, VisualizerMeters, VisualizerDbScale
 */
import 'dart:async';
import 'dart:io' show File;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../platform/adapters.dart';

import '../core/config.dart';
import '../core/design.dart';
import '../core/error_sink.dart';
import '../core/io/builtin_dirs.dart';
import '../core/io/resource_gate.dart';
import '../core/nav.dart';
import '../core/notice.dart';
import '../core/path_memory.dart';
import '../core/state.dart';
import '../core/ui_helpers.dart';
import '../core/visualizer_types.dart';
import '../engine/debug_log.dart';
import '../platform/platform_profile.dart';
import '../ui/path_picker_dialog.dart';
import 'chrome.dart';
import 'visualizer/lyrics/parsers/lrc_parser.dart';
import 'visualizer/lyrics/services/media_sync_service.dart';
import 'visualizer/plugins/milkdrop_builtins.dart';
import 'visualizer/plugins/milkdrop_library.dart';
import 'visualizer/plugins/milkdrop_preset.dart';
import 'visualizer/plugins/milkdrop_roots.dart';
import 'visualizer/plugins/projectm_native_bridge.dart';
import 'visualizer/views/visualizer_drawer_widgets.dart';
import 'visualizer/views/visualizer_meters.dart';
import 'visualizer/views/visualizer_stage.dart';

class VisualizerPage extends StatefulWidget {
  final AppModel model;
  final MediaSyncService? mediaSync;
  const VisualizerPage({super.key, required this.model, this.mediaSync});

  @override
  State<VisualizerPage> createState() => _VisualizerPageState();
}

class _VisualizerPageState extends State<VisualizerPage> {
  /// 媒体同步服务：优先使用注入实例（测试），默认使用全局共享单例常驻监听。
  late final MediaSyncService _mediaSync =
      widget.mediaSync ?? MediaSyncService.instance;
  bool _drawerOpen = false;

  /// 底栏模式菜单开合（UX-VIZ-01/02/08）：状态上提到页面级，
  /// 返回键/Esc 逐级回退、菜单打开暂停底栏隐退、点舞台空白关菜单
  /// 三处共用同一真相；舞台/HUD 只读监听并经回调改写。
  final ValueNotifier<bool> _menuOpen = ValueNotifier<bool>(false);

  /// 可视化设置范围（2026-11-23）：false = 全局设置档，
  /// true = 当前预设档（当前风格单独覆盖）。页面级状态，
  /// 抽屉开关不丢。
  bool _vizScopePreset = false;
  VisualizerDisplayMode _displayMode = VisualizerDisplayMode.restore;
  final FocusNode _focusNode = FocusNode();

  /// 帮助问号可见性控制器：本页不走 PageScaffold，必须自建 Scope，
  /// 否则移动端 InfoBadge 因找不到 Scope 而永久不可见（审查发现）。
  final HelpVisibilityController _helpController = HelpVisibilityController();

  /// 配置变化监听所需的镜像（仅用于识别“歌词开关/歌词来源”翻转）
  bool _lyricsEnabled = false;
  LyricsSource _lastLyricsSource = LyricsSource.auto;

  /// 播放状态的选择性监听：模型每帧都会 notify（频谱/电平），
  /// 若直接 ListenableBuilder(model) 会让整个舞台子树以音频帧率重建，
  /// 造成 UI 不跟手与大量短命对象。此处只在“是否在播放”翻转时触发重建。
  final ValueNotifier<bool> _playing = ValueNotifier<bool>(false);

  /// 本页是否处于前台：只在 true/false 翻转时重建，避免切到其它页时
  /// 每次 visiblePage 变化都重建整棵可视化子树。
  final ValueNotifier<bool> _active = ValueNotifier<bool>(false);

  /// 扫描或载入的 MilkDrop 预设列表。首帧为空，随后从安装目录/
  /// 用户数据目录的 milkdrop 分类库全量载入；不再写死三只内置项。
  List<MilkdropPreset> _milkdropPresets = const [];

  /// 最近一次库扫描用的内置根（持久化可移植引用与存量路径愈合用）。
  String? _builtinRoot;
  int _milkdropPickGeneration = 0;

  /// OS 全屏请求串行化：快速连点时保证「最后一次意图」最终生效。
  Future<void> _fullscreenChain = Future<void>.value();

  @override
  void initState() {
    super.initState();
    // 页面保活在 IndexedStack 中：切到其它页时兜底复位，避免整应用停留在沉浸态。
    widget.model.visiblePage.addListener(_onVisiblePageChanged);
    _active.value = widget.model.visiblePage.value == AppPage.visualizer;
    _menuOpen.addListener(_updateInnerBack);
    _playing.value = widget.model.liveSpectrum;
    widget.model.addListener(_onModelChanged);
    final cfg = widget.model.visualizerConfig.value;
    _lyricsEnabled = cfg.showLyrics;
    _lastLyricsSource = cfg.lyricsSource;
    _mediaSync.setLyricsSource(_lastLyricsSource);
    widget.model.visualizerConfig.addListener(_onVisualizerConfigChanged);
    // 确保媒体监听已启动（启动时常驻开启，此处保证状态）
    _mediaSync.startAutoSync();
    // 内置 MilkDrop 预设落盘后，从安装目录/用户数据目录的
    // milkdrop 分类库全量载入（原生桥只吃真实路径，见
    // MilkdropBuiltinStaging）；失败已在内部留痕，不阻断页面。
    unawaited(_loadMilkdropLibrary());
  }

  @override
  void dispose() {
    widget.model.visiblePage.removeListener(_onVisiblePageChanged);
    widget.model.removeListener(_onModelChanged);
    widget.model.visualizerConfig.removeListener(_onVisualizerConfigChanged);
    _playing.dispose();
    _active.dispose();
    _menuOpen.removeListener(_updateInnerBack);
    _menuOpen.dispose();
    // M-14：页面销毁后不得再声称「有内层可退」——否则外壳永久不接管返回键。
    if (widget.model.visualizerInnerBack.value) {
      widget.model.visualizerInnerBack.value = false;
    }
    if (_displayMode == VisualizerDisplayMode.immersive) {
      widget.model.visualizerImmersive.value = false;
      _queueSystemFullscreen(false);
    }
    _focusNode.dispose();
    _helpController.dispose();
    if (widget.mediaSync != null) {
      widget.mediaSync!.dispose();
    }
    super.dispose();
  }

  /// 模型通知：仅当“是否在播放”变化时才驱动舞台重建
  void _onModelChanged() {
    final playing = widget.model.liveSpectrum;
    if (playing != _playing.value) {
      _playing.value = playing;
    }
  }

  /// 可视化配置变化：歌词来源切换 → 换源重试；歌词显示开关切换仅控制舞台覆盖层。
  void _onVisualizerConfigChanged() {
    final cfg = widget.model.visualizerConfig.value;
    if (cfg.lyricsSource != _lastLyricsSource) {
      _lastLyricsSource = cfg.lyricsSource;
      _mediaSync.setLyricsSource(cfg.lyricsSource);
    }
    if (cfg.showLyrics != _lyricsEnabled) {
      _lyricsEnabled = cfg.showLyrics;
    }
  }

  void _onVisiblePageChanged() {
    if (!mounted) return;
    final active = widget.model.visiblePage.value == AppPage.visualizer;
    if (_active.value != active) _active.value = active;
    if (active) {
      _mediaSync.startAutoSync();
      // 回到页面时恢复键盘焦点，F11 / Esc 立即可用
      _focusNode.requestFocus();
      _updateInnerBack();
      return;
    }
    // 离开页面时保持后台媒体与时间轴追踪不中断，以便随时切回时已同步进度
    if (_displayMode != VisualizerDisplayMode.restore) {
      _applyDisplayMode(VisualizerDisplayMode.restore);
    }
    if (_drawerOpen) {
      setState(() => _drawerOpen = false);
    }
    _menuOpen.value = false;
    _updateInnerBack();
  }

  /// M-14（2026-12-21）：把「本页当前是否仍有内层可退」暴露给外壳的
  /// PopScope。同根路由上两个 PopScope 会一起收到 didPop=false 回调，
  /// 外壳必须先看这里再决定是否接管（抽屉/菜单/显示档已由本页消费）。
  void _updateInnerBack() {
    final owns = widget.model.visiblePage.value == AppPage.visualizer &&
        (_drawerOpen ||
            _menuOpen.value ||
            _displayMode != VisualizerDisplayMode.restore);
    final notifier = widget.model.visualizerInnerBack;
    if (notifier.value != owns) notifier.value = owns;
  }

  /// 应用一个 MilkDrop 预设（原内联 lambda 抽出，供点击与上/下切换共用）。
  void _applyMilkdropPreset(MilkdropPreset preset) {
    _milkdropPickGeneration++;
    MilkdropPreset.remember(preset);
    final cfg = widget.model.visualizerConfig.value;
    final persistPath = _persistablePathFor(preset);
    widget.model.applyVisualizerEdit(
      cfg.copyWith(
        style: VisualizerStyle.projectM,
        milkdropPresetPath: persistPath,
      ),
    );
  }

  /// 内置预设存可移植引用而非绝对路径：AppImage 挂载目录每次启动都变、
  /// 安装目录也可能被搬动，绝对路径下次启动必然失效（2026-12-09 定罪）。
  String _persistablePathFor(MilkdropPreset preset) {
    final root = _builtinRoot;
    if (preset.isBuiltin && root != null) {
      return MilkdropPreset.portableRefFor(preset.filePath, root) ??
          preset.filePath;
    }
    return preset.filePath;
  }

  /// 拍平的预设序列（跨分类，顺序与底栏菜单共用同一分组排序：
  /// Common 最前、其余按原始文件夹名顺序）。
  List<MilkdropPreset> get _flatMilkdropPresets {
    final groups = <String, List<MilkdropPreset>>{};
    for (final preset in _milkdropPresets) {
      final key = MilkdropLibrary.presetGroupKey(
        category: preset.category,
        isLooseFile: preset.isLooseFile,
      );
      groups.putIfAbsent(key, () => <MilkdropPreset>[]).add(preset);
    }
    final keys = groups.keys.toList()
      ..sort(MilkdropLibrary.comparePresetGroupKeys);
    final out = <MilkdropPreset>[];
    for (final k in keys) {
      final list = groups[k]!
        ..sort((x, y) => x.name.toLowerCase().compareTo(y.name.toLowerCase()));
      out.addAll(list);
    }
    return out;
  }

  /// 上一个 / 下一个预设（2026-12-16 业主裁定）。
  ///
  /// **只在 MilkDrop 库内移动**（可跨分类），绝不跳到原生可视化。
  /// 走到头/尾时循环。
  void _stepMilkdropPreset(int delta) {
    final all = _flatMilkdropPresets;
    if (all.isEmpty) return;
    final currentPath = widget.model.visualizerConfig.value.milkdropPresetPath;
    var index = -1;
    if (currentPath != null && currentPath.isNotEmpty) {
      index = all.indexWhere((p) => p.matchesReference(currentPath));
    }
    final next = index < 0
        ? (delta > 0 ? 0 : all.length - 1)
        : (index + delta + all.length) % all.length;
    _applyMilkdropPreset(all[next]);
  }

  void _prevPreset() {
    // 原生页：在 VisualizerStyle 内循环（不跳到 MilkDrop）。
    final style = widget.model.visualizerConfig.value.style;
    if (style != VisualizerStyle.projectM) {
      _stepNativeStyle(-1);
      return;
    }
    _stepMilkdropPreset(-1);
  }

  void _nextPreset() {
    final style = widget.model.visualizerConfig.value.style;
    if (style != VisualizerStyle.projectM) {
      _stepNativeStyle(1);
      return;
    }
    _stepMilkdropPreset(1);
  }

  /// 原生可视化在 VisualizerStyle 内循环（跳过 projectM 这个「库入口」）。
  void _stepNativeStyle(int delta) {
    final all = VisualizerStyle.values
        .where((s) => s != VisualizerStyle.projectM)
        .toList(growable: false);
    if (all.isEmpty) return;
    final cur = widget.model.visualizerConfig.value.style;
    var i = all.indexOf(cur);
    if (i < 0) i = 0;
    final next = all[(i + delta + all.length) % all.length];
    final cfg = widget.model.visualizerConfig.value;
    widget.model.applyVisualizerEdit(cfg.copyWith(style: next));
  }

  void _toggleLyrics() {
    final cfg = widget.model.visualizerConfig.value;
    // 歌词显示开关只控制舞台覆盖层；媒体监听常驻（AppShell 启动即开，
    // 见 shell.dart 的 initState），切换本开关不启停监听。预设与会话走
    // 同一条 applyVisualizerEdit 路径。
    widget.model.applyVisualizerEdit(cfg.copyWith(showLyrics: !cfg.showLyrics));
  }

  /// 手动加载本地 LRC 文件（在线检索无结果或离线曲目时的兜底）。
  ///
  /// R4（2026-10-31）：统一走 AuraPathPickerDialog——项目铁律要求所有
  /// 文件/目录选择都必须经这个专用 UI（支持键入路径、系统选择器、扩展名
  /// 校验与路径记忆），不得在页面里直接用 file_selector。
  Future<void> _pickLocalLrc() async {
    final l = l10nOf(context);
    final path = await AuraPathPickerDialog.show(
      context,
      title: l.visualizerLyricsPickLocalTitle,
      prompt: l.visualizerLyricsPickLocalPrompt,
      allowedExtensions: const ['lrc'],
      memorySlot: PathMemory.slotLyricsLrc,
      confirmLabel: l.visualizerLyricsPickLocal,
    );
    if (path == null || path.isEmpty) return;

    // 读取统一经 ResourceGate（大小/编码/坏文件策略单点）。
    final read = ResourceGate.readText(path);
    if (!read.ok) {
      // UX-VIZ-13：读失败不再静默，用户能区分没点上与文件有问题。
      widget.model.postNotice(l.vizLrcLoadFailed, level: NoticeLevel.warning);
      return;
    }
    final doc = LrcParser.parse(read.text!);
    if (doc.isNotEmpty) {
      _mediaSync.loadLyricDocument(doc);
    } else {
      widget.model.postNotice(l.vizLrcLoadFailed, level: NoticeLevel.warning);
    }
  }

  /// 载入随包/用户目录的 MilkDrop 分类库。
  ///
  /// 顺序：先确保 Flutter 资产已落盘（桌面端安装目录已有
  /// resources/milkdrop 时 resolveBuiltinDir 会优先用它），再递归扫描
  /// ≤2 级目录，把全部脚本放进底栏二级列表。分类规则（user 裁定
  /// 2026-12-06）：内置根按子目录名分类；用户导入根下若有子文件夹
  /// 脚本则用子文件夹名，根下扁平脚本用选中的文件夹名；单独添加的
  /// .milk 归入 Common（isLooseFile，UI 特殊配色）。
  Future<void> _loadMilkdropLibrary() async {
    try {
      await MilkdropBuiltinStaging.ensureStaged();
      if (!mounted) return;
      final builtin = MilkdropRoots.resolveBuiltinDir(
        manifestDir: BuiltinDirs.load()['milkdrop'],
        exeDir: PlatformProfile.executableDir,
        fallback: MilkdropPreset.builtinDir,
      );
      // 用户数据目录 milkdrop/ 与已登记的导入根，全部按导入规则扫描。
      final userDirs = <String>{
        ConfigManager.path('milkdrop'),
        ...PathMemory.milkdropDirs(),
      }.where((d) => d.isNotEmpty).toList(growable: false);
      final looseFiles = PathMemory.milkdropFiles();

      List<MilkdropPreset> presets;
      List<String> aliveFiles;
      Set<String> supersededFiles = const <String>{};
      try {
        // 顶层函数 + 显式形参：不得改回实例内闭包，否则 Release AOT
        // 会把 State（含 Future 字段）捕获进 isolate 消息而整体失败。
        final scanned = await scanMilkdropLibraryAsync(
          builtin: builtin,
          userDirs: userDirs,
          looseFiles: looseFiles,
          builtinAllowlist: MilkdropBuiltinStaging.stagedAssetRelPaths,
        );
        presets = scanned.presets;
        aliveFiles = scanned.aliveFiles;
        supersededFiles = scanned.supersededFiles;
      } catch (e, st) {
        swallow(e, st);
        presets = const [];
        aliveFiles = looseFiles;
      }
      if (!mounted) return;
      // 启动诊断：库数量与内置根落点，便于排查「分类列表空白/回落兜底」。
      dbgLog(
        'milkdrop: loaded ${presets.length} presets '
        '(builtin=${builtin ?? '-'}, userDirs=${userDirs.length}, '
        'loose=${aliveFiles.length})',
      );
      // 顺带清掉已消失的单文件登记（低频、只在启动扫描后写一次）。
      // APP2-153: 扫描期间新登记的单文件不得被清理覆盖。
      if (aliveFiles.length != looseFiles.length &&
          PathMemory.milkdropFiles().length == looseFiles.length) {
        PathMemory.setMilkdropFiles(aliveFiles);
      }
      if (presets.isEmpty) {
        // 分类库确实为空（资产落盘完全失败）时才回退三只声明项，
        // 保证 MilkDrop 入口仍可见；正常工作路径不会走到这里。
        if (_milkdropPresets.isEmpty) {
          setState(() => _milkdropPresets = MilkdropPreset.builtInPresets);
        }
        return;
      }
      presets.sort((a, b) {
        final byCategory = a.category.toLowerCase().compareTo(
          b.category.toLowerCase(),
        );
        if (byCategory != 0) return byCategory;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      _builtinRoot = builtin;
      // APP2-153: 合并扫描期间导入项，不整体覆盖。
      final scannedPaths = presets.map((p) => p.filePath).toSet();
      final merged = [
        ...presets,
        ..._milkdropPresets.where(
          (p) =>
              !scannedPaths.contains(p.filePath) &&
              !supersededFiles.contains(p.filePath),
        ),
      ];
      setState(() => _milkdropPresets = merged);
      _healStaleBuiltinPresetPath(presets, builtin);
    } catch (e, st) {
      // 落盘/路径解析失败不得吞掉 MilkDrop 入口：回退声明项。
      swallow(e, st);
      if (mounted && _milkdropPresets.isEmpty) {
        setState(() => _milkdropPresets = MilkdropPreset.builtInPresets);
      }
    }
  }

  /// 存量配置自愈：
  ///   · 失效/已下架的 `builtin:` 引用（旧分类如 06_aurora/ion_storm、
  ///     旧平铺 id）→ 映射到当前唯一同名资产，否则回退到当前库首个预设；
  ///   · 失效的内置绝对路径（AppImage 上次挂载目录、搬动后的安装目录）→
  ///     按相对尾段重定位并回写可移植引用，找不到同样回退首个预设；
  ///   · projectM 模式但路径为空 → 选中当前库首个预设，保证首次进入
  ///     就加载有效脚本而不是停在原生兜底样式。
  /// 用户文件路径不碰：文件确实没了只能由用户重选，视口侧会安静跳过。
  void _healStaleBuiltinPresetPath(
    List<MilkdropPreset> presets,
    String? builtinRoot,
  ) {
    if (builtinRoot == null || presets.isEmpty) return;
    final cfg = widget.model.visualizerConfig.value;
    final path = cfg.milkdropPresetPath;
    final first = _flatMilkdropPresets.isNotEmpty
        ? _flatMilkdropPresets.first
        : presets.first;
    void fallbackToFirst() {
      widget.model.applyVisualizerEdit(
        cfg.copyWith(milkdropPresetPath: _persistablePathFor(first)),
      );
    }

    if (path == null || path.isEmpty) {
      if (cfg.style == VisualizerStyle.projectM) fallbackToFirst();
      return;
    }
    if (MilkdropPreset.isBuiltinPath(path)) {
      for (final preset in presets) {
        if (preset.matchesReference(path)) {
          final canonical = _persistablePathFor(preset);
          if (canonical != path) {
            widget.model.applyVisualizerEdit(
              cfg.copyWith(milkdropPresetPath: canonical),
            );
          }
          return;
        }
      }
      // 旧分类已下架（如 ion_storm）或引用失效：不再把旧脚本交给桥，
      // 直接切到当前库首个有效预设并持久化。
      fallbackToFirst();
      return;
    }
    final rel = MilkdropPreset.builtinRelTail(path);
    if (rel != null) {
      final obsolete = MilkdropPreset.isObsoleteBuiltinCategory(
        rel.replaceAll('\\', '/').split('/').first,
      );
      final exists = File(path).existsSync();
      if (exists && !obsolete && MilkdropPreset.isAllowedBuiltinRel(rel)) {
        return;
      }
      final want = 'builtin:$rel';
      for (final preset in presets) {
        if (!preset.isBuiltin) continue;
        if (preset.matchesReference(want) ||
            MilkdropPreset.portableRefFor(preset.filePath, builtinRoot) ==
                want) {
          widget.model.applyVisualizerEdit(
            cfg.copyWith(milkdropPresetPath: _persistablePathFor(preset)),
          );
          return;
        }
      }
      fallbackToFirst();
      return;
    }
    if (File(path).existsSync()) return;
  }

  /// 打开单个 Winamp MilkDrop 预设文件（.milk / .milkdrop）。
  Future<void> _pickMilkdropPreset() async {
    final generation = ++_milkdropPickGeneration;
    final l = l10nOf(context);
    final path = await AuraPathPickerDialog.show(
      context,
      title: l.visualizerPickMilkdropFile,
      prompt: l.visualizerPickMilkdropFile,
      // APP2-160①（2026-12-20）：扫描器一直认 .milkdrop（MilkdropLibrary.extensions），
      // 单文件选择器却只放行 .milk——与库扫描同源，避免再漂移。
      allowedExtensions: const ['milk', 'milkdrop'],
      memorySlot: PathMemory.slotMilkdropPreset,
      confirmLabel: l.visualizerOpenPresetAction,
    );
    if (path == null || path.isEmpty) return;

    // 直接添加的单文件统一归入 Common 分类（isLooseFile 让 UI 用不同
    // 文字颜色区分真实名为 Common 的文件夹分类）。
    final preset = (await MilkdropPreset.parseFileAsync(path))
        .withCategory(MilkdropPreset.looseCategory, isLooseFile: true);
    if (!mounted || generation != _milkdropPickGeneration) return;
    MilkdropPreset.remember(preset);
    // 登记到单文件列表，重启后仍在库中（只记路径，不复制文件）。
    final files = List<String>.from(PathMemory.milkdropFiles())
      ..remove(path)
      ..insert(0, path);
    PathMemory.setMilkdropFiles(files);
    final cfg = widget.model.visualizerConfig.value;
    setState(() {
      final next = List<MilkdropPreset>.from(_milkdropPresets);
      final index = next.indexWhere((p) => p.filePath == path);
      if (index >= 0) {
        next[index] = preset;
      } else {
        next.insert(0, preset);
      }
      _milkdropPresets = next;
    });
    widget.model.applyVisualizerEdit(
      cfg.copyWith(style: VisualizerStyle.projectM, milkdropPresetPath: path),
    );
  }

  /// 导入 MilkDrop 预设包目录 (.milk 集合)
  Future<void> _pickMilkdropDirectory() async {
    final generation = ++_milkdropPickGeneration;
    final l = l10nOf(context);
    final path = await AuraPathPickerDialog.show(
      context,
      title: l.visualizerPickMilkdropFolder,
      prompt: l.visualizerPickMilkdropFolder,
      mode: ResourcePickMode.directory,
      memorySlot: PathMemory.slotMilkdropDir,
      confirmLabel: l.visualizerImportFolderAction,
    );
    if (path == null || path.isEmpty) return;

    // 目录导入按 user 裁定规则分类：有子文件夹脚本用子文件夹名，
    // 根下扁平脚本用选中的文件夹名（见 scanUserDirectory）。
    final presets = await MilkdropPresetScanner.scanUserDirectoryAsync(path);
    if (!mounted || generation != _milkdropPickGeneration) return;
    for (final preset in presets) {
      MilkdropPreset.remember(preset);
    }
    if (presets.isEmpty) {
      // UX-VIZ-13：导入目录 0 预设不再静默。
      widget.model.postNotice(
        l.vizMilkdropImportEmpty,
        level: NoticeLevel.warning,
      );
      return;
    }

    // 导入目录同时登记为用户库根：预设库级联菜单按分类重新展示它，
    // 会话重启后仍可浏览（只登记，不复制磁盘文件）。
    final dirs = List<String>.from(PathMemory.milkdropDirs());
    if (!dirs.contains(path)) {
      dirs.insert(0, path);
      PathMemory.setMilkdropDirs(dirs);
    }

    // 合并而非整体替换：导入分类包不应把内置库从列表里挤掉。
    final merged = <String, MilkdropPreset>{};
    for (final preset in [...presets, ..._milkdropPresets]) {
      merged.putIfAbsent(preset.filePath, () => preset);
    }
    final cfg = widget.model.visualizerConfig.value;
    setState(() {
      _milkdropPresets = merged.values.toList(growable: false);
    });
    widget.model.applyVisualizerEdit(
      cfg.copyWith(
        style: VisualizerStyle.projectM,
        milkdropPresetPath: presets.first.filePath,
      ),
    );
  }

  /// 应用显示档位：页面布局 + shell 沉浸标志 + OS 窗口全屏三者同步。
  void _applyDisplayMode(VisualizerDisplayMode mode) {
    if (mode == _displayMode) return;
    final wasImmersive = _displayMode == VisualizerDisplayMode.immersive;
    final isImmersive = mode == VisualizerDisplayMode.immersive;

    setState(() => _displayMode = mode);

    if (isImmersive != wasImmersive) {
      widget.model.visualizerImmersive.value = isImmersive;
      _queueSystemFullscreen(isImmersive);
    }
    _updateInnerBack();
    _requestVisualizerFocus();
  }

  /// 全屏/档位切换后把键盘焦点还给页面，保证 Esc/F11 在桌面端可用。
  void _requestVisualizerFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.model.visiblePage.value != AppPage.visualizer) return;
      _focusNode.requestFocus();
    });
  }

  void _cycleDisplayMode() {
    _applyDisplayMode(switch (_displayMode) {
      VisualizerDisplayMode.restore => VisualizerDisplayMode.stage,
      VisualizerDisplayMode.stage => VisualizerDisplayMode.immersive,
      VisualizerDisplayMode.immersive => VisualizerDisplayMode.restore,
    });
  }

  /// 舞台双击：还原 ↔ 软件全屏；沉浸档双击回到软件全屏（保留 OS 全屏）。
  void _toggleStageMode() {
    _applyDisplayMode(
      _displayMode == VisualizerDisplayMode.stage
          ? VisualizerDisplayMode.restore
          : VisualizerDisplayMode.stage,
    );
  }

  void _queueSystemFullscreen(bool enable) {
    _fullscreenChain = _fullscreenChain
        .then((_) async {
          if (PlatformProfile.supportsWindowManagement) {
            await PlatformAdapters.instance.window.setFullScreen(enable);
          } else {
            await SystemChrome.setEnabledSystemUIMode(
              enable ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
            );
          }
          _requestVisualizerFocus();
        })
        .catchError((Object e, StackTrace st) => swallow(e, st));
  }

  void _openDrawer() {
    _focusNode.requestFocus();
    setState(() => _drawerOpen = true);
    _updateInnerBack();
  }

  void _closeDrawer() {
    setState(() => _drawerOpen = false);
    _updateInnerBack();
  }

  void _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.f11) {
      _cycleDisplayMode();
    } else if (key == LogicalKeyboardKey.escape) {
      if (_drawerOpen) {
        _closeDrawer();
      } else if (_menuOpen.value) {
        _menuOpen.value = false;
      } else if (_displayMode != VisualizerDisplayMode.restore) {
        _applyDisplayMode(VisualizerDisplayMode.restore);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _active,
      builder: (_, active, _) => ValueListenableBuilder<VisualizerConfig>(
        valueListenable: widget.model.visualizerConfig,
        builder: (_, config, _) => _buildBody(
          context,
          active: active,
          config: config,
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required bool active,
    required VisualizerConfig config,
  }) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    final expanded = _displayMode.isExpanded;
    final projectMBridge = ProjectMBridgeFactory.instance;

    final body = HelpVisibilityScope(
      controller: _helpController,
      child: NotificationListener<ScrollNotification>(
        // 移动端：滚动会话内让 InfoBadge 短暂可见（桌面端恒可见，无副作用）
        onNotification: (_) {
          _helpController.recordScroll();
          return false;
        },
        child: KeyboardListener(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: _handleKeyEvent,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 背景微动微晕 —— 尊重设置里的「频谱光晕」开关。设置页是
              // 模态覆盖层且本页被外壳保活，只听 model.notifyListeners
              // 不会重建，必须订阅 ambientEnabled 专用通知器。
              ValueListenableBuilder<bool>(
                valueListenable: widget.model.ambientEnabled,
                builder: (_, ambientOn, _) => ambientOn
                    ? AmbientSpectrum(
                        spectrum: widget.model.spectrum,
                        palette: p,
                      )
                    : const SizedBox.shrink(),
              ),
              if (p.isDark) const GrainOverlay(),

              // 主内容层：标准工作区 ↔ 铺满；页头与电平表随档位平滑折叠
              Positioned.fill(
                child: AnimatedPadding(
                  duration: AuraDur.base,
                  curve: AuraCurve.emphasized,
                  padding: expanded
                      ? EdgeInsets.zero
                      : EdgeInsets.fromLTRB(
                          context.responsivePageX,
                          context.isMobile ? 8 : AuraSpace.pageTop,
                          context.responsivePageX,
                          context.isMobile ? 6 : AuraSpace.pageBottom,
                        ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: expanded
                            ? double.infinity
                            : context.responsiveMaxW,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 顶栏标头：移动端/放大档只保留核心视效，隐藏标题与峰值。
                          if (!context.isMobile && !expanded)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                PageHeader(
                                  eyebrow: l.pageVisualizerEyebrow,
                                  title: l.pageVisualizerTitle,
                                  trailing: VisualizerPeakReadout(
                                    spectrum: widget.model.spectrum,
                                    label: l.peakLabel,
                                    active: active,
                                  ),
                                ),
                                const SizedBox(height: AuraSpace.xl),
                              ],
                            ),

                          // 核心视效舞台（三档共用同一实例，状态与动画不重建）
                          Expanded(
                            child: ValueListenableBuilder<bool>(
                              valueListenable: _playing,
                              builder: (_, playing, _) => VisualizerStage(
                                playing: playing,
                                spectrum: widget.model.spectrum,
                                levelL: widget.model.levelL,
                                levelR: widget.model.levelR,
                                projectmPcm: widget.model.projectmPcmSnapshot,
                                projectMBridge: projectMBridge,
                                config: config,
                                displayMode: _displayMode,
                                onStyleChanged: (st) =>
                                    widget.model.applyVisualizerEdit(
                                      config.copyWith(style: st),
                                    ),
                                onToggleStageMode: _toggleStageMode,
                                onDisplayModeChanged: _applyDisplayMode,
                                onToggleLyrics: _toggleLyrics,
                                onOpenDrawer: _openDrawer,
                                onOpenLocalLrc: _pickLocalLrc,
                                onPickMilkdropFile: _pickMilkdropPreset,
                                onPickMilkdropFolder: _pickMilkdropDirectory,
                                milkdropPresets: _milkdropPresets,
                                onSelectMilkdropPreset: _applyMilkdropPreset,
                                onPrevPreset: _prevPreset,
                                onNextPreset: _nextPreset,
                                mediaSync: _mediaSync,
                                menuOpenListenable: _menuOpen,
                                onMenuOpenChanged: (open) =>
                                    _menuOpen.value = open,
                                emptyText: l.noAudio,
                                active: active,
                              ),
                            ),
                          ),

                          // 底部声学测量电平：移动端/放大档不占空间，只留舞台。
                          AnimatedSwitcher(
                            duration: AuraDur.base,
                            switchInCurve: AuraCurve.emphasized,
                            switchOutCurve: AuraCurve.emphasized,
                            transitionBuilder: (child, animation) =>
                                SizeTransition(
                                  sizeFactor: animation,
                                  alignment: Alignment.bottomCenter,
                                  child: FadeTransition(
                                    opacity: animation,
                                    child: child,
                                  ),
                                ),
                            child: (expanded || context.isMobile)
                                ? const SizedBox(
                                    key: ValueKey('visualizer-meters-hidden'),
                                    width: double.infinity,
                                  )
                                : Padding(
                                    key: const ValueKey('visualizer-meters'),
                                    padding: const EdgeInsets.only(
                                      top: AuraSpace.xl,
                                    ),
                                    child: VisualizerMeters(
                                      model: widget.model,
                                      active: active,
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // 浮动参数抽屉：淡入 + 右侧滑入，关闭时反向过渡
              VisualizerDrawerOverlay(
                open: _drawerOpen,
                config: config,
                onConfigChanged: (newCfg) {
                  if (newCfg.milkdropPresetPath != config.milkdropPresetPath) {
                    _milkdropPickGeneration++;
                  }
                  // 范围分流（2026-11-23）：预设档写当前风格覆盖表，
                  // 全局档写全局配置；显示值恒为生效配置。
                  if (_vizScopePreset) {
                    widget.model.setVisualizerStyleOverride(newCfg);
                  } else {
                    // [审查 Dart-F2] 全局档以原始全局为基底施加
                    // 改动字段，避免当前风格覆盖值被烤进全局。
                    widget.model.applyVisualizerEdit(newCfg);
                  }
                },
                onClose: _closeDrawer,
                onResetToDefaults: () {
                  // 复位按档：预设档 = 当前风格恢复跟随全局；
                  // 全局档 = 只复位调谐参数（审查 F5，user 裁定
                  // 2026-11-25：风格/歌词/MilkDrop 选择保留）。
                  if (_vizScopePreset) {
                    widget.model.clearVisualizerStyleOverride();
                  } else {
                    widget.model.resetVisualizerTuningToDefaults();
                  }
                },
                scopePreset: _vizScopePreset,
                onScopeChanged: (v) => setState(() => _vizScopePreset = v),
                hasStyleOverride: widget.model.visualizerHasStyleOverride,
                onBlockedPop: () =>
                    widget.model.postNotice(l.libChoiceMustPick),
              ),
            ],
          ),
        ),
      ),
    );
    // UX-VIZ-01：Android 返回键逐级回退（抽屉 → 菜单 → 还原档），
    // 沉浸/软件全屏都直接退回还原档，都无才放行给外壳根层
    // （回主页/退出由 shell 分区决定）。
    // 页面不在前台时不拦截，避免 IndexedStack 保活页吞掉别页的返回。
    return ValueListenableBuilder<bool>(
      valueListenable: _menuOpen,
      builder: (_, menuOpen, child) => PopScope(
        canPop:
            !active ||
            (!_drawerOpen &&
                !menuOpen &&
                _displayMode == VisualizerDisplayMode.restore),
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          // M-14：不在前台（IndexedStack 保活）时不消费别页的返回。
          if (widget.model.visiblePage.value != AppPage.visualizer) return;
          if (_drawerOpen) {
            _closeDrawer();
          } else if (_menuOpen.value) {
            _menuOpen.value = false;
          } else if (_displayMode != VisualizerDisplayMode.restore) {
            _applyDisplayMode(VisualizerDisplayMode.restore);
          }
        },
        child: child!,
      ),
      child: body,
    );
  }
}
