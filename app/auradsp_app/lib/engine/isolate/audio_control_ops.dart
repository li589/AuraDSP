// audio_control_ops.dart — 控制 worker 与音频 isolate 共用的引擎控制辅助。
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../auradsp_ffi.dart';

/// 2026-12-21（A 路线）：从引擎读取分组件延迟表（固定 id 顺序见 auradsp_ffi）。
/// 只在 ready/state 变化或手动刷新时调用，不在逐样本路径。
Map<String, double> readEngineComponentLatencies(
    AuraDspLib lib, Pointer<Void> handle,) {
  final out = calloc<Double>();
  final result = <String, double>{};
  try {
    for (final id in kEngineLatencyComponents) {
      final idPtr = id.toNativeUtf8();
      try {
        if (lib.getComponentLatencyMs(handle, idPtr, out) == 0) {
          // RV22-APP-17：NaN/负值不入表（合并侧同过滤，双守）。
          final v = out.value;
          if (v.isFinite && v >= 0) result[id] = v;
        }
      } finally {
        malloc.free(idPtr);
      }
    }
  } catch (e) {
    // swallow: 旧引擎缺少该导出时静默降级为空表，UI 回退探针
    return <String, double>{};
  } finally {
    malloc.free(out);
  }
  return result;
}

/// 全量引擎参数回读（原 audio_isolate getParams 分支，S3-A1b 移入控制 worker）。
Map<String, dynamic> readEngineParams(
  AuraDspLib p,
  Pointer<Void> h, {
  Object? rid,
}) {
  int? rdInt(Pointer<Uint8> idp) {
    final vp = malloc<Int32>();
    try {
      final rc = p.getParam(h, idp, vp.cast(), 4);
      return rc == 0 ? vp.value : null;
    } finally {
      malloc.free(vp);
    }
  }

  double? rdFloat(Pointer<Uint8> idp) {
    final vp = malloc<Float>();
    try {
      final rc = p.getParam(h, idp, vp.cast(), 4);
      return rc == 0 ? vp.value : null;
    } finally {
      malloc.free(vp);
    }
  }

  /* R7（2026-12-06 审查）：每个 idp() 都是一次原生小分配，全量回读
   * 上百个。此前 finally 里手工维护释放白名单，参数一多必然漏项
   * （实测 146 次分配只释放 85 个）。所有权容器在分配处登记，
   * finally 统一释放，保证恰好一次；数组 ID 同样纳管。 */
  final idArena = NativeIdArena();
  Pointer<Uint8> idp(String s) => idArena.id(s);
  final iBass = idp('bass.enable'), iBassG = idp('bass.gain');
  final iRev = idp('reverb.preset'), iMix = idp('stereo.mix');
  final iRevEng = idp(ParamId.reverbEngine);
  final iRevPre = idp(ParamId.reverbPredelay);
  final iRevLfe = idp(ParamId.reverbLfe);
  final iEq = idp('eq.enable'), iPost = idp('post.gain');
  final iLim = idp('limiter.enable');
  final iCh = idp('channels.mode');
  final iChCount = idp(ParamId.channelsCount);
  final iChCountMode = idp(ParamId.channelsCountMode);
  final iChLayout = idp(ParamId.channelsLayout);
  final iLpEn = idp('liveprog.enable'),
      iLpSt = idp('liveprog.status');
  final iLpMcEn = idp('liveprogmc.enable'),
      iLpMcSt = idp('liveprogmc.status');
  final iCvEn = idp('convolver.enable'),
      iCvRd = idp('convolver.ready');
  final iCvF = idp('convolver.ir.frames'),
      iCvCh = idp('convolver.ir.channels');
  final iCvSr = idp('convolver.ir.srcRate'),
      iCvPk = idp('convolver.ir.peak');
  final iCvSpec = idp('convolver.ir.spectrum');
  final iTb = idp('tube.enable'), iXf = idp('crossfeed.enable');
  // P-011：电子管音色/混合/补偿回读
  final iTbS = idp(ParamId.tubeStyle),
      iTbM = idp(ParamId.tubeMix),
      iTbC = idp(ParamId.tubeCompensation);
  final iXfM = idp(ParamId.xfeedMode),
      iXfFc = idp(ParamId.xfeedFcut),
      iXfFd = idp(ParamId.xfeedFeed);
  final iSbU = idp('stereo.bandUsed');
  final iCvM = idp('convolver.mix');
  final iDdE = idp('ddc.enable'), iDdR = idp('ddc.ready');
  final iShE = idp('shelf.enable'),
      iShF = idp('shelf.freq'),
      iShG = idp('shelf.gain'),
      iShC = idp('shelf.channels');
  final iBmE = idp(ParamId.bassmonoEnable),
      iBmF = idp(ParamId.bassmonoFreq);
  final iBmP = idp(ParamId.bassmonoPairs),
      iBmM = idp(ParamId.bassmonoMerge);
  final iHsE = idp(ParamId.haasEnable),
      iHsD = idp(ParamId.haasDelay),
      iHsM = idp(ParamId.haasMix);
  final iHsS = idp(ParamId.haasSide);
  final iSpE = idp(ParamId.spatialEnable),
      iSpS = idp(ParamId.spatialStyle);
  final iSpR = idp(ParamId.spatialRoom),
      iSpW = idp(ParamId.spatialWidth);
  final iSpC = idp(ParamId.spatialCenter),
      iSpG = idp(ParamId.spatialOutGain);
  final iSpA = idp(ParamId.spatialAutoGain);
  // P-2 修复：mix/elevation/binaural/fdn/late 五键此前漏读回，
  // live-params  revert-to-default 与引擎不一致，直到下次
  // applyUiToEngine 才被覆盖——与 ParamId/ParamRegistry 齐全的
  // 定义不匹配。这里补齐（state.dart 侧消费早已 null-guard 就绪）。
  final iSpM = idp(ParamId.spatialMix);
  final iSpEl = idp(ParamId.spatialElevation);
  final iSpBi = idp(ParamId.spatialBinaural);
  final iSpO = idp(ParamId.spatialOutput);
  final iSpH = idp(ParamId.spatialHeadAzim),
      iSpT = idp(ParamId.spatialHeadTrack);
  final iSpPi = idp(ParamId.spatialHeadPitch),
      iSpRo = idp(ParamId.spatialHeadRoll),
      iSpDi = idp(ParamId.spatialDistance),
      iSpLs = idp(ParamId.spatialLateSend),
      iSpHt = idp(ParamId.spatialHrtf),
      iSpMo = idp(ParamId.spatialMotion),
      iSpMs = idp(ParamId.spatialMotionSpeed);
  final iExE = idp(ParamId.exciterEnable),
      iExA = idp(ParamId.exciterAmount),
      iExF = idp(ParamId.exciterHifreq);
  // X-6 修复配套：dyneq/exciter 掩码默认值随 channels.count 按布局
  // 平移（4ch 0x0F / 6ch 0x37），UI 必须回读才能与引擎镜像一致。
  final iExC = idp('exciter.channels'), iDyC = idp('dyneq.channels');
  // P-010：每效果输出增益门 + 自动补偿
  final iBoG = idp(ParamId.bassOutGain),
      iBoA = idp(ParamId.bassAutoGain);
  final iEoG = idp(ParamId.eqOutGain), iEoA = idp(ParamId.eqAutoGain);
  final iToG = idp(ParamId.tubeOutGain),
      iToA = idp(ParamId.tubeAutoGain);
  final iCoG = idp(ParamId.compOutGain),
      iCoA = idp(ParamId.compAutoGain);
  final iRoG = idp(ParamId.reverbOutGain),
      iRoA = idp(ParamId.reverbAutoGain);
  // 噪声门 + Deesser + 迟滞/底线/保持
  final iGtE = idp(ParamId.gateEnable),
      iGtT = idp(ParamId.gateThreshold);
  final iGtA = idp(ParamId.gateAttack),
      iGtR = idp(ParamId.gateRelease);
  final iGtHys = idp(ParamId.gateHysteresis),
      iGtRange = idp(ParamId.gateRange);
  final iGtHold = idp(ParamId.gateHoldMs);
  final iGtC = idp('gate.channels');
  final iExOs = idp(ParamId.exciterOversample),
      iTbOs = idp(ParamId.tubeOversample);
  final iLimRel = idp(ParamId.limiterRelease),
      iLimThresh = idp(ParamId.limiterThreshold);
  final iLimLink = idp(ParamId.limiterLink),
      iLimLook = idp(ParamId.limiterLookahead);
  final iGtG = idp(ParamId.gateAutoGain);
  final iDsE = idp(ParamId.deesserEnable),
      iDsF = idp(ParamId.deesserFreq),
      iDsA = idp(ParamId.deesserAmount),
      iDsT = idp(ParamId.deesserThreshold),
      iDsC = idp(ParamId.deesserChannels);
  // 全参数动态EQ
  final iDyE = idp(ParamId.dyneqEnable),
      iDyA = idp(ParamId.dyneqAttack),
      iDyR = idp(ParamId.dyneqRelease);
  final iDyB1A = idp(ParamId.dyneqB1Attack),
      iDyB1R = idp(ParamId.dyneqB1Release);
  final iDyB2A = idp(ParamId.dyneqB2Attack),
      iDyB2R = idp(ParamId.dyneqB2Release);
  final iDyB3A = idp(ParamId.dyneqB3Attack),
      iDyB3R = idp(ParamId.dyneqB3Release);
  final iDyLE = idp(ParamId.dyneqLowEnable),
      iDyLF = idp(ParamId.dyneqLowFreq),
      iDyLQ = idp(ParamId.dyneqLowQ);
  final iDyLG = idp(ParamId.dyneqLowGain),
      iDyLR = idp(ParamId.dyneqLowRange),
      iDyLT = idp(ParamId.dyneqLowThreshold);
  final iDyME = idp(ParamId.dyneqMidEnable),
      iDyMF = idp(ParamId.dyneqMidFreq),
      iDyMQ = idp(ParamId.dyneqMidQ);
  final iDyMG = idp(ParamId.dyneqMidGain),
      iDyMR = idp(ParamId.dyneqMidRange),
      iDyMT = idp(ParamId.dyneqMidThreshold);
  final iDyHE = idp(ParamId.dyneqHighEnable),
      iDyHF = idp(ParamId.dyneqHighFreq),
      iDyHQ = idp(ParamId.dyneqHighQ);
  final iDyHG = idp(ParamId.dyneqHighGain),
      iDyHR = idp(ParamId.dyneqHighRange),
      iDyHT = idp(ParamId.dyneqHighThreshold);
  final iLdE = idp(ParamId.loudnessEnable),
      iLdA = idp(ParamId.loudnessAmount);
  final iBhH = idp(ParamId.bassHarmonics),
      iBhB = idp(ParamId.bassHarmonicBlend);
  final iBhS = idp(ParamId.bassSubFreq),
      iBhC = idp(ParamId.bassCutoffF);
  final iFtE = idp(ParamId.filterEnable),
      iFtT = idp(ParamId.filterType);
  final iFtF = idp(ParamId.filterFreq), iFtQ = idp(ParamId.filterQ);
  final iFtC = idp('filter.channels');
  final iFvD = idp('freeverb.decay');
  final iFvDa = idp('freeverb.damp'),
      iFvW = idp('freeverb.wet'),
      iFvDr = idp('freeverb.dry');
  final iCpE = idp(ParamId.compEnable);
  final iCpG = idp(ParamId.compGranularity),
      iCpR = idp(ParamId.compTfresolution);
  final iCpTh = idp(ParamId.compThreshold),
      iCpRa = idp(ParamId.compRatio);
  final iCpK = idp(ParamId.compKnee),
      iCpM = idp(ParamId.compMix),
      iCpA = idp(ParamId.compAttack),
      iCpRel = idp(ParamId.compRelease),
      iCpSc = idp(ParamId.compScHpf);
  final iMb = idp('comp.mb_enable');
  final iBT = List.generate(7, (i) => idp('comp.band${i + 1}.threshold'));
  final iBR = List.generate(7, (i) => idp('comp.band${i + 1}.ratio'));
  final iBK = List.generate(7, (i) => idp('comp.band${i + 1}.knee'));
  final iBA = List.generate(7, (i) => idp('comp.band${i + 1}.attack'));
  final iBRel = List.generate(7, (i) => idp('comp.band${i + 1}.release'));
  final iBE = List.generate(7, (i) => idp('comp.band${i + 1}.enable'));
  final iBS = List.generate(7, (i) => idp('comp.band${i + 1}.solo'));
  final iBM = List.generate(7, (i) => idp('comp.band${i + 1}.mute'));
  final iCpF = List.generate(7, (i) => idp('comp.freq${i + 1}'));
  final iCpGn = List.generate(7, (i) => idp('comp.gain${i + 1}'));
  final iArbE = idp(ParamId.arbmagEnable),
      iArbR = idp(ParamId.arbmagReady);
  final iArbN = idp(ParamId.arbmagNodeCount);
  /* 字符串回读三 id（调研 §1.2）：cap 按 id——liveprog 1 MiB、arbmag 256 KiB、
   * eq.curve 4 KiB（引擎 set 侧上限即 4096）。只随防抖回读窗口跑，
   * setter 热路径零开销。三者走 AuraDspLib.getString（内部自建 ID
   * 缓冲区），不需要在这里预分配 id。 */
  List<List<double>>? readIrSpectrum(int ch) {
    if (ch <= 0 || ch > 8) return null;
    final count = ch * 32;
    final ptr = malloc<Float>(count);
    try {
      final rc = p.getParam(h, iCvSpec, ptr.cast(), count * 4);
      if (rc != 0) return null;
      final res = <List<double>>[];
      for (var c = 0; c < ch; c++) {
        final list = <double>[];
        for (var b = 0; b < 32; b++) {
          list.add(ptr[c * 32 + b]);
        }
        res.add(list);
      }
      return res;
    } finally {
      malloc.free(ptr);
    }
  }

  try {
    final cvReady = rdInt(iCvRd) ?? 0;
    final cvChannels = rdInt(iCvCh) ?? 0;
    /* 字符串回读（调研 §1.2）：随本次窗口一并发出；null=引擎无副本或超 cap。 */
    final lpCodeRb = AuraDspLib.getString(
      p,
      h,
      'liveprog.code',
      1024 * 1024,
    );
    final arbmagRb = AuraDspLib.getString(
      p,
      h,
      'arbmag.string',
      256 * 1024,
    );
    final eqCurveRb = AuraDspLib.getString(p, h, 'eq.curve', 4096);
    // P3 增量回读：补齐此前遗漏的 14 类参数（输入增益/声道平衡/电子管增益/立体声分带/混响房型与立体声宽/EQ点数与插值/EEL2参数/图顺序等）
    final inGainRb = AuraDspLib.getFloat(p, h, 'input.gain') ?? 0.0;
    final inBalLRb =
        AuraDspLib.getFloat(p, h, 'input.balance.1') ?? 1.0;
    final inBalRRb =
        AuraDspLib.getFloat(p, h, 'input.balance.2') ?? 1.0;
    // F-06：3..8 声道平衡回读（此前只读 1/2，重建后 UI 镜像陈旧）。
    final inBalChRb = <double>[
      for (var c = 3; c <= 8; c++)
        AuraDspLib.getFloat(p, h, 'input.balance.$c') ?? 1.0,
    ];
    final tbGainRb = AuraDspLib.getFloat(p, h, 'tube.gain') ?? 4.5;
    final stOnRb =
        AuraDspLib.getIntNullable(p, h, 'stereo.enable') ?? 0;
    final fvRoomSizeRb =
        AuraDspLib.getFloat(p, h, 'freeverb.roomsize') ?? 1.0;
    final fvWidthRb =
        AuraDspLib.getFloat(p, h, 'freeverb.width') ?? 1.0;
    // P-1 修复：eq.bandsCount/eq.filter/eq.interp/eq.q 引擎侧
    // **不存在对应参数**（它们只驱动 UI 如何生成 eq.curve 点：
    // 频点栅格/Q/插值模式；引擎读取的是曲线头 eqm: 元信息）。
    // 旧代码 `?? 31/?? 0/?? 0/?? 4.3` 恒定兜底，回读即用兜底值
    // 覆盖用户已存值（10/0.35/1 等），且与 ParamDefaults
    // (15/1.414/1) 也不一致。改为 null 透传：state 侧消费处
    // （state.dart:1517-1520）已有 != null 守卫，引擎不暴露时
    // 保持 UI 值不动——与"UI 为唯一真相源"口径一致。
    final eqBandsCountRb = AuraDspLib.getIntNullable(
      p,
      h,
      'eq.bandsCount'
    );
    final eqFilterRb = AuraDspLib.getIntNullable(p, h, 'eq.filter');
    final eqInterpRb = AuraDspLib.getIntNullable(p, h, 'eq.interp');
    final eqQRb = AuraDspLib.getFloat(p, h, 'eq.q');
    final bassModeRb =
        AuraDspLib.getIntNullable(p, h, 'bass.mode') ?? 0;
    final bassGainVal = rdFloat(iBassG) ?? 0.0;
    final bassIntensityRb =
        (AuraDspLib.getFloat(p, h, 'bass.intensity') ??
                (bassGainVal / 15.0))
            .clamp(0.0, 1.0);
    final chainOrderRb = AuraDspLib.getString(
      p,
      h,
      'graph.order',
      2048
    );
    final stBandsRb = <double>[];
    for (var i = 1; i <= 5; i++) {
      stBandsRb.add(
        AuraDspLib.getFloat(p, h, 'stereo.band$i') ?? 0.0
      );
    }
    final lpParamsRb = <double>[];
    for (var i = 1; i <= 8; i++) {
      lpParamsRb.add(
        AuraDspLib.getFloat(p, h, 'liveprog.param$i') ?? 0.0
      );
    }

    return {
      'evt': 'params',
      // RV22-APP-02：回显请求 rid，接收侧据此丢弃旧请求
      // 迟到回包；不带 rid 时守卫恒不触发（死代码）。
      'rid': rid,
      'bassEnable': rdInt(iBass) ?? 0,
      'bassGain': bassGainVal,
      'reverbPreset': rdInt(iRev) ?? -1,
      'reverbEngine': rdInt(iRevEng) ?? -1,
      'reverbPredelay': rdFloat(iRevPre) ?? 0.0,
      'reverbLfe': rdInt(iRevLfe) ?? 0,
      'stereoMix':
          rdFloat(iMix) ??
          0.0, // 兜底必须=ParamDefaults.stereoMix（UI 为真，原 0.5）
      'eqEnable': rdInt(iEq) ?? 0,
      'postGain': rdFloat(iPost) ?? 0.0,
      'limiterEnable': rdInt(iLim) ?? 1,
      'channelsMode': rdInt(iCh) ?? 0,
      'channelsCount': rdInt(iChCount) ?? 2,
      'channelsCountMode': rdInt(iChCountMode) ?? 0,
      'channelsLayout': rdInt(iChLayout) ?? 0,
      'lpEnable': rdInt(iLpEn) ?? 0,
      'lpStatus': rdInt(iLpSt) ?? 0,
      'lpMcEnable': rdInt(iLpMcEn) ?? 0,
      'lpMcStatus': rdInt(iLpMcSt) ?? 0,
      'convEnable': rdInt(iCvEn) ?? 0,
      'convReady': cvReady,
      'convFrames': rdInt(iCvF) ?? 0,
      'convChannels': cvChannels,
      'convSrcRate': rdInt(iCvSr) ?? 0,
      'convPeak': rdFloat(iCvPk) ?? 0.0,
      'convSpectrum': (cvReady == 1 && cvChannels > 0)
          ? readIrSpectrum(cvChannels)
          : null,
      'tubeEnable': rdInt(iTb) ?? 0,
      'tubeStyle': rdInt(iTbS) ?? 0,
      'tubeMix': rdFloat(iTbM) ?? 1.0,
      'tubeCompensation': rdFloat(iTbC) ?? 0.0,
      'xfeedEnable': rdInt(iXf) ?? 0,
      'xfeedMode': rdInt(iXfM) ?? 0,
      'xfeedFcut': rdFloat(iXfFc) ?? 700.0,
      'xfeedFeed': rdFloat(iXfFd) ?? 4.5,
      'stereoBandUsed': rdInt(iSbU) ?? 0,
      'convMix': rdFloat(iCvM) ?? 1.0,
      'ddcEnable': rdInt(iDdE) ?? 0,
      'ddcReady': rdInt(iDdR) ?? 0,
      'shelfEnable': rdInt(iShE) ?? 0,
      'shelfFreq': rdFloat(iShF) ?? 100.0,
      'shelfGain': rdFloat(iShG) ?? 0.0,
      'shelfChannels': rdInt(iShC) ?? 0xFF,
      'bassmonoEnable': rdInt(iBmE) ?? 0,
      'bassmonoFreq': rdFloat(iBmF) ?? 120.0,
      'bassmonoPairs': rdInt(iBmP) ?? 1,
      'bassmonoMerge': rdInt(iBmM) ?? 0,
      'haasEnable': rdInt(iHsE) ?? 0,
      'haasDelay': rdFloat(iHsD) ?? 12.0,
      'haasMix': rdFloat(iHsM) ?? 1.0,
      'haasSide': rdInt(iHsS) ?? 0,
      'spatialEnable': rdInt(iSpE) ?? 0,
      'spatialStyle': rdInt(iSpS) ?? 0,
      'spatialRoom': rdFloat(iSpR) ?? 0.7,
      'spatialWidth': rdFloat(iSpW) ?? 1.0,
      'spatialCenter': rdFloat(iSpC) ?? 0.8,
      'spatialOutGain': rdFloat(iSpG) ?? 0.0,
      'spatialAutoGain': rdInt(iSpA) ?? 0,
      // P-2 修复：补齐 mix/elevation/binaural（fallback 取引擎
      // struct 默认：1.0 / 0.0 / 0，三层一致）。WP1 移除 fdn/late。
      'spatialMix': rdFloat(iSpM) ?? 1.0,
      'spatialElevation': rdFloat(iSpEl) ?? 0.0,
      'spatialBinaural': rdInt(iSpBi) ?? 0,
      'spatialOutput': rdInt(iSpO) ?? 0,
      'spatialHeadAzim': rdFloat(iSpH) ?? 0.0,
      'spatialHeadTrack': rdInt(iSpT) ?? 0,
      'spatialHeadPitch': rdFloat(iSpPi) ?? 0.0,
      'spatialHeadRoll': rdFloat(iSpRo) ?? 0.0,
      'spatialDistance': rdFloat(iSpDi) ?? 0.0,
      'spatialLateSend': rdFloat(iSpLs) ?? 0.0,
      'spatialHrtf': rdInt(iSpHt) ?? 0,
      'spatialMotion': rdInt(iSpMo) ?? 0,
      'spatialMotionSpeed': rdFloat(iSpMs) ?? 30.0,
      'exciterEnable': rdInt(iExE) ?? 0,
      'exciterAmount': rdFloat(iExA) ?? 0.3,
      'exciterHifreq': rdFloat(iExF) ?? 5000.0,
      'exciterEven': rdFloat(idp(ParamId.exciterEven)) ?? 0.0,
      'exciterChannels': rdInt(iExC) ?? 0xF7,
      'dyneqChannels': rdInt(iDyC) ?? 0xF7,
      'bassOutGain': rdFloat(iBoG) ?? 0.0,
      'bassAutoGain': rdInt(iBoA) ?? 0,
      'eqOutGain': rdFloat(iEoG) ?? 0.0,
      'eqAutoGain': rdInt(iEoA) ?? 0,
      'tubeOutGain': rdFloat(iToG) ?? 0.0,
      'tubeAutoGain': rdInt(iToA) ?? 0,
      'compOutGain': rdFloat(iCoG) ?? 0.0,
      'compAutoGain': rdInt(iCoA) ?? 0,
      'reverbOutGain': rdFloat(iRoG) ?? 0.0,
      'reverbAutoGain': rdInt(iRoA) ?? 0,
      'exciterOversample': rdInt(iExOs) ?? 1,
      'tubeOversample': rdInt(iTbOs) ?? 1,
      'limiterRelease': rdFloat(iLimRel) ?? 100.0,
      'limiterThreshold': rdFloat(iLimThresh) ?? -0.1,
      'limiterLink': rdInt(iLimLink) ?? 1,
      'limiterLookahead': rdInt(iLimLook) ?? 0,
      'gateEnable': rdInt(iGtE) ?? 0,
      'gateThreshold': rdFloat(iGtT) ?? -40.0,
      'gateAttack': rdFloat(iGtA) ?? 10.0,
      'gateRelease': rdFloat(iGtR) ?? 100.0,
      'gateHysteresis': rdFloat(iGtHys) ?? 3.0,
      'gateRange': rdFloat(iGtRange) ?? -60.0,
      'gateHoldMs': rdFloat(iGtHold) ?? 10.0,
      'gateAutoGain': rdInt(iGtG) ?? 0,
      'gateChannels': rdInt(iGtC) ?? 0xFF,
      'deesserEnable': rdInt(iDsE) ?? 0,
      'deesserFreq': rdFloat(iDsF) ?? 6000.0,
      'deesserAmount': rdFloat(iDsA) ?? 0.5,
      'deesserThreshold': rdFloat(iDsT) ?? -26.0,
      'deesserChannels': rdInt(iDsC) ?? 0xFF,
      'dyneqEnable': rdInt(iDyE) ?? 0,
      'dyneqAttack': rdFloat(iDyA) ?? 2.0,
      'dyneqRelease': rdFloat(iDyR) ?? 120.0,
      'dyneqB1Attack': rdFloat(iDyB1A) ?? 20.0,
      'dyneqB1Release': rdFloat(iDyB1R) ?? 120.0,
      'dyneqB2Attack': rdFloat(iDyB2A) ?? 10.0,
      'dyneqB2Release': rdFloat(iDyB2R) ?? 100.0,
      'dyneqB3Attack': rdFloat(iDyB3A) ?? 2.0,
      'dyneqB3Release': rdFloat(iDyB3R) ?? 120.0,
      'dyneqLowEnable': rdInt(iDyLE) ?? 0,
      'dyneqLowFreq': rdFloat(iDyLF) ?? 120.0,
      'dyneqLowQ': rdFloat(iDyLQ) ?? 0.707,
      'dyneqLowGain': rdFloat(iDyLG) ?? 0.0,
      'dyneqLowRange': rdFloat(iDyLR) ?? 6.0,
      'dyneqLowThreshold': rdFloat(iDyLT) ?? -30.0,
      'dyneqMidEnable': rdInt(iDyME) ?? 0,
      'dyneqMidFreq': rdFloat(iDyMF) ?? 1000.0,
      'dyneqMidQ': rdFloat(iDyMQ) ?? 1.0,
      'dyneqMidGain': rdFloat(iDyMG) ?? 0.0,
      'dyneqMidRange': rdFloat(iDyMR) ?? 6.0,
      'dyneqMidThreshold': rdFloat(iDyMT) ?? -30.0,
      'dyneqHighEnable': rdInt(iDyHE) ?? 0,
      'dyneqHighFreq': rdFloat(iDyHF) ?? 6000.0,
      'dyneqHighQ': rdFloat(iDyHQ) ?? 0.707,
      'dyneqHighGain': rdFloat(iDyHG) ?? 0.0,
      'dyneqHighRange': rdFloat(iDyHR) ?? 6.0,
      'dyneqHighThreshold': rdFloat(iDyHT) ?? -30.0,
      'loudnessEnable': rdInt(iLdE) ?? 0,
      'loudnessAmount': rdFloat(iLdA) ?? 0.5,
      'bassHarmonics': rdFloat(iBhH) ?? 0.45,
      'bassHarmonicBlend': rdFloat(iBhB) ?? 0.5,
      'bassSubFreq': rdFloat(iBhS) ?? 25.0,
      'bassCutoffF': rdFloat(iBhC) ?? 120.0,
      'filterEnable': rdInt(iFtE) ?? 0,
      'filterType': rdInt(iFtT) ?? 0,
      'filterFreq': rdFloat(iFtF) ?? 80.0,
      'filterQ': rdFloat(iFtQ) ?? 0.707,
      'filterChannels': rdInt(iFtC) ?? 0xFF,
      'fvDecay': rdFloat(iFvD) ?? 0.5,
      'fvDamp': rdFloat(iFvDa) ?? 0.5,
      'fvWet':
          rdFloat(iFvW) ??
          0.35, // 兜底必须=ParamDefaults.fvWet（UI 为真，原 0.3）
      'fvDry': rdFloat(iFvDr) ?? 1.0,
      'compEnable': rdInt(iCpE) ?? 0,
      'compGranularity': rdInt(iCpG) ?? 1,
      'compTfresolution': rdInt(iCpR) ?? 1,
      'compThreshold': rdFloat(iCpTh) ?? -18.0,
      'compRatio': rdFloat(iCpRa) ?? 4.0,
      'compKnee': rdFloat(iCpK) ?? 0.0,
      'compMix': rdFloat(iCpM) ?? 1.0,
      'compAttack': rdFloat(iCpA) ?? 0.14,
      'compRelease': rdFloat(iCpRel) ?? 0.14,
      'compScHpf': rdFloat(iCpSc) ?? 0.0,
      'compMultiband': rdInt(iMb) ?? 0,
      'compBandThresholds': [
        for (var i = 0; i < 7; i++) rdFloat(iBT[i]) ?? -18.0,
      ],
      'compBandRatios': [
        for (var i = 0; i < 7; i++) rdFloat(iBR[i]) ?? 4.0
      ],
      'compBandKnees': [
        for (var i = 0; i < 7; i++) rdFloat(iBK[i]) ?? 0.0
      ],
      'compBandAttacks': [
        for (var i = 0; i < 7; i++) rdFloat(iBA[i]) ?? 0.14
      ],
      'compBandReleases': [
        for (var i = 0; i < 7; i++) rdFloat(iBRel[i]) ?? 0.14,
      ],
      'compBandEnables': [
        for (var i = 0; i < 7; i++) (rdInt(iBE[i]) ?? 1) != 0,
      ],
      'compBandSolos': [
        for (var i = 0; i < 7; i++) (rdInt(iBS[i]) ?? 0) != 0
      ],
      'compBandMutes': [
        for (var i = 0; i < 7; i++) (rdInt(iBM[i]) ?? 0) != 0
      ],
      'compFreqs': [
        for (var i = 0; i < 7; i++)
          rdFloat(iCpF[i]) ??
              [95.0, 200.0, 400.0, 800.0, 1600.0, 3400.0, 7500.0][i],
      ],
      'compGains': [
        for (var i = 0; i < 7; i++) rdFloat(iCpGn[i]) ?? -0.35
      ],
      'arbmagEnable': rdInt(iArbE) ?? 0,
      'arbmagReady': rdInt(iArbR) ?? 0,
      'arbmagNodeCount': rdInt(iArbN) ?? 0,
      // P3 增量回读参数键
      'inputGain': inGainRb,
      'inputBalanceL': inBalLRb,
      'inputBalanceR': inBalRRb,
      'inputBalanceCh': inBalChRb,
      'tubeGain': tbGainRb,
      'stereoEnable': stOnRb,
      'stereoBands': stBandsRb,
      'fvRoomSize': fvRoomSizeRb,
      'fvWidth': fvWidthRb,
      'eqBandsCount': eqBandsCountRb,
      'eqFilter': eqFilterRb,
      'eqInterp': eqInterpRb,
      'eqQ': eqQRb,
      'bassMode': bassModeRb,
      'bassIntensity': bassIntensityRb,
      'lpParams': lpParamsRb,
      'chainOrder': chainOrderRb,
      // 字符串回读（调研 §1.2）：null=引擎无副本或超 cap，主 isolate 按 null 跳过
      'lpCode': lpCodeRb,
      'arbmagString': arbmagRb,
      'eqCurve': eqCurveRb,
    };
  } finally {
    idArena.dispose();
  }
}

/// RV27-A-06：syncMirrors 快照合并（序号守卫，禁止整表回滚）。
///
/// 音频 isolate 的镜像只在控制请求 ack 后更新；快照可能在某 setParam
/// 已入 worker 队列、ack 未回时拍下——旧实现 clear+整表替换会把该
/// 在途新值回滚成快照旧值，APO/ASIO 参数块随之撕裂。
///
/// 口径：每个镜像变更请求带单调序号（worker reqId）；worker 逐键记录
/// 最后应用序号；快照带 baseSeq（拍快照时音频侧已 ack 的最大序号）。
/// 键的 worker 序号 > baseSeq 说明 worker 已应用比快照更新的请求，
/// 跳过该键；否则快照至少同新，应用并推进键序号。快照缺失的键保留
/// （音频侧镜像从不删键，缺失只可能是在途新键）。
void applyMirrorSync({
  required Map<String, ({bool isFloat, double value})> paramMirror,
  required Map<String, int> paramSeq,
  required Map<String, String> strMirror,
  required Map<String, int> strSeq,
  required Object? params,
  required Object? strs,
  required int baseSeq,
}) {
  if (params is Map) {
    for (final e in params.entries) {
      final key = e.key as String;
      if ((paramSeq[key] ?? 0) > baseSeq) continue;
      final v = e.value;
      if (v is Map) {
        paramMirror[key] = (
          isFloat: v['isFloat'] == true,
          value: (v['value'] as num).toDouble(),
        );
        if (baseSeq > (paramSeq[key] ?? 0)) paramSeq[key] = baseSeq;
      }
    }
  }
  if (strs is Map) {
    for (final e in strs.entries) {
      final key = e.key as String;
      if ((strSeq[key] ?? 0) > baseSeq) continue;
      strMirror[key] = e.value as String;
      if (baseSeq > (strSeq[key] ?? 0)) strSeq[key] = baseSeq;
    }
  }
}
