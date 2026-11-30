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
      collapsed: !model.ddcOn, // 同上：常规语义 + state 层 auto-bypass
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
        builder: (_, _) => AuraSwitch(
          value: model.ddcOn,
          onChanged: (v) => model.setDdcEnabled(v),
        ),
      ),
      child: ListenableBuilder(
        listenable: model,
        builder: (_, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // [用户裁定 2026-11-30] 文件名与采样率并排（率右对齐、单行），
            // 清除按钮改「清除 VDC」进动作区、与打开按钮同行——对齐卷积卡片。
            // 显示判据用 ddcFileName 而非 ddcReady：APO 模式下 ready 回读
            // 可能不及时/不翻转，用户实测「加载后框里什么都不显示」，
            // 与旧版第二个 Text 的判据（有文件名即显示）保持一致。
            _ResourceSlot(
              icon: Icons.filter_alt_outlined,
              title: l.ddcFilterTitle,
              detail: model.ddcFileName == null
                  ? null
                  : '${l.ddcLoaded}：${model.ddcFileName}',
              trailingInfo: model.ddcDetails != null
                  ? Text(
                      model.ddcDetails!,
                      style: captionOf(p),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              actions: [
                AuraChip(l.ddcOpen, icon: Icons.folder_open_outlined,
                    onTap: () => _pickVdc(context)),
                if (model.ddcFileName != null)
                  AuraChip(l.ddcClearVdc, icon: Icons.delete_outline,
                      danger: true, onTap: model.clearVdc),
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
