part of '../settings_page.dart';

/*
 * settings_system_tab.dart — 系统设置页
 * 包含：引擎状态（即时值）、会话与配置、系统（托盘与开机自启）
 * 第三十六轮版式与文案收口：引擎卡去掉与关于页重复的关于正文、
 * 改出状态/模式/采样率即时行；各卡标题与提示改短句口语口径。
 */

List<Widget> buildSystemTab(BuildContext context, AppModel model) {
  final l = l10nOf(context);
  final p = paletteOf(context);

  return [
    // 1. 引擎状态（状态/模式/采样率/延迟/ABI/操作系统，均为
    // 即时值；延迟为端到端派生值、OS 串经平台层清洗——
    // 第四十四轮 S3）
    SectionCard(
      title: l.engineInfo,
      child: _EngineInfo(model: model),
    ),

    // 2. 会话与配置
    SectionCard(
      title: l.memTitle,
      hint: l.memHint,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text(l.memAutoRestore, style: labelOf(p, size: 12))),
              AuraSwitch(
                value: model.config.autoRestoreSession,
                onChanged: model.setAutoRestoreSession,
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.sm),
          Text(
            l.memDir(ConfigManager.baseDir),
            style: monoOf(p, size: 10, color: p.textDim),
          ),
          // S5b：Linux 上数据根与配置根分离（XDG），一并展示；同根时不重复。
          if (ConfigManager.dataDir != ConfigManager.baseDir) ...[
            const SizedBox(height: 2),
            Text(
              l.memDataDir(ConfigManager.dataDir),
              style: monoOf(p, size: 10, color: p.textDim),
            ),
          ],
          const SizedBox(height: AuraSpace.md),
          Wrap(
            spacing: AuraSpace.sm,
            runSpacing: AuraSpace.sm,
            children: [
              AuraChip(
                l.memClear,
                icon: Icons.delete_outline_rounded,
                onTap: () async {
                  // UX-SET-07：不可逆操作先确认并写明后果。
                  final ok = await _confirmDanger(
                    context,
                    title: l.setUxConfirmClearTitle,
                    body: l.setUxConfirmClearBody,
                    confirmLabel: l.memClear,
                  );
                  if (!ok) return;
                  model.clearSessionMemory();
                  model.postNotice(l.memCleared);
                },
              ),
              AuraChip(
                l.memReset,
                icon: Icons.restore_rounded,
                danger: true,
                onTap: () async {
                  final ok = await _confirmDanger(
                    context,
                    title: l.setUxConfirmResetTitle,
                    body: l.setUxConfirmResetBody,
                    confirmLabel: l.memReset,
                  );
                  if (!ok) return;
                  model.resetConfig();
                  model.postNotice(l.memResetDone);
                },
              ),
            ],
          ),
        ],
      ),
    ),

    // 3. 系统（托盘常驻 + 开机自启；仅桌面窗口平台呈现）
    // 第四十四轮 S3（user 裁定）：卡头说明与两个开关下的解释
    // 行全撤——开关标签自明，不再多一行废话。
    if (PlatformProfile.supportsWindowManagement)
      SectionCard(
      title: l.sysTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: Text(l.sysTray, style: labelOf(p, size: 12))),
              AuraSwitch(
                // 第十二轮 A1：此前是写死常开的假开关（onChanged: null），
                // 现接真设置 config.closeToTray（关窗裁定在托盘服务侧）。
                value: model.config.closeToTray,
                onChanged: model.setCloseToTray,
              ),
            ],
          ),
          const SizedBox(height: AuraSpace.md),
          ValueListenableBuilder<bool>(
            valueListenable:
                PlatformAdapters.instance.autoStart.enabledListenable,
            builder: (context, autostartEnabled, _) {
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text(l.sysAutostart, style: labelOf(p, size: 12))),
                  AuraSwitch(
                    value: autostartEnabled,
                    // 全面复审 S1（UI-13）：适配层失败是吞错返回
                    // false 的，此前返回值被忽略、开关默默停在原
                    // 值——失败必须通知。
                    onChanged: (v) {
                      final ok =
                          PlatformAdapters.instance.autoStart.setEnabled(v);
                      if (!ok) {
                        model.postNotice(l.sysAutostartFailed,
                            level: NoticeLevel.error);
                      }
                    },
                  ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  ];
}
