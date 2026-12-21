part of '../../settings_page.dart';

// ASIO 模式重构 S2（2026-11-20，方案 docs/20-执行/ASIO模式重构
// 方案-2026-11-20.md §2.2/§2.3）：ASIO 范式下 I/O 配置卡的专属
// 面板——Client 与虚拟 ASIO 两形态合一卡呈现，不再拆输入层/
// 输出层（ASIO 是全双工单设备连接，输入/输出之分在此无意义）。
// 控件全部复用既有件：Client 形态 = _AsioClientOutputSubpanel
// （状态行 + 驱动/缓冲/声道对）+ 协商结果行；虚拟形态 =
// _VirtualAsioInputSubpanel + 驱动状态行 + 声道档位行
// （_AsioDriverChannelsRow，与驱动卡共用）。注册/注销/检测动作
// 仍归页面末尾的驱动卡（V-04 口径不变）。S3 起虚拟形态含后端
// 输出端点选择（注册表接线已通）与最小遥测行；参数块与全量
// 遥测（频谱）属 S4。

class _AsioIoPanel extends StatelessWidget {
  final AppModel model;
  const _AsioIoPanel({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final virtual = model.asioFlavor == AudioModes.asioVirtual;
    // 总闸 = 输入/输出两使能的合取（ASIO 链由合成链整体起停，
    // 单侧使能在本范式无独立语义）；拨动同时写两侧。
    final enabled = model.pipelineInputEnabled && model.pipelineOutputEnabled;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(Icons.cable, size: 15, color: p.accent),
                const SizedBox(width: AuraSpace.xs),
                Text(l.paradigmAsio, style: sectionOf(p, color: p.text)),
                const SizedBox(width: AuraSpace.xs),
                InfoBadge(
                    message: virtual ? l.ioAsioGuide : l.tooltipOutputAsioClient),
              ],
            ),
            AuraSwitch(
              // 录制 id（S2 约定 `<分节>.<名字>`）：生成式 UI 测试与回归
              // 用例都靠它定位——页面上「ASIO 模式」文字有两处（范式
              // 选择器 + 本面板标题），按文字找开关不稳。
              key: const ValueKey('settings.asioChain'),
              value: enabled,
              // APP2-90：两枚使能一次落地，不经过「输入开/输出关」的半态。
              onChanged: model.setAsioChainEnabled,
            ),
          ],
        ),
        const SizedBox(height: AuraSpace.sm),
        if (!enabled)
          Container(
            padding: const EdgeInsets.symmetric(
                horizontal: AuraSpace.sm, vertical: AuraSpace.xs + 2),
            decoration: BoxDecoration(
              color: p.panelRaised,
              borderRadius: BorderRadius.circular(AuraRadius.sm),
              border: Border.all(color: p.hairline),
            ),
            child: Row(
              children: [
                Icon(Icons.volume_off_outlined, size: 15, color: p.textDim),
                const SizedBox(width: AuraSpace.xs),
                Expanded(
                  child: Text(
                    l.asioChainDisabledNotice,
                    style: captionOf(p, color: p.textDim),
                  ),
                ),
              ],
            ),
          )
        else if (virtual)
          _AsioVirtualPanel(model: model)
        else
          _AsioClientPanel(model: model),
      ],
    );
  }
}

/// ASIO Client 形态：宿主第三方（或自家）ASIO 驱动——驱动选择、
/// 缓冲档、输出声道对（_AsioClientDriverRow，随子面板内置）+
/// 设备状态行 + 活跃时的协商结果（采样率/缓冲/通道）。
class _AsioClientPanel extends StatelessWidget {
  final AppModel model;
  const _AsioClientPanel({required this.model});

  @override
  Widget build(BuildContext context) {
    // 协商回读（采样率/缓冲/设备声道/传输声道/切换计数）全在
    // _AsioClientDriverRow 的活跃块内（子面板已复用之）——本面
    // 板不再另加回读行（r61 验收修复：曾与驱动行重复显示两处
    // 采样率）。
    return _AsioClientOutputSubpanel(model: model);
  }
}

/// 虚拟 ASIO 形态：本机即 AuraDSP 虚拟 ASIO 驱动——输入流状态、
/// 驱动注册状态、DAW 连接状态（仅活跃时，与驱动卡同口径）与
/// 驱动声道档位（写注册表，DAW 下次创建驱动时读取）。
/// S3 起补：后端输出端点选择（写注册表 RenderEndpoint，驱动汇
/// 消费）与遥测行（DAW 已处理帧 / 汇实际生效端点与格式）。遥测
/// 数据来源（S4 起）：虚拟形态由 isolate 的 AsioTelemetryReader
/// 直读驱动遥测块并合成 asioInfo 的 daw* 字段；桥只在 Client
/// 会话的状态合并中转入同名字段。
class _AsioVirtualPanel extends StatelessWidget {
  final AppModel model;
  const _AsioVirtualPanel({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final endpoints = model.vaioPhysicalEndpoints;
    final curEndpoint = model.config.asioRenderEndpoint;
    // 端点 id → 设备项：大小写不敏感，先 VAIO 探测表再 WASAPI 渲染表。
    // 虚拟 ASIO 的汇端点 id 来自驱动遥测，而名字只能靠本地设备表映射；
    // 严格相等匹配在 id 大小写/前后缀不一致时会失配，退化成裸 GUID。
    AudioDeviceItem? findEp(String id) {
      if (id.isEmpty) return null;
      final t = id.toLowerCase();
      for (final e in endpoints) {
        if (e.id.toLowerCase() == t || e.name.toLowerCase() == t) return e;
      }
      for (final e in model.wasapiDevices) {
        if (e.isRender &&
            (e.id.toLowerCase() == t || e.name.toLowerCase() == t)) {
          return e;
        }
      }
      return null;
    }

    final matched = findEp(curEndpoint);
    final info = model.asioInfo;
    final hasDaw = info.containsKey('dawSeen');
    final dawSeen = hasDaw && info['dawSeen'] == 1;
    final dawLive = hasDaw ? (dawSeen && info['dawActive'] == 1) : model.asioActive;
    final sinkId = (info['dawSinkEndpoint'] as String?) ?? '';
    final sinkEp = findEp(sinkId);
    final sinkRate = (info['dawSinkRate'] as num?)?.toInt() ?? 0;
    final sinkBits = (info['dawSinkBits'] as num?)?.toInt() ?? 0;
    // 名解析兜底链：端点表命中 → 驱动走系统默认时用当前默认渲染端点名
    // → 最后才是 id 尾段（可读性优先，但绝不伪造名字）。
    final fallbackName = (info['dawSinkConfigured'] == 1)
        ? null
        : findEp(model.defaultRenderId)?.friendlyName;
    final sinkName = sinkEp?.friendlyName ??
        fallbackName ??
        (sinkId.length > 18
            ? '…${sinkId.substring(sinkId.length - 18)}'
            : sinkId);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _VirtualAsioInputSubpanel(model: model),
        _InfoRow(
          l.asioDriverStatus,
          model.asioDriverInstalled
              ? l.asioDriverRegistered
              : l.asioDriverNotRegistered,
        ),
        if (dawLive) _InfoRow(l.asioDawStatus, l.asioDawConnected),
        if (hasDaw && dawLive)
          _InfoRow(l.ioProcessedFrames,
              '${formatFrameCount((info['dawFrames'] as num?)?.toInt() ?? 0)} frames'),
        const SizedBox(height: AuraSpace.xs),
        Row(
          children: [
            SizedBox(
              width: context.isCompactWidth ? 72 : 104, // UX-SET-27
              child: Text(l.ioPhysicalOutput,
                  style: labelOf(p, size: 12, color: p.textDim)),
            ),
            Expanded(
              child: AuraDropdown<String>(
                value: curEndpoint,
                items: [
                  DropdownMenuItem<String>(
                    value: '',
                    child: Row(
                      children: [
                        Icon(Icons.auto_mode_rounded,
                            size: 14,
                            color: curEndpoint.isEmpty ? p.accent : p.textDim),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l.asioRenderFollowDefault,
                            style: TextStyle(
                              fontSize: 12,
                              color: curEndpoint.isEmpty ? p.accent : p.text,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (curEndpoint.isNotEmpty && matched == null)
                    DropdownMenuItem<String>(
                      value: curEndpoint,
                      child: Row(
                        children: [
                          Icon(Icons.link_off_rounded,
                              size: 14, color: p.warning),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l.setOfflineSuffix(curEndpoint.length > 18
                                  ? '…${curEndpoint.substring(curEndpoint.length - 18)}'
                                  : curEndpoint),
                              style: TextStyle(
                                fontSize: 12,
                                color: p.warning,
                                fontStyle: FontStyle.italic,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  for (final ep in endpoints)
                    DropdownMenuItem<String>(
                      value: ep.id,
                      child: Row(
                        children: [
                          Icon(
                            _getAudioDeviceIcon(ep.name, isRender: true),
                            size: 14,
                            color: ep.id == curEndpoint ? p.accent : p.textDim,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              ep.friendlyName,
                              style: TextStyle(
                                fontSize: 12,
                                color: ep.id == curEndpoint ? p.accent : p.text,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                hint: endpoints.isEmpty ? l.ioNoPhysicalOutputs : null,
                onChanged: (v) {
                  if (v != null) model.setAsioRenderEndpoint(v);
                },
              ),
            ),
          ],
        ),
        if (hasDaw && dawSeen && sinkId.isNotEmpty)
          _InfoRow(
            l.asioSinkActual,
            '$sinkName'
            '${sinkRate > 0 ? ' · $sinkRate Hz' : ''}'
            '${sinkBits > 0 ? ' / $sinkBits bit' : ''}'
            '${info['dawSinkConfigured'] == 1 ? '' : ' (${l.asioSinkDefaultTag})'}',
          ),
        const SizedBox(height: AuraSpace.xs),
        _AsioDriverChannelsRow(model: model),
        if (model.asioVirtualPendingChannels != null) ...[
          const SizedBox(height: AuraSpace.xs),
          _AsioVirtualPendingRow(model: model),
        ],
      ],
    );
  }
}

/// T5（2026-12-17，owner 裁定 B）：档位已请求、驱动实例尚未确认。
/// 如实显示「待确认」并提供重新检测；不自动回落（sticky 语义不变）。
class _AsioVirtualPendingRow extends StatelessWidget {
  final AppModel model;
  const _AsioVirtualPendingRow({required this.model});

  @override
  Widget build(BuildContext context) {
    final l = l10nOf(context);
    final p = paletteOf(context);
    final ch = model.asioVirtualPendingChannels ?? 0;
    return Row(
      children: [
        Icon(Icons.hourglass_top_rounded, size: 15, color: p.warning),
        const SizedBox(width: AuraSpace.xs),
        Expanded(
          child: Text(
            l.asioVirtualPendingHint(ch),
            style: captionOf(p, color: p.textDim),
          ),
        ),
        const SizedBox(width: AuraSpace.xs),
        AuraChip(
          l.asioVirtualRecheck,
          icon: Icons.refresh_rounded,
          onTap: () {
            // APP-32（2026-12-21）：按实际是否重发提示，不再无条件报「已重发」。
            if (model.recheckAsioVirtualChannels()) {
              model.postNotice(l.asioVirtualRecheckSent,
                  level: NoticeLevel.info);
            }
          },
        ),
      ],
    );
  }
}
