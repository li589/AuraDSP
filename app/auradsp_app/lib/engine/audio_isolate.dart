/*
 * audio_isolate.dart — 音频引擎 isolate
 *
 * 独占 auradsp_handle 与 WASAPI 输出：源(信号/WAV) → auradsp_process → WASAPI。
 * 主 isolate 仅经消息协议控制（UI 卡顿不影响音频线程——商业形态隔离）。
 *
 * WASAPI：shared 模式轮询推（v1；event-driven 待后续迭代，CPU 开销可忽略）。
 * COM vtable 索引按 x64 ABI 手写（IUnknown 0-2 起）。
 */
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'auradsp_ffi.dart';
import 'audio_out/audio_out.dart';
import 'audio_out/audio_out_factory.dart';
import 'audio_out/audio_out_wasapi.dart' show WasapiOut;
import 'audio_out/audio_out_linux.dart' show PulseAudioOut;
import 'audio_out/audio_in_wasapi.dart';
import 'audio_out/alsa_ffi.dart';
import 'audio_out/audio_in_alsa.dart';
import 'audio_out/audio_in_linux.dart';
import 'audio_out/out_recovery.dart';
import 'audio_out/wasapi_pump_stats.dart';
import 'audio_out/pulse_context.dart';
import 'audio_out/pulse_simple_ffi.dart';
import 'audio_vbridge.dart';
import 'audio_abridge.dart';
import 'audio_vaio_bridge.dart';
import 'backend_switch.dart';

import 'bridge_manager.dart';
import 'bridge_death_gate.dart';
import 'bridge_plugin_ffi.dart';
import 'apo_param_index.dart';
import 'apo_plugin_block.dart';
import 'apo_transit.dart';
import 'debug_log.dart';
import 'isolate/capture_viz_freshness.dart';
import 'isolate/idle_viz_gate.dart';
import 'isolate/capture_resample.dart';
import 'isolate/handle_lifetime.dart';
import 'isolate/liveprog_compile_queue.dart';
import 'isolate/liveprog_compile_worker.dart';
import 'isolate/audio_control_ops.dart';
import 'isolate/audio_control_worker.dart';
import 'isolate/bridge_file_transport.dart';
import 'isolate/bridge_seek.dart';
import 'isolate/hrtf_payload.dart';
import 'isolate/vaio_format_sync.dart';
import 'local_channel_policy.dart';
import 'seqlock_seq.dart';

import '../core/error_sink.dart';
import '../platform/platform_profile.dart';
part 'audio_wav.dart';
part 'audio_sources.dart';
part 'audio_slots.dart';
part 'audio_isolate_linux.dart';
part 'audio_isolate_windows.dart';
part 'audio_isolate_apo.dart';
part 'audio_isolate_asio.dart';

/* ---------------- 消息协议 ---------------- */

/// 引擎配置的兜底值。AppModel 在 Isolate.spawn 时下发真实值（见 state.dart _spawn）；
/// 缺字段时用这些，保证单独启动 isolate（如测试）也能跑。
const int kFallbackMaxBlockFrames = 2048;
const int kFallbackVizFps = 30;
const int kFallbackSampleRate = 0; // 0 = 跟随设备 mix format
const int kFallbackVizFftSize = 4096;
const double kFallbackMaxIrSeconds = 30.0;
const double kFallbackMaxFileMb = 64.0;

int _cfgInt(Map<String, dynamic> cfg, String key, int fallback) {
  final v = cfg[key];
  return v is num ? v.toInt() : fallback;
}

/// RV22-APP-11：播放源体积上限（字节），与引擎 gate.maxFileMb
/// 同源钳制——引擎 setter 把 MiB 夹到 [1, 4096]，Dart 侧此前把
/// 字节夹到 [1, 4096MiB]，maxFileMb<1 时上限缩到字节级与引擎
/// 分叉。非法/非正回退 64MiB（引擎兜底同口径）。WAV 与 MP3 共用。
int playbackSourceMaxBytes(double maxFileMb) {
  if (!maxFileMb.isFinite || maxFileMb <= 0) return 64 * 1024 * 1024;
  return (maxFileMb.clamp(1.0, 4096.0) * 1024 * 1024).round();
}

double _cfgDouble(Map<String, dynamic> cfg, String key, double fallback) {
  final v = cfg[key];
  return v is num ? v.toDouble() : fallback;
}

String _cfgStr(Map<String, dynamic> cfg, String key, String fallback) {
  final v = cfg[key];
  return v is String ? v : fallback;
}

/// 桥模式下插件配置的会话镜像（path/id/bypass/stage）。
///
/// 桥各自持有独立引擎；Dart 必须在命令到达时同步记下，桥 start 成功后
/// 回放，桥 stop 后同步回本地引擎。插件内部状态（旋钮值）不在镜像内，
/// 属已知 MVP 限制。类定义在 bridge_manager.dart（P1 收敛）。
const int _kPluginSlots = 4;

/// `auradsp_plugin_probe` 的 Dart 可调用形态（即 [AuraDspLib.pluginProbe]）。
typedef PluginProbeFn = int Function(
    Pointer<Void> h,
    Pointer<Utf8> path,
    Pointer<Uint8> out,
    int outCap,
    Pointer<Uint8> err,
  int errCap,
);

/// [probePluginPath] 的扩容阶梯本体：探针函数作参，生产传引擎导出、
/// 测试传假引擎（TST2-21——阶梯此前只有函数体字样守卫，因为
/// `AuraDspLib` 是 final class、构造器私有、`pluginProbe` 为 late FFI
/// 字段，注入不了「容量不足」的假引擎）。
({bool ok, List<dynamic> plugins, String err}) probePluginWith(
  PluginProbeFn probe,
  Pointer<Void> h,
  String path,
) {
  /* 缓冲按需扩容（2026-12-07 业主实测）：一包多插件可能上百条——
   * LSP 的 lsp-plugins-clap-win.clap 有 198 个插件，JSON 约 122 KiB，
   * 固定 64 KiB 会返回 buffer-too-small，调用方据此「继续原加载」，
   * 于是列表既不展开、也看不出包里有别人（表现就是"当成仅此一个插件"）。
   *
   * 引擎在容量不足时明确回 buffer-too-small（见 auradsp_engine.h），
   * 这里按 4 倍阶梯扩容重试；4 MiB 足够容纳数千条，超过即如实放弃。 */
  const errCap = 256;
  const maxCap = 4 * 1024 * 1024;
  var outCap = 64 * 1024;
  final pPath = path.toNativeUtf8();
  try {
    while (true) {
      final pOut = malloc<Uint8>(outCap);
      final pErr = malloc<Uint8>(errCap);
      try {
        final rc = probe(h, pPath, pOut, outCap, pErr, errCap);
        final err = pErr.cast<Utf8>().toDartString();
        if (rc == 1) {
          final decoded = jsonDecode(pOut.cast<Utf8>().toDartString());
          return (
            ok: true,
            plugins: decoded is List ? decoded : const <dynamic>[],
            err: '',
          );
        }
        if (err == 'buffer-too-small' && outCap < maxCap) {
          outCap *= 4;
          dbgLog('probe: buffer-too-small, retry with $outCap bytes');
          continue;
        }
        return (ok: false, plugins: const <dynamic>[], err: err);
      } finally {
        malloc.free(pOut);
        malloc.free(pErr);
      }
    }
  } catch (e) {
    return (ok: false, plugins: const <dynamic>[], err: 'probe-exception: $e');
  } finally {
    malloc.free(pPath);
  }
}

/// 挂载前预检的 Dart 侧封装（P1，2026-12-07）。
///
/// 走引擎的 `auradsp_plugin_probe`——它**强制经外部宿主**解析目标元数据，
/// 不建实例、不占槽、不在本进程加载。因此插件崩在模块初始化里时，本进程
/// 仍然活着，能把 `host-crashed` 报回 UI 并登记隔离名单；进程内探测做不到
/// 这一点（一崩全崩，什么信息都留不下）。
///
/// 返回 `ok=false` 且 `err=host-unavailable` 表示宿主不在位（裁剪构建），
/// 调用方应降级为「不预检、直接加载」。扩容阶梯见 [probePluginWith]。
({bool ok, List<dynamic> plugins, String err}) probePluginPath(
  AuraDspLib l,
  Pointer<Void> h,
  String path,
) => probePluginWith(l.pluginProbe, h, path);

/// 慢插件 FFI 的离线程执行体（2026-12-09 ③）：probe 宿主往返、编辑器
/// 开关、预设存取都是同步阻塞调用（实测 showEditor 约 238ms、probe 慢
/// 时可达秒级），直接在音频 isolate 的事件循环上执行会冻住音频泵 →
/// 设备欠载 → 用户听到的「加载/开 UI 时卡顿」。本函数在一次性 worker
/// isolate 里执行同一批 FFI：引擎句柄按地址传入（原生侧调用自带同步，
/// 多线程进入安全；重活本就落在引擎控制/泵线程），结果以可发送的
/// Map 回传。音频 isolate 只 await 结果，事件循环全程让给泵。
Map<String, Object?> _pluginFfiWorker(Map<String, Object?> args) {
  try {
    final l = AuraDspLib.load();
    final h = Pointer<Void>.fromAddress(args['handle'] as int);
    final slot = (args['slot'] as int?) ?? 0;
    switch (args['op'] as String) {
      case 'probe':
        final r = probePluginPath(l, h, args['path'] as String);
        return {'ok': r.ok, 'plugins': r.plugins, 'err': r.err};
      case 'showEditor':
        return {
          'rc': AuraDspLib.pluginSlotShowEditorWrap(
            l,
            h,
            slot,
            title: (args['title'] as String?) ?? '',
          ),
        };
      case 'closeEditor':
        return {'rc': AuraDspLib.pluginSlotCloseEditorWrap(l, h, slot)};
      case 'savePreset':
        return {
          'rc': AuraDspLib.pluginSlotSavePresetWrap(
            l,
            h,
            slot,
            args['path'] as String,
          ),
        };
      case 'loadPreset':
        final rc = AuraDspLib.pluginSlotLoadPresetWrap(
          l,
          h,
          slot,
          args['path'] as String,
        );
        return {
          'rc': rc,
          'status': AuraDspLib.pluginSlotGetStatusJson(l, h, slot),
        };
    }
    return {'err': 'unknown-op'};
  } catch (e) {
    return {'err': 'worker-exception: $e'};
  }
}

Future<Map<String, Object?>> _pluginFfiOffThread(Map<String, Object?> args) =>
    Isolate.run(() => _pluginFfiWorker(args));

void audioIsolateMain(Map<String, dynamic> cfg) {
  // 日志按 isolate 分文件（debug_log.dart 文件头 2026-11-10 更正）：
  // 本 isolate 的 dbgLog 写 auradsp_debug_iso.log，与 UI isolate
  // 的 auradsp_debug.log 互不覆写。必须先于一切 dbgLog 调用。
  debugLogUseRole('iso');
  final toMain = cfg['toMain'] as SendPort;
  final fromMain = ReceivePort();

  // 真正生效的引擎配置（不再是写死在代码里的常量）
  final maxBlockFrames = _cfgInt(
    cfg,
    'maxBlockFrames',
    kFallbackMaxBlockFrames,
  ).clamp(256, 8192);
  final vizFps = _cfgInt(cfg, 'vizFps', kFallbackVizFps).clamp(5, 120);
  final requestedRate = _cfgInt(cfg, 'sampleRate', kFallbackSampleRate);
  final vizFftSize = _cfgInt(
    cfg,
    'vizFftSize',
    kFallbackVizFftSize,
  ).clamp(1024, 8192);
  final maxIrSeconds = _cfgDouble(
    cfg,
    'maxIrDurationSeconds',
    kFallbackMaxIrSeconds,
  );
  final maxFileMb = _cfgDouble(cfg, 'maxFileSizeMb', kFallbackMaxFileMb);
  // RV22-APP-11：WAV/MP3 共用同一上限（与引擎 gate 同源钳制）。
  final maxWavBytes = playbackSourceMaxBytes(maxFileMb);
  // UI 拉取节流：与 config.vizFps 同源，不再是写死的 33ms
  final vizIntervalMs = (1000.0 / vizFps).round();

  // 所有 viz 生产者共用一个出口：本地/WASAPI、三桥以及 APO/ASIO
  // telemetry 都沿用 evt=viz，仅在此补当前 active pipeline 代际。
  var vizGeneration = 0;
  void send(Map<String, dynamic> m) {
    if (m['evt'] == 'viz') m['generation'] = vizGeneration;
    toMain.send(m);
  }

  AuraDspLib? lib;
  Pointer<Void>? handle;
  AudioOut? audioOut;

  /// 引擎建链采样率（init 时由 audioOut 协商值定格）：捕获链
  /// 重建输出/捕获设备时以它为请求率，防设备协商漂移导致
  /// 引擎变速变调（WindowsCaptureController 消费）。
  double engineRateHz = 0;
  Source? source;
  // 第四十四轮 S4：测试源传输状态。filePaused 本地文件暂停
  // （泵填静音、游标冻结）；bridgeWave 桥波形参数（桥无可变
  // 频生成器，波形经渲染注入）；bridgeFile* 桥文件缓存与播
  // 放时钟（暂停/定位以偏移重注入实现，位置为墙钟估算）。
  bool filePaused = false;
  int lastSourcePosSentAt = 0;
  Map<String, dynamic>? bridgeWave;
  Timer? bridgeWaveDebounce;
  Float32List? bridgeFileData;
  int bridgeFileCh = 2;
  int bridgeFileRate = 0;
  int bridgeFileFrames = 0;
  final bridgeTransport = BridgeFileTransportState();
  // RV22-APP-03：解码期 pause/seek 意图（命令全序被 await 打破的补偿）。
  final pendingTransport = PendingSourceTransport();
  // 每次 source 命令独立递增；playing/sourcepos/error 原样带回主 isolate，
  // 使旧源的同步失败/迟到回执不能回滚并发的新源。
  int sourceRequestId = 0;
  bool bypass = false;
  // 5.1 直通（Phase 2）：file 源 raw 多声道绕开引擎直出（输出 untouched；
  // 引擎仍照常跑 fold 版供 viz/电平表，零额外开销）。设备声道不足时自动回落 fold。
  bool passthrough51 = false;
  bool running = true;
  bool vizSuspended = false;
  int? lastViz;
  var vizCount = 0;
  // B2b：本地 handle 当前 channels.count 的影子（引擎默认 2；重建后归 2）。
  int engineChCount = 2;
  // 第四十二轮 S1 声道自动回退：userChCount = 用户设置值（参数
  // 原值，不被钳制改写）；capabilityCh = 当前输出路径的实际声
  // 道能力（8 = 未知/不钳）。三路派发（本地 handle / APO 发布 /
  // 桥）的 channels.count 一律走 clampChannelsToCapability 的
  // 生效值；能力变化时经 redispatchChannels 重派。
  int userChCount = 2;
  int capabilityCh = 8;

  // VB-Callback 模式面（05 桥）：与 WASAPI 路径互斥，一次只跑一边。
  // 当前后端唯一真相源是 BridgeManager.activeId（不再维护 vbActive 等副本）。
  AuraVmBridge? vb;
  // ASIO 模式面（04 桥）：与 VB/WASAPI 同互斥（一次只跑一个后端）。
  AuraAsioBridge? ab;
  String asioDriverInUse = ''; // 当前桥会话用的驱动名（诊断对账用）
  int asioBufSize = 0; // 当前桥会话缓冲档（B2c：文件声道变化时热切复用）
  int asioOutPair = 0; // 当前桥会话输出块起始声道（同上）
  int asioCh = 2; // 当前桥会话 io 声道数（B2c：2/4/6/8）
  // AuraVAIO 虚拟声卡模式面（Mode 1 桥）：与 VB/ASIO/WASAPI 互斥。
  AuraVaioBridge? vaio;
  String vaioOutputEndpointInUse = '';
  bool vaioMirrorInUse = false;
  bool vaioOutputVaioInUse = false; // 2×2 输出轴在用值（r65 S2）
  // VAIO 启动失败自愈（第四十七轮 S4）：start rc!=0（如输出
  // 端点被其它程序占用 0x8889000A）此前是终局——桥从未进入
  // active 记账，状态轮询与死亡回收网都够不着。失败即登记
  // 重试（保存本次启动参数），泵循环 5s 后尝试一次。若 WASAPI 已成功
  // 回退，则不再周期性停旧重试（会每 5s 断音）；用户显式重选 VAIO 时
  // 仍会正常走完整切换。WASAPI 也没恢复时才继续自动重试。
  bool vaioRetryPending = false;
  int vaioRetryAt = 0;
  String vaioRetryEndpoint = '';
  bool vaioRetryMirror = true; // 本地监听门默认开（2026-11-23 B 案）
  bool vaioRetryOutputVaio = false; // 2×2 输出轴重试快照（r65 S2）
  // 最近一次 VAIO 心跳的真实环/输出率与引擎声道。status 约 1s 刷新；
  // 超过 5s 未更新即视为未知，不把旧率套到重启后的桥/环上。
  // 这些字段由启动/停止/状态轮询和泵同步共用，必须位于 isolate 作用域。
  var vaioBridgeRingRate = 0;
  var vaioBridgeOutputRate = 0;
  var vaioBridgeEngineCh = 0;
  var vaioBridgeRateAtMs = 0;
  // 捕获端点同步的成功快照/失败退避；桥 start/stop 时 reset。
  final vaioSync = VaioFormatSyncState();
  var lastVaioSyncCheckMs = 0;
  // 桥模式共用诊断/节流状态（P1：同一时刻只有一个后端出声，不再按后端各一份）。
  bool bridgeVizNullLogged = false;
  bool bridgeNoCbLogged = false;
  bool bridgeVizOkLogged = false;
  int bridgeStatusAt = 0; // 桥 start 时刻（t+5s 无回调诊断）
  int bridgeStatusPollAt = 0; // 上次 status 轮询（1s 节流）
  int compDbgAt = 0; // 桥内压限器状态回读（5s 节流，诊断）
  // P4 静音门控：桥上报 gated=1 时泵降到 50ms；gated=0 下一轮即回落 10ms。
  bool bridgeGated = false;
  // 桥非计划死亡自动重启闸门（2026-11-15 无声事件）：轮询发现桥
  // 自报已停而管理器仍记账在跑时走 stop→start 回收，本闸门限速。
  final bridgeDeathGate = BridgeDeathGate();
  String lastVaioGeo = '';
  String lastVaioFx = ''; // S4 取证对象的上次落盘内容（每 start 一次）
  // 参数镜像：每次 setParam 记录，vb_start 后全量回放，保证两边一致。
  final Map<String, ({bool isFloat, double value})> paramMirror = {};
  // 字符串参数镜像（liveprog.code / arbmag.string）：成功才记；进 VB 时全量
  // 回放，桥内另有镜像应对 CHANGE 重建（与 paramMirror 同口径）。
  final Map<String, String> paramStrMirror = {};

  // APO 真处理通道（P1）：参数块发布者 + telemetry 读者。两平台
  // 无条件构造、惰性激活（非 Windows 首次激活失败即永久静默）。
  // 参数块 v3 尾段覆写表自第四十二轮 S2 起恒写空表（分端点声
  // 道覆写已废除，worker 侧能力休眠）。
  final apoPublisher = ApoParamPublisher()
    ..bind(
      mirror: paramMirror,
      strMirror: paramStrMirror,
      bypassOf: () => bypass,
      send: send,
    );
  // Part I Q2：插件块发布者（sysapo 激活时把 pluginMirror 同步进
  // AuraDSP_ApoPlugins；未激活时全部方法为空操作）。中转落定
  // 回调在 syncApoPlugins 声明后以语句接上（2026-11-23 异步
  // 中转）——不能写进本初始化式：syncApoPlugins 是本作用域的
  // 局部函数，初始化式在声明点之前引用它会让整个声明失效
  // （gate_final 实测：全部调用点 Method not found）。
  final apoPluginPublisher = ApoPluginPublisher();
  final apoTelemetry = ApoTelemetryReader();
  // ASIO S4 通道：参数块发布者 + 遥测读者（虚拟形态控制模式下
  // 激活；Client 形态走桥会话、两者恒空操作）。与 APO 发布者共
  // 用同一份参数镜像。
  // 链路总闸静音（主状态 asiomode 的 muted 键维护）：发布者经
  // 参数块 mute 字段下发驱动（r61 验收修复）。
  bool asioMuted = false;
  final asioPublisher = AsioParamPublisher()
    ..bind(
      mirror: paramMirror,
      strMirror: paramStrMirror,
      bypassOf: () => bypass,
      muteOf: () => asioMuted,
      // APP1-64：每段超限报一次，状态层弹提示（被丢的参数名只进日志）。
      truncatedOf: (count) =>
          send({'evt': 'asioPayloadTruncated', 'count': count}),
    );
  final asioTelemetry = AsioTelemetryReader();
  // 虚拟形态控制模式在场标志（asiomode 分支维护）：为真时不存
  // 在桥会话，asiorestart 只重发参数块。
  bool asioControlMode = false;
  // VB 总线掩码（session 级；进桥/重建后下发，CHANGE 重建不丢——掩码活在 ctx）。
  // 出厂只开 A1/A2：其余路按需开路再建句柄。
  int vbBusMask = 0x03;
  // 按路插件处理掩码（bit g = 组 g 总线吃插件链；进桥后与 busMask 同步下发）。
  int vbPluginGroupMask = 0x03;
  // Z12 超预算自动保护（进桥后与 pluginGroupMask 同步下发；桥默认开）。
  bool vbAutoProtect = true;

  // 插件槽会话镜像：无论当前走本地还是桥，插件命令都先落到这里。
  final List<PluginSlotCfg> pluginMirror = List<PluginSlotCfg>.generate(
    _kPluginSlots,
    (_) => PluginSlotCfg(),
  );

  // Part I Q2：把插件镜像同步进 APO 插件块（发布者内部 diff，
  // 未激活/块不存在时静默）。链开关与 PDC 读本地引擎真值。
  void syncApoPlugins() {
    if (!apoPluginPublisher.active) return;
    final l = lib;
    final h = handle;
    apoPluginPublisher.syncFromMirror(
      pluginMirror,
      chainEnabled: (l != null && h != null)
          ? AuraDspLib.pluginChainGetEnabledWrap(l, h)
          : true,
      pdcEnabled: (l != null && h != null)
          ? AuraDspLib.pluginGetPdcWrap(l, h)
          : false,
    );
  }

  // 中转落定 → 补同步（声明点之后赋值，初始化期执行、消息
  // 循环开始前已接好）。
  apoPluginPublisher.onTransitSettled = () => syncApoPlugins();

  // 中转孤儿回收（2026-11-23）：'apopublish' 全量发布后，两
  // 个发布者的当前引用集即中转根的 keep 集；30 分钟节流，
  // 回收「无引用且 mtime 老于 7 天」的滞留副本（文件效果与
  // 插件共用同一中转根）。声明点在此处、调用点在消息处理器
  // 内（运行时），与 syncApoPlugins 同一接线纪律。
  var lastOrphanCollectAt = DateTime.fromMillisecondsSinceEpoch(0);
  void maybeCollectApoOrphans() {
    final now = DateTime.now();
    if (now.difference(lastOrphanCollectAt) < const Duration(minutes: 30)) {
      return;
    }
    // Keep-set guard: if no full snapshot ever completed (e.g. the
    // params block could not be created), the param publisher's
    // referenced set is empty and collecting could delete copies
    // the config still points at. Skip; the next cycle retries.
    if (!apoPublisher.hasFlushed) return;
    lastOrphanCollectAt = now;
    final referenced = <String>{
      ...apoPublisher.referencedTransitPaths,
      ...apoPluginPublisher.currentTransitPaths,
    };
    unawaited(
      ApoTransit.collectOrphansOffThread(referenced).then((removed) {
        if (removed > 0) {
          dbgLog('apo transit GC: removed $removed entries');
        }
      }).catchError((Object e) {
        dbgLog('apo transit GC: worker failed: $e');
      }),
    );
  }

  // P1 桥治理：注册表 + 惰性加载 + 当前后端（vm/asio/vaio）。
  // 未选中的桥全程不 load；同一时刻只有一个后端出声（互斥见 stopOtherBridges）。
  final BridgeManager bridgeManager = BridgeManager();

  // S5a（ADR-012 D-5）：Linux 两模式管线（virtual/driver 的采集侧组建）。
  // 非 Linux 平台永不被命令触达，构造零副作用。
  final linuxModes = LinuxModeController(
    getSource: () => source,
    setSource: (s) => source = s,
    send: send,
    deviceRate: () => audioOut?.sampleRate ?? 48000,
    engineChannels: () => engineChCount,
    alsaExpert: _cfgStr(cfg, 'linuxAudioBackend', 'pulse') == 'alsa',
    alsaCaptureDevice: _cfgStr(cfg, 'alsaCaptureDevice', ''),
  );

  // 全接线 W2（2026-11-10）：Windows 管线本地捕获链控制器
  // （与 linuxModes 同构）。非 Windows 平台永不被命令触达，
  // 构造零副作用。
  final windowsCapture = WindowsCaptureController(
    getSource: () => source,
    setSource: (s) => source = s,
    getAudioOut: () => audioOut,
    setAudioOut: (o) => audioOut = o,
    send: send,
    engineRate: () => engineRateHz,
  );

  // P-041（2026-10-28）：本地引擎 load 走 _slotLoadAsync 异步任务，期间
  // 引擎 commit 会把槽置为挂载旁路（engine mount-bypass）。若 bypass 命令
  // 恰好落在 load 在途窗口（会话回放紧随 load 下发 bypass），直接透传会被
  // commit 覆盖——暂存到此处，load 完成后补发。桥路径 load 是同步的，
  // 天然无此竞态，不走暂存。
  final Set<int> slotLoadInFlight = <int>{};

  /// 句柄生命周期门（APP1-01/02）：扫描单飞、槽代际、在途登记。
  final handleLifetime = HandleLifetime();

  /// APP1-20 修法二：EEL 编译 worker 与每 id 的 1A 队列（首次编译懒启动）。
  LiveprogCompileWorker? liveprogWorker;
  LiveprogCompileQueue? liveprogQueue;

  /// S3-A1：控制面 worker（引擎控制 FFI + 桥 setParam/setParamStr，懒启动）。
  AudioControlWorker? controlWorker;

  /// 镜像同步代际（APP1-54）：桥停同步进行中再进桥/新一轮
  /// 同步都会推进代际，旧同步在每槽前复验并放弃。
  int mirrorSyncGen = 0;
  final Map<int, bool> slotPendingBypass = <int, bool>{};

  /// 当前真正处理音频的后端插件入口；未进桥返回 null（走本地引擎）。
  BridgePluginFfi? activePluginBridge() {
    try {
      return bridgeManager.active?.plugin;
    } catch (e) {
      dbgLog('plugin: bridge ABI missing: $e');
    }
    return null;
  }

  /// 桥接管音频后，本地句柄不再处理音频：它上面残留的插件实例（从非桥
  /// 模式切过来时加载的）是纯重复内存——VB 8 路时是第 9 份，重插件下可
  /// 达上百 MB。这里静默卸载本地各槽，pluginMirror 保留，桥停时由
  /// [syncPluginMirrorToLocal] 按镜像重建。**不发 pluginSlotUnloaded 事件**，
  /// 否则 UI 会在桥上还挂着的插件突然显示为已卸载。
  void unloadLocalSlotsWhileBridged() {
    mirrorSyncGen++; // APP1-54 进桥作废在途镜像同步
    final l = lib;
    final h = handle;
    if (l == null || h == null) return;
    for (var i = 0; i < _kPluginSlots; ++i) {
      AuraDspLib.pluginSlotUnloadWrap(l, h, i);
    }
  }

  /// 桥 stop 后把镜像同步回本地引擎（否则本地 handle 还挂着旧插件，
  /// 用户切回 WASAPI 时看到的与刚才在桥里编辑的不是同一套）。
  Future<void> syncPluginMirrorToLocal(AuraDspLib? l, Pointer<Void>? h) async {
    if (l == null || h == null) return;
    final gen = ++mirrorSyncGen;
    for (var i = 0; i < _kPluginSlots; ++i) {
      // APP1-54：代际被推进（新同步）或已再进桥（本地槽将被
      // 桥接管卸载）时放弃剩余槽位，不与新状态互相踩踏。
      if (gen != mirrorSyncGen || bridgeManager.active != null) {
        dbgLog('plugin: mirror sync aborted (gen $gen)');
        return;
      }
      final c = pluginMirror[i];
      final st = AuraDspLib.pluginSlotGetStatusJson(l, h, i);
      final active = st.contains('"hasActive":true');
      if (c.loaded) {
        final rc = await _slotLoadAsync(l, h, i, c.path, c.id, send);
        if (rc == 1) {
          AuraDspLib.pluginSlotSetChannelsWrap(l, h, i, c.channels);
          AuraDspLib.pluginSlotSetInsertStageWrap(l, h, i, c.stage);
          AuraDspLib.pluginSlotSetBypassWrap(l, h, i, c.bypass);
          c.stage = AuraDspLib.pluginSlotGetInsertStageWrap(l, h, i);
          c.bypass = AuraDspLib.pluginSlotGetBypassWrap(l, h, i);
          c.channels = AuraDspLib.pluginSlotGetChannelsWrap(l, h, i);
        } else if (rc == -1) {
          // APP1-54：被拒（该槽已有任务在跑）不清镜像——在跑
          // 任务自己会落终态，配置不因竞态丢失。
          dbgLog('plugin: mirror sync slot $i load rejected, keep mirror');
        } else {
          c.loaded = false;
        }
      } else if (active) {
        await _slotUnloadAsync(l, h, i, send);
      }
    }
    dbgLog('plugin: synced mirror back to local');
  }

  // 欠载（avail<=0）或无音源时引擎不再产出 viz 帧，UI 会把最后一帧电平永久冻住。
  // 持续空闲后补发一帧全零，使电平与频谱回落到 0。
  // 时间口径与「一次空闲只补一帧」的语义见 IdleVizGate（B1 抽取，含契约测试
  // test/isolate_viz_state_test.dart）。
  final idleGate = IdleVizGate();
  var lastSpectrumLen = 32;
  var lastStageLen = 32; // 与 kEngineStageCount 对齐

  void sendIdleViz() {
    if (vizSuspended) return;
    idleGate.markSent();
    send({
      'evt': 'viz',
      'backend': 'local',
      'spectrum': List<double>.filled(lastSpectrumLen, 0.0),
      'eqIn': List<double>.filled(lastSpectrumLen, 0.0),
      'l': -90.0,
      'r': -90.0,
      'stageL': List<double>.filled(lastStageLen, -90.0),
      'stageR': List<double>.filled(lastStageLen, -90.0),
      // [Phase B] 空闲补帧：per-channel 一并回落（旧实现缺这三键，
      // UI 的多声道电平会永久冻结在最后一帧）。
      'chCount': 2,
      'chLevels': List<double>.filled(2, -90.0),
      'stageCh': List<double>.filled(kVizStageTelemetry * 2, -90.0),
      'ts': DateTime.now().millisecondsSinceEpoch,
      'seq': -1,
    });
  }

  /// 记录一次「本轮回无音频可喂」；持续空闲满窗口补一帧全零。
  void noteIdle(int now) {
    if (idleGate.shouldSend(now)) sendIdleViz();
  }

  // APP1-56：宽度跟随声明须在 applyEngineChannels 之前（Dart 局部函数不提升）。
  /// Linux 输出流宽跟随（2026-12-09 7.1 走带实测）：Pulse 输出
  /// 流在打开时静态绑定宽度，引擎工作宽变化后只重派参数改不了
  /// 流宽——实测引擎已按 8 声道处理、输出流却停在 6 声道，
  /// BL/BR 在出口被截断。命令路径（setParam channels.count /
  /// chcap）在工作宽落定后调用本方法：流宽不符即按工作宽重开。
  /// Pulse 流宽是自选值而非设备事实，向真实设备的适配由 PA
  /// 服务端重混完成；ALSA 专家路径与 Windows 不触达。
  bool widthFollowScheduled = false;

  void followPulseOutputWidth() {
    final out = audioOut;
    if (out is! PulseAudioOut) return;
    if (out.channels == engineChCount) return;
    try {
      out.reopen(channels: engineChCount);
    } catch (e, st) {
      swallow(e, st);
      dbgLog('PULSE output width follow failed: $e');
    }
  }

  /// APP1-56：引擎工作宽变化统一收口——applyEngineChannels
  /// 成功（含自动档泵内改宽）即调度跟随，微任务在泵轮间执行，
  /// 不在 fill/泵内重建管线（Linux sink 重建同理）。
  void scheduleWidthFollow() {
    if (widthFollowScheduled) return;
    widthFollowScheduled = true;
    scheduleMicrotask(() {
      widthFollowScheduled = false;
      linuxModes.onEngineChannelsChanged();
      followPulseOutputWidth();
    });
  }

  /// B2b：把本地 handle 的 `channels.count` 对齐到引擎应处理的工作声道数。
  /// 值未变时零开销；失败保持原值并返回实际生效值（调用方据此决定是否走
  /// 多声道路径，避免输入声道数与引擎解释不一致）。
  int applyEngineChannels(int want) {
    if (lib == null || handle == null || want == engineChCount) {
      return engineChCount;
    }
    final rc = AuraDspLib.setValue(
      lib,
      handle,
      'channels.count',
      isFloat: false,
      value: want.toDouble(),
    );
    if (rc == Status.ok) {
      engineChCount = want;
      scheduleWidthFollow(); // APP1-56
    } else {
      final e = lib.lastError(handle);
      dbgLog(
        'channels.count=$want apply rc=$rc '
        '${e == nullptr ? "" : e.toDartString()}',
      );
    }
    return engineChCount;
  }

  /// 第四十二轮 S1：按当前能力重派生效声道数到三路（本地 handle
  /// 经 applyEngineChannels、APO 发布、活动桥）。本地侧同值时
  /// applyEngineChannels 零开销短路；桥/发布侧同值重发无害。
  void redispatchChannels() {
    dispatchChannelsToCapability(
      userChCount: userChCount,
      capabilityCh: capabilityCh,
      applyEngineChannels: applyEngineChannels,
      publishApo: (ch) => apoPublisher.onNumeric('channels.count', ch),
      publishAsio: (ch) => asioPublisher.setEffectiveChannels(ch.toInt()),
      publishBridge: (ch) {
        bridgeManager.active?.setParam(
          'channels.count',
          isFloat: false,
          value: ch,
        );
      },
    );
  }

  /// 输出路径声道能力更新。来源（第四十五轮 S1/S2 收敛后只剩
  /// 设备事实三路）：状态层 chcap（分模式计算）/ 本地渲染
  /// devCh / ASIO 起桥预置。桥 viz 声道曾在 r44 短暂喂入，因
  /// 流几何回声棘轮已撤。变化才重派。
  void updateCapabilityCh(int ch, {bool force = false}) {
    if (ch == capabilityCh && !force) return;
    capabilityCh = ch;
    dbgLog('channels capability -> $ch (user=$userChCount)');
    redispatchChannels();
  }

  /* ---- 第四十四轮 S4：测试源波形/传输（桥渲染 + 文件缓存） ---- */

  /// 桥波形渲染：桥内生成器只有固定 440 正弦/粉噪，波形与
  /// 扫频在 isolate 合成立体声 PCM 环、经 kind3 文件注入播
  /// 放（泵内 FillTestSignalN 对 kind3 无缝循环）。定频取
  /// ≥0.5s 的整数周期长度（循环无接缝）；扫频渲染完整 20s
  /// 对数扫。内容采样率用请求率申报（桥按 testRate 比例消费）。
  Float32List renderBridgeWave(Map<String, dynamic> w, int rate) {
    final shape = w['shape'] as String? ?? 'sine';
    final freq = (w['freq'] as num?)?.toDouble() ?? 440;
    final sweep = w['sweep'] == true;
    final r = rate > 0 ? rate : 48000;
    if (sweep) {
      final frames = (WaveSource.sweepSeconds * r).round();
      final buf = Float32List(frames * 2);
      WaveSource(shape: shape, freq: freq, sweep: true).fill(buf, frames, r);
      return buf;
    }
    final cycles = math.max(1, (0.5 * freq).round());
    final frames = math.max(1, (cycles * r / freq).round());
    final buf = Float32List(frames * 2);
    WaveSource(shape: shape, freq: freq).fill(buf, frames, r);
    return buf;
  }

  /// 桥波形注入（渲染 → kind3）。返回值为桥的启动返回码；null = 无桥或
  /// 无波形（保持既有静默口径：桥未活时不注入，状态层以 playing 回执
  /// 缺失表意）。失败上报见 reportBridgeTestStart。
  int? injectBridgeWave() {
    final b = bridgeManager.active;
    final w = bridgeWave;
    if (b == null || w == null) return null;
    final rate = requestedRate > 0 ? requestedRate : 48000;
    final pcm = renderBridgeWave(w, rate);
    final ptr = malloc<Float>(pcm.length);
    try {
      ptr.asTypedList(pcm.length).setAll(0, pcm);
      return b.testStart(
        3,
        pcm: ptr,
        frames: pcm.length ~/ 2,
        ch: 2,
        rate: rate,
      );
    } finally {
      malloc.free(ptr);
    }
  }

  /// 桥测试源启动失败的统一上报（2026-12-14，APP1-xx）：三处 `testStart`
  /// 此前丢弃返回值——-1…-5 全静默，失败后仍发 `playing: true`，界面显示
  /// 在播、实际无声。rc == null（无桥/无源）不算失败；返回 true = 已上报，
  /// 调用方须跳过 playing 回执与该源的状态更新。
  bool reportBridgeTestStart(
    String what,
    int? rc, {
    int? requestId,
    bool sourceStartFailure = false,
  }) {
    if (rc == null || rc == 0) return false;
    dbgLog('bridge test source ($what): start failed rc=$rc');
    send({
      'evt': 'error',
      'msg': '测试音启动失败（$what，桥返回 $rc）',
      'sourceReqId': ?requestId,
    });
    if (sourceStartFailure && requestId != null) {
      send({
        'evt': 'sourceStartFailed',
        'sourceReqId': requestId,
        'ratio': 0.0,
      });
    }
    return true;
  }

  /// 文件解码/ASIO 热切等尚未进入 testStart 的起播失败，同样必须让
  /// 主 isolate 撤销本次乐观 playing/sourceKind；request id 防止误伤
  /// 失败返回前已经启动的新源。
  void reportSourceStartFailure(int requestId, String msg) {
    send({'evt': 'error', 'msg': msg, 'sourceReqId': requestId});
    send({'evt': 'sourceStartFailed', 'sourceReqId': requestId, 'ratio': 0.0});
  }

  /// 桥起播失败后尽量停掉旧测试源/半初始化注入；stop 本身失败不能
  /// 覆盖原始启动错误，也不能据此声称桥已静音。
  void stopBridgeAfterStartFailure(AudioBridgeCommon bridge) {
    try {
      final rc = bridge.testStop();
      if (rc != 0) dbgLog('bridge test source rollback stop rc=$rc');
    } catch (e, st) {
      swallowThrottled(e, st, 'bridge-test-start-rollback');
    }
  }

  bool reportBridgeTransportFailure(String what, int? rc) {
    if (rc == null || rc == 0) return false;
    dbgLog('bridge file $what failed rc=$rc');
    send({
      'evt': 'error',
      'msg': '文件$what失败（桥返回 $rc）',
      'sourceReqId': sourceRequestId,
    });
    return true;
  }

  /// 桥文件当前位置估算（帧）：已提交基点 + 墙钟流逝（桥泵按内容
  /// 采样率消费，与 FillTestSignalN 同口径）；循环取模。桥状态不回
  /// 测试游标，估算是桥侧传输位置的唯一来源，不是原生真实位置。
  int bridgeFilePositionFrames() => bridgeTransport.positionFrames(
    totalFrames: bridgeFileFrames,
    sampleRate: bridgeFileRate,
    nowMs: DateTime.now().millisecondsSinceEpoch,
  );

  /// 桥文件按帧偏移重注入（暂停恢复/定位共用）。返回值同 injectBridgeWave：
  /// null = 无桥/无数据；0 = 已开始；其余 = 未开始。调用方只在 rc==0 后
  /// 提交新的传输基点，失败时保留原 paused/baseFrame/startedAt。
  int? injectBridgeFileAt(int fromFrame) {
    final b = bridgeManager.active;
    final data = bridgeFileData;
    if (b == null || data == null || bridgeFileFrames <= 0) return null;
    final ch = bridgeFileCh;
    final start = fromFrame.clamp(0, bridgeFileFrames - 1).toInt();
    final frames = bridgeFileFrames - start;
    final view = Float32List.sublistView(
      data,
      start * ch,
      (start + frames) * ch,
    );
    final ptr = malloc<Float>(view.length);
    try {
      ptr.asTypedList(view.length).setAll(0, view);
      return b.testStart(
        3,
        pcm: ptr,
        frames: frames,
        ch: ch,
        rate: bridgeFileRate,
      );
    } finally {
      malloc.free(ptr);
    }
  }

  /// 测试源位置回执（状态层驱动进度条与暂停态呈现）：本地
  /// 取 FileSource 真游标，桥取墙钟估算。所有回执带当前 source 请求
  /// id；主 isolate 据此丢弃被新源取代的旧事件。
  void sendSourcePos() {
    if (bridgeManager.active != null && bridgeFileData != null) {
      send({
        'evt': 'sourcepos',
        'sourceReqId': sourceRequestId,
        'ratio': bridgeFileFrames <= 0
            ? 0.0
            : bridgeFilePositionFrames() / bridgeFileFrames,
        'paused': bridgeTransport.paused,
      });
      return;
    }
    final fs = source is FileSource ? source as FileSource : null;
    if (fs != null) {
      send({
        'evt': 'sourcepos',
        'sourceReqId': sourceRequestId,
        'ratio': fs.positionRatio,
        'paused': filePaused,
      });
    }
  }

  /* ---- VB-Callback 模式面（与 WASAPI 路径互斥） ---- */

  /// D4-a：桥停掉之后把 WASAPI 拉回来。返回 null = 已恢复；否则返回失败原因。
  /// 这一步失败意味着**彻底没声**，必须让 UI 看到（`catch (_) {}` 吞掉就是
  /// 用户静默失声、日志无痕）。三条 stop*Bridge 共用。
  ///
  /// 注意：本函数是 isolate 里的**局部函数**，Dart 局部函数不提升——必须声明
  /// 在首个调用点（stopVbBridge）之前，且名字不能带前导下划线。
  String? resumeWasapi(String tag) {
    try {
      audioOut?.start();
      return null;
    } catch (e) {
      dbgLog('$tag: audioOut resume failed: $e');
      return '$e';
    }
  }

  void stopVbBridge() {
    if (!bridgeManager.isActive('vm')) return;
    dbgLog('vbmode: stop requested');
    try {
      vb?.testStop();
    } catch (e, st) {
      swallow(e, st);
    }
    try {
      vb?.stop();
    } catch (e, st) {
      swallow(e, st);
    }
    bridgeManager.clearActive(vb!);
    final resumeErr = resumeWasapi('vbmode');
    unawaited(handleLifetime.track(() => syncPluginMirrorToLocal(lib, handle)));
    send({
      'evt': 'vbstatus',
      'running': false,
      if (resumeErr != null) 'note': 'wasapi-resume-failed: $resumeErr',
    });
  }

  /// APP1-70：桥启动回放跳过 liveprog 字符串，桥就绪后交给编译 worker。
  void submitLiveprogReplayToWorker() {
    final queue = liveprogQueue;
    if (queue == null || handleLifetime.closing) return;
    for (final id in const [ParamId.lpCode, ParamId.lpMcCode]) {
      final text = paramStrMirror[id];
      if (text == null || text.isEmpty) continue;
      queue.submit(
        LiveprogCompileRequest(
          id: id,
          text: text,
          bridgeId: bridgeManager.activeId,
          bridgeEpoch: bridgeManager.generation,
        ),
      );
    }
  }

  void startVbBridge() {
    windowsCapture.detach(restoreSaved: false);
    if (bridgeManager.isActive('vm')) {
      // 记账在跑但原生桥已自报死亡（泵自退）：先走正式 stop 全
      // 拆解再落入下方真启动，不再静默吞掉启动请求（2026-11-15
      // 无声事件楔死口径，startVaioBridge 同）。
      final st = vb?.status();
      if (st == null || st['running'] == true) return;
      dbgLog('vbmode: start preempted by dead bridge - recycling first');
      stopVbBridge();
    }
    dbgLog('vbmode: start requested');
    try {
      vb ??= bridgeManager.load<AuraVmBridge>('vm');
    } catch (e) {
      send({'evt': 'vbstatus', 'running': false, 'note': 'bridge-missing: $e'});
      return;
    }
    /* R19（2026-12-06 审查）：先停旧并**确认**，再起新桥。旧实现先
     * `vb.start()`、停旧放在 replay 之后——start 到 haltOld 之间两路真实
     * 同开，与下方注释"停不下来就不许起"相反。停旧失败：新桥尚未启动，
     * 旧后端继续出声；新桥起不来：把旧输出恢复回来，避免整段静音。 */
    final handover = runHandover(
      haltOld: () => audioOut?.stop(),
      rollbackNew: () {}, // 新桥尚未启动，无可回滚
      onError: dbgLog,
    );
    if (!handover.ok) {
      dbgLog('vbmode: switch aborted: ${handover.reason}');
      send({
        'evt': 'vbstatus',
        'running': false,
        'note': 'switch-abort: ${handover.reason}',
      });
      return;
    }
    final rc = vb!.start(AuraDspLib.loadedPath ?? '', '');
    dbgLog('vbmode: start rc=$rc');
    if (rc != 0) {
      final st = vb!.status();
      final baseNote = (st?['note'] as String?) ?? 'start-rc=$rc';
      final resumeErr = resumeWasapi('vbmode');
      send({
        'evt': 'vbstatus',
        'running': false,
        'note': resumeErr == null
            ? baseNote
            : '$baseNote; wasapi-resume-failed: $resumeErr',
      });
      return;
    }
    source = null;
    bridgeManager.switchTo('vm', vb!);
    // 全量回放参数/字符串/旁路镜像（P1：统一由 BridgeManager 执行；
    // 字符串参数如 liveprog.code 在 VB 下生效就靠这次）。放在 switchTo
    // 之后：桥已 start、activeId 已记账，回放日志能打出真实桥名。
    bridgeManager.replaySession(
      vb!,
      params: paramMirror,
      paramsStr: paramStrMirror,
      bypass: bypass,
      capabilityCh: capabilityCh, // APP1-14 回放钳制
      skipStringIds: const {ParamId.lpCode, ParamId.lpMcCode},
    );
    // 总线掩码同步（model 持久化的选择；桥默认全开）。
    final maskRc = vb!.setBusMask(vbBusMask);
    dbgLog('vbmode: busmask sync isolate=$vbBusMask rc=$maskRc');
    // 按路插件处理掩码同步（bit g = 组 g 总线吃插件链；桥默认全开）。
    try {
      final pgRc = vb!.pluginGroupEnable(vbPluginGroupMask);
      dbgLog('vbmode: plugin-group sync isolate=$vbPluginGroupMask rc=$pgRc');
    } catch (e) {
      dbgLog('vbmode: plugin-group sync failed (old bridge dll?): $e');
    }
    // Z12 超预算自动保护同步（旧桥 DLL 无此导出，静默兜底）。
    try {
      vb!.pluginAutoProtect(vbAutoProtect ? 1 : 0);
    } catch (e) {
      dbgLog('vbmode: auto-protect sync failed (old bridge dll?): $e');
    }
    bridgeManager.replayPluginMirror(vb!, pluginMirror, send);
    unloadLocalSlotsWhileBridged();
    submitLiveprogReplayToWorker();
    bridgeVizNullLogged = false;
    bridgeNoCbLogged = false;
    bridgeVizOkLogged = false;
    bridgeGated = false;
    bridgeStatusPollAt = DateTime.now().millisecondsSinceEpoch;
    bridgeStatusAt = bridgeStatusPollAt;
    final st = vb!.status();
    dbgLog(
      'vbmode: started handles=${st?['handles']} groups=${st?['groups']} '
      'frames=${st?['frames']} peakIn=${st?['peakIn']} note=${st?['note']}',
    );
    send({'evt': 'vbstatus', ...?st, 'running': true});
  }

  /* ---- ASIO 模式面（04 桥；与 VB/WASAPI 互斥） ---- */

  /// 驱动清单回执：无论后续能否启动，都先把 detect 结果发给设置页。
  void detectAsioDrivers() {
    try {
      ab ??= bridgeManager.load<AuraAsioBridge>('asio');
    } catch (e) {
      send({'evt': 'asiodrivers', 'drivers': [], 'note': 'bridge-missing: $e'});
      return;
    }
    dbgLog('asiodetect: detect begin', sync: true);
    final list = ab!.detect();
    dbgLog('asiodetect: detect done', sync: true);
    if (list == null) {
      send({'evt': 'asiodrivers', 'drivers': [], 'note': 'detect-failed'});
      return;
    }
    if (list.isEmpty) {
      send({'evt': 'asiodrivers', 'drivers': [], 'note': 'no-drivers'});
      return;
    }
    send({'evt': 'asiodrivers', 'drivers': list, 'note': ''});
  }

  /// B2c：当前已加载文件应使用的桥 io 声道数（仅 4/6/8 声道 raw 文件才升到 N，
  /// 其余回落立体声）。用于 ASIO 模式开启/热切时无显式 channels 参数的兜底。
  int asioChannelsFromSource() {
    final s = source;
    if (s is FileSource) {
      final c = s.fileCh;
      if (c == 4 || c == 6 || c == 8) return c;
    }
    return 2;
  }

  void stopAsioBridge() {
    if (!bridgeManager.isActive('asio')) return;
    dbgLog('asiomode: stop requested');
    try {
      ab?.testStop();
    } catch (e, st) {
      swallow(e, st);
    }
    try {
      ab?.stop();
    } catch (e, st) {
      swallow(e, st);
    }
    bridgeManager.clearActive(ab!);
    asioDriverInUse = '';
    final resumeErr = resumeWasapi('asiomode');
    unawaited(handleLifetime.track(() => syncPluginMirrorToLocal(lib, handle)));
    send({
      'evt': 'asiostatus',
      'running': false,
      if (resumeErr != null) 'note': 'wasapi-resume-failed: $resumeErr',
    });
  }

  /// driver/bufSize/outPair/channels 由主 isolate 随命令带参（config 真相源在主侧）。
  /// driver 为空则取清单第一个（零配置可用；清单也空则报 no-drivers）。
  /// [channels] ∈ {2,4,6,8} 为 io 声道数（B2c）；桥按驱动能力自动降级。
  void startAsioBridge({
    required String driver,
    required int bufSize,
    required int outPair,
    int channels = 2,
  }) {
    windowsCapture.detach(restoreSaved: false);
    if (bridgeManager.isActive('asio')) {
      // 同 startVbBridge：记账在跑但桥已死时先回收再真启动。
      final st = ab?.status();
      if (st == null || st['running'] == true) return;
      dbgLog('asiomode: start preempted by dead bridge - recycling first');
      stopAsioBridge();
    }
    dbgLog(
      'asiomode: start requested driver="$driver" '
      'buf=$bufSize pair=$outPair ch=$channels',
    );
    try {
      ab ??= bridgeManager.load<AuraAsioBridge>('asio');
    } catch (e) {
      send({
        'evt': 'asiostatus',
        'running': false,
        'note': 'bridge-missing: $e',
      });
      return;
    }
    // 零配置兜底：driver 空则 detect 取第一个；顺带回传清单（设置页下拉）。
    var drv = driver;
    final list = ab!.detect() ?? const [];
    send({
      'evt': 'asiodrivers',
      'drivers': list,
      'note': list.isEmpty ? 'no-drivers' : '',
    });
    if (drv.isEmpty) {
      if (list.isEmpty) {
        send({'evt': 'asiostatus', 'running': false, 'note': 'no-drivers'});
        return;
      }
      drv = (list.first['name'] as String?) ?? '';
      if (drv.isEmpty) {
        send({'evt': 'asiostatus', 'running': false, 'note': 'no-drivers'});
        return;
      }
    }
    /* R19（2026-12-06 审查）：同 vbmode——先停旧并**确认**，再起 ASIO。
     * 旧实现先 start、再 replay、最后才停旧：start 到 haltOld 之间两路
     * 真实同开。停旧失败：新桥尚未启动，旧后端继续出声；新桥起不来：
     * 把旧输出恢复回来，避免整段静音。 */
    final handover = runHandover(
      haltOld: () => audioOut?.stop(),
      rollbackNew: () {}, // 新桥尚未启动，无可回滚
      onError: dbgLog,
    );
    if (!handover.ok) {
      dbgLog('asiomode: switch aborted: ${handover.reason}');
      send({
        'evt': 'asiostatus',
        'running': false,
        'note': 'switch-abort: ${handover.reason}',
        'driverInUse': drv,
      });
      return;
    }
    // 主 isolate 下发的 engineDll 为空时桥内自动搜索；有 loadedPath 就显式传
    //（与 vbmode 同策略：App 真相源优先）。
    final rc = ab!.start(
      drv,
      engineDll: AuraDspLib.loadedPath ?? '',
      bufSize: bufSize,
      outPair: outPair,
      channels: channels,
    );
    dbgLog('asiomode: start rc=$rc');
    if (rc != 0) {
      final st = ab!.status();
      dbgLog('asiomode: start failed note=${st?['note']}');
      final baseNote = (st?['note'] as String?) ?? 'start-rc=$rc';
      final resumeErr = resumeWasapi('asiomode');
      send({
        'evt': 'asiostatus',
        'running': false,
        'note': resumeErr == null
            ? baseNote
            : '$baseNote; wasapi-resume-failed: $resumeErr',
      });
      return;
    }
    source = null;
    bridgeManager.switchTo('asio', ab!);
    // 全量回放参数/字符串/旁路镜像（P1：统一由 BridgeManager 执行；
    // ASIO 重建一律走本函数，重放必到）。
    bridgeManager.replaySession(
      ab!,
      params: paramMirror,
      paramsStr: paramStrMirror,
      bypass: bypass,
      capabilityCh: channels, // APP1-14 先按请求 io 宽钳制
      skipStringIds: const {ParamId.lpCode, ParamId.lpMcCode},
    );
    asioDriverInUse = drv;
    asioBufSize = bufSize;
    asioOutPair = outPair;
    bridgeManager.replayPluginMirror(ab!, pluginMirror, send);
    unloadLocalSlotsWhileBridged();
    submitLiveprogReplayToWorker();
    bridgeVizNullLogged = false;
    bridgeNoCbLogged = false;
    bridgeVizOkLogged = false;
    bridgeGated = false;
    bridgeStatusPollAt = DateTime.now().millisecondsSinceEpoch;
    bridgeStatusAt = bridgeStatusPollAt;
    final st = ab!.status();
    // 桥可能按驱动能力把 io 声道数向下取档（如 6→2）；以桥回报的真值为准，
    // 供文件声道变化时的热切判断与状态展示。
    final liveCh = (st?['ioCh'] as num?)?.toInt() ?? 0;
    asioCh = liveCh > 0 ? liveCh : channels;
    // 第四十四轮 S1：ASIO io 声道在启动时即为确知能力，先于
    // 首帧 viz 预置钳制器（viz 流随后以同一真值持续校正）。
    updateCapabilityCh(asioCh, force: true); // APP1-14 回放后按真值补钳
    dbgLog(
      'asiomode: started sr=${st?['sr']} nbs=${st?['nbs']} '
      'outPair=${st?['outPair']} ioCh=${st?['ioCh']} driver=${st?['driver']} '
      'note=${st?['note']}',
    );
    send({'evt': 'asiostatus', ...?st, 'running': true, 'driverInUse': drv});
  }

  /* ---- AuraVAIO 虚拟声卡模式面（Mode 1 桥；与 VB/ASIO/WASAPI 互斥） ---- */

  void detectVaio() {
    try {
      vaio ??= bridgeManager.load<AuraVaioBridge>('vaio');
    } catch (e) {
      send({
        'evt': 'vaiodetect',
        'found': false,
        'note': 'bridge-missing: $e',
        'endpoints': [],
      });
      return;
    }
    // FFI detect() 的 Dart 层异常（符号/参数）不得穿透 isolate 消息处理：
    // 兜底回一个 found=false 事件，UI 侧按未检测到处理并保留 note 取证。
    // （native 侧崩溃 Dart 兜不住，属 V-02 待真机取证范畴。）
    Map<String, dynamic>? info;
    dbgLog('vaiodetect: detect begin', sync: true);
    try {
      info = vaio!.detect();
    } catch (e) {
      dbgLog('vaiodetect: detect() threw: $e');
      send({
        'evt': 'vaiodetect',
        'found': false,
        'note': 'detect-failed: $e',
        'endpoints': [],
      });
      return;
    }
    dbgLog('vaiodetect: detect done', sync: true);
    send({'evt': 'vaiodetect', ...?info});
  }

  void stopVaioBridge() {
    // 自愈重试登记先清（第四十七轮 S4）：桥从未启动成功时
    // 不在 active 记账里，下面的早退不能把重试留着。
    vaioRetryPending = false;
    if (!bridgeManager.isActive('vaio')) return;
    dbgLog('vaiomode: stop requested');
    try {
      vaio?.testStop();
    } catch (e, st) {
      swallow(e, st);
    }
    try {
      vaio?.stop();
    } catch (e, st) {
      swallow(e, st);
    }
    bridgeManager.clearActive(vaio!);
    // 下一次 VAIO 会话是新的桥/环实例，即使目标格式相同也要重新确认
    // 捕获端点，不能沿用上一会话的成功快照或失败退避。
    vaioSync.reset();
    vaioBridgeRingRate = 0;
    vaioBridgeOutputRate = 0;
    vaioBridgeEngineCh = 0;
    vaioBridgeRateAtMs = 0;
    vaioOutputEndpointInUse = '';
    vaioMirrorInUse = false;
    vaioOutputVaioInUse = false;
    final resumeErr = resumeWasapi('vaiomode');
    unawaited(handleLifetime.track(() => syncPluginMirrorToLocal(lib, handle)));
    send({
      'evt': 'vaiostatus',
      'running': false,
      if (resumeErr != null) 'note': 'wasapi-resume-failed: $resumeErr',
    });
  }

  void startVaioBridge({
    String outputEndpointSubstr = '',
    bool monitorMirror = true,
    bool outputVaio = false,
    bool automaticRetry = false,
  }) {
    windowsCapture.detach(restoreSaved: false);
    if (bridgeManager.isActive('vaio')) {
      // 同 startVbBridge：记账在跑但桥已死时先回收再真启动。
      final st = vaio?.status();
      if (st == null || st['running'] == true) return;
      dbgLog('vaiomode: start preempted by dead bridge - recycling first');
      stopVaioBridge();
    }
    dbgLog(
      'vaiomode: start requested output="$outputEndpointSubstr" mirror=$monitorMirror outvaio=$outputVaio',
    );
    try {
      vaio ??= bridgeManager.load<AuraVaioBridge>('vaio');
    } catch (e) {
      send({
        'evt': 'vaiostatus',
        'running': false,
        'note': 'bridge-missing: $e',
      });
      return;
    }
    /* R19（2026-12-06 审查）：同 vbmode——先停旧并**确认**，再起 VAIO。
     * 旧实现先 start、再 replay、最后才停旧：start 到 haltOld 之间两路
     * 真实同开。停旧失败：新桥尚未启动，旧后端继续出声；新桥起不来：
     * 恢复旧输出。自动重试时若 WASAPI 已在跑，必须直接放弃本轮，否则会
     * 每 5s 停一次正在出声的旧输出；绝不能反过来跳过 haltOld 起新桥。 */
    if (shouldDeferVaioAutoRetry(
      automaticRetry: automaticRetry,
      wasapiRunning: audioOut?.started ?? false,
    )) {
      dbgLog(
        'vaiomode: auto retry deferred - WASAPI is running; '
        'explicit user switch required',
      );
      // 不发新的失败 note：状态层会把每个不同 note 当新错误再通知一次。
      // 上一次启动失败的状态仍保留，用户重选 VAIO 即显式重试。
      return;
    }
    final handover = runHandover(
      haltOld: () => audioOut?.stop(),
      rollbackNew: () {}, // 新桥尚未启动，无可回滚
      onError: dbgLog,
    );
    if (!handover.ok) {
      dbgLog('vaiomode: switch aborted: ${handover.reason}');
      send({
        'evt': 'vaiostatus',
        'running': false,
        'note': 'switch-abort: ${handover.reason}',
      });
      return;
    }
    final rc = vaio!.start(
      AuraDspLib.loadedPath ?? '',
      '',
      outputEndpointSubstr: outputEndpointSubstr,
      monitorMirror: monitorMirror,
      outputVaio: outputVaio,
    );
    dbgLog('vaiomode: start rc=$rc');
    lastVaioGeo = ''; // 每次桥启动必落一条几何快照（噪声态取证）
    lastVaioFx = ''; // S4：取证对象同口径，每 start 必落一次
    if (rc != 0) {
      final st = vaio!.status();
      // 启动失败登记自愈重试（第四十七轮 S4）：泵循环 5s 后
      // 以同参数再 start，占用释放即自动恢复，无需用户重选
      // 模式。状态照旧上报（面板 note + 通知去重在状态层）。
      vaioRetryPending = true;
      vaioRetryAt = DateTime.now().millisecondsSinceEpoch + 5000;
      vaioRetryEndpoint = outputEndpointSubstr;
      vaioRetryMirror = monitorMirror;
      vaioRetryOutputVaio = outputVaio;
      final baseNote = (st?['note'] as String?) ?? 'start-rc=$rc';
      final resumeErr = resumeWasapi('vaiomode');
      send({
        'evt': 'vaiostatus',
        'running': false,
        'note': resumeErr == null
            ? baseNote
            : '$baseNote; wasapi-resume-failed: $resumeErr',
      });
      return;
    }
    vaioRetryPending = false;
    source = null;
    vaioSync.reset();
    vaioBridgeRingRate = 0;
    vaioBridgeOutputRate = 0;
    vaioBridgeEngineCh = 0;
    vaioBridgeRateAtMs = 0;
    bridgeManager.switchTo('vaio', vaio!);
    // 回放参数/字符串/旁路镜像（P1：统一由 BridgeManager 执行）。
    bridgeManager.replaySession(
      vaio!,
      params: paramMirror,
      paramsStr: paramStrMirror,
      bypass: bypass,
      capabilityCh: capabilityCh, // APP1-14 回放钳制
      skipStringIds: const {ParamId.lpCode, ParamId.lpMcCode},
    );
    vaioOutputEndpointInUse = outputEndpointSubstr;
    vaioMirrorInUse = monitorMirror;
    vaioOutputVaioInUse = outputVaio;
    bridgeManager.replayPluginMirror(vaio!, pluginMirror, send);
    unloadLocalSlotsWhileBridged();
    submitLiveprogReplayToWorker();
    bridgeVizNullLogged = false;
    bridgeNoCbLogged = false;
    bridgeVizOkLogged = false;
    bridgeGated = false;
    bridgeStatusPollAt = DateTime.now().millisecondsSinceEpoch;
    bridgeStatusAt = bridgeStatusPollAt;
    final st = vaio!.status();
    if (st != null) {
      vaioBridgeRingRate = (st['ringSr'] as num?)?.toInt() ?? 0;
      vaioBridgeOutputRate = (st['sr'] as num?)?.toInt() ?? 0;
      vaioBridgeEngineCh = (st['channels'] as num?)?.toInt() ?? 0;
      vaioBridgeRateAtMs = DateTime.now().millisecondsSinceEpoch;
    }
    send({'evt': 'vaiostatus', ...?st, 'running': true});
  }

  /// 停掉除 [keep] 之外的其余桥（互斥切换唯一入口）。
  /// 当前后端唯一真相源是 BridgeManager.activeId；不另存三份 bool。
  /// D4-a（WASAPI 回升）由各 stop*Bridge 内部承担，不在切换层另写一份。
  void stopOtherBridges(String keep) {
    // VAIO 启动失败的自愈重试单独清（2026-12-02 真机定罪）：失败
    // 的桥从未进入 active 记账，下面的 activeId 早退够不着它；
    // 切到其它模式后重试仍每 5s 触发 startVaioBridge，其首行
    // detach 反复拆掉正在跑的 WASAPI 捕获链（attach/detach 循环、
    // 音频与显示全灭）。设计注释本意「含模式切走」清登记，在此
    // 落地。
    if (keep != 'vaio' && vaioRetryPending) {
      vaioRetryPending = false;
      dbgLog('vaiomode: retry cancelled by mode switch (keep=$keep)');
    }
    final cur = bridgeManager.activeId;
    if (cur == null || cur == keep) return;
    if (cur == 'vm') {
      stopVbBridge();
    } else if (cur == 'asio') {
      stopAsioBridge();
    } else if (cur == 'vaio') {
      stopVaioBridge();
    } else {
      dbgLog('stopOtherBridges: unknown active=$cur');
    }
  }

  /// 桥非计划死亡回收（2026-11-15 无声事件）：状态轮询发现当前
  /// 后端自报 running=false（原生泵自判死亡退出，如输出端点被
  /// 系统重建后 WASAPI 客户端失效）而 BridgeManager 仍记账在跑
  /// 时调用。计划内停止都在消息处理内同步清账，轮询看不到中间
  /// 态，故此处命中必为非计划死亡。回收走正式 stop→start（原生
  /// stop 对泵自死形态有全拆解口径，第四轮项 3）；重启参数用死
  /// 前的在用会话值（stop 会清掉 in-use 字段，先快照）。自动重
  /// 启由 BridgeDeathGate 限速：超限只拆不启并回明确状态，防
  /// 端点真死时无限打转。
  void recycleDeadBridge(String backend, Map<String, dynamic> st) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    dbgLog('$backend: unplanned death (note=${st['note']}) - recycling');
    final mayRestart = bridgeDeathGate.recordDeath(backend, nowMs);
    final evt = backend == 'vm'
        ? 'vbstatus'
        : (backend == 'asio' ? 'asiostatus' : 'vaiostatus');
    if (backend == 'vaio') {
      final ep = vaioOutputEndpointInUse;
      final mir = vaioMirrorInUse;
      final ov = vaioOutputVaioInUse;
      stopVaioBridge();
      if (mayRestart) {
        startVaioBridge(
          outputEndpointSubstr: ep,
          monitorMirror: mir,
          outputVaio: ov,
        );
      }
    } else if (backend == 'vm') {
      stopVbBridge();
      if (mayRestart) startVbBridge();
    } else if (backend == 'asio') {
      final drv = asioDriverInUse;
      final bs = asioBufSize;
      final op = asioOutPair;
      // APP1-53：回收前快照 io 声道真值——stop 后 source 已空，
      // asioChannelsFromSource 回落 2，多声道链被压成立体声。
      final chSnapshot = asioCh;
      stopAsioBridge();
      if (mayRestart) {
        startAsioBridge(
          driver: drv,
          bufSize: bs,
          outPair: op,
          channels: chSnapshot,
        );
      }
    }
    if (!mayRestart) {
      dbgLog(
        '$backend: auto-restart suspended '
        '(deaths=${bridgeDeathGate.deathCount(backend, nowMs)} in window)',
      );
      send({'evt': evt, 'running': false, 'note': 'bridge-died-repeatedly'});
    }
  }

  /* 高频日志采样器：setParam / setParamStr 每帧都可能触发（拖滑块 ~60Hz），
   * 无门控的同步落盘会在音频泵线程上产生上百次/秒 flushSync，
   * 直接抬升 WASAPI 抖动、诱发 underrun。 */
  final logSetParam = ThrottledLog('setParam');
  final logSetParamStr = ThrottledLog('setParamStr');
  final logCmd = ThrottledLog('cmd', head: 40, every: 200);
  const vizProducerCommands = <String>{
    'source',
    'linuxmode',
    'capturemode',
    'capturerestart',
    'vbmode',
    'asiomode',
    'asiorestart',
    'vaiomode',
    'vaiorestart',
    'apotelemetry',
    'apotarget',
  };

  /// APP1-20 修法二：编译在途期间桥切换/重启后，把最新字符串补发到当前桥。
  /// 补发在队列继续派发下一份 pending 之前同步发出，保证 worker 内顺序。
  void syncLiveprogBridgeString(String id, String text, String bridgeId) {
    final worker = liveprogWorker;
    if (worker == null || handleLifetime.closing) return;
    unawaited(
      handleLifetime.track(() async {
        var target = bridgeId;
        for (var attempt = 0; attempt < 4; attempt++) {
          final current = bridgeManager.activeId;
          if (current == null) return;
          target = current;
          final r = await worker.bridgeSetParamStr(
            bridgeId: target,
            id: id,
            text: text,
          );
          final err = r['bridgeError'];
          if (err != null) {
            dbgLog('liveprog bridge sync $target failed: $err');
            return;
          }
          final brc = r['brc'] as int?;
          if (brc == null || !bridgeSetParamStrOk(target, brc)) {
            dbgLog('$target: setParamStr $id rc=$brc (post-compile sync)');
          }
          if (bridgeManager.activeId == target) return;
        }
      }).catchError((Object e) {
        dbgLog('liveprog bridge sync failed: $e');
      }),
    );
  }

  /// APP1-20 修法二：worker 回执统一出口（含 1A superseded）。
  void handleLiveprogCompileResult(
    LiveprogCompileRequest request,
    Map<String, dynamic> result,
  ) {
    final id = request.id;
    final text = request.text;
    final superseded = result['superseded'] == true;
    final rc = (result['rc'] as num?)?.toInt() ?? Status.eState;
    final msg = result['msg'] as String?;
    final tookMs = (result['tookMs'] as num?)?.toInt() ?? 0;
    if (!superseded && rc == Status.ok) {
      paramStrMirror[id] = text;
      apoPublisher.onString(id, text);
      asioPublisher.noteChanged();
    }
    if (!superseded) {
      logSetParamStr.admit('$id (${text.length}B) rc=$rc took=${tookMs}ms');
    }
    send({
      'evt': 'paramResult',
      'id': id,
      'value': 'len=${text.length}',
      'rc': rc,
      'msg': msg,
      'tookMs': tookMs,
      if (superseded) 'superseded': true,
    });
    if (superseded) return;
    if (rc == Status.ok && id == ParamId.lpCode) {
      final activeId = bridgeManager.activeId;
      final bridgeStatus = result['bridgeStatus'];
      final localStatus = result['localStatus'];
      final st =
          activeId != null &&
              activeId == result['bridgeId'] &&
              bridgeStatus is int
          ? bridgeStatus
          : (localStatus is int ? localStatus : 0);
      send({'evt': 'liveprog', 'status': st});
    }
    if (rc == Status.ok) {
      final activeId = bridgeManager.activeId;
      final bridgeId = result['bridgeId'] as String?;
      final brc = result['brc'] as int?;
      final bridgeChanged = bridgeManager.generation != request.bridgeEpoch;
      final bridgeFailed =
          result['bridgeError'] != null ||
          (bridgeId != null &&
              (brc == null || !bridgeSetParamStrOk(bridgeId, brc)));
      if (activeId != null &&
          (bridgeChanged || bridgeFailed || activeId != bridgeId)) {
        syncLiveprogBridgeString(id, text, activeId);
      }
    }
  }

  Future<Map<String, dynamic>> controlRequest(
    Map<String, dynamic> payload,
  ) async {
    final worker = controlWorker;
    if (worker == null || handleLifetime.closing) {
      return {
        'rc': Status.eState,
        'msg': 'control worker unavailable',
        'tookMs': 0,
      };
    }
    try {
      return await handleLifetime.track(() => worker.request(payload));
    } catch (e) {
      return {
        'rc': Status.eState,
        'msg': 'control worker error: $e',
        'tookMs': 0,
      };
    }
  }

  Future<void> resyncBridgeParam(
    String id,
    bool isFloat,
    double value,
  ) async {
    final worker = controlWorker;
    if (worker == null || handleLifetime.closing) return;
    for (var attempt = 0; attempt < 4; attempt++) {
      final current = bridgeManager.activeId;
      if (current == null) return;
      try {
        final r = await handleLifetime.track(
          () => worker.bridgeSetParam(
            bridgeId: current,
            id: id,
            isFloat: isFloat,
            value: value,
          ),
        );
        final err = r['bridgeError'];
        if (err != null) {
          dbgLog('$current: setParam $id resync failed: $err');
          return;
        }
        final brc = r['brc'] as int?;
        if (brc == null || !bridgeSetParamOk(current, brc)) {
          dbgLog('$current: setParam $id rc=$brc (post-control resync)');
        }
        if (bridgeManager.activeId == current) return;
      } catch (e) {
        dbgLog('$current: setParam $id resync error: $e');
        return;
      }
    }
  }

  Future<void> resyncBridgeParamStr(
    String id,
    String text,
  ) async {
    final worker = controlWorker;
    if (worker == null || handleLifetime.closing) return;
    for (var attempt = 0; attempt < 4; attempt++) {
      final current = bridgeManager.activeId;
      if (current == null) return;
      try {
        final r = await handleLifetime.track(
          () => worker.bridgeSetParamStr(
            bridgeId: current,
            id: id,
            text: text,
          ),
        );
        final err = r['bridgeError'];
        if (err != null) {
          dbgLog('$current: setParamStr $id resync failed: $err');
          return;
        }
        final brc = r['brc'] as int?;
        if (brc == null || !bridgeSetParamStrOk(current, brc)) {
          dbgLog('$current: setParamStr $id rc=$brc (post-control resync)');
        }
        if (bridgeManager.activeId == current) return;
      } catch (e) {
        dbgLog('$current: setParamStr $id resync error: $e');
        return;
      }
    }
  }

  Future<void> handleSetParam(Map m) async {
    final id = m['id'] as String;
    final isFloat = m['isFloat'] as bool;
    final rawValue = (m['value'] as num).toDouble();
    final isCount = id == 'channels.count';
    var dispatchValue = rawValue;
    if (isCount) {
      userChCount = rawValue.toInt();
      final clamped = clampChannelsToCapability(userChCount, capabilityCh);
      if (clamped != userChCount) {
        dbgLog(
          'chcap: channels.count $userChCount -> $clamped '
          '(cap=$capabilityCh)',
        );
      }
      dispatchValue = clamped.toDouble();
    }
    final bridgeId = bridgeManager.activeId;
    final bridgeEpoch = bridgeManager.generation;
    final result = await controlRequest({
      'op': 'setParam',
      'id': id,
      'isFloat': isFloat,
      'value': dispatchValue,
      'bridgeId': bridgeId,
      'bridgeEpoch': bridgeEpoch,
    });
    final rc = (result['rc'] as num?)?.toInt() ?? Status.eState;
    final tookMs = (result['tookMs'] as num?)?.toInt() ?? 0;
    final err = result['msg'] as String?;
    if (rc != Status.ok) {
      dbgLog('setParam $id rc=$rc; mirror/dispatch skipped');
    } else {
      paramMirror[id] = (isFloat: isFloat, value: rawValue);
      if (isCount) {
        engineChCount = dispatchValue.toInt();
        linuxModes.onEngineChannelsChanged();
        followPulseOutputWidth();
      }
      apoPublisher.onNumeric(id, dispatchValue);
      if (isCount) {
        asioPublisher.setEffectiveChannels(dispatchValue.toInt());
      } else {
        asioPublisher.noteChanged();
      }
      final brc = result['brc'] as int?;
      final bridgeError = result['bridgeError'] as String?;
      final activeId = bridgeManager.activeId;
      final bridgeChanged =
          bridgeManager.generation != bridgeEpoch || activeId != bridgeId;
      final bridgeFailed =
          bridgeError != null ||
          (bridgeId != null &&
              (brc == null || !bridgeSetParamOk(bridgeId, brc)));
      if (activeId != null &&
          (bridgeChanged || bridgeFailed || activeId != bridgeId)) {
        unawaited(resyncBridgeParam(id, isFloat, dispatchValue));
      }
      if (id == 'comp.enable' && activeId != null) {
        dbgLog('$activeId: comp.enable=${m['value']} engines=${brc ?? 0}');
      }
    }
    logSetParam.admit('$id=${m['value']} rc=$rc took=${tookMs}ms');
    send({
      'evt': 'paramResult',
      'id': id,
      'value': m['value'],
      'rc': rc,
      'msg': err,
      'tookMs': tookMs,
    });
    if (rc == Status.ok && result['stateChanged'] == true) {
      final st = result['state'] as int?;
      final lat = (result['latencyMs'] as num?)?.toDouble();
      if (st != null && lat != null) {
        send({
          'evt': 'state',
          'state': st,
          'latencyMs': lat,
          'componentLatencyMs': result['componentLatencyMs'],
        });
      }
    }
  }

  Future<void> handleSetParamStr(Map m) async {
    final id = m['id'] as String;
    final text = m['text'] as String;
    final bridgeId = bridgeManager.activeId;
    final bridgeEpoch = bridgeManager.generation;
    final result = await controlRequest({
      'op': 'setParamStr',
      'id': id,
      'text': text,
      'bridgeId': bridgeId,
      'bridgeEpoch': bridgeEpoch,
    });
    final rc = (result['rc'] as num?)?.toInt() ?? Status.eState;
    final tookMs = (result['tookMs'] as num?)?.toInt() ?? 0;
    final err = result['msg'] as String?;
    if (rc == Status.ok) {
      paramStrMirror[id] = text;
      apoPublisher.onString(id, text);
      asioPublisher.noteChanged();
      final brc = result['brc'] as int?;
      final bridgeError = result['bridgeError'] as String?;
      final activeId = bridgeManager.activeId;
      final bridgeChanged =
          bridgeManager.generation != bridgeEpoch || activeId != bridgeId;
      final bridgeFailed =
          bridgeError != null ||
          (bridgeId != null &&
              (brc == null || !bridgeSetParamStrOk(bridgeId, brc)));
      if (activeId != null &&
          (bridgeChanged || bridgeFailed || activeId != bridgeId)) {
        unawaited(resyncBridgeParamStr(id, text));
      }
    }
    logSetParamStr.admit('$id (${text.length}B) rc=$rc took=${tookMs}ms');
    send({
      'evt': 'paramResult',
      'id': id,
      'value': 'len=${text.length}',
      'rc': rc,
      'msg': err,
      'tookMs': tookMs,
    });
    if (rc == Status.ok && id == 'arbmag.string') {
      final nodes = result['arbmagNodes'] as int? ?? 0;
      final ready = result['arbmagReady'] as int? ?? 0;
      send({'evt': 'arbmag', 'nodes': nodes, 'ready': ready});
    }
  }

  Future<void> handleLatencyRefresh() async {
    final result = await controlRequest({'op': 'latencyRefresh'});
    if ((result['rc'] as num?)?.toInt() == Status.ok) {
      send({
        'evt': 'latencyTable',
        'componentLatencyMs': result['componentLatencyMs'],
      });
    }
  }

  Future<void> handleBypass(Map m) async {
    final value = m['value'] as bool;
    bypass = value;
    apoPublisher.onBypass(value);
    asioPublisher.noteChanged();
    final bridgeId = bridgeManager.activeId;
    if (bridgeId == null) return;
    final bridgeEpoch = bridgeManager.generation;
    final result = await controlRequest({
      'op': 'setBypass',
      'on': value,
      'bridgeId': bridgeId,
    });
    final err = result['bridgeError'];
    final brc = result['brc'] as int?;
    if (err != null) {
      dbgLog('$bridgeId: bypass failed: $err');
    } else if (brc != null && brc != 0) {
      dbgLog('$bridgeId: bypass rc=$brc');
    }
    final activeId = bridgeManager.activeId;
    if (activeId != null &&
        (activeId != bridgeId || bridgeManager.generation != bridgeEpoch)) {
      final r = await controlRequest({
        'op': 'setBypass',
        'on': value,
        'bridgeId': activeId,
      });
      final rerr = r['bridgeError'];
      if (rerr != null) dbgLog('$activeId: bypass resync failed: $rerr');
    }
  }

  fromMain.listen((raw) async {
    final m = raw as Map;
    if (vizProducerCommands.contains(m['cmd'])) {
      // 与下方生产者拆装同一次 isolate 回调原子生效；Timer 只能在命令
      // 之间运行，旧泵不可能在代际提前更新后盖出新代际帧。
      vizGeneration = (m['generation'] as num?)?.toInt() ?? vizGeneration;
    }
    if (m['cmd'] == 'pluginSlotLoad' && lib != null && handle != null) {
      // 加载预检离线程（2026-12-09 ③）：probePluginPath 是同步宿主往返，
      // 在事件循环上跑会冻住音频泵。先在 worker isolate 里跑完，结果塞
      // 回命令图，case 内优先消费（缺失时仍回落同步预检，保持语义）。
      // APP1-02：await 破坏命令全序——先占槽代际，unload/新 load/
      // shutdown 在预检期间到达即作废本轮，返回后复验失效则整单
      // 放弃（case 见 _loadStale），绝不以捕获句柄继续加载。
      final loadSlot = (m['slot'] as num?)?.toInt() ?? 0;
      final loadGen = handleLifetime.beginSlotLoad(loadSlot);
      m['_loadGen'] = loadGen;
      try {
        final hAddr = handle.address;
        final r = await handleLifetime.track(
          () => _pluginFfiOffThread({
              'op': 'probe',
              'handle': hAddr,
              'path': m['path'] as String,
          }),
        );
        m['_probeOk'] = r['ok'];
        m['_probePlugins'] = r['plugins'];
        m['_probeErr'] = r['err'];
      } catch (e) {
        m['_probeOk'] = false;
        m['_probePlugins'] = const <dynamic>[];
        m['_probeErr'] = 'probe-exception: $e';
      }
      if (!handleLifetime.slotCurrent(loadSlot, loadGen)) {
        m['_loadStale'] = true;
      }
    }
    // 命令轨迹（采样）：完整命令流对排障有用，但每帧一条会淹没日志
    if (logCmd.shouldLog) {
      dbgLog(
        'cmd: ${m['cmd']} ${m['kind'] ?? m['id'] ?? ''} ${m['value'] ?? ''}',
      );
    }
    try {
      switch (m['cmd'] as String) {
        case 'setParam':
          unawaited(handleSetParam(m));
          break;
        case 'latencyRefresh':
          unawaited(handleLatencyRefresh());
          break;
        case 'getParams':
          {
            final p = lib!;
            final h = handle!;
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
            /* 字符串回读三 id（调研 §1.2）：cap 按 id——liveprog/arbmag 256 KiB、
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
                256 * 1024,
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
                'eq.bandsCount',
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
                2048,
              );
              final stBandsRb = <double>[];
              for (var i = 1; i <= 5; i++) {
                stBandsRb.add(
                  AuraDspLib.getFloat(p, h, 'stereo.band$i') ?? 0.0,
                );
              }
              final lpParamsRb = <double>[];
              for (var i = 1; i <= 8; i++) {
                lpParamsRb.add(
                  AuraDspLib.getFloat(p, h, 'liveprog.param$i') ?? 0.0,
                );
              }

              send({
                'evt': 'params',
                // RV22-APP-02：回显请求 rid，接收侧据此丢弃旧请求
                // 迟到回包；不带 rid 时守卫恒不触发（死代码）。
                'rid': m['rid'],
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
                  for (var i = 0; i < 7; i++) rdFloat(iBR[i]) ?? 4.0,
                ],
                'compBandKnees': [
                  for (var i = 0; i < 7; i++) rdFloat(iBK[i]) ?? 0.0,
                ],
                'compBandAttacks': [
                  for (var i = 0; i < 7; i++) rdFloat(iBA[i]) ?? 0.14,
                ],
                'compBandReleases': [
                  for (var i = 0; i < 7; i++) rdFloat(iBRel[i]) ?? 0.14,
                ],
                'compBandEnables': [
                  for (var i = 0; i < 7; i++) (rdInt(iBE[i]) ?? 1) != 0,
                ],
                'compBandSolos': [
                  for (var i = 0; i < 7; i++) (rdInt(iBS[i]) ?? 0) != 0,
                ],
                'compBandMutes': [
                  for (var i = 0; i < 7; i++) (rdInt(iBM[i]) ?? 0) != 0,
                ],
                'compFreqs': [
                  for (var i = 0; i < 7; i++)
                    rdFloat(iCpF[i]) ??
                        [95.0, 200.0, 400.0, 800.0, 1600.0, 3400.0, 7500.0][i],
                ],
                'compGains': [
                  for (var i = 0; i < 7; i++) rdFloat(iCpGn[i]) ?? -0.35,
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
              });
            } finally {
              idArena.dispose();
            }
            break;
          }
    case 'hrtfUpload':
    {
      final localLib = lib;
      final localHandle = handle;
      if (localLib == null || localHandle == null) {
        send({
          'evt': 'hrtfStatus',
          'gen': m['gen'],
          // M-17（2026-12-20）：isolate 没有文案上下文，回执只带机器码，
          // 由主 isolate 用 l10n 渲染（state_events 的 `_hrtfErrorText`）。
          'error': 'hrtf_local_only',
        });
        break;
      }
      final dirs = m['dirs'] as Float32List;
      final left = m['left'] as Float32List;
      final right = m['right'] as Float32List;
      final count = (m['count'] as num).toInt();
      final taps = (m['taps'] as num).toInt();
      final rate = (m['rate'] as num).toInt();
      // L-25（2026-12-20）：原生按 count/taps 读三块缓冲，长度不符就是越界读堆；
      // 在 malloc / 拷贝之前拒收。
      final shapeError = hrtfPayloadShapeError(
        dirs: dirs,
        left: left,
        right: right,
        count: count,
        taps: taps,
      );
      if (shapeError != null) {
        send({
          'evt': 'hrtfStatus',
          'gen': m['gen'],
          'error': 'hrtf_shape',
          'detail': shapeError,
        });
        break;
      }
      final dirsPtr = malloc<Float>(dirs.length);
      final leftPtr = malloc<Float>(left.length);
      final rightPtr = malloc<Float>(right.length);
      try {
        dirsPtr.asTypedList(dirs.length).setAll(0, dirs);
        leftPtr.asTypedList(left.length).setAll(0, left);
        rightPtr.asTypedList(right.length).setAll(0, right);
        final rc = localLib.hrtfLoad(
            localHandle, dirsPtr, leftPtr, rightPtr, count, taps, rate);
        final err =
            rc == 0 ? '' : localLib.lastError(localHandle).toDartString();
        send({
          'evt': 'hrtfStatus',
          'gen': m['gen'],
          'count': count,
          'taps': taps,
          'error': err,
        });
      } finally {
        malloc.free(dirsPtr);
        malloc.free(leftPtr);
        malloc.free(rightPtr);
      }
      break;
    }
    case 'hrtfClear':
    {
      final localLib = lib;
      final localHandle = handle;
      if (localLib == null || localHandle == null) break;
      final rc = localLib.hrtfClear(localHandle);
      final err =
          rc == 0 ? '' : localLib.lastError(localHandle).toDartString();
      send({'evt': 'hrtfStatus', 'gen': m['gen'], 'count': 0, 'taps': 0, 'error': err});
      break;
    }
    case 'setParamStr':
          {
            final id = m['id'] as String;
            final text = m['text'] as String;
            // APP1-20 修法二：EEL 编译（含三桥 setParamStr）移出音频 isolate，
            // 经常驻 worker + 每 id 1A 队列（最新待编 + superseded）执行。
            if (id == ParamId.lpCode || id == ParamId.lpMcCode) {
              final queue = liveprogQueue;
              if (queue == null || lib == null || handle == null) {
                send({
                  'evt': 'paramResult',
                  'id': id,
                  'value': 'len=${text.length}',
                  'rc': Status.eState,
                  'msg': 'engine not ready',
                  'tookMs': 0,
                });
                break;
              }
              queue.submit(
                LiveprogCompileRequest(
                  id: id,
                  text: text,
                  bridgeId: bridgeManager.activeId,
                  bridgeEpoch: bridgeManager.generation,
                ),
              );
              break;
            }
            unawaited(handleSetParamStr(m));
            break;
          }
        case 'source':
          final kind = m['kind'] as String;
          final requestId = (m['sourceReqId'] as num?)?.toInt();
          sourceRequestId = requestId ?? sourceRequestId + 1;
          // 新源命令一律自未暂停态起（第四十四轮 S4）：暂停是
          // 独立 sourcepause 命令，不随源切换残留。
          filePaused = false;
          bridgeTransport.reset();
          pendingTransport.reset();
          bridgeWaveDebounce?.cancel();
          bridgeFileData = null;
          bridgeWave = null;
          // 桥模式：测试源走桥注入（自动静音桥输入），isolate 本地 source 保持空。
          // P1：VB/ASIO/VAIO 同构部分收敛为一份；ASIO 多声道（B2c）与热切保留
          // 专属分支，行为与旧三份一致。
          final srcBridge = bridgeManager.active;
          if (srcBridge != null && kind != 'stop') {
            final reqId = sourceRequestId;
            final tk = kind == 'tone'
                ? 1
                : kind == 'pink'
                ? 2
                : kind == 'file'
                ? 3
                : 0;
            final bridgeId = bridgeManager.activeId;
            final isAsio = bridgeId == 'asio';
            final label = isAsio
                ? 'ASIO'
                : (bridgeId == 'vaio' ? 'VAIO' : 'VB');
            if (tk == 3) {
              final fpath = m['path'] as String;
              final lb = lib;
              // 多声道文件按原始声道注入（4/6/8 才有 raw 直通；其
              // 余回落 fold 立体声——非标准布局先以 raw 解码探声
              // 道、再按 fold 重解，避免以 ch=2 误帧宽解释 raw
              // 数据）。ASIO 声道与当前桥 io 声道不符则热切桥；
              // VAIO/VB 泵宽随引擎/组宽自适应，不热切（第四十
              // 五轮 S4；此前 VAIO/VB 恒 fold，7.1 测试文件只剩
              // FL/FR——宾机实证）。
              final isMp3 = fpath.toLowerCase().endsWith('.mp3');
              if (isMp3 && lb == null) {
                reportSourceStartFailure(reqId, '$label模式文件解析失败');
                break;
              }
              pendingTransport.begin(reqId);
              final decoded = await decodePlaybackSourceOffThread(
                path: fpath,
                mp3: isMp3,
                maxBytes: maxWavBytes,
              );
              if (reqId != sourceRequestId) {
                break; // 已有新源：其命令已重置意图，旧结果静默作废
              }
              if (bridgeManager.active != srcBridge) {
                // RV22-APP-03：桥在解码期被切走且仍是当前请求——
                // 补失败回执纠正 UI 乐观态，不得静默 break。
                pendingTransport.clear(reqId);
                reportSourceStartFailure(reqId, '$label模式已切换，文件源未启动');
                break;
              }
              if (decoded['ok'] != true) {
                pendingTransport.clear(reqId);
                reportSourceStartFailure(reqId, '$label模式文件解析失败');
                break;
              }
              var ch = 2;
              var data = decoded['fold'] as Float32List;
              final rate = decoded['rate'] as int;
              if (!isMp3) {
                final srcCh = decoded['channels'] as int;
                if (srcCh == 4 || srcCh == 6 || srcCh == 8) {
                  final raw = decoded['raw'];
                  if (raw is! Float32List) {
                    pendingTransport.clear(reqId);
                    reportSourceStartFailure(reqId, '$label模式文件解析失败');
                    break;
                  }
                  ch = srcCh;
                  data = raw;
                }
              }
              {
                if (isAsio) {
                  if (ch != asioCh) {
                    final drv = asioDriverInUse;
                    final bs = asioBufSize, op = asioOutPair;
                    dbgLog(
                      'asiomode: fileCh=$ch != ioCh=$asioCh → restart bridge',
                    );
                    stopAsioBridge();
                    startAsioBridge(
                      driver: drv,
                      bufSize: bs,
                      outPair: op,
                      channels: ch,
                    );
                    if (!bridgeManager.isActive('asio') || ab == null) {
                      pendingTransport.clear(reqId);
                      reportSourceStartFailure(reqId, 'ASIO多声道重启失败');
                      break;
                    }
                  }
                }
                final n = data.length ~/ ch;
                final ptr = malloc<Float>(data.length);
                int rc;
                try {
                  ptr.asTypedList(data.length).setAll(0, data);
                  rc = srcBridge.testStart(
                    3,
                    pcm: ptr,
                    frames: n,
                    ch: ch,
                    rate: rate,
                  );
                } finally {
                  malloc.free(ptr);
                }
                // 桥拒绝启动（如 WIN-03 的 -5 排空超时）：不更新文件源状态、
                // 不发 playing 回执——error 事件已由上报处发出。
                if (reportBridgeTestStart(
                  '文件',
                  rc,
                  requestId: reqId,
                  sourceStartFailure: true,
                )) {
                  pendingTransport.clear(reqId);
                  stopBridgeAfterStartFailure(srcBridge);
                  break;
                }
                // 仅原生启动成功后缓存/提交传输状态；失败不得留下
                // “新文件已在播”的 baseFrame/缓存。
                bridgeWave = null;
                bridgeFileData = data;
                bridgeFileCh = ch;
                bridgeFileRate = rate;
                bridgeFileFrames = n;
                bridgeTransport.commitStart(
                  0,
                  DateTime.now().millisecondsSinceEpoch,
                );
                // RV22-APP-03：应用解码期 transport 意图（顺序同
                // 命令在 start 后到达：先定位、后暂停）。
                final intent = pendingTransport.take(reqId);
                if (intent != null && bridgeFileFrames > 0) {
                  var frame = 0;
                  if (intent.seekRatio != null) {
                    frame = bridgeSeekFrame(intent.seekRatio!, bridgeFileFrames);
                    if (intent.paused != true) {
                      final rc = injectBridgeFileAt(frame);
                      if (!bridgeTransport.completeStart(
                        rc,
                        frame,
                        DateTime.now().millisecondsSinceEpoch,
                      )) {
                        reportBridgeTransportFailure('定位', rc);
                      }
                    }
                  }
                  if (intent.paused == true) {
                    final rc = srcBridge.testStop();
                    if (!bridgeTransport.completePause(rc, frame)) {
                      reportBridgeTransportFailure('暂停', rc);
                    }
                  }
                }
                sendSourcePos();
              }
            } else if (tk == 1) {
              // 第四十四轮 S4：桥内生成器只有固定 440 正弦，
              // 波形/频率/扫频一律走 isolate 渲染注入（kind3
              // 语义）；粉噪仍走桥原生 kind2（无参数）。
              bridgeWave = {
                'shape': (m['wave'] as String?) ?? 'sine',
                'freq': (m['freq'] as num?)?.toDouble() ?? 440,
                'sweep': m['sweep'] == true,
              };
              if (reportBridgeTestStart(
                '波形',
                injectBridgeWave(),
                requestId: sourceRequestId,
                sourceStartFailure: true,
              )) {
                stopBridgeAfterStartFailure(srcBridge);
                break;
              }
            } else if (tk != 0) {
              if (reportBridgeTestStart(
                '测试音',
                srcBridge.testStart(tk),
                requestId: sourceRequestId,
                sourceStartFailure: true,
              )) {
                stopBridgeAfterStartFailure(srcBridge);
                break;
              }
            }
            send({
            'evt': 'playing',
            'playing': true,
            'sourceReqId': reqId,
            });
            break;
          }
          if (srcBridge != null) {
            bridgeWave = null;
            bridgeWaveDebounce?.cancel();
            bridgeFileData = null;
            srcBridge.testStop();
          }
          // 捕获链在跑时点测试源 = 用户显式接管本地链：先拆
          // 捕获链（状态经 capturestatus 回 state 对账），再
          // 按 kind 装新源/停源。
          if (windowsCapture.active) {
            windowsCapture.detach(restoreSaved: false);
          }
          // Linux 同口径（2026-12-09，测试源走当下选择）：采集
          // 在挂时先让位给用户源，停止后按当前模式自动恢复。
          if (PlatformProfile.isLinux && kind != 'stop') {
            linuxModes.userSourceStarted();
          }
          // 同步解码/构造期间泵不会并发执行；先移除旧源，确保新文件
          // 解码失败后不会继续播放旧源而回执却是 playing=false。
          source = null;
          switch (kind) {
            case 'stop':
              break;
            case 'tone':
              source = WaveSource(
                shape: (m['wave'] as String?) ?? 'sine',
                freq: (m['freq'] as num?)?.toDouble() ?? 440,
                sweep: m['sweep'] == true,
              );
              break;
            case 'pink':
              source = PinkSource();
              break;
            case 'file':
              final fpath = m['path'] as String;
              final isMp3 = fpath.toLowerCase().endsWith('.mp3');
              if (isMp3 && lib == null) {
                reportSourceStartFailure(sourceRequestId, 'MP3 解码需要引擎在线');
                break;
              }
              final reqId = sourceRequestId;
              pendingTransport.begin(reqId);
              final decoded = await decodePlaybackSourceOffThread(
                path: fpath,
                mp3: isMp3,
                maxBytes: maxWavBytes,
              );
              if (reqId != sourceRequestId) return;
              if (decoded['ok'] != true) {
                pendingTransport.clear(reqId);
                reportSourceStartFailure(
                  reqId,
                  isMp3
                      ? 'MP3 解析失败（文件损坏/不支持或超 64MB 上限）'
                      : 'WAV 解析失败（仅支持 PCM 16/24/32 与 float32）',
                );
                break;
              }
              final data = decoded['fold'] as Float32List;
              final rate = decoded['rate'] as int;
              final channels = decoded['channels'] as int? ?? 2;
              final raw = decoded['raw'];
              source = FileSource(
                data,
                rate,
                raw: raw is Float32List ? raw : null,
                rawCh: decoded['rawChannels'] as int? ?? 2,
              )..fileCh = isMp3 ? 2 : channels;
              // RV22-APP-03：应用解码期意图（本地定位此前被吞）。
              final intent = pendingTransport.take(reqId);
              if (intent != null) {
                if (intent.seekRatio != null) {
                  (source as FileSource).seekRatio(intent.seekRatio!);
                }
                if (intent.paused != null) filePaused = intent.paused!;
              }
              break;
          }
          if (PlatformProfile.isLinux && kind == 'stop') {
            linuxModes.userSourceStopped();
          }
          // ENG-03 流边界：新本地源 = 新流，清粘滞重新判定路由
          // （切歌/切源后同几何内容变化不再被旧多声道粘滞钳成
          // 离散）。stop 不调：无新流，下一起源/attach 自会调。
          // 旧引擎无导出时 streamBoundary 为 null，跳过退化旧行为。
          if (kind != 'stop' && handle != null) {
            lib?.streamBoundary?.call(handle);
          }
          final fs0 = source is FileSource ? source as FileSource : null;
          send({
            'evt': 'playing',
            'playing': source != null,
            'srcCh': fs0?.fileCh ?? 2,
            'sourceReqId': sourceRequestId,
          });
          break;
        case 'sourceparam':
          // 波形参数热改（第四十四轮 S4）：本地直接改
          // WaveSource 字段（相位连续、无爆音）；桥侧更新
          // bridgeWave 并 200ms 去抖重渲染注入（拖动滑杆时
          // 不逐帧重注）。
          if (source is WaveSource) {
            final ws = source as WaveSource;
            if (m['wave'] is String) ws.shape = m['wave'] as String;
            if (m['freq'] is num) ws.freq = (m['freq'] as num).toDouble();
            if (m['sweep'] is bool) ws.sweep = m['sweep'] as bool;
          }
          if (bridgeWave != null && bridgeManager.active != null) {
            bridgeWave = {
              'shape': (m['wave'] as String?) ?? bridgeWave!['shape'],
              'freq': (m['freq'] as num?)?.toDouble() ?? bridgeWave!['freq'],
              'sweep': (m['sweep'] as bool?) ?? bridgeWave!['sweep'],
            };
            bridgeWaveDebounce?.cancel();
            final waveRequestId = sourceRequestId;
            bridgeWaveDebounce = Timer(const Duration(milliseconds: 200), () {
              // 换源/停止会取消定时器；已入队的旧回调仍须复验请求代际，
              // 不得在新文件/新源之后重新注入旧波形。
              if (waveRequestId != sourceRequestId || bridgeWave == null) {
                return;
              }
              reportBridgeTestStart(
                '波形',
                injectBridgeWave(),
                requestId: waveRequestId,
            );
            });
          }
          break;
        case 'sourcepause':
          {
            final paused = m['paused'] == true;
            if (bridgeManager.active != null && bridgeFileData != null) {
              final b = bridgeManager.active!;
              if (paused && !bridgeTransport.paused) {
                final frame = bridgeFilePositionFrames();
                final rc = b.testStop();
                // 仅成功才冻结；失败时桥可能仍在播，startedAt/baseFrame
                // 保持连续，UI 回执仍为 playing。
                if (!bridgeTransport.completePause(rc, frame)) {
                  reportBridgeTransportFailure('暂停', rc);
                }
              } else if (!paused && bridgeTransport.paused) {
                final resumeFrame = bridgeTransport.baseFrame;
                final rc = injectBridgeFileAt(resumeFrame);
                if (!bridgeTransport.completeStart(
                  rc,
                  resumeFrame,
                  DateTime.now().millisecondsSinceEpoch,
                )) {
                  reportBridgeTransportFailure('恢复', rc);
                }
              }
              sendSourcePos();
            } else {
              // RV22-APP-03：解码期暂停记录意图，start 后应用
              // （桥路径不读 filePaused，此前暂停被吞）。
              if (pendingTransport.isPending) {
                pendingTransport.recordPause(paused);
              }
              filePaused = paused;
              sendSourcePos();
            }
          }
          break;
        case 'sourceseek':
          {
            final ratio = ((m['ratio'] as num?)?.toDouble() ?? 0)
                .clamp(0.0, 1.0)
                .toDouble();
            if (bridgeManager.active != null && bridgeFileData != null) {
              // L-23（2026-12-20）：桥文件解码出 0 帧时 `.clamp(0, -1)` 抛
              // ArgumentError（被总 catch 转成无语义的 error 事件）。没有可定位
              // 的帧就只回报当前位置，让主 isolate 的乐观定位回弹。
              if (bridgeFileFrames > 0) {
                final frame = bridgeSeekFrame(ratio, bridgeFileFrames);
                if (bridgeTransport.paused) {
                  // 暂停时没有原生流需要重注入；仅更新下次恢复的起点。
                  bridgeTransport.commitPausedSeek(frame);
                } else {
                  final rc = injectBridgeFileAt(frame);
                  if (!bridgeTransport.completeStart(
                    rc,
                    frame,
                    DateTime.now().millisecondsSinceEpoch,
                  )) {
                    reportBridgeTransportFailure('定位', rc);
                  }
                }
              }
              // 失败时发送旧 baseFrame/paused，纠正主 isolate 的乐观定位。
              sendSourcePos();
            } else if (source is FileSource) {
              (source as FileSource).seekRatio(ratio);
              sendSourcePos();
            } else if (pendingTransport.isPending) {
              // RV22-APP-03：解码期定位记录意图，start 后应用。
              pendingTransport.recordSeek(ratio);
            }
          }
          break;
        case 'linuxmode':
          // ADR-012 D-5：Linux 两模式切换（组建/拆除采集管线）。
          linuxModes.applyMode(m['mode'] as String? ?? 'virtual');
          // ENG-03 流边界：模式重组管线 = 新流（见 source 处注释）。
          if (handle != null) lib?.streamBoundary?.call(handle);
          break;
        case 'linuxstatus':
          linuxModes.reportStatus();
          break;
        case 'linuxreopen':
          // LNX-REV-01/05：默认 sink 或其声道布局运行时变化 →
          // 重开 Pulse 输出流跟随（旧流静态绑定旧 sink/旧宽，
          // 只重派能力值会被泵以旧流宽盖回）。仅 Pulse 后端有
          // 此语义；ALSA 专家路径的设备由用户配置管理，不跟随。
          // 失败只记日志：流已关时泵的写错通道接管降级/自愈。
          if (PlatformProfile.isLinux && audioOut is PulseAudioOut) {
            try {
              (audioOut as PulseAudioOut).reopen(
                channels: (m['sinkCh'] as num?)?.toInt(),
                device: m['device'] as String?,
              );
            } catch (e, st) {
              swallow(e, st);
              dbgLog('PULSE reopen failed: $e');
            }
            // APP1-56：重开后按引擎工作宽再跟随一次（sinkCh 是
            // 设备宽，流宽应等于引擎宽，二者不一致时以引擎为准）。
            followPulseOutputWidth();
            // ENG-03 流边界：输出流重开（换 sink/布局）= 新流。
            if (handle != null) lib?.streamBoundary?.call(handle);
          }
          break;
        case 'capturemode':
          // 全接线 W2：本地捕获链组建/拆除（管线 WASAPI 输入+
          // WASAPI 输出）。开链前先停任一在跑的桥（互斥）。
          if (m['on'] as bool) {
            stopOtherBridges('');
            windowsCapture.attach(
              captureEndpoint: (m['captureEndpoint'] as String?) ?? '',
              loopback: (m['loopback'] as bool?) ?? true,
              outputEndpoint: (m['outputEndpoint'] as String?) ?? '',
              // 镜像键缺席 = 无镜像（2×2 S3）；在场时 '' 表示
              // 默认端点镜像，与无镜像严格区分。
              mirrorEndpoint: m.containsKey('mirrorEndpoint')
                  ? (m['mirrorEndpoint'] as String?) ?? ''
                  : null,
            );
            // ENG-03 流边界：捕获链组建 = 新流（见 source 处注释）。
            if (handle != null) lib?.streamBoundary?.call(handle);
          } else {
            windowsCapture.detach(restoreSaved: true);
          }
          break;
        case 'capturerestart':
          // 端点参数变更：链在跑才热重建。
          if (windowsCapture.active) {
            windowsCapture.attach(
              captureEndpoint: (m['captureEndpoint'] as String?) ?? '',
              loopback: (m['loopback'] as bool?) ?? true,
              outputEndpoint: (m['outputEndpoint'] as String?) ?? '',
              mirrorEndpoint: m.containsKey('mirrorEndpoint')
                  ? (m['mirrorEndpoint'] as String?) ?? ''
                  : null,
            );
            // ENG-03 流边界：端点变更热重建捕获链 = 新流。
            if (handle != null) lib?.streamBoundary?.call(handle);
          }
          break;
        case 'vbmode':
          if (m['on'] as bool) {
            bridgeDeathGate.reset('vm'); // 显式指令：死亡限速重新布防
            stopOtherBridges('vm');
            startVbBridge();
          } else {
            stopVbBridge();
          }
          break;
        case 'asiomode':
          if (m['on'] as bool) {
            bridgeDeathGate.reset('asio');
            // 三桥互斥由 stopOtherBridges 统一收口（主 isolate 的 setAudioMode
            // 已保证一次只选一个模式，这里防御性再压一遍）。
            stopOtherBridges('asio');
            if ((m['flavor'] as String?) == 'virtual') {
              // S4 虚拟形态 = 控制模式（方案 D1）：不自开自家驱
              // 动会话（去假会话）——本地链全停，参数块发布 +
              // 遥测读者即全部通道；残留的 Client 会话先收掉。
              // 对账重发（asioActive 恒假）会重复命中本分支：
              // 已在控制模式时只重发参数块，不重建读者。
              asioMuted = m['muted'] == true;
              if (!asioControlMode) {
                if (bridgeManager.isActive('asio')) stopAsioBridge();
                asioControlMode = true;
                asioPublisher.active = true;
                asioTelemetry.start(send);
                dbgLog('asiomode: virtual control mode on');
              }
              asioPublisher.flushAll();
            } else {
              if (asioControlMode) {
                asioControlMode = false;
                asioPublisher.active = false;
                asioTelemetry.stop();
              }
              startAsioBridge(
                driver: (m['driver'] as String?) ?? '',
                bufSize: (m['bufSize'] as num?)?.toInt() ?? 0,
                outPair: (m['outPair'] as num?)?.toInt() ?? 0,
                channels:
                    (m['channels'] as num?)?.toInt() ??
                    asioChannelsFromSource(),
              );
            }
          } else {
            if (asioControlMode) {
              // 离开 ASIO 模式前先解静音再撤发布：驱动不留在
              // mute 态（App 已无控制台可解，r61 验收修复）。
              asioMuted = false;
              asioPublisher.flushAll();
              asioControlMode = false;
              asioPublisher.active = false;
              asioTelemetry.stop();
            }
            stopAsioBridge();
          }
          break;
        case 'asiorestart':
          // 控制模式下无会话可重启：参数块全量重发即可。
          if (asioControlMode) {
            asioPublisher.flushAll();
            break;
          }
          // 驱动/缓冲/声道数变更：热切换（stop → start 新参数）。
          bridgeDeathGate.reset('asio');
          if (!bridgeManager.isActive('asio')) break;
          stopAsioBridge();
          startAsioBridge(
            driver: (m['driver'] as String?) ?? '',
            bufSize: (m['bufSize'] as num?)?.toInt() ?? 0,
            outPair: (m['outPair'] as num?)?.toInt() ?? 0,
            channels:
                (m['channels'] as num?)?.toInt() ?? asioChannelsFromSource(),
          );
          break;
        case 'asioendpointseq':
          // W7：输出端点变更 → 参数块 reserved1[0] 递增，驱动泵在块
          // 边界重开汇（读注册表取新端点）。虚拟形态专属；Client 形态
          // 端点由桥 start 参数决定，bump 自动空操作。
          asioPublisher.bumpEndpointSeq();
          break;
        case 'asioRequestSeq':
          // 虚拟档位请求代号 → reserved1[1]，驱动 init 时捕获。
          asioPublisher.setRequestSeq((m['requestSeq'] as num).toInt());
          break;
        case 'asiodetect':
          detectAsioDrivers();
          break;
        case 'vaiomode':
          if (m['on'] as bool) {
            bridgeDeathGate.reset('vaio');
            stopOtherBridges('vaio');
            startVaioBridge(
              outputEndpointSubstr: (m['outputEndpoint'] as String?) ?? '',
              monitorMirror: (m['monitorMirror'] as bool?) ?? false,
              outputVaio: (m['outputVaio'] as bool?) ?? false,
            );
          } else {
            stopVaioBridge();
          }
          break;
        case 'vaiorestart':
          bridgeDeathGate.reset('vaio');
          if (!bridgeManager.isActive('vaio')) break;
          stopVaioBridge();
          startVaioBridge(
            outputEndpointSubstr: (m['outputEndpoint'] as String?) ?? '',
            monitorMirror: (m['monitorMirror'] as bool?) ?? false,
            outputVaio: (m['outputVaio'] as bool?) ?? false,
          );
          break;
        case 'vaiodetect':
          detectVaio();
          break;
        case 'bypass':
          unawaited(handleBypass(m));
          break;
        case 'apopublish':
          // 进 sysapo / 附加后全量重发参数块（镜像即全量真相）。
          apoPublisher.flushAll();
          // Part I Q2：插件发布者同点激活并同步镜像（身份+开关）。
          apoPluginPublisher.active = true;
          syncApoPlugins();
          maybeCollectApoOrphans();
          break;
        case 'apotelemetry':
          // sysapo 生效期间读 APO 回传块并合成 viz 事件。
          // endpointId（第四十一轮）：跟随的选中端点（全 id）；
          // 缺席/空 = 旧全局块。切换目标不重启读者定时器。
          if (m['on'] == true) {
            final target = m['endpointId']?.toString() ?? '';
            apoPublisher.endpointId = target;
            apoTelemetry.setTarget(target);
            apoTelemetry.start(
              send,
              transitFileErrorOf: () => apoPublisher.transitFileError,
              transitFileFailedOf: apoPublisher.hasTransitError,
            );
            apoPluginPublisher.active = true;
            syncApoPlugins();
          } else {
            apoTelemetry.stop();
            apoPluginPublisher.active = false;
            // 离开 sysapo：停止参数块映射重试（幂等；块可能还在，
            // 但不该为未激活的发布目标持续空转）。
            apoPublisher.cancelRetry();
          }
          break;
        case 'apotarget':
          // 仅切换 telemetry 跟随端点（读者已在运行）。
          apoPublisher.endpointId = m['endpointId']?.toString() ?? '';
          apoTelemetry.setTarget(apoPublisher.endpointId);
          break;
        case 'chcap':
          // 第四十二轮 S1：状态层告知当前输出路径声道能力
          // （sysapo 选中端点的 mix 声道数）；能力变化重派生效
          // 声道数（自动回退/回升）。
          updateCapabilityCh((m['ch'] as num?)?.toInt() ?? 8);
          // 能力重派可能改了工作宽：Linux virtual sink 同步跟随。
          linuxModes.onEngineChannelsChanged();
          // 输出流宽同步跟随（2026-12-09，同 setParam 路径）。
          followPulseOutputWidth();
          break;
        case 'enginevalues':
          {
            // 引擎生效值回读（第三十五轮）：本机引擎 + 当前桥引擎
            // 经 get_param 回读声道模式/铺满，面板展示引擎真实
            // 生效值（非设置镜像）；未建/未开的段缺席，状态层显
            // 「—」。APO 行走 telemetry v6，不经此路。
            final resp = <String, dynamic>{'evt': 'enginevalues'};
            final libNow = lib;
            if (libNow != null && handle != null) {
              final mode = AuraDspLib.getInt(libNow, handle, 'channels.mode');
              final fill = AuraDspLib.getInt(
                libNow,
                handle,
                'channels.upmix_fill',
              );
              resp['local'] = {
                'mode': mode == -999999 ? -1 : mode,
                'fill': fill == -999999 ? -1 : fill,
                'rate': requestedRate,
              };
            }
            final ab = bridgeManager.active;
            final bst = ab?.status();
            if (ab != null && bst != null && bst['running'] == true) {
              resp['bridge'] = {
                'mode': ab.getIntParam('channels.mode') ?? -1,
                'fill': ab.getIntParam('channels.upmix_fill') ?? -1,
                'rate': (bst['sr'] as num?)?.toInt() ?? 0,
                'ch': (bst['outCh'] as num?)?.toInt() ?? 0,
              };
            }
            send(resp);
          }
          break;
        case 'apoPluginReload':
          {
            // Part I Q3：故障槽点击重试——发布器推进 loadGen，
            // APO worker 据此重载该槽（结果经 telemetry 回传）。
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            apoPluginPublisher.forceReload(slot);
            break;
          }
        case 'apoHarvestState':
          {
            // Part I Q3/D3：影子链状态收获——影子 savePreset 到
            // 本进程临时文件，读回字节经发布器进插件块状态区
            // （取代 Q2 的 base64 命令口径：全程不出 isolate）。
            // 三动作引擎（2026-11-12）：auto=true 为自动应用轮
            // 询——发布走去重（无变化不落块、不推进 stateGen），
            // 回执 changed 标注本轮是否真的发布；手动（立即应
            // 用/关窗收获）仍强制发布。
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final auto = m['auto'] == true;
            final l = lib;
            final h = handle;
            var ok = false;
            var tooLarge = false;
            var changed = false;
            if (l != null && h != null && apoPluginPublisher.active) {
              try {
                final tmp = File(
                  '${Directory.systemTemp.path}'
                  '/auradsp_apo_harvest_$slot.bin',
                );
                final rc = AuraDspLib.pluginSlotSavePresetWrap(
                  l,
                  h,
                  slot,
                  tmp.path,
                );
                if (rc == 1 && tmp.existsSync()) {
                  final bytes = tmp.readAsBytesSync();
                  tooLarge = bytes.length > kApoPluginStateBytes;
                  if (!tooLarge) {
                    if (auto) {
                      changed = apoPluginPublisher.publishSlotStateIfChanged(
                        slot,
                        bytes,
                      );
                      ok = true;
                    } else {
                      ok = apoPluginPublisher.publishSlotState(slot, bytes);
                      changed = ok;
                    }
                  }
                }
              } catch (e) {
                dbgLog('apo harvest failed slot=$slot: $e');
              }
            }
            send({
              'evt': 'apoPluginStateResult',
              'slot': slot,
              'ok': ok,
              'tooLarge': tooLarge,
              'changed': changed,
              'auto': auto,
            });
            break;
          }
        case 'apoSnapshotBaseline':
          {
            // 三动作引擎：编辑器打开时快照基线（恢复动作用）。
            // 与收获同导管（savePreset→字节），只存发布器内存。
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final l = lib;
            final h = handle;
            var ok = false;
            if (l != null && h != null && apoPluginPublisher.active) {
              try {
                final tmp = File(
                  '${Directory.systemTemp.path}'
                  '/auradsp_apo_baseline_$slot.bin',
                );
                final rc = AuraDspLib.pluginSlotSavePresetWrap(
                  l,
                  h,
                  slot,
                  tmp.path,
                );
                if (rc == 1 && tmp.existsSync()) {
                  final bytes = tmp.readAsBytesSync();
                  if (bytes.length <= kApoPluginStateBytes) {
                    apoPluginPublisher.setBaseline(slot, bytes);
                    ok = true;
                  }
                }
              } catch (e) {
                dbgLog('apo baseline snapshot failed slot=$slot: $e');
              }
            }
            send({'evt': 'apoBaselineResult', 'slot': slot, 'ok': ok});
            break;
          }
        case 'apoRestoreBaseline':
          {
            // 三动作引擎：恢复到编辑器打开时的状态——基线字节
            // 写临时文件经 loadPreset 灌回影子（编辑器参数随之
            // 复原），同时强制发布到 APO（听感即刻复原）。无基
            // 线（快照失败/插件已换）时明确回失败，不静默。
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final l = lib;
            final h = handle;
            var ok = false;
            var noBaseline = false;
            if (l != null && h != null && apoPluginPublisher.active) {
              final baseline = apoPluginPublisher.baselineOf(slot);
              if (baseline == null) {
                noBaseline = true;
              } else {
                try {
                  final tmp = File(
                    '${Directory.systemTemp.path}'
                    '/auradsp_apo_baseline_$slot.bin',
                  );
                  tmp.writeAsBytesSync(baseline, flush: true);
                  final rc = AuraDspLib.pluginSlotLoadPresetWrap(
                    l,
                    h,
                    slot,
                    tmp.path,
                  );
                  if (rc == 1) {
                    ok = apoPluginPublisher.publishSlotState(slot, baseline);
                  }
                } catch (e) {
                  dbgLog('apo baseline restore failed slot=$slot: $e');
                }
              }
            }
            send({
              'evt': 'apoRestoreResult',
              'slot': slot,
              'ok': ok,
              'noBaseline': noBaseline,
            });
            break;
          }
        case 'source51':
          // 0=混缩（默认） 1=直通；桥注入（试音）恒走 fold stereo，本旗只管本地渲染。
          passthrough51 = (m['value'] as int) != 0;
          break;
        case 'setBusMask':
          vbBusMask = (m['mask'] as int) & 0xFF;
          if (bridgeManager.isActive('vm') && vb != null) {
            vb!.setBusMask(vbBusMask);
          }
          break;
        case 'setPluginGroupMask':
          // 按路插件处理掩码（bit g = 组 g 总线吃插件链）。
          vbPluginGroupMask = (m['mask'] as int) & 0xFF;
          if (bridgeManager.isActive('vm') && vb != null) {
            try {
              vb!.pluginGroupEnable(vbPluginGroupMask);
            } catch (e) {
              dbgLog('plugin-group enable failed (old bridge dll?): $e');
            }
          }
          break;
        case 'setPluginAutoProtect':
          // Z12 超预算自动保护开关（桥关闭时立即恢复用户掩码）。
          vbAutoProtect = (m['on'] as bool?) ?? true;
          if (bridgeManager.isActive('vm') && vb != null) {
            try {
              vb!.pluginAutoProtect(vbAutoProtect ? 1 : 0);
            } catch (e) {
              dbgLog('auto-protect set failed (old bridge dll?): $e');
            }
          }
          break;
        case 'pluginScan':
          {
            if (lib != null && handle != null) {
              final dirs = (m['dirs'] as List?)
                  ?.map((e) => e.toString())
                  .toList();
              final dir = (m['dir'] as String?) ?? '';
              final deep = (m['deep'] as bool?) ?? false;
              // 2026-10-28：dirs 非 null = 调用方显式给出目录集（可能为空）。
              // 空表用 ';' 作「显式空」哨兵：引擎按 ';' 拆分得到零个有效
              // 路径 → 不再回落默认目录（否则全取消勾选仍会扫出插件）。
              final scanDir = dirs != null
                  ? (dirs.isEmpty ? ';' : dirs.join(';'))
                  : dir;
              // C2：分块扫描是异步的——本 case 在同步消息循环里（不能 await），
              // 故以 fire-and-forget 启动，扫描在事件循环里与音频泵交替推进，
              // 进度与完成都以事件回传（对外契约与同步路径一致）。
              // APP1-01：扫描单飞 + 在途登记（destroy 前排空）。
              if (!handleLifetime.tryAcquireScan()) {
                dbgLog('plugin: scan rejected (already scanning/closing)');
                send({
                  'evt': 'pluginScanned',
                  'count': 0,
                  'json': '[]',
                  'aborted': true,
                });
                break;
              }
              final scanLib = lib;
              final scanHandle = handle;
              unawaited(
                handleLifetime
                    .track(
                      () => _scanChunked(
                        lib: scanLib,
                        handle: scanHandle,
                        dir: scanDir,
                        deep: deep,
                        send: send,
                      ),
                    )
                    .whenComplete(handleLifetime.releaseScan),
              );
            }
            break;
          }
        case 'pluginGetAll':
          {
            if (lib != null && handle != null) {
              final allJson = AuraDspLib.pluginGetAllJson(lib, handle);
              send({'evt': 'pluginList', 'json': allJson});
            }
            break;
          }
        // 全面复审 S6（ENG-5)：单槽旧命令 pluginLoad/pluginUnload/
        // pluginSetBypass/pluginGetStatus/pluginSlotGetInsertStage/
        // probeComponentLatency 已删——全仓零发送方（多槽命令族
        // pluginSlot* 与延迟测定 componentLatency 直查路径为现行
        // 口径）；事件侧 pluginLoaded 等兼容 shim 在 state_events 的
        // 兼容 case 保留，无害（2026-12-17 复核订正旧注释指向）。
        case 'pluginSetPdc':
          {
            if (lib != null && handle != null) {
              final pdcVal = m['pdc'] as bool;
              final rc = AuraDspLib.pluginSetPdcWrap(lib, handle, pdcVal);
              send({'evt': 'pluginPdc', 'pdc': pdcVal, 'rc': rc});
            }
            break;
          }
        case 'pluginSlotLoad':
          {
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            // APP1-02：预检期间被 unload/新 load/shutdown 作废。
            if (m['_loadStale'] == true || handleLifetime.closing) {
              dbgLog('plugin: load slot $slot dropped (stale generation)');
              send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': false});
              break;
            }
            final path = m['path'] as String;
            final id = (m['id'] as String?) ?? '';
            /* P1/P2（2026-12-07 修正）：挂载前预检必须在**两条**加载路径上都跑。
             *
             * 旧实现只在本地引擎分支里调 probePluginPath，而桥路径（ASIO /
             * VB 虚拟设备，`pb != null`）在上面直接 load + break——预检被
             * 整个绕过。业主配的是 `asioFlavor=virtual`，所以一包多插件
             * 永远不会展开，列表在挂载后毫无变化。
             *
             * 这里把预检提到分支之前：它是只读查询（外部宿主、不建实例、
             * 不占槽），与加载路径无关，失败也只降级不阻断。结果经
             * pluginProbeExpanded 事件推给 UI，展开与「按第一个加载」共用
             * 同一个 id 选择规则。 */
            final l = lib;
            final h = handle;
            /* skipProbe（2026-12-10）：预检超时后用户在基础选择框里选「仍要
             * 尝试加载」时，UI 以同 slot/path/id 重发本命令并带 skipProbe=true，
             * 此时不再预检、直接走原加载——否则会再次超时形成死循环。预检结果
             * 也无需再消费（展开信息由首次超时事件里没有，可接受：装载优先）。 */
            final skipProbe = m['skipProbe'] == true;
            // 预检结果优先消费 listen 入口在 worker isolate 预跑的那份；
            // 没有预跑结果（引擎未就绪等）才回落同步预检。
            final probe = skipProbe
                ? (ok: true, plugins: const <dynamic>[], err: '')
                : (m['_probeOk'] is bool)
                ? (
                    ok: m['_probeOk'] as bool,
                    plugins:
                        (m['_probePlugins'] as List?)?.cast<dynamic>() ??
                        const <dynamic>[],
                    err: (m['_probeErr'] as String?) ?? '',
                  )
                : (l != null && h != null)
                ? probePluginPath(l, h, path)
                : (
                    ok: false,
                    plugins: const <dynamic>[],
                    err: 'host-unavailable',
                  );
            var loadId = id;
            if (probe.ok && probe.plugins.isNotEmpty) {
              if (loadId.isEmpty) {
                final first = probe.plugins.first;
                if (first is Map) {
                  loadId = (first['id'] as String?) ?? '';
                }
              }
              send({
                'evt': 'pluginProbeExpanded',
                'slot': slot,
                'path': path,
                'plugins': probe.plugins,
                // 本次实际要加载的那一条（请求 id 或包内第一条）。状态层据此
                // 把插槽元数据同步成包内条目——否则插槽里仍是快扫的文件级
                // 条目，与展开后的新条目 path 同、id 不同，列表显不出「已挂载」。
                'loadedId': loadId,
              });
            } else if (!probe.ok && probe.err == 'host-crashed') {
              // 宿主崩了：本次加载必须中止，并让状态层登记隔离名单。
              // 桥路径也一样——崩溃归因比「先出声」更重要。
              pluginMirror[slot] = PluginSlotCfg();
              slotLoadInFlight.remove(slot);
              send({
                'evt': 'pluginProbeCrashed',
                'slot': slot,
                'path': path,
                'id': loadId,
                'err': probe.err,
                'exitCode': 0,
              });
              send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': false});
              break;
            } else if (!probe.ok && probe.err == 'probe-timeout') {
              // 预检超时（宿主仍存活、插件 3s 内没回元数据，多因卡在
              // LoadInitialize/实例化）：**不**自动继续、**不**登记崩溃隔离。
              // 2026-12-10 裁定：弹基础 UI 选择框让用户决定。这里发事件中止
              // 本次加载并清忙态；用户选「仍要尝试」后 UI 以 skipProbe=true
              // 重发 pluginSlotLoad 直接加载，选「取消」则什么都不做。
              pluginMirror[slot] = PluginSlotCfg();
              slotLoadInFlight.remove(slot);
              send({
                'evt': 'pluginProbeTimeout',
                'slot': slot,
                'path': path,
                'id': loadId,
                'err': probe.err,
              });
              send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': false});
              break;
            } else if (!probe.ok) {
              dbgLog('probe: ${probe.err} -> continue original load');
            }

            final pb = activePluginBridge();
            if (pb != null) {
              // 桥引擎才是当前音频路径：同步加载（RT 在原生线程，不受阻）。
              send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': true});
              final rc = pb.load(slot, path, id: loadId);
              if (rc == 1) {
                final stage = pb.getInsertStage(slot);
                final bypass = pb.getBypass(slot);
                pluginMirror[slot]
                  ..loaded = true
                  ..path = path
                  // 与本地加载分支同口径：空 id 时记录预检实际选中的条目，
                  // 否则桥重建/切回本地会按空 id 重新选择。
                  ..id = loadId
                  ..bypass = bypass
                  ..stage = stage;
                send({
                  'evt': 'pluginSlotLoaded',
                  'slot': slot,
                  'path': path,
                  'rc': rc,
                  'status': pb.getStatus(slot),
                  'stage': stage,
                  'busy': false,
                });
              } else {
                pluginMirror[slot] = PluginSlotCfg();
                send({
                  'evt': 'pluginSlotLoaded',
                  'slot': slot,
                  'path': path,
                  'rc': rc,
                  'status': pb.getStatus(slot),
                  'stage': 3,
                  'busy': false,
                });
              }
              send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': false});
              break;
            }
            if (l != null && h != null) {
              slotLoadInFlight.add(slot);
              unawaited(
                handleLifetime.track(() async {
                // N1 异步中转（2026-11-23 用户裁定）：APO 激活时，
                // 插件文件先异步中转再开始影子加载——复制全程落在
                // 槽位忙态（加载动画）窗口内，且不冻结事件循环。
                // 中转失败 = 本次加载失败（fail-closed，与宿主围栏
                // 同口径）：沿用插件槽位终态事件并携带明确原因，镜像
                // 保持空，绝不下发原始路径。
                if (apoPluginPublisher.active) {
                    final transit = await apoPluginPublisher
                        .preparePluginTransit(path);
                  if (transit.path == null) {
                    pluginMirror[slot] = PluginSlotCfg();
                    slotLoadInFlight.remove(slot);
                      send({
                        'evt': 'pluginSlotBusy',
                        'slot': slot,
                        'busy': true,
                      });
                    send({
                      'evt': 'pluginSlotLoaded',
                      'slot': slot,
                      'path': path,
                      'rc': 0,
                        'status': AuraDspLib.pluginSlotGetStatusJson(
                          l,
                          h,
                          slot,
                        ),
                      'errorMessage': transit.errorMessage,
                      'stage': 3,
                      'busy': false,
                    });
                    send({
                      'evt': 'pluginSlotBusy',
                      'slot': slot,
                      'busy': false,
                    });
                    return;
                  }
                }
                // 预检已在本 case 开头完成（两条加载路径共用，见上），
                // 这里只消费它的结果：loadId 已按「请求 id → 包内第一条」
                // 的规则定好，展开事件也已发出。
                  final rc = await _slotLoadAsync(
                    l,
                    h,
                    slot,
                    path,
                    loadId,
                    send,
                  );
                if (rc == 1) {
                  pluginMirror[slot]
                    ..loaded = true
                    ..path = path
                    ..id = loadId
                    ..bypass = AuraDspLib.pluginSlotGetBypassWrap(l, h, slot)
                    ..stage = AuraDspLib.pluginSlotGetInsertStageWrap(
                      l,
                      h,
                      slot,
                    );
                } else if (rc == -1) {
                  // APP1-54 被拒不清镜像（同 syncPluginMirrorToLocal）
                } else {
                  pluginMirror[slot] = PluginSlotCfg();
                }
                // P-041：补发在途窗口内暂存的 bypass（会话回放时序）。
                final pendingBypass = slotPendingBypass.remove(slot);
                slotLoadInFlight.remove(slot);
                if (rc == 1 && pendingBypass != null) {
                  final brc = AuraDspLib.pluginSlotSetBypassWrap(
                    l,
                    h,
                    slot,
                    pendingBypass,
                  );
                  if (brc == 1) pluginMirror[slot].bypass = pendingBypass;
                  send({
                    'evt': 'pluginSlotBypass',
                    'slot': slot,
                    'bypass': pendingBypass,
                    'rc': brc,
                    'status': AuraDspLib.pluginSlotGetStatusJson(l, h, slot),
                  });
                }
                // F2：同 pluginLoad——槽位加载后回读 PDC 引擎真值。
                try {
                  send({
                    'evt': 'pluginPdcSync',
                    'pdc': AuraDspLib.pluginGetPdcWrap(l, h),
                  });
                } catch (e) {
                  dbgLog('plugin: pdc sync read failed: $e');
                }
                }),
              );
            }
            break;
          }
        case 'setEditorQuarantineList':
          {
            // 预设系统数据：把编辑器隔离名单（逗号分隔小写子串）推给引擎，
            // 引擎据此对命中插件跳过 removed()/release()（防关闭崩溃）。
            if (lib != null) {
              final patterns = (m['patterns'] as String?) ?? '';
              final p = patterns.toNativeUtf8();
              try {
                lib.pluginSetEditorQuarantineList(p);
              } finally {
                malloc.free(p);
              }
            }
            break;
          }
        case 'setEditorIsolationList':
          {
            // PLUG-ISO-1：隔离名单（open∪close 并集）推给引擎，命中
            // 插件的编辑器改走子宿主隔离会话。
            if (lib != null) {
              final patterns = (m['patterns'] as String?) ?? '';
              final p = patterns.toNativeUtf8();
              try {
                lib.pluginSetEditorIsolationList(p);
              } finally {
                malloc.free(p);
              }
            }
            break;
          }
        case 'pluginSlotUnload':
          {
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            handleLifetime.invalidateSlot(slot); // APP1-02
            final pb = activePluginBridge();
            if (pb != null) {
              send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': true});
              final rc = pb.unload(slot);
              if (rc == 1) pluginMirror[slot] = PluginSlotCfg();
              send({
                'evt': 'pluginSlotUnloaded',
                'slot': slot,
                'rc': rc,
                'status': pb.getStatus(slot),
                'busy': false,
              });
              send({'evt': 'pluginSlotBusy', 'slot': slot, 'busy': false});
              break;
            }
            final l = lib;
            final h = handle;
            if (l != null && h != null) {
              // P-041：卸载作废在途加载的暂存 bypass（槽已不存在）。
              slotPendingBypass.remove(slot);
              unawaited(
                handleLifetime
                    .track(() => _slotUnloadAsync(l, h, slot, send))
                    .then((rc) {
                  if (rc == 1) pluginMirror[slot] = PluginSlotCfg();
                }),
              );
            }
            break;
          }
        case 'pluginSlotSetBypass':
          {
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final bypassVal = m['bypass'] as bool;
            final pb = activePluginBridge();
            if (pb != null) {
              final rc = pb.setBypass(slot, bypassVal);
              if (rc == 1) pluginMirror[slot].bypass = bypassVal;
              send({
                'evt': 'pluginSlotBypass',
                'slot': slot,
                'bypass': bypassVal,
                'rc': rc,
                'status': pb.getStatus(slot),
              });
              break;
            }
            if (lib != null && handle != null) {
              // P-041：load 在途窗口内暂存（commit 挂载旁路会覆盖透传值）。
              if (slotLoadInFlight.contains(slot)) {
                slotPendingBypass[slot] = bypassVal;
                send({
                  'evt': 'pluginSlotBypass',
                  'slot': slot,
                  'bypass': bypassVal,
                  'rc': 1,
                });
                break;
              }
              final rc = AuraDspLib.pluginSlotSetBypassWrap(
                lib,
                handle,
                slot,
                bypassVal,
              );
              if (rc == 1) pluginMirror[slot].bypass = bypassVal;
              final statusJson = AuraDspLib.pluginSlotGetStatusJson(
                lib,
                handle,
                slot,
              );
              send({
                'evt': 'pluginSlotBypass',
                'slot': slot,
                'bypass': bypassVal,
                'rc': rc,
                'status': statusJson,
              });
            }
            break;
          }
        case 'pluginSlotGetStatus':
          {
            // Part I Q2：sysapo 激活时状态轮询顺带把插件镜像
            // diff 同步进插件块（发布者未激活时为空操作）。
            syncApoPlugins();
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final pb = activePluginBridge();
            if (pb != null) {
              // P1-1 路由锁定轮询兜底：任一组编辑器开着即视为打开
              // （用户直接点插件自带关闭按钮也能解锁）。
              var editorOpen = false;
              for (var g = 0; g < 8 && !editorOpen; g++) {
                if (pb.isEditorOpen(slot, group: g)) editorOpen = true;
              }
              send({
                'evt': 'pluginSlotStatus',
                'slot': slot,
                'status': pb.getStatus(slot),
                'stage': pb.getInsertStage(slot),
                'editorOpen': editorOpen,
              });
              break;
            }
            if (lib != null && handle != null) {
              final statusJson = AuraDspLib.pluginSlotGetStatusJson(
                lib,
                handle,
                slot,
              );
              final stage = AuraDspLib.pluginSlotGetInsertStageWrap(
                lib,
                handle,
                slot,
              );
              send({
                'evt': 'pluginSlotStatus',
                'slot': slot,
                'status': statusJson,
                'stage': stage,
                'editorOpen': AuraDspLib.pluginSlotIsEditorOpenWrap(
                  lib,
                  handle,
                  slot,
                ),
              });
            }
            break;
          }
        case 'pluginSlotShowEditor':
          {
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final title = (m['title'] as String?) ?? '';
            // v2：VB 多总线按路打开编辑器（group>=0 才有效；其余模式 -1）
            final group = (m['group'] as num?)?.toInt() ?? -1;
            final pb = activePluginBridge();
            if (pb != null) {
              send({
                'evt': 'pluginSlotEditorResult',
                'slot': slot,
                'action': 'show',
                'rc': pb.showEditor(slot, group: group, title: title),
              });
              break;
            }
            if (lib != null && handle != null) {
              // 离线程（2026-12-09 ③）：编辑器创建是数百 ms 级同步调用，
              // 在事件循环上跑会冻住音频泵。结果事件在 worker 完成时回发。
              final hAddr = handle.address;
              unawaited(
                handleLifetime
                    .track(
                      () => _pluginFfiOffThread({
                  'op': 'showEditor',
                  'handle': hAddr,
                  'slot': slot,
                  'title': title,
                      }),
                    )
                    .then(
                  (r) => send({
                    'evt': 'pluginSlotEditorResult',
                    'slot': slot,
                    'action': 'show',
                    'rc': (r['rc'] as int?) ?? 0,
                  }),
                  onError: (Object e) {
                    dbgLog('plugin: showEditor offthread failed: $e');
                    send({
                      'evt': 'pluginSlotEditorResult',
                      'slot': slot,
                      'action': 'show',
                      'rc': 0,
                    });
                  },
                ),
              );
            }
            break;
          }
        case 'pluginSlotCloseEditor':
          {
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final group = (m['group'] as num?)?.toInt() ?? -1;
            final pb = activePluginBridge();
            if (pb != null) {
              send({
                'evt': 'pluginSlotEditorResult',
                'slot': slot,
                'action': 'close',
                'rc': pb.closeEditor(slot, group: group),
              });
              break;
            }
            if (lib != null && handle != null) {
              // 离线程（2026-12-09 ③）：同 showEditor，关闭走 worker。
              final hAddr = handle.address;
              unawaited(
                handleLifetime
                    .track(
                      () => _pluginFfiOffThread({
                  'op': 'closeEditor',
                  'handle': hAddr,
                  'slot': slot,
                      }),
                    )
                    .then(
                  (r) => send({
                    'evt': 'pluginSlotEditorResult',
                    'slot': slot,
                    'action': 'close',
                    'rc': (r['rc'] as int?) ?? 0,
                  }),
                  onError: (Object e) {
                    dbgLog('plugin: closeEditor offthread failed: $e');
                    send({
                      'evt': 'pluginSlotEditorResult',
                      'slot': slot,
                      'action': 'close',
                      'rc': 0,
                    });
                  },
                ),
              );
            }
            break;
          }
        case 'pluginSlotSetInsertStage':
          {
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final stage = (m['stage'] as num).toInt();
            final pb = activePluginBridge();
            if (pb != null) {
              final rc = pb.setInsertStage(slot, stage);
              if (rc == 1) pluginMirror[slot].stage = stage;
              send({
                'evt': 'pluginSlotInsertStage',
                'slot': slot,
                'stage': stage,
                'rc': rc,
              });
              break;
            }
            if (lib != null && handle != null) {
              final rc = AuraDspLib.pluginSlotSetInsertStageWrap(
                lib,
                handle,
                slot,
                stage,
              );
              if (rc == 1) pluginMirror[slot].stage = stage;
              send({
                'evt': 'pluginSlotInsertStage',
                'slot': slot,
                'stage': stage,
                'rc': rc,
              });
            }
            break;
          }
        case 'pluginSlotSetChannels':
          {
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final mask = (m['mask'] as num).toInt();
            // P1-3 per-group Ch：group>=0 只发该组（VB 具体路）；
            // -1 非 VB 单引擎 / VB 遗留 -1 路（见下方 A1 注释）。
            final group = (m['group'] as num?)?.toInt() ?? -1;
            final pb = activePluginBridge();
            if (pb != null) {
              // A1（2026-10-22 审查）：VB 多组桥下 group<0 不是合法路
              // （v3.3 已撤「全部」）。旧实现回落 pb.setChannels
              // （vb_plugin_slot_set_channels = 全组扇出）——与 save 侧
              // eng[0] 单发不对称，重挂时未编辑路被污染。新桥统一「单组 0」
              // 语义；老桥（无 _g 导出）保持原回落。
              int rc;
              if (group >= 0) {
                rc = pb.setChannelsG(slot, group, mask);
              } else if (pb.hasSetChannelsG) {
                rc = pb.setChannelsG(slot, 0, mask);
              } else {
                rc = pb.setChannels(slot, mask);
              }
              if (rc == 1) pluginMirror[slot].channels = mask;
              send({
                'evt': 'pluginSlotChannels',
                'slot': slot,
                'mask': mask,
                'group': group, // A4：回执携带路由，Dart 按路归位
                'rc': rc,
              });
              break;
            }
            if (lib != null && handle != null) {
              final rc = AuraDspLib.pluginSlotSetChannelsWrap(
                lib,
                handle,
                slot,
                mask,
              );
              if (rc == 1) pluginMirror[slot].channels = mask;
              send({
                'evt': 'pluginSlotChannels',
                'slot': slot,
                'mask': mask,
                'group': group,
                'rc': rc,
              });
            }
            break;
          }
        case 'pluginSlotSavePresetG':
          {
            // P2-1 A/B 预设落盘（per-group；group<0 = 非 VB 单引擎 / VB
            // 遗留 -1 路——A1 修复后新桥下单组 0 语义）。
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final group = (m['group'] as num?)?.toInt() ?? -1;
            final path = m['path'] as String;
            final pb = activePluginBridge();
            if (pb != null) {
              // A1（2026-10-22 审查）：save 侧 pb.savePreset 仅 eng[0]
              // （vb_plugin_slot_save_preset），load 侧 pb.loadPreset 却
              // 全组扇出（vb_plugin_slot_load_preset）——不对称使重挂/模式
              // 切换后未编辑路由被 eng[0] 状态污染。新桥统一「单组 0」。
              int rc;
              if (group >= 0) {
                rc = pb.savePresetG(slot, group, path);
              } else if (pb.hasSavePresetG) {
                // F-5：save 侧按自身能力探测（中间态桥：只有 save_g 时
                // 也走单组 0，不再整族回落 eng[0] 单发）。
                rc = pb.savePresetG(slot, 0, path);
              } else {
                rc = pb.savePreset(slot, path);
              }
              send({
                'evt': 'pluginSlotPresetSaved',
                'slot': slot,
                'path': path,
                'rc': rc,
              });
              break;
            }
            if (lib != null && handle != null) {
              // 离线程（2026-12-09 ③）：状态抓取慢时不冻音频泵。
              final hAddr = handle.address;
              unawaited(
                handleLifetime
                    .track(
                      () => _pluginFfiOffThread({
                  'op': 'savePreset',
                  'handle': hAddr,
                  'slot': slot,
                  'path': path,
                      }),
                    )
                    .then(
                  (r) => send({
                    'evt': 'pluginSlotPresetSaved',
                    'slot': slot,
                    'path': path,
                    'rc': (r['rc'] as int?) ?? 0,
                  }),
                  onError: (Object e) {
                    dbgLog('plugin: savePreset offthread failed: $e');
                    send({
                      'evt': 'pluginSlotPresetSaved',
                      'slot': slot,
                      'path': path,
                      'rc': 0,
                    });
                  },
                ),
              );
            }
            break;
          }
        case 'pluginSlotLoadPresetG':
          {
            // P2-1 A/B 预设激活/继承应用（per-group；group<0 走 A1 单组 0）。
            final slot = (m['slot'] as num?)?.toInt() ?? 0;
            final group = (m['group'] as num?)?.toInt() ?? -1;
            final path = m['path'] as String;
            final pb = activePluginBridge();
            if (pb != null) {
              // A1：与 save 侧对称——新桥 group<0 = 单组 0（不再全组扇出），
              // 杜绝 eng[0] 状态污染未编辑路由；老桥保持原回落。
              int rc;
              if (group >= 0) {
                rc = pb.loadPresetG(slot, group, path);
              } else if (pb.hasLoadPresetG) {
                // F-5：load 侧按自身能力探测（独立于 save_g）。
                rc = pb.loadPresetG(slot, 0, path);
              } else {
                rc = pb.loadPreset(slot, path);
              }
              send({
                'evt': 'pluginSlotPresetLoaded',
                'slot': slot,
                'path': path,
                'rc': rc,
                'status': pb.getStatus(slot),
              });
              break;
            }
            if (lib != null && handle != null) {
              // 离线程（2026-12-09 ③）：状态应用+回读都走 worker。
              final hAddr = handle.address;
              unawaited(
                handleLifetime
                    .track(
                      () => _pluginFfiOffThread({
                  'op': 'loadPreset',
                  'handle': hAddr,
                  'slot': slot,
                  'path': path,
                      }),
                    )
                    .then(
                  (r) => send({
                    'evt': 'pluginSlotPresetLoaded',
                    'slot': slot,
                    'path': path,
                    'rc': (r['rc'] as int?) ?? 0,
                    'status': (r['status'] as String?) ?? '{}',
                  }),
                  onError: (Object e) {
                    dbgLog('plugin: loadPreset offthread failed: $e');
                    send({
                      'evt': 'pluginSlotPresetLoaded',
                      'slot': slot,
                      'path': path,
                      'rc': 0,
                      'status': '{}',
                    });
                  },
                ),
              );
            }
            break;
          }
        case 'setVizGeneration':
          vizGeneration = (m['value'] as num?)?.toInt() ?? vizGeneration;
          break;
        case 'setVizSuspended':
          vizSuspended = (m['value'] as bool?) ?? false;
          break;
        case 'streamBoundary':
          // ENG-03 流边界（state 侧收口下发）：桥/APO 模式与设备
          // 变更等无 isolate 内嵌调用点的路径经此清本地 handle
          // 粘滞；capture/linux/source 已在各自命令内嵌调用，
          // state 侧不再重复发（分工见 state _sendStreamBoundary）。
          if (handle != null) lib?.streamBoundary?.call(handle);
          break;
        case 'shutdown':
          handleLifetime.beginClosing(); // APP1-01/02
          running = false;
          break;
      }
    } catch (e) {
      send({'evt': 'error', 'msg': e.toString()});
    }
  });
  send({'evt': 'isoReady', 'port': fromMain.sendPort});

  /* ---- 引擎 + WASAPI 初始化 ---- */
  // WASAPI 输出是"可选的"：默认端点被独占/幽灵时不再红屏，降级就绪——引擎照跑
  // （参数/viz/插件全活），VB/ASIO 桥完全不受影响；进程内试音在用户修好设备
  // 后点"重试"（= _restartIsolate）恢复。fatal 只留给 DLL 缺失/引擎建不出。
  try {
    lib = AuraDspLib.load();
    dbgLog('engine dll loaded');
    String? audioOutError;
    String? localBackendState;
    if (PlatformProfile.supportsLocalDevice) {
      try {
        audioOut = createAudioOut(
          linuxBackend: _cfgStr(cfg, 'linuxAudioBackend', 'pulse'),
          alsaDevice: _cfgStr(cfg, 'alsaOutputDevice', ''),
          linuxSink: _cfgStr(cfg, 'linuxOutputSink', ''),
          // 2026-12-08：Linux 输出流按状态层能力宽协商。此前恒 2，
          // 7.1 文件被当立体声设备折掉、只有前两声道有电平。
          requestedChannels: _cfgInt(cfg, 'channelsCapability', 0),
        )?..init(requestedSampleRate: requestedRate > 0 ? requestedRate : null);
      } catch (e) {
        audioOut = null;
        audioOutError = e.toString();
        dbgLog('WASAPI unavailable, degraded ready: $audioOutError');
      }
      if (audioOut == null && audioOutError == null) {
        // 桌面端创建本地输出失败但引擎可用：走降级就绪。
        audioOutError = 'local audio out unavailable on this platform';
        dbgLog('local audio out unsupported, degraded ready');
      }
    } else {
      // Android Batch 1：本机输出服务尚未接入（M-A2/M-A3），独立以本地
      // DSP 核心就绪而不报错 `'WASAPI unavailable'`。
      localBackendState = 'pending-platform-service';
      dbgLog(
        'local device output skipped on ${PlatformProfile.os} (engine-only ready)',
      );
    }
    // 无输出设备时按请求速率建引擎（有设备则跟设备协商值）。
    // initOut 别名：audioOut 自 W2 起会被控制器回调赋值（闭包
    // 写捕获使字段的类型提升失效），本段判定走别名。
    final initOut = audioOut;
    // Android 的采样率由捕获侧定死 48 kHz（MediaProjection 的系统混音面只有
    // 这一档靠得住）：引擎必须按同一个率建，否则抓 48k 喂 44.1k/96k 引擎
    // 会整体变调变速。用户配的 sampleRate 在无本地设备的平台没有意义。
    final engineRate = PlatformProfile.supportsAppAudioCapture
        ? kAndroidCaptureRate.toDouble()
        : (initOut != null
              ? initOut.sampleRate.toDouble()
              : (requestedRate > 0
                    ? requestedRate.toDouble()
                    : kFallbackSampleRate.toDouble()));
    engineRateHz = engineRate;
    handle = lib.create(engineRate, maxBlockFrames);
    dbgLog(
      'auradsp_create rate=$engineRate '
      'maxBlock=$maxBlockFrames '
      'handle=${handle == nullptr ? "NULL" : "ok"}',
    );
    if (handle == nullptr) throw StateError('auradsp_create returned null');
    engineChCount = 2; // 新 handle 默认 2（与新引擎状态一致）
    // APP1-20 修法二：编译 worker 与 1A 队列（首次编译懒启动 isolate）。
    liveprogWorker = LiveprogCompileWorker(
      enginePath: AuraDspLib.loadedPath ?? '',
      handleAddress: handle.address,
    );
    liveprogQueue = LiveprogCompileQueue(
      run: (request) => handleLifetime.track(
        () => liveprogWorker!.compile(request),
      ),
      onResult: handleLiveprogCompileResult,
    );
    controlWorker = AudioControlWorker(
      enginePath: AuraDspLib.loadedPath ?? '',
      handleAddress: handle.address,
    );
    // FileGate 资源上限来自 config（此前引擎写死 256MiB / 16M 帧）
    AuraDspLib.setValue(
      lib,
      handle,
      'gate.maxIrSeconds',
      isFloat: true,
      value: maxIrSeconds,
    );
    AuraDspLib.setValue(
      lib,
      handle,
      'gate.maxFileMb',
      isFloat: true,
      value: maxFileMb,
    );
    if (vizFftSize != kVizFftSizeDefault) {
      AuraDspLib.setValue(
        lib,
        handle,
        'viz.fftSize',
        isFloat: false,
        value: vizFftSize.toDouble(),
      );
    }
    /* D4-a：Start 失败既不能静默（用户以为有声），也不能升级成 fatal
     * （引擎/桥本来还能用）——走既有的 audioOutError 降级通道。 */
    try {
      audioOut?.start();
    } catch (e) {
      audioOutError ??= 'wasapi-start: $e';
      dbgLog('AudioOut start failed, degraded ready: $e');
    }
    if (initOut != null && initOut.started) {
      // 后端名取运行时类型（WasapiOut / PulseAudioOut）：旧文案在 Linux
      // 也写 WASAPI，S5c 改为平台中立（字段名 audioOut 是历史命名，
      // 类型实为 AudioOut 抽象，不在本阶段改名）。
      dbgLog(
        'AudioOut started (${audioOut.runtimeType}), latency=${lib.getLatencyMs(handle)}ms',
      );
    }
    send({
      'evt': 'ready',
      'abi': lib.abi(),
      'version': lib.version().toDartString(),
      // 无输出设备时 deviceRate=0，UI 据此展示降级态而非红屏。
      'deviceRate': audioOut?.sampleRate ?? 0,
      'deviceCh': audioOut?.channels ?? 0,
      'bufferFrames': audioOut?.bufferFrames ?? 0,
      'latencyMs': lib.getLatencyMs(handle),
      // 引擎分组件单源表（A 路线）；UI 卡片直接读，不再用脉冲探针。
      'componentLatencyMs': readEngineComponentLatencies(lib, handle),
      // Android 捕获用（M-A3）：引擎地址借给 Kotlin 泵，参数/生命周期仍在本侧。
      // 指针只是整数，跨 isolate 传值不会影响所有权。
      'handle': handle.address,
      'engineRate': engineRateHz,
    });
    if (audioOutError != null) {
      send({'evt': 'wasapiError', 'msg': audioOutError});
    } else if (localBackendState != null) {
      send({'evt': 'localBackendState', 'state': localBackendState});
    }
    final initialPluginStatus = AuraDspLib.pluginGetStatusJson(lib, handle);
    send({'evt': 'pluginStatus', 'status': initialPluginStatus});
  } catch (e) {
    send({'evt': 'fatal', 'msg': e.toString()});
    return;
  }

  /* ---- 渲染循环（shared 轮询推） ---- */
  final maxBlock = maxBlockFrames; // 必须 ≤ auradsp_create 的 max_block_frames 契约
  final srcPtr = malloc<Float>(maxBlock * 2);
  final srcBuf = srcPtr.asTypedList(maxBlock * 2);
  final outPtrEng = malloc<Float>(maxBlock * 2);
  final engOut = outPtrEng.asTypedList(maxBlock * 2);
  // B2b/直通共用 Nch scratch（native，复用：fillRaw/引擎输入 ≤ maxBlock*8）：
  // inBufEng 既是直通源（写设备）也是多声道引擎的输入；outBufEng 收引擎
  // frames*ch 输出（binaural 时 ch0/1 有值，其余置零；矩阵/离散为 Nch）。
  final inPtrEng = malloc<Float>(maxBlock * 8);
  final inBufEng = inPtrEng.asTypedList(maxBlock * 8);
  final outPtrEng8 = malloc<Float>(maxBlock * 8);
  final outBufEng = outPtrEng8.asTypedList(maxBlock * 8);
  final vizBuf = malloc<VizFrame>(8); // 持久化复用，零运行时堆分配
  final pcmBufEng = malloc<Float>(512 * 2); // [W2] PCM tap 拉取缓冲
  var pcmReadUsable = true; // 旧引擎无 auradsp_pcm_read 时首访抛错后关停
  var lastPumpErrAt = 0;
  // 泵连续失败计数（细审 R-B 2 后为通用计数：任何泵轮异常
  // 都累计、仅成功轮清零；旧口径只认 WASAPI 死亡码两码并
  // 对其余异常清零，交替错误下 latch 永不触发。阈值 400 轮
  // 的由来：端点被占（0x8889000a = AUDCLNT_E_DEVICE_IN_USE，
  // 典型是 VB 以独占/KS 方式开着同一设备）时旧 client 在独占释放前永好不了，
  // 必须等对端释放后重建链路）。
  // 连续 ~2s（400 轮）即上报一次（latch，不反复刷）；model 侧重启 isolate。
  var audioOutErrRounds = 0;
  // 第五轮 S2：端点失效（0x88890004）恢复状态——失效时刻、已试
  // 次数、下次可试时刻。窗口内（kOutReinitWindowMs）泵错误被
  // 原地重建路径吸收；超窗回落上方通用死亡计数。成功轮清零。
  var outInvalidSince = 0;
  var outReinitAttempts = 0;
  var outReinitNextAt = 0;
  var pumpRounds = 0;
  var procRounds = 0;
  // 批 I（2026-12-24）：WASAPI 泵卡顿诊断埋点——只测量不修复。
  // 每 10s 落一行 dbgLog（auradsp_debug_iso.log）并经 wasapiPerf 事件
  // 送主 isolate → DebugTrace perf/wasapi.stats → ui_perf_report.py。
  final wasapiPerf = WasapiPumpStats();
  final wasapiPerfClock = Stopwatch()..start();
  AudioOut? wasapiPerfOut;
  int lastWasapiPerfLogUs = 0;
  // 桥 viz 断流守卫（三桥共用：同一时刻只有一个后端出声）：桥引擎停产（VB
  // 退出/暂停无声/组 idle）时 vizRead 持续 null，之前是什么都不发，UI 永冻在
  // 最后一帧。超 1.5s 无新帧：补一帧全零让频谱/电平回落（只补一次）。
  int bridgeStaleSince = 0;
  bool bridgeStaleSent = false;
  void sendStaleViz(String backend, int now) {
    if (vizSuspended) return;
    send({
      'evt': 'viz',
      'backend': backend,
      'spectrum': List<double>.filled(lastSpectrumLen, 0.0),
      'eqIn': List<double>.filled(lastSpectrumLen, 0.0),
      'l': -90.0,
      'r': -90.0,
      'stageL': List<double>.filled(lastStageLen, -90.0),
      'stageR': List<double>.filled(lastStageLen, -90.0),
      // [Phase B] 断流补帧：per-channel 一并回落（stereo 兜底 2 柱）
      'chCount': 2,
      'chLevels': List<double>.filled(2, -90.0),
      'stageCh': List<double>.filled(kVizStageTelemetry * 2, -90.0),
      'ts': now,
      'seq': -2,
    });
  }

  Future<void> pump() async {
    dbgLog('pump loop start');
    // Android 无 Root 捕获的 viz 拉取（M-A3）。
    //
    // 本地渲染循环在 audioOut == null 时会直接 continue（音频由原生捕获泵
    // 驱动，Dart 侧不得再调 process，否则同一 handle 出现第二个写者），
    // 但 viz 帧正是引擎在 Kotlin 线程处理时产出的——不在这里拉，界面就
    // 永远 -∞，用户会以为「授权成功但抓不到声音」。
    // 最近一次成功拉到捕获端 viz 帧的新鲜度；捕获泵每 20ms 一轮而真帧
    // 30fps 才来一颗，把"本轮没拉"当"没有音频"会让 idle 补帧在真帧间隙
    // 反复发出、把显示面刷回地板（2026-12-03 ACE6T 真机实报：电平恒
    // -∞、效果器/可视化页全黑，而引擎侧 viz 帧一直在流）。
    final captureVizFresh = CaptureVizFreshness();
    bool pumpCaptureViz() {
      if (vizSuspended) return false;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (lastViz != null && now - lastViz! < vizIntervalMs) {
        // 节流窗口：不重复拉，但沿用最近一颗真帧的新鲜度。
        return captureVizFresh.isFresh(now);
      }
      lastViz = now;
      final n = lib!.vizRead(handle!, vizBuf, 8);
      if (n <= 0) return captureVizFresh.isFresh(now);
      captureVizFresh.markOk(now);
      final fr = (vizBuf + (n - 1)).ref;
      vizCount++;
      idleGate.markFrameArrived();
      final sp = fr.spectrumToList();
      final stageL = fr.stageLevelsLToList();
      if (vizCount <= 5 || vizCount % 100 == 0) {
        dbgLog(
          'capture viz#$vizCount seq=${fr.seq} '
          'l=${fr.levelLDbfs.toStringAsFixed(1)} '
          'r=${fr.levelRDbfs.toStringAsFixed(1)}',
        );
      }
      send({
        'evt': 'viz',
        'backend': 'local',
        'spectrum': sp,
        'eqIn': fr.eqInSpectrumToList(),
        'pcm': const <double>[],
        'pcmSource': null,
        'l': fr.levelLDbfs,
        'r': fr.levelRDbfs,
        'stageL': stageL,
        'stageR': fr.stageLevelsRToList(),
        'inputInL': fr.inputLevelInL,
        'inputInR': fr.inputLevelInR,
        'inputOutL': fr.inputLevelOutL,
        'inputOutR': fr.inputLevelOutR,
        'chCount': fr.channelCount,
        'chLevels': fr.channelLevelsToList(),
        'stageCh': fr.stageChLevelsTelemetry(),
        'ts': fr.timestampMs,
        'seq': fr.seq,
      });
      return true;
    }

    while (running) {
      /* 自适应轮询间隔（2026-10-29）：
       *   · 桥模式（VB/ASIO/VAIO）→ 10ms：泵只拉 viz(vizIntervalMs 节流)+状态；
       *     桥上报 gated=1（静音门控生效）→ 50ms：无音频工作，仅保状态；
       *   · 无音源/无设备 → 20ms：不产生音频工作，只等命令与状态。 */
      final int pumpDelayMs;
      if (bridgeManager.active != null) {
        pumpDelayMs = bridgeGated ? 50 : 10;
      } else if (audioOut != null && source != null) {
        pumpDelayMs = 5;
      } else {
        pumpDelayMs = 20;
      }
      await Future<void>.delayed(Duration(milliseconds: pumpDelayMs));
      pumpRounds++;
      // 捕获端点格式跟随：引擎速率/声道变化才触发，500ms 节流。
      {
        final nowSync = DateTime.now().millisecondsSinceEpoch;
        if (nowSync - lastVaioSyncCheckMs >= 500) {
          lastVaioSyncCheckMs = nowSync;
          final l = lib;
          final h = handle;
          if (l != null && h != null) {
            final out = audioOut;
            final localActive = out?.started == true;
            final bridgeActive = bridgeManager.isActive('vaio');
            final freshVaioStatus =
                bridgeActive &&
                vaioBridgeRateAtMs > 0 &&
                nowSync - vaioBridgeRateAtMs <= 5000;
            final rate = vaioSyncRate(
              localOutputActive: bridgeManager.active == null && localActive,
              localOutputRate: localActive ? out!.sampleRate : 0,
              bridgeRingRate: freshVaioStatus ? vaioBridgeRingRate : 0,
              bridgeOutputRate: freshVaioStatus ? vaioBridgeOutputRate : 0,
            );
            int? effectiveCh = bridgeActive ? null : engineChCount;
            if (bridgeActive) {
              // VAIO 原生自动/手动档位都直接决定桥引擎宽度，优先用心跳
              // 真值；本地 handle 的影子值不代表桥内 countMode 决议。
              // 单独用于格式同步，不污染离开桥后的本地 engineChCount。
              if (freshVaioStatus &&
                  (vaioBridgeEngineCh == 2 ||
                      vaioBridgeEngineCh == 4 ||
                      vaioBridgeEngineCh == 6 ||
                      vaioBridgeEngineCh == 8)) {
                effectiveCh = vaioBridgeEngineCh;
              }
            } else {
            try {
                final actualCh = AuraDspLib.getInt(l, h, 'channels.count');
                if (actualCh == 2 ||
                    actualCh == 4 ||
                    actualCh == 6 ||
                    actualCh == 8) {
                  engineChCount = actualCh;
                  effectiveCh = actualCh;
                }
            } catch (e, st) {
                // 读取失败保留最近已知实际宽度；不把 getInt 的负数错误码
                // 当作多声道，也不盲目退回 2ch。
              swallowThrottled(e, st, 'vaio-sync');
            }
            }
            // 0=矩阵、1=离散都按实际工作 count 决定捕获端点 2/8；
            // 矩阵 count>2 同样需要 8ch，离散多声道不得降成 2ch。
            final syncCh = vaioCaptureChannels(effectiveCh);
            final syncRate = rate == null ? null : vaioCaptureRate(rate);
            if (syncRate != null &&
                syncCh != null &&
                vaioSync.shouldAttempt(
                  nowMs: nowSync,
                  rate: syncRate,
                  channels: syncCh,
                )) {
              dbgLog(
                'vaio sync start: rate=$syncRate (actual=${rate ?? 0}) '
                'ch=$syncCh',
              );
              var rc = -98;
              try {
                rc = AuraVaioBridge.syncFormatsDirect(syncRate, syncCh);
                dbgLog('vaio sync done: rate=$syncRate ch=$syncCh rc=$rc');
              } catch (e, st) {
                swallowThrottled(e, st, 'vaio-sync');
              }
              if (rc == 0) {
                vaioSync.onSuccess(rate: syncRate, channels: syncCh);
              } else {
                // -1 暂无端点/-2 设置失败/-98 加载失败都不提交快照；
                // 有界指数退避后重试，避免每 500ms 刷 COM/日志。
                vaioSync.onFailure(
                  nowMs: nowSync,
                  rate: syncRate,
                  channels: syncCh,
                );
              }
            }
          }
        }
      }
      // 桥模式：WASAPI 泵暂停（设备已 stop），可视化与状态走当前后端。
      // P1：三桥共用一段（互斥保证只有一个 active）；P4：gated 时降载。
      // VAIO 启动失败自愈重试（第四十七轮 S4）：失败时桥不在
      // active 记账内，下方桥段不会跑——重试只能挂在桥段之
      // 外、泵循环恒在处。
      if (vaioRetryPending &&
          DateTime.now().millisecondsSinceEpoch >= vaioRetryAt) {
        vaioRetryPending = false;
        // 第二道防线（2026-12-02 真机定罪）：捕获链或其它桥在跑
        // 说明用户已经不在 VAIO 模式（登记未及清的残余路径）——
        // 取消重试，绝不触发 startVaioBridge 拆掉现管线。
        if (windowsCapture.active || bridgeManager.active != null) {
          dbgLog('vaiomode: retry cancelled - another pipeline is active');
        } else {
          dbgLog('vaiomode: retrying start (self-heal after failure)');
          startVaioBridge(
            outputEndpointSubstr: vaioRetryEndpoint,
            monitorMirror: vaioRetryMirror,
            outputVaio: vaioRetryOutputVaio,
            automaticRetry: true,
          );
        }
      }
      final brc = bridgeManager.active;
      if (brc != null) {
        final backend = bridgeManager.activeId ?? '?';
        final vizBackend = backend == 'vm' ? 'vb' : backend;
        try {
          final now = DateTime.now().millisecondsSinceEpoch;
          if (!vizSuspended &&
              (lastViz == null || now - lastViz! >= vizIntervalMs)) {
            lastViz = now;
            final v = brc.vizRead();
            if (v != null) {
              bridgeStaleSince = 0;
              bridgeStaleSent = false;
              v['backend'] = vizBackend;
              // [可视化统一] VB 多总线：viz 帧只来自"最热的一组"，
              // 逐声道电平必须跨组取最大才能显示"系统全声道"——
              // 否则主页只有当前最热总线的 FL/FR 有声，其余声道要
              // 等到那条总线超过现任 2 倍（+6 dB）才换擂（用户实测
              // 的"几乎不显示/延迟显示"）。原生侧已把各组合并成
              // dBFS，这里只做长度归一与标记；无该能力的桥返回
              // null，保持原帧语义，绝不补零冒充。
              final mergedPeaks = brc.vizChannelPeaks();
              // 替代静音帧（整桥门控/冻结补帧）不合并：此时引擎的
              // ch_out_peak 是门控前的旧值，合并会把"已清零"重新点亮。
              // 判据 = 桥的替代帧标记：SilentVizEmitter 合成帧的 seq 带
              // kSyntheticVizSeqTag 高位（0xF000...）。旧判据只看所选帧
              // 的频谱+L/R（frameSilent），VB 节目走另一总线组时所选帧
              // 常年静音、合并数据带真环绕信号也被整段丢弃（2026-12-02
              // 真机定罪：380 行中 101 行误杀），环绕声道永不点亮——
              // 甲案改判标记，真实帧哪怕全静音也照常合并。
              final frameSynthetic =
                  (((v['seq'] as num?)?.toInt() ?? 0) & 0xF000000000000000) !=
                  0;
              if (mergedPeaks != null &&
                  mergedPeaks.isNotEmpty &&
                  !frameSynthetic) {
                final levels = List<double>.filled(8, -120.0);
                final rawLevels =
                    (v['chLevels'] as List?)?.cast<num>() ?? const <num>[];
                for (var i = 0; i < rawLevels.length && i < 8; i++) {
                  levels[i] = rawLevels[i].toDouble();
                }
                for (var i = 0; i < mergedPeaks.length && i < 8; i++) {
                  if (mergedPeaks[i] > levels[i]) levels[i] = mergedPeaks[i];
                }
                var width = (v['chCount'] as num?)?.toInt() ?? 0;
                if (mergedPeaks.length > width) width = mergedPeaks.length;
                v['chLevels'] = levels;
                v['chCount'] = width;
                v['vizMerge'] = 1;
              }
              // [W5 ASIO PCM tap] Client 形态下引擎在 DAW 进程内，桥是
              // 唯一 PCM 来源：按 viz 节奏拉最近 512 帧处理后立体声。
              // 桥无导出/无新帧（GATED 或旁路）时不给 pcm 键——状态层
              // 保持清空并回落程序化渲染，绝不补零冒充处理后音频。
              if (backend == 'asio') {
                final got = brc.pcmRead(pcmBufEng, 512);
                if (got > 0) {
                  v['pcmSource'] = 'engine';
                  v['pcm'] = List<double>.of(pcmBufEng.asTypedList(got * 2));
                }
              }
              send({'evt': 'viz', ...v});
              // 第四十五轮 S1：桥 viz 声道**不再**喂钳制器——r44 S1
              // 的喂入把能力绑在流几何回声上（VAIO ringCh 空闲=2、
              // 随播放内容变），形成只能降不能升的棘轮死锁（宾机
              // 实证：VAIO 切 7.1 回 2.0、5.1 后回不去 7.1）。能力
              // 改由设备事实供（状态侧分模式计算经 chcap 下发 /
              // ASIO 预置 / 本地泵 devCh），viz 回归纯显示用途。
              if (!bridgeVizOkLogged) {
                bridgeVizOkLogged = true;
                dbgLog('$backend: viz flowing l=${v['l']} r=${v['r']}');
              }
            } else {
              if (!bridgeVizNullLogged) {
                // 首个空 viz 记一笔（桥 handle 未就绪或对端静默的早期信号）。
                bridgeVizNullLogged = true;
                dbgLog('$backend: first null viz');
              }
              if (bridgeStaleSince == 0) bridgeStaleSince = now;
              if (!bridgeStaleSent && now - bridgeStaleSince > 1500) {
                bridgeStaleSent = true;
                sendStaleViz(vizBackend, now);
              }
            }
            // 启动 5s 后仍无回调帧：看同周期 status 的 frames/handles/switches。
            if (!bridgeNoCbLogged && now - bridgeStatusAt > 5000) {
              bridgeNoCbLogged = true;
              dbgLog('$backend: t+5s ${brc.status()}');
            }
          }
          // status 轮询：平时 1s；gated 时每轮都读（50ms 泵），信号回来当轮
          // 即回落 10ms（P4）。
          if (bridgeGated || now - bridgeStatusPollAt >= 1000) {
            bridgeStatusPollAt = now;
            // 压限器桥内真值回读（诊断）：comp.enable 为 int；gr.comp 是
            // float，getIntParam 返回其位型，这里按 float32 还原。
            if (now - compDbgAt >= 5000) {
              compDbgAt = now;
              final en = brc.getIntParam('comp.enable');
              final grBits = brc.getIntParam('gr.comp');
              double? gr;
              if (grBits != null) {
                gr = Float32List.view(
                  Int32List.fromList(<int>[grBits]).buffer,
                )[0];
              }
              dbgLog('$backend: comp.enable=$en gr=${gr?.toStringAsFixed(2)}');
            }
            final st = brc.status();
            if (st != null) {
              if (backend == 'vaio') {
                vaioBridgeRingRate = (st['ringSr'] as num?)?.toInt() ?? 0;
                vaioBridgeOutputRate = (st['sr'] as num?)?.toInt() ?? 0;
                vaioBridgeEngineCh = (st['channels'] as num?)?.toInt() ?? 0;
                vaioBridgeRateAtMs = now;
              }
              final evt = backend == 'vm'
                  ? 'vbstatus'
                  : (backend == 'asio' ? 'asiostatus' : 'vaiostatus');
              send({
                'evt': evt,
                ...st,
                if (backend == 'asio') 'driverInUse': asioDriverInUse,
                // 全面复审 S2（VAIO-7）：请求值改键名下发，不再覆盖
                // 桥 status 自带的 outputEndpoint（实际落地端点名）；
                // 此前覆盖使自动选择时面板端点行恒空、具名时显示的
                // 也是请求值而非桥核实值。
                if (backend == 'vaio')
                  'requestedEndpoint': vaioOutputEndpointInUse,
                if (backend == 'vaio') 'requestedMirror': vaioMirrorInUse,
              });
              bridgeGated = ((st['gated'] as num?)?.toInt() ?? 0) == 1;
              // 桥文件位置回执（第四十四轮 S4）：随 1s 状态轮询
              // 附送墙钟估算位置，驱动测试页进度条。
              if (bridgeFileData != null) sendSourcePos();
              // VAIO 几何快照（2026-11-09）：格式/声道几何元组变化
              // 时落一行日志——噪声态时用户无需操作，事后从日志尾
              // 即可读出当时的 bits/ringSr/ringCh/outCh/outBits，
              // 对照端点实际格式终裁启动期几何采样嫌疑。
              if (backend == 'vaio') {
                final geo =
                    '${st['bits']}/${st['ringSr']}/${st['ringCh']}'
                    '/${st['sr']}/${st['outCh']}/${st['outBits']}';
                if (geo != lastVaioGeo) {
                  lastVaioGeo = geo;
                  dbgLog(
                    'vaio-geometry: bits/ringSr/ringCh/sr/outCh/outBits = $geo',
                  );
                }
                // S4 白噪取证（第五轮）：桥侧每 start 采集一次的
                // 首块证据（起始游标/原始字节/正位与错位统计），
                // 首见即落盘——复现时从日志直接读判定材料。
                final fx = st['forensics'];
                if (fx is Map) {
                  final fxs =
                      'tw0=${fx['tw0']} cur0=${fx['cur0']} '
                      'size=${fx['dataSize']} align=${fx['align']} '
                      'bits=${fx['bits']} raw=${fx['raw']} '
                      'peak=${fx['peak']} meanAbs=${fx['meanAbs']} '
                      'peakShift=${fx['peakShift']} '
                      'meanAbsShift=${fx['meanAbsShift']} '
                      // 第三十九轮取证：逐声道峰值保持变化即落盘，
                      // 形成逐段时序（旧桥无此三键、恒 null 不误触）。
                      'chInPk=${fx['chInPk']} chOutPk=${fx['chOutPk']} '
                      'engFill=${fx['engFill']} engMode=${fx['engMode']} '
                      'engCount=${fx['engCount']}';
                  if (fxs != lastVaioFx) {
                    lastVaioFx = fxs;
                    dbgLog('vaio-forensics: $fxs');
                  }
                }
              }
              // 桥非计划死亡对账（2026-11-15 无声事件）：管理器记
              // 账在跑而桥自报已停（泵自判死亡）→ 回收重启；计划
              // 内停止同步清账、轮询看不到此态，命中必为非计划。
              if (st['running'] == false) {
                recycleDeadBridge(backend, st);
              }
            }
          }
        } catch (e, st) {
          swallowThrottled(e, st, 'pump-$vizBackend');
        }
        continue;
      }
      if (asioControlMode) {
        // S4 控制模式（方案 D1）：本地链全停——不读源、不处理、
        // 不出声，泵仅维持节拍等命令/模式切换（与 source==null
        // 的空转口径一致，不停 audioOut）。参数与遥测由
        // AsioParamPublisher / AsioTelemetryReader 各自驱动。
        noteIdle(DateTime.now().millisecondsSinceEpoch);
        continue;
      }
      try {
        final w = audioOut;
        if (w == null) {
          // 无输出设备（降级就绪）：引擎照跑、viz 照发，只是不渲染；
          // 界面由 audioOutError 事件展示原因 + 重试。
          // Android 例外：音频由原生捕获泵驱动，process 在 Kotlin 线程上跑，
          // 这里只拉 viz（见 pumpCaptureViz）。空闲判定只看 viz 是否在流：
          // 拉到帧（或 400ms 内拉到过）即"有音频"，不得每轮都 noteIdle——
          // 否则空闲计时永不复位，零帧会在真帧间隙反复发出把显示面
          // 刷回地板（2026-12-03 ACE6T 真机实报的全黑根因）。
          if (PlatformProfile.supportsAppAudioCapture) {
            if (pumpCaptureViz()) {
              idleGate.markActive();
            } else {
              noteIdle(DateTime.now().millisecondsSinceEpoch);
            }
            continue;
          }
          noteIdle(DateTime.now().millisecondsSinceEpoch);
          continue;
        }
        final wasapiStatsOn =
            w.started && (w is WasapiOut || w is MirrorAudioOut);
        if (!w.started) {
          // 停播后重新开始视为新一段统计（避免把停播间隔算成饿死）。
          wasapiPerfOut = null;
        } else if (wasapiStatsOn && !identical(w, wasapiPerfOut)) {
          wasapiPerf.reset();
          wasapiPerfOut = w;
        }
        final padding = w.currentPadding();
        final avail = w.bufferFrames - padding;
        if (wasapiStatsOn) {
          wasapiPerf.onPoll(
            nowUs: wasapiPerfClock.elapsedMicroseconds,
            padding: padding,
            bufferFrames: w.bufferFrames,
            hasSource: source != null,
          );
        }
        if (avail <= 0 || source == null) {
          noteIdle(DateTime.now().millisecondsSinceEpoch);
          continue;
        }
        idleGate.markActive();
        final frames = math.min(avail, maxBlock);
        if (pumpRounds <= 30 || pumpRounds % 2000 == 0) {
          dbgLog(
            'pump#$pumpRounds padding=$padding avail=$avail frames=$frames '
            'src=${source.runtimeType} bypass=$bypass',
          );
        }

        if (source != null) {
          // 文件暂停（第四十四轮 S4）：填静音、游标冻结；引擎
          // 与 viz 照常跑（暂停态电平归零即诚实呈现）。
          final srcPaused = filePaused && source is FileSource;
          if (srcPaused) {
            srcBuf.fillRange(0, frames * 2, 0);
          } else {
            source!.fill(srcBuf, frames, w.sampleRate);
          }
          if (source is FileSource && !srcPaused) {
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (nowMs - lastSourcePosSentAt >= 250) {
              lastSourcePosSentAt = nowMs;
              sendSourcePos();
            }
          }
          if (frames > maxBlock) {
            dbgLog('GUARD: frames=$frames > maxBlock=$maxBlock!');
          }
          final devCh = w.channels;
          // 第四十二轮 S1：本地输出设备声道能力喂给钳制器（手动
          // 模式下引擎声道数自动回退到设备能力内，变化才重派）。
          // 2026-12-09 修订：PulseAudioOut 的流宽是自选值（随引擎
          // 宽跟随重开），把它回喂能力会形成自锁——旧流宽盖回新
          // 能力（LNX-REV-01 已在重开路径定过此病，7.1 走带实测
          // 输出流被钳死 6ch）。只有真实设备事实（WASAPI 协商宽 /
          // ALSA 硬件接受宽）才喂钳制器；Pulse 的能力由状态层
          // chcap（显式选定 sink）或缺省不钳提供。
          if (w is! PulseAudioOut) updateCapabilityCh(devCh);
          final fs = source is FileSource ? source as FileSource : null;
          final rawMulti = source is RawMultichannelSource
              ? (source as RawMultichannelSource)
              : null;
          // 5.1 直通判定（本地渲染 only）：raw 就绪 + 用户开直通 +
          // 设备声道兜得住；任一不满足回落 fold。引擎照常跑 fold 版供 viz。
          final rawSrc =
              (fs != null &&
                  fs.raw != null &&
                  fs.rawCh > 2 &&
                  passthrough51 &&
                  devCh >= fs.rawCh)
              ? fs
              : null;
          // B2b：多声道入引擎（非直通/非旁路）——把真实 Nch 送入引擎多声道
          // 路径，替代 Dart 预折叠；输出 ch0/1 即（binaural）立体声或矩阵
          // L/R。引擎 channels.count 未成功对齐时回落 fold（防输入解释错位）。
          var engineMulti = false;
          if (!bypass) {
            procRounds++;
            final cm = paramMirror[ParamId.channelsMode]?.value.toInt() ?? 0;
            final countMode =
                paramMirror[ParamId.channelsCountMode]?.value.toInt() ?? 0;
            final binauralOn =
                (paramMirror[ParamId.spatialEnable]?.value ?? 0) != 0 &&
                (paramMirror[ParamId.spatialBinaural]?.value ?? 0) != 0 &&
                (paramMirror[ParamId.spatialOutput]?.value.toInt() ?? 0) != 2;
            if (countMode == 0 && source is! WindowsCaptureSource) {
              // 自动模式：跟随输入源与设备声道数动态调整引擎 channels.count
              // （仅本地文件源；捕获源在自动档走状态层下发的统一
              // 生效值 eff——与手动同路，见下方分支，2026-12-03
              // user 裁定：泵自选宽与状态层 min/显示脱节）
              final want = rawMulti == null
                  ? 2
                  : localEngineChannels(
                      hasRaw: rawMulti.hasRaw,
                      rawCh: rawMulti.rawCh,
                      passthrough51: passthrough51,
                      bypass: bypass,
                      devCh: devCh,
                      channelsMode: cm,
                      binauralActive: binauralOn,
                    );
              if (rawMulti != null &&
                  want > 2 &&
                  applyEngineChannels(want) == rawMulti.rawCh) {
                if (srcPaused) {
                  inBufEng.fillRange(0, frames * rawMulti.rawCh, 0);
                } else {
                  rawMulti.fillRaw(inBufEng, frames, w.sampleRate);
                }
                lib!.process(handle!, inPtrEng, outPtrEng8, frames);
                engineMulti = true;
                if (procRounds == 1) {
                  dbgLog('first process(multi ch=$want)');
                }
              } else {
                applyEngineChannels(2);
                if (procRounds == 1) {
                  dbgLog('first process: in0=${srcBuf[0]} in1=${srcBuf[1]}');
                }
                lib!.process(handle!, srcPtr, outPtrEng, frames);
                if (procRounds == 1) {
                  dbgLog(
                    'first process done: out0=${engOut[0]} out1=${engOut[1]}',
                  );
                }
              }
            } else {
              // 手动模式：保持 channels.count 不变；原始宽与工作宽不同也必须
              // 先经 engine/channel_map.h 重映射，禁止只铺 FL/FR 后清零。
              if (rawMulti != null &&
                  rawMulti.hasRaw &&
                  rawMulti.rawCh > 0 &&
                  rawMulti.rawCh <= 8) {
                final rawCh = rawMulti.rawCh;
                if (rawCh == engineChCount) {
                  if (srcPaused) {
                    inBufEng.fillRange(0, frames * rawCh, 0);
                  } else {
                    rawMulti.fillRaw(inBufEng, frames, w.sampleRate);
                  }
                } else {
                  // outBufEng 先作 raw scratch；重映射完成后才由 process 覆写。
                  // 全容量视图在初始化时创建，泵内不新建 sublist/view。
                  if (srcPaused) {
                    outBufEng.fillRange(0, frames * rawCh, 0);
                  } else {
                    rawMulti.fillRaw(outBufEng, frames, w.sampleRate);
                  }
                  final rc = lib!.remapChannels(
                    outPtrEng8,
                    rawCh,
                    inPtrEng,
                    engineChCount,
                    frames,
                    cm,
                  );
                  if (rc != 0) {
                    throw StateError(
                      'channel remap failed: rawCh=$rawCh '
                      'engineCh=$engineChCount mode=$cm rc=$rc',
                    );
                  }
                }
                if (engineChCount > 2) {
                  lib!.process(handle!, inPtrEng, outPtrEng8, frames);
                  engineMulti = true;
                } else {
                  lib!.process(handle!, inPtrEng, outPtrEng, frames);
                }
              } else if (engineChCount > 2) {
                final rc = lib!.remapChannels(
                  srcPtr,
                  2,
                  inPtrEng,
                  engineChCount,
                  frames,
                  cm,
                );
                if (rc != 0) {
                  throw StateError(
                    'stereo channel expansion failed: '
                    'engineCh=$engineChCount mode=$cm rc=$rc',
                  );
                }
                lib.process(handle!, inPtrEng, outPtrEng8, frames);
                engineMulti = true;
              } else {
                lib!.process(handle!, srcPtr, outPtrEng, frames);
              }
            }
          }
          if (rawSrc != null) {
            if (srcPaused) {
              inBufEng.fillRange(0, frames * rawSrc.rawCh, 0);
            } else {
              rawSrc.fillRaw(inBufEng, frames, w.sampleRate);
            }
            w.write(inBufEng, frames: frames, srcCh: rawSrc.rawCh);
          } else if (engineMulti) {
            // 引擎输出 Nch：devCh==2 写 L/R；devCh>=N 写全部（环绕监听）。
            w.write(outBufEng, frames: frames, srcCh: engineChCount);
          } else {
            w.write(bypass ? srcBuf : engOut, frames: frames);
          }
          if (wasapiStatsOn) {
            final nowUs = wasapiPerfClock.elapsedMicroseconds;
            wasapiPerf.onWrite(
              nowUs: nowUs,
              frames: frames,
              bufferFrames: w.bufferFrames,
              sampleRate: w.sampleRate,
            );
            if (nowUs - lastWasapiPerfLogUs >= 10000000) {
              lastWasapiPerfLogUs = nowUs;
              dbgLog('wasapi-perf: ${wasapiPerf.summaryLine()}');
              send({'evt': 'wasapiPerf', 'stats': wasapiPerf.snapshot()});
            }
          }

          // 可视化节流拉取：引擎 ~33ms 产一帧（30Hz，仍高于 UI 消费），
          // UI 按 vizFps（默认 20fps）拉取，
          // 一次最多读 8 帧并只取最新（避免队列积压导致画面滞后）
          final now = DateTime.now().millisecondsSinceEpoch;
          if (!vizSuspended &&
              (lastViz == null || now - lastViz! >= vizIntervalMs)) {
            lastViz = now;
            final n = lib!.vizRead(handle!, vizBuf, 8);
            if (n > 0) {
              final fr = (vizBuf + (n - 1)).ref;
              vizCount++;
              idleGate.markFrameArrived();
              final sp = fr.spectrumToList();
              final eqIn = fr.eqInSpectrumToList();
              final stageL = fr.stageLevelsLToList();
              // [W2/W4] projectM 喂入优先取引擎处理后 PCM
              // （auradsp_pcm_read 沿 viz 节奏拉最近 512 帧）；
              // 旧引擎无此导出时回落输入快照（pcmSource='source'）。
              var pcmSource = 'source';
              var pcmSnapshot = srcPaused
                  ? const <double>[]
                  : List<double>.of(srcBuf.take(math.min(frames, 512) * 2));
              if (!srcPaused && pcmReadUsable) {
                try {
                  final got = lib.pcmRead(handle, pcmBufEng, 512);
                  if (got > 0) {
                    pcmSnapshot = List<double>.of(
                      pcmBufEng.asTypedList(got * 2),
                    );
                    pcmSource = 'engine';
                  }
                } catch (e, st) {
                  swallow(e, st);
                  pcmReadUsable = false;
                }
              }
              lastSpectrumLen = sp.length;
              lastStageLen = stageL.length;
              if (vizCount <= 5 || vizCount % 100 == 0) {
                dbgLog(
                  'viz#$vizCount n=$n seq=${fr.seq} '
                  'max=${sp.reduce(math.max).toStringAsFixed(3)} '
                  'l=${fr.levelLDbfs.toStringAsFixed(1)} '
                  'r=${fr.levelRDbfs.toStringAsFixed(1)}',
                );
              }
              send({
                'evt': 'viz',
                'backend': 'local',
                'spectrum': sp,
                'pcmSource': pcmSnapshot.isEmpty ? null : pcmSource,
                'pcm': pcmSnapshot,
                'eqIn': eqIn,
                'l': fr.levelLDbfs,
                'r': fr.levelRDbfs,
                'stageL': stageL,
                'stageR': fr.stageLevelsRToList(),
                'inputInL': fr.inputLevelInL,
                'inputInR': fr.inputLevelInR,
                'inputOutL': fr.inputLevelOutL,
                'inputOutR': fr.inputLevelOutR,
                // [Phase B 多声道电平] per-channel 遥测（按 chCount 裁剪：
                // stereo 时 21×2，MC(8) 时 21×8；GR/预留段恒 -120 由 UI 补齐）
                'chCount': fr.channelCount,
                'chLevels': fr.channelLevelsToList(),
                'stageCh': fr.stageChLevelsTelemetry(),
                'ts': fr.timestampMs,
                'seq': fr.seq,
              });
            }
          }
        }
        audioOutErrRounds = 0; // 成功轮清零（死亡计数只许成功清零，细审 R-B 2）
        outInvalidSince = 0;
        outReinitAttempts = 0;
      } catch (e, st) {
        // 第五轮 S2：端点失效分流——WasapiOut 客户端被端点栈重启
        // 打死（0x88890004）时客户端永不自愈，旧口径只能陪跑
        // 400 轮后整 isolate 重启。现口径：恢复窗口内按退避表原
        // 地重建输出（经捕获控制器的回滚链换入），错误被吸收
        // （不落 PUMP ERROR、不发 error 事件、不计死亡计数）；
        // 超窗则回落下方通用口径。仅 WASAPI 实例适用（Linux
        // 后端错误文案不含 HRESULT，分类天然不命中）。
        if ((audioOut?.supportsInvalidationReinit ?? false) &&
            isDeviceInvalidatedError(e)) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (outInvalidSince == 0) {
            outInvalidSince = nowMs;
            outReinitAttempts = 0;
            outReinitNextAt = nowMs; // 首试立即（端点多半已回来）
            dbgLog('wasapi: output invalidated, entering reinit');
            // 全面复审 S1（ENG-9）：进恢复窗通知 UI 一次（此前
            // 最长约 30s 静默无声而界面仍显正常）。
            send({'evt': 'outRecovering'});
          }
          if (nowMs - outInvalidSince < kOutReinitWindowMs) {
            if (nowMs >= outReinitNextAt) {
              outReinitAttempts++;
              if (windowsCapture.reinitOutput()) {
                dbgLog(
                  'wasapi: out reinit ok '
                  '(attempt $outReinitAttempts)',
                );
                // 全面复审 S1（ENG-9）：恢复成功回 UI 一次。
                send({'evt': 'outRecovered'});
                outInvalidSince = 0;
                outReinitAttempts = 0;
                audioOutErrRounds = 0;
              } else {
                outReinitNextAt = nowMs + outReinitBackoffMs(outReinitAttempts);
              }
            }
            continue;
          }
          // 超窗：保持 outInvalidSince 非零，本轮起走通用计数。
        }
        // 错误节流：同一消息 3s 内只上报一次，防 UI 事件洪泛（5ms 一轮的循环）。
        // 日志文件同口径节流（细审 R-B 2 改全局窗）：旧口径按
        // 消息分别节流，端点死亡若在相邻轮次交替抛两种错误，
        // 每条都算「新消息」逐轮落盘、节流被击穿。现口径为
        // 全局 3s 窗：窗内任何 PUMP ERROR 不再落盘/上报；持
        // 续抛错的当前消息会在窗到期后落下，最终证据不丢。
        final now = DateTime.now().millisecondsSinceEpoch;
        final msg = e.toString();
        if (now - lastPumpErrAt > 3000) {
          lastPumpErrAt = now;
          dbgLog('PUMP ERROR: $msg\n$st');
          send({'evt': 'error', 'msg': msg});
        }
        // 端点死亡计数（细审 R-B 2 + 低 4）：旧逻辑只认死亡
        // 码（0x8889000a 独占 / 0x88890004 失效），其余异常落
        // else 清零——交替错误下计数永不累积、400 轮 latch 永
        // 不触发，与原洪水 bug 同构；且服务停止的 0x8889000f
        // 也不在集合内。现口径：泵轮任何异常都累计、仅成功
        // 轮清零（见 try 末尾）；连续 400 轮抛错即判链死亡走
        // wasapiLost 自愈。Linux 侧同口径并入（DRV-02 的 PA/
        // ALSA 特判并入通用计数：其错误文案不含 HRESULT，
        // 旧特判靠 StateError+后端名匹配，现无需）。
        audioOutErrRounds++;
        if (audioOutErrRounds >= 400) {
          audioOutErrRounds = -1000000; // latch：旧 client 已死，不可能自愈
          dbgLog('PUMP: pump failing 400 rounds, reporting wasapiLost');
          send({'evt': 'wasapiLost'});
        }
      }
    }
    // 批 I：收尾落一次最终诊断快照（只测量不修复）。
    if (wasapiPerf.writes > 0) {
      dbgLog('wasapi-perf(final): ${wasapiPerf.summaryLine()}');
      send({'evt': 'wasapiPerf', 'stats': wasapiPerf.snapshot()});
    }
    // 收尾：DLL 驻留但会话必须停。按 manager 的已加载表逐个停（比三份
    // bool 更可靠：detect-only 实例也覆盖，记账漂移也不会漏停）。
    try {
      for (final b in bridgeManager.loadedBridges) {
        try {
          b.testStop();
        } catch (e, st) {
          swallow(e, st);
        }
        try {
          b.stop();
        } catch (e, st) {
          swallow(e, st);
        }
        bridgeManager.clearActive(b);
      }
      // LNX-REV-03：Linux 模式控制器收尾（拆采集 + 卸载虚拟
      // sink）。此前 dispose 无任何调用点：isolate 停止后
      // auradsp_virtual 模块留驻 PA 服务端成幽灵设备。此处是
      // 优雅停止（重启/关停命令）的必经之路；App 硬退出另由
      // 主 isolate 在 AppModel.dispose 里同名清理兜底。
      if (PlatformProfile.isLinux) {
        try {
          linuxModes.dispose();
        } catch (e, st) {
          swallow(e, st);
        }
      }
      audioOut?.stop();
    } catch (e, st) {
      swallow(e, st);
    } finally {
      // F-01：任何一条桥停止抛异常都不能跳过引擎销毁与缓冲区释放。
      // destroy 自身再套一层 try（桥已死时可能抛），malloc.free 是不抛的，
      // 放在 destroy 之后保证 5 块缓冲一定归还。
      try {
        // APP1-01/02：destroy 前等持句柄在途任务（扫描/预检/编辑器/
        // 预设/槽任务/编译 worker）排空；超时宁可漏句柄，绝不 use-after-free。
        handleLifetime.beginClosing();
        liveprogQueue?.close();
        final drained = await handleLifetime.waitDrained(
          const Duration(seconds: 10),
        );
        if (!drained) {
          dbgLog(
            'shutdown: ${handleLifetime.inFlight} handle task(s) '
            'still in flight; leaking engine handle instead of destroy',
          );
        } else {
          await liveprogWorker?.close();
          await controlWorker?.close();
          if (handle != null) {
            lib?.destroy(handle);
          }
        }
      } catch (e, st) {
        swallow(e, st);
      }
      malloc.free(srcPtr);
      malloc.free(outPtrEng);
      malloc.free(inPtrEng);
      malloc.free(outPtrEng8);
      malloc.free(vizBuf);
      malloc.free(pcmBufEng);
    }
  }

  unawaited(pump());
}
