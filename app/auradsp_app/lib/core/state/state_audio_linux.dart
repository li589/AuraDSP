// part of '../state.dart' —— B2 平台分层：Linux 状态（ALSA 后端/设备/监听）。
//
// 纯搬移，零行为变更：方法体逐字保留自 state_audio_modes.dart 的
// AudioModesState extension（2026-12-03，B2）。
part of '../state.dart';

/// Linux 输出声道能力口径（2026-12-09 7.1 走带实测修订）：只有
/// 用户**显式选定**的实体输出 sink 才提供能力。跟随默认时默认
/// sink 可能就是虚拟 sink 本人（实测该机系统默认 = auradsp_
/// virtual），拿它的宽度当能力等于量自己——与 sink 重建赛跑
/// 读到旧宽后把输出流钳死（实测 user=8 时能力被钳成 6、输出
/// 流只开 6ch、BL/BR 无通道可走）。跟随默认 → 返回 null 不钳：
/// 引擎宽由用户设置决定、输出流随引擎宽开（isolate 侧跟随），
/// 向真实设备的适配由 PA 服务端重混完成。显式选定但探测未知
/// 时同样不钳（无把握不钳）。
int? linuxOutputCapabilityCh({
  required String selectedSink,
  required String virtualSinkName,
  required Map<String, int> sinkChannels,
}) {
  if (selectedSink.isEmpty || selectedSink == virtualSinkName) return null;
  final ch = sinkChannels[selectedSink] ?? 0;
  return ch > 0 ? ch : null;
}

/// Linux 音频后端与设备状态。
extension AudioLinuxState on AppModel {
  /// Linux 设备面板「刷新」：请求 isolate 重新探测 PA 设备并回推
  /// linuxstatus（不改管线，只刷新状态）。
  void refreshLinuxStatus() {
    if (!PlatformProfile.isLinux) return;
    _toIso?.send({'cmd': 'linuxstatus'});
  }

  /// 当前生效的 Linux 输出 sink（LNX-REV-02）：用户选定且仍
  /// 在位 → 选定值；未选/已消失 → 跟随系统默认。与 Windows 的
  /// WASAPI 输出选择器对位：virtual 模式输入写死虚拟 sink 的
  /// monitor，输出经本选择指到实体设备。
  String get linuxEffectiveOutputSink {
    final sel = config.linuxOutputSink;
    if (sel.isNotEmpty && linuxSinks.contains(sel)) return sel;
    return linuxDefaultSink;
  }

  /// 生效输出 sink 的声道宽度（能力计算与声道行的真值）：
  /// 优先探测映射，缺失时默认 sink 回落 linuxDefaultSinkChannels。
  int get linuxEffectiveSinkChannels {
    final eff = linuxEffectiveOutputSink;
    final ch = linuxSinkChannels[eff] ?? 0;
    if (ch > 0) return ch;
    return eff == linuxDefaultSink ? linuxDefaultSinkChannels : 0;
  }

  /// 用户改选 Linux 输出设备（'' = 跟随系统默认）：落盘 + 让
  /// isolate 立即重开输出流到新目标（宽度按目标 sink 实测），
  /// 并重派声道能力。目标为虚拟 sink 本人时拒绝（反馈环）。
  void setLinuxOutputSink(String sink) {
    if (!PlatformProfile.isLinux) return;
    if (sink.isNotEmpty && sink == linuxVirtualSinkName) return;
    if (config.linuxOutputSink == sink) return;
    config.linuxOutputSink = sink;
    persistRoutingChange();
    final ch = sink.isEmpty
        ? linuxDefaultSinkChannels
        : (linuxSinkChannels[sink] ?? 0);
    _toIso?.send({
      'cmd': 'linuxreopen',
      'device': sink,
      if (ch > 0) 'sinkCh': ch,
    });
    _sendChCap();
    _notifyUi();
  }

  /// App 退出时卸载虚拟 sink（LNX-REV-03）：主 isolate 侧同步
  /// 清理（PA 短会话、按名扫残留模块），防 auradsp_virtual 在
  /// App 退出后留驻 PA 成幽灵设备——误路由进去的声音会被
  /// null sink 静默吞掉。isolate 优雅停止时另有 linuxModes
  /// .dispose() 同路清理；两侧重复执行无害（按名收敛）。
  /// 由 AppModel.dispose 调用，仅 Linux 生效。
  void unloadLinuxVirtualSinkOnExit() {
    if (!PlatformProfile.isLinux) return;
    try {
      PulseContextService().unloadVirtualSink();
    } catch (e, st) {
      swallow(e, st);
    }
  }

  /// Linux 音频后端切换（D-6 二期）：'pulse' | 'alsa'。后端在
  /// isolate 生成时由工厂按配置选定，切换须重启 isolate 生效
  /// （与「重试」同路径）；落盘 + 重启 + 通知。
  void setLinuxAudioBackend(String backend) {
    if (!PlatformProfile.isLinux) return;
    final v = backend == 'alsa' ? 'alsa' : 'pulse';
    if (config.linuxAudioBackend == v) return;
    config.linuxAudioBackend = v;
    persistRoutingChange();
    _restartIsolate();
    _notifyUi();
  }

  /// ALSA PCM 设备枚举（设置页设备编辑的下拉数据源）：经端口直查
  /// libasound 的 device_name_hint；无库/失败返回空表（可手填）。
  List<String> listAlsaDevices({bool capture = false}) {
    if (!PlatformProfile.isLinux) return const [];
    return audioDevices.listAlsaPcmNames(capture: capture);
  }

  /// ALSA 输出设备名（专家模式）：落盘 + 重启 isolate 生效。
  void setAlsaOutputDevice(String device) {
    if (!PlatformProfile.isLinux) return;
    final v = device.trim();
    if (config.alsaOutputDevice == v) return;
    config.alsaOutputDevice = v;
    persistRoutingChange();
    if (config.linuxAudioBackend == 'alsa') _restartIsolate();
    _notifyUi();
  }

  /// ALSA 采集设备名（专家模式 driver 路径）：落盘 + 重启
  /// isolate 生效（采集设备在 isolate 构造时定死，同输出侧口径）。
  /// 打磨三期补齐：此前该字段只有配置与 isolate 消费、无设置入口，
  /// 非默认回环卡的用户只能手改配置文件。
  void setAlsaCaptureDevice(String device) {
    if (!PlatformProfile.isLinux) return;
    final v = device.trim();
    if (config.alsaCaptureDevice == v) return;
    config.alsaCaptureDevice = v;
    persistRoutingChange();
    if (config.linuxAudioBackend == 'alsa') _restartIsolate();
    _notifyUi();
  }

  /// Linux 统一系统监听启动（ready 恢复点调用；幂等）。与
  /// Windows 侧同词汇：探针为状态层 Linux 字段快照，节拍回
  /// 调催 isolate 回推 linuxstatus 新真值，事件只做日志与刷
  /// 新催促（字段真值由 linuxstatus 事件回填并同步基线）。
  void startLinuxSystemMonitor() {
    if (_testing || !PlatformProfile.isLinux) return;
    if (_linuxSysMonitor != null) return;
    _linuxSysMonitor = createLinuxSystemMonitor(
      probe: () => LinuxAudioSnapshot(
        defaultSink: linuxDefaultSink,
        captureSource: linuxCaptureSource,
        virtualSinkPresent: linuxVirtualSink,
        captureActive: linuxCaptureActive,
        driverLoaded: linuxDriverLoaded,
      ),
      onEvent: _onLinuxSysMonEvent,
      onTick: () => _toIso?.send({'cmd': 'linuxstatus'}),
    )..start();
    dbgLog('linux sysmon: started');
  }

  void _onLinuxSysMonEvent(SysMonEvent e) {
    dbgLog('linux sysmon: ${e.kind.name} ${e.detail}');
    _toIso?.send({'cmd': 'linuxstatus'});
    _notifyUi();
  }
}
