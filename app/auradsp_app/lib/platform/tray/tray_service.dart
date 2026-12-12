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
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:nativeapi/nativeapi.dart'
    show ContextMenuTrigger, Menu, MenuItem, MenuItemClickedEvent,
        MenuItemState, MenuItemType, TrayIcon, TrayIconClickedEvent;
import 'package:nativeapi_flutter/nativeapi_flutter.dart' show ImageAsset;
import 'package:window_manager/window_manager.dart';

import '../../core/error_sink.dart';
import '../platform_profile.dart';
import '../port/autostart.dart';
import '../port/window.dart';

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
  bool _ready = false;

  /// 关窗行为偏好（第十二轮 A1）：默认 true（旧常驻行为）；
  /// AppModel 以 config.closeToTray 覆盖。托盘未就绪（_ready
  /// 为 false）时即使为 true 也不隐藏——无图标可恢复，隐藏即
  /// 僵尸进程，直接退出。
  bool _closeToTray = true;

  @override
  void setCloseToTray(bool value) => _closeToTray = value;

  /// 关窗裁定（_WindowCloseListener 转发至此）：偏好开且托盘
  /// 就绪 → 隐藏到托盘；否则走托盘退出同路（摘图标 + 销毁
  /// 窗口）真正退出。
  Future<void> handleWindowClose() async {
    if (_closeToTray && _ready) {
      try {
        await WindowManager.instance.hide();
      } catch (e, st) {
        swallow(e, st);
      }
      setWindowVisible(false);
    } else {
      await _quitApp();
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
    final icon = _icon, menu = _menu;
    if (icon != null && menu != null) icon.setContextMenu(menu);
  }

  /// 是否已初始化（供 UI 判断托盘/自启可用）
  bool get ready => _ready;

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
      // 1) 窗口管理器：拦截关闭 → 隐藏到托盘
      await WindowManager.instance.ensureInitialized();
      await WindowManager.instance.setPreventClose(true);
      WindowManager.instance.addListener(_WindowCloseListener());
      if (startInTray) {
        await WindowManager.instance.hide();
      }

      // 2) 托盘图标
      final icon = TrayIcon.create();
      if (icon == null) return;
      // 图标格式按平台：Windows 用 .ico（多尺寸），Linux 的
      // StatusNotifierItem 面板普遍只认 PNG（S5b；源图 design/logo/icons/
      // auradsp-tray-48.png）。左键恢复窗口走下方 TrayIconClickedEvent
      // 监听——nativeapi 的 Linux 实现把 SNI 的 Activate（主键点击）
      // 映射为该事件；右键菜单为所有桌面环境的保底路径（R10 登记）。
      icon.icon = ImageAsset.fromAsset(
        PlatformProfile.isLinux
            ? 'assets/tray_icon.png'
            : 'assets/tray_icon.ico',
      );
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
      final pending = _pendingLocale;
      if (pending != null) {
        _pendingLocale = null;
        applyLocale(pending.tag, pending.show, pending.autostart, pending.quit);
      }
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
      await WindowManager.instance.setFullScreen(enabled);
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
      await WindowManager.instance.restore();
      await WindowManager.instance.show();
      await WindowManager.instance.focus();
    } catch (e, st) { swallow(e, st); }
  }

  Future<void> _quitApp() async {
    await dispose();
    await WindowManager.instance.destroy();
  }

  /// 移除托盘图标（退出时调用）
  /// 应用当前语言到托盘菜单（label live 更新；去重防无谓重建）。
  /// 由 MaterialApp.builder 在 locale 变化时调用（有 context 可取 l10n）。
  @override
  void applyLocale(String localeTag, String showText, String autostartText,
      String quitText) {
    final menuReady = _showItem != null && _autostartItem != null && _quitItem != null;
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
        _showItem!.label = showText;
        _autostartItem!.label = autostartText;
        _quitItem!.label = quitText;
        _localeGate.markApplied(localeTag);
        // APP3-08：label 写入与勾选写入同理——nativeapi Linux
        // dbusmenu 不发条目变更通知，不重设菜单宿主就停在旧语言。
        _refreshTrayMenu();
    }
  }

  @override
  Future<void> dispose() async {
    _icon?.dispose();
    _icon = null;
    _menu = null;
    _showItem = _autostartItem = _quitItem = null;
    _pendingLocale = null;
    _localeGate.reset();
    _ready = false;
  }
}

/// 关窗拦截：setPreventClose 后用户点关闭触发 onWindowClose 而非退出，
/// 裁定转发 TrayService.handleWindowClose（偏好 + 托盘就绪与否决定
/// 隐藏到托盘还是直接退出）。退出也可走托盘菜单。
class _WindowCloseListener extends WindowListener {
  @override
  void onWindowClose() async {
    await TrayService.instance.handleWindowClose();
  }

  @override
  void onWindowMinimize() {
    TrayService.instance.setWindowVisible(false);
  }

  @override
  void onWindowRestore() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowMaximize() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowUnmaximize() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowFocus() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowResize() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowResized() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowMove() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowMoved() {
    TrayService.instance.setWindowVisible(true);
  }

  @override
  void onWindowEvent(String eventName) {
    switch (eventName) {
      case 'hide':
      case 'minimize':
        TrayService.instance.setWindowVisible(false);
        break;
      case 'show':
      case 'restore':
      case 'maximize':
      case 'unmaximize':
      case 'focus':
      case 'resize':
      case 'resized':
      case 'move':
      case 'moved':
        TrayService.instance.setWindowVisible(true);
        break;
    }
  }
}
