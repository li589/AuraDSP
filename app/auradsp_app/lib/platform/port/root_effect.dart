/// Root 经典模式的效果 attach 端口（B5c）。
///
/// 语义：App 进程创建 `AudioEffect(type, impl, priority, session)` 句柄，
/// AudioFlinger 把 libauradsp_effect.so 的效果实例挂到目标会话（session 0
/// = 全局后混音）。DSP 在 audioserver/效果 HAL 进程运行；App 进程死亡
/// 即自动释放、恢复原声。桌面没有这条通道，走 [NullRootEffectPort]。
///
/// 错误一律短码（no_module / denied / unsupported / create_failed），
/// 由调用方翻译成用户文案——与 AudioCapturePort 同一约定。
library;

import 'dart:typed_data';

/// attach 结果。[attached] 为 false 时 [error] 是原生短码。
class RootEffectAttachResult {
  final bool attached;
  final String? error;

  const RootEffectAttachResult(this.attached, this.error);

  const RootEffectAttachResult.ok() : this(true, null);
}

/// 当前 attach 态（原生真值的镜像）。
class RootEffectStatus {
  final bool attached;
  final bool enabled;
  final int session;

  /// 已挂载的全部会话（B5d 增强模式可能有多个；经典模式只有一个 0）。
  final List<int> sessions;

  const RootEffectStatus({
    this.attached = false,
    this.enabled = false,
    this.session = -1,
    this.sessions = const <int>[],
  });

  static const idle = RootEffectStatus();
}

/// 会话表一行（增强模式的「当前出声应用」；与 Shizuku 会话同构）。
class RootSessionInfo {
  final int sessionId;
  final int uid;
  final String packageName;
  final String usage;
  final bool captureAllowed;

  const RootSessionInfo({
    required this.sessionId,
    required this.uid,
    required this.packageName,
    required this.usage,
    required this.captureAllowed,
  });
}

/// 增强模式守望状态（Kotlin 会话守望的镜像；UI 只读）。
class RootEnhancedStatus {
  final bool watching;
  final String? error;

  /// 当前已 attach 的会话号。
  final List<int> attached;

  /// 最近一次枚举到的活跃会话（缓存，不含 session 0）。
  final List<RootSessionInfo> sessions;

  const RootEnhancedStatus({
    this.watching = false,
    this.error,
    this.attached = const <int>[],
    this.sessions = const <RootSessionInfo>[],
  });

  static const idle = RootEnhancedStatus();
}

abstract class RootEffectPort {
  /// 该平台是否有此通道（仅 Android 且模块在位）。
  bool get supported;

  /// 挂载并启用。session 0 = 全局（经典模式）；>0 = 单会话（增强模式）。
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0});

  /// 释放指定会话的句柄（增强模式会话结束/移出名单）。
  Future<bool> detachSession(int session);

  /// 增强模式会话守望：在原生 Java 线程里 2s 轮询会话表并逐会话
  /// attach/detach。App 退后台后 Dart VM 会整体停转（真机实证），
  /// 因此对账不能依赖 Dart 定时器。名单为空 = 处理全部应用。
  Future<bool> startWatcher(List<int> uids);

  /// 名单变更（电源开启时即时生效，无需重启守望）。
  Future<void> updateWatcherUids(List<int> uids);

  Future<void> stopWatcher();

  /// 守望状态（UI 刷新用；读原生缓存，不触发 su）。null = 通道故障。
  Future<RootEnhancedStatus?> watcherStatus();

  Future<void> detach();

  Future<bool> setEnabled(bool enabled);

  /// 参数下发（Root 经典参数通道 v1）：[value] 原样转发到效果 HAL 内
  /// 引擎的同名参数。数值参数 4 字节 LE（int/float），字符串为 UTF-8。
  /// 多句柄并存时广播到全部实例（新实例需要全量回放）。
  Future<bool> setParam(String id, List<int> value);

  /// 参数回读（Root 经典参数通道 v1）：最多 [capacity] 字节，失败/无此
  /// 参数返回 null。viz 帧（`viz.frame`）也走这条通道——DSP 在效果 HAL
  /// 进程，App 本地引擎没有音频，电平/频谱只能反向上行（读主句柄）。
  Future<Uint8List?> getParam(String id, int capacity);

  /// 增强模式的会话表（su 身份 dumpsys 解析）。
  /// null = 查询失败（su/dumpsys 无响应，语义未知，调用方必须保持现状）；
  /// 空列表 = 查询成功且当前无活跃会话。
  Future<List<RootSessionInfo>?> sessions();

  /// 拉一次 attach 真值（App 重启后与原生对齐用）。
  Future<RootEffectStatus> status();
}

/// 无该通道平台的空实现。
class NullRootEffectPort implements RootEffectPort {
  const NullRootEffectPort();

  @override
  bool get supported => false;

  @override
  Future<RootEffectAttachResult> attach({int session = 0, int priority = 0}) async =>
      const RootEffectAttachResult(false, 'unsupported');

  @override
  Future<bool> detachSession(int session) async => false;

  @override
  Future<bool> startWatcher(List<int> uids) async => false;

  @override
  Future<void> updateWatcherUids(List<int> uids) async {}

  @override
  Future<void> stopWatcher() async {}

  @override
  Future<RootEnhancedStatus?> watcherStatus() async => null;

  @override
  Future<void> detach() async {}

  @override
  Future<bool> setEnabled(bool enabled) async => false;

  @override
  Future<bool> setParam(String id, List<int> value) async => false;

  @override
  Future<Uint8List?> getParam(String id, int capacity) async => null;

  @override
  Future<List<RootSessionInfo>?> sessions() async => null;

  @override
  Future<RootEffectStatus> status() async => RootEffectStatus.idle;
}
