// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';
/* ---- 03 脉冲响应卷积 (Convolver) ---- */

/// IR 文件名（去扩展名）——用于覆盖资源槽标题「脉冲响应 (IR)」，
/// 让用户一眼看到当前加载的是哪个文件。
/// [PATCHED-AuraDSP P-032] 用户要求：加载后显示文件名（无扩展名）。
String _irDisplayName(String? path) {
  if (path == null || path.isEmpty) return '';
  final name = path.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  return (dot > 0 ? name.substring(0, dot) : name).trim();
}

/// 文件资源槽：带边框、标题行与状态位的按钮组。
///
/// 卷积 / VDC 两张卡片此前都是裸 `Wrap` 丢几个 chip，与下方内容既无分组也无
/// 边界，视觉上像「随便扔在那」。这里给它们一个统一的容器，读起来是
/// 「该效果依赖哪个外部文件」这一明确区块。

class _ConvolverCard extends StatelessWidget {
  final AppModel model;
  const _ConvolverCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    return SectionCard(
      index: kEffectCardIndex['convolver'],
      title: l.convTitle,
      // 常规语义：关闭即收起。用户先前明确要求「无文件时保持开关开启、
// 效果内部直通(旁路)，待合格文件加载成功后自动生效」，
// 因此可达性由 state 层的 auto-bypass 解决，而不是靠改这里的折叠判据。
      // D1 曾改成 convEnabled && convReady，导致「打开开关反而收起」的反向手感。
      // 置灰关闭时原值仍可能为 true，折叠判据须并入 blocked（细审 #13）。
      collapsed: model.systemFxCardBlocked('convolver') || !model.convEnabled,
      latencyMs: model.componentLatency('convolver').ms,
      latencyEnabled: model.isSectionEnabled('convolver'),
              latencyMeasured: model.componentLatency('convolver').measured,
              latencyEstimated: model.componentLatency('convolver').estimated,
      latencyMode: model.componentLatency('convolver').mode,
              latencyProbing: model.isProbingLatency('convolver'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('convolver')
          ? () => model.refreshComponentLatency('convolver')
          : null,
      latencyTick: model.getComponentLatencyTick('convolver'),
      trailing: ListenableBuilder(
        listenable: model,
        builder: (_, _) {
          final blocked = model.systemFxCardBlocked('convolver');
          return Opacity(
            opacity: blocked ? 0.35 : 1.0,
            child: AuraSwitch(
              key: const ValueKey('param.convolver.enable'),
              traceSection: 'convolver',
              value: blocked ? false : model.convEnabled,
              onChanged:
                  blocked ? null : (v) => model.setConvolverEnabled(v),
            ),
          );
        },
      ),
      child: ListenableBuilder(
        listenable: model,
        builder: (_, _) {
          if (!model.convReady) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ResourceSlot(
                  icon: Icons.folder_open_outlined,
                  title: l.convIrTitle,
                  actions: [
                    // 「打开 IR」在无文件 / 已加载两个分支各出现一次（互斥，
                    // 同一时刻只有一个在树上），是同一个动作，共用一个 id。
                    AuraChip(l.convOpenIr,
                        key: const ValueKey('convolver.openIr'),
                        traceSection: 'convolver',
                        icon: Icons.folder_open_outlined,
                        onTap: () => _pickIr(context)),
                  ],
                ),
                const SizedBox(height: AuraSpace.sm),
                Text(l.convNoIr, style: captionOf(p)),
              ],
            );
          }
          // convFrames 是**重采样到引擎 fs 之后**的帧数（见 load_ir_file 的离线重采样），
          // 所以换算基准是设备采样率，不是 IR 文件原始的 convSrcRate。
          final durMs = model.convFrames * 1000.0 / model.deviceRate;
          // UX-FX-02：统一 ms 口径，跨界不跳变。
          final dur = durMs >= 10000
              ? '${(durMs / 1000).toStringAsFixed(1)} s'
              : '${durMs.toStringAsFixed(0)} ms';
          final resampled = AppModel.irWasResampled(
            srcRate: model.convSrcRate,
            deviceRate: model.deviceRate,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ResourceSlot(
                icon: Icons.graphic_eq_outlined,
                // [PATCHED-AuraDSP P-032] 标题处显示当前 IR 文件名（无扩展名），
                // 覆盖「脉冲响应 (IR)」字样；无路径时回退到原标题。
                title: _irDisplayName(model.convIrPath).isNotEmpty
                    ? _irDisplayName(model.convIrPath)
                    : l.convIrTitle,
                detail: '${model.convChannels}ch · $dur',
                actions: [
                  AuraChip(l.convOpenIr,
                      key: const ValueKey('convolver.openIr'),
                      traceSection: 'convolver',
                      icon: Icons.folder_open_outlined,
                      onTap: () => _pickIr(context)),
                  AuraChip(l.convClear,
                      key: const ValueKey('convolver.clearIr'),
                      traceSection: 'convolver',
                      icon: Icons.delete_outline,
                      danger: true,
                      onTap: () => model.clearConvolver()),
                ],
              ),
              const SizedBox(height: AuraSpace.md),
              if (model.convSpectrum.isNotEmpty) ...[
                _IrWaveformGraph(
                  spectrum: model.convSpectrum,
                  channels: model.convChannels,
                ),
                const SizedBox(height: AuraSpace.md),
              ],
              ValueSlider(
                controlId: 'param.convolver.mix',
                controlSection: 'convolver',
                label: l.convMix,
                infoMessage: l.convHintMix,
                value: model.convMix,
                defaultValue: ParamDefaults.convMix,
                onResetToDefault: () =>
                    model.setFloat('convolver.mix', ParamDefaults.convMix),
                min: 0,
                max: 1,
                unit: '%',
                format: (v) => (v * 100).toStringAsFixed(0),
                onChanged: (v) => model.setFloat('convolver.mix', v),
                onChangedEnd: (v) => model.setFloat('convolver.mix', v),
              ),
              const SizedBox(height: AuraSpace.md),
              // 帧数行与重采样提示同行、提示右对齐；窄屏（Android/小窗）
              // 放不下时提示自动换到下一行并保持右对齐。
              LayoutBuilder(builder: (context, box) {
                final framesText = Text(
                  l.convFramesLine(
                      model.convFrames,
                      dur,
                      model.convChannels,
                      (20 * math.log(model.convPeak <= 1e-6 ? 1e-6 : model.convPeak) / math.ln10).toStringAsFixed(1),
                      model.convSrcRate),
                  style: monoOf(p, size: 12, color: p.text),
                );
                if (!resampled) return framesText;
                final hint = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.info_outline, size: 13, color: p.warning),
                    const SizedBox(width: AuraSpace.xs + 2),
                    Flexible(
                      child: Text(l.convResampled, style: captionOf(p)),
                    ),
                  ],
                );
                if (box.maxWidth >= 420) {
                  return Row(
                    children: [
                      Expanded(child: framesText),
                      const SizedBox(width: AuraSpace.sm),
                      hint,
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    framesText,
                    const SizedBox(height: 2),
                    Align(alignment: Alignment.centerRight, child: hint),
                  ],
                );
              }),
            ],
          );
        },
      ),
    );
  }

  Future<void> _pickIr(BuildContext context) async {
    final l = l10nOf(context);
    // 2026-12-15（业主裁定）：卷积脉冲同样从单文件对话框升级为完整「库」
    // 界面（多目录管理 + 内置目录带锁不可移除 + 搜索）。
    final picked = await showResourceLibraryDialog(
      context: context,
      model: model,
      initialPath: model.convIrPath,
      spec: ResourceLibrary.specFor(
        kind: 'convolver',
        extensions: const ['.irs', '.wav', '.flac'],
        maxFileBytes: ResourceLimits.fileGateBytes(
          model.config.maxFileSizeMb,
        ),
        displayName: l.convIrTitle,
      ),
    );
    if (picked != null) {
      model.loadConvolverIr(picked.path, rememberOnSuccess: true);
    }
  }
}
