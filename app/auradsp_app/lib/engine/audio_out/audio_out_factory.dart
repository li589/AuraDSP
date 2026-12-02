// audio_out_factory.dart — 按平台能力位与配置分派本地 AudioOut 实现。
//
// 从 audio_out_wasapi.dart 拆出（Batch 1 B1-T3），避免非 Windows 平台
// 仅因创建输出后端就耦合 WASAPI 具体实现文件。
import '../../platform/platform_profile.dart';
import 'audio_out.dart';
import 'audio_out_alsa.dart';
import 'audio_out_linux.dart';
import 'audio_out_wasapi.dart';

/// 当前平台的本地设备输出实现。
///
/// 按 `PlatformProfile.supportsLocalDevice` 与 `PlatformProfile.os` 分派；
/// 不支持本地音频输出泵的平台（如 Android Batch 1）返回 null。
AudioOut? createAudioOut({
  String linuxBackend = 'pulse',
  String alsaDevice = '',
}) {
  if (!PlatformProfile.supportsLocalDevice) return null;
  if (PlatformProfile.os == 'linux') {
    // 二期 ALSA 专家模式（D-6 二期）：配置显式选 'alsa' 才走直连，
    // 其余一律 PulseAudio（默认与回退语义都在这一行）。
    if (linuxBackend == 'alsa') return AlsaAudioOut(device: alsaDevice);
    return PulseAudioOut();
  }
  return WasapiOut();
}
