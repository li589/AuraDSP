// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appName => 'AuraDSP';

  @override
  String get navHome => '主页';

  @override
  String get navEffects => '效果';

  @override
  String get navVisualizer => '可视化';

  @override
  String get navSettings => '设置';

  @override
  String get stateProcessing => '处理中';

  @override
  String get stateBypass => '旁路';

  @override
  String get stateError => '失效';

  @override
  String get stateIdle => '空闲';

  @override
  String get routingChFl => '左前';

  @override
  String get routingChFr => '右前';

  @override
  String get routingChC => '中置';

  @override
  String get routingChLfe => '超低';

  @override
  String get routingChSl => '左环';

  @override
  String get routingChSr => '右环';

  @override
  String get routingChBl => '左后';

  @override
  String get routingChBr => '右后';

  @override
  String routingSelectedCount(int count, int total) {
    return '$count/$total 声道已选';
  }

  @override
  String get routingStereoPathSummary => '直通 (立体声/矩阵路径)';

  @override
  String get routingStereoPathHint => '当前处于立体声或矩阵下混路径，所有声道统一处理，独立声道掩码不生效。';

  @override
  String get flfrOnlyHint => '仅作用于前置 FL/FR 对（多声道离散时环绕与 LFE 直通）';

  @override
  String get channelRouting => '高级声道路由';

  @override
  String get routingPresetAll => '全选';

  @override
  String get routingPresetFront => '仅前置';

  @override
  String get routingPresetBack => '仅后置';

  @override
  String get routingPresetStereo => '立体声';

  @override
  String get routingPresetNoLfe => '无超低';

  @override
  String get routingPresetSurround => '仅环绕';

  @override
  String get routingPresetHeight => '仅顶置';

  @override
  String get channelCount => '声道数量';

  @override
  String get channelCountHint => '自动：跟着输入和输出设备走。也可手动固定为 2.0 / 4.0 / 5.1 / 7.1。';

  @override
  String get channelCountAuto => '自动';

  @override
  String channelCountAutoDesc(int count) {
    return '自动协商中 · 现在是 $count 声道';
  }

  @override
  String channelCountClampedDesc(int count) {
    return '当前输出路径最多 $count 声道（受端点/设备格式限制），更高设置不会生效';
  }

  @override
  String get setConnStatus => '连接状态';

  @override
  String get setConnActive => '已连接';

  @override
  String get setConnIdle => '未连接（等 Voicemeeter 启动）';

  @override
  String get setVbNotEnabled => 'Voicemeeter 未启用';

  @override
  String get setDeviceDisconnected => '未连接设备';

  @override
  String get setEndpointShort => '端点';

  @override
  String setEndpointWithId(String shortId) {
    return '音频端点 ($shortId)';
  }

  @override
  String setOfflineSuffix(String name) {
    return '$name [离线/未连接]';
  }

  @override
  String get setDefaultEndpoint => '默认音频端点 (Default Render)';

  @override
  String get setNoEndpoint => '无可用音频端点';

  @override
  String get setApoAttached => '已挂接（等有声音播放时开始）';

  @override
  String get setProcessing => '处理中...';

  @override
  String get setApoRegistered => '已向目标设备注册 System APO 钩子并完成服务同步';

  @override
  String get setApoAttachFailed => 'APO 附加未完成';

  @override
  String get setApoUnregistered => '已安全卸载 APO 钩子并精确还原原始系统/厂商驱动';

  @override
  String get setApoUnregisterFailed => 'APO 卸载未完成';

  @override
  String get setCompositeSlot => '复合插槽';

  @override
  String get apoCompositeTip => '复合插槽只能在附加前选；附加后要改，先卸载再选。';

  @override
  String get setRefreshStatus => '刷新状态';

  @override
  String get setApoSafetyNote => '放心：所有改动都有快照保护，卸载时会把原来的驱动配置完整还原。';

  @override
  String get apoModeHint =>
      '先在这里选要附加到哪个设备，再点下方「一键附加」才真正生效（「一键卸载」移除）。勾选某个设备会同时选中它，电平和可视化跟随选中的设备。';

  @override
  String get apoSwitchDetachTitle => '正在卸载 System APO';

  @override
  String get apoSwitchDetachHint => '模式切换需先完成卸载，期间模式选项暂时锁定；卸载完成后将自动切换，请勿重复操作。';

  @override
  String get apoEngineNoteActive =>
      '正在处理：经过这个设备的声音都由 AuraDSP 实时处理（APO 模式下插件链不工作）。';

  @override
  String apoEngineDetail(String rate, String ch, String n) {
    return '引擎实际：$rate Hz · $ch 声道 · $n 个参数已生效';
  }

  @override
  String get apoEngineNoteWaiting => 'APO 已附加，引擎还在准备，就绪前声音直通。';

  @override
  String get apoEngineNoteFault => '引擎出了问题，已自动切回直通，系统声音不受影响。重新附加一次，或重启应用再试。';

  @override
  String get apoEngineNoteLoadFailed =>
      'APO 已附加，但引擎没能启动，声音暂时直通。确认安装完整后，重新附加或重装应用。';

  @override
  String setApoHeartbeat(int sr, int frames) {
    return '心跳正常（$sr Hz · $frames 帧）';
  }

  @override
  String setDriverOffline(String name) {
    return '$name [未检测到/离线]';
  }

  @override
  String setVaioReady(String track) {
    return 'auravaio kmdf $track 驱动已就绪（sysvad）';
  }

  @override
  String get setVaioMissing => '未检测到 AuraVAIO 虚拟声卡驱动';

  @override
  String get setVaioGuardPaused => '上次没正常退出，VAIO 桥的自动启动先暂停了（防崩溃保护）';

  @override
  String get setVaioStartAnyway => '仍然启动';

  @override
  String get setVaioUnknown => '未检测';

  @override
  String get vaioStatusNotInstalled => '未安装';

  @override
  String get vaioStatusLoadFailed => '加载失败';

  @override
  String vaioStatusReady(String track) {
    return '$track 驱动已就绪';
  }

  @override
  String get setInstallDriverUac => 'UAC提权安装驱动';

  @override
  String get setInstallDriverUacPrompt => '正在请求管理员权限，请在系统弹窗里点「允许」，来安装驱动…';

  @override
  String get setVaioInstallOk => 'AuraVAIO 驱动已成功安装并通过系统验收！';

  @override
  String get setVaioInstallUnverified =>
      '装是装了，但还没检测到 AuraVAIO 设备——多半是测试签名没开、驱动加载不了。开启测试签名后重试。';

  @override
  String get setDriverInstallFailed => '驱动安装未完成';

  @override
  String get setUninstallDriver => '卸载驱动';

  @override
  String get setVaioUninstallOk => 'AuraVAIO 驱动已成功卸载';

  @override
  String get setVaioUninstallUnverified => '驱动卸载未生效：仍检测到 AuraVAIO 设备';

  @override
  String get setDriverUninstallFailed => '卸载未完成';

  @override
  String get setRedetect => '检测';

  @override
  String get setWasapiDesc => '用系统自带的 WASAPI 音频引擎，不用装额外驱动';

  @override
  String get setRefreshDevice => '检测';

  @override
  String get setAsioRegisterUac => 'UAC提权注册驱动';

  @override
  String get setAsioRegisterPrompt => '正在请求管理员权限，来注册虚拟驱动…';

  @override
  String get setAsioRegisterOk => '虚拟 ASIO 驱动注册成功，现在可以在音乐软件里选它了';

  @override
  String get setAsioRegisterFailed => '注册失败，请使用管理员权限重试';

  @override
  String get setAsioUnregisterOk => '虚拟 ASIO 驱动已从系统注销';

  @override
  String get setAsioUnregisterFailed => '注销失败，请使用管理员权限重试';

  @override
  String get gateHintThreshold => '低于该电平的背景底噪将被衰减。太高会吃掉弱音尾音，太低门几乎不动作。';

  @override
  String get gateHysteresis => '迟滞防抖';

  @override
  String get gateHintHysteresis =>
      '开门与关门之间的电平缓冲差。防止信号在阈值临界点反复振荡抽吸，确保人声起伏时门状态平稳自然。';

  @override
  String get gateRange => '衰减底线';

  @override
  String get gateHintRange =>
      '门完全关闭时的最大衰减深度。设为 -60dB 为静音，设为 -12~-24dB 可保留自然背景底噪，避免数码窒息感。';

  @override
  String get gateHold => '保持时间';

  @override
  String get gateHintHold => '信号跌破关门阈值后，保持完全导通的毫秒数。防止语间停顿或鼓点泛音被过早斩断。';

  @override
  String get gateHintAttack => '信号越过开启阈值后门打开的速度。太慢会吃掉起音，太快可能引入瞬态爆音。';

  @override
  String get gateHintRelease => '保持时间结束后门平滑关闭到衰减底线所需时间。较长的时间让淡出更自然。';

  @override
  String get gateHintSidechain => '噪声门输出响度自动补偿。';

  @override
  String get gateHintDeess => '针对高频咝咝声、齿音（s/sh/ch）进行动态衰减，保留低频自然丰满度。';

  @override
  String get gateHintDeessFreq => '检测齿音（s/sh 音）的侧链频段。齿音重往低调，太闷往高调。';

  @override
  String get gateHintDeessAmount => '齿音压制强度。只衰减高频成分，低频人声不动。';

  @override
  String get gateHintDeessThreshold => '齿音检波阈值（dBFS）。数值越低越容易触发，压制越明显。';

  @override
  String get gateHintAutoGain => '实时补偿噪声门造成的整体电平下降，保持响度不塌。';

  @override
  String get compThreshold => '压缩阈值';

  @override
  String get compHintThreshold =>
      '信号触发动态压限的中心门槛。软拐点从“门槛 − 拐点/2”开始过渡，低于该点的声音保持原样，高于门槛后按比率压制。';

  @override
  String get compRatio => '压缩比率';

  @override
  String get compKnee => '软拐点';

  @override
  String get compHintKnee => '0 = 硬拐点；增大后阈值附近的压缩过渡更平滑，减少突兀感。';

  @override
  String get compAttack => '起效时间';

  @override
  String get compHintAttack => '压缩起效速度。越短越能抓住瞬态，太长会漏掉冲击。';

  @override
  String get compRelease => '释放时间';

  @override
  String get compModeClassic => '经典';

  @override
  String get compMode => '模式';

  @override
  String get compModeHint =>
      '经典模式使用一组全局参数统一处理；分频模式按 1–7 段分别设置。阈值决定从哪里开始压缩，比率决定压缩强度，起效时间与释放时间决定响应速度。';

  @override
  String get compBandSection => '频段';

  @override
  String get compBandFrequency => '频率';

  @override
  String get compHintBandFrequency => '该频段的频率位置；相邻频段的频率会按顺序约束。';

  @override
  String get compModeCrossover => '分频';

  @override
  String get compGlobalGroup => '全局';

  @override
  String get compAdvanced => '高级';

  @override
  String get compAutoGainCard => '自动增益';

  @override
  String get compChannelRoutingCard => '声道路由';

  @override
  String get compChannelMode => '路由模式';

  @override
  String get compChannelModeChannel => '逐声道';

  @override
  String get compChannelModePair => '逐对';

  @override
  String get compSystemFxPartialHint =>
      '系统全局模式只同步压缩阈值、比率、软拐点、起效与释放；其余控件在系统侧无对应能力，已禁用。';

  @override
  String get compScHpf => '侧链高通';

  @override
  String get compHintScHpf => '仅对检波器生效：低于此频率的声音不触发压缩；0 = 关闭。';

  @override
  String get compQuickHintMultiband =>
      '分频模式：每段独立设置阈值、比率、起效时间与释放时间；软拐点、干湿比与输出仍为全局。';

  @override
  String compMultibandSummary(int n) {
    return '多段 · $n 段参与';
  }

  @override
  String get compMultibandCardHint => '分频模式下请在高级区的频段组卡中调整每段参数。';

  @override
  String get compMultiband => '真多段压缩';

  @override
  String get compMultibandUnsupported => 'Android 系统音效暂不支持真多段；请在桌面/Windows 使用。';

  @override
  String compBandLabel(int n) {
    return '频段 $n';
  }

  @override
  String get compBandEnable => '启用';

  @override
  String get compBandSolo => '单听';

  @override
  String get compBandMute => '静音';

  @override
  String get compBandWeightIgnored => '多段模式使用每段独立参数；单段频谱权重图已隐藏。';

  @override
  String get compMix => '干湿比';

  @override
  String get compHintMix => '100% 为全湿（只输出压缩后的声音）；降低会混入原始干声，用于并行压缩。';

  @override
  String get compHintRatio =>
      '压缩比率决定压缩段斜率：4.0 表示超过阈值每 4 dB 输出只增加 1 dB；实际斜率还会被频段权重缩放。';

  @override
  String get compHintBandRatio =>
      '这一段压缩比率：4.0 表示超过阈值每 4 dB 输出只增加 1 dB；主卡摘要按该段权重折算。';

  @override
  String compRatioEffective(String effective, String ratio, String weight) {
    return '有效比率 $effective:1（全局 $ratio:1 × 7 段平均权重 $weight；负权重压缩、正权重扩展）';
  }

  @override
  String get compHintRelease => '压缩后的恢复速度。越短越敏捷、瞬态更突出；越长越平滑通透。';

  @override
  String get compHintBandwidth => '频域分析带宽精细度。粗糙模式响应极快、适合电子流行；精细模式分频更精准、适合人声器乐。';

  @override
  String get compHintTiming => '算法滤波器时间常数策略。瞬态模式保留微动态；平衡模式通用；零延迟模式无缓冲延迟。';

  @override
  String get compBandsTitle => '分频段动态压限微调 (7 Bands)';

  @override
  String get compHintBands =>
      '7 段可分别设置分频中心与压限/扩展权重；权重乘以全局 threshold/ratio 的压缩量（负值压缩、正值扩展），不另设每段阈值。';

  @override
  String get compBandsFlatWarning => '频带压限权重全为 0：压限器不会产生任何增益衰减。';

  @override
  String get compBandsRestoreDefault => '恢复默认频带';

  @override
  String get bandSub => '极低频';

  @override
  String get bandLow => '低频';

  @override
  String get bandLowMid => '中低频';

  @override
  String get bandMid => '中频';

  @override
  String get bandHighMid => '中高频';

  @override
  String get bandHigh => '高频';

  @override
  String get bandUltra => '超高频';

  @override
  String get compBandFreq => '分频中心频率';

  @override
  String get compBandAmount => '压限 / 扩展数值';

  @override
  String get compHintBandAmount => '负值为动态压缩压制，正值为动态扩展。默认 -0.35。';

  @override
  String get eelUnclosedString => '字符串未闭合（跨行）';

  @override
  String eelUnmatchedClose(String ch) {
    return '多余的 \"$ch\"（无匹配的开括号）';
  }

  @override
  String get eelBlockCommentUnclosed => '块注释未闭合（/* 缺少对应的 */）';

  @override
  String eelUnclosedQuote(String ch, int line, int col) {
    return '\"$ch\" 未闭合（始于第 $line 行第 $col 列）';
  }

  @override
  String get eelMissingInit => '缺少 @init 段（引擎会拒绝编译）';

  @override
  String get eelMissingSample => '缺少 @sample 段（引擎会拒绝编译）';

  @override
  String get eelEmptyInit => '初始化段为空（@init 段要求包含至少一条执行语句或变量初始化）';

  @override
  String get eelEmptySample => '@sample 段为空（将输出静音），确认不是漏写？';

  @override
  String eelReadonlyAssign(String name) {
    return '$name 是只读变量，赋值不会生效';
  }

  @override
  String get ioNoInputDevices => '无可用输入设备';

  @override
  String get ioRefreshDevice => '刷新设备';

  @override
  String get ioLoopbackDesc => '默认内录/环回模式：实时采集系统主回放端点音频';

  @override
  String get ioExclusiveDesc => '针对指定硬件/虚拟端口进行低延迟 WASAPI 独占/共享采集';

  @override
  String get ioInputLabel => '输入';

  @override
  String get ioVaioEndpointDesc => 'AuraVAIO 虚拟输入（立体声 / 7.1）';

  @override
  String ioVaioEndpointDescLayout(String layout) {
    return 'AuraVAIO 虚拟输入端点 ($layout)';
  }

  @override
  String get ioWorkFormat => '工作格式';

  @override
  String ioWorkFormatValue(int bits, String rate) {
    return '$bits 位 / $rate';
  }

  @override
  String get ioChannelStatus => '通道状态';

  @override
  String get ioVaioActive => '活跃传输中';

  @override
  String get ioVaioReady => '就绪';

  @override
  String get ioVaioGuideShort => '在系统声音设置或播放器里，把输出选成 AuraVAIO。';

  @override
  String get ioAsioChannelLabel => '输入通道';

  @override
  String get ioAsioActive => '音乐软件已连接，正在传输';

  @override
  String get ioAsioWait => '等音乐软件连接（还没打开）';

  @override
  String get ioAsioGuide =>
      '在音乐软件（FL Studio / Cubase / Reaper / Ableton）里把音频设备选成 \"AuraDSP Driver\"，工程的声音就会送到这里。';

  @override
  String get ioModeLabel => '模式';

  @override
  String get ioNoOutputDevices => '无可用输出设备';

  @override
  String get ioNoAvailableSoundCard => '无可用声卡';

  @override
  String get ioInputOverriddenByVaio =>
      '现在由 VAIO 桥接管，这里的输入选择不起作用。把播放器的输出改到 AuraVAIO 设备即可。';

  @override
  String get ioOnlyVirtualOutputs => '只有虚拟输出（没有物理声卡）';

  @override
  String get ioPhysicalOutput => '物理输出';

  @override
  String get ioAutoSelect => '自动选择（非AuraVAIO）';

  @override
  String get ioNoPhysicalOutputs => '无可用物理输出设备';

  @override
  String get ioProcessedFrames => '已处理帧';

  @override
  String get ioOutputLabel => '输出';

  @override
  String get ioAsioHwOutput => 'AuraDSP ASIO Client 硬件输出';

  @override
  String get ioChannelMap => '声道映射';

  @override
  String ioChannelPair(int p1, int p2) {
    return '通道 $p1 / $p2';
  }

  @override
  String get ioOutputStatus => '输出状态';

  @override
  String get ioAsioPassthrough => '正在直通硬件监听 (超低延迟)';

  @override
  String get ioAsioReadyStatus => '就绪（等驱动会话）';

  @override
  String get catInput => '输入';

  @override
  String get catTone => '音色';

  @override
  String get catEq => '均衡';

  @override
  String get catStage => '声场';

  @override
  String get catSpace => '空间效果';

  @override
  String get catStereo => '立体声';

  @override
  String get catOutput => '输出';

  @override
  String get catEffect => '效果';

  @override
  String get arbmagMinPoints => '至少需要 2 个有效频点（频率 增益dB; …）';

  @override
  String arbmagGraphicEqInvalid(String err) {
    return 'GraphicEQ 无效：$err';
  }

  @override
  String arbmagReadFailed(String err) {
    return '读取文件失败: $err';
  }

  @override
  String arbmagPoints(int n) {
    return '$n 频点';
  }

  @override
  String arbmagNodes(int count) {
    return '已载入 $count 个频点';
  }

  @override
  String get bassHintIntensity => '增强低音量感与冲击力。越高低频下潜越震撼，建议适度提升防轰头。';

  @override
  String get bassHintFrequency => '低音增强作用的最高频率。低于该频率的声音将被加厚，一般建议 60~120Hz。';

  @override
  String get irEnvelope => '脉冲响应包络';

  @override
  String get irMirrorR => 'R (镜像)';

  @override
  String get convHintMix => '卷积混响混合比。0% 为原始干声，100% 完全沉浸在采样的空间声学混响中。';

  @override
  String get xfHintPreset => '切换经典硬件耳机串扰模拟算法预设或自定义微调。消除耳机“头中效应”，还原自然音箱声场。';

  @override
  String get xfHintCustom => '自定义串扰低通截止频率与互馈衰减深度微调。';

  @override
  String get xfHintCutoff =>
      '串扰低通滤波器的截止频率 (300 ~ 2000 Hz)。频率越高，被互馈到对侧声道的频带范围越宽。';

  @override
  String get xfHintFeed => '低频串扰互馈衰减量 (1.0 ~ 15.0 dB)。数值越小互馈越多、声场越宽；数值越大串扰越轻微。';

  @override
  String get dqHintAttack => '频段能量越过阈值后压下来的速度。太慢吃掉瞬态，太快可能有咔哒感。';

  @override
  String get dqHintRelease => '能量跌回阈值以下后松开的速度。太短会有抽吸感，太长压住不放。';

  @override
  String get dqShapeNote => 'Mid 为钟形带宽；Low/High 为搁架斜率共振。';

  @override
  String get dqHintStaticGain => '静态基础增益，常时有效；动态部分只做衰减。';

  @override
  String get dqHintRange => '频段能量超阈后最大再衰减多少。0 = 纯静态整形。';

  @override
  String get dqHintThreshold => '该频段包络超过此电平才开始动态衰减。太低误杀，太高不动作。';

  @override
  String get dqIndepTiming => '独立动态响应时常数';

  @override
  String get dqHintBandAttack => '该频段专用的起音时间。';

  @override
  String get dqHintBandRelease => '该频段专用的释放时间。';

  @override
  String get filterHintModes => 'HP 低于该频率衰减，LP 高于该频率衰减，BP 以该频率为中心通过。';

  @override
  String get filterHintResonance => '谐振强度。BP 的带宽全靠它；HP/LP 只在转折处有峰。';

  @override
  String get haasHintDelay => '延迟侧 0~25ms（Haas 定位差）。12ms 附近声场出头中，太大则成回声。';

  @override
  String get haasHintWet => '湿声（延迟差分）比例。拉低保中央人声聚焦，单声道设备自动兼容。';

  @override
  String inputGainTip(String label, String gain) {
    return '$label: $gain dB\n上下拖拽微调 · 双击归零';
  }

  @override
  String get inputReset100 => '重置 100%';

  @override
  String inputFinal(String desc) {
    return '最终: $desc';
  }

  @override
  String get inputResetHint => '双击或点击恢复 100%';

  @override
  String get loudnessHint => '小音量自动补低频和高频，大音量直通';

  @override
  String get postHintGain =>
      '全局总输出音量补偿，作用于限幅器之前。限幅器开启时上推会被门限兜住（表现为 LIMIT 表下坠），关掉限幅器才是纯输出增益。';

  @override
  String get postCeiling => '限幅阈值';

  @override
  String get postHintCeiling =>
      '母带级前瞻限幅门限。超过此门限的瞬态将被透明压制，彻底防止任何削波失真与真峰值 (ISP) 溢出。';

  @override
  String get postRelease => '释放时间';

  @override
  String get postHintRelease => '限幅器包络释放衰减时间。时间较短瞬态紧实有力，时间较长音质顺滑无抽吸感。';

  @override
  String get postLookahead => '1.5ms 前瞻';

  @override
  String get postHintLookahead =>
      '1.5ms 自适应平滑前瞻。开启后提供广播母带级零失真削峰，关闭则进入零延迟电竞/监听模式。';

  @override
  String get postStereoLink => '立体声联动';

  @override
  String get postHintStereoLink => '开启后左右声道按能量最大侧联合限幅，防止大动态瞬态导致声像意外偏移。';

  @override
  String get reverbHintMix => '混响声的音量占比。数值越高，空间空灵回荡感越强，如同置身音乐厅或教堂。';

  @override
  String get reverbHintSize => '模拟虚拟房间尺寸。尺寸越大，声场越开阔、反射间隔越长。';

  @override
  String get reverbHintDecay => '反射残响消散时间。数值越大，声音余韵回荡持续越久。';

  @override
  String get reverbHintWidth =>
      '立体声宽度作用于混响湿声与干声的差值：1.0 不改变原始宽度，大于 1 时放大 M/S 侧分量加宽，最高 2.0。';

  @override
  String get reverbHintDamp => '高频阻尼吸收。越大音色越温暖柔和，越小越明亮通透。';

  @override
  String get reverbHintDry => '原始直达声保留量。确保人声吐字清晰结实。';

  @override
  String get reverbHintWidthMc =>
      '多声道 FDN 的宽度：只扩展 FL/FR、SL/SR、BL/BR 三对；中置与 LFE 不参与。';

  @override
  String get reverbEngineLabel => '当前引擎';

  @override
  String get reverbEngineStereo => '立体声';

  @override
  String get reverbEngineMc => '多声道 FDN';

  @override
  String get reverbEngineOff => '已关闭';

  @override
  String get reverbEngineInfo =>
      '混响根据当前声道拓扑自动选择：双声道立体声/双耳监听采用经典双通道扩散混响；离散多声道环境采用 8 阶反馈延迟网络 (FDN) 空间算法。';

  @override
  String get reverbLfe => 'LFE 入混响';

  @override
  String get reverbLfeInfo =>
      '开启后 LFE 经 120Hz 低通与 -6dB 送入多声道混响；湿声回加前再经同一低通。立体声路径忽略。';

  @override
  String get reverbPredelay => '预延迟';

  @override
  String get reverbPredelayInfo =>
      '混响前的延迟量（0–100ms）。与预设自带的基础预延迟相加；自定义模式从 0 起算。';

  @override
  String reverbLegacyPreset(int id) {
    return '旧版预设 $id';
  }

  @override
  String get spatialHintRoom => '模拟虚拟声学室的早期反射体量。数值越大反射越晚、空间感越开阔；晚期混响仍由混响卡独立承担。';

  @override
  String get spatialHintWidth =>
      '调整虚拟源张角（立体声虚拟与多声道双耳均生效；高度层同样应用）。拉大可获得脱箱广阔声场，适度调控以保声音饱满。';

  @override
  String get spatialHintFocus => '控制中央人声与对白结像实体聚焦感。适度提升可令人声居中清晰且不被环绕声掩盖。';

  @override
  String get spatialHintGain => '在静态能量归一化基础上的输出增益微调（−12 ~ +6 dB）。';

  @override
  String get spatialHintLoudness =>
      '可选自动增益（默认关闭）：按本组件输入/输出 RMS 慢速平衡，避免空间化改变整体音量；不是测量级等响度校准。';

  @override
  String get stereoHintWidth => '拉伸左右耳声像边界。适度拉伸让耳机如大音箱脱箱，拉太大可能削弱中央人声聚焦。';

  @override
  String get tubeHintColor => '模拟经典电子管偶次谐波失真。带来醇厚耐听的模拟胶片暖色调，消除数码干冷感。';

  @override
  String get tubeHintTrim => '电子管染色后的手动电平微调，只作用于湿信号（干声不动）。切换音色风格导致响度变化时用它找平。';

  @override
  String get tubeTriode => 'TRIODE (偶次谐波)';

  @override
  String get tubePentode => 'PENTODE (奇次谐波)';

  @override
  String get tubeTape => 'TAPE (磁带温润)';

  @override
  String get noAvailableDevice => '无可用设备';

  @override
  String get vbBuses => 'VB 总线（关掉的那路直通）';

  @override
  String get vbPluginTooltip => '勾上 = 这路声音过插件（内置效果不受影响）';

  @override
  String get vbPluginLockedHint => '这路处理关着时插件不工作（设置都留着，打开就恢复）';

  @override
  String get vbAutoProtect => '超预算自动保护';

  @override
  String get vbProtectHint =>
      '每个缓冲周期留给处理的时间很短（比如 128 帧 @ 48kHz 只有约 2.7 毫秒）。效果和插件要是持续超时，就会自动只保留当前监听这路的插件、其他路直通，避免爆音卡顿；负载降下来后自动恢复。';

  @override
  String get vbProtectActiveTag => '保护已激活';

  @override
  String get shelfHint => '分频点以下整体托起/压低，补录音偏瘦的低频或收油腻的轰头';

  @override
  String get shelfFreq => '增益分频';

  @override
  String get shelfGain => '增益';

  @override
  String get bassShapingTitle => '低音塑形';

  @override
  String get shelfFreqTooltip => '设定低频搁架滤波器的分频截止频率点（40~400Hz），该频率以下的低音整体增减';

  @override
  String get shelfGainTooltip => '分频点以下整体增益提升或衰减（-15~+15dB）。正值增强低频厚度，负值收紧轰鸣';

  @override
  String get bassmonoFreqTooltip =>
      '低于此分频点的低频信号混合为单声道（20~300Hz），集中低音能量，消除低频相位抵消与混浊感';

  @override
  String get bassShapingMasterHint => '总开关：任一模块开启即生效';

  @override
  String get bassShelfModule => '低频搁架';

  @override
  String get bassMonoModule => '低频单声道化';

  @override
  String get bassMonoDesc => '把分频点以下的低频合并为单声道，消除相位抵消与浑浊。';

  @override
  String get channelSelection => '声道选择';

  @override
  String get bassShelfRoutingHint => '选择应用低频搁架滤波的目标声道，未选择的声道直接直通。';

  @override
  String get bassMonoPairsTooltip =>
      '选择低频单声道化作用的声道对。未勾选的声道对保持原样直通；立体声/双耳路径仅作用于 L/R。';

  @override
  String get bassMonoPairs => '声道选择';

  @override
  String bassMonoPairCount(int count) {
    return '已选 $count 对';
  }

  @override
  String get bassMonoPairFront => '前置';

  @override
  String get bassMonoPairCenterLfe => '中置+超低';

  @override
  String get bassMonoPairSide => '侧环绕';

  @override
  String get bassMonoPairBack => '后环绕';

  @override
  String get bassMonoPairAll => '全部';

  @override
  String get bassMonoPairFrontOnly => '仅前置';

  @override
  String get bassMonoPairUnavailable => '当前输出无此声道对';

  @override
  String get bassMonoMerge => '合并方式';

  @override
  String get bassMonoMergePerPair => '每对独立';

  @override
  String get bassMonoMergeGlobal => '全部合并';

  @override
  String get bassMonoMergeSinglePairHint => '仅选中一对时两种方式等价';

  @override
  String get bassMonoNoneSelected => '未选择声道对 · 当前不处理';

  @override
  String bassMonoIgnoredPairs(int count) {
    return '已忽略 $count 对当前不存在的声道';
  }

  @override
  String get bassMonoLfeWarning => 'C/LFE 取平均会削弱中置与超低音的分离，通常不建议';

  @override
  String get bassMonoStereoPathHint => '立体声/矩阵/双耳路径：仅作用 L/R';

  @override
  String get retryNow => '重试';

  @override
  String sampleRateDeviceActual(int rate) {
    return '设备实际：$rate Hz';
  }

  @override
  String get sampleRateFollowBridge =>
      '桥模式下采样率跟着 VB / ASIO 设备走；这里选的先存着，切回普通模式或下次启动时生效。';

  @override
  String get sampleRateFollowApo => 'APO 模式下采样率由设备决定，这里设的是本机处理链想要的值。';

  @override
  String get channelsFollowApo => 'APO 模式下声道由设备决定，这里的设置不影响 APO 处理';

  @override
  String sampleRatePinnedBySystem(int rate) {
    return '系统会话在用 $rate Hz，由系统决定，暂时改不了';
  }

  @override
  String channelWidthPinnedBySystem(int count) {
    return '宽度由系统会话决定（当前 $count 声道）';
  }

  @override
  String get channelModePendingHal => '系统级多声道支持就绪后，这里才能调';

  @override
  String sampleRatePinnedRebuilding(int rate) {
    return '正在用新采样率重建会话…（$rate Hz）';
  }

  @override
  String sampleRatePinnedBypassed(String reason, int rate) {
    return '已旁通（$reason）· 会话 $rate Hz';
  }

  @override
  String get sessionReasonUnsupportedWidth => '这个输出格式还不支持';

  @override
  String get sessionReasonRateOutOfRange => '采样率超出范围';

  @override
  String get sessionReasonEngineReject => '引擎还没准备好';

  @override
  String get sessionReasonGeometryMismatch => '声道数不能直接改（要重建会话）';

  @override
  String get sessionReasonUnspecified => '没说明原因';

  @override
  String channelWidthNotApplied(String reason) {
    return '声道数没生效：$reason';
  }

  @override
  String sessionReplayFailedHint(int n) {
    return '$n 项参数未回放成功';
  }

  @override
  String get latencyLabel => '延迟';

  @override
  String latencyMs(int n) {
    return '延迟 ${n}ms';
  }

  @override
  String get latencyTip => '算法附加延迟：仅统计引入延迟的效果（如混响 +30ms）；低延迟效果计 0ms';

  @override
  String get dspBypassHint => 'DSP 已旁路 · 点击激活处理';

  @override
  String get dspActiveHint => 'DSP 正在处理 · 点击切换全局旁路';

  @override
  String pdcLatencyTooltip(String ms) {
    return 'DSP 链总延迟: $ms ms\n点击逐个重新测量已启用效果器组件的脉冲延迟';
  }

  @override
  String get chainFlowDescInput => '系统音频输入';

  @override
  String get chainFlowDescInputGate => '输入物理门控';

  @override
  String get chainFlowDescOutputGate => '输出物理门控';

  @override
  String get chainFlowDescLimiter => '1.5ms 前瞻限幅';

  @override
  String get chainFlowDescOutput => '后级音频输出';

  @override
  String get chainFlowActive => '活跃';

  @override
  String get chainFlowBypass => '旁路';

  @override
  String get chainFlowSlotBypass => '插槽旁路';

  @override
  String chainFlowLatencySpl(int latency) {
    return '${latency}spl 延迟';
  }

  @override
  String get chainFreqRefreshTooltip => '重新测算全链路频响与端到端延迟';

  @override
  String get chainFinalResponseTitle => '最终频响';

  @override
  String chainLatencyMeasuredMsg(String ms) {
    return 'DSP 链延迟已更新为 $ms ms';
  }

  @override
  String chainLatencyMeasuredPartialMsg(String ms) {
    return 'DSP 链延迟已更新为 $ms ms（部分组件为估算值）';
  }

  @override
  String get bassBoost => '低音增强';

  @override
  String get bassGain => '增强量';

  @override
  String get reverb => '混响';

  @override
  String get reverbPreset => '预设';

  @override
  String get stereoWiden => '立体声扩展';

  @override
  String get postGain => '输出增益';

  @override
  String get postPerChannelTrim => '逐声道输出补偿';

  @override
  String get postPerChannelTrimHint => '对各个输出声道进行独立的电平微调（-15 ~ +15 dB）';

  @override
  String get postResetAllTrim => '全部归零';

  @override
  String get limiter => '限制器';

  @override
  String get engineInfo => '引擎';

  @override
  String get engineForm => 'Desktop（进程内）';

  @override
  String get theme => '配色方案';

  @override
  String get themeAuraDark => 'Aura 暗色';

  @override
  String get themeAuraLight => 'Aura 亮色';

  @override
  String get themeAurora => 'Aura 极光';

  @override
  String get language => '语言';

  @override
  String get about => '关于';

  @override
  String get aboutBody =>
      'AuraDSP Engines + AuraDSP UI。DSP 核心基于 libjamesdsp（源码整合，GPL 系许可）。';

  @override
  String get spectrum => '实时频谱';

  @override
  String get noAudio => '空闲 — 无音频流经引擎';

  @override
  String get reverbPreset0 => '大音乐厅';

  @override
  String get reverbPreset1 => '音乐厅';

  @override
  String get reverbPreset2 => '中音乐厅';

  @override
  String get reverbPreset3 => '小音乐厅';

  @override
  String get reverbPreset4 => '录音棚';

  @override
  String get reverbPreset5 => '房间';

  @override
  String get reverbPreset6 => '大礼堂';

  @override
  String get reverbPreset7 => '板式混响';

  @override
  String get srcTone => '测试音 440Hz';

  @override
  String get srcPink => '粉噪';

  @override
  String get srcFile => '打开 WAV 文件';

  @override
  String get srcStop => '停止';

  @override
  String get testSrcTitle => '测试音频源';

  @override
  String get testWaveTitle => '波形生成';

  @override
  String get testUseSrcTitle => '使用源测试';

  @override
  String get testNoSource => '未选择测试音频源';

  @override
  String get testOpenAudio => '打开音频';

  @override
  String get wavePlay => '播放';

  @override
  String get waveSine => '正弦波';

  @override
  String get waveSquare => '方波';

  @override
  String get waveTriangle => '三角波';

  @override
  String get waveFreq => '频率';

  @override
  String get waveSweep => '自动扫频';

  @override
  String get waveSweepDesc => '20 Hz – 20 kHz · 20 秒循环';

  @override
  String get testDebugTitle => '调试';

  @override
  String get testDebugMode => '调试模式（需重启）';

  @override
  String get testAsioHint =>
      '只要输入或输出有一端是 ASIO，这里的测试信号就用不了（ASIO 不接受软件注入）。请用外部信号源。';

  @override
  String get testSrcHint => '测试用的信号；停了就切回原来的声音来源';

  @override
  String get testAndroidDirectHint =>
      '直通试听：用系统播放器直接放，不经过效果链。Root 经典 / 系统全局模式下仍会被系统效果处理；普通独占会把媒体音量压到 0，听不到是正常的。';

  @override
  String get srcMp3 => '打开 MP3 文件';

  @override
  String get bypassOn => '旁路 ON（A/B）';

  @override
  String get bypassOff => '旁路 OFF';

  @override
  String get engineFailed => '引擎初始化失败';

  @override
  String get engineFailedBody =>
      '引擎库未找到或初始化失败。若引擎库已随包存在，请查看下方错误详情定位（常见：音频设备/后端初始化问题）。';

  @override
  String get channelMode => '声道模式';

  @override
  String get channelsMatrix => '矩阵下混';

  @override
  String get channelsDiscrete => '离散逐声道';

  @override
  String get channelPhaseA =>
      '多声道怎么处理：矩阵 = 先合成立体声处理，再还原回多声道（低音声道直通）；离散 = 每个声道单独处理。开了双耳虚拟环绕时以它为准。';

  @override
  String get upmixFill => '声道填充';

  @override
  String get upmixFillHint => '关掉后，立体声的声音不会铺满其他声道；环绕声不受影响，低音声道一直直通。';

  @override
  String meterBusScope(String bus, int ch) {
    return '$bus · $ch 声道';
  }

  @override
  String meterBusScopeMerged(String bus, int ch) {
    return '$bus · $ch 声道 · 全总线合并';
  }

  @override
  String get audioMode => '音频模式';

  @override
  String get audioParadigm => '处理方式';

  @override
  String get audioParadigmHint =>
      '声音怎么进来、怎么处理：附加模式挂在系统设备上就地处理；普通管线把声音接进来、处理好再送出去；ASIO 模式给专业音乐软件和声卡用。';

  @override
  String get paradigmAttachment => '附加模式';

  @override
  String get paradigmPipeline => '普通管线模式';

  @override
  String get paradigmAsio => 'ASIO 模式';

  @override
  String get asioFlavorVirtual => '虚拟 ASIO';

  @override
  String get asioFlavorClient => 'ASIO Client';

  @override
  String get modeVoicemeeterApi => 'Voicemeeter API';

  @override
  String get pipelineIn => '输入端';

  @override
  String get pipelineInHint => '声音从哪里进来';

  @override
  String get pipelineOut => '输出端';

  @override
  String get pipelineOutHint => '处理后的声音送到哪里';

  @override
  String get inputWasapi => 'WASAPI 标准模式';

  @override
  String get inputVaio => 'AuraVAIO 虚拟输入';

  @override
  String get outputWasapi => 'WASAPI 标准输出';

  @override
  String get outputVaio => 'AuraVAIO 虚拟输出';

  @override
  String get tooltipInputWasapi => 'WASAPI：用麦克风录音，或者把正在播放的声音录下来（内录）';

  @override
  String get tooltipInputVaio =>
      'AuraVAIO 虚拟输入：把系统声音或播放器输出送到 AuraVAIO 虚拟声卡（立体声 / 7.1）';

  @override
  String get tooltipInputAsioDriver =>
      '虚拟 ASIO：注册在本机的 \"AuraDSP Driver\"，给 FL Studio、Cubase、Ableton 这类音乐软件把声音送进来';

  @override
  String get tooltipOutputWasapi => 'WASAPI：把处理后的声音送到扬声器、耳机或其他输出设备';

  @override
  String get tooltipOutputVaio => 'AuraVAIO 虚拟输出：把声音送到虚拟设备，也可以同时在耳机里监听';

  @override
  String get tooltipOutputAsioClient => 'ASIO Client：把声音送到外置的专业 ASIO 声卡，延迟很低';

  @override
  String get driverLayerTitle => '驱动信息与控制';

  @override
  String get osVersionLabel => '操作系统';

  @override
  String get inputLayerTitle => '音频输入';

  @override
  String get outputLayerTitle => '音频输出';

  @override
  String get inputDisabledNotice => '输入已停用（不采集声音）';

  @override
  String get outputDisabledNotice => '输出已停用（静音）';

  @override
  String get inputDeviceLabel => '输入设备';

  @override
  String get outputDeviceLabel => '输出设备';

  @override
  String get defaultInputDevice => '系统默认设备（内录）';

  @override
  String get defaultOutputDevice => '系统默认输出';

  @override
  String get tagLoopback => '[内录]';

  @override
  String get tagRecording => '[录制]';

  @override
  String get apoTargetEndpoint => '附加目标端点';

  @override
  String get apoStatus => 'APO 状态';

  @override
  String get apoAttached => '已附加';

  @override
  String apoAttachedOn(String name) {
    return '已附加（$name）';
  }

  @override
  String get apoNotAttached => '未附加';

  @override
  String get apoActionAttach => '一键附加';

  @override
  String get apoActionDetach => '一键卸载';

  @override
  String get asioDriverCardTitle => 'AuraDSP 虚拟 ASIO 驱动';

  @override
  String get asioDriverChannels => '驱动声道数';

  @override
  String get asioDriverChannelsHint => '存在注册表里，音乐软件下次连接时生效';

  @override
  String get asioDriverChannelsSaved => '已保存，音乐软件下次连接时生效';

  @override
  String get asioDriverChannelsFailed => '保存失败（注册表没写进去）';

  @override
  String asioVirtualPendingHint(int n) {
    return '等待驱动确认：已请求 $n ch；重开 DAW 或重载驱动后生效';
  }

  @override
  String get asioVirtualRecheck => '重新检测';

  @override
  String get asioVirtualRecheckSent => '请求已重发，等待驱动确认';

  @override
  String get vaioDriverCardTitle => 'AuraVAIO 虚拟声卡驱动';

  @override
  String get wasapiDriverCardTitle => 'WASAPI 音频引擎';

  @override
  String get asioDriverStatus => '驱动状态';

  @override
  String get asioDriverRegistered => '已注册';

  @override
  String get asioDriverNotRegistered => '未注册';

  @override
  String get asioDriverActionUnregister => '注销驱动';

  @override
  String get engineEffectiveTitle => '实际生效值';

  @override
  String get engineEffectiveHint => '引擎回读的实际生效值，与设置不一致时以此为准。';

  @override
  String get effEngineLocal => '本机引擎';

  @override
  String get effEngineBridge => '桥引擎';

  @override
  String get effEngineApo => 'System APO';

  @override
  String get effModeMatrix => '矩阵下混';

  @override
  String get effModeDiscrete => '离散逐声道';

  @override
  String get effFillLabel => '声道填充';

  @override
  String get effOn => '开';

  @override
  String get effOff => '关';

  @override
  String get effNotRunning => '未运行';

  @override
  String get effNoBridge => '无桥引擎运行';

  @override
  String get effApplied => '已应用参数';

  @override
  String get effChannelsUnit => '声道';

  @override
  String get asioDawStatus => 'DAW 状态';

  @override
  String get asioDawConnected => '活跃连接中';

  @override
  String get asioDawIdle => '空闲（等待 DAW 接入）';

  @override
  String get asioStatusCheck => '检测';

  @override
  String get virtualSinkNotice =>
      '处理后的声音送进 AuraVAIO 扬声器，再由 AuraVAIO 麦克风送出去（在 OBS 或录音软件里选 AuraVAIO 麦克风）。开「本地监听」时，下方选的设备也会同时播放；关了则本机不出声，送出不受影响。';

  @override
  String get virtualSinkNoticeVaioIn =>
      '播到 AuraVAIO 扬声器的声音，处理后直接送到 AuraVAIO 麦克风（在 OBS 或录音软件里选它）。开「本地监听」时，下方选的设备也会同时播放；关了则本机不出声，送出不受影响。';

  @override
  String get ioMirrorTarget => '监听镜像设备';

  @override
  String get monitorMirroring => '本地监听';

  @override
  String get audioDevice => '设备';

  @override
  String get ioConfigTitle => '输入与输出';

  @override
  String get driverCardTitle => '驱动';

  @override
  String get channelCardTitle => '声道';

  @override
  String get sampleRate => '采样率';

  @override
  String get buffer => '缓冲区';

  @override
  String get modeSysApo => 'System APO';

  @override
  String get linuxModeVirtual => '虚拟声卡';

  @override
  String get linuxModeDriver => '内核驱动';

  @override
  String get linuxModeHint =>
      '虚拟声卡（推荐）：其他软件的声音送进来、处理好再播放。内核驱动：通过 snd-aloop 回环设备接入其他软件的声音，要先加载这个内核模块。';

  @override
  String get linuxDriverMissingHint =>
      '没检测到 snd-aloop 内核模块。先在终端运行：sudo modprobe snd-aloop index=2 enable=1，然后再选一次内核驱动模式。';

  @override
  String get linuxVirtualReadyHint =>
      '虚拟设备 auradsp_virtual 已就绪：在其他应用里把输出设备选成它，声音就会送进来。';

  @override
  String get linuxCaptureInactiveHint =>
      '现在采不到声音：PulseAudio 服务不可用，或采集源不存在。检查一下系统音频服务。';

  @override
  String get linuxNoteVirtualUnavailable =>
      '虚拟设备没建起来：PulseAudio 拒绝加载。检查音频服务后，再选一次虚拟声卡模式。';

  @override
  String get linuxNoteLoopbackUnavailable =>
      'snd-aloop 已加载，但没找到能用的回环采集源。刷新一下状态，或重新加载模块再试。';

  @override
  String get linuxNoteAlsaCaptureUnavailable =>
      'ALSA 采集设备打不开：可能被占用，或者它的采样率和当前输出对不上。检查一下设备设置。';

  @override
  String get linuxNotePulseUnavailable =>
      'PulseAudio 服务不可用：确认系统音频服务在运行，再重新选一次模式。';

  @override
  String get linuxNoteCaptureLost => '采集断了：采集设备或音频服务掉线，现在是静音。重新选一次模式就能恢复。';

  @override
  String get linuxFeedbackWarning =>
      '注意：系统默认输出现在就是 auradsp_virtual，声音会绕回来形成啸叫。请到系统声音设置里把默认输出换成真实设备。';

  @override
  String get linuxAlsaLoopbackWarning =>
      '注意：ALSA 输出设备现在是 default，会跟随系统默认输出，而默认输出正是 auradsp_virtual。处理后的声音会绕回虚拟声卡、再次被采集，形成回路（暂停播放后仍有电平）。请点上方「编辑」，把 ALSA 输出设备改成真实声卡（如 plughw:1,0）。';

  @override
  String get linuxOutputToVirtualHint =>
      '提示：系统默认输出现在是 auradsp_virtual，处理后的声音会送进虚拟设备、本机听不到。到系统声音设置里换回真实设备就好。';

  @override
  String get linuxOutputSink => '输出设备';

  @override
  String get linuxOutputSinkDefault => '跟随系统默认';

  @override
  String get linuxSinkChannels => '设备声道布局';

  @override
  String get linuxRefresh => '刷新';

  @override
  String get linuxSinkChannelsUnknown => '未读取到';

  @override
  String get linuxSinkChannelsDetail => '系统当前为该输出设备提供的最大声道数';

  @override
  String get linuxSinkChannelsStereoHint =>
      '这个设备现在只给立体声（2.0）。到系统声音设置或 pavucontrol 的「配置」页看看有没有 5.1 / 7.1 布局；没有的话，换个支持多声道的 HDMI 或 USB 音频设备。改完点「刷新」。';

  @override
  String get linuxSinkChannelsHint =>
      '想用 5.1 / 7.1：先在系统声音设置里给当前输出设备选对应的布局（KDE 在「系统设置 → 音频」里改，GNOME 在「设置 → 声音」里改，其他桌面可用 pavucontrol 的「配置」页），再回来点「刷新」。声道数量在下方「声道」卡里选。';

  @override
  String get linuxCaptureSource => '采集源';

  @override
  String get linuxCaptureNone => '无（这个模式不采集）';

  @override
  String get linuxVirtualDevice => '虚拟设备';

  @override
  String get linuxVirtualPresent => 'auradsp_virtual 已就绪';

  @override
  String get linuxVirtualAbsent => '未创建（切到虚拟声卡模式时自动创建）';

  @override
  String get linuxDriverPresent => 'snd-aloop 已加载';

  @override
  String get linuxDriverAbsent => 'snd-aloop 未加载';

  @override
  String get linuxDeviceHint =>
      '输出跟随上方选择；选「默认」时用系统默认设备。注意：不要把 auradsp_virtual 设为系统默认输出，处理后的声音会被它再次采集，形成反馈。';

  @override
  String get linuxBackendLabel => '音频后端';

  @override
  String get linuxBackendPulse => 'PulseAudio（默认）';

  @override
  String get linuxBackendAlsa => 'ALSA 直连（专家）';

  @override
  String get linuxAlsaOutDevice => 'ALSA 输出设备';

  @override
  String get linuxAlsaCapDevice => 'ALSA 采集设备';

  @override
  String get linuxAlsaDeviceEdit => '编辑';

  @override
  String get linuxAlsaDeviceUnset => 'default（未指定）';

  @override
  String get linuxAlsaExpertHint =>
      '专家模式：直接连 ALSA 设备，延迟比 PulseAudio 低；换后端或设备后引擎会自动重启。输出设备留空 = 用 ALSA 的 default：如果装了 alsa-plugins-pulse，default 会绕回 PulseAudio，低延迟就没了，想真直连请填 hw:N。PipeWire 系统上 hw: 设备可能被会话管理器占用而打不开，失败原因会写在状态里。';

  @override
  String get asioDriver => 'ASIO 驱动';

  @override
  String get asioBufSize => '缓冲档';

  @override
  String get asioBufAuto => '自动（用驱动推荐的）';

  @override
  String get asioOutPair => '输出起始声道';

  @override
  String get asioDeviceChannels => '设备通道';

  @override
  String get asioTransportChannels => '传输声道';

  @override
  String get asioRefresh => '刷新驱动';

  @override
  String get vaioDeviceInUse => '该设备正在被另一个人使用';

  @override
  String get asioSwitches => '切换次数';

  @override
  String asioSrMismatch(String sr, String cfg) {
    return '驱动在用 $sr Hz，和这里设的 $cfg Hz 不一样（ASIO 以驱动为准）';
  }

  @override
  String wasapiSrFallback(String sr, String cfg) {
    return '设备在用 $sr Hz（想要的 $cfg Hz 被拒绝了，已回退）';
  }

  @override
  String get asioLatChanged => '驱动说延迟变了（下次连接时刷新）';

  @override
  String get asioDropouts => '掉音次数';

  @override
  String get catAppearance => '外观';

  @override
  String get catAudio => '音频';

  @override
  String get catSystem => '系统';

  @override
  String get catTest => '测试';

  @override
  String get catAbout => '关于';

  @override
  String get aboutVersion => '版本';

  @override
  String get aboutForm => '形态';

  @override
  String get aboutDeveloper => '开发商';

  @override
  String get aboutRepo => '开源地址';

  @override
  String get aboutLicense => '开源协议';

  @override
  String get aboutRefs => '参考项目';

  @override
  String get aboutDonateTitle => '赞助 / 打赏';

  @override
  String get aboutDonatePlaceholder => '打赏链接与二维码尚未配置，后续将在此处展示。';

  @override
  String get aboutUsageCoreDsp => '核心算法';

  @override
  String get aboutUsageLinux => 'Linux 后端';

  @override
  String get aboutUsageAndroid => 'Android 实现';

  @override
  String get aboutUsagePluginHost => '插件宿主';

  @override
  String get aboutUsagePluginStandard => '插件标准';

  @override
  String get aboutUsagePluginCompat => '插件兼容';

  @override
  String get aboutUsageApo => '系统 APO';

  @override
  String get aboutUsageDspAlgo => '效果算法';

  @override
  String get aboutUsageChain => '效果链';

  @override
  String get aboutUsageSpatial => '空间声场';

  @override
  String get aboutUsageVirtualDriver => '虚拟驱动';

  @override
  String get aboutUsageAsioSync => 'ASIO 同步';

  @override
  String get aboutUsageVisualizer => '可视化';

  @override
  String get aboutUsageMilkdrop => 'MilkDrop 引擎';

  @override
  String get aboutUsageAppRef => '应用参考';

  @override
  String get aboutOpenFailed => '链接打开失败，请手动访问';

  @override
  String get pageHomeEyebrow => '控制台';

  @override
  String get pageHomeTitle => '引擎总览';

  @override
  String get pageEffectsEyebrow => '效果链';

  @override
  String get pageEffectsTitle => '音效控制';

  @override
  String get pageVisualizerEyebrow => '分析器';

  @override
  String get pageVisualizerTitle => '实时频谱';

  @override
  String get pageSettingsTitle => '设置';

  @override
  String get statusLabel => '状态';

  @override
  String get levelsTitle => '电平';

  @override
  String get peakLabel => '峰值';

  @override
  String get visualizerSettingsTip => '可视化设置';

  @override
  String get visualizerShowLyricsTip => '显示歌词';

  @override
  String get visualizerHideLyricsTip => '隐藏歌词';

  @override
  String get visualizerLyricsNoMedia => '未检测到正在播放的媒体';

  @override
  String get visualizerLyricsNoMediaHint => '在系统中播放音乐后，歌词会自动匹配并滚动显示';

  @override
  String get visualizerLyricsSearching => '正在检索歌词…';

  @override
  String get visualizerLyricsSearchingHint => '正在为当前曲目匹配在线歌词';

  @override
  String get visualizerLyricsNotFound => '未找到匹配的歌词';

  @override
  String get visualizerLyricsNotFoundHint => '可在右上角重新获取，或选择本地 LRC 文件手动加载';

  @override
  String get visualizerLyricsReady => '歌词已加载';

  @override
  String get visualizerLyricsRetry => '重新获取';

  @override
  String get visualizerLyricsPickLocal => '本地 LRC';

  @override
  String get visualizerLyricsPickLocalTitle => '选择本地 LRC 歌词文件';

  @override
  String get visualizerLyricsPickLocalPrompt => '请输入或粘贴 .lrc 歌词文件的完整路径：';

  @override
  String get visualizerLyricsUnsupported => '当前平台暂不支持系统媒体会话';

  @override
  String get visualizerLyricsUnsupportedHint => '仍可在右上角选择本地 LRC 文件手动加载歌词';

  @override
  String get visualizerLyricsGrantAccess => '授予通知使用权';

  @override
  String get visualizerLyricsPermissionHint => 'Android 需要「通知使用权」才能读取正在播放的歌曲信息';

  @override
  String get visualizerLyricsSource => '歌词来源';

  @override
  String get visualizerLyricsSourceInfo => '自动按顺序尝试各在线歌词库；也可固定使用某一个来源';

  @override
  String get visualizerLyricsSourceAuto => '自动（依次回退）';

  @override
  String get visualizerLyricsSourceLrclib => 'LrcLib';

  @override
  String get visualizerLyricsSourceNetease => '网易云音乐';

  @override
  String get visualizerLyricsSourceQq => 'QQ 音乐';

  @override
  String get visualizerLyricsSourceKugou => '酷狗音乐';

  @override
  String get visualizerLyricsCalibrate => '校准到这一行';

  @override
  String get visualizerResetPeakTip => '重置峰值保持';

  @override
  String get visualizerDisplayRestoreTip => '还原：标准页面布局';

  @override
  String get visualizerDisplayStageTip => '软件全屏：视效铺满应用窗口';

  @override
  String get visualizerDisplayImmersiveTip => '仅视效全屏：隐藏导航与电平，只留视觉内容（Esc 逐级退出）';

  @override
  String get visualizerDrawerTitle => '可视化设置';

  @override
  String get visualizerScopeGlobal => '全局设置';

  @override
  String get visualizerScopePreset => '当前预设';

  @override
  String get visualizerScopePresetInherit => '当前方案沿用全局设置，在此调整后将单独记住。';

  @override
  String get visualizerScopePresetActive => '当前方案使用单独设置，与全局互不影响。';

  @override
  String get visualizerScopeFollowGlobal => '恢复跟随全局';

  @override
  String get visualizerDrawerCloseTip => '关闭设置';

  @override
  String get visualizerSectionPalette => '色彩主题';

  @override
  String get visualizerSectionPaletteInfo => '选择频谱与波形配色方案';

  @override
  String get visualizerSectionDynamics => '动态与阻尼';

  @override
  String get visualizerSectionDynamicsInfo => '调节音频能量响应灵敏度与衰减物理';

  @override
  String get visualizerSectionVisuals => '画面与参考线';

  @override
  String get visualizerSectionVisualsInfo => '微调辉光、网格与刻度';

  @override
  String get visualizerSectionLyrics => '歌词与字幕';

  @override
  String get visualizerSectionLyricsInfo => '配置同步滚动歌词显示';

  @override
  String get visualizerSensitivity => '灵敏度';

  @override
  String get visualizerSensitivityInfo => '音频能量放大倍率，决定视觉跳动幅度';

  @override
  String get visualizerDecay => '衰减阻尼';

  @override
  String get visualizerDecayInfo => '峰值与频谱下落时的空气阻尼阻力';

  @override
  String get visualizerGravity => '重力';

  @override
  String get visualizerGravityInfo => '把峰值持续拉向底部的重力加速度';

  @override
  String get visualizerBloom => '磷光辉光';

  @override
  String get visualizerBloomInfo => '阴极射线余辉与 LED 光晕强度';

  @override
  String get visualizerLineWidth => '线条粗细';

  @override
  String get visualizerLineWidthInfo => '示波光束、相位曲线与向量线的描边宽度';

  @override
  String get visualizerBandsDensity => '频段密度';

  @override
  String get visualizerBandsDensityInfo => '选择 32 或 64 频段分辨率';

  @override
  String get visualizerToggleGrid => '参考网格';

  @override
  String get visualizerToggleGridInfo =>
      '显示 100Hz / 1kHz / 10kHz 倍频程与水平 dB 参考线';

  @override
  String get visualizerTogglePeaks => '峰值保持线';

  @override
  String get visualizerTogglePeaksInfo => '在频谱柱顶部保留重力回落的峰值线';

  @override
  String get visualizerToggleDbScale => 'dBFS 刻度';

  @override
  String get visualizerToggleDbScaleInfo => '在右侧边框显示 0 至 -60 dBFS 声压刻度';

  @override
  String get visualizerToggleLyrics => '歌词叠加';

  @override
  String get visualizerToggleLyricsInfo => '在视效舞台上叠加同步歌词';

  @override
  String get visualizerToggleTranslation => '双语翻译';

  @override
  String get visualizerToggleTranslationInfo => '在歌词主行下方显示可用译文（需先开启歌词）';

  @override
  String get visualizerResetDefaults => '恢复出厂设置';

  @override
  String get visualizerResetDefaultsTip => '将所有可视化参数恢复为默认值';

  @override
  String get visualizerStyleBars => '频谱柱';

  @override
  String get visualizerStyleOscilloscope => '示波器';

  @override
  String get visualizerStyleGoniometer => '相位仪';

  @override
  String get visualizerStyleCyberGrid => '赛博网格';

  @override
  String get visualizerStylePulseOrb => '脉冲星云';

  @override
  String get visualizerStyleAurora => '极光飘带';

  @override
  String get visualizerStyleTunnel => '霓虹隧道';

  @override
  String get visualizerStyleHarmonicWarp => '极坐标谐波';

  @override
  String get visualizerStyleMilkdrop => 'MilkDrop（模拟）';

  @override
  String get visualizerStyleFluid => '流体动力学';

  @override
  String get visualizerStyleTornado => '粒子龙卷风';

  @override
  String get visualizerStyleNebulaFlow => '星云';

  @override
  String get visualizerStyleProjectM => 'MilkDrop (projectM)';

  @override
  String get visualizerMilkdropSection => 'MilkDrop 脚本预设 (.milk)';

  @override
  String get visualizerPickMilkdropFile => '打开预设';

  @override
  String get visualizerPresetLoadFailed => '这个预设没能加载出来，先用备用效果显示，换个预设试试';

  @override
  String get visualizerPickMilkdropFolder => '导入文件夹';

  @override
  String get visualizerOpenPresetAction => '打开';

  @override
  String get visualizerImportFolderAction => '导入';

  @override
  String get visualizerCategoryNative => '原生视效';

  @override
  String get visualizerCategoryMilkdrop => 'MilkDrop 预设';

  @override
  String get visualizerEngineNativeActive => 'libprojectM 硬件加速已就绪';

  @override
  String get visualizerEngineFallbackActive => '内置着色器拓扑模拟';

  @override
  String get visualizerDrawerSectionStyle => '视效模式与预设';

  @override
  String get visualizerMilkdropPresetEmpty => '点击下方按钮导入 .milk 预设脚本或预设包文件夹';

  @override
  String get visualizerMilkdropPresetBuiltin => '内置精选';

  @override
  String get visualizerThemeSystem => '跟随系统';

  @override
  String get visualizerThemeNeonCyber => '赛博霓虹';

  @override
  String get visualizerThemeAmberTube => '琥珀电子管';

  @override
  String get visualizerThemeMatrixGreen => '矩阵磷光';

  @override
  String get visualizerThemeAuroraGlow => '极光';

  @override
  String get visualizerThemeEmeraldMist => '翡翠雾';

  @override
  String get themeSwitchTip => '切换配色方案';

  @override
  String get heroHintProcessing => '音频正流经效果链，改动即时生效';

  @override
  String get heroHintIdle => '从下方选择音源开始处理';

  @override
  String get stereoWidenHint => '扩展度已做安全上限保护：过高比例会剥离中置人声（类卡拉OK效应），导致声像空洞';

  @override
  String get railCollapseTip => '收起导航栏';

  @override
  String get railExpandTip => '展开导航栏';

  @override
  String get navLiveprog => '脚本';

  @override
  String get lpUnload => '卸载';

  @override
  String get lpStatusOk => '运行中';

  @override
  String get lpStatusIdle => '未加载';

  @override
  String get lpStatusError => '编译失败';

  @override
  String get lpErrInitMissing => '缺少 @init 段';

  @override
  String get lpErrInitSyntax => '@init 段语法错误';

  @override
  String get lpErrSampleMissing => '缺少 @sample 段';

  @override
  String get lpErrSampleSyntax => '@sample 段语法错误';

  @override
  String get lpBlockedByLint => '先修复标红的结构问题再编译';

  @override
  String get lpCodeMismatch => '预设存档时的脚本与当前代码不一致，滑块值可能对不上号';

  @override
  String get lpCompiling => '编译中…';

  @override
  String lpCompileTook(String t) {
    return '上次编译耗时 $t';
  }

  @override
  String get lpCompileSlow => '偏慢，连击应用可能卡音频';

  @override
  String lpSkipped(int n) {
    return '$n 个超限或损坏的文件已跳过';
  }

  @override
  String get lpDeleteTitle => '删除脚本';

  @override
  String get lpDeleteBody => '确定删除该脚本文件吗？不可撤销。';

  @override
  String get lpDeleteAction => '删除';

  @override
  String get lpRenameTitle => '重命名脚本';

  @override
  String get lpCompiledIdle => '点击顶栏应用生效';

  @override
  String get lpLibraryEmpty => '库为空 — 用下方名称框保存当前代码';

  @override
  String get lpSave => '已保存到库';

  @override
  String get lpApoDialogTitle => '导入 EqualizerAPO 预设 (.txt)';

  @override
  String get lpApoDialogDesc => '将 EqualizerAPO / Peace 参量均衡文本转换为高性能 EEL2 脚本';

  @override
  String get lpApoOpenFile => '打开 .txt 文件';

  @override
  String get lpApoImportFile => '导入APO文件';

  @override
  String get lpApoPasteHint =>
      '在此粘贴 EqualizerAPO 配置文本（例如 Filter: ON PK Fc 1000 Hz Gain -3.0 dB Q 1.41）...';

  @override
  String get lpApoSwapChannels => '声道互换';

  @override
  String get lpApoInvertPolarity => '极性反转';

  @override
  String lpApoFiltersDetected(int n) {
    return '检测到 $n 个滤波器';
  }

  @override
  String lpApoPreampDetected(String gain) {
    return '前级增益: $gain dB';
  }

  @override
  String get lpApoApply => '填入编辑器';

  @override
  String get lpApoOutputTooLarge => '生成脚本超过引擎 256 KB 上限，请减少滤波器或拆分预设。';

  @override
  String get lpApoPreview => '生成的 EEL2 代码预览';

  @override
  String get lpFind => '查找';

  @override
  String get lpReplace => '替换';

  @override
  String get lpReplaceAll => '全部替换';

  @override
  String get lpFindNext => '下一个';

  @override
  String get lpFindPrev => '上一个';

  @override
  String get lpMatchCase => '区分大小写';

  @override
  String lpMatchCount(int current, int total) {
    return '第 $current 项，共 $total 项';
  }

  @override
  String get lpNoMatches => '无匹配项';

  @override
  String get lpOutline => '代码大纲';

  @override
  String get lpOutlineEmpty => '未找到段指令或函数声明';

  @override
  String get lpTemplates => '代码模板向导';

  @override
  String get lpTemplatesDesc => '选择标准音频 DSP 起步模板，加速算法开发';

  @override
  String get lpTemplateUse => '应用此模板';

  @override
  String get lpManualSearchHint => '搜索 80+ EEL2 内置函数、关键字、寄存器...';

  @override
  String get lpManualInsert => '插入到光标处';

  @override
  String get lpManualParamTitle => '参数列表';

  @override
  String get lpManualReturnTitle => '返回值';

  @override
  String get lpManualExampleTitle => '应用示例';

  @override
  String get lpAllCategories => '全部';

  @override
  String get convTitle => '脉冲响应';

  @override
  String get convOpenIr => '打开 IR 文件';

  @override
  String get convClear => '清除 IR';

  @override
  String get ddcClear => '清除滤波器';

  @override
  String get ddcClearVdc => '清除 VDC';

  @override
  String get convNoIr => '未加载脉冲文件（支持 WAV / FLAC；含格式嗅探、尺寸限额与健全性校验）';

  @override
  String get convResampled => '源采样率与设备不同，已自动重采样';

  @override
  String get fvDecayLabel => '衰减';

  @override
  String get fvDampLabel => '阻尼';

  @override
  String get fvDryLabel => '干声';

  @override
  String get presetTitle => '预设';

  @override
  String get presetHint =>
      '保存/载入引擎全量参数快照（配置目录下 presets/）；T2 效果在音乐档下会被守卫拒绝（诚实提示）';

  @override
  String get presetSave => '保存当前';

  @override
  String get presetSaved => '预设已保存';

  @override
  String get presetSaveFail => '保存失败（名称非法或磁盘不可写）';

  @override
  String get presetDirtyBadge => '自定义（未保存）';

  @override
  String get presetDeleted => '预设已删除';

  @override
  String get presetDeleteFail => '删除失败（文件可能被占用或已不存在）';

  @override
  String get navPlugins => '插件';

  @override
  String get navChain => '处理链';

  @override
  String get convMix => '混合比例';

  @override
  String get ddcTitle => 'VDC 空间校正';

  @override
  String get ddcOpen => '打开 VDC 文件';

  @override
  String get ddcNoFile => '未加载校正文件（.vdc：耳机/扬声器空间校正系数，兼容蝰蛇音效 DDC）';

  @override
  String get ddcLoaded => '已加载';

  @override
  String get advanced => '高级';

  @override
  String get tubeTitle => '电子管模拟器';

  @override
  String get tubeHint =>
      '模拟经典电子管放大器与开盘磁带机的非线性饱和特性。通过注入富有音乐感的偶次与奇次泛音，消除数字音频生硬冷涩感，赋予声音温润、饱满的模拟胶片暖色调。';

  @override
  String get spatialReverbTitle => '空间混响';

  @override
  String get reverbCustom => '自定义';

  @override
  String get reverbRoomSize => '声场尺寸';

  @override
  String get reverbStereoWidth => '声场宽度';

  @override
  String get reverbMix => '混响干湿比';

  @override
  String get eqMultiBand => '多段图形均衡器';

  @override
  String eqBands(int n) {
    return '$n段';
  }

  @override
  String get eqFlat => '平直复位';

  @override
  String get eqBypass => '旁路对比';

  @override
  String get eqResetShort => '复位';

  @override
  String get eqBypassShort => '旁路';

  @override
  String get eqPresetLabel => '预设';

  @override
  String get eqTapEditHint => '点击频谱调整';

  @override
  String get eqEditDone => '完成';

  @override
  String get eqQFactor => 'Q值锐度';

  @override
  String get eqFilterType => '滤波器架构';

  @override
  String get eqInterpolation => '插值算法';

  @override
  String get bassIntensity => '低音增强强度';

  @override
  String get bassMode => '低音增强模式';

  @override
  String get bassModeDynamic => '自然低音';

  @override
  String get bassModeShelf => '纯净低音';

  @override
  String get bassModeHarmonic => '超重低音';

  @override
  String get bassModeTooltip =>
      '低音增强声学模式：\n• 自然低音：纯线性动态低频增益，无谐波渲染，保留原生打击瞬态\n• 纯净低音：注入适量偶次谐波，增强中低频饱满度与结像轮廓\n• 超重低音：深度次谐波合成与能量共振，使紧凑型耳机/音箱重现深潜体感';

  @override
  String get bassCutoff => '截止频率';

  @override
  String get bassHarmonics => '谐波注入量';

  @override
  String get bassHarmonicsInfo =>
      '心理声学低音：为低频带合成谐波，让小单元也能听见深低音。离散多声道模式下对每个声道独立处理。';

  @override
  String get bassBlend => '谐波混合比';

  @override
  String get bassSubFloor => '下潜保护切除';

  @override
  String get tubeDrive => '饱和驱动度';

  @override
  String get tubeStyle => '电子管音色风格';

  @override
  String get tubeStyleTriode => '经典三极管';

  @override
  String get tubeStylePentode => '现代五极管';

  @override
  String get tubeStyleTape => '模拟磁带温润';

  @override
  String get tubeCompensation => '输出电平补偿';

  @override
  String get tubeMix => '干湿混合比';

  @override
  String get dlgCancel => '取消';

  @override
  String get dlgSave => '保存';

  @override
  String get dlgClose => '关闭';

  @override
  String get dlgUnload => '卸载';

  @override
  String get memTitle => '会话与配置';

  @override
  String get memHint => '会话和设置都只存在这台设备上。';

  @override
  String get memAutoRestore => '启动时恢复上次会话';

  @override
  String memDir(String path) {
    return '配置存储目录: $path';
  }

  @override
  String memDataDir(String path) {
    return '数据存储目录: $path';
  }

  @override
  String get memClear => '清除会话记忆';

  @override
  String get memCleared => '已清除会话记忆，下次启动使用默认设置';

  @override
  String get memReset => '恢复默认配置';

  @override
  String get memResetDone => '配置已恢复默认';

  @override
  String get sysTitle => '系统';

  @override
  String get sysHint => '修改后立即生效';

  @override
  String get sysTray => '关闭时隐藏到托盘';

  @override
  String get sysTrayHint => '音频继续播放；退出请用托盘菜单';

  @override
  String get sysTrayHintOff => '点关闭按钮直接退出应用';

  @override
  String get sysAutostart => '开机自启';

  @override
  String get trayShow => '显示主窗口';

  @override
  String get trayQuit => '退出';

  @override
  String get sysAutostartHint => '登录后自动启动，驻留在系统托盘';

  @override
  String get sysAutostartFailed => '开机自启设置失败';

  @override
  String get latUnmeasured => '未测量';

  @override
  String latTipMeasured(String text) {
    return '组件处理延迟（脉冲响应实测）: $text\n点击 ↻ 重新测量（约数十毫秒，不影响正在播放的音频）';
  }

  @override
  String get latTipProbing => '正在测量组件延迟…';

  @override
  String get latTipUnmeasured => '尚未测量该组件的延迟\n点击 ↻ 执行一次脉冲响应实测（约数十毫秒）';

  @override
  String latTipEstimated(String text) {
    return '估算值（非实测）: $text\n来自标称表或解析推算，未经脉冲响应测量';
  }

  @override
  String get eqBypassOn => '旁路生效中 (Bypass)';

  @override
  String get eqFilterMinphase => '最小相位 FIR';

  @override
  String get eqFilterIir6 => '6阶 IIR';

  @override
  String get eqFilterIir12 => '12阶 IIR';

  @override
  String get eqInterpMakima => 'Makima (平滑防冲)';

  @override
  String get eqInterpPchip => 'PCHIP (单调保形)';

  @override
  String get eqPresetFlat => '平直 (Flat)';

  @override
  String get eqPresetPop => '流行 (Pop)';

  @override
  String get eqPresetRock => '摇滚 (Rock)';

  @override
  String get eqPresetJazz => '爵士 (Jazz)';

  @override
  String get eqPresetClassical => '古典 (Classical)';

  @override
  String get eqPresetVocal => '人声增强 (Vocal)';

  @override
  String get eqPresetSmile => '微笑增强 (V-Shape)';

  @override
  String get eqPresetBass => '低音强化 (Bass+)';

  @override
  String get eqPresetTreble => '高音清晰 (Treble+)';

  @override
  String get eqPresetCustom => '自定义 (Custom)';

  @override
  String get eqPresetPick => '选择 EQ 风格预设';

  @override
  String get eqQTip => 'Q-Factor 滤波器锐度 (0.3 ~ 10.0)\n垂直拖动调节 · 双击复位 1.41';

  @override
  String get stGate => '噪声门';

  @override
  String get stFilter => '滤波器';

  @override
  String get filterHint => '链头第一道整形：HP 去隆隆声，LP/BP 按需';

  @override
  String get filterType => '类型';

  @override
  String get filterHP => '高通';

  @override
  String get filterLP => '低通';

  @override
  String get filterBP => '带通';

  @override
  String get filterFreq => '频率';

  @override
  String get filterQ => 'Q 值';

  @override
  String get gateHint => '滤波器与齿音消除之后的第三道：低于阈值的背景噪声被压掉，attack/release 控制开关速度';

  @override
  String get gateThreshold => '阈值';

  @override
  String get gateAttack => '开启时间';

  @override
  String get gateRelease => '释放时间';

  @override
  String get gateAutoGain => '自动增益补偿';

  @override
  String get deesserTitle => '齿音消除';

  @override
  String get deesserFreq => '齿音频段';

  @override
  String get deesserAmount => '压制强度';

  @override
  String get deesserThreshold => '阈值';

  @override
  String get stHaas => '差分环绕';

  @override
  String get stExciter => '激励器';

  @override
  String get stLoudness => '响度补偿';

  @override
  String get dyneqTitle => '动态均衡器';

  @override
  String get dyneqHint => '三段全参数动态均衡：频段能量超阈后自动衰减，阈下只做静态整形';

  @override
  String get dyneqBandLow => '低频段';

  @override
  String get dyneqBandMid => '中频段';

  @override
  String get dyneqBandHigh => '高频段';

  @override
  String get dyneqFreq => '频率';

  @override
  String get dyneqQ => 'Q 值';

  @override
  String get dyneqGain => '静态增益';

  @override
  String get dyneqRange => '动态量';

  @override
  String get dyneqThreshold => '阈值';

  @override
  String get dyneqAttack => '启动时间';

  @override
  String get dyneqRelease => '释放时间';

  @override
  String get loudnessAmount => '补偿强度';

  @override
  String get exciterAmount => '谐波量';

  @override
  String get exciterHifreq => '取频点';

  @override
  String get exciterEven => '偶次谐波';

  @override
  String get exciterEvenInfo => '在生成的谐波中混入偶次谐波（2 次、4 次），音色更暖、带电子管味。0 时只有奇次谐波。';

  @override
  String get exciterHifreqInfo => '只取该频率以上成分做谐波。MP3 缺高频时往低调，齿音重时往高调。';

  @override
  String get haasDelay => '延迟量';

  @override
  String get haasMix => '差分混合比';

  @override
  String get haasSide => '延迟侧';

  @override
  String get haasSideRight => '右声道';

  @override
  String get haasSideLeft => '左声道';

  @override
  String get fxCatSpatial => '空间效果';

  @override
  String get fxCatStereoOnly => '立体声专用';

  @override
  String get fxCatLate => '激励与输出';

  @override
  String get spatialTitle => '空间音效';

  @override
  String get spatialHint =>
      '参数化 HRTF + 早期反射的虚拟声场；支持用户导入 HRIR、5.1.2 顶置声道、头部跟随与 3D 环绕。晚期混响仍由混响卡独立承担。';

  @override
  String get spatialStyle => '风格';

  @override
  String get spatialStyleInfo => '精选空间声学预设：一键应用预置的房间反射、扬声器张角与人声对白聚焦参数。';

  @override
  String get spatialStyleCinema => '影院';

  @override
  String get spatialStyleImaging => '定位';

  @override
  String get spatialStyleNeutral => '中性';

  @override
  String get spatialStyleCustom => '自定义';

  @override
  String get spatialRoom => '房间';

  @override
  String get spatialWidth => '张角';

  @override
  String get spatialCenter => '中置';

  @override
  String get spatialOutGain => '输出';

  @override
  String get spatialAutoGain => '自动增益';

  @override
  String get spatialMix => '空间化比例';

  @override
  String get spatialMixInfo => '干声与空间声的混合比例。0% 等同旁路，100% 为完整虚拟声场';

  @override
  String get spatialElevation => '高度';

  @override
  String get spatialElevationInfo =>
      '全局高度线索：叠加到各虚拟源（含 5.1.2 的 TFL/TFR）并调整耳廓仰角提示。';

  @override
  String get spatialBinaural => '多声道虚拟环绕';

  @override
  String get spatialBinauralInfo =>
      '耳机输出目标下，把 4/5.1/6.1/7.1/5.1.2 全部声道渲染为双耳立体声（FL/FR 输出；LFE 低通混入；其余声道不单独输出），并接管设置页的「声道模式」。扬声器输出目标下本开关不生效，保持物理多声道输出。';

  @override
  String get spatialOutput => '输出目标';

  @override
  String get spatialOutputInfo =>
      '引擎按此目标选择渲染路径。耳机：允许多声道双耳虚拟环绕；扬声器：保持物理多声道输出并忽略双耳开关；自动：沿用旧行为（不改变现有路由）。';

  @override
  String get spatialOutputAuto => '自动';

  @override
  String get spatialOutputHeadphones => '耳机';

  @override
  String get spatialOutputSpeakers => '扬声器';

  @override
  String get spatialBinauralUnavailable =>
      '多声道虚拟环绕仅在输出目标为耳机、且工作声道 ≥ 4 时可用；扬声器目标下由物理多声道输出。';

  @override
  String get spatialHintBinauralAll =>
      '双耳渲染：全部输入声道经 HRTF/房间混成 FL/FR 双耳输出（LFE 低通混入）。';

  @override
  String get spatialHintMatrixPath =>
      '矩阵路径：先折叠为立体声；耳机目标下本卡作用于折叠后的 L/R，扬声器目标下虚拟器被跳过以保持物理多声道。';

  @override
  String get spatialMotion => '声像运动';

  @override
  String get spatialMotionInfo =>
      '无=固定正前方；头部跟随=按头部朝向/跟踪器旋转声场；3D 环绕=引擎按速度自动旋转声像。';

  @override
  String get spatialMotionNone => '无';

  @override
  String get spatialMotionHead => '头部跟随';

  @override
  String get spatialMotionOrbit => '3D 环绕';

  @override
  String get spatialMotionNoneInfo => '声像固定正前方，不随头部或时间变化。';

  @override
  String get spatialMotionSpeed => '旋转速度';

  @override
  String get spatialMotionSpeedInfo => '3D 环绕角速度（°/s）；0 为静止，负值反向旋转（逆时针）。';

  @override
  String get spatialMotionDirection => '旋转方向';

  @override
  String get spatialMotionCw => '顺时针';

  @override
  String get spatialMotionCcw => '逆时针';

  @override
  String get spatialMotionOrbitInfo =>
      '引擎在方位旋转的同时叠加 ±18° 仰角摆动，形成立体环绕（不依赖外部跟踪器）。';

  @override
  String get spatialHeadTrack => '自动跟随';

  @override
  String get spatialHeadTrackInfo =>
      '开启后接收 OpenTrack UDP 姿态（端口可在输入框修改；只监听本机回环地址，OpenTrack 须与本程序在同一台机器上运行）；无数据时保持 0°。关闭时使用手动角度。';

  @override
  String get spatialHeadAzim => '水平朝向';

  @override
  String get spatialHeadAzimInfo => '手动水平角；自动跟随时由外部数据覆盖。';

  @override
  String get spatialHeadPitch => '垂直朝向';

  @override
  String get spatialHeadPitchInfo => '手动垂直角（第二自由度）；自动跟随时由外部数据覆盖。';

  @override
  String get spatialHeadPort => '端口';

  @override
  String get spatialHeadNoData => '自动跟随时若端口无数据，头部保持 0°；滑块不可手动修改。';

  @override
  String get spatialHeadRoll => '头部侧倾';

  @override
  String get spatialHeadRollInfo => '头部侧倾角；近似为双耳增益倾斜，OpenTrack 6DoF 数据会覆盖。';

  @override
  String get spatialHeadPortInvalid => '端口须为 1–65535 的整数';

  @override
  String get spatialHeadRecenter => '头部回中';

  @override
  String get spatialDistance => '源距离';

  @override
  String get spatialDistanceInfo => '虚拟声源距离/空气吸收：0% 保持旧行为；增大时直达声衰减、高频随距离变暗。';

  @override
  String get spatialLateSend => '空间混响送量';

  @override
  String get spatialLateSendInfo =>
      '空间组件自带的双耳晚期混响送量（独立于混响卡）；0% 关闭。用于补齐耳机声场的外化感与尾韵。';

  @override
  String get spatialHrtfTitle => '用户 HRIR';

  @override
  String get spatialHrtfImportTitle => '选择 HRIR 目录（含 manifest.json）';

  @override
  String get spatialHrtfImport => '导入 HRIR';

  @override
  String get spatialHrtfClear => '移除';

  @override
  String get spatialHrtfHint =>
      '选择包含 manifest.json 与方向 WAV 的目录；仓库不内置任何第三方 HRIR。';

  @override
  String spatialHrtfLoaded(String name, int count, int taps) {
    return '$name · $count 个方向 · $taps taps';
  }

  @override
  String get spatialHrtfLocalOnly => 'HRIR 导入仅支持本地引擎模式（System APO 请切回本地引擎）';

  @override
  String spatialHrtfShapeError(String detail) {
    return 'HRIR 数据形状不符，已拒收：$detail';
  }

  @override
  String get hrtfErrDirMissing => '目录不存在';

  @override
  String get hrtfErrManifestMissing => '缺少 manifest.json';

  @override
  String hrtfErrManifestReadFailed(String detail) {
    return 'manifest.json 读取失败: $detail';
  }

  @override
  String hrtfErrManifestTooLarge(String size, String max) {
    return 'manifest.json 过大（$size B > $max B）';
  }

  @override
  String get hrtfErrManifestNotObject => 'manifest.json 必须是对象';

  @override
  String hrtfErrManifestParseFailed(String detail) {
    return 'manifest.json 解析失败: $detail';
  }

  @override
  String get hrtfErrVersionUnsupported => 'manifest.version 必须为 1';

  @override
  String get hrtfErrDirectionsEmpty => 'directions 不能为空';

  @override
  String hrtfErrDirectionsTooMany(String count, String max) {
    return '方向数 $count 超过上限 $max';
  }

  @override
  String hrtfErrDirectionNotObject(String index) {
    return 'directions[$index] 不是对象';
  }

  @override
  String hrtfErrDirectionAngleType(String index) {
    return 'directions[$index].az/el 必须是数字';
  }

  @override
  String hrtfErrDirectionAngleRange(String index) {
    return 'directions[$index] 角度越界';
  }

  @override
  String hrtfErrDirectionFileChannels(String index, String channels) {
    return 'directions[$index].file 必须是双声道 WAV（L/R），当前 ${channels}ch';
  }

  @override
  String hrtfErrDirectionPairMissing(String index) {
    return 'directions[$index] 需要 file 或 left+right';
  }

  @override
  String hrtfErrDirectionPairRateMismatch(String index) {
    return 'directions[$index] L/R 采样率不一致';
  }

  @override
  String hrtfErrSampleRateMismatch(String a, String b) {
    return '各方向 WAV 采样率必须一致（$a vs $b）';
  }

  @override
  String get hrtfErrTapsInvalid => 'taps 非法';

  @override
  String hrtfErrTapsTooLarge(String max) {
    return 'taps 必须 ≤ $max';
  }

  @override
  String get hrtfErrFileTooShort => 'HRIR 文件过短';

  @override
  String get hrtfErrFileMagicMismatch => 'HRIR 文件 magic 不匹配';

  @override
  String get hrtfErrFileVersionUnsupported => 'HRIR 文件版本不支持';

  @override
  String get hrtfErrFileDirectionsInvalid => 'HRIR 方向数非法';

  @override
  String get hrtfErrFileTapsInvalid => 'HRIR taps 非法';

  @override
  String get hrtfErrFileTruncated => 'HRIR 文件数据不完整';

  @override
  String get hrtfErrFileTooLarge => 'HRIR 文件过大';

  @override
  String get hrtfErrFileSampleRateInvalid => 'HRIR 采样率非法';

  @override
  String get hrtfErrFileNonFinite => 'HRIR 文件含非有限值';

  @override
  String get hrtfErrFileAngleRange => 'HRIR 方向角度越界';

  @override
  String hrtfErrPathOutsidePackage(String path) {
    return '文件路径必须位于 HRIR 包内: $path';
  }

  @override
  String hrtfErrPathEscapesDir(String path) {
    return '文件路径越出 HRIR 目录: $path';
  }

  @override
  String hrtfErrWavMissing(String path) {
    return 'WAV 不存在: $path';
  }

  @override
  String hrtfErrWavUnreadable(String path, String detail) {
    return 'WAV 不可访问: $path ($detail)';
  }

  @override
  String hrtfErrWavTooLarge(String size, String max, String path) {
    return 'WAV 过大（${size}B > ${max}B）: $path';
  }

  @override
  String hrtfErrWavTooShort(String path) {
    return 'WAV 过短: $path';
  }

  @override
  String hrtfErrNotWav(String path) {
    return '不是 WAV: $path';
  }

  @override
  String hrtfErrWavMissingChunks(String path) {
    return 'WAV 缺少 fmt/data: $path';
  }

  @override
  String hrtfErrWavChannelsUnsupported(String path) {
    return '只支持单/双声道 WAV: $path';
  }

  @override
  String hrtfErrWavFormatUnsupported(String path) {
    return '只支持 PCM/float WAV: $path';
  }

  @override
  String hrtfErrWavSampleRateInvalid(String rate, String path) {
    return 'WAV 采样率非法（$rate，需 8000–192000）: $path';
  }

  @override
  String get hrtfErrWavBitDepthInvalid => 'WAV 位深非法';

  @override
  String hrtfErrWavNoFrames(String path) {
    return 'WAV 无完整采样帧: $path';
  }

  @override
  String hrtfErrWavNonFinite(String path) {
    return 'WAV 含非有限采样（NaN/Inf）: $path';
  }

  @override
  String get hrtfErrFloatWavBitsUnsupported => 'float WAV 仅支持 32/64 位';

  @override
  String hrtfErrPcmBitsUnsupported(String bits) {
    return '不支持 $bits 位 PCM';
  }

  @override
  String get hrtfErrImportTimeout => 'HRIR 导入超时：引擎未回执';

  @override
  String hrtfErrSaveFailed(String detail) {
    return '保存 HRIR profile 失败: $detail';
  }

  @override
  String hrtfErrRestoreFailed(String detail) {
    return '恢复 HRIR profile 失败: $detail';
  }

  @override
  String hrtfErrDeleteFailed(String detail) {
    return 'HRIR profile 文件删除失败（重启后可能被恢复）：$detail';
  }

  @override
  String get spatialHrtfError => 'HRIR 错误';

  @override
  String get spatialHrtfUse => '使用导入 HRIR';

  @override
  String get spatialHrtfUseInfo => '开启时用导入 HRIR 替换参数化 HRTF；无 profile 时自动回退。';

  @override
  String get src51Fold => '混缩';

  @override
  String get src51Pass => '直通';

  @override
  String get src51Hint => '多声道文件：混缩 = 送进引擎处理；直通 = 绕过引擎原样播放。输出设备声道不够时自动混缩。';

  @override
  String get bassmonoFreq => '低音单声道分频';

  @override
  String get stArbmag => '任意响应 EQ';

  @override
  String get stScript => '脚本';

  @override
  String get chainTitle => '处理链';

  @override
  String get chainOrderTitle => '处理顺序';

  @override
  String get chainOrderHint =>
      '拖拽调整信号处理先后（自上而下）；改动后点\"应用\"。支持独立旁路/启用单节点；右侧显示每节点实时双声道电平。';

  @override
  String get chainOrderMcHint => '离散多声道模式下处理顺序由引擎固定，当前仅支持节点旁路/启用；右侧显示实时电平。';

  @override
  String get chainReset => '恢复默认';

  @override
  String get chainReserved => '预留';

  @override
  String get chainGrpInput => '输入整形';

  @override
  String get chainGrpTone => '音色与动态';

  @override
  String get chainGrpEqScript => '均衡与脚本';

  @override
  String get chainGrpSound => '声场';

  @override
  String get chainGrpSpatial => '空间';

  @override
  String get chainGrpOut => '输出段';

  @override
  String get lpManual => '参考手册';

  @override
  String get exciterMode => '模式';

  @override
  String get exciterModeTooltip => '通过非线性传递函数产生高频泛音与丰富谐波，补偿高频衰减，重塑空气感与通透细节。';

  @override
  String get exciterAmountInfo =>
      '控制注入的高频谐波与原信号的混合比例。适度提升可显著增加声音光泽度，过高可能产生毛刺感。';

  @override
  String get eqModeLabel => '模式';

  @override
  String get eqModeTooltip =>
      '频段模式切换。在频谱画布中上下拖动节点调整增益，双击复位为 0dB，右侧调节选定频点的 Q 值锐度。';

  @override
  String get haasSideTooltip =>
      'Haas 效应差分环绕：将单侧声道延迟 0~25ms，利用双耳到达时间差在耳机中营造自然脱箱的环绕包围感。';

  @override
  String get inputGate => '输入门控';

  @override
  String get inputGain => '总输入增益';

  @override
  String get channelBalanceHint => '每个声道单独控制，默认100%。最终每个声道音量 = 总输入增益 × 该声道控制。';

  @override
  String get channelLeft => '左声道 (L)';

  @override
  String get channelRight => '右声道 (R)';

  @override
  String get inputStageIn => 'DSP输入';

  @override
  String get inputStageOut => 'DSP输出';

  @override
  String get inputMeterIn => '输入';

  @override
  String get inputMeterOut => '输出';

  @override
  String get chainStagePreDsp => 'DSP 前置';

  @override
  String get chainStagePreVendor => 'DSP 主音效链前置';

  @override
  String get chainStagePostVendor => 'DSP 主音效链后置';

  @override
  String get chainStagePostReverb => '混响后置';

  @override
  String get chainStagePostLimiter => '限幅后置';

  @override
  String chainSlotActive(int n, String name, String fmt) {
    return '插槽 $n：$name ($fmt)';
  }

  @override
  String chainSlotEmpty(int n) {
    return '插槽 $n：未挂载插件';
  }

  @override
  String get chainSlotBypassed => '已旁路 (直通)';

  @override
  String get chainSlotProcessing => '正在处理';

  @override
  String get chainSlotRemoteFailed => '插件宿主已断开（已旁路）';

  @override
  String get chainPdcLabel => '延迟补偿 (PDC)';

  @override
  String get chainPdcBridgeUnsupported => '桥/APO 模式下 PDC 同步不可用（仅进程内链路生效）';

  @override
  String chainSlotStatusLine(String a, int b) {
    return '状态：$a • 延迟：$b 采样';
  }

  @override
  String get chainSlotHint => '可在“插件”页面选择效果器加载至本插槽';

  @override
  String get chainOpenGui => '打开原生界面 (GUI)';

  @override
  String get chainBypassed => '已旁路';

  @override
  String lpChars(int n) {
    return '$n 字符';
  }

  @override
  String get lpReady => '就绪';

  @override
  String lpIssues(int n) {
    return '$n';
  }

  @override
  String lpIssueAt(int line, String msg) {
    return '第 $line 行：$msg';
  }

  @override
  String get lpAddDir => '添加外部目录';

  @override
  String get convIrTitle => '脉冲响应 (IR)';

  @override
  String convFramesLine(int frames, String dur, int ch, String peak, int rate) {
    return '$frames 帧 · $dur · ${ch}ch · 峰值 $peak dBFS · 源 ${rate}Hz';
  }

  @override
  String get ddcFilterTitle => 'VDC 滤波器';

  @override
  String get stBand0 => '低频段';

  @override
  String get stBand1 => '中低频';

  @override
  String get stBand2 => '中频';

  @override
  String get stBand3 => '中高频';

  @override
  String get stBand4 => '高频';

  @override
  String get stBandHint => '分带微调：各频带基础扩展量将与上方总主控滑块进行动态乘数联动';

  @override
  String get presetFactoryTitle => '出厂经典调音预设';

  @override
  String get presetUserTitle => '我的自定义预设';

  @override
  String get presetUserEmpty => '暂无用户自定义预设 — 调好参数后在下方保存';

  @override
  String presetLoadedFactory(String name) {
    return '已载入出厂预设: $name';
  }

  @override
  String presetLoadedUser(String name) {
    return '已载入自定义预设: $name';
  }

  @override
  String get presetSaveHint => '输入预设名称保存当前状态为用户预设';

  @override
  String get sliderResetTip => '点击重置默认值';

  @override
  String get plugAddDirTitle => '添加插件检索目录';

  @override
  String get plugAddDirPrompt => '请输入或粘贴包含 64 位 VST3 / CLAP 效果器的完整文件夹路径：';

  @override
  String get plugAddScan => '添加并扫描';

  @override
  String get plugTitle => '插件中心';

  @override
  String get plugUnsupported => '插件功能在当前平台不可用';

  @override
  String get plugLibTitle => '第三方效果器库';

  @override
  String get plugDeepScan => '深度遍历';

  @override
  String get plugScan => '扫描';

  @override
  String get plugScanning => '正在扫描...';

  @override
  String get plugScanPreparing => '正在枚举插件目录…';

  @override
  String plugScanProgressCount(int done, int total, int found) {
    return '已扫描 $done/$total · 发现 $found 个插件';
  }

  @override
  String get plugScanNoVerify => '快扫不加载插件：仅读取文件元数据，插件在挂载时才验证';

  @override
  String get plugOpenFolder => '打开 VST3 标准目录';

  @override
  String get plugSearchHint => '搜索插件名称、厂商或路径...';

  @override
  String plugSlot(int n) {
    return '插槽 $n (Slot $n)';
  }

  @override
  String get plugBypassed => '旁路';

  @override
  String get plugCustomTitle => '插件扫描目录';

  @override
  String get plugCustomHint => '勾选需要扫描的目录（平台标准目录已自动预置；内置目录不可移除）。扫描只遍历勾选项及其子目录。';

  @override
  String get plugCustomAdd => '添加目录';

  @override
  String get plugCustomEmpty => '扫描目录列表为空。点击「添加目录」选择插件所在文件夹。';

  @override
  String plugMountTitle(int n) {
    return '挂载状态 (插槽 $n)';
  }

  @override
  String plugMountEmpty(int n) {
    return '插槽 $n 暂未挂载第三方插件';
  }

  @override
  String get plugMountEmptyHint =>
      '请在下方效果器库列表中选择已安装的 VST3 / CLAP / VST2 插件进行加载';

  @override
  String plugMountedTitleNamed(int n, String name) {
    return '当前挂载插件 (插槽 $n)：$name';
  }

  @override
  String plugEditorTitleNamed(int n, String name) {
    return '$name（插槽 $n）';
  }

  @override
  String get plugApoEditHint => 'APO 模式下编辑器调音默认关窗才生效，可用右侧动作即时生效：';

  @override
  String get plugApplyNow => '立即应用';

  @override
  String get plugAutoApply => '自动应用';

  @override
  String get plugRestoreOpen => '恢复到打开时';

  @override
  String get plugOpenGuiBtn => '打开界面 (GUI)';

  @override
  String get plugRouteBypassed => '旁路';

  @override
  String get abSlotA => 'A 预设';

  @override
  String get abSlotB => 'B 预设';

  @override
  String get abAutoSave => '自动保存';

  @override
  String abInheritFrom(String src) {
    return '继承自 $src';
  }

  @override
  String get abReset => '复原（清除当前预设，不影响来源）';

  @override
  String get abResetDone => '已复原当前预设';

  @override
  String get plugRouteLocked => '已锁定';

  @override
  String get plugChStereoOnly => 'VB 模式每通道仅立体声（L/R）进入插件链';

  @override
  String get plugLoading => '加载中…';

  @override
  String get vbRouteLoading => '加载中 · 直通';

  @override
  String get vbRouteReleasing => '释放中 · 直通';

  @override
  String get vbRouteFailed => '失败 · 直通';

  @override
  String get vbRouteNotApplied => '未生效 · 直通';

  @override
  String get plugUnloading => '卸载中…';

  @override
  String get plugUnloadFromSlot => '从当前槽卸载';

  @override
  String plugLoadToSlot(int n) {
    return '载入至插槽 $n';
  }

  @override
  String get plugLatencyLabel => '实测音频延迟';

  @override
  String get plugStageLabel => '信号处理链插入阶段：';

  @override
  String get plugFilterAll => '全部';

  @override
  String get plugNoPlugins => '未检测到已安装的第三方插件';

  @override
  String get plugNoPluginsHint =>
      '请确认插件已放置在系统 VST3 / CLAP 路径，或在上方添加自定义插件目录后重新扫描';

  @override
  String get plugNoMatch => '未找到符合当前搜索和过滤条件的插件';

  @override
  String get plugIncompatibleBadge => '32 位不兼容';

  @override
  String get plugIncompatibleHint =>
      '该插件为 32 位版本，AuraDSP 是 64 位宿主，无法加载；请安装对应的 64 位版本。';

  @override
  String plugPlatformIncompatibleBadge(String platform) {
    return '$platform 平台不兼容';
  }

  @override
  String plugPlatformIncompatibleHint(String platform, String host) {
    return '该插件是 $platform 平台的二进制，当前 $host 版本无法加载；请安装对应平台的版本。';
  }

  @override
  String get plugUnreadableBadge => '无法加载';

  @override
  String get plugUnreadableHint => '无法识别的二进制格式或文件已损坏。';

  @override
  String plugBundleContains(int count) {
    return '含 $count 个';
  }

  @override
  String plugSlotActive(int n) {
    return '插槽 $n 活跃中';
  }

  @override
  String plugSlotBypassed(int n) {
    return '插槽 $n 旁路';
  }

  @override
  String get plugUnknownVendor => '未知厂商';

  @override
  String get plugThirdParty => '第三方插件';

  @override
  String plugSlotPluginLine(String name, String stage) {
    return '$name • [$stage]';
  }

  @override
  String get plugSlotNoFx => '未挂载效果器';

  @override
  String get chainActive => '生效中';

  @override
  String get plugPartialBypass => '部分旁路';

  @override
  String get chainBypass => '旁路';

  @override
  String get plugActive => '生效';

  @override
  String get lpSaveFailed => '保存失败（名称非法或磁盘不可写）';

  @override
  String get lpFileImportFailed => '脚本导入失败：文件无法读取或不是有效文本';

  @override
  String get gateStateOpen => '开启';

  @override
  String get gateStateHold => '保持';

  @override
  String get gateStateClosed => '关闭';

  @override
  String get chainVstTitle => '第三方插件挂载顺序';

  @override
  String get chainVstHint => '支持多插槽并行挂载；可在下方为每个插件单独设定在全局音频链上的插入阶段与处理先后。';

  @override
  String get compTitle => '动态压缩器';

  @override
  String get compHint => '平抑突发大音量，提亮微弱细节，让听感饱满统一。右侧仪表实时显示压限削减量 (GR)。';

  @override
  String get compExpert => 'Expert / 引擎分析';

  @override
  String get compQuickHint =>
      '阈值决定从哪里开始压缩，比率决定压缩强度，Attack/Release 分别决定压缩起效与恢复速度。';

  @override
  String get compGranularity => '分析颗粒度';

  @override
  String get compGranularityVeryLow => '极低';

  @override
  String get compGranularityLow => '低';

  @override
  String get compGranularityMedium => '中等';

  @override
  String get compGranularityHigh => '高';

  @override
  String get compGranularityVeryHigh => '极高';

  @override
  String get compGranularityCoarse => '粗略 (低负荷)';

  @override
  String get compGranularityNormal => '标准 (平衡)';

  @override
  String get compGranularityFine => '精细 (多频带)';

  @override
  String get compGranularityUltraFine => '超精细 (窄频带)';

  @override
  String get compGranularityMaximum => '最高精度 (最窄频带)';

  @override
  String get compTfresolution => '时频分辨率';

  @override
  String get compTfresZeroLatencyShort => '零延迟';

  @override
  String get compTfresTransientShort => '瞬态响应';

  @override
  String get compTfresBalancedShort => '平衡';

  @override
  String get compTfresFineShort => '高频解析';

  @override
  String get compTfresTransient => '瞬态响应';

  @override
  String get compTfresBalanced => '平衡';

  @override
  String get compTfresFine => '高频解析';

  @override
  String get compTfresZeroLatency => '零延迟 (全采样率)';

  @override
  String get compMultibandFineTune => '频带权重（频谱压缩）';

  @override
  String compBandEffectiveRange(
    String minRatio,
    String maxRatio,
    String ratio,
  ) {
    return '每段有效比率 $minRatio:1 – $maxRatio:1（全局 $ratio:1 × 各段权重）';
  }

  @override
  String get compFreeFrequency => '频率自由调节';

  @override
  String get compResetFrequencies => '重置频率';

  @override
  String get compTransferIllustrative =>
      '传输曲线示意 · GR 为引擎实测（所选声道最大）· 输入球为 FL/FR 电平';

  @override
  String get compModePairBadge => '成对模式';

  @override
  String get compModePairHint =>
      '性能模式按声道对分配压缩槽位以节省计算与内存：整对共享同一检测器；只选一半时该声道按单声道独立处理，不与邻声道联动。';

  @override
  String get compModeSemiSelectedWarning => '半选对：该声道按单声道独立压缩，不与邻声道联动';

  @override
  String get autoGainCompensation => '自动增益补偿';

  @override
  String get autoGainCompensationTooltip => '随音效提升动态平抑输出电平，防止多级叠加导致削波失真';

  @override
  String get outputGainGate => '输出增益门';

  @override
  String get outputGainGateTooltip => '微调该效果器出口电平 (-12.0 ~ +6.0 dB)';

  @override
  String get arbmagSubtitle =>
      '基于 8192 点因果最小相位 FIR 卷积引擎，支持导入 AutoEq GraphicEQ 曲线或自定义任意频响响应，高精度校正耳机与扬声器频响缺陷。';

  @override
  String get arbmagPresetFlat => '平直';

  @override
  String get arbmagPresetHarman => 'Harman曲线';

  @override
  String get arbmagPresetDiffuse => '扩散场';

  @override
  String get arbmagImport => '导入';

  @override
  String get arbmagPaste => '粘贴';

  @override
  String get arbmagClear => '清空';

  @override
  String get arbmagEmptyHint => '尚未加载曲线。可点击上方预设、导入 AutoEq GraphicEQ 文件或粘贴代码。';

  @override
  String get arbmagEditor => 'GraphicEQ 代码编辑器';

  @override
  String get arbmagApply => '应用';

  @override
  String get crossfeedTitle => '串扰消除';

  @override
  String get crossfeedMode => '模式';

  @override
  String get crossfeedDesc => '专为耳机设计，通过低通互馈消除头中效应与听觉疲劳';

  @override
  String get crossfeedModeDefault => '默认标准';

  @override
  String get crossfeedModeChuMoy => '经典耳放 (Chu Moy)';

  @override
  String get crossfeedModeJanMeier => '增强互馈 (Jan Meier)';

  @override
  String get crossfeedModeCustom => '自定义';

  @override
  String get crossfeedCutoff => '截止频率';

  @override
  String get crossfeedFeed => '互馈电平';

  @override
  String get fxCatFront => '前置整形';

  @override
  String get fxCatCore => '核心处理';

  @override
  String get channelCenter => '中央声道 (C)';

  @override
  String get channelLfe => '低频效果 (LFE)';

  @override
  String get channelSurroundLeft => '左环绕 (SL)';

  @override
  String get channelSurroundRight => '右环绕 (SR)';

  @override
  String get channelBackLeft => '左后环绕 (BL)';

  @override
  String get channelBackRight => '右后环绕 (BR)';

  @override
  String inputChannelsCount(int n) {
    return '$n 声道';
  }

  @override
  String inputBalanceTuned(int n) {
    return '已微调 $n 声道';
  }

  @override
  String get inputBalanceDefault => '100% 默认平衡';

  @override
  String get eqPresetElectronic => '电子舞曲 (EDM)';

  @override
  String get eqPresetHiphop => '嘻哈说唱 (Hip-Hop)';

  @override
  String get eqPresetAcoustic => '原声不插电 (Acoustic)';

  @override
  String get eqPresetMetal => '重金属 (Metal)';

  @override
  String get eqPresetPodcast => '播客语音 (Podcast)';

  @override
  String get convIrPrompt => '请输入或选择脉冲响应 (IR) 文件路径：';

  @override
  String get convLoadIr => '加载 IR';

  @override
  String get ddcVdcPrompt => '请输入或选择 VDC 空间校正文件路径：';

  @override
  String get ddcLoadVdc => '加载 VDC';

  @override
  String get arbmagPrompt => '请输入或选择 AutoEq / GraphicEQ 曲线文件路径：';

  @override
  String get testAudioWavPrompt => '请输入或选择测试音频 (WAV) 文件路径：';

  @override
  String get testAudioMp3Prompt => '请输入或选择 MP3 音频文件路径：';

  @override
  String get testAudioAnyPrompt => '请输入或选择测试音频 (WAV/MP3) 文件路径：';

  @override
  String get testAudioLoad => '加载音频';

  @override
  String get pathPickerConfirm => '确认';

  @override
  String get pathPickerBrowse => '浏览';

  @override
  String get pathPickerClear => '清空';

  @override
  String get pathPickerSelectDir => '选择此目录';

  @override
  String get pathPickerErrEmpty => '路径不能为空';

  @override
  String get pathPickerErrDirNotExist => '指定的目录不存在或无访问权限';

  @override
  String get pathPickerErrFileNotExist => '指定的文件不存在或无访问权限';

  @override
  String pathPickerErrFormat(String exts) {
    return '不支持的文件格式 (仅支持: $exts)';
  }

  @override
  String pathPickerSupported(String exts) {
    return '支持格式: $exts';
  }

  @override
  String get errEngineClosed => '引擎未运行';

  @override
  String get errEngineBusy => '引擎忙，请稍后重试';

  @override
  String get errInvalidLength => '长度无效';

  @override
  String get errInvalidEncoding => '编码无效';

  @override
  String get errInvalidPath => '路径无效';

  @override
  String get errBufferTooSmall => '缓冲区空间不足';

  @override
  String get errFileTooSmall => '文件过小';

  @override
  String get errFileTooLarge => '文件大小超出限制';

  @override
  String get errOutOfRange => '数值超出允许范围';

  @override
  String get errOutOfMemory => '内存不足';

  @override
  String get errParseFailed => '内容解析失败';

  @override
  String get errIoFailed => '文件读写失败';

  @override
  String get errRejected => '该值被引擎拒绝';

  @override
  String get errUnsupported => '不支持的操作';

  @override
  String get errReadOnly => '该参数为只读';

  @override
  String get errInternal => '引擎内部错误';

  @override
  String get errHostUnavailable => '宿主不可用';

  @override
  String get lpConsole => '控制台';

  @override
  String get lpConfirmDiscardTitle => '放弃未保存修改？';

  @override
  String get lpConfirmDiscardBody => '当前脚本包含未保存的修改。加载新内容将覆盖现有修改。是否继续？';

  @override
  String get lpConfirmDiscardAction => '放弃并覆盖';

  @override
  String get lpConsoleClear => '清空控制台';

  @override
  String get lpExpandEditor => '全屏编辑';

  @override
  String get lpCollapseEditor => '收起';

  @override
  String get lpUncompiled => '未编译';

  @override
  String get lpRunningOldCode => '当前应用旧代码';

  @override
  String get lpCompileSuccess => '编译成功';

  @override
  String get lpCompilingScript => '正在编译脚本…';

  @override
  String get lpEyebrowDsp => '可编程 DSP';

  @override
  String get lpTitleEditor => 'EEL2 编辑器';

  @override
  String get lpTargetStereo => '立体声脚本';

  @override
  String get lpTargetMultichannel => '多声道脚本';

  @override
  String get lpMcApoUnsupported => 'System APO 模式下多声道脚本不可用';

  @override
  String get lpMcHint => '多声道模式（声道数 > 2）下运行，可读写全部 8 个声道 spl0..spl7';

  @override
  String get lpBtnApplied => '已应用';

  @override
  String get lpBtnUnapplied => '应用';

  @override
  String get lpBtnCompile => '编译';

  @override
  String get lpTooltipCompileFirst => '代码已修改，需先编译后方可应用';

  @override
  String get lpMenuFile => '文件';

  @override
  String get lpMenuMore => '更多';

  @override
  String get lpFileNewBlank => '新建空白脚本';

  @override
  String get lpFileNewFromTemplate => '从模板新建...';

  @override
  String get lpFileImportApo => '导入 APO 预设...';

  @override
  String get lpFileImportEel => '导入 EEL 脚本...';

  @override
  String get lpFileSaveAs => '另存为...';

  @override
  String get lpFileSaveAsPrompt => '请输入保存路径与文件名：';

  @override
  String get lpFileOverwriteConfirmTitle => '文件已存在';

  @override
  String lpFileOverwriteConfirmBody(String name) {
    return '目标文件「$name」已存在，是否确认覆盖？';
  }

  @override
  String get lpFileOverwriteConfirmAction => '覆盖';

  @override
  String get lpMenuEdit => '编辑';

  @override
  String get lpEditFindReplace => '查找与替换';

  @override
  String get lpEditToggleOutline => '代码大纲';

  @override
  String get lpEditFormat => '格式化代码';

  @override
  String get lpEditScrollToTop => '跳回开头';

  @override
  String get lpBtnLibrary => '脚本库';

  @override
  String get lpLibDialogTitle => 'EEL2 脚本库';

  @override
  String get lpLibOpenInExplorer => '在文件管理器中浏览';

  @override
  String get lpLibDirInvalid => '目录不存在或已失效';

  @override
  String get lpLibSaveCurrent => '保存当前';

  @override
  String get lpSlidersCollapse => '收起面板';

  @override
  String get lpSlidersExpand => '展开面板';

  @override
  String get lpTabScriptSliders => '脚本参数';

  @override
  String get lpTabInputChannels => '输入声道';

  @override
  String get lpTabOutputChannels => '输出声道';

  @override
  String get lpInputTrimHint => '8 声道统一架构输入前级平衡与主增益';

  @override
  String get lpOutputGainHint => '8 声道后级独立输出增益补偿 (-15dB ~ +15dB)';

  @override
  String get lpResetAll => '全部复位';

  @override
  String get lpInputMasterGain => '全局输入增益';

  @override
  String get lpOutputMasterGain => '全局输出增益';

  @override
  String get lpNoScriptSliders => '脚本未声明可调变量';

  @override
  String get lpTooltipUnapplyToCompile => '应用状态下禁止编译，请先取消应用';

  @override
  String get lpLibSystemInitial => '<系统初始>';

  @override
  String get lpLibDirs => '脚本目录';

  @override
  String get lpLibScriptList => '脚本列表';

  @override
  String lpApoParseError(int line, String error) {
    return '第 $line 行语法异常: $error';
  }

  @override
  String get lpApoNoFiltersPreampOnly => '纯前级增益模式 (无滤波器)';

  @override
  String get lpApoUnsupportedDirectiveTitle => '发现不受支持的指令';

  @override
  String get lpApoUnsupportedDirectiveHint =>
      'Device: / Include: / Copy 的限定词在此无法求值，请选择处理方式：';

  @override
  String get lpApoPolicyDropAfter => '丢弃之后内容';

  @override
  String get lpApoPolicyDropScope => '丢弃作用域内容';

  @override
  String get lpApoPolicyIgnore => '无视限定词，继续导入';

  @override
  String get lpApoPolicyDropAfterHint => '从第一条不受支持指令起，到文件末尾全部不导入';

  @override
  String get lpApoPolicyDropScopeHint =>
      '只丢弃该指令自身作用域内的内容（Device 作用域整段丢弃；Include/Copy 仅跳过本行，后续照常导入）';

  @override
  String get lpApoClearConfirmTitle => '清空输入？';

  @override
  String get lpApoClearConfirmBody => '当前输入内容将被清空，无法撤销。';

  @override
  String get lpApoReplaceConfirmBody => '当前输入内容将被所选文件替换，无法撤销。';

  @override
  String get lpApoPolicyIgnoreHint => '忽略该限定词，后续内容照常导入';

  @override
  String lpApoDroppedSummary(String range) {
    return '将跳过第 $range 行';
  }

  @override
  String get lpApoTargetMultichannel => '多声道脚本（liveprog.mc）';

  @override
  String get lpApoTargetStereo => '立体声脚本';

  @override
  String get lpApoMultichannelDetectedHint => '检测到多声道配置，将生成多声道脚本（liveprog.mc）';

  @override
  String lpApoOutOfRangeNotice(int count, String lines) {
    return '已拒收 $count 行数值超限内容（第 $lines 行）';
  }

  @override
  String get lpApoMcUnsupported => '当前模式不支持多声道脚本，无法导入该配置';

  @override
  String get lpApoInputTooLarge => '输入过大：文本超过导入上限，未做解析。请删减内容或拆分预设。';

  @override
  String get lpApoNoFiltersUnsupported => '未导入任何滤波器：该配置只含不受支持的指令，没有可应用的内容。';

  @override
  String get plugScanDirsSelectAll => '全选';

  @override
  String get plugScanDirsClear => '清除全部勾选';

  @override
  String plugScanDirsEnabledCount(int enabled, int total) {
    return '已启用 $enabled/$total';
  }

  @override
  String get plugScanDirsBuiltin => '内置';

  @override
  String get plugScanDirInvalid => '目录不存在或已失效';

  @override
  String get plugScanDirsBuiltinHint => '应用自带插件目录，自动创建且不可移除';

  @override
  String get plugScanDirsRemove => '移除该条';

  @override
  String get plugFormatSoon => '该格式的扫描与挂载将在后续版本支持';

  @override
  String get pluginProbeTimeoutTitle => '插件预检超时';

  @override
  String get pluginProbeTimeoutBody =>
      '该插件在 3 秒内没有返回信息，可能初始化卡住了。仍要尝试加载吗？（共享插件宿主可能失去响应，其上已挂的其他插件可能被旁路）';

  @override
  String get pluginProbeTimeoutRetry => '仍要尝试';

  @override
  String get liveprogFontReset => '点击恢复默认';

  @override
  String get presetDeleteTitle => '删除预设';

  @override
  String get presetDeleteBody => '确定删除该预设吗？不可撤销。';

  @override
  String get presetDeleteAction => '删除';

  @override
  String presetOverwritten(String name) {
    return '已覆盖同名预设「$name」';
  }

  @override
  String presetSavedAs(Object name) {
    return '已保存为「$name」（与出厂预设同名，已自动改名）';
  }

  @override
  String presetPartialApplied(Object name) {
    return '预设「$name」仅部分应用：当前模式下不支持的效果未改动';
  }

  @override
  String get plug32BitBadge => '32位';

  @override
  String get plug32BitHint => '32 位插件（支持加载）';

  @override
  String get ambient => '氛围背景';

  @override
  String get ambientLabel => '频谱光晕';

  @override
  String get ambientHint => '主页与可视化页背景随音乐起伏的光晕；关闭后完全停绘，可省 GPU';

  @override
  String get apoEndpointSelectedTag => '选中';

  @override
  String apoChannelsActual(String mode, String fill) {
    return '引擎实际生效：$mode · $fill';
  }

  @override
  String get apoChannelsGlobal => 'APO 模式下，所有已附加的设备都用这份声道设置。';

  @override
  String get apoFillFill => '铺满';

  @override
  String get apoFillGated => '门控';

  @override
  String get asioChainDisabledNotice => 'ASIO 已停用（处理暂停，现在是静音）';

  @override
  String get asioRenderFollowDefault => '跟随系统默认';

  @override
  String get asioSinkActual => '实际在用的设备';

  @override
  String get asioSinkDefaultTag => '系统默认';

  @override
  String get milkdropLibraryTitle => 'MilkDrop 预设库';

  @override
  String get milkdropAddDirectory => '添加目录';

  @override
  String get milkdropClose => '关闭';

  @override
  String get milkdropEmptyLibrary => '未找到可用的预设目录';

  @override
  String get milkdropBuiltinRoot => '内置';

  @override
  String get milkdropFolderColumn => '文件夹';

  @override
  String get milkdropEmptyColumn => '空';

  @override
  String get milkdropPresetLibrary => '预设库';

  @override
  String get milkdropAddPresetDirectory => '添加 MilkDrop 预设目录';

  @override
  String get milkdropPathRejected => 'MilkDrop 预设路径不受信任，未生效';

  @override
  String get androidModeRoot => 'Root';

  @override
  String get androidModeRootless => 'Rootless';

  @override
  String get androidModePlain => '普通独占';

  @override
  String get androidModeShizukuShort => 'Shizuku';

  @override
  String get androidModeClassic => '经典';

  @override
  String get androidModeEnhanced => '增强';

  @override
  String get androidModeSystemFx => '系统全局';

  @override
  String get androidModeSystemFxDesc => '不用捕获，直接用系统效果处理';

  @override
  String get androidModeSystemFxHint =>
      '用系统自带的效果通道处理全系统声音：只有均衡、低音、压缩、限制这几项近似生效，其他效果用不了；和 Poweramp EQ、Wavelet 这类全局音效应用不能同时用。';

  @override
  String get androidModePlainDesc => '捕获并独占输出，无需 Root';

  @override
  String get exclusiveNoticeTitle => '关于普通独占模式';

  @override
  String get exclusiveNoticeMediaTag => '媒体';

  @override
  String get exclusiveNoticeAlarmTag => '闹钟';

  @override
  String get exclusiveNoticeMedia => '媒体声音输入：抓正在播放的媒体声音来处理。';

  @override
  String get exclusiveNoticeAlarm => '闹钟声音输出：处理后的声音走闹钟通道，静音和勿扰都不会拦它。';

  @override
  String get exclusiveNoticeMuted =>
      '独占期间，媒体音量会被压到 0，停止后自动恢复。如果通知和闹钟声音都不可用，这个模式开不了。';

  @override
  String get exclusiveNoticeConfirm => '我已了解';

  @override
  String exclusiveNoticeWait(int seconds) {
    return '$seconds 秒后可确认';
  }

  @override
  String get androidModeShizukuDesc => '只处理勾选的应用（需 Shizuku）';

  @override
  String get androidModeClassicDesc => '接管全系统声音，装好模块后不用开着后台服务';

  @override
  String get androidModeEnhancedDesc => '只处理名单里的应用，其他应用原样播放';

  @override
  String androidEnhancedAttached(int count) {
    return '已接入 $count 个应用会话';
  }

  @override
  String get androidEnhancedAllHint => '一个都不选 = 全部处理';

  @override
  String get androidModeClassicHint => '开启后全系统声音经 AuraDSP 处理；关闭电源即恢复原声。';

  @override
  String get androidRootUnavailableHint =>
      '还没检测到 Root 或系统模块：先装好 AuraDSP Engine 模块（Magisk / KSU），并给本应用 Root 权限。';

  @override
  String get androidModeHint =>
      '两种用法：Rootless 不用 Root，抓其他应用的声音来处理；Root 用系统效果模块，接管全系统声音。';

  @override
  String get androidPendingServiceHint =>
      '点底部电源开关，按提示允许录音和屏幕捕获，就能开始处理其他应用的声音了。';

  @override
  String get androidModeShizuku => 'Rootless · Shizuku';

  @override
  String get androidModeRootEnhanced => 'Root · 增强';

  @override
  String get androidShizukuNotInstalled => '未检测到 Shizuku，请先安装 Shizuku App';

  @override
  String get androidShizukuNotRunning => 'Shizuku 已安装但未运行，请先启动 Shizuku';

  @override
  String get androidShizukuNotGranted => '尚未授权 AuraDSP 使用 Shizuku';

  @override
  String get androidShizukuReady => 'Shizuku 已就绪：可只处理勾选的应用';

  @override
  String get androidShizukuRequest => '请求授权';

  @override
  String get androidShizukuOpen => '打开 Shizuku';

  @override
  String get androidShizukuRefresh => '刷新出声应用';

  @override
  String get androidSessionsTitle => '当前出声应用';

  @override
  String get androidSessionsEmpty => '暂无正在播放的应用';

  @override
  String get androidSessionsHint => '一个都不勾 = 全部处理；改动在下次开启处理时生效';

  @override
  String get androidSessionBlocked => '该应用禁止捕获';

  @override
  String get androidRootPendingHint =>
      'Root 模式需要系统效果模块：请先安装 AuraDSP Engine（Magisk / KSU）模块。';

  @override
  String get androidCaptureLabel => '捕获与接入';

  @override
  String get androidBackendEngineTitle => 'Android 引擎';

  @override
  String get androidRootModuleTitle => 'Root 系统模块（Magisk / KSU）';

  @override
  String get androidRootModulePending => '需要先装 AuraDSP Engine 模块（安装指南在设置文档里）';

  @override
  String get androidRootModuleInstalled => '已安装并注册（/vendor/lib64/soundfx）';

  @override
  String get androidUsbDacTitle => 'USB DAC 独占直通';

  @override
  String get androidUsbDacReserved => '专有输出通道预留（M-A6 规划）';

  @override
  String get androidEngineReadyStatus => '本地引擎已就绪（可以开始 Rootless 捕获）';

  @override
  String get androidEngineLoadingStatus => '正在初始化本地 DSP 引擎';

  @override
  String get visualizerPrevPreset => '上一个预设';

  @override
  String get visualizerNextPreset => '下一个预设';

  @override
  String get libShellSectionDir => '目录';

  @override
  String get libShellSectionItems => '列表';

  @override
  String get libShellImportDir => '导入目录';

  @override
  String get libShellNoDir => '尚未配置目录';

  @override
  String get libShellNoEntry => '没有可用的资源';

  @override
  String get libShellNoMatch => '没有匹配的资源';

  @override
  String get libShellSearchHint => '搜索';

  @override
  String get libShellRemoveDir => '移除该目录';

  @override
  String get libShellOpenDir => '在文件管理器中浏览';

  @override
  String get libShellDirInvalid => '目录不存在或已失效';

  @override
  String get libShellDirAlreadyAdded => '该目录已在列表中';

  @override
  String get libShellBuiltinTag => '内置';

  @override
  String get libShellUserTag => '用户';

  @override
  String get libShellSourceBuiltin => '内置';

  @override
  String get libShellSourceUser => '用户';

  @override
  String libShellSkipped(int n) {
    return '$n 个超限或损坏的文件已跳过';
  }

  @override
  String get libShellAddDirTitle => '导入目录';

  @override
  String get libResKindDdc => 'VDC 滤波器';

  @override
  String get libResKindIr => '脉冲响应 (IR)';

  @override
  String get libResKindGeneric => '资源库';

  @override
  String get lpLibUserDir => '外部目录';

  @override
  String get lpLibLocalDir => '本地库';

  @override
  String get noticeEngineNotReady => '引擎尚未就绪，稍候再试';

  @override
  String get noticeExclusiveUnavailableVolume =>
      '独占不可用：媒体音量为 0，或通知/闹钟流均被系统静音。请确认媒体音量>0、关闭静音/振动后重试';

  @override
  String get noticeExclusiveStartedAlarm => '已开始独占处理（通知流受 DND/静音限制，处理音走闹钟流）';

  @override
  String get noticeExclusiveStarted => '已开始独占处理系统音频';

  @override
  String get noticeCaptureSelectedApps => '已开始处理选中应用（Shizuku）';

  @override
  String get noticeCaptureSystemAudio => '已开始处理系统音频';

  @override
  String get noticeCapturePermissionDenied => '未授予捕获权限，保持旁路';

  @override
  String noticeCaptureStartFailed(String error) {
    return '无法开始捕获：$error';
  }

  @override
  String get noticeSystemProcessingStopped => '已停止系统级处理，恢复原声';

  @override
  String get noticeRootClassicAttached => '已接管系统全局音频（Root 经典模式）';

  @override
  String get noticeEnhancedOnAllApps => '增强模式已开启：未设置名单，将处理全部应用；勾选应用可只处理名单内';

  @override
  String get noticeEnhancedOnWaiting => '增强模式已开启：等待名单内应用播放';

  @override
  String get noticeEnhancedStillRunning => '增强模式仍在运行（守护进程）';

  @override
  String noticeEnhancedSessionsJoined(int n) {
    return '增强模式：已接入 $n 个应用会话';
  }

  @override
  String get noticeSessionListFailed => '获取会话列表失败（su 无响应）';

  @override
  String get noticeModeRootMissing =>
      '未检测到 Root 授权：请先在 Root 管理器中允许 AuraDSP 获得 su';

  @override
  String get noticeModeModuleMissing =>
      '未检测到系统效果模块：请安装 AuraDSP Engine（Magisk / KSU）模块';

  @override
  String get noticeModeShizukuMissing => 'Shizuku 未就绪，Shizuku 模式不可用';

  @override
  String get noticeRootEffectDenied => '系统拒绝了效果挂载请求，保持原声';

  @override
  String get noticeRootEffectUnsupported => '当前系统不支持该效果挂载方式，保持原声';

  @override
  String noticeRootEffectFailed(String code) {
    return '无法挂载系统效果（$code），保持原声';
  }

  @override
  String get noticeCaptureProjectionStopped => '系统已撤销捕获，处理已停止';

  @override
  String get noticeCaptureMicDenied => '未授予录音权限，无法捕获系统音频';

  @override
  String get noticeCaptureUnsupportedApi => '系统版本过低，不支持应用内捕获（需 Android 10 及以上）';

  @override
  String get noticeCaptureBadArgs => '捕获参数异常，已中止';

  @override
  String get noticeExclusiveMuteFailed => '独占失败：无法压零媒体音量，已停止（避免双重音频）';

  @override
  String get noticeExclusiveUnavailableMuted => '独占不可用（通知/闹钟流被系统静音），已停止以避免双重音频';

  @override
  String get noticeExclusiveLost => '独占已失效（输出流被系统静音），已停止处理并恢复原声（避免双重音频）';

  @override
  String noticeCaptureEngineChannels(String code) {
    return '引擎声道数不是立体声（$code），无法接入捕获';
  }

  @override
  String noticeCaptureAudioDevice(String code) {
    return '无法打开系统音频设备：$code';
  }

  @override
  String noticeCapturePumpFailed(String code) {
    return '音频泵异常，已停止：$code';
  }

  @override
  String noticeCaptureFailed(String code) {
    return '捕获失败：$code';
  }

  @override
  String get noticeSystemFxStopped => '已停止系统全局效果，恢复原声';

  @override
  String get noticeSystemFxStoppedIgnored => '已停止系统全局效果（释放异常已忽略）';

  @override
  String get noticeSystemFxNeedsApi28 => '系统全局模式不可用：需要 Android 9（API 28）及以上';

  @override
  String get noticeSystemFxEnabled =>
      '已启用系统全局效果（就地处理，无双重音频）。仅均衡/低音/压限/限制器生效；与 Poweramp EQ、Wavelet 等全局效果应用互斥';

  @override
  String noticeSystemFxAttachFailed(String error) {
    return '无法挂载系统全局效果：$error';
  }

  @override
  String noticeSystemFxLost(String error) {
    return '系统全局效果已失效：$error';
  }

  @override
  String get noticeSystemFxUnknownError => '未知错误';

  @override
  String get noticeSystemFxUnsupportedApi => '系统版本过低（需 Android 9+）';

  @override
  String get noticeSystemFxNoControl => '系统未授予效果控制权（可能被其他效果应用占用）';

  @override
  String noticeSystemFxConfigInvalid(String code) {
    return '参数配置被系统拒绝：$code';
  }

  @override
  String get noticeSystemFxPermission => '系统拒绝挂载（该机型不允许普通应用挂全局效果）';

  @override
  String get noticeShizukuGranted => 'Shizuku 已授权';

  @override
  String get noticeShizukuDenied => 'Shizuku 授权未通过，Shizuku 模式不可用';

  @override
  String get noticeExclusiveFallbackShizuku =>
      'Shizuku 未就绪，已按普通 Rootless 处理全部应用';

  @override
  String get noticeApoFileEffectsOff =>
      '已进入 System APO 模式：卷积混响与 DDC 依赖外部文件、此模式下无法加载，已自动关闭';

  @override
  String get noticeApoDetachBeforeSwitchFailed =>
      '切换模式前卸载 System APO 失败，已保持 System APO 模式';

  @override
  String noticeApoDetachBeforeSwitchFailedDetail(String error) {
    return '切换模式前卸载 System APO 失败，已保持 System APO 模式：$error';
  }

  @override
  String get noticeMonitorOverlapBlocked => '监听设备与输入设备重叠，已阻止镜像以防啸叫自激';

  @override
  String get noticeVaioMissingOutput =>
      '未检测到 AuraVAIO 虚拟声卡端点，无法以 VAIO 输出，请确认驱动已安装';

  @override
  String get noticeSameEndpointBlocked => '输入与输出为同一端点，回录会自激啸叫，已阻止启动捕获链';

  @override
  String get noticeSameEndpointStopped => '输入与输出为同一端点，回录会自激啸叫，已停止捕获链';

  @override
  String get noticeDefaultDeviceSameEndpoint =>
      '系统默认设备已变更，输入与输出变为同一端点，已停止捕获链以防自激';

  @override
  String noticeRemovedDevicesReset(String names) {
    return '已移除的设备（$names）已自动改回默认设备';
  }

  @override
  String get noticeVaioDriverRestart => 'AuraVAIO 驱动已安装；旧驱动尚在内存中，请重启电脑使新驱动完全生效';

  @override
  String get noticeApoAutoAttached => 'System APO 已自动附加到上次使用的设备';

  @override
  String get noticeApoAutoAttachIncomplete => 'System APO 自动附加未完成，请在设置页手动附加';

  @override
  String noticeApoEndpointFallback(String name) {
    return '所选 APO 端点已消失，已回落到已附加端点「$name」';
  }

  @override
  String get noticeApoAllAttached => '所勾选端点均已附加';

  @override
  String noticeApoAttachedCount(int n) {
    return '已附加 $n 个端点';
  }

  @override
  String noticeApoAttachSummary(int ok, int fail) {
    return '一键附加完成：成功 $ok 个，失败 $fail 个';
  }

  @override
  String noticeApoAttachSummaryShort(int ok, int fail) {
    return '一键附加：成功 $ok 个，失败 $fail 个';
  }

  @override
  String get noticeApoNoCrossedToDetach => '没有标叉的端点可卸载：先把要卸载的已附加端点点成叉';

  @override
  String noticeApoDetachedCount(int n) {
    return '已卸载 $n 个端点';
  }

  @override
  String noticeApoDetachSummary(int ok, int fail) {
    return '一键卸载完成：成功 $ok 个，失败 $fail 个';
  }

  @override
  String get noticeApoToolMissing => '未找到 apo_config.exe 驱动管理工具';

  @override
  String get noticeApoStatusQueryFailed => 'APO 状态查询失败（脚本无有效输出）';

  @override
  String get noticeApoSelectEndpointFirst => '请先选择需要附加的音频端点';

  @override
  String noticeApoAttachException(String error) {
    return 'System APO 附加异常: $error';
  }

  @override
  String noticeApoDetachException(String error) {
    return 'System APO 卸载异常: $error';
  }

  @override
  String get noticeLiveProgUnsupportedSystemFx => '系统全局模式不支持 LiveProg，已保持关闭';

  @override
  String get noticeLiveProgMcUnsupportedSystemFx =>
      '系统全局模式不支持多声道 LiveProg，已保持关闭';

  @override
  String get noticeFileEffectUnavailableApo =>
      '该效果依赖外部文件（卷积 IR / DDC 文件），在 System APO 模式下不可用';

  @override
  String get noticeEngineRestarted => '引擎已重启，系统音频处理已停止，请重新开启';

  @override
  String get noticeAsioTestSignalInvalid =>
      'ASIO 链路下测试信号无效：输入或输出经 ASIO 时不接受软件注入';

  @override
  String noticeAndroidPreviewFailed(String error) {
    return 'Android 试听启动失败：$error';
  }

  @override
  String get noticeVaioGuardSkipped =>
      '上次会话在 VAIO 桥运行期间异常结束，本次已跳过 VAIO 桥自动启动以防崩溃循环；如需使用，请手动重新选择 VAIO 模式。';

  @override
  String noticeApoFileTransitFailed(String error) {
    return 'System APO 文件效果中转失败：$error';
  }

  @override
  String get noticeApoTelemetryAbsent =>
      'System APO 已附加，但引擎遥测持续缺席：若正在播放仍无音效处理，请重新附加或检查驱动（设置页 APO 面板）';

  @override
  String get noticeApoEngineFaultPassthrough =>
      'System APO 引擎故障，已自动退回直通（当前无音频处理）';

  @override
  String noticeApoEngineLoadFailed(int stage, int error) {
    return 'System APO 引擎加载失败（阶段 $stage，错误 $error），当前无音频处理';
  }

  @override
  String noticeApoFileEffectLoadFailed(String error) {
    return 'System APO 文件效果加载失败：$error';
  }

  @override
  String get noticeApoWorkerStuck => 'System APO worker 未及时退出，资源已保留等待安全清理';

  @override
  String noticeAsioBridgeStopped(String note) {
    return 'ASIO 桥已停止：$note';
  }

  @override
  String noticeAsioBridgeStartFailed(String note) {
    return 'ASIO 桥启动失败：$note';
  }

  @override
  String noticeVaioBridgeStopped(String note) {
    return 'VAIO 桥已停止：$note';
  }

  @override
  String noticeVaioBridgeStartFailed(String note) {
    return 'VAIO 桥启动失败：$note';
  }

  @override
  String get noticeCaptureInterrupted => '音频捕获中断（设备断开或被占用），捕获链已停止';

  @override
  String get noticeCaptureRateMismatch => '输出设备拒绝以当前引擎采样率运行，捕获链未启动';

  @override
  String get noticeOutputOpenFailed => '输出设备打开失败，捕获链未启动';

  @override
  String get noticeCaptureDeviceOpenFailed => '捕获设备打开失败，捕获链未启动';

  @override
  String get noticePdcAutoOff => '插件延迟补偿（PDC）已自动关闭：延迟线分配失败';

  @override
  String noticePluginFaultBypassed(int slot, String category) {
    return '插件故障（槽 $slot：$category），已自动旁路；点击该槽的旁路可重试加载';
  }

  @override
  String noticeIsolatedEditorFailed(int slot) {
    return '隔离编辑器打开失败（槽 $slot）：状态同步失败，参数未改动；请重试或关闭其它编辑器后重开';
  }

  @override
  String get noticePluginStateTooLargeApo => '插件状态超过 512KB 上限，未能同步到 System APO';

  @override
  String noticePluginPresetSaveFailed(int slot) {
    return '插件预设保存失败（槽 $slot）';
  }

  @override
  String noticePluginPresetLoadFailed(int slot) {
    return '插件预设加载失败（槽 $slot）';
  }

  @override
  String get noticeOutputDeviceRecovering => '输出设备失效，正在尝试自动恢复…';

  @override
  String get noticeOutputDeviceRecovered => '输出设备已恢复';

  @override
  String noticeAsioParamsTruncated(int n) {
    return 'ASIO 参数超限：$n 项未下发到 DAW，请减少 Liveprog 滑块';
  }

  @override
  String get noticePluginOpTimeout => '插件操作超时未回执，槽位已解锁，可重试。';

  @override
  String noticePluginQuarantineBlocked(String name) {
    return '$name 此前挂载曾引发异常崩溃，已被安全隔离保护。再次点击「载入」将强制尝试一次（可能再次崩溃）。';
  }

  @override
  String noticePluginIncompatible(String name) {
    return '$name 与当前 AuraDSP 版本不兼容，无法加载。';
  }

  @override
  String noticePluginProbeCrashQuarantine(String error) {
    return '插件在挂载前检测中导致宿主崩溃（$error），已加入隔离名单。再次点击「载入」将强制尝试一次（可能再次崩溃）。';
  }

  @override
  String noticePluginPackageExpanded(String name, int n) {
    return '已展开「$name」：包内 $n 个插件，本次加载第一个。';
  }

  @override
  String get noticePluginCrashQuarantined => '检测到插件上次在挂载时发生崩溃，已自动加入隔离名单以防再次闪退。';

  @override
  String noticePluginEditorCrashQuarantined(int n) {
    return '检测到 $n 个插件上次在打开编辑器后崩溃，已记录到隔离名单；它们仍可加载，关闭时将使用安全 teardown。';
  }

  @override
  String noticePluginUnloadCrashQuarantined(int n) {
    return '检测到 $n 个插件上次在卸载时导致崩溃，已记录到隔离名单；它们仍可加载，卸载时将跳过其自身 teardown。';
  }

  @override
  String noticePluginFileMissing(String name) {
    return '插件文件不存在或已被移动：$name。请重新扫描插件，或在「自定义检索目录」中重新添加其所在位置。';
  }

  @override
  String noticePluginLoadFailedDetail(String name) {
    return '插件加载失败：$name。文件存在但引擎无法完成初始化，可能是格式不兼容、位数不符或文件已损坏。';
  }

  @override
  String get noticePluginScanAborted =>
      '扫描中断：有插件在读取元数据时无响应（已超时跳过），已保留上次扫描结果。可取消「深度遍历」后重试。';

  @override
  String get noticePluginFaultNotFound => '找不到插件文件';

  @override
  String get noticePluginFaultUnreadable => '插件文件不可读';

  @override
  String get noticePluginFaultArchMismatch => '插件架构不匹配';

  @override
  String get noticePluginFaultInitCrash => '插件初始化崩溃';

  @override
  String get noticePluginFaultProcessCrash => '插件处理崩溃';

  @override
  String get noticePluginFaultEntryMissing => '插件入口缺失';

  @override
  String get noticePluginFaultLoadFailed => '插件加载失败';

  @override
  String noticeAudioEndpointFallback(String suffix) {
    return '音频端点 ($suffix)';
  }

  @override
  String get noticeDdcLoaded => '已加载校准文件';

  @override
  String get libShellRemoveDirConfirmTitle => '移除该目录？';

  @override
  String get libShellRemoveDirConfirmBody => '只是从列表中移除，不会删除磁盘上的文件。';

  @override
  String get libRemove => '移除';

  @override
  String get libResetAllConfirmBody => '当前页签的全部数值将恢复默认值。';

  @override
  String get libUndo => '撤销';

  @override
  String libReplacedCount(int n) {
    return '已替换 $n 处';
  }

  @override
  String get libSnippetInserted => '已插入代码片段';

  @override
  String get libEditorFontSmaller => '减小字号';

  @override
  String get libEditorFontBigger => '增大字号';

  @override
  String libLnCol(int line, int col) {
    return '[$line, $col]';
  }

  @override
  String get libSliderValueInput => '输入数值';

  @override
  String libSliderValueRange(String min, String max) {
    return '范围 $min – $max';
  }

  @override
  String get libConsoleCleared => '输出已清空。';

  @override
  String libConsoleErrorExit(int code) {
    return '[错误] 退出码：$code';
  }

  @override
  String get libConsoleOk => '[正常] 脚本编译成功，实时音频流就绪。';

  @override
  String libConsoleSlidersBound(String list) {
    return '已绑定滑块：$list';
  }

  @override
  String get libDspFault => 'DSP 故障';

  @override
  String get libDspBypass => 'DSP 旁路';

  @override
  String get libDspActive => 'DSP 处理中';

  @override
  String get libDspStandby => 'DSP 待机';

  @override
  String get libPdcLabel => 'PDC';

  @override
  String get libLatProbing => '↻ 测定中';

  @override
  String get libLatZeroTip => '零算法延迟（直通 / 实时）';

  @override
  String get libShellCommonGroup => '根目录';

  @override
  String get libShellSaveNameHint => 'my-script';

  @override
  String get libShellLoadFailed => '列表加载失败';

  @override
  String get libRetry => '重试';

  @override
  String get libClear => '清空';

  @override
  String get libApoExample => '示例';

  @override
  String get libEditorExpandHeight => '展开编辑区';

  @override
  String get libManualCatLanguage => '语言结构与段指令';

  @override
  String get libManualCatRegisters => '音频流寄存器与常量';

  @override
  String get libManualCatMath => '初等数学与高精计算';

  @override
  String get libManualCatMemory => '向量、数组与内存管理';

  @override
  String get libManualCatSpectral => '傅里叶与频域分析 (FFT/STFT)';

  @override
  String get libManualCatFilter => '滤波器与音频 DSP 模块';

  @override
  String get libManualCatMatrix => '矩阵代数与求解器';

  @override
  String get libManualCatAudioIo => '音频文件解码与输出 (I/O)';

  @override
  String get libManualCatSystem => '字符串、系统与调试';

  @override
  String get libManualEnglishNote => '手册正文暂为英文';

  @override
  String get libPathBrowseFailed => '打开系统选择器失败，请手动输入路径';

  @override
  String get libChoiceMustPick => '请先做出选择';

  @override
  String get libCompileEmpty => '脚本为空，先写点代码再编译';

  @override
  String get libScrollLeft => '向左滚动分类';

  @override
  String get libScrollRight => '向右滚动分类';

  @override
  String get libDropdownSelect => '请选择';

  @override
  String get libShellLockedTip => '内置只读';

  @override
  String get libChannelFL => '前左';

  @override
  String get libChannelFR => '前右';

  @override
  String get libChannelC => '中置';

  @override
  String get libChannelLFE => '低频效果';

  @override
  String get libChannelSL => '环绕左';

  @override
  String get libChannelSR => '环绕右';

  @override
  String get libChannelBL => '后左';

  @override
  String get libChannelBR => '后右';

  @override
  String get shellPresetOverwriteTitle => '覆盖同名预设？';

  @override
  String shellPresetOverwriteBody(String name) {
    return '已存在名为「$name」的用户预设，保存将覆盖它。是否继续？';
  }

  @override
  String get shellPresetOverwriteAction => '覆盖';

  @override
  String get shellPresetDiscardTitle => '放弃已输入的名称？';

  @override
  String get shellPresetDiscardBody => '保存框里还有未保存的预设名称，关闭面板将丢失。是否继续？';

  @override
  String get shellPresetDiscardAction => '放弃';

  @override
  String get shellChainOpenStage => '打开该效果';

  @override
  String get shellSpectrumRange => '范围';

  @override
  String get shellSpectrumToPolyline => '切换至几何折线模式';

  @override
  String get shellSpectrumToSmooth => '切换至平滑曲线模式';

  @override
  String get shellChannelAll => '全部';

  @override
  String get shellVbBus => 'VB 总线:';

  @override
  String shellPdcLatency(String value) {
    return '延迟：$value ms';
  }

  @override
  String get shellFlowTitle => '全局信号流顺序';

  @override
  String shellFlowActive(int count) {
    return '$count 活跃';
  }

  @override
  String shellFlowPlugins(int count) {
    return '$count 插件';
  }

  @override
  String shellFlowBypassed(int count) {
    return '$count 旁路';
  }

  @override
  String get shellFlowCollapse => '收起面板';

  @override
  String get shellFlowExpand => '显示全景';

  @override
  String shellFlowReset(int count) {
    return '$count% 复位';
  }

  @override
  String get shellFlowResetLabel => '复位';

  @override
  String get shellFlowGestureHint => '拖拽平移 · 滚轮缩放 · 双击复位';

  @override
  String get shellPowerToBypass => '点击旁路（当前处理中）';

  @override
  String get shellPowerToStart => '点击开启处理（当前旁路）';

  @override
  String get shellChainPinned => '位置由引擎固定';

  @override
  String get fxUndo => '撤销';

  @override
  String get fxApply => '应用';

  @override
  String fxValueRangeHint(String min, String max) {
    return '范围 $min – $max';
  }

  @override
  String get fxSpatialStageTitle => '虚拟 5.0 声场';

  @override
  String fxSpatialWidthRoom(String w, String r) {
    return '宽度 $w% · 房间 $r%';
  }

  @override
  String get fxSpatialEqLoudness => '静态能量归一';

  @override
  String get fxSpatialOnlyFront => '仅 FL/FR';

  @override
  String fxTubeTransfer(String style) {
    return '传递曲线：$style';
  }

  @override
  String get fxTubeHarmonic => '谐波频谱';

  @override
  String get fxTubeStyleTriode => '三极管';

  @override
  String get fxTubeStylePentode => '五极管';

  @override
  String get fxTubeStyleTape => '磁带';

  @override
  String get fxCavityModel => '声学腔体模型 · ';

  @override
  String get fxCavityActive => '模拟中';

  @override
  String get fxCavityStandby => '待机';

  @override
  String fxCavityHud(String rt, String diff, String damp) {
    return 'RT60 ~${rt}s · 扩散 $diff% · 阻尼 $damp%';
  }

  @override
  String fxCavityHudCompact(String rt, String damp) {
    return 'RT60 ~${rt}s · 阻尼 $damp%';
  }

  @override
  String fxCavityRoom(String room) {
    return '房间 ${room}x';
  }

  @override
  String fxCavityVol(String vol, String spread) {
    return '体积 ~${vol}m³ · 展开 $spread%';
  }

  @override
  String get fxIrLinear => '线性';

  @override
  String get fxIrLogDb => '对数 dB';

  @override
  String get fxGateLabel => '门限';

  @override
  String get fxLimitLabel => '限制';

  @override
  String get fxOn => '开';

  @override
  String get fxOff => '关';

  @override
  String fxAgcState(String state) {
    return 'AGC：$state';
  }

  @override
  String fxEqFirInterp(String interp) {
    return 'FIR · $interp';
  }

  @override
  String fxTubeMixComp(String mix, String comp) {
    return '混合 $mix% · 补偿 $comp dB';
  }

  @override
  String get fxHqOversampling => '2x HQ 过采样';

  @override
  String fxDyneqAttackLabel(String band) {
    return '$band 起音';
  }

  @override
  String fxDyneqReleaseLabel(String band) {
    return '$band 释放';
  }

  @override
  String get fxSelectedSuffix => '（已选）';

  @override
  String get fxArbmagCustomHint => '自定义曲线在高级区编辑代码';

  @override
  String get fxClipboardEmpty => '剪贴板是空的，没有可粘贴的内容';

  @override
  String get fxSystemFxBlocked => '系统音效模式下这个效果不可用，设置都留着';

  @override
  String get fxCompWeight => '权重';

  @override
  String get fxEqInterpFirOnly => '仅 FIR 模式可用';

  @override
  String get fxExciterModeTanh => '模式：tanh（固定）';

  @override
  String get vizResetConfirmTitle => '确认复位？';

  @override
  String get vizResetConfirmBody => '当前调谐参数将恢复为出厂默认值，此操作无法撤销。';

  @override
  String get vizResetFollowGlobalBody => '当前风格的单独设置将被清除，恢复跟随全局设置，此操作无法撤销。';

  @override
  String get vizLyricsBackToCurrent => '回到当前行';

  @override
  String get vizMilkdropLooseCategory => '直接导入';

  @override
  String get vizUnknownPreset => '未命名预设';

  @override
  String get vizNoLyricsLoaded => '尚未载入歌词';

  @override
  String get vizLrcLoadFailed => '这个歌词文件没能读出来，换个 .lrc 文件试试';

  @override
  String get vizMilkdropImportEmpty => '这个文件夹里没有找到 .milk 预设';

  @override
  String get vizNoAudioHint => '播放音乐后这里会动起来；没声音时先检查引擎是否已开启';

  @override
  String get vizDisplayGoStage => '点击进入软件全屏';

  @override
  String get vizDisplayGoImmersive => '点击进入仅视效全屏';

  @override
  String get vizDisplayGoRestore => '点击回到标准布局';

  @override
  String get setUxConfirmResetTitle => '恢复默认配置？';

  @override
  String get setUxConfirmResetBody =>
      '效果参数立即恢复默认；音频模式与设备路由在下次启动生效。当前配置会被覆盖且无法撤销。预设与插件文件不受影响。';

  @override
  String get setUxConfirmClearTitle => '清除会话记忆？';

  @override
  String get setUxConfirmClearBody => '下次启动将使用默认设置，不再恢复上次的会话状态。此操作无法撤销。';

  @override
  String get setUxConfirmApoDetachTitle => '卸载已标记的 APO？';

  @override
  String get setUxConfirmApoDetachBody =>
      '带叉标记的端点将卸载系统音效钩子并还原原始驱动配置，之后这些设备不再有全局音效。';

  @override
  String get setUxConfirmDriverTitle => '卸载虚拟声卡驱动？';

  @override
  String get setUxConfirmDriverBody => '卸载后虚拟声卡模式将不可用，需要时可重新安装。接下来还会弹出系统提权确认。';

  @override
  String get setUxConfirmAsioTitle => '注销 ASIO 驱动？';

  @override
  String get setUxConfirmAsioBody =>
      '注销后宿主软件将看不到 AuraDSP ASIO 设备，需要时可重新注册。接下来还会弹出系统提权确认。';

  @override
  String get setUxConfirmRemoveDirTitle => '移除扫描目录？';

  @override
  String setUxConfirmRemoveDirBody(String path) {
    return '将不再扫描 $path 中的插件。目录本身和里面的文件不会被删除。';
  }

  @override
  String get setUxClearSearch => '清除搜索';

  @override
  String get setUxClose => '关闭';

  @override
  String get setUxOk => '知道了';

  @override
  String get setUxPathCopied => '路径已复制';

  @override
  String get setUxCopyPath => '复制路径';

  @override
  String get setUxDiagFmtResyncs => '格式重同步次数';

  @override
  String get setUxDiagPhaseResyncs => '相位校正次数';

  @override
  String get setUxDiagParamsFailed => '参数应用失败次数';

  @override
  String setUxDiagProc(String proc, String input, String output, String diff) {
    return '处理调用 $proc 次 · 输入 $input · 输出 $output · 最大差 $diff';
  }

  @override
  String get setUxApoStateNone => '未附加，点按加入待附加';

  @override
  String get setUxApoStateQueued => '待附加，点按取消';

  @override
  String get setUxApoStateAttached => '已附加生效，点按标记待卸载';

  @override
  String get setUxApoStateLocked => '已标记待卸载，点按取消标记';

  @override
  String get setUxModeUnavailableRoot => '此模式需要 Root 权限，当前设备未检测到。';

  @override
  String get setUxModeUnavailableModule => '此模式需要先安装配套模块。';

  @override
  String get setUxModeUnavailableShizuku => '此模式需要 Shizuku 正在运行并授权。';

  @override
  String get eqGain => '增益';
}
