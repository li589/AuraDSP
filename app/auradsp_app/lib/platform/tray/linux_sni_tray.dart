// linux_sni_tray.dart — Linux StatusNotifierItem + dbusmenu 托盘后端。
//
// 背景（2026-12-31 第八轮 L-07 真机定罪）：
// nativeapi 0.6.3 的 Linux SNI 实现把 IconName 硬编码为空串、只暴露
// IconPixmap；Ubuntu/Xubuntu 的 ayatana-indicator-application 只把
// IconName + IconThemePath 传给面板，空 IconName 会被面板渲染成
// image-missing（红色禁止符号）。因此 Linux 托盘改由本文件直接用
// dbus 包导出 SNI：图标写入运行期 icon 主题目录并同时提供 IconName /
// IconThemePath / IconPixmap，菜单用 com.canonical.dbusmenu 导出。
import 'dart:async';
import 'dart:io';

import 'package:dbus/dbus.dart';

import '../../core/error_sink.dart';

class LinuxSniMenuLabels {
  final String show;
  final String autostart;
  final String quit;
  const LinuxSniMenuLabels({
    required this.show,
    required this.autostart,
    required this.quit,
  });
}

/// 单个尺寸的托盘图标（PNG 字节写 hicolor 主题目录 + ARGB32 进 IconPixmap）。
class LinuxSniIcon {
  final int size;
  final List<int> pngBytes;
  final List<int> argbPixels;

  const LinuxSniIcon({
    required this.size,
    required this.pngBytes,
    required this.argbPixels,
  });
}

class LinuxSniTray {
  LinuxSniTray({
    required this.onShowWindow,
    required this.onQuit,
    required this.onAutostartToggle,
    required this.isAutostartEnabled,
    required this.iconName,
    required this.icons,
  });

  final Future<void> Function() onShowWindow;
  final Future<void> Function() onQuit;
  final Future<void> Function() onAutostartToggle;
  final bool Function() isAutostartEnabled;

  final String iconName;
  final List<LinuxSniIcon> icons;

  DBusClient? _client;
  _SniItemObject? _item;
  _SniMenuObject? _menu;
  Directory? _iconThemeDir;
  String _busName = '';
  bool _disposed = false;
  LinuxSniMenuLabels _labels = const LinuxSniMenuLabels(
    show: 'Show Main Window',
    autostart: 'Launch at login',
    quit: 'Quit',
  );

  bool get isReady => _item != null && _client != null;

  Future<bool> start() async {
    if (_disposed) return false;
    try {
      final iconDir = _prepareIconThemeDir();
      final client = DBusClient.session();
      _client = client;
      _busName = 'org.kde.StatusNotifierItem-$pid-1';
      final reply = await client.requestName(
        _busName,
        flags: {DBusRequestNameFlag.doNotQueue},
      );
      if (reply != DBusRequestNameReply.primaryOwner &&
          reply != DBusRequestNameReply.alreadyOwner) {
        await client.close();
        _client = null;
        return false;
      }
      final item = _SniItemObject(
        tray: this,
        iconName: iconName,
        iconThemePath: iconDir.path,
        iconPixmap: _buildIconPixmapVariant(),
        labels: _labels,
        autostartEnabled: isAutostartEnabled(),
      );
      final menu = _SniMenuObject(tray: this);
      _item = item;
      _menu = menu;
      await client.registerObject(item);
      await client.registerObject(menu);
      await _registerWithWatcher(client);
      return true;
    } catch (e, st) {
      swallow(e, st);
      await dispose();
      return false;
    }
  }

  Directory _prepareIconThemeDir() {
    final runtime = Platform.environment['XDG_RUNTIME_DIR'];
    final base = (runtime != null && runtime.isNotEmpty)
        ? runtime
        : Directory.systemTemp.path;
    final dir = Directory('$base/auradsp-tray-icons-$pid');
    dir.createSync(recursive: true);
    // ayatana-indicator-application 把 IconThemePath 追加进 GtkIconTheme
    // 搜索路径，GTK 按 `<主题>/<尺寸>/apps/<name>.png` 查找；同时保留
    // 扁平路径兼容直接按目录取图的宿主。
    // 每个尺寸写真正对应分辨率的 PNG（旧实现把同一张 48px 图复制进
    // 32/48/64 三个目录，面板按错误尺寸加载会被拉伸/裁剪）。
    LinuxSniIcon pick(int size) {
      var best = icons.first;
      var bestDelta = (best.size - size).abs();
      for (final icon in icons) {
        final delta = (icon.size - size).abs();
        if (delta < bestDelta) {
          best = icon;
          bestDelta = delta;
        }
      }
      return best;
    }

    final flat = pick(48);
    final png = File('${dir.path}/$iconName.png');
    png.writeAsBytesSync(flat.pngBytes, flush: true);
    for (final size in const [22, 24, 32, 48, 64, 96]) {
      final icon = pick(size);
      final themed = File(
        '${dir.path}/hicolor/${size}x$size/apps/$iconName.png',
      );
      themed.parent.createSync(recursive: true);
      themed.writeAsBytesSync(icon.pngBytes, flush: true);
    }
    _iconThemeDir = dir;
    return dir;
  }

  DBusValue _buildIconPixmapVariant() {
    final sorted = [...icons]..sort((a, b) => a.size.compareTo(b.size));
    return DBusArray(DBusSignature('(iiay)'), [
      for (final icon in sorted)
        if (icon.size > 0 && icon.argbPixels.isNotEmpty)
          DBusStruct([
            DBusInt32(icon.size),
            DBusInt32(icon.size),
            DBusArray.byte(icon.argbPixels),
          ]),
    ]);
  }

  Future<void> _registerWithWatcher(DBusClient client) async {
    for (final service in const [
      'org.kde.StatusNotifierWatcher',
      'com.canonical.StatusNotifierWatcher',
    ]) {
      try {
        if (!await client.nameHasOwner(service)) continue;
        await client.callMethod(
          destination: service,
          path: const DBusObjectPath.unchecked('/StatusNotifierWatcher'),
          interface: service,
          name: 'RegisterStatusNotifierItem',
          values: [DBusString(_busName)],
        );
        return;
      } catch (e, st) {
        swallow(e, st);
      }
    }
  }

  void updateLabels(LinuxSniMenuLabels labels) {
    _labels = labels;
    final menu = _menu;
    final item = _item;
    if (menu == null || item == null) return;
    item.labels = labels;
    unawaited(menu.notifyLayoutChanged());
  }

  void setAutostartEnabled(bool enabled) {
    final item = _item;
    final menu = _menu;
    if (item == null || menu == null) return;
    item.autostartEnabled = enabled;
    unawaited(menu.notifyItemPropertiesChanged(_SniMenuObject.autostartId));
  }

  Future<void> refreshMenu() async {
    final menu = _menu;
    if (menu != null) await menu.notifyLayoutChanged();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final client = _client;
    final item = _item;
    final menu = _menu;
    _client = null;
    _item = null;
    _menu = null;
    try {
      if (client != null) {
        // 退出路径不能卡在 DBus 往返上：注销/关连接各设上限，超时后
        // 由进程退出释放总线名（L-07 退出卡顿）。
        final pending = <Future<void>>[
          if (item != null) client.unregisterObject(item),
          if (menu != null) client.unregisterObject(menu),
        ];
        if (pending.isNotEmpty) {
          await Future.wait(pending).timeout(const Duration(milliseconds: 250));
        }
        await client.close().timeout(const Duration(milliseconds: 250));
      }
    } catch (e, st) {
      swallow(e, st);
    }
    try {
      _iconThemeDir?.deleteSync(recursive: true);
    } catch (e, st) {
      swallow(e, st);
    }
    _iconThemeDir = null;
  }
}

class _SniItemObject extends DBusObject {
  _SniItemObject({
    required this.tray,
    required this.iconName,
    required this.iconThemePath,
    required this.iconPixmap,
    required this.labels,
    required this.autostartEnabled,
  }) : super(const DBusObjectPath.unchecked('/StatusNotifierItem'));

  final LinuxSniTray tray;
  final String iconName;
  final String iconThemePath;
  final DBusValue iconPixmap;
  LinuxSniMenuLabels labels;
  bool autostartEnabled;

  static const _iface = 'org.kde.StatusNotifierItem';

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectMethod m(String name, List<DBusIntrospectArgument> args) =>
        DBusIntrospectMethod(name, args: args);
    return [
      DBusIntrospectInterface(
        _iface,
        methods: [
          m('ContextMenu', [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'x'),
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'y'),
          ]),
          m('Activate', [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'x'),
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'y'),
          ]),
          m('SecondaryActivate', [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'x'),
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'y'),
          ]),
          m('Scroll', [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'delta'),
            DBusIntrospectArgument(DBusSignature('s'), DBusArgumentDirection.in_, name: 'orientation'),
          ]),
        ],
        signals: [
          DBusIntrospectSignal('NewIcon'),
          DBusIntrospectSignal('NewIconThemePath', args: [
            DBusIntrospectArgument(DBusSignature('s'), DBusArgumentDirection.out),
          ]),
          DBusIntrospectSignal('NewAttentionIcon'),
          DBusIntrospectSignal('NewStatus', args: [
            DBusIntrospectArgument(DBusSignature('s'), DBusArgumentDirection.out),
          ]),
          DBusIntrospectSignal('NewToolTip'),
          DBusIntrospectSignal('NewTitle'),
          DBusIntrospectSignal('XAyatanaNewLabel', args: [
            DBusIntrospectArgument(DBusSignature('s'), DBusArgumentDirection.out),
            DBusIntrospectArgument(DBusSignature('s'), DBusArgumentDirection.out),
          ]),
        ],
        properties: [
          for (final name in const [
            'Category',
            'Id',
            'Title',
            'Status',
            'IconName',
            'OverlayIconName',
            'AttentionIconName',
            'AttentionMovieName',
            'IconThemePath',
            'XAyatanaLabel',
            'XAyatanaLabelGuide',
            'IconAccessibleDesc',
            'AttentionAccessibleDesc',
          ])
            DBusIntrospectProperty(name, DBusSignature('s'),
                access: DBusPropertyAccess.read),
          DBusIntrospectProperty('WindowId', DBusSignature('i'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('ItemIsMenu', DBusSignature('b'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('Menu', DBusSignature('o'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('XAyatanaOrderingIndex', DBusSignature('u'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('IconPixmap', DBusSignature('a(iiay)'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('OverlayIconPixmap', DBusSignature('a(iiay)'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('AttentionIconPixmap', DBusSignature('a(iiay)'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('ToolTip', DBusSignature('(sa(iiay)ss)'),
              access: DBusPropertyAccess.read),
        ],
      ),
    ];
  }

  DBusValue _emptyPixmap() => DBusArray(DBusSignature('(iiay)'), const []);

  @override
  Future<DBusMethodResponse> getProperty(
      String interface, String name) async {
    if (interface != _iface) return DBusMethodErrorResponse.unknownInterface();
    switch (name) {
      case 'Category':
        return DBusGetPropertyResponse(const DBusString('ApplicationStatus'));
      case 'Id':
        return DBusGetPropertyResponse(const DBusString('auradsp'));
      case 'Title':
        return DBusGetPropertyResponse(const DBusString('AuraDSP'));
      case 'Status':
        return DBusGetPropertyResponse(const DBusString('Active'));
      case 'WindowId':
        return DBusGetPropertyResponse(const DBusInt32(0));
      case 'IconName':
        return DBusGetPropertyResponse(DBusString(iconName));
      case 'IconThemePath':
        return DBusGetPropertyResponse(DBusString(iconThemePath));
      case 'IconPixmap':
        return DBusGetPropertyResponse(iconPixmap);
      case 'OverlayIconName':
      case 'AttentionIconName':
      case 'AttentionMovieName':
      case 'XAyatanaLabel':
      case 'XAyatanaLabelGuide':
      case 'IconAccessibleDesc':
      case 'AttentionAccessibleDesc':
        return DBusGetPropertyResponse(const DBusString(''));
      case 'OverlayIconPixmap':
      case 'AttentionIconPixmap':
        return DBusGetPropertyResponse(_emptyPixmap());
      case 'ToolTip':
        return DBusGetPropertyResponse(DBusStruct([
          const DBusString(''),
          _emptyPixmap(),
          const DBusString('AuraDSP'),
          const DBusString(''),
        ]));
      case 'ItemIsMenu':
        return DBusGetPropertyResponse(const DBusBoolean(false));
      case 'Menu':
        return DBusGetPropertyResponse(
            const DBusObjectPath.unchecked('/StatusNotifierItem/Menu'));
      case 'XAyatanaOrderingIndex':
        return DBusGetPropertyResponse(const DBusUint32(0));
      default:
        return DBusMethodErrorResponse.unknownProperty();
    }
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface != _iface) return DBusMethodErrorResponse.unknownInterface();
    return DBusGetAllPropertiesResponse({
      'Category': const DBusString('ApplicationStatus'),
      'Id': const DBusString('auradsp'),
      'Title': const DBusString('AuraDSP'),
      'Status': const DBusString('Active'),
      'WindowId': const DBusInt32(0),
      'IconName': DBusString(iconName),
      'IconThemePath': DBusString(iconThemePath),
      'IconPixmap': iconPixmap,
      'OverlayIconName': const DBusString(''),
      'OverlayIconPixmap': _emptyPixmap(),
      'AttentionIconName': const DBusString(''),
      'AttentionIconPixmap': _emptyPixmap(),
      'AttentionMovieName': const DBusString(''),
      'XAyatanaLabel': const DBusString(''),
      'XAyatanaLabelGuide': const DBusString(''),
      'IconAccessibleDesc': const DBusString(''),
      'AttentionAccessibleDesc': const DBusString(''),
      'ToolTip': DBusStruct([
        const DBusString(''),
        _emptyPixmap(),
        const DBusString('AuraDSP'),
        const DBusString(''),
      ]),
      'ItemIsMenu': const DBusBoolean(false),
      'Menu': const DBusObjectPath.unchecked('/StatusNotifierItem/Menu'),
      'XAyatanaOrderingIndex': const DBusUint32(0),
    });
  }

  @override
  Future<DBusMethodResponse> setProperty(
          String interface, String name, DBusValue value) async =>
      interface == _iface
          ? DBusMethodErrorResponse.propertyReadOnly()
          : DBusMethodErrorResponse.unknownInterface();

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _iface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'Activate':
        unawaited(tray.onShowWindow());
        return DBusMethodSuccessResponse();
      case 'ContextMenu':
      case 'SecondaryActivate':
      case 'Scroll':
        return DBusMethodSuccessResponse();
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }
}

class _SniMenuObject extends DBusObject {
  _SniMenuObject({required this.tray})
      : super(const DBusObjectPath.unchecked('/StatusNotifierItem/Menu'));

  final LinuxSniTray tray;
  static const _iface = 'com.canonical.dbusmenu';
  static const int rootId = 0;
  static const int showId = 1;
  static const int sep1Id = 2;
  static const int autostartId = 3;
  static const int sep2Id = 4;
  static const int quitId = 5;

  int _revision = 1;

  @override
  List<DBusIntrospectInterface> introspect() {
    return [
      DBusIntrospectInterface(
        _iface,
        methods: [
          DBusIntrospectMethod('GetLayout', args: [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'parentId'),
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'recursionDepth'),
            DBusIntrospectArgument(DBusSignature('as'), DBusArgumentDirection.in_, name: 'propertyNames'),
            DBusIntrospectArgument(DBusSignature('u'), DBusArgumentDirection.out, name: 'revision'),
            DBusIntrospectArgument(DBusSignature('(ia{sv}av)'), DBusArgumentDirection.out, name: 'layout'),
          ]),
          DBusIntrospectMethod('GetGroupProperties', args: [
            DBusIntrospectArgument(DBusSignature('ai'), DBusArgumentDirection.in_, name: 'ids'),
            DBusIntrospectArgument(DBusSignature('as'), DBusArgumentDirection.in_, name: 'propertyNames'),
            DBusIntrospectArgument(DBusSignature('a(ia{sv})'), DBusArgumentDirection.out, name: 'properties'),
          ]),
          DBusIntrospectMethod('GetProperty', args: [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'id'),
            DBusIntrospectArgument(DBusSignature('s'), DBusArgumentDirection.in_, name: 'name'),
            DBusIntrospectArgument(DBusSignature('v'), DBusArgumentDirection.out, name: 'value'),
          ]),
          DBusIntrospectMethod('Event', args: [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'id'),
            DBusIntrospectArgument(DBusSignature('s'), DBusArgumentDirection.in_, name: 'eventId'),
            DBusIntrospectArgument(DBusSignature('v'), DBusArgumentDirection.in_, name: 'data'),
            DBusIntrospectArgument(DBusSignature('u'), DBusArgumentDirection.in_, name: 'timestamp'),
          ]),
          // L-07：libdbusmenu-gtk / xfce4-indicator-plugin 点击菜单项走
          // EventGroup 批量事件而不是 Event；此前未实现导致点击无反应。
          DBusIntrospectMethod('EventGroup', args: [
            DBusIntrospectArgument(DBusSignature('a(isvu)'),
                DBusArgumentDirection.in_, name: 'events'),
            DBusIntrospectArgument(DBusSignature('ai'),
                DBusArgumentDirection.out, name: 'idErrors'),
          ]),
          DBusIntrospectMethod('AboutToShow', args: [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: 'id'),
            DBusIntrospectArgument(DBusSignature('b'), DBusArgumentDirection.out, name: 'needUpdate'),
          ]),
          DBusIntrospectMethod('AboutToShowGroup', args: [
            DBusIntrospectArgument(DBusSignature('ai'), DBusArgumentDirection.in_, name: 'ids'),
            DBusIntrospectArgument(DBusSignature('ai'), DBusArgumentDirection.out, name: 'updatesNeeded'),
            DBusIntrospectArgument(DBusSignature('ai'), DBusArgumentDirection.out, name: 'idErrors'),
          ]),
        ],
        signals: [
          DBusIntrospectSignal('ItemsPropertiesUpdated', args: [
            DBusIntrospectArgument(DBusSignature('a(ia{sv})'), DBusArgumentDirection.out, name: 'updatedProps'),
            DBusIntrospectArgument(DBusSignature('a(ias)'), DBusArgumentDirection.out, name: 'removedProps'),
          ]),
          DBusIntrospectSignal('LayoutUpdated', args: [
            DBusIntrospectArgument(DBusSignature('u'), DBusArgumentDirection.out, name: 'revision'),
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.out, name: 'parent'),
          ]),
          DBusIntrospectSignal('ItemActivationRequested', args: [
            DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.out, name: 'id'),
            DBusIntrospectArgument(DBusSignature('u'), DBusArgumentDirection.out, name: 'timestamp'),
          ]),
        ],
        properties: [
          DBusIntrospectProperty('Version', DBusSignature('u'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('TextDirection', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('Status', DBusSignature('s'),
              access: DBusPropertyAccess.read),
          DBusIntrospectProperty('IconThemePath', DBusSignature('as'),
              access: DBusPropertyAccess.read),
        ],
      ),
    ];
  }

  Map<String, DBusValue> _propsFor(int id) {
    final l = tray._labels;
    switch (id) {
      case rootId:
        return {
          'children-display': const DBusString('submenu'),
          'visible': const DBusBoolean(true),
        };
      case showId:
        return {
          'label': DBusString(l.show),
          'enabled': const DBusBoolean(true),
          'visible': const DBusBoolean(true),
        };
      case sep1Id:
      case sep2Id:
        return {
          'type': const DBusString('separator'),
          'visible': const DBusBoolean(true),
        };
      case autostartId:
        return {
          'label': DBusString(l.autostart),
          'enabled': const DBusBoolean(true),
          'visible': const DBusBoolean(true),
          'toggle-type': const DBusString('checkmark'),
          'toggle-state': DBusInt32(tray.isAutostartEnabled() ? 1 : 0),
        };
      case quitId:
        return {
          'label': DBusString(l.quit),
          'enabled': const DBusBoolean(true),
          'visible': const DBusBoolean(true),
        };
      default:
        return const {};
    }
  }

  DBusStruct _layoutStruct(int id, {required bool includeChildren}) {
    final children = <DBusValue>[];
    if (includeChildren && id == rootId) {
      for (final child in const [showId, sep1Id, autostartId, sep2Id, quitId]) {
        children.add(_layoutStruct(child, includeChildren: false));
      }
    }
    return DBusStruct([
      DBusInt32(id),
      DBusDict.stringVariant(_propsFor(id)),
      DBusArray.variant(children),
    ]);
  }

  @override
  Future<DBusMethodResponse> getProperty(
      String interface, String name) async {
    if (interface != _iface) return DBusMethodErrorResponse.unknownInterface();
    switch (name) {
      case 'Version':
        return DBusGetPropertyResponse(const DBusUint32(3));
      case 'TextDirection':
        return DBusGetPropertyResponse(const DBusString('ltr'));
      case 'Status':
        return DBusGetPropertyResponse(const DBusString('normal'));
      case 'IconThemePath':
        return DBusGetPropertyResponse(DBusArray.string(const []));
      default:
        return DBusMethodErrorResponse.unknownProperty();
    }
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    if (interface != _iface) return DBusMethodErrorResponse.unknownInterface();
    return DBusGetAllPropertiesResponse({
      'Version': const DBusUint32(3),
      'TextDirection': const DBusString('ltr'),
      'Status': const DBusString('normal'),
      'IconThemePath': DBusArray.string(const []),
    });
  }

  @override
  Future<DBusMethodResponse> setProperty(
          String interface, String name, DBusValue value) async =>
      interface == _iface
          ? DBusMethodErrorResponse.propertyReadOnly()
          : DBusMethodErrorResponse.unknownInterface();

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.interface != _iface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    switch (call.name) {
      case 'GetLayout':
        final parentId = call.values.isNotEmpty
            ? (call.values[0].toNative() as int)
            : rootId;
        final depth = call.values.length > 1
            ? (call.values[1].toNative() as int)
            : -1;
        final layout = _layoutStruct(
          parentId,
          includeChildren: parentId == rootId && depth != 0,
        );
        return DBusMethodSuccessResponse([
          DBusUint32(_revision),
          layout,
        ]);
      case 'GetGroupProperties':
        final ids = call.values.isNotEmpty
            ? call.values[0].asInt32Array().toList()
            : <int>[];
        final wanted = ids.isEmpty
            ? const [rootId, showId, sep1Id, autostartId, sep2Id, quitId]
            : ids;
        return DBusMethodSuccessResponse([
          DBusArray(
            DBusSignature('(ia{sv})'),
            wanted.map((id) => DBusStruct([
              DBusInt32(id),
              DBusDict.stringVariant(_propsFor(id)),
            ])),
          ),
        ]);
      case 'GetProperty':
        final id = call.values.isNotEmpty
            ? (call.values[0].toNative() as int)
            : rootId;
        final name = call.values.length > 1
            ? call.values[1].asString()
            : '';
        final props = _propsFor(id);
        final value = props[name];
        if (value == null) return DBusMethodErrorResponse.unknownProperty();
        return DBusMethodSuccessResponse([DBusVariant(value)]);
      case 'Event':
        final id = call.values.isNotEmpty
            ? (call.values[0].toNative() as int)
            : -1;
        final eventId = call.values.length > 1
            ? call.values[1].asString()
            : '';
        if (eventId == 'clicked') {
          unawaited(_onClicked(id));
        }
        return DBusMethodSuccessResponse();
      case 'EventGroup':
        final events = call.values.isNotEmpty ? call.values[0] : null;
        if (events is DBusArray) {
          for (final raw in events.children) {
            if (raw is! DBusStruct || raw.children.length < 2) continue;
            final id = raw.children[0].toNative() as int;
            final eventId = raw.children[1].asString();
            if (eventId == 'clicked') {
              unawaited(_onClicked(id));
            }
          }
        }
        return DBusMethodSuccessResponse([DBusArray.int32(const [])]);
      case 'AboutToShow':
        return DBusMethodSuccessResponse([const DBusBoolean(false)]);
      case 'AboutToShowGroup':
        return DBusMethodSuccessResponse([
          DBusArray.int32(const []),
          DBusArray.int32(const []),
        ]);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
  }

  Future<void> _onClicked(int id) async {
    switch (id) {
      case showId:
        await tray.onShowWindow();
        break;
      case autostartId:
        await tray.onAutostartToggle();
        await notifyItemPropertiesChanged(autostartId);
        break;
      case quitId:
        await tray.onQuit();
        break;
    }
  }

  Future<void> notifyLayoutChanged() async {
    _revision++;
    try {
      await emitSignal(_iface, 'LayoutUpdated', [
        DBusUint32(_revision),
        const DBusInt32(rootId),
      ]);
      await emitPropertiesChanged(_iface,
          changedProperties: const {}, invalidatedProperties: const ['Status']);
    } catch (e, st) {
      swallow(e, st);
    }
  }

  Future<void> notifyItemPropertiesChanged(int id) async {
    try {
      final updated = DBusArray(
        DBusSignature('(ia{sv})'),
        [
          DBusStruct([
            DBusInt32(id),
            DBusDict.stringVariant(_propsFor(id)),
          ]),
        ],
      );
      final removed = DBusArray(DBusSignature('(ias)'), const []);
      await emitSignal(_iface, 'ItemsPropertiesUpdated', [updated, removed]);
      _revision++;
      await emitSignal(_iface, 'LayoutUpdated', [
        DBusUint32(_revision),
        const DBusInt32(rootId),
      ]);
    } catch (e, st) {
      swallow(e, st);
    }
  }
}
