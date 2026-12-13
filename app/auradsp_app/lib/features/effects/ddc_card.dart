// part of effects_page.dart —— P1 按卡拆分，纯搬运零改行。
// 共享 import 与 EffectsPage/ValueSlider 见父文件。
part of '../effects_page.dart';
/* ---- 04 VDC 空间校正 ---- */

class _DdcCard extends StatelessWidget {
  final AppModel model;
  const _DdcCard({required this.model});

  @override
  Widget build(BuildContext context) {
    final p = paletteOf(context);
    final l = l10nOf(context);
    return SectionCard(
      index: kEffectCardIndex['ddc'],
      title: l.ddcTitle,
      // 同上：常规语义 + state 层 auto-bypass；system_fx 置灰时强制收起（细审 #13）。
      collapsed: model.systemFxCardBlocked('ddc') || !model.ddcOn,
      latencyMs: model.componentLatency('ddc').ms,
      latencyEnabled: model.isSectionEnabled('ddc'),
              latencyMeasured: model.componentLatency('ddc').measured,
              latencyEstimated: model.componentLatency('ddc').estimated,
      latencyMode: model.componentLatency('ddc').mode,
              latencyProbing: model.isProbingLatency('ddc'),
      onRefreshLatency: AppModel.isLatencyProbeSupported('ddc')
          ? () => model.refreshComponentLatency('ddc')
          : null,
      latencyTick: model.getComponentLatencyTick('ddc'),
      trailing: ListenableBuilder(
        listenable: model,
        builder: (_, _) {
          final blocked = model.systemFxCardBlocked('ddc');
          return Opacity(
            opacity: blocked ? 0.35 : 1.0,
            child: AuraSwitch(
              key: const ValueKey('param.ddc.enable'),
              traceSection: 'ddc',
              value: blocked ? false : model.ddcOn,
              onChanged: blocked ? null : (v) => model.setDdcEnabled(v),
            ),
          );
        },
      ),
      child: ListenableBuilder(
        listenable: model,
        builder: (_, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // [用户裁定 2026-11-30 再次调整] 加载后行内**只显示文件名**
            // （不保留「VDC 滤波器」标题、不带「已加载：」前缀、不标主题绿）——
            // 与脉冲响应卡的信息形态一致；采样率右对齐贴最右按钮。
            _ResourceSlot(
              icon: Icons.filter_alt_outlined,
              title: model.ddcFileName ?? l.ddcFilterTitle,
              trailingInfo: model.ddcDetails != null
                  ? Text(
                      model.ddcDetails!,
                      style: captionOf(p, color: p.textDim),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              actions: [
                AuraChip(l.ddcOpen,
                    key: const ValueKey('ddc.openVdc'),
                    traceSection: 'ddc',
                    icon: Icons.folder_open_outlined,
                    onTap: () => _pickVdc(context)),
                if (model.ddcFileName != null)
                  AuraChip(l.ddcClearVdc,
                      key: const ValueKey('ddc.clearVdc'),
                      traceSection: 'ddc',
                      icon: Icons.delete_outline,
                      danger: true,
                      onTap: model.clearVdc),
              ],
            ),
            if (model.ddcFileName == null) ...[
              const SizedBox(height: AuraSpace.sm),
              Text(l.ddcNoFile, style: captionOf(p)),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _pickVdc(BuildContext context) async {
    final l = l10nOf(context);
    final path = await AuraPathPickerDialog.show(
      context,
      title: l.ddcFilterTitle,
      prompt: l.ddcVdcPrompt,
      allowedExtensions: const ['vdc'],
      memorySlot: PathMemory.slotDdcVdc,
      confirmLabel: l.ddcLoadVdc,
    );
    if (path != null) {
      model.loadVdc(path);
    }
  }
}
