// media_session.dart — 系统媒体会话端口（歌词同步用）。
//
// 方案：docs/10-架构/APP-目录重组与平台适配层方案-2026-11-01.md §4。
// Windows 实现 = SMTC PowerShell 子进程；Linux 实现 = MPRIS/D-Bus 轮询（platform/media/media_session_linux.dart，S5b）；其它平台 supported=false（空提供者）。
import 'package:flutter/foundation.dart' show ValueListenable;

import '../../core/media_track.dart';

abstract interface class MediaSessionProvider {
  Stream<MediaTrackMetadata> get trackStream;

  /// 启动采集（空实现可忽略）。
  void start();

  /// 停止采集（空实现可忽略）。
  void stop();

  void dispose();
}

/// 需要用户额外授权的平台能力（Android 通知使用权）。
///
/// 不并入 [MediaSessionProvider]：只有 Android 实现，Windows/Linux/
/// 测试假源不必实现空方法。服务层用 `is` 探测。
abstract interface class MediaSessionPermission {
  /// 是否需要用户授予系统权限。
  bool get needsPermission;

  /// 授权状态（未知/未轮询前保持 true，避免首帧闪「授权」按钮）。
  ValueListenable<bool> get permissionGranted;

  /// 打开系统授权页。
  Future<void> openPermissionSettings();
}

abstract interface class MediaSessionPort {
  /// 当前平台是否具备系统媒体会话能力。
  bool get supported;

  /// 创建提供者；调用方负责 start/stop/dispose。
  MediaSessionProvider create();
}
