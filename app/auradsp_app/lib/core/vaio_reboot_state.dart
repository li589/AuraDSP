/// AuraVAIO 驱动「已安装/卸载、等待重启生效」状态持久化。
///
/// 卸载后旧驱动镜像驻留内存、服务项到重启才移除；仅靠 detect 的
/// found 会把「卸载完成待重启」误报成「未安装」。状态文件记录置位
/// 时的系统运行时长（GetTickCount64），下次 detect 回推的 uptime
/// 变小即说明已经重启，自动清除待重启态。
library;

import 'dart:io';

import 'error_sink.dart';

class VaioRebootState {
  static const String markerName = 'vaio_reboot_pending.flag';

  static File _marker(String dataDir) =>
      File('$dataDir${Platform.pathSeparator}$markerName');

  /// 返回置位时的系统运行时长（毫秒）；无标记或读取失败返回 null。
  static int? read(String dataDir) {
    try {
      final f = _marker(dataDir);
      if (!f.existsSync()) return null;
      final v = int.tryParse(f.readAsStringSync().trim());
      return (v != null && v > 0) ? v : null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  static void write(String dataDir, int uptimeMs) {
    if (uptimeMs <= 0) return;
    try {
      _marker(dataDir).writeAsStringSync('$uptimeMs', flush: true);
    } catch (e, st) {
      swallow(e, st);
    }
  }

  static void clear(String dataDir) {
    try {
      final f = _marker(dataDir);
      if (f.existsSync()) f.deleteSync();
    } catch (e, st) {
      swallow(e, st);
    }
  }
}
