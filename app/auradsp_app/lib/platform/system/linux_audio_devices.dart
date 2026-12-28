/// Linux ALSA PCM 设备枚举实现（B2：从 core/state 直连收口到平台层）。
///
/// 只查 libasound 的 device_name_hint；无库/失败返回空表（可手填）。
library;

import '../../engine/audio_out/alsa_ffi.dart' as alsa_ffi;
import '../port/audio_devices.dart';

List<String> listAlsaPcmDevices({bool capture = false}) =>
    alsa_ffi.listAlsaPcmDeviceNames(capture: capture);

/// 原生实现（Linux）：经 libasound device_name_hint 枚举。
class NativeAudioDeviceEnum implements AudioDeviceEnumPort {
  const NativeAudioDeviceEnum();

  @override
  List<String> listAlsaPcmNames({bool capture = false}) =>
      listAlsaPcmDevices(capture: capture);
}
