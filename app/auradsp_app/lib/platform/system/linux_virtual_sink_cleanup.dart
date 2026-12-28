// linux_virtual_sink_cleanup.dart — Linux 虚拟 sink 退出清理实现
// （平台层；契约在 port/linux_audio.dart）。
//
// 主 isolate 侧同步清理（PA 短会话、按名扫残留模块）：音频
// isolate 优雅停止时另有其 dispose 同路清理，两侧重复执行无害
// （按名收敛）；本实现兜的是 isolate 未能优雅停止的退出路径。
import '../../core/error_sink.dart';
import '../../engine/audio_out/pulse_context.dart';
import '../platform_profile.dart';
import '../port/linux_audio.dart';

/// 非 Linux 直接返回；PA 清理异常经 swallow 留痕后吞掉（退出
/// 路径不许抛；sink 残留由下次启动的 ensureVirtualSink 按名收敛）。
void unloadLinuxVirtualSinkOnExit() {
  if (!PlatformProfile.isLinux) return;
  try {
    PulseContextService().unloadVirtualSink();
  } catch (e, st) {
    swallow(e, st);
  }
}

/// 端口实现：仅 Linux 执行清理，其余平台空转。
final class LinuxVirtualSinkCleanup implements LinuxAudioPort {
  const LinuxVirtualSinkCleanup();

  @override
  void unloadVirtualSinkOnExit() => unloadLinuxVirtualSinkOnExit();
}
