// part of state.dart —— P1 按区拆分，纯搬运零改行。
part of '../state.dart';

class SavedPluginSlot {
  final int slot;
  final String path;
  final String id;
  final bool bypass;
  final int stage;
  final int channels;
  /// F-6（2026-10-23）：VB 各路 Ch 记忆（长度 8，下标=组）。
  /// null = 旧会话无此字段（回落全 0xFF，与历史行为一致）。
  final List<int>? routeChannels;
  const SavedPluginSlot({
    required this.slot,
    required this.path,
    this.id = '',
    this.bypass = false,
    this.stage = 3,
    this.channels = 0xFF,
    this.routeChannels,
  });
}

enum EngineConn { connecting, ready, fatal }

/// 右上徽标 / 主页 hero 的四态显示口径（见 [AppModel.engineDisplay]）。
enum EngineDisplay { error, bypass, idle, processing }

class EngineInfo {
  final int abi;
  final String version;
  final int deviceRate, deviceCh, bufferFrames;

  /// 引擎 DSP 实际处理采样率。设备拒绝引擎请求率并回落原生率时
  /// deviceRate 与 engineRate 可不同（泵在写设备前重采样）；旧事件
  /// 缺省时等于 deviceRate。
  final int engineRate;
  EngineInfo(
    this.abi,
    this.version,
    this.deviceRate,
    this.deviceCh,
    this.bufferFrames, {
    int? engineRate,
  }) : engineRate = (engineRate ?? deviceRate) > 0
            ? (engineRate ?? deviceRate)
            : deviceRate;
}

class AudioDeviceItem {
  final String id;
  final String name;
  final bool isRender; // true: 播放端点 (内录/环回)；false: 录音端点 (麦克风/输入录制)
  final bool active;
  // 共享模式 mix format（apo_inspect 2026-11-14 起输出；未知/未读
  // 为 0）。设备签名看守据此感知系统内改声道数/采样率/位深。
  final int rate;
  final int ch;
  final int bits;
  const AudioDeviceItem({
    required this.id,
    required this.name,
    required this.isRender,
    this.active = true,
    this.rate = 0,
    this.ch = 0,
    this.bits = 0,
  });

  /// 正常人可读的友好显示名称（清理调试残余、原始 Map toString 字符串、去除裸 GUID）
  String get friendlyName {
    var n = name.trim();
    // 1. 防御 Map.toString() 残留（如 `{name: Realtek Audio, id: ...}`）
    if (n.startsWith('{') && n.contains('name:')) {
      final m = RegExp(r'name:\s*(.*?)(?:,\s*id:|\s*})').firstMatch(n);
      if (m != null) {
        n = m.group(1)!.trim();
      }
    }
    // 2. 避免裸 GUID
    if (n.startsWith('{0.0.') && n.length > 30) {
      return '音频端点 (${n.substring(n.length - 8, n.length - 1)})';
    }
    return n;
  }
}

class GuardRejection {
  final String paramId, message;
  final int rc;
  GuardRejection(this.paramId, this.message, this.rc);
}

/// 集中式出厂默认值真相源（与 C++ 引擎 auradsp_create 初始状态严格对齐）
abstract class ParamDefaults {
  static const double bassGain = 0.0; // [0, 15] dB
  static const double stereoMix = 0.5; // [0, 1] 中性档 0.5（C3 统一单源，2026-10-19）
  static const double convMix = 1.0; // [0, 1] (100% 纯湿)
  static const double postGain = 0.0; // [-15, 15] dB
  static const double inputGain = 0.0; // [-15, 15] dB
  static const double inputBalanceL = 1.0; // 100%
  static const double inputBalanceR = 1.0; // 100%

  // 空间混响自定义参数（WP1：freeverb.* 为 ABI 兼容名）
  static const double fvDecay = 0.5; // 50%
  static const double fvDamp = 0.5; // 50%
  static const double fvWet = 0.35; // 35%
  static const double fvDry = 1.0; // 100%
  static const double fvRoomSize = 1.2; // 1.2x
  static const double fvWidth = 1.0; // 100%
  static const double reverbPredelay = 0.0; // [0,100] ms
  static const bool reverbLfe = false; // 仅 MC：LFE 入混响

  // 低频搁架 (Shelf)
  static const double shelfFreq = 100.0; // 100 Hz
  static const double shelfGain = 0.0; // 0.0 dB

  // 低频单声道化 (BassMono)
  static const double bassmonoFreq = 120.0; // 120 Hz [20,300]
  static const int bassmonoPairs = 1; // 0x01 = bit 0 (FL/FR)
  static const int bassmonoMerge = 0; // 0=per-pair, 1=global

  // Haas 差分环绕
  static const double haasDelayMs = 12.0; // 12 ms [0,25]
  static const double haasMix = 1.0; // [0,1]
  static const int haasSideRight = 0; // 0=延迟右 1=延迟左
  static const int haasSideLeft = 1;

  // 空间音效 L1（影院预设默认；style 切换会整体覆盖下面三个）
  static const int spatialStyle = 0; // 0=影院 1=定位 2=中性
  static const double spatialRoom = 0.7; // [0,1]
  static const double spatialWidth = 1.0; // [0.5,1.5]
  static const double spatialCenter = 0.8; // [0,1]
  static const double spatialOutGain = 0.0; // [-12,6] dB
  static const double spatialMix = 1.0; // [0,1]
  static const double spatialElevation = 0.0; // [-30,30] 度
  static const double spatialHeadAzim = 0.0; // [-180,180] 度
  static const bool spatialHeadTrack = false;
  static const bool spatialBinaural = false; // 6/8ch→2ch 双耳虚拟环绕
  static const int spatialOutput = 0; // 0=auto 1=耳机 2=扬声器
  static const double spatialHeadPitch = 0.0; // [-80,80] 度
  static const double spatialHeadRoll = 0.0;  // [-80,80] 度
  static const double spatialDistance = 0.0;  // [0,1] 虚拟源距离/空气吸收
  static const double spatialLateSend = 0.0;  // [0,1] 空间组件自带双耳晚期送量
  static const bool spatialHrtf = false;       // 使用用户导入 HRIR profile
  static const int channelsLayout = 0;         // 恒 0 = legacy 7.1（5.1.2 已移除）
  static const int spatialMotion = 0;          // 0=无, 1=头部跟随, 2=3D 环绕
  static const double spatialMotionSpeed = 30.0; // °/s

  // 激励器
  static const double exciterAmount = 0.3; // [0,1]
  static const double exciterEven = 0.0; // [0,1] 偶次谐波比例（R-G04-1）
  static const double exciterHifreq = 5000.0; // 5 kHz [3000,10000]

  // 声场分带
  static const double stereoBand = 0.5; // 50%

  // 低音重构
  static const double bassIntensity = 0.6; // 60%
  static const int bassMode = 0; // 0: 动态增强, 1: 纯净低架, 2: 心理声学谐波
  static const double bassCutoff = 120.0; // 120 Hz
  static const double bassHarmonics = 0.45; // 45%
  static const double bassHarmonicBlend = 0.5; // 50% (平衡)
  static const double bassSubFloor = 25.0; // 25 Hz

  // 独立滤波器
  static const int filterType = 0; // 0=HP 1=LP 2=BP
  static const double filterFreq = 80.0; // 80 Hz
  static const double filterQ = 0.707; // Q

  // 电子管模拟器
  static const double tubeGain = 4.5; // +4.5 dB
  static const int tubeStyle = 0; // 0: 三极管, 1: 五极管, 2: 磁带温润
  static const double tubeCompensation = 0.0; // 0.0 dB
  static const double tubeMix = 1.0; // 100%

  // 多段图形均衡器
  static const int eqBandsCount = 15; // 15段
  static const double eqQ = 1.414; // Q 锐度
  static const int eqFilter = 0; // 0: FIR, 1: 6阶 IIR, 2: 12阶 IIR
  static const int eqInterp = 1; // 1: Makima, 0: PCHIP

  // 自动增益补偿与输出增益门
  static const bool bassAutoGain = false;
  static const double bassOutputGain = 0.0; // [-12, 6] dB
  static const bool eqAutoGain = false;
  static const double eqOutputGain = 0.0; // [-12, 6] dB
  static const bool reverbAutoGain = false;
  static const double reverbOutputGain = 0.0; // [-12, 6] dB
  static const bool tubeAutoGain = false;
  static const double tubeOutputGain = 0.0; // [-12, 6] dB
  static const bool compAutoGain = false;
  static const double compOutputGain = 0.0; // [-12, 6] dB
  static const int compMode = 0; // 0=per-channel, 1=per-pair
  // L-24（2026-12-21）：压缩器默认值常量——ParamSpec.defaultValue 与模型字段
  // 初始化同源，改默认只改一处。
  static const double compThreshold = -18.0; // dB [-48,0]
  static const double compRatio = 4.0; // [1,20]
  static const double compKnee = 0.0; // dB [0,18]
  static const double compMix = 1.0; // [0,1]
  static const double compAttack = 0.14; // s
  static const double compRelease = 0.14; // s
  static const double compScHpf = 0.0; // Hz [0,1000]

  // 噪声门 + Deesser + 迟滞/底线/保持
  static const double gateThreshold = -40.0; // dB [-60,0]
  static const double gateAttack = 10.0; // ms [1,100]
  static const double gateRelease = 100.0; // ms [10,500]
  static const double gateHysteresis = 3.0; // dB [0,12]
  static const double gateRange = -60.0; // dB [-80,0]
  static const double gateHoldMs =
      10.0; // ms [0,500]；B-3 定案：Dart 对齐引擎（听感无差异→保持出厂值）
  static const double deesserFreq = 6000.0; // Hz [2000,10000]
  static const double deesserAmount = 0.5; // [0,1]
  static const double deesserThreshold = -26.0; // dBFS [-48,-6]
  static const int deesserChannels = 0xFF; // [0,255] 声道掩码，默认全开

  // Modern Lookahead Limiter (自适应前瞻与立体声联动)
  static const double limiterRelease =
      100.0; // ms [5,500]；B-3 定案：Dart 对齐引擎（听感无差异→平滑优先出厂值）
  static const double limiterThreshold = -0.1; // dBFS [-24,0]
  static const bool limiterLink = true; // true=联动, false=独立
  static const bool limiterLookahead = false; // B-3(A1)：对齐引擎默认 0=零延迟

  // 2x 多相半带过采样 (HQ Oversampling)；B-3(A1)：默认对齐引擎（1=2x 高精）
  static const bool exciterOversample = true;
  static const bool tubeOversample = true;

  // 全参数动态EQ（3 段）
  static const double dyneqAttack = 2.0; // ms [0.1,100]
  static const double dyneqRelease = 120.0; // ms [10,1000]
  static const double dyneqB1Attack = 20.0; // B-3(A1)：对齐引擎 dyneq_b1_attack=20
  static const double dyneqB1Release = 120.0;
  static const double dyneqB2Attack = 10.0; // B-3(A1)：对齐引擎 dyneq_b2_attack=10
  static const double dyneqB2Release =
      100.0; // B-3(A1)：对齐引擎 dyneq_b2_release=100
  static const double dyneqB3Attack = 2.0;
  static const double dyneqB3Release = 120.0;
  static const double dyneqLowFreq = 120.0; // Hz [20,500]
  static const double dyneqLowQ = 0.707; // shelf S [0.5,2]
  static const double dyneqLowGain = 0.0; // dB [-12,12]
  static const double dyneqLowRange = 6.0; // dB [0,24]
  static const double dyneqLowThreshold = -30.0; // dBFS [-60,0]
  static const double dyneqMidFreq = 1000.0; // Hz [200,8000]
  static const double dyneqMidQ = 1.0; // bell Q [0.3,10]
  static const double dyneqMidGain = 0.0;
  static const double dyneqMidRange = 6.0;
  static const double dyneqMidThreshold = -30.0;
  static const double dyneqHighFreq = 6000.0; // Hz [2000,20000]
  static const double dyneqHighQ = 0.707;
  static const double dyneqHighGain = 0.0;
  static const double dyneqHighRange = 6.0;
  static const double dyneqHighThreshold = -30.0;

  // 响度补偿
  static const double loudnessAmount = 0.5; // [0,1]
  static const bool arbmagAutoGain = false;
  static const double arbmagOutputGain = 0.0; // [-12, 6] dB

  // 任意响应 EQ (ArbMag)
  static const bool arbmagOn = false;
  static const String arbmagString = '';
}
