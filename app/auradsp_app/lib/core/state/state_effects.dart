// part of state.dart —— P5 按区拆分，extension 包装零逻辑改动。
part of '../state.dart';

/// 删除磁盘上的 HRIR profile 文件（存在才删）。
///
/// 可替换的测试缝（APP-37 回归用）：跨平台无法稳定制造「文件存在但删不掉」
/// （Windows 上目录只读属性不阻止删除，Linux 上文件只读同样能删），用例通过
/// 替换本函数模拟失败。生产代码不得赋值。
void Function(String path) deleteHrtfProfileFile = (String path) {
  final file = File(path);
  if (file.existsSync()) file.deleteSync();
};

/// 测试 seam：导入解析器默认直连 HrtfProfile.loadDirectory；竞态用例
/// 需要可延迟的解析 future。生产路径不使用替换值。
Future<HrtfProfile> Function(String path) hrtfDirectoryLoaderForTesting =
    HrtfProfile.loadDirectory;

/// spatial.style 0/1/2 的规范预设值（与引擎 hook_spatial_style 同源）。
/// 3 = 自定义，不套用任何预设。
({double room, double width, double center}) _spatialPresetFor(int style) {
  if (style == 0) return (room: 0.7, width: 1.0, center: 0.8);
  if (style == 1) return (room: 0.25, width: 1.1, center: 0.5);
  return (room: 0.0, width: 1.0, center: 0.5);
}

/// 三个自定义参数是否仍与 style 0..2 的规范预设一致。
bool _spatialMatchesPreset(
    int style, double room, double width, double center) {
  if (style < 0 || style > 2) return false;
  final preset = _spatialPresetFor(style);
  return (room - preset.room).abs() < 1e-6 &&
      (width - preset.width).abs() < 1e-6 &&
      (center - preset.center).abs() < 1e-6;
}

/// 全部效果 setter（同构块）：comp/bass/spatial/reverb/gate/deesser/
/// dyneq/loudness/arbmag/filter/shelf/tube/exciter/haas/crossfeed/
/// bassmono/limiter/inputGain 各组 + autoGain/outputGain 对 + 头追/
/// 音源/分类 UI 状态。
///
/// 方法体逐字保留自 AppModel 类体（notifyListeners() 按 P2 约定改调
/// _notifyUi()）。本块为历史层叠顺序（非按效果分组），与搬迁前一致；
/// IDE outline 可按方法名跳读。
extension StateEffects on AppModel {
  /// 混响预设：废除品质档拦截限制，无条件自由放行。
  /// `reverb.preset` 是唯一开关（-1 关 / -2 自定义 / 0..18 预设）。
  void setReverbPreset(int v, {String? autoQualityMsg}) {
    if (v != -1) _lastReverbPreset = v;
    setInt('reverb.preset', v);
  }

  void setTubeEnabled(bool on) {
    setInt(ParamId.tubeEnable, on ? 1 : 0);
  }

  void setCrossfeedEnabled(bool on) {
    xfeedOn = on;
    setInt(ParamId.xfeedEnable, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCrossfeedMode(int mode) {
    xfeedMode = mode.clamp(0, 3);
    if (xfeedMode == 0) {
      xfeedFcut = 700.0;
      xfeedFeed = 4.5;
      setFloat(ParamId.xfeedFcut, xfeedFcut);
      setFloat(ParamId.xfeedFeed, xfeedFeed);
    } else if (xfeedMode == 1) {
      xfeedFcut = 700.0;
      xfeedFeed = 6.0;
      setFloat(ParamId.xfeedFcut, xfeedFcut);
      setFloat(ParamId.xfeedFeed, xfeedFeed);
    } else if (xfeedMode == 2) {
      xfeedFcut = 650.0;
      xfeedFeed = 9.5;
      setFloat(ParamId.xfeedFcut, xfeedFcut);
      setFloat(ParamId.xfeedFeed, xfeedFeed);
    }
    setInt(ParamId.xfeedMode, xfeedMode);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCrossfeedFcut(double v) {
    xfeedFcut = v.clamp(300.0, 2000.0);
    xfeedMode = 3; // 联动切为自定义模式
    setInt(ParamId.xfeedMode, 3);
    setFloat(ParamId.xfeedFcut, xfeedFcut);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCrossfeedFeed(double v) {
    xfeedFeed = v.clamp(1.0, 15.0);
    xfeedMode = 3; // 联动切为自定义模式
    setInt(ParamId.xfeedMode, 3);
    setFloat(ParamId.xfeedFeed, xfeedFeed);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 低频单声道化（BassMono）：开关与分频点（stereo 解耦教训：独立开关位，
  /// 频率滑块到下限不关开关）。
  void setBassmonoEnabled(bool on) {
    bassmonoOn = on;
    if (on) _wantedBassmono = true;
    setInt(ParamId.bassmonoEnable, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setBassmonoFreq(double v) {
    bassmonoFreq = v.clamp(20.0, 300.0);
    setFloat(ParamId.bassmonoFreq, bassmonoFreq);
    _notifyUi();
    scheduleAutoSave();
  }

  void setBassmonoPairs(int pairs) {
    bassmonoPairs = pairs.clamp(0, 15);
    setInt(ParamId.bassmonoPairs, bassmonoPairs);
    _notifyUi();
    scheduleAutoSave();
  }

  void setBassmonoMerge(int merge) {
    bassmonoMerge = merge.clamp(0, 1);
    setInt(ParamId.bassmonoMerge, bassmonoMerge);
    _notifyUi();
    scheduleAutoSave();
  }

  /// Haas 差分环绕：右声道延迟 + 干湿混合（左声道恒直通，保单声道兼容）。
  void setHaasEnabled(bool on) {
    haasOn = on;
    setInt(ParamId.haasEnable, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setHaasDelay(double v) {
    haasDelayMs = v.clamp(0.0, 25.0);
    setFloat(ParamId.haasDelay, haasDelayMs);
    invalidateMeasuredLatency('haas');
    // haas 延迟即滑块值（纯延迟线，componentLatency 动态返回估算）；
    // 旧实现曾在此把它写进 _measuredLatencyMs 冒充实测，已随假测量分支
    // 一并移除（2026-10-18/19）。
    _notifyUi();
    scheduleAutoSave();
  }

  void setHaasMix(double v) {
    haasMix = v.clamp(0.0, 1.0);
    setFloat(ParamId.haasMix, haasMix);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 差分延迟侧：0=延迟右声道，1=延迟左声道（另一侧恒直通）。
  void setHaasSide(int side) {
    haasSide = side.clamp(0, 1);
    setInt(ParamId.haasSide, haasSide);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 空间音效 L1：总开关 + 风格（三预设即整组联动，引擎+界面同步覆盖）。
  void setSpatialEnabled(bool on) {
    spatialOn = on;
    setInt(ParamId.spatialEnable, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 风格：0=影院 / 1=定位 / 2=中性 / 3=自定义。
  ///
  /// 预设档只下发 `spatial.style`：引擎 hook_spatial_style 会同步写入
  /// room/width/center。若随后再下发这三个参数，引擎的
  /// hook_spatial_custom_param 会把 style 自动改成 3——选中预设却变成
  /// “自定义”。自定义档（3）保留当前值，不套用任何预设。
  void setSpatialStyle(int style) {
    spatialStyle = style.clamp(0, 3);
    if (spatialStyle != 3) {
      final preset = _spatialPresetFor(spatialStyle);
      spatialRoom = preset.room;
      spatialWidth = preset.width;
      spatialCenter = preset.center;
    }
    setInt(ParamId.spatialStyle, spatialStyle);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialRoom(double v) {
    spatialRoom = v.clamp(0.0, 1.0);
    if (spatialStyle >= 0 &&
        spatialStyle <= 2 &&
        (spatialRoom - _spatialPresetFor(spatialStyle).room).abs() < 1e-6) {
      // 预设规范值：引擎 style hook 已写入，重复下发会误触自定义态。
      _notifyUi();
      scheduleAutoSave();
      return;
    }
    _enterSpatialCustom();
    setFloat(ParamId.spatialRoom, spatialRoom);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialWidth(double v) {
    spatialWidth = v.clamp(0.5, 1.5);
    if (spatialStyle >= 0 &&
        spatialStyle <= 2 &&
        (spatialWidth - _spatialPresetFor(spatialStyle).width).abs() < 1e-6) {
      _notifyUi();
      scheduleAutoSave();
      return;
    }
    _enterSpatialCustom();
    setFloat(ParamId.spatialWidth, spatialWidth);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialCenter(double v) {
    spatialCenter = v.clamp(0.0, 1.0);
    if (spatialStyle >= 0 &&
        spatialStyle <= 2 &&
        (spatialCenter - _spatialPresetFor(spatialStyle).center).abs() < 1e-6) {
      _notifyUi();
      scheduleAutoSave();
      return;
    }
    _enterSpatialCustom();
    setFloat(ParamId.spatialCenter, spatialCenter);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 手动改风格下方任意空间塑形参数时切入自定义态（对齐引擎 set hook）。
  /// 头追外部数据流（persist=false）不触发，避免 30Hz 自动把预设改成自定义。
  void _enterSpatialCustom() {
    if (spatialStyle == 3 || spatialCustomAutoSuppressed) return;
    spatialStyle = 3;
    setInt(ParamId.spatialStyle, 3);
  }

  /// 预设/会话回填结束后对账：style 0..2 但 room/width/center 偏离该档
  /// 规范值（旧会话把自定义 3 钳成 2 等）→ 迁移为自定义 3，保留原值。
  /// 回填期间 setter 被抑制，由预设应用末尾显式调用。
  void normalizeSpatialStyleAfterPresetApply() {
    if (spatialStyle < 0 || spatialStyle > 2) return;
    if (_spatialMatchesPreset(
        spatialStyle, spatialRoom, spatialWidth, spatialCenter)) {
      return;
    }
    setSpatialStyle(3);
  }

  void setSpatialOutGain(double v) {
    spatialOutGain = v.clamp(-12.0, 6.0);
    setFloat(ParamId.spatialOutGain, spatialOutGain);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialAutoGain(bool on) {
    spatialAutoGain = on;
    setInt(ParamId.spatialAutoGain, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialMix(double v) {
    spatialMix = v.clamp(0.0, 1.0);
    _enterSpatialCustom();
    setFloat(ParamId.spatialMix, spatialMix);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialElevation(double v) {
    spatialElevation = v.clamp(-30.0, 30.0);
    _enterSpatialCustom();
    setFloat(ParamId.spatialElevation, spatialElevation);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialBinaural(bool on) {
    spatialBinaural = on;
    _enterSpatialCustom();
    setInt(ParamId.spatialBinaural, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 输出目标：0=auto（旧行为）、1=耳机、2=扬声器。
  /// 扬声器目标下引擎忽略 binaural 请求（物理多声道端点不被折叠成 FL/FR）。
  void setSpatialOutput(int v) {
    spatialOutput = v.clamp(0, 2);
    setInt(ParamId.spatialOutput, spatialOutput);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 头部朝向（手动或 OpenTrack 外部数据；引擎按块级 15ms 平滑消费）。
  void setSpatialHeadAzim(double v, {bool persist = true}) {
    final next = v.clamp(-180.0, 180.0);
    if ((next - spatialHeadAzim).abs() < 0.25) return;
    spatialHeadAzim = next;
    if (persist) _enterSpatialCustom();
    setFloat(ParamId.spatialHeadAzim, spatialHeadAzim);
    _notifyUi();
    if (persist) scheduleAutoSave();
  }

  void setSpatialHeadTrack(bool on) {
    _enterSpatialCustom();
    if (on && spatialMotion != 1) {
      // 兼容旧会话/预设：显式打开“头部跟随”自动进入 motion=1。
      spatialMotion = 1;
      setInt(ParamId.spatialMotion, 1);
    }
    if (on) {
      // 自动跟随尚未收到数据时必须保持 0°（用户要求）。
      spatialHeadAzim = 0.0;
      spatialHeadPitch = 0.0;
      setFloat(ParamId.spatialHeadAzim, 0.0);
      setFloat(ParamId.spatialHeadPitch, 0.0);
    }
    // L-33（2026-12-20）：侧倾没有手动控件（方位/俯仰有滑块）。关闭自动跟随后
    // 若保留上一次跟踪值，引擎仍会应用它，用户只能靠「回中」才能清掉——开关
    // 两个方向都清零（打开时同上面的「收到数据前保持 0°」）。
    spatialHeadRoll = 0.0;
    setFloat(ParamId.spatialHeadRoll, 0.0);
    spatialHeadTrack = on;
    setInt(ParamId.spatialHeadTrack, on ? 1 : 0);
    _syncHeadTracker();
    _notifyUi();
    scheduleAutoSave();
  }

  /// 声像运动：0=无（固定 0°）、1=头部跟随、2=3D 环绕。
  void setSpatialMotion(int v) {
    final mode = v.clamp(0, 2);
    if (mode == spatialMotion) return;
    _enterSpatialCustom();
    if (mode != 1 && spatialHeadTrack) {
      spatialHeadTrack = false;
      setInt(ParamId.spatialHeadTrack, 0);
      _syncHeadTracker();
    }
    if (mode == 0 || mode == 2) {
      spatialHeadAzim = 0.0;
      spatialHeadPitch = 0.0;
      spatialHeadRoll = 0.0;
      setFloat(ParamId.spatialHeadAzim, 0.0);
      setFloat(ParamId.spatialHeadPitch, 0.0);
      setFloat(ParamId.spatialHeadRoll, 0.0);
    }
    spatialMotion = mode;
    setInt(ParamId.spatialMotion, mode);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialMotionSpeed(double v) {
    // 2026-12-18：有符号角速度（负值 = 逆时针环绕）。
    spatialMotionSpeed = v.clamp(-180.0, 180.0);
    _enterSpatialCustom();
    setFloat(ParamId.spatialMotionSpeed, spatialMotionSpeed);
    _notifyUi();
    scheduleAutoSave();
  }

  /// OpenTrack UDP 端口；运行中修改会重启监听。App 侧配置，不进引擎参数。
  void setHeadTrackerPort(int port) {
    final p = port.clamp(1, 65535);
    if (p == headTrackerPort) return;
    headTrackerPort = p;
    config.headTrackerPort = p;
    ConfigManager.save(config);
    // RV18-APP-05：bind 在途（pending）/已失败时改端口也要重启，
    // 否则新端口永不生效、旧端口继续监听。
    if (spatialHeadTrack) {
      _headTracker.stop();
      _startHeadTracker();
    }
    _notifyUi();
    scheduleAutoSave();
  }

  /// Phase 1 头追 6DoF：俯仰/侧倾（度）。外部跟踪与手动滑块共用；
  /// persist=false 用于 30Hz 外部数据流，避免高频落盘。
  void setSpatialHeadPitch(double v, {bool persist = true}) {
    final next = v.clamp(-80.0, 80.0);
    if ((next - spatialHeadPitch).abs() < 0.05) return;
    spatialHeadPitch = next;
    if (persist) _enterSpatialCustom();
    setFloat(ParamId.spatialHeadPitch, spatialHeadPitch);
    _notifyUi();
    if (persist) scheduleAutoSave();
  }

  void setSpatialHeadRoll(double v, {bool persist = true}) {
    final next = v.clamp(-80.0, 80.0);
    if ((next - spatialHeadRoll).abs() < 0.05) return;
    spatialHeadRoll = next;
    if (persist) _enterSpatialCustom();
    setFloat(ParamId.spatialHeadRoll, spatialHeadRoll);
    _notifyUi();
    if (persist) scheduleAutoSave();
  }

  void setSpatialDistance(double v) {
    spatialDistance = v.clamp(0.0, 1.0);
    _enterSpatialCustom();
    setFloat(ParamId.spatialDistance, spatialDistance);
    _notifyUi();
    scheduleAutoSave();
  }

  /// 头追回中：运行中把当前姿态设为零点；未运行时把三轴清零。
  void recenterHeadTracking() {
    if (spatialHeadTrack && _headTracker.isRunning) {
      _headTracker.recenter();
    }
    spatialHeadAzim = 0.0;
    spatialHeadPitch = 0.0;
    spatialHeadRoll = 0.0;
    setFloat(ParamId.spatialHeadAzim, 0.0);
    setFloat(ParamId.spatialHeadPitch, 0.0);
    setFloat(ParamId.spatialHeadRoll, 0.0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialLateSend(double v) {
    spatialLateSend = v.clamp(0.0, 1.0);
    _enterSpatialCustom();
    setFloat(ParamId.spatialLateSend, spatialLateSend);
    _notifyUi();
    scheduleAutoSave();
  }

  void setSpatialHrtf(bool on) {
    spatialHrtf = on;
    _enterSpatialCustom();
    setInt(ParamId.spatialHrtf, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  /// M-17（2026-12-21）：HRIR 解析异常按结构化 code 走 l10n；未知 code 退回
  /// 中文原文（仅调试兜底，不用于新增分支）。
  String _hrtfProfileErrorText(HrtfProfileException e) {
    final l = l10n;
    final p = e.params;
    switch (e.code) {
    case 'dirMissing':
      return l.hrtfErrDirMissing;
    case 'manifestMissing':
      return l.hrtfErrManifestMissing;
    case 'manifestReadFailed':
      return l.hrtfErrManifestReadFailed(p['detail'] ?? '');
    case 'manifestTooLarge':
      return l.hrtfErrManifestTooLarge(p['size'] ?? '', p['max'] ?? '');
    case 'manifestNotObject':
      return l.hrtfErrManifestNotObject;
    case 'manifestParseFailed':
      return l.hrtfErrManifestParseFailed(p['detail'] ?? '');
    case 'versionUnsupported':
      return l.hrtfErrVersionUnsupported;
    case 'directionsEmpty':
      return l.hrtfErrDirectionsEmpty;
    case 'directionsTooMany':
      return l.hrtfErrDirectionsTooMany(p['count'] ?? '', p['max'] ?? '');
    case 'directionNotObject':
      return l.hrtfErrDirectionNotObject(p['index'] ?? '');
    case 'directionAngleType':
      return l.hrtfErrDirectionAngleType(p['index'] ?? '');
    case 'directionAngleRange':
      return l.hrtfErrDirectionAngleRange(p['index'] ?? '');
    case 'directionFileChannels':
      return l.hrtfErrDirectionFileChannels(p['index'] ?? '', p['channels'] ?? '');
    case 'directionPairMissing':
      return l.hrtfErrDirectionPairMissing(p['index'] ?? '');
    case 'directionPairRateMismatch':
      return l.hrtfErrDirectionPairRateMismatch(p['index'] ?? '');
    case 'sampleRateMismatch':
      return l.hrtfErrSampleRateMismatch(p['a'] ?? '', p['b'] ?? '');
    case 'tapsInvalid':
      return l.hrtfErrTapsInvalid;
    case 'tapsTooLarge':
      return l.hrtfErrTapsTooLarge(p['max'] ?? '');
    case 'fileTooShort':
      return l.hrtfErrFileTooShort;
    case 'fileMagicMismatch':
      return l.hrtfErrFileMagicMismatch;
    case 'fileVersionUnsupported':
      return l.hrtfErrFileVersionUnsupported;
    case 'fileDirectionsInvalid':
      return l.hrtfErrFileDirectionsInvalid;
    case 'fileTapsInvalid':
      return l.hrtfErrFileTapsInvalid;
    case 'fileTruncated':
      return l.hrtfErrFileTruncated;
    case 'fileTooLarge':
      return l.hrtfErrFileTooLarge;
    case 'fileSampleRateInvalid':
      return l.hrtfErrFileSampleRateInvalid;
    case 'fileNonFinite':
      return l.hrtfErrFileNonFinite;
    case 'fileAngleRange':
      return l.hrtfErrFileAngleRange;
    case 'pathOutsidePackage':
      return l.hrtfErrPathOutsidePackage(p['path'] ?? '');
    case 'pathEscapesDir':
      return l.hrtfErrPathEscapesDir(p['path'] ?? '');
    case 'wavMissing':
      return l.hrtfErrWavMissing(p['path'] ?? '');
    case 'wavUnreadable':
      return l.hrtfErrWavUnreadable(p['path'] ?? '', p['detail'] ?? '');
    case 'wavTooLarge':
      return l.hrtfErrWavTooLarge(p['size'] ?? '', p['max'] ?? '', p['path'] ?? '');
    case 'wavTooShort':
      return l.hrtfErrWavTooShort(p['path'] ?? '');
    case 'notWav':
      return l.hrtfErrNotWav(p['path'] ?? '');
    case 'wavMissingChunks':
      return l.hrtfErrWavMissingChunks(p['path'] ?? '');
    case 'wavChannelsUnsupported':
      return l.hrtfErrWavChannelsUnsupported(p['path'] ?? '');
    case 'wavFormatUnsupported':
      return l.hrtfErrWavFormatUnsupported(p['path'] ?? '');
    case 'wavSampleRateInvalid':
      return l.hrtfErrWavSampleRateInvalid(p['rate'] ?? '', p['path'] ?? '');
    case 'wavBitDepthInvalid':
      return l.hrtfErrWavBitDepthInvalid;
    case 'wavNoFrames':
      return l.hrtfErrWavNoFrames(p['path'] ?? '');
    case 'wavNonFinite':
      return l.hrtfErrWavNonFinite(p['path'] ?? '');
    case 'floatWavBitsUnsupported':
      return l.hrtfErrFloatWavBitsUnsupported;
    case 'pcmBitsUnsupported':
      return l.hrtfErrPcmBitsUnsupported(p['bits'] ?? '');
      default:
        return e.message;
    }
  }

  /// 导入用户 HRIR 目录（manifest.json + WAV）。解析在 UI isolate；成功后
  /// 持久化 AHR1 字节并发送给音频 isolate 上传到引擎。
  Future<void> importHrtfDirectory(String path) async {
    final importGen = ++_hrtfImportGen;
    hrtfBusy = true;
    hrtfError = null;
    _notifyUi();
    try {
      final profile = await hrtfDirectoryLoaderForTesting(path);
      // 解析期间 clear/新导入/dispose 已推进代际：不得复活旧 profile。
      if (_disposed || importGen != _hrtfImportGen) return;
      // RV18-APP-03：以 hrtfStatus 成功为提交点——状态回执前不持久化、
      // 不置 count/name/path、不开 spatialHrtf。引擎拒绝（含 APO/无
      // 本地引擎）时旧 profile 与字段原样保留，坏 profile 不落盘复活。
      final uploadGen = _uploadHrtf(profile);
      _pendingHrtfImport = (
        profile: profile,
        path: path,
        uploadGen: uploadGen,
      );
      _hrtfImportTimer?.cancel();
      final pending = _pendingHrtfImport;
      _hrtfImportTimer = Timer(hrtfImportTimeoutForTesting, () {
        // 同一条 pending 超时即清；即使全局上传代际被回放推进，也不能
        // 留下永久 hrtfBusy（回执可能已丢）。
        if (_pendingHrtfImport != pending) return;
        _pendingHrtfImport = null;
        hrtfBusy = false;
        hrtfError = l10n.hrtfErrImportTimeout;
        // RV22-APP-04：超时必须推进上传代际——迟到成功回执 gen 仍
        // 相等时会被采纳改 count/taps，却因 pending 已清不落盘不更
        // 新 name/path，引擎/UI/bin 三方分叉。推进后迟到回执整份
        // 忽略，再补 restore 旧档把引擎对齐回 UI 真相。
        _hrtfUploadGen++;
        _notifyUi();
        _recoverAfterHrtfImportFailure();
      });
    } catch (e) {
      if (_disposed || importGen != _hrtfImportGen) return;
      hrtfError = e is HrtfProfileException ? _hrtfProfileErrorText(e) : '$e';
      hrtfBusy = false;
      _notifyUi();
    }
  }

  /// hrtfStatus 成功回执时提交待导入 profile（state_events 调用）。
  void commitPendingHrtfImport(int ackGen) {
    final pending = _pendingHrtfImport;
    if (pending == null || pending.uploadGen != ackGen) return;
    _pendingHrtfImport = null;
    _hrtfImportTimer?.cancel();
    _hrtfImportTimer = null;
    hrtfBusy = false;
    final profile = pending.profile;
    try {
      File('${ConfigManager.baseDir}/hrtf_profile.bin')
          .writeAsBytesSync(profile.toBytes(), flush: true);
    } catch (e) {
      // 持久化失败不阻塞本次导入，但留痕给 UI。
      hrtfError = l10n.hrtfErrSaveFailed('$e');
    }
    hrtfPath = pending.path;
    hrtfName = profile.name;
    hrtfCount = profile.count;
    hrtfTaps = profile.taps;
    setSpatialHrtf(true);
    _notifyUi();
  }

  /// hrtfStatus 失败回执：丢弃待导入，旧字段/profile 不动。
  void failPendingHrtfImport(int ackGen) {
    final pending = _pendingHrtfImport;
    if (pending == null || pending.uploadGen != ackGen) return;
    _pendingHrtfImport = null;
    _hrtfImportTimer?.cancel();
    _hrtfImportTimer = null;
    hrtfBusy = false;
    // RV22-APP-04：pending 期间被挡住的 restore 无人补跑时，旧档
    // 永不进（新）引擎而 spatialHrtf 已回放为 true。失败后补跑。
    _recoverAfterHrtfImportFailure();
  }

  /// 导入失败/超时后的对齐：有已保存 profile 则补 restore 上传；
  /// 没有则发 clear，把引擎里可能已生效的超时导入清掉，与 UI 的
  /// 「无 profile」真相一致。restore 本身失败走 _onHrtfStatus 终态，
  /// 不再递归补跑。
  void _recoverAfterHrtfImportFailure() {
    if (_disposed) return;
    final file = File('${ConfigManager.baseDir}/hrtf_profile.bin');
    if (file.existsSync()) {
      unawaited(restoreSavedHrtfProfile(force: true));
    } else {
      _hrtfUploadGen++;
      send({'cmd': 'hrtfClear', 'gen': _hrtfUploadGen});
    }
  }

  int _uploadHrtf(HrtfProfile profile) {
    final gen = ++_hrtfUploadGen;
    send({
      'cmd': 'hrtfUpload',
      'gen': gen,
      'count': profile.count,
      'taps': profile.taps,
      'rate': profile.sampleRate,
      'dirs': profile.dirs,
      'left': profile.left,
      'right': profile.right,
    });
    return gen;
  }

  /// 恢复上次持久化的 HRIR profile。
  ///
  /// `force=true` 用于每个新的引擎实例（isolate 重启 / Android Root attach
  /// 的 HAL 实例）：profile 是引擎句柄内资源，不能只在进程生命周期上传一次。
  Future<void> restoreSavedHrtfProfile({bool force = false}) async {
    if (!force && _hrtfRestoreTried) return;
    // pending 导入拥有下一次上传：restore 若此时推进全局代际，会让导入
    // 的成功回执被陈旧判定丢弃并最终超时。等导入提交/失败后再恢复旧档。
    if (_pendingHrtfImport != null) return;
    _hrtfRestoreTried = true;
    final file = File('${ConfigManager.baseDir}/hrtf_profile.bin');
    if (!file.existsSync()) return;
    // RV18-APP-04：读文件 await 窗口内 clear/import 已推进上传代际
    // 时，本次恢复作废——不得把已清除的旧 profile 复活上传。
    final genAtStart = _hrtfUploadGen;
    try {
      final size = await file.length();
      if (size > HrtfProfile.maxSerializedBytes) {
        throw const HrtfProfileException(
          'HRIR 持久化文件过大',
          code: 'fileTooLarge',
        );
      }
      if (genAtStart != _hrtfUploadGen) return;
      final bytes = await file.readAsBytes();
      if (genAtStart != _hrtfUploadGen) return;
      final profile = HrtfProfile.fromBytes(bytes);
      _uploadHrtf(profile);
      hrtfName = profile.name;
      hrtfCount = profile.count;
      hrtfTaps = profile.taps;
      hrtfError = null;
      _notifyUi();
    } catch (e) {
      // RV22-APP-05：成功路径两次复验代际，catch 同样必须查——
      // restore await 期间用户已导入/clear 时，旧失败不得把错误
      // 记到新状态头上。RV22-APP-45：走 code→l10n 映射，不嵌中文原文。
      if (_disposed || genAtStart != _hrtfUploadGen) return;
      hrtfError = l10n.hrtfErrRestoreFailed(
        e is HrtfProfileException ? _hrtfProfileErrorText(e) : '$e',
      );
      _notifyUi();
    }
  }

  /// [deleteFile] 为 false 时只清运行时（引擎 profile 与界面状态），保留
  /// hrtf_profile.bin——resetConfig 的口径：外部资源文件本身不删除（与
  /// 卷积器 / VDC 一致），下次启动照常恢复。
  void clearHrtfProfile({bool deleteFile = true}) {
    // RV18-APP-03/04：作废在途导入与上传回执，清除后旧回执不得复活。
    _hrtfImportGen++;
    _pendingHrtfImport = null;
    _hrtfImportTimer?.cancel();
    _hrtfImportTimer = null;
    hrtfBusy = false;
    _hrtfUploadGen++;
    send({'cmd': 'hrtfClear', 'gen': _hrtfUploadGen});
    String? deleteError;
    if (deleteFile) {
      try {
        deleteHrtfProfileFile('${ConfigManager.baseDir}/hrtf_profile.bin');
      } catch (e) {
        // 删除失败必须让用户看见（APP-37）：残留文件会在下次启动被恢复成
        // 「已清除」的 profile——清除看似成功，重启后复活。
        deleteError = '$e';
      }
    }
    hrtfPath = null;
    hrtfName = '';
    hrtfCount = 0;
    hrtfTaps = 0;
    hrtfError =
        deleteError == null ? null : l10n.hrtfErrDeleteFailed(deleteError);
    setSpatialHrtf(false);
    _notifyUi();
  }

  void _syncHeadTracker() {
    if (spatialHeadTrack) {
      if (!_headTracker.isRunning) _startHeadTracker();
    } else {
      _headTracker.stop();
    }
  }

  /// 测试探针：头部跟踪 UDP 接收器是否正在监听（APP-1/APP-2 回归用）。
  @visibleForTesting
  bool get headTrackerRunningForTesting => _headTracker.isRunning;

  /// 测试探针：头追实际绑定端口（RV18-APP-05 改端口重启回归用）。
  @visibleForTesting
  int? get headTrackerBoundPortForTesting => _headTracker.boundPort;

  void _startHeadTracker() {
    // RV18-APP-05：回调带启动代际，被取代的先发者失败不关后发者。
    final gen = ++_headTrackerStartGen;
    _headTracker
          .start(
            port: headTrackerPort,
            onYaw: (yaw) {
              setSpatialHeadAzim(yaw, persist: false);
            },
            onPitch: (pitch) {
              setSpatialHeadPitch(pitch, persist: false);
            },
            onRoll: (roll) {
              setSpatialHeadRoll(roll, persist: false);
            },
          )
        .then((ok) {
          if (!ok && gen == _headTrackerStartGen && spatialHeadTrack) {
            spatialHeadTrack = false;
            setInt(ParamId.spatialHeadTrack, 0);
            _notifyUi();
          }
        });
  }

  /// 5.1 源模式切换（直通只在本地渲染 + raw 就绪 + 设备声道足够时生效，
  /// 否则自动回落混缩；桥注入试音恒走 fold，不受此开关影响）。
  void setSource51Mode(int mode) {
    source51Mode = mode.clamp(0, 1);
    send({'cmd': 'source51', 'value': source51Mode});
    _notifyUi();
    scheduleAutoSave();
  }

  /// 效果页分类切换（纯视图过滤，不动引擎；会话内有效）。
  void setEffectsCategory(String c) {
    effectsCategory = c;
    _notifyUi();
  }

  /// 激励器：只暴露 amount/hifreq，drive 固定 2.0（防调出刺耳）。
  void setExciterEnabled(bool on) {
    exciterOn = on;
    setInt(ParamId.exciterEnable, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setExciterAmount(double v) {
    exciterAmount = v.clamp(0.0, 1.0);
    setFloat(ParamId.exciterAmount, exciterAmount);
    _notifyUi();
    scheduleAutoSave();
  }

  void setExciterHifreq(double v) {
    exciterHifreq = v.clamp(3000.0, 10000.0);
    setFloat(ParamId.exciterHifreq, exciterHifreq);
    _notifyUi();
    scheduleAutoSave();
  }

  void setExciterEven(double v) {
    exciterEven = v.clamp(0.0, 1.0);
    setFloat(ParamId.exciterEven, exciterEven);
    _notifyUi();
    scheduleAutoSave();
  }

  void setInputGain(double v) {
    inputGain = v;
    setFloat(ParamId.inputGain, v);
    _notifyUi();
  }

  void setInputBalanceL(double v) {
    inputBalanceL = v;
    setFloat(ParamId.inputBalance(1), v);
    _notifyUi();
  }

  void setInputBalanceR(double v) {
    inputBalanceR = v;
    setFloat(ParamId.inputBalance(2), v);
    _notifyUi();
  }

  /// 兼容旧调用点：`freeverb.enable` 已退役，转发到唯一开关。
  /// 旧调用点仍可工作，但不再向引擎发送 freeverb.enable。
  void setFreeverbEnabled(bool on, {String? autoQualityMsg}) {
    setSpatialReverbEnabled(on);
  }

  /// 预设对应的 3D 可视化参数（仅本地；引擎按路径使用预设表或 vendor
  /// 原生参数，不再把预设值写进 freeverb.*）。
  (double, double, double, double, double, double) _reverbVizFor(int id) {
    return switch (id) {
      5 => (0.85, 0.25, 0.45, 1.0, 1.5, 1.0), // 大音乐厅
      3 => (0.75, 0.30, 0.40, 1.0, 1.3, 1.0), // 音乐厅
      1 => (0.65, 0.35, 0.35, 1.0, 1.1, 0.9), // 中音乐厅
      2 => (0.55, 0.40, 0.30, 1.0, 0.9, 0.85), // 小音乐厅
      9 => (0.45, 0.45, 0.28, 1.0, 0.8, 0.8), // 录音棚
      7 => (0.35, 0.50, 0.25, 1.0, 0.65, 0.75), // 房间
      11 => (0.30, 0.50, 0.30, 1.0, 1.2, 0.9), // 大礼堂
      15 => (0.70, 0.15, 0.35, 1.0, 1.0, 1.0), // 板式混响
      _ => (0.70, 0.15, 0.35, 1.0, 1.0, 1.0), // 非 curated 旧预设
    };
  }

  void selectReverbPreset(int id) {
    if (id < -2 || id > 18) return;
    // 禁止显示与使用旧版预设 0，统一规整到精选第一档（5 大音乐厅）
    final targetId = (id == 0) ? kReverbCuratedPresets.first : id;
    if (targetId == -1) {
      // 记住关闭前的预设（含 -2 自定义），重新开启时恢复。
      if (reverbPreset != -1) {
        _lastReverbPreset = (reverbPreset <= 0 && reverbPreset != -2)
            ? kReverbCuratedPresets.first
            : reverbPreset;
      }
      reverbPreset = -1;
      setReverbPreset(-1);
      return;
    }
    if (targetId == -2) {
      reverbPreset = -2;
      _lastReverbPreset = -2;
      setReverbPreset(-2);
      // 进入自定义态时把 UI 侧全部自定义参数下发给引擎，保证预设→自定义
      // 切换后两引擎拿到的系数与滑块一致。
      _pushAllReverbCustomParams();
      return;
    }
    reverbPreset = targetId;
    _lastReverbPreset = targetId;
    final (decay, damp, wet, dry, roomSize, width) = _reverbVizFor(targetId);
    fvDecay = decay;
    fvDamp = damp;
    fvWet = wet;
    fvDry = dry;
    fvRoomSize = roomSize;
    fvWidth = width;
    setReverbPreset(targetId);
  }

  void setSpatialReverbEnabled(bool on) {
    if (on) {
      if (reverbPreset != -1) return;
      final target = (_lastReverbPreset <= 0 && _lastReverbPreset != -2)
          ? kReverbCuratedPresets.first
          : _lastReverbPreset;
      selectReverbPreset(target);
    } else {
      selectReverbPreset(-1);
    }
  }

  void setReverbPredelay(double v) {
    reverbPredelay = v.clamp(0.0, 100.0);
    setFloat(ParamId.reverbPredelay, reverbPredelay);
    _notifyUi();
    scheduleAutoSave();
  }

  void setReverbLfe(bool on) {
    reverbLfe = on;
    setInt(ParamId.reverbLfe, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setReverbCustomParam(String param, double value) {
    applyReverbCustomParams(
      decay: param == 'decay' ? value : null,
      damp: param == 'damp' ? value : null,
      wet: param == 'wet' ? value : null,
      dry: param == 'dry' ? value : null,
      roomSize: param == 'roomSize' ? value : null,
      width: param == 'width' ? value : null,
      activate: true,
    );
  }

  /// 批量更新混响自定义参数（预设应用/旧会话迁移用）。
  /// [activate] 为 true 时进入自定义态（-2）；false 只更新字段与引擎参数，
  /// 不改变开关状态（旧预设 preset=-1 仍保持关闭）。
  void applyReverbCustomParams({
    double? decay,
    double? damp,
    double? wet,
    double? dry,
    double? roomSize,
    double? width,
    bool activate = true,
  }) {
    if (decay != null) fvDecay = decay.clamp(0.0, 1.0);
    if (damp != null) fvDamp = damp.clamp(0.0, 1.0);
    if (wet != null) fvWet = wet.clamp(0.0, 1.0);
    if (dry != null) fvDry = dry.clamp(0.0, 1.0);
    // 引擎表 0.5..2.5；旧预设/session 里的越界值必须钳住，否则必被拒收。
    if (roomSize != null) fvRoomSize = roomSize.clamp(0.5, 2.5);
    // 引擎表 0.2..2.0（MC FDN 宽度上限；立体声路径 UI 另行限制到 1.0）。
    if (width != null) fvWidth = width.clamp(0.2, 2.0);
    if (activate) {
      reverbPreset = -2;
      _lastReverbPreset = -2;
      setReverbPreset(-2);
    }
    _pushAllReverbCustomParams();
  }

  void _pushAllReverbCustomParams() {
    setFloat('freeverb.decay', fvDecay);
    setFloat('freeverb.damp', fvDamp);
    setFloat('freeverb.wet', fvWet);
    setFloat('freeverb.dry', fvDry);
    setFloat('freeverb.roomsize', fvRoomSize);
    setFloat('freeverb.width', fvWidth);
  }

  void setCompEnabled(bool on) {
    compOn = on;
    setInt(ParamId.compEnable, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompGranularity(int v) {
    compGranularity = v;
    setInt(ParamId.compGranularity, v);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompTfresolution(int v) {
    compTfresolution = v;
    setInt(ParamId.compTfresolution, v);
    invalidateMeasuredLatency('comp');
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompThreshold(double v, {bool forceFlush = false}) {
    if (v.isNaN) return;
    // forceFlush 仅保留调用兼容；真实参数始终立即下发。
    compThreshold = v.clamp(-48.0, 0.0);
    setFloat(ParamId.compThreshold, compThreshold);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompRatio(double v) {
    if (v.isNaN) return;
    compRatio = v.clamp(1.0, 20.0);
    setFloat(ParamId.compRatio, compRatio);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompKnee(double v) {
    if (v.isNaN) return;
    compKnee = v.clamp(0.0, 18.0);
    setFloat(ParamId.compKnee, compKnee);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompMix(double v) {
    if (v.isNaN) return;
    compMix = v.clamp(0.0, 1.0);
    setFloat(ParamId.compMix, compMix);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompAttack(double v) {
    if (v.isNaN) return;
    compAttack = v.clamp(0.001, 0.5);
    setFloat(ParamId.compAttack, compAttack);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompRelease(double v) {
    if (v.isNaN) return;
    compRelease = v.clamp(0.02, 0.5);
    setFloat(ParamId.compRelease, compRelease);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompScHpf(double v) {
    if (v.isNaN) return;
    compScHpf = v.clamp(0.0, 1000.0);
    setFloat(ParamId.compScHpf, compScHpf);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompMultiband(bool v) {
    compMultiband = v;
    setInt('comp.mb_enable', v ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandThreshold(int i, double v) {
    if (i < 0 || i >= 7 || v.isNaN) return;
    compBandThresholds[i] = v.clamp(-48.0, 0.0);
    setFloat('comp.band${i + 1}.threshold', compBandThresholds[i]);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandRatio(int i, double v) {
    if (i < 0 || i >= 7 || v.isNaN) return;
    compBandRatios[i] = v.clamp(1.0, 20.0);
    setFloat('comp.band${i + 1}.ratio', compBandRatios[i]);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandKnee(int i, double v) {
    if (i < 0 || i >= 7 || v.isNaN) return;
    compBandKnees[i] = v.clamp(0.0, 18.0);
    setFloat('comp.band${i + 1}.knee', compBandKnees[i]);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandAttack(int i, double v) {
    if (i < 0 || i >= 7 || v.isNaN) return;
    compBandAttacks[i] = v.clamp(0.001, 0.5);
    setFloat('comp.band${i + 1}.attack', compBandAttacks[i]);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandRelease(int i, double v) {
    if (i < 0 || i >= 7 || v.isNaN) return;
    compBandReleases[i] = v.clamp(0.02, 0.5);
    setFloat('comp.band${i + 1}.release', compBandReleases[i]);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandEnabled(int i, bool v) {
    if (i < 0 || i >= 7) return;
    compBandEnables[i] = v;
    setInt('comp.band${i + 1}.enable', v ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandSolo(int i, bool v) {
    if (i < 0 || i >= 7) return;
    compBandSolos[i] = v;
    setInt('comp.band${i + 1}.solo', v ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompBandMute(int i, bool v) {
    if (i < 0 || i >= 7) return;
    compBandMutes[i] = v;
    setInt('comp.band${i + 1}.mute', v ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompFreq(int band, double freq) {
    if (band < 0 || band >= 7) return;
    final candidate = List<double>.of(compFreqs)..[band] = freq;
    final normalized = ParamRegistry.normalizeCompFrequencies(candidate);
    for (var i = 0; i < normalized.length; i++) {
      if (normalized[i] != compFreqs[i]) {
        compFreqs[i] = normalized[i];
        setFloat('comp.freq${i + 1}', normalized[i]);
      }
    }
    _notifyUi();
    scheduleAutoSave();
  }

  void resetCompFrequencies() {
    for (var i = 0; i < 7; i++) {
      final spec = ParamRegistry.compFreqs[i];
      final value = spec.defaultValue;
      compFreqs[i] = value;
      _mirror(spec.id, value);
      _markSent(spec.id);
      send({'cmd': 'setParam', 'id': spec.id, 'value': value, 'isFloat': true});
    }
    _notifyUi();
    scheduleAutoSave();
  }

  void setCompGain(int band, double gain) {
    if (band < 0 || band >= 7) return;
    compGains[band] = gain;
    setFloat('comp.gain${band + 1}', gain);
    _notifyUi();
    scheduleAutoSave();
  }

  /* ---- 低音增强重构（Phase 4） ---- */

  void setBassAutoGain(bool v) {
    bassAutoGain = v;
    setInt(ParamId.bassAutoGain, v ? 1 : 0);
    _notifyUi();
  }

  void setBassOutputGain(double v) {
    bassOutputGain = v.clamp(-12.0, 6.0);
    setFloat(ParamId.bassOutGain, bassOutputGain);
    _notifyUi();
  }

  void setEqAutoGain(bool v) {
    eqAutoGain = v;
    setInt(ParamId.eqAutoGain, v ? 1 : 0);
    _notifyUi();
  }

  void setEqOutputGain(double v) {
    eqOutputGain = v.clamp(-12.0, 6.0);
    setFloat(ParamId.eqOutGain, eqOutputGain);
    _notifyUi();
  }

  void setReverbAutoGain(bool v) {
    reverbAutoGain = v;
    setInt(ParamId.reverbAutoGain, v ? 1 : 0);
    _notifyUi();
  }

  void setReverbOutputGain(double v) {
    reverbOutputGain = v.clamp(-12.0, 6.0);
    setFloat(ParamId.reverbOutGain, reverbOutputGain);
    _notifyUi();
  }

  void setTubeAutoGain(bool v) {
    tubeAutoGain = v;
    setInt(ParamId.tubeAutoGain, v ? 1 : 0);
    _notifyUi();
  }

  void setTubeOutputGain(double v) {
    tubeOutputGain = v.clamp(-12.0, 6.0);
    setFloat(ParamId.tubeOutGain, tubeOutputGain);
    _notifyUi();
  }

  void setCompAutoGain(bool v) {
    compAutoGain = v;
    setInt(ParamId.compAutoGain, v ? 1 : 0);
    _notifyUi();
  }

  void setCompOutputGain(double v) {
    compOutputGain = v.clamp(-12.0, 6.0);
    setFloat(ParamId.compOutGain, compOutputGain);
    _notifyUi();
  }

  void setCompMode(int v) {
    compMode = v.clamp(0, 1);
    setInt(ParamId.compMode, compMode);
    _notifyUi();
  }

  /// 噪声门（链头第一道）：阈值/attack/release 全下发；自动增益补偿独立开关。
  void setGateEnabled(bool on) {
    gateOn = on;
    setInt(ParamId.gateEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setGateThreshold(double v) {
    gateThreshold = v.clamp(-60.0, 0.0);
    setFloat(ParamId.gateThreshold, gateThreshold);
    _notifyUi();
  }

  void setGateAttack(double v) {
    gateAttackMs = v.clamp(1.0, 100.0);
    setFloat(ParamId.gateAttack, gateAttackMs);
    _notifyUi();
  }

  void setGateRelease(double v) {
    gateReleaseMs = v.clamp(10.0, 500.0);
    setFloat(ParamId.gateRelease, gateReleaseMs);
    _notifyUi();
  }

  void setGateHysteresis(double v) {
    gateHysteresis = v.clamp(0.0, 12.0);
    setFloat(ParamId.gateHysteresis, gateHysteresis);
    _notifyUi();
  }

  void setGateRange(double v) {
    gateRange = v.clamp(-80.0, 0.0);
    setFloat(ParamId.gateRange, gateRange);
    _notifyUi();
  }

  void setGateHoldMs(double v) {
    gateHoldMs = v.clamp(0.0, 500.0);
    setFloat(ParamId.gateHoldMs, gateHoldMs);
    _notifyUi();
  }

  void setExciterOversample(bool on) {
    exciterOversample = on;
    setInt(ParamId.exciterOversample, on ? 1 : 0);
    _notifyUi();
  }

  void setTubeOversample(bool on) {
    tubeOversample = on;
    setInt(ParamId.tubeOversample, on ? 1 : 0);
    _notifyUi();
  }

  void setLimiterRelease(double v) {
    limiterReleaseMs = v.clamp(10.0, 500.0);
    setFloat(ParamId.limiterRelease, limiterReleaseMs);
    _notifyUi();
  }

  void setLimiterThreshold(double v) {
    limiterThreshold = v.clamp(-24.0, 0.0);
    setFloat(ParamId.limiterThreshold, limiterThreshold);
    _notifyUi();
  }

  void setLimiterLink(bool on) {
    limiterLink = on;
    setInt(ParamId.limiterLink, on ? 1 : 0);
    _notifyUi();
  }

  void setLimiterLookahead(bool on) {
    limiterLookahead = on;
    setInt(ParamId.limiterLookahead, on ? 1 : 0);
    invalidateMeasuredLatency('limiter');
    _notifyUi();
  }

  void setGateAutoGain(bool v) {
    gateAutoGain = v;
    setInt(ParamId.gateAutoGain, v ? 1 : 0);
    _notifyUi();
  }

  /// Deesser（高级区）：开关 + 侧链频率 + 强度。
  void setDeesserEnabled(bool on) {
    deesserOn = on;
    setInt(ParamId.deesserEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setDeesserFreq(double v) {
    deesserFreq = v.clamp(2000.0, 10000.0);
    setFloat(ParamId.deesserFreq, deesserFreq);
    _notifyUi();
  }

  void setDeesserAmount(double v) {
    deesserAmount = v.clamp(0.0, 1.0);
    setFloat(ParamId.deesserAmount, deesserAmount);
    _notifyUi();
  }

  void setDeesserThreshold(double v) {
    if (!v.isFinite) return;
    deesserThreshold = v.clamp(-48.0, -6.0);
    setFloat(ParamId.deesserThreshold, deesserThreshold);
    _notifyUi();
  }

  /// 全参数动态EQ：总开关 + 包络时间 + 3 段 ×（开关/频率/Q/静态增益/动态量/阈值）。
  void setDyneqEnabled(bool on) {
    dyneqOn = on;
    setInt(ParamId.dyneqEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setDyneqAttack(double v) {
    dyneqAttackMs = v.clamp(0.1, 100.0);
    dyneqB1Attack = dyneqAttackMs;
    dyneqB2Attack = dyneqAttackMs;
    dyneqB3Attack = dyneqAttackMs;
    setFloat(ParamId.dyneqAttack, dyneqAttackMs);
    _notifyUi();
  }

  void setDyneqRelease(double v) {
    dyneqReleaseMs = v.clamp(10.0, 1000.0);
    dyneqB1Release = dyneqReleaseMs;
    dyneqB2Release = dyneqReleaseMs;
    dyneqB3Release = dyneqReleaseMs;
    setFloat(ParamId.dyneqRelease, dyneqReleaseMs);
    _notifyUi();
  }

  void setDyneqB1Attack(double v) {
    dyneqB1Attack = v.clamp(0.1, 100.0);
    setFloat(ParamId.dyneqB1Attack, dyneqB1Attack);
    _notifyUi();
  }

  void setDyneqB1Release(double v) {
    dyneqB1Release = v.clamp(10.0, 1000.0);
    setFloat(ParamId.dyneqB1Release, dyneqB1Release);
    _notifyUi();
  }

  void setDyneqB2Attack(double v) {
    dyneqB2Attack = v.clamp(0.1, 100.0);
    setFloat(ParamId.dyneqB2Attack, dyneqB2Attack);
    _notifyUi();
  }

  void setDyneqB2Release(double v) {
    dyneqB2Release = v.clamp(10.0, 1000.0);
    setFloat(ParamId.dyneqB2Release, dyneqB2Release);
    _notifyUi();
  }

  void setDyneqB3Attack(double v) {
    dyneqB3Attack = v.clamp(0.1, 100.0);
    setFloat(ParamId.dyneqB3Attack, dyneqB3Attack);
    _notifyUi();
  }

  void setDyneqB3Release(double v) {
    dyneqB3Release = v.clamp(10.0, 1000.0);
    setFloat(ParamId.dyneqB3Release, dyneqB3Release);
    _notifyUi();
  }

  void setDyneqLowEnabled(bool on) {
    dyneqLowOn = on;
    setInt(ParamId.dyneqLowEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setDyneqLowFreq(double v) {
    dyneqLowFreq = v.clamp(20.0, 500.0);
    setFloat(ParamId.dyneqLowFreq, dyneqLowFreq);
    _notifyUi();
  }

  void setDyneqLowQ(double v) {
    dyneqLowQ = v.clamp(0.5, 2.0);
    setFloat(ParamId.dyneqLowQ, dyneqLowQ);
    _notifyUi();
  }

  void setDyneqLowGain(double v) {
    dyneqLowGain = v.clamp(-12.0, 12.0);
    setFloat(ParamId.dyneqLowGain, dyneqLowGain);
    _notifyUi();
  }

  void setDyneqLowRange(double v) {
    dyneqLowRange = v.clamp(0.0, 24.0);
    setFloat(ParamId.dyneqLowRange, dyneqLowRange);
    _notifyUi();
  }

  void setDyneqLowThreshold(double v) {
    dyneqLowThreshold = v.clamp(-60.0, 0.0);
    setFloat(ParamId.dyneqLowThreshold, dyneqLowThreshold);
    _notifyUi();
  }

  void setDyneqMidEnabled(bool on) {
    dyneqMidOn = on;
    setInt(ParamId.dyneqMidEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setDyneqMidFreq(double v) {
    dyneqMidFreq = v.clamp(200.0, 8000.0);
    setFloat(ParamId.dyneqMidFreq, dyneqMidFreq);
    _notifyUi();
  }

  void setDyneqMidQ(double v) {
    dyneqMidQ = v.clamp(0.3, 10.0);
    setFloat(ParamId.dyneqMidQ, dyneqMidQ);
    _notifyUi();
  }

  void setDyneqMidGain(double v) {
    dyneqMidGain = v.clamp(-12.0, 12.0);
    setFloat(ParamId.dyneqMidGain, dyneqMidGain);
    _notifyUi();
  }

  void setDyneqMidRange(double v) {
    dyneqMidRange = v.clamp(0.0, 24.0);
    setFloat(ParamId.dyneqMidRange, dyneqMidRange);
    _notifyUi();
  }

  void setDyneqMidThreshold(double v) {
    dyneqMidThreshold = v.clamp(-60.0, 0.0);
    setFloat(ParamId.dyneqMidThreshold, dyneqMidThreshold);
    _notifyUi();
  }

  void setDyneqHighEnabled(bool on) {
    dyneqHighOn = on;
    setInt(ParamId.dyneqHighEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setDyneqHighFreq(double v) {
    dyneqHighFreq = v.clamp(2000.0, 20000.0);
    setFloat(ParamId.dyneqHighFreq, dyneqHighFreq);
    _notifyUi();
  }

  void setDyneqHighQ(double v) {
    dyneqHighQ = v.clamp(0.5, 2.0);
    setFloat(ParamId.dyneqHighQ, dyneqHighQ);
    _notifyUi();
  }

  void setDyneqHighGain(double v) {
    dyneqHighGain = v.clamp(-12.0, 12.0);
    setFloat(ParamId.dyneqHighGain, dyneqHighGain);
    _notifyUi();
  }

  void setDyneqHighRange(double v) {
    dyneqHighRange = v.clamp(0.0, 24.0);
    setFloat(ParamId.dyneqHighRange, dyneqHighRange);
    _notifyUi();
  }

  void setDyneqHighThreshold(double v) {
    dyneqHighThreshold = v.clamp(-60.0, 0.0);
    setFloat(ParamId.dyneqHighThreshold, dyneqHighThreshold);
    _notifyUi();
  }

  /// 响度补偿：信号越静，低频 + 高频补得越多（简化等响曲线）。
  void setLoudnessEnabled(bool on) {
    loudnessOn = on;
    setInt(ParamId.loudnessEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setLoudnessAmount(double v) {
    loudnessAmount = v.clamp(0.0, 1.0);
    setFloat(ParamId.loudnessAmount, loudnessAmount);
    _notifyUi();
  }

  /* ---- 任意响应 EQ（ArbMag / AutoEq GraphicEQ） ---- */

  void setArbmagEnabled(bool on) {
    arbmagOn = on;
    _markSent(ParamId.arbmagEnable);
    send({
      'cmd': 'setParam',
      'id': ParamId.arbmagEnable,
      'value': (on && arbmagReady) ? 1 : 0,
      'isFloat': false,
    });
    _notifyUi();
    scheduleAutoSave();
  }

  void setArbmagString(String s) {
    arbmagString = s;
    send({'cmd': 'setParamStr', 'id': ParamId.arbmagString, 'text': s});
    _toIso?.send({'cmd': 'getParams'});
    _notifyUi();
    scheduleAutoSave();
  }

  void clearArbmag() {
    arbmagReady = false;
    arbmagNodeCount = 0;
    arbmagString = '';
    _markSent(ParamId.arbmagEnable);
    send({
      'cmd': 'setParam',
      'id': ParamId.arbmagEnable,
      'value': 0,
      'isFloat': false,
    });
    send({'cmd': 'setParamStr', 'id': ParamId.arbmagString, 'text': ''});
    _notifyUi();
    scheduleAutoSave();
  }

  void setArbmagAutoGain(bool v) {
    arbmagAutoGain = v;
    setInt(ParamId.arbmagAutoGain, v ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setArbmagOutputGain(double v) {
    arbmagOutputGain = v.clamp(-12.0, 6.0);
    setFloat(ParamId.arbmagOutGain, arbmagOutputGain);
    _notifyUi();
    scheduleAutoSave();
  }

  void setBassIntensity(double v) {
    bassIntensity = v.clamp(0.0, 1.0);
    final gain = (bassIntensity * 15.0).clamp(0.0, 15.0);
    bassGain = gain;
    // v3.1 重构：强度只驱动 vendor bass，不再碰 shelf 引擎。
    // shelf 由自己的卡/预设节独立管理（老快照的 shelf 态走 shelf 节恢复）。
    setFloat('bass.gain', gain);
    _notifyUi();
  }

  /// ViPER 三模式 = 谐波配方宏（0=自然低音 / 1=纯净低音 / 2=超重低音）。
  /// 不再碰 shelf 引擎；配方写入谐波三滑块（随后的 slider 恢复会覆盖为快照真值）。
  void setBassMode(int mode) {
    // APP-7（2026-11-30 增量审查）：等值短路，与引擎 hook 的
    // change-only 口径（ENG-4）对齐。手调谐波/blend 滑块时每个
    // tick 都调 setBassMode(3) 标记自定义，此前无短路 → 逐 tick
    // 重发 bass.mode（APO 下多一次参数块写入与优先槽+依赖重放，
    // 纯噪声）。会话/预设回放走 setInt 直发或 mode 后跟显式值，
    // 不依赖同值重发重应用配方。
    if (mode == bassMode) return;
    bassMode = mode;
    // [PATCHED-AuraDSP P-032] 必须把模式本身下发引擎：此前只写本地字段，
    // 引擎侧没有 bass.mode 参数 → 回读 getIntNullable 恒 null → isolate
    // 兜底 0 → params 回读把 UI 无条件覆盖成 0 → 用户选任何模式都被弹回
    // 「自然低音」（滑块会动、模式却跳回，即用户报告的现象）。
    // 引擎侧 bass.mode hook 会按模式应用谐波配方；会话/预设回放先发
    // mode，再发显式 harmonics/harmonicblend，保存的显式值最终获胜。
    setInt('bass.mode', mode);
    if (mode == 1) {
      setBassHarmonics(0.35);
      setBassHarmonicBlend(0.5);
    } else if (mode == 2) {
      setBassHarmonics(0.7);
      setBassHarmonicBlend(0.7);
    } else if (mode == 3) {
      // [用户裁定 2026-11-29] 自定义：harmonics/blend 由用户手调，本地
      // 与引擎 hook（mode 3 空分支）一致——都不得覆写现场值。旧实现
      // 落进 else 分支把 harmonics 清零，用户一拖 blend 注入量就归零。
    } else {
      setBassHarmonics(0.0);
    }
    _notifyUi();
  }

  void setBassCutoff(double f) {
    bassCutoff = f.clamp(30.0, 300.0);
    // F-19：subfreq 必须 < cutoff（引擎在 sub>=fc 时静默取 fc*0.5）；
    // 降 cutoff 时联动把 subFloor 压到 cutoff-1，UI/回读与 DSP 一致。
    if (bassSubFloor >= bassCutoff) {
      bassSubFloor = (bassCutoff - 1.0).clamp(10.0, 40.0);
      setFloat(ParamId.bassSubFreq, bassSubFloor);
    }
    // v3.1：cutoff 改驱心理声学 LP，不再写 shelf.freq。
    setFloat(ParamId.bassCutoffF, bassCutoff);
    _notifyUi();
  }

  void setBassHarmonics(double h) {
    bassHarmonics = h.clamp(0.0, 1.0);
    setFloat(ParamId.bassHarmonics, bassHarmonics);
    _notifyUi();
  }

  void setBassHarmonicBlend(double b) {
    bassHarmonicBlend = b.clamp(0.0, 1.0);
    setFloat(ParamId.bassHarmonicBlend, bassHarmonicBlend);
    _notifyUi();
  }

  void setBassSubFloor(double s) {
    // 引擎表 10..40Hz；旧实现无 clamp，超界值引擎拒收 + 回读回弹。
    // F-19：subfreq 必须 < cutoff（引擎 sub>=fc 时静默取 fc*0.5）。
    final maxSub = (bassCutoff - 1.0).clamp(10.0, 40.0);
    bassSubFloor = s.clamp(10.0, maxSub);
    setFloat(ParamId.bassSubFreq, bassSubFloor);
    _notifyUi();
  }

  /// 独立滤波器（RBJ HP/LP/BP，gate 后 / bassmono 前）。
  void setFilterEnabled(bool on) {
    filterOn = on;
    setInt(ParamId.filterEnable, on ? 1 : 0);
    _notifyUi();
  }

  void setFilterType(int t) {
    filterType = t.clamp(0, 2);
    setInt(ParamId.filterType, filterType);
    _notifyUi();
  }

  void setFilterFreq(double f) {
    filterFreq = f.clamp(20.0, 20000.0);
    setFloat(ParamId.filterFreq, filterFreq);
    _notifyUi();
  }

  void setFilterQ(double q) {
    filterQ = q.clamp(0.3, 10.0);
    setFloat(ParamId.filterQ, filterQ);
    _notifyUi();
  }

  /* ---- 低音塑形（Bass Shaping：合并低频搁架与单声道化） ---- */

  void setBassShapingEnabled(bool on) {
    if (on) {
      if (!_wantedShelf && !_wantedBassmono) {
        _wantedShelf = true;
        _wantedBassmono = true;
      }
      shelfOn = _wantedShelf;
      bassmonoOn = _wantedBassmono;
    } else {
      _wantedShelf = shelfOn;
      _wantedBassmono = bassmonoOn;
      shelfOn = false;
      bassmonoOn = false;
    }
    setInt(ParamId.shelfEnable, shelfOn ? 1 : 0);
    setInt(ParamId.bassmonoEnable, bassmonoOn ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  /* ---- 低频搁架（M5-b，自研 RBJ low-shelf；此前有引擎/回放无 UI） ---- */

  void setShelfEnabled(bool on) {
    shelfOn = on;
    if (on) _wantedShelf = true;
    setInt(ParamId.shelfEnable, on ? 1 : 0);
    _notifyUi();
    scheduleAutoSave();
  }

  void setShelfFreq(double f) {
    shelfFreq = f.clamp(40.0, 400.0);
    setFloat(ParamId.shelfFreq, shelfFreq);
    _notifyUi();
  }

  void setShelfGain(double db) {
    shelfGain = db.clamp(-15.0, 15.0);
    setFloat(ParamId.shelfGain, shelfGain);
    _notifyUi();
  }

  /* ---- 电子管模拟器（Phase 4） ---- */

  void setTubeGain(double db) {
    tubeGain = db.clamp(-3.0, 12.0);
    setFloat('tube.gain', tubeGain);
    _notifyUi();
  }

  void setTubeStyle(int style) {
    // P-011：引擎 tube.style 已接线（vendor character 开关，RT 安全）。
    tubeStyle = style.clamp(0, 2);
    setInt(ParamId.tubeStyle, tubeStyle);
    _notifyUi();
  }

  void setTubeCompensation(double comp) {
    // P-011：引擎 tube.compensation 已接线（vendor 湿信号补偿）。
    tubeCompensation = comp.clamp(-12.0, 12.0);
    setFloat(ParamId.tubeCompensation, tubeCompensation);
    _notifyUi();
  }

  void setTubeMix(double mix) {
    // P-011：引擎 tube.mix 已接线（vendor 干湿混合）。
    tubeMix = mix.clamp(0.0, 1.0);
    setFloat(ParamId.tubeMix, tubeMix);
    _notifyUi();
  }
}
