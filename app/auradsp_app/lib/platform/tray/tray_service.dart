/*
 * tray_service.dart — 系统托盘 / 关窗→托盘 / 开机自启 统一服务
 *
 * 职责（桌面集成，基于 window_manager + nativeapi 的 TrayIcon）：
 *   1. 托盘图标 + 工具提示（Windows: assets/tray_icon.ico 多尺寸；
 *      Linux: assets/tray_icon.png，SNI 面板只认 PNG，S5b）
 *   2. 关窗→托盘：setPreventClose 拦截 WM_CLOSE，隐藏窗口而非退出（音乐继续）
 *   3. 托盘交互：左键单击恢复窗口；右键菜单（显示主窗口 / 开机自启开关 / 退出）
 *   4. 开机自启：由 AutoStartPort 注入（Windows 实现 = platform/autostart/）
 *
 * 用法：main() 通过 PlatformAdapters.instance.window 调用 init()（engine 就绪前即可；
 * 失败只置 ready=false，不抛异常、不阻塞启动——非核心路径）。
 * 退出走托盘菜单「退出」或应用内退出（dispose 移除图标并放行）。
 */
import 'dart:async';
import 'dart:convert' show base64Encode;
import 'dart:io' show File, Platform;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:nativeapi/nativeapi.dart'
    show Application, ContextMenuTrigger, Image, Menu, MenuItem,
        MenuItemClickedEvent, MenuItemState, MenuItemType, TrayIcon,
        TrayIconClickedEvent;
import 'package:nativeapi_flutter/nativeapi_flutter.dart' show ImageAsset;
import 'package:window_manager/window_manager.dart';

import '../../core/error_sink.dart';
import '../platform_profile.dart';
import '../port/autostart.dart';
import '../port/window.dart';
import 'linux_sni_tray.dart';

/// Linux 托盘图标文件候选（按优先级）。AppImage/deb 的 bundle 布局是
/// `<exeDir>/data/flutter_assets/assets/tray_icon.png`；这里显式列候选，
/// 不依赖 nativeapi_flutter 内部只拼 data/flutter_assets 的单一假设。
@visibleForTesting
List<String> trayIconFileCandidates({
  required String executableDir,
  required String assetName,
}) {
  final sep = Platform.pathSeparator;
  final rel = assetName.replaceAll('/', sep);
  return [
    '$executableDir${sep}data${sep}flutter_assets$sep$rel',
    '$executableDir${sep}flutter_assets$sep$rel',
    '$executableDir${sep}data$sep$rel',
  ];
}

/// applyLocale 的去重/延迟裁定（APP3-08，纯逻辑可单测）：
/// 菜单未就绪时 locale 只登记待重放、不算已应用——旧实现先记
/// _curLocale 再写空菜单项，init 后同语言被去重吞掉、菜单永
/// 久停在英文标签。
enum TrayLocaleAction { ignore, defer, apply }

@visibleForTesting
class TrayLocaleGate {
  String _applied = '';

  TrayLocaleAction decide(String localeTag, {required bool menuReady}) {
    if (localeTag == _applied && menuReady) return TrayLocaleAction.ignore;
    return menuReady ? TrayLocaleAction.apply : TrayLocaleAction.defer;
  }

  void markApplied(String localeTag) => _applied = localeTag;

  void reset() => _applied = '';
}

/// 托盘服务（单例）。平台耦合实现（window_manager / nativeapi）。
/// 同时实现 WindowPort：core 侧只经可见性契约暂停高频泵。
class TrayService implements WindowPort {
  TrayService._();
  static final TrayService instance = TrayService._();

  TrayIcon? _icon;
  LinuxSniTray? _sni;
  bool _ready = false;

  /// 关窗行为偏好（第十二轮 A1）：默认 true（旧常驻行为）；
  /// AppModel 以 config.closeToTray 覆盖。托盘未就绪（_ready
  /// 为 false）时即使为 true 也不隐藏——无图标可恢复，隐藏即
  /// 僵尸进程，直接退出。
  bool _closeToTray = true;

  /// 解析到的主窗口（见 [_window]）。
  Window? _mainWindow;

  @override
  void setCloseToTray(bool value) => _closeToTray = value;

  /// 关窗裁定（窗口事件监听转发至此）：偏好开且托盘就绪 → 隐藏到
  /// 托盘并返回 true（监听据此 cancel 关窗请求）；否则走托盘退出同路
  /// （摘图标 + 进程退出）真正退出并返回 false。
  Future<bool> handleWindowClose() async {
    if (_closeToTray && _ready) {
      try {
        _window?.hide();
      } catch (e, st) {
        swallow(e, st);
      }
      setWindowVisible(false);
      return true;
    }
    await _quitApp();
    return false;
  }

  /// 主窗口（native API）。启动时解析一次并缓存：`getCurrent` 取的是
  /// 平台认为的「当前」（焦点）窗口——启动瞬间失焦或隐藏到托盘后可能解析
  /// 不到，缓存保证隐藏/恢复/退出始终作用在同一扇主窗口上（0.5.x 的 bridge
  /// 内部有同义回退，这里显式化）。`getAll` 兜底：进程内窗口少见，取首扇。
  Window? get _window => _mainWindow ??= _resolveMainWindow();

  Window? _resolveMainWindow() {
    final current = WindowManager.instance.getCurrent();
    if (current != null) return current;
    final all = WindowManager.instance.getAll();
    return all.isEmpty ? null : all.first;
  }

  /// 窗口事件（0.7 起 nativeapi 窗口核）：没有 `setPreventClose`——关窗请求由
  /// `WindowCloseRequestedEvent` 到达本监听，隐藏时 cancel。最小化只降应用层
  /// 可见性（窗口仍留在任务栏），恢复 / 最大化 / 聚焦 / 缩放 / 移动恢复可见
  /// （泵恢复高频）。
  Future<void> _onWindowEvent(WindowEvent event) async {
    switch (event) {
      case WindowCloseRequestedEvent():
        if (await handleWindowClose()) event.request.cancel();
      case WindowMinimizedEvent():
        setWindowVisible(false);
      case WindowRestoredEvent():
      case WindowMaximizedEvent():
      case WindowFocusedEvent():
      case WindowResizedEvent():
      case WindowMovedEvent():
        setWindowVisible(true);
      default:
        break;
    }
  }
  // 菜单项引用（label 是 live setter：applyLocale 运行时更新，无需重建菜单）
  MenuItem? _showItem;
  MenuItem? _autostartItem;
  MenuItem? _quitItem;
  Menu? _menu;
  final TrayLocaleGate _localeGate = TrayLocaleGate();
  ({String tag, String show, String autostart, String quit})? _pendingLocale;

  /// 自启端口（组合根在 adapters 装配后注入，避免 tray ↔ adapters 循环依赖）。
  AutoStartPort? _autoStart;

  void bindAutoStart(AutoStartPort port) => _autoStart = port;

  /// 逼托盘宿主重读菜单布局（仅 Linux）。
  ///
  /// nativeapi 0.5.10 的 Linux dbusmenu 后端从不发
  /// ItemsPropertiesUpdated：菜单项状态写入只改 GTK 部件本身，
  /// KDE/XFCE 面板的菜单模型收不到通知，便一直显示首次抓取的
  /// 勾选（2026-12-10 协议级实证：点击后宿主重读 GetLayout 能读到
  /// 新状态，但全程零信号）。重设同一菜单会让原生侧自增布局
  /// revision 并发 LayoutUpdated，宿主据此整表重读、勾选归位。
  void _refreshTrayMenu() {
    if (!PlatformProfile.isLinux) return;
    final sni = _sni;
    if (sni != null) {
      unawaited(sni.refreshMenu());
      return;
    }
    final icon = _icon, menu = _menu;
    if (icon != null && menu != null) icon.setContextMenu(menu);
  }

  /// 是否已初始化（供 UI 判断托盘/自启可用）
  bool get ready => _ready;

  Future<Uint8List?> _loadLinuxIconAsset(String assetName) async {
    for (final path in trayIconFileCandidates(
      executableDir: PlatformProfile.executableDir,
      assetName: assetName,
    )) {
      try {
        final file = File(path);
        if (!file.existsSync()) continue;
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) return bytes;
      } catch (e, st) {
        swallow(e, st);
      }
    }
    try {
      final data = await rootBundle.load(assetName);
      return Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } catch (e, st) {
      swallow(e, st);
    }
    return null;
  }

  /// 从高分辨率母版生成 SNI 各目标尺寸（22/24/32/48/64/96）的 PNG 与
  /// ARGB32。旧实现直接把 48px 贴边源图原样塞进所有 hicolor 目录，
  /// 面板按错误尺寸加载且内容贴边被裁剪（L-07）。
  Future<List<LinuxSniIcon>> _buildLinuxSniIcons(Uint8List masterBytes) async {
    const sizes = [22, 24, 32, 48, 64, 96];
    final icons = <LinuxSniIcon>[];
    for (final size in sizes) {
      ui.Codec? codec;
      ui.Image? image;
      try {
        codec = await ui.instantiateImageCodec(
          masterBytes,
          targetWidth: size,
          targetHeight: size,
        );
        final frame = await codec.getNextFrame();
        image = frame.image;
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final raw = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (png == null || raw == null) continue;
        final pngBytes = Uint8List.fromList(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
        final rgba = raw.buffer.asUint8List(
          raw.offsetInBytes,
          raw.lengthInBytes,
        );
        final argb = Uint8List(size * size * 4);
        for (var i = 0, o = 0;
            i + 3 < rgba.length && o + 3 < argb.length;
            i += 4, o += 4) {
          argb[o] = rgba[i + 3];
          argb[o + 1] = rgba[i];
          argb[o + 2] = rgba[i + 1];
          argb[o + 3] = rgba[i + 2];
        }
        icons.add(LinuxSniIcon(
          size: size,
          pngBytes: pngBytes,
          argbPixels: argb,
        ));
      } catch (e, st) {
        swallow(e, st);
      } finally {
        image?.dispose();
        codec?.dispose();
      }
    }
    return icons;
  }

  void _replayPendingLocale() {
    final pending = _pendingLocale;
    if (pending != null) {
      _pendingLocale = null;
      applyLocale(pending.tag, pending.show, pending.autostart, pending.quit);
    }
  }

  /// Linux 专用 SNI 后端：ayatana-indicator-application 只读
  /// IconName/IconThemePath（nativeapi 的 IconName 恒为空会显示缺图）。
  Future<bool> _initLinuxSni() async {
    final master = await _loadLinuxIconAsset('assets/tray_icon_256.png') ??
        await _loadLinuxIconAsset('assets/tray_icon.png');
    if (master == null) return false;
    final icons = await _buildLinuxSniIcons(master);
    if (icons.isEmpty) return false;
    final sni = LinuxSniTray(
      onShowWindow: _showWindow,
      onQuit: _quitApp,
      onAutostartToggle: () async {
        final cur = _autoStart?.enabled ?? false;
        _autoStart?.setEnabled(!cur);
        _sni?.setAutostartEnabled(_autoStart?.enabled ?? false);
      },
      isAutostartEnabled: () => _autoStart?.enabled ?? false,
      iconName: 'auradsp',
      icons: icons,
    );
    final ok = await sni.start();
    if (!ok) return false;
    _sni = sni;
    _autoStart?.enabledListenable.addListener(() {
      _sni?.setAutostartEnabled(_autoStart?.enabled ?? false);
    });
    _ready = true;
    _replayPendingLocale();
    return true;
  }

  Future<Image?> _loadTrayIcon() async {
    if (!PlatformProfile.isLinux) {
      return ImageAsset.fromAsset('assets/tray_icon.ico');
    }
    const assetName = 'assets/tray_icon.png';
    for (final path in trayIconFileCandidates(
      executableDir: PlatformProfile.executableDir,
      assetName: assetName,
    )) {
      if (!File(path).existsSync()) continue;
      final img = Image.fromFile(path);
      if (img != null) return img;
    }
    try {
      final data = await rootBundle.load(assetName);
      final b64 = base64Encode(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      final img = Image.fromBase64('data:image/png;base64,$b64');
      if (img != null) return img;
    } catch (e, st) {
      swallow(e, st);
    }
    return null;
  }

  /// 初始化托盘 + 关窗拦截；任何一步失败只置 _ready=false，不抛（非核心路径）。
  /// 移动端没有桌面窗口/托盘：直接返回（isWindowVisible 保持 true，UI 不受影响）。
  /// [startInTray] 为 true 时表示开机自启静默模式，启动后窗口保持隐藏在托盘。
  @override
  Future<void> init({bool startInTray = false}) async {
    if (!PlatformProfile.supportsWindowManagement) {
      _ready = false;
      return;
    }
    if (startInTray) {
      isWindowVisible.value = false;
    }
    try {
      // 1) 窗口事件：关窗请求（隐藏到托盘或退出）+ 可见性跟随。
      // 0.7 没有 setPreventClose：拦截 = 监听关窗请求并按偏好 cancel。
      final window = _window;
      window?.addListener(_onWindowEvent);
      if (startInTray) {
        window?.hide();
      }

      if (PlatformProfile.isLinux && await _initLinuxSni()) {
        return;
      }

      // 2) 托盘图标
      // 先在创建 SNI 项之前解码图标，缩短「已注册但还没设图标」的窗口：
      // 部分面板在注册瞬间抓取 IconPixmap，抓到空数组后会一直显示缺图
      // 占位（x11/xface）。Linux 额外支持从 Flutter 资产字节 base64
      // 解码，绕开 AppImage 挂载目录路径差异/文件读取失败。
      final trayImage = await _loadTrayIcon();
      final icon = TrayIcon.create();
      if (icon == null) return;
      // 图标格式按平台：Windows 用 .ico（多尺寸），Linux 的
      // StatusNotifierItem 面板普遍只认 PNG（S5b；源图 design/logo/icons/
      // auradsp-tray-48.png）。左键恢复窗口走下方 TrayIconClickedEvent
      // 监听——nativeapi 的 Linux 实现把 SNI 的 Activate（主键点击）
      // 映射为该事件；右键菜单为所有桌面环境的保底路径（R10 登记）。
      icon.icon = trayImage;
      icon.setTooltip('AuraDSP');
      icon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);

      // 3) 托盘菜单（右键）
      final menu = Menu.create()!;
      _menu = menu;

      final showItem = MenuItem.createWithLabelAndType(
        'Show Main Window', MenuItemType.normal)!;
      showItem.addListener((event) {
        if (event is MenuItemClickedEvent) _showWindow();
      });
      menu.addItem(showItem);
      _showItem = showItem;
      menu.addSeparator();

      final autostartItem = MenuItem.createWithLabelAndType(
        'Launch at login', MenuItemType.checkbox)!;
      final autostartOn = _autoStart?.enabled ?? false;
      autostartItem.state =
          autostartOn ? MenuItemState.checked : MenuItemState.unchecked;
      autostartItem.addListener((event) {
        if (event is MenuItemClickedEvent) {
          final cur = _autoStart?.enabled ?? false;
          _autoStart?.setEnabled(!cur);
          // 显式回写勾选（2026-12-10 user 实测反相）：原生侧点击可能
          // 自行翻转勾选显示，与下方 listenable 回写竞合、一旦错位即
          // 稳定反相；点击后以端口真实状态当场钉定，单一真相。
          final on = _autoStart?.enabled ?? false;
          autostartItem.state =
              on ? MenuItemState.checked : MenuItemState.unchecked;
          _refreshTrayMenu();
        }
      });
      // 监听自启动状态，保持托盘菜单与设置页实时同步
      _autoStart?.enabledListenable.addListener(() {
        final on = _autoStart?.enabled ?? false;
        autostartItem.state =
            on ? MenuItemState.checked : MenuItemState.unchecked;
        _refreshTrayMenu();
      });
      menu.addItem(autostartItem);
      _autostartItem = autostartItem;
      menu.addSeparator();

      final quitItem = MenuItem.createWithLabelAndType(
        'Quit', MenuItemType.normal)!;
      quitItem.addListener((event) {
        if (event is MenuItemClickedEvent) _quitApp();
      });
      menu.addItem(quitItem);
      _quitItem = quitItem;

      icon.setContextMenu(menu);
      // Linux 实机（Xubuntu 24.04 / XFCE 4.18，2026-11-02）：systray 插件
      // 默认 menu-is-primary=true，左键打开的是本菜单而不是 SNI Activate；
      // 置 false 后该插件也不转发 Activate（ItemIsMenu=false 已正确设置）。
      // 故 XFCE 上「显示主窗口」是可靠恢复路径；GNOME/KDE 等按
      // ItemIsMenu=false 走 Activate，仍由下方监听恢复窗口。
      icon.addListener((event) {
        if (event is TrayIconClickedEvent) _showWindow();
      });
      icon.setVisible(true);

      _icon = icon;
      _ready = true;
      // APP3-08：init 前到达的 locale 在此重放（菜单项已就绪）。
      _replayPendingLocale();
    } catch (e, st) {
      swallow(e, st);
      _ready = false;
    }
  }

  final ValueNotifier<bool> isWindowVisible = ValueNotifier<bool>(true);

  @override
  ValueListenable<bool> get visibleListenable => isWindowVisible;

  @override
  bool get isVisible => isWindowVisible.value;

  @override
  void setVisible(bool visible) => setWindowVisible(visible);

  @override
  bool get supportsFullScreen => PlatformProfile.supportsWindowManagement;

  @override
  Future<void> setFullScreen(bool enabled) async {
    if (!supportsFullScreen) return;
    try {
      _window?.isFullScreen = enabled;
      // 全屏切换后把焦点还给窗口，避免桌面端 Esc/F11 键事件丢失。
      _window?.focus();
    } catch (e, st) {
      swallow(e, st);
    }
  }

  @override
  Future<void> show() => _showWindow();

  void setWindowVisible(bool visible) {
    if (isWindowVisible.value == visible) return;
    isWindowVisible.value = visible;
  }

  /// 从托盘恢复主窗口（还原最小化 + 显示 + 前台）
  Future<void> _showWindow() async {
    setWindowVisible(true);
    try {
      final window = _window;
      window?.restore();
      window?.show();
      window?.focus();
    } catch (e, st) { swallow(e, st); }
  }

  Future<void> _quitApp() async {
    // 先发退出，再尽力清理托盘资源：DBus 注销/关连接可能等待面板回复，
    // 旧实现先 await dispose 再 quit，托盘退出会卡顿数秒（L-07）。
    try {
      Application.instance.quit(0);
    } catch (e, st) {
      swallow(e, st);
    }
    unawaited(
      dispose().timeout(const Duration(milliseconds: 300), onTimeout: () {}),
    );
  }

  /// 移除托盘图标（退出时调用）
  /// 应用当前语言到托盘菜单（label live 更新；去重防无谓重建）。
  /// 由 MaterialApp.builder 在 locale 变化时调用（有 context 可取 l10n）。
  @override
  void applyLocale(String localeTag, String showText, String autostartText,
      String quitText) {
    final sni = _sni;
    final menuReady = sni != null
        ? sni.isReady
        : (_showItem != null && _autostartItem != null && _quitItem != null);
    switch (_localeGate.decide(localeTag, menuReady: menuReady)) {
      case TrayLocaleAction.ignore:
        return;
      case TrayLocaleAction.defer:
        _pendingLocale = (
          tag: localeTag,
          show: showText,
          autostart: autostartText,
          quit: quitText,
        );
        return;
      case TrayLocaleAction.apply:
        if (sni != null) {
          sni.updateLabels(LinuxSniMenuLabels(
            show: showText,
            autostart: autostartText,
            quit: quitText,
          ));
        } else {
          _showItem!.label = showText;
          _autostartItem!.label = autostartText;
          _quitItem!.label = quitText;
        }
        _localeGate.markApplied(localeTag);
        // APP3-08：label 写入与勾选写入同理——nativeapi Linux
        // dbusmenu 不发条目变更通知，不重设菜单宿主就停在旧语言。
        _refreshTrayMenu();
    }
  }

  @override
  Future<void> dispose() async {
    final sni = _sni;
    _sni = null;
    if (sni != null) await sni.dispose();
    _icon?.dispose();
    _icon = null;
    _menu = null;
    _showItem = _autostartItem = _quitItem = null;
    _pendingLocale = null;
    _localeGate.reset();
    _ready = false;
  }
}
