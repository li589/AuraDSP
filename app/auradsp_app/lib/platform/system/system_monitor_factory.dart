// system_monitor_factory.dart — 系统监听实现工厂（平台层）。
//
// port/system_monitor.dart 只保留契约与 Null 实现；具体 Windows/Linux
// 监听器由本文件装配，经 PlatformAdapters 注入 AppModel。
import '../port/system_monitor.dart';
import 'linux_system_monitor.dart';
import 'windows_system_monitor.dart';

final class PlatformSystemMonitorFactory implements SystemMonitorFactory {
  const PlatformSystemMonitorFactory();

  @override
  WindowsSystemMonitorPort createWindows({
    required SysMonScanProbe scanProbe,
    required void Function(SysMonEvent) onEvent,
    SysMonApoProbe? apoProbe,
    void Function(Map<String, dynamic> scan)? onTick,
    bool Function()? gate,
    Duration interval = const Duration(seconds: 4),
    int apoEveryTicks = 3,
  }) =>
      WindowsSystemMonitor(
        scanProbe: scanProbe,
        onEvent: onEvent,
        apoProbe: apoProbe,
        onTick: onTick,
        gate: gate,
        interval: interval,
        apoEveryTicks: apoEveryTicks,
      );

  @override
  LinuxSystemMonitorPort createLinux({
    required LinuxAudioSnapshot Function() probe,
    required void Function(SysMonEvent) onEvent,
    void Function()? onTick,
    Duration interval = const Duration(seconds: 5),
  }) =>
      LinuxSystemMonitor(
        probe: probe,
        onEvent: onEvent,
        onTick: onTick,
        interval: interval,
      );
}
