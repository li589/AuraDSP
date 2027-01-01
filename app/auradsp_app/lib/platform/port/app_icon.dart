/// 会话列表应用图标端口（A-05 第 9 轮）。
///
/// 语义：仅当设备存在并已授予「获取应用列表」权限（MIUI/HyperOS 的
/// `com.android.permission.GET_INSTALLED_APPS`）时才返回图标；无权限/
/// 非 MIUI 平台返回空 map，UI 保持纯文字现状。
library;

import 'dart:typed_data';

class AppListPermissionState {
  /// 设备是否定义了该权限（非 MIUI 设备为 false，不显示授权入口）。
  final bool available;

  /// 是否已授予。
  final bool granted;

  const AppListPermissionState({
    this.available = false,
    this.granted = false,
  });
}

abstract class AppIconPort {
  /// 查询「获取应用列表」权限可用性与授予态。
  Future<AppListPermissionState> permission();

  /// 发起权限请求；返回最终是否已授予。
  Future<bool> requestPermission();

  /// 批量取应用图标 PNG 字节（包名 → PNG）；未授予时返回空 map。
  Future<Map<String, Uint8List>> icons(List<String> packages);
}

class NullAppIconPort implements AppIconPort {
  const NullAppIconPort();

  @override
  Future<AppListPermissionState> permission() async =>
      const AppListPermissionState();

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<Map<String, Uint8List>> icons(List<String> packages) async =>
      const <String, Uint8List>{};
}
