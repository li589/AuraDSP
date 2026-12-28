/// 原生音频设备枚举端口（B2，2026-12-03）。
///
/// 语义：设置页设备编辑下拉的数据源——枚举内核音频后端可见的 PCM 名。
/// 只有 Linux（ALSA）有真实实现；其余平台无此概念，走 [NullAudioDeviceEnum]，
/// 业务层仍按平台能力位决定是否展示相关控件。
///
/// 规则（F12 门禁）：`engine/audio_out/` 的原生后端 FFI 只许 engine/ 内部
/// 直连，业务层一律经本端口。
library;

abstract interface class AudioDeviceEnumPort {
  /// ALSA PCM 设备名列表；无后端/失败返回空表。
  List<String> listAlsaPcmNames({bool capture = false});
}

/// 无原生枚举平台的空实现。
class NullAudioDeviceEnum implements AudioDeviceEnumPort {
  const NullAudioDeviceEnum();

  @override
  List<String> listAlsaPcmNames({bool capture = false}) => const [];
}
