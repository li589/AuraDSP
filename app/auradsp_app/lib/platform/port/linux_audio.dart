// linux_audio.dart — Linux 音频平台端口（契约层）。
//
// F12 隔离门禁：audio_out 原生后端 FFI 只许 engine/ 与 platform/
// 直连，业务层（core/features/ui）一律经端口。本端口只承载
// 「退出时卸载虚拟 sink」这一件平台侧收尾；实现位于
// platform/system/linux_virtual_sink_cleanup.dart（内部直连
// engine/audio_out 的 PulseContextService）；非 Linux 平台为空转。

/// App 退出时卸载 AuraDSP 虚拟 sink（LNX-REV-03）：同步 PA 清理，
/// 防 auradsp_virtual 在 App 退出后留驻成幽灵设备。仅 Linux 有
/// 实际动作；实现内部自吞异常，调用方无需再包一层。
abstract interface class LinuxAudioPort {
  void unloadVirtualSinkOnExit();
}

/// 非 Linux 平台的空实现。
final class NullLinuxAudioPort implements LinuxAudioPort {
  const NullLinuxAudioPort();

  @override
  void unloadVirtualSinkOnExit() {}
}
