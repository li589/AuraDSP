// B2b：本地播放时引擎工作声道策略（纯函数，无副作用，便于单测）。
//
// 本地文件源若带 raw 多声道（4/6/8），把真实 Nch 送入引擎多声道路径
// （`channels.count` + `spatial.binaural`/矩阵），替代 Dart 侧预折叠；直通
// （passthrough51，true-bypass 到多声道端点）与旁路（bypass，无 DSP）仍走
// 立体声 fold。引擎 `channels.count` 只接受 2/4/6/8——3/5/7 声道文件回落
// Dart fold（decodeWavFile 已支持 3/>=5 折叠）。
//
// 第三轮 owner 裁定（2026-12-29）：自动档生效宽 = 流宽受设备能力封顶
// （min(rawCh, devCh) 归一到合法集）；矩阵/离散的宽适配统一在泵内由
// auradsp_remap_channels 按 channels.mode 完成——矩阵收窄折叠（chmap_fold）、
// 离散收窄按扬声器位置截断（chmap_gather_discrete，绝不折叠）。binaural
// 需要完整 Nch 输入，仍按 rawCh 送引擎（输出恒立体声）。
//
// 返回引擎应设置的 `channels.count`；2 表示立体声工作宽。
int localEngineChannels({
  required bool hasRaw,
  required int rawCh,
  required bool passthrough51,
  required bool bypass,
  required int devCh,
  required int channelsMode,
  required bool binauralActive,
}) {
  if (bypass || passthrough51 || !hasRaw) return 2;
  if (rawCh != 4 && rawCh != 6 && rawCh != 8) return 2;
  if (binauralActive) return rawCh;
  return clampChannelsToCapability(rawCh, devCh);
}

/// chcap 命令值（APP1-06）：null 表示当前路径不钳制。命令层必须显式
/// 下发上限 8，撤销上一模式可能残留的旧钳制值（isolate 变化才重派，
/// 不发就保持旧值）。
int capabilityCommandChannels(int? cap) => cap ?? 8;

/// 第四十二轮 S1：声道能力自动回退（纯函数）。用户设置的声道数
/// 超过当前输出路径（设备/端点/桥流）的实际声道能力时，自动钳
/// 到能力内最大的合法值 {2,4,6,8}，不需用户手动改设置；能力
/// 恢复后随重派发自动回升。钳制只改生效值，不动用户设置值。
///
/// [want] 非法（非 4/6/8）按 2 处理；[cap] 先归一到合法集内
/// 不大于它的最大值（cap>=8 → 8，6..7 → 6，4..5 → 4，其余 2）。
int clampChannelsToCapability(int want, int cap) {
  final w = (want == 4 || want == 6 || want == 8) ? want : 2;
  final c = cap >= 8 ? 8 : cap >= 6 ? 6 : cap >= 4 ? 4 : 2;
  return w <= c ? w : c;
}

/// 声道数 → 习惯布局名（纯函数，可单测）：2→2.0、4→4.0、6→5.1、8→7.1。
/// 非 {2,4,6,8} 归一到不大于它的合法值再取名，与 [clampChannelsToCapability]
/// 同口径——UI 与引擎不会对同一数字给两种标签。
String fmtChannelLayout(int ch) {
  final c = ch >= 8 ? 8 : (ch >= 6 ? 6 : (ch >= 4 ? 4 : 2));
  switch (c) {
    case 8:
      return '7.1';
    case 6:
      return '5.1';
    case 4:
      return '4.0';
    default:
      return '2.0';
  }
}

/// isolate 侧四路同源重派：本地引擎、APO、虚拟 ASIO 参数块与活动桥。
/// 只传播能力钳制后的生效值；[userChCount] 原值由调用方保留。
void dispatchChannelsToCapability({
  required int userChCount,
  required int capabilityCh,
  required int Function(int channels) applyEngineChannels,
  required void Function(double channels) publishApo,
  required void Function(double channels) publishAsio,
  required void Function(double channels)? publishBridge,
}) {
  final effective = clampChannelsToCapability(userChCount, capabilityCh);
  applyEngineChannels(effective);
  publishApo(effective.toDouble());
  publishAsio(effective.toDouble());
  publishBridge?.call(effective.toDouble());
}
