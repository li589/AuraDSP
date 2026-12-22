import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ja.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ja'),
    Locale('zh'),
  ];

  /// No description provided for @appName.
  ///
  /// In zh, this message translates to:
  /// **'AuraDSP'**
  String get appName;

  /// No description provided for @navHome.
  ///
  /// In zh, this message translates to:
  /// **'主页'**
  String get navHome;

  /// No description provided for @navEffects.
  ///
  /// In zh, this message translates to:
  /// **'效果'**
  String get navEffects;

  /// No description provided for @navVisualizer.
  ///
  /// In zh, this message translates to:
  /// **'可视化'**
  String get navVisualizer;

  /// No description provided for @navSettings.
  ///
  /// In zh, this message translates to:
  /// **'设置'**
  String get navSettings;

  /// No description provided for @stateProcessing.
  ///
  /// In zh, this message translates to:
  /// **'处理中'**
  String get stateProcessing;

  /// No description provided for @stateBypass.
  ///
  /// In zh, this message translates to:
  /// **'旁路'**
  String get stateBypass;

  /// No description provided for @stateError.
  ///
  /// In zh, this message translates to:
  /// **'失效'**
  String get stateError;

  /// No description provided for @stateIdle.
  ///
  /// In zh, this message translates to:
  /// **'空闲'**
  String get stateIdle;

  /// No description provided for @routingChFl.
  ///
  /// In zh, this message translates to:
  /// **'左前'**
  String get routingChFl;

  /// No description provided for @routingChFr.
  ///
  /// In zh, this message translates to:
  /// **'右前'**
  String get routingChFr;

  /// No description provided for @routingChC.
  ///
  /// In zh, this message translates to:
  /// **'中置'**
  String get routingChC;

  /// No description provided for @routingChLfe.
  ///
  /// In zh, this message translates to:
  /// **'超低'**
  String get routingChLfe;

  /// No description provided for @routingChSl.
  ///
  /// In zh, this message translates to:
  /// **'左环'**
  String get routingChSl;

  /// No description provided for @routingChSr.
  ///
  /// In zh, this message translates to:
  /// **'右环'**
  String get routingChSr;

  /// No description provided for @routingChBl.
  ///
  /// In zh, this message translates to:
  /// **'左后'**
  String get routingChBl;

  /// No description provided for @routingChBr.
  ///
  /// In zh, this message translates to:
  /// **'右后'**
  String get routingChBr;

  /// No description provided for @routingSelectedCount.
  ///
  /// In zh, this message translates to:
  /// **'{count}/{total} 声道已选'**
  String routingSelectedCount(int count, int total);

  /// No description provided for @routingStereoPathSummary.
  ///
  /// In zh, this message translates to:
  /// **'直通 (立体声/矩阵路径)'**
  String get routingStereoPathSummary;

  /// No description provided for @routingStereoPathHint.
  ///
  /// In zh, this message translates to:
  /// **'当前处于立体声或矩阵下混路径，所有声道统一处理，独立声道掩码不生效。'**
  String get routingStereoPathHint;

  /// No description provided for @flfrOnlyHint.
  ///
  /// In zh, this message translates to:
  /// **'仅作用于前置 FL/FR 对（多声道离散时环绕与 LFE 直通）'**
  String get flfrOnlyHint;

  /// No description provided for @channelRouting.
  ///
  /// In zh, this message translates to:
  /// **'高级声道路由'**
  String get channelRouting;

  /// No description provided for @routingPresetAll.
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get routingPresetAll;

  /// No description provided for @routingPresetFront.
  ///
  /// In zh, this message translates to:
  /// **'仅前置'**
  String get routingPresetFront;

  /// No description provided for @routingPresetBack.
  ///
  /// In zh, this message translates to:
  /// **'仅后置'**
  String get routingPresetBack;

  /// No description provided for @routingPresetStereo.
  ///
  /// In zh, this message translates to:
  /// **'立体声'**
  String get routingPresetStereo;

  /// No description provided for @routingPresetNoLfe.
  ///
  /// In zh, this message translates to:
  /// **'无超低'**
  String get routingPresetNoLfe;

  /// No description provided for @routingPresetSurround.
  ///
  /// In zh, this message translates to:
  /// **'仅环绕'**
  String get routingPresetSurround;

  /// No description provided for @routingPresetHeight.
  ///
  /// In zh, this message translates to:
  /// **'仅顶置'**
  String get routingPresetHeight;

  /// No description provided for @channelCount.
  ///
  /// In zh, this message translates to:
  /// **'声道数量'**
  String get channelCount;

  /// No description provided for @channelCountHint.
  ///
  /// In zh, this message translates to:
  /// **'自动：跟着输入和输出设备走。也可手动固定为 2.0 / 4.0 / 5.1 / 7.1。'**
  String get channelCountHint;

  /// No description provided for @channelCountAuto.
  ///
  /// In zh, this message translates to:
  /// **'自动'**
  String get channelCountAuto;

  /// No description provided for @channelCountAutoDesc.
  ///
  /// In zh, this message translates to:
  /// **'自动协商中 · 现在是 {count} 声道'**
  String channelCountAutoDesc(int count);

  /// No description provided for @channelCountClampedDesc.
  ///
  /// In zh, this message translates to:
  /// **'当前输出路径最多 {count} 声道（受端点/设备格式限制），更高设置不会生效'**
  String channelCountClampedDesc(int count);

  /// No description provided for @setConnStatus.
  ///
  /// In zh, this message translates to:
  /// **'连接状态'**
  String get setConnStatus;

  /// No description provided for @setConnActive.
  ///
  /// In zh, this message translates to:
  /// **'已连接'**
  String get setConnActive;

  /// No description provided for @setConnIdle.
  ///
  /// In zh, this message translates to:
  /// **'未连接（等 Voicemeeter 启动）'**
  String get setConnIdle;

  /// No description provided for @setVbNotEnabled.
  ///
  /// In zh, this message translates to:
  /// **'Voicemeeter 未启用'**
  String get setVbNotEnabled;

  /// No description provided for @setDeviceDisconnected.
  ///
  /// In zh, this message translates to:
  /// **'未连接设备'**
  String get setDeviceDisconnected;

  /// No description provided for @setEndpointShort.
  ///
  /// In zh, this message translates to:
  /// **'端点'**
  String get setEndpointShort;

  /// No description provided for @setEndpointWithId.
  ///
  /// In zh, this message translates to:
  /// **'音频端点 ({shortId})'**
  String setEndpointWithId(String shortId);

  /// No description provided for @setOfflineSuffix.
  ///
  /// In zh, this message translates to:
  /// **'{name} [离线/未连接]'**
  String setOfflineSuffix(String name);

  /// No description provided for @setDefaultEndpoint.
  ///
  /// In zh, this message translates to:
  /// **'默认音频端点 (Default Render)'**
  String get setDefaultEndpoint;

  /// No description provided for @setNoEndpoint.
  ///
  /// In zh, this message translates to:
  /// **'无可用音频端点'**
  String get setNoEndpoint;

  /// No description provided for @setApoAttached.
  ///
  /// In zh, this message translates to:
  /// **'已挂接（等有声音播放时开始）'**
  String get setApoAttached;

  /// No description provided for @setProcessing.
  ///
  /// In zh, this message translates to:
  /// **'处理中...'**
  String get setProcessing;

  /// No description provided for @setApoRegistered.
  ///
  /// In zh, this message translates to:
  /// **'已向目标设备注册 System APO 钩子并完成服务同步'**
  String get setApoRegistered;

  /// No description provided for @setApoAttachFailed.
  ///
  /// In zh, this message translates to:
  /// **'APO 附加未完成'**
  String get setApoAttachFailed;

  /// No description provided for @setApoUnregistered.
  ///
  /// In zh, this message translates to:
  /// **'已安全卸载 APO 钩子并精确还原原始系统/厂商驱动'**
  String get setApoUnregistered;

  /// No description provided for @setApoUnregisterFailed.
  ///
  /// In zh, this message translates to:
  /// **'APO 卸载未完成'**
  String get setApoUnregisterFailed;

  /// No description provided for @setCompositeSlot.
  ///
  /// In zh, this message translates to:
  /// **'复合插槽'**
  String get setCompositeSlot;

  /// No description provided for @apoCompositeTip.
  ///
  /// In zh, this message translates to:
  /// **'复合插槽只能在附加前选；附加后要改，先卸载再选。'**
  String get apoCompositeTip;

  /// No description provided for @setRefreshStatus.
  ///
  /// In zh, this message translates to:
  /// **'刷新状态'**
  String get setRefreshStatus;

  /// No description provided for @setApoSafetyNote.
  ///
  /// In zh, this message translates to:
  /// **'放心：所有改动都有快照保护，卸载时会把原来的驱动配置完整还原。'**
  String get setApoSafetyNote;

  /// No description provided for @apoModeHint.
  ///
  /// In zh, this message translates to:
  /// **'先在这里选要附加到哪个设备，再点下方「一键附加」才真正生效（「一键卸载」移除）。勾选某个设备会同时选中它，电平和可视化跟随选中的设备。'**
  String get apoModeHint;

  /// No description provided for @apoSwitchDetachTitle.
  ///
  /// In zh, this message translates to:
  /// **'正在卸载 System APO'**
  String get apoSwitchDetachTitle;

  /// No description provided for @apoSwitchDetachHint.
  ///
  /// In zh, this message translates to:
  /// **'模式切换需先完成卸载，期间模式选项暂时锁定；卸载完成后将自动切换，请勿重复操作。'**
  String get apoSwitchDetachHint;

  /// No description provided for @apoEngineNoteActive.
  ///
  /// In zh, this message translates to:
  /// **'正在处理：经过这个设备的声音都由 AuraDSP 实时处理（APO 模式下插件链不工作）。'**
  String get apoEngineNoteActive;

  /// No description provided for @apoEngineDetail.
  ///
  /// In zh, this message translates to:
  /// **'引擎实际：{rate} Hz · {ch} 声道 · {n} 个参数已生效'**
  String apoEngineDetail(String rate, String ch, String n);

  /// No description provided for @apoEngineNoteWaiting.
  ///
  /// In zh, this message translates to:
  /// **'APO 已附加，引擎还在准备，就绪前声音直通。'**
  String get apoEngineNoteWaiting;

  /// No description provided for @apoEngineNoteFault.
  ///
  /// In zh, this message translates to:
  /// **'引擎出了问题，已自动切回直通，系统声音不受影响。重新附加一次，或重启应用再试。'**
  String get apoEngineNoteFault;

  /// No description provided for @apoEngineNoteLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'APO 已附加，但引擎没能启动，声音暂时直通。确认安装完整后，重新附加或重装应用。'**
  String get apoEngineNoteLoadFailed;

  /// No description provided for @setApoHeartbeat.
  ///
  /// In zh, this message translates to:
  /// **'心跳正常（{sr} Hz · {frames} 帧）'**
  String setApoHeartbeat(int sr, int frames);

  /// No description provided for @setDriverOffline.
  ///
  /// In zh, this message translates to:
  /// **'{name} [未检测到/离线]'**
  String setDriverOffline(String name);

  /// No description provided for @setVaioReady.
  ///
  /// In zh, this message translates to:
  /// **'auravaio kmdf {track} 驱动已就绪（sysvad）'**
  String setVaioReady(String track);

  /// No description provided for @setVaioMissing.
  ///
  /// In zh, this message translates to:
  /// **'未检测到 AuraVAIO 虚拟声卡驱动'**
  String get setVaioMissing;

  /// No description provided for @setVaioGuardPaused.
  ///
  /// In zh, this message translates to:
  /// **'上次没正常退出，VAIO 桥的自动启动先暂停了（防崩溃保护）'**
  String get setVaioGuardPaused;

  /// No description provided for @setVaioStartAnyway.
  ///
  /// In zh, this message translates to:
  /// **'仍然启动'**
  String get setVaioStartAnyway;

  /// No description provided for @setVaioUnknown.
  ///
  /// In zh, this message translates to:
  /// **'未检测'**
  String get setVaioUnknown;

  /// No description provided for @vaioStatusNotInstalled.
  ///
  /// In zh, this message translates to:
  /// **'未安装'**
  String get vaioStatusNotInstalled;

  /// No description provided for @vaioStatusLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'加载失败'**
  String get vaioStatusLoadFailed;

  /// No description provided for @vaioStatusReady.
  ///
  /// In zh, this message translates to:
  /// **'{track} 驱动已就绪'**
  String vaioStatusReady(String track);

  /// No description provided for @setInstallDriverUac.
  ///
  /// In zh, this message translates to:
  /// **'UAC提权安装驱动'**
  String get setInstallDriverUac;

  /// No description provided for @setInstallDriverUacPrompt.
  ///
  /// In zh, this message translates to:
  /// **'正在请求管理员权限，请在系统弹窗里点「允许」，来安装驱动…'**
  String get setInstallDriverUacPrompt;

  /// No description provided for @setVaioInstallOk.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 驱动已成功安装并通过系统验收！'**
  String get setVaioInstallOk;

  /// No description provided for @setVaioInstallUnverified.
  ///
  /// In zh, this message translates to:
  /// **'装是装了，但还没检测到 AuraVAIO 设备——多半是测试签名没开、驱动加载不了。开启测试签名后重试。'**
  String get setVaioInstallUnverified;

  /// No description provided for @setDriverInstallFailed.
  ///
  /// In zh, this message translates to:
  /// **'驱动安装未完成'**
  String get setDriverInstallFailed;

  /// No description provided for @setUninstallDriver.
  ///
  /// In zh, this message translates to:
  /// **'卸载驱动'**
  String get setUninstallDriver;

  /// No description provided for @setVaioUninstallOk.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 驱动已成功卸载'**
  String get setVaioUninstallOk;

  /// No description provided for @setVaioUninstallUnverified.
  ///
  /// In zh, this message translates to:
  /// **'驱动卸载未生效：仍检测到 AuraVAIO 设备'**
  String get setVaioUninstallUnverified;

  /// No description provided for @setDriverUninstallFailed.
  ///
  /// In zh, this message translates to:
  /// **'卸载未完成'**
  String get setDriverUninstallFailed;

  /// No description provided for @setRedetect.
  ///
  /// In zh, this message translates to:
  /// **'检测'**
  String get setRedetect;

  /// No description provided for @setWasapiDesc.
  ///
  /// In zh, this message translates to:
  /// **'用系统自带的 WASAPI 音频引擎，不用装额外驱动'**
  String get setWasapiDesc;

  /// No description provided for @setRefreshDevice.
  ///
  /// In zh, this message translates to:
  /// **'检测'**
  String get setRefreshDevice;

  /// No description provided for @setAsioRegisterUac.
  ///
  /// In zh, this message translates to:
  /// **'UAC提权注册驱动'**
  String get setAsioRegisterUac;

  /// No description provided for @setAsioRegisterPrompt.
  ///
  /// In zh, this message translates to:
  /// **'正在请求管理员权限，来注册虚拟驱动…'**
  String get setAsioRegisterPrompt;

  /// No description provided for @setAsioRegisterOk.
  ///
  /// In zh, this message translates to:
  /// **'虚拟 ASIO 驱动注册成功，现在可以在音乐软件里选它了'**
  String get setAsioRegisterOk;

  /// No description provided for @setAsioRegisterFailed.
  ///
  /// In zh, this message translates to:
  /// **'注册失败，请使用管理员权限重试'**
  String get setAsioRegisterFailed;

  /// No description provided for @setAsioUnregisterOk.
  ///
  /// In zh, this message translates to:
  /// **'虚拟 ASIO 驱动已从系统注销'**
  String get setAsioUnregisterOk;

  /// No description provided for @setAsioUnregisterFailed.
  ///
  /// In zh, this message translates to:
  /// **'注销失败，请使用管理员权限重试'**
  String get setAsioUnregisterFailed;

  /// No description provided for @gateHintThreshold.
  ///
  /// In zh, this message translates to:
  /// **'低于该电平的背景底噪将被衰减。太高会吃掉弱音尾音，太低门几乎不动作。'**
  String get gateHintThreshold;

  /// No description provided for @gateHysteresis.
  ///
  /// In zh, this message translates to:
  /// **'迟滞防抖'**
  String get gateHysteresis;

  /// No description provided for @gateHintHysteresis.
  ///
  /// In zh, this message translates to:
  /// **'开门与关门之间的电平缓冲差。防止信号在阈值临界点反复振荡抽吸，确保人声起伏时门状态平稳自然。'**
  String get gateHintHysteresis;

  /// No description provided for @gateRange.
  ///
  /// In zh, this message translates to:
  /// **'衰减底线'**
  String get gateRange;

  /// No description provided for @gateHintRange.
  ///
  /// In zh, this message translates to:
  /// **'门完全关闭时的最大衰减深度。设为 -60dB 为静音，设为 -12~-24dB 可保留自然背景底噪，避免数码窒息感。'**
  String get gateHintRange;

  /// No description provided for @gateHold.
  ///
  /// In zh, this message translates to:
  /// **'保持时间'**
  String get gateHold;

  /// No description provided for @gateHintHold.
  ///
  /// In zh, this message translates to:
  /// **'信号跌破关门阈值后，保持完全导通的毫秒数。防止语间停顿或鼓点泛音被过早斩断。'**
  String get gateHintHold;

  /// No description provided for @gateHintAttack.
  ///
  /// In zh, this message translates to:
  /// **'信号越过开启阈值后门打开的速度。太慢会吃掉起音，太快可能引入瞬态爆音。'**
  String get gateHintAttack;

  /// No description provided for @gateHintRelease.
  ///
  /// In zh, this message translates to:
  /// **'保持时间结束后门平滑关闭到衰减底线所需时间。较长的时间让淡出更自然。'**
  String get gateHintRelease;

  /// No description provided for @gateHintSidechain.
  ///
  /// In zh, this message translates to:
  /// **'噪声门输出响度自动补偿。'**
  String get gateHintSidechain;

  /// No description provided for @gateHintDeess.
  ///
  /// In zh, this message translates to:
  /// **'针对高频咝咝声、齿音（s/sh/ch）进行动态衰减，保留低频自然丰满度。'**
  String get gateHintDeess;

  /// No description provided for @gateHintDeessFreq.
  ///
  /// In zh, this message translates to:
  /// **'检测齿音（s/sh 音）的侧链频段。齿音重往低调，太闷往高调。'**
  String get gateHintDeessFreq;

  /// No description provided for @gateHintDeessAmount.
  ///
  /// In zh, this message translates to:
  /// **'齿音压制强度。只衰减高频成分，低频人声不动。'**
  String get gateHintDeessAmount;

  /// No description provided for @gateHintDeessThreshold.
  ///
  /// In zh, this message translates to:
  /// **'齿音检波阈值（dBFS）。数值越低越容易触发，压制越明显。'**
  String get gateHintDeessThreshold;

  /// No description provided for @gateHintAutoGain.
  ///
  /// In zh, this message translates to:
  /// **'实时补偿噪声门造成的整体电平下降，保持响度不塌。'**
  String get gateHintAutoGain;

  /// No description provided for @compThreshold.
  ///
  /// In zh, this message translates to:
  /// **'压缩阈值'**
  String get compThreshold;

  /// No description provided for @compHintThreshold.
  ///
  /// In zh, this message translates to:
  /// **'信号触发动态压限的中心门槛。软拐点从“门槛 − 拐点/2”开始过渡，低于该点的声音保持原样，高于门槛后按比率压制。'**
  String get compHintThreshold;

  /// No description provided for @compRatio.
  ///
  /// In zh, this message translates to:
  /// **'压缩比率'**
  String get compRatio;

  /// No description provided for @compKnee.
  ///
  /// In zh, this message translates to:
  /// **'软拐点'**
  String get compKnee;

  /// No description provided for @compHintKnee.
  ///
  /// In zh, this message translates to:
  /// **'0 = 硬拐点；增大后阈值附近的压缩过渡更平滑，减少突兀感。'**
  String get compHintKnee;

  /// No description provided for @compAttack.
  ///
  /// In zh, this message translates to:
  /// **'起效时间'**
  String get compAttack;

  /// No description provided for @compHintAttack.
  ///
  /// In zh, this message translates to:
  /// **'压缩起效速度。越短越能抓住瞬态，太长会漏掉冲击。'**
  String get compHintAttack;

  /// No description provided for @compRelease.
  ///
  /// In zh, this message translates to:
  /// **'释放时间'**
  String get compRelease;

  /// No description provided for @compModeClassic.
  ///
  /// In zh, this message translates to:
  /// **'经典'**
  String get compModeClassic;

  /// No description provided for @compMode.
  ///
  /// In zh, this message translates to:
  /// **'模式'**
  String get compMode;

  /// No description provided for @compModeHint.
  ///
  /// In zh, this message translates to:
  /// **'经典模式使用一组全局参数统一处理；分频模式按 1–7 段分别设置。阈值决定从哪里开始压缩，比率决定压缩强度，起效时间与释放时间决定响应速度。'**
  String get compModeHint;

  /// No description provided for @compBandSection.
  ///
  /// In zh, this message translates to:
  /// **'频段'**
  String get compBandSection;

  /// No description provided for @compBandFrequency.
  ///
  /// In zh, this message translates to:
  /// **'频率'**
  String get compBandFrequency;

  /// No description provided for @compHintBandFrequency.
  ///
  /// In zh, this message translates to:
  /// **'该频段的频率位置；相邻频段的频率会按顺序约束。'**
  String get compHintBandFrequency;

  /// No description provided for @compModeCrossover.
  ///
  /// In zh, this message translates to:
  /// **'分频'**
  String get compModeCrossover;

  /// No description provided for @compGlobalGroup.
  ///
  /// In zh, this message translates to:
  /// **'全局'**
  String get compGlobalGroup;

  /// No description provided for @compAdvanced.
  ///
  /// In zh, this message translates to:
  /// **'高级'**
  String get compAdvanced;

  /// No description provided for @compAutoGainCard.
  ///
  /// In zh, this message translates to:
  /// **'自动增益'**
  String get compAutoGainCard;

  /// No description provided for @compChannelRoutingCard.
  ///
  /// In zh, this message translates to:
  /// **'声道路由'**
  String get compChannelRoutingCard;

  /// No description provided for @compChannelMode.
  ///
  /// In zh, this message translates to:
  /// **'路由模式'**
  String get compChannelMode;

  /// No description provided for @compChannelModeChannel.
  ///
  /// In zh, this message translates to:
  /// **'逐声道'**
  String get compChannelModeChannel;

  /// No description provided for @compChannelModePair.
  ///
  /// In zh, this message translates to:
  /// **'逐对'**
  String get compChannelModePair;

  /// No description provided for @compSystemFxPartialHint.
  ///
  /// In zh, this message translates to:
  /// **'系统全局模式只同步压缩阈值、比率、软拐点、起效与释放；其余控件在系统侧无对应能力，已禁用。'**
  String get compSystemFxPartialHint;

  /// No description provided for @compScHpf.
  ///
  /// In zh, this message translates to:
  /// **'侧链高通'**
  String get compScHpf;

  /// No description provided for @compHintScHpf.
  ///
  /// In zh, this message translates to:
  /// **'仅对检波器生效：低于此频率的声音不触发压缩；0 = 关闭。'**
  String get compHintScHpf;

  /// No description provided for @compQuickHintMultiband.
  ///
  /// In zh, this message translates to:
  /// **'分频模式：每段独立设置阈值、比率、起效时间与释放时间；软拐点、干湿比与输出仍为全局。'**
  String get compQuickHintMultiband;

  /// No description provided for @compMultibandSummary.
  ///
  /// In zh, this message translates to:
  /// **'多段 · {n} 段参与'**
  String compMultibandSummary(int n);

  /// No description provided for @compMultibandCardHint.
  ///
  /// In zh, this message translates to:
  /// **'分频模式下请在高级区的频段组卡中调整每段参数。'**
  String get compMultibandCardHint;

  /// No description provided for @compMultiband.
  ///
  /// In zh, this message translates to:
  /// **'真多段压缩'**
  String get compMultiband;

  /// No description provided for @compMultibandUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'Android 系统音效暂不支持真多段；请在桌面/Windows 使用。'**
  String get compMultibandUnsupported;

  /// No description provided for @compBandLabel.
  ///
  /// In zh, this message translates to:
  /// **'频段 {n}'**
  String compBandLabel(int n);

  /// No description provided for @compBandEnable.
  ///
  /// In zh, this message translates to:
  /// **'启用'**
  String get compBandEnable;

  /// No description provided for @compBandSolo.
  ///
  /// In zh, this message translates to:
  /// **'单听'**
  String get compBandSolo;

  /// No description provided for @compBandMute.
  ///
  /// In zh, this message translates to:
  /// **'静音'**
  String get compBandMute;

  /// No description provided for @compBandWeightIgnored.
  ///
  /// In zh, this message translates to:
  /// **'多段模式使用每段独立参数；单段频谱权重图已隐藏。'**
  String get compBandWeightIgnored;

  /// No description provided for @compMix.
  ///
  /// In zh, this message translates to:
  /// **'干湿比'**
  String get compMix;

  /// No description provided for @compHintMix.
  ///
  /// In zh, this message translates to:
  /// **'100% 为全湿（只输出压缩后的声音）；降低会混入原始干声，用于并行压缩。'**
  String get compHintMix;

  /// No description provided for @compHintRatio.
  ///
  /// In zh, this message translates to:
  /// **'压缩比率决定压缩段斜率：4.0 表示超过阈值每 4 dB 输出只增加 1 dB；实际斜率还会被频段权重缩放。'**
  String get compHintRatio;

  /// No description provided for @compHintBandRatio.
  ///
  /// In zh, this message translates to:
  /// **'这一段压缩比率：4.0 表示超过阈值每 4 dB 输出只增加 1 dB；主卡摘要按该段权重折算。'**
  String get compHintBandRatio;

  /// No description provided for @compRatioEffective.
  ///
  /// In zh, this message translates to:
  /// **'有效比率 {effective}:1（全局 {ratio}:1 × 7 段平均权重 {weight}；负权重压缩、正权重扩展）'**
  String compRatioEffective(String effective, String ratio, String weight);

  /// No description provided for @compHintRelease.
  ///
  /// In zh, this message translates to:
  /// **'压缩后的恢复速度。越短越敏捷、瞬态更突出；越长越平滑通透。'**
  String get compHintRelease;

  /// No description provided for @compHintBandwidth.
  ///
  /// In zh, this message translates to:
  /// **'频域分析带宽精细度。粗糙模式响应极快、适合电子流行；精细模式分频更精准、适合人声器乐。'**
  String get compHintBandwidth;

  /// No description provided for @compHintTiming.
  ///
  /// In zh, this message translates to:
  /// **'算法滤波器时间常数策略。瞬态模式保留微动态；平衡模式通用；零延迟模式无缓冲延迟。'**
  String get compHintTiming;

  /// No description provided for @compBandsTitle.
  ///
  /// In zh, this message translates to:
  /// **'分频段动态压限微调 (7 Bands)'**
  String get compBandsTitle;

  /// No description provided for @compHintBands.
  ///
  /// In zh, this message translates to:
  /// **'7 段可分别设置分频中心与压限/扩展权重；权重乘以全局 threshold/ratio 的压缩量（负值压缩、正值扩展），不另设每段阈值。'**
  String get compHintBands;

  /// No description provided for @compBandsFlatWarning.
  ///
  /// In zh, this message translates to:
  /// **'频带压限权重全为 0：压限器不会产生任何增益衰减。'**
  String get compBandsFlatWarning;

  /// No description provided for @compBandsRestoreDefault.
  ///
  /// In zh, this message translates to:
  /// **'恢复默认频带'**
  String get compBandsRestoreDefault;

  /// No description provided for @bandSub.
  ///
  /// In zh, this message translates to:
  /// **'极低频'**
  String get bandSub;

  /// No description provided for @bandLow.
  ///
  /// In zh, this message translates to:
  /// **'低频'**
  String get bandLow;

  /// No description provided for @bandLowMid.
  ///
  /// In zh, this message translates to:
  /// **'中低频'**
  String get bandLowMid;

  /// No description provided for @bandMid.
  ///
  /// In zh, this message translates to:
  /// **'中频'**
  String get bandMid;

  /// No description provided for @bandHighMid.
  ///
  /// In zh, this message translates to:
  /// **'中高频'**
  String get bandHighMid;

  /// No description provided for @bandHigh.
  ///
  /// In zh, this message translates to:
  /// **'高频'**
  String get bandHigh;

  /// No description provided for @bandUltra.
  ///
  /// In zh, this message translates to:
  /// **'超高频'**
  String get bandUltra;

  /// No description provided for @compBandFreq.
  ///
  /// In zh, this message translates to:
  /// **'分频中心频率'**
  String get compBandFreq;

  /// No description provided for @compBandAmount.
  ///
  /// In zh, this message translates to:
  /// **'压限 / 扩展数值'**
  String get compBandAmount;

  /// No description provided for @compHintBandAmount.
  ///
  /// In zh, this message translates to:
  /// **'负值为动态压缩压制，正值为动态扩展。默认 -0.35。'**
  String get compHintBandAmount;

  /// No description provided for @eelUnclosedString.
  ///
  /// In zh, this message translates to:
  /// **'字符串未闭合（跨行）'**
  String get eelUnclosedString;

  /// No description provided for @eelUnmatchedClose.
  ///
  /// In zh, this message translates to:
  /// **'多余的 \"{ch}\"（无匹配的开括号）'**
  String eelUnmatchedClose(String ch);

  /// No description provided for @eelBlockCommentUnclosed.
  ///
  /// In zh, this message translates to:
  /// **'块注释未闭合（/* 缺少对应的 */）'**
  String get eelBlockCommentUnclosed;

  /// No description provided for @eelUnclosedQuote.
  ///
  /// In zh, this message translates to:
  /// **'\"{ch}\" 未闭合（始于第 {line} 行第 {col} 列）'**
  String eelUnclosedQuote(String ch, int line, int col);

  /// No description provided for @eelMissingInit.
  ///
  /// In zh, this message translates to:
  /// **'缺少 @init 段（引擎会拒绝编译）'**
  String get eelMissingInit;

  /// No description provided for @eelMissingSample.
  ///
  /// In zh, this message translates to:
  /// **'缺少 @sample 段（引擎会拒绝编译）'**
  String get eelMissingSample;

  /// No description provided for @eelEmptyInit.
  ///
  /// In zh, this message translates to:
  /// **'初始化段为空（@init 段要求包含至少一条执行语句或变量初始化）'**
  String get eelEmptyInit;

  /// No description provided for @eelEmptySample.
  ///
  /// In zh, this message translates to:
  /// **'@sample 段为空（将输出静音），确认不是漏写？'**
  String get eelEmptySample;

  /// No description provided for @eelReadonlyAssign.
  ///
  /// In zh, this message translates to:
  /// **'{name} 是只读变量，赋值不会生效'**
  String eelReadonlyAssign(String name);

  /// No description provided for @ioNoInputDevices.
  ///
  /// In zh, this message translates to:
  /// **'无可用输入设备'**
  String get ioNoInputDevices;

  /// No description provided for @ioRefreshDevice.
  ///
  /// In zh, this message translates to:
  /// **'刷新设备'**
  String get ioRefreshDevice;

  /// No description provided for @ioLoopbackDesc.
  ///
  /// In zh, this message translates to:
  /// **'默认内录/环回模式：实时采集系统主回放端点音频'**
  String get ioLoopbackDesc;

  /// No description provided for @ioExclusiveDesc.
  ///
  /// In zh, this message translates to:
  /// **'针对指定硬件/虚拟端口进行低延迟 WASAPI 独占/共享采集'**
  String get ioExclusiveDesc;

  /// No description provided for @ioInputLabel.
  ///
  /// In zh, this message translates to:
  /// **'输入'**
  String get ioInputLabel;

  /// No description provided for @ioVaioEndpointDesc.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 虚拟输入（立体声 / 7.1）'**
  String get ioVaioEndpointDesc;

  /// No description provided for @ioVaioEndpointDescLayout.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 虚拟输入端点 ({layout})'**
  String ioVaioEndpointDescLayout(String layout);

  /// No description provided for @ioWorkFormat.
  ///
  /// In zh, this message translates to:
  /// **'工作格式'**
  String get ioWorkFormat;

  /// No description provided for @ioWorkFormatValue.
  ///
  /// In zh, this message translates to:
  /// **'{bits} 位 / {rate}'**
  String ioWorkFormatValue(int bits, String rate);

  /// No description provided for @ioChannelStatus.
  ///
  /// In zh, this message translates to:
  /// **'通道状态'**
  String get ioChannelStatus;

  /// No description provided for @ioVaioActive.
  ///
  /// In zh, this message translates to:
  /// **'活跃传输中'**
  String get ioVaioActive;

  /// No description provided for @ioVaioReady.
  ///
  /// In zh, this message translates to:
  /// **'就绪'**
  String get ioVaioReady;

  /// No description provided for @ioVaioGuideShort.
  ///
  /// In zh, this message translates to:
  /// **'在系统声音设置或播放器里，把输出选成 AuraVAIO。'**
  String get ioVaioGuideShort;

  /// No description provided for @ioAsioChannelLabel.
  ///
  /// In zh, this message translates to:
  /// **'输入通道'**
  String get ioAsioChannelLabel;

  /// No description provided for @ioAsioActive.
  ///
  /// In zh, this message translates to:
  /// **'音乐软件已连接，正在传输'**
  String get ioAsioActive;

  /// No description provided for @ioAsioWait.
  ///
  /// In zh, this message translates to:
  /// **'等音乐软件连接（还没打开）'**
  String get ioAsioWait;

  /// No description provided for @ioAsioGuide.
  ///
  /// In zh, this message translates to:
  /// **'在音乐软件（FL Studio / Cubase / Reaper / Ableton）里把音频设备选成 \"AuraDSP Driver\"，工程的声音就会送到这里。'**
  String get ioAsioGuide;

  /// No description provided for @ioModeLabel.
  ///
  /// In zh, this message translates to:
  /// **'模式'**
  String get ioModeLabel;

  /// No description provided for @ioNoOutputDevices.
  ///
  /// In zh, this message translates to:
  /// **'无可用输出设备'**
  String get ioNoOutputDevices;

  /// No description provided for @ioNoAvailableSoundCard.
  ///
  /// In zh, this message translates to:
  /// **'无可用声卡'**
  String get ioNoAvailableSoundCard;

  /// No description provided for @ioInputOverriddenByVaio.
  ///
  /// In zh, this message translates to:
  /// **'现在由 VAIO 桥接管，这里的输入选择不起作用。把播放器的输出改到 AuraVAIO 设备即可。'**
  String get ioInputOverriddenByVaio;

  /// No description provided for @ioOnlyVirtualOutputs.
  ///
  /// In zh, this message translates to:
  /// **'只有虚拟输出（没有物理声卡）'**
  String get ioOnlyVirtualOutputs;

  /// No description provided for @ioPhysicalOutput.
  ///
  /// In zh, this message translates to:
  /// **'物理输出'**
  String get ioPhysicalOutput;

  /// No description provided for @ioAutoSelect.
  ///
  /// In zh, this message translates to:
  /// **'自动选择（非AuraVAIO）'**
  String get ioAutoSelect;

  /// No description provided for @ioNoPhysicalOutputs.
  ///
  /// In zh, this message translates to:
  /// **'无可用物理输出设备'**
  String get ioNoPhysicalOutputs;

  /// No description provided for @ioProcessedFrames.
  ///
  /// In zh, this message translates to:
  /// **'已处理帧'**
  String get ioProcessedFrames;

  /// No description provided for @ioOutputLabel.
  ///
  /// In zh, this message translates to:
  /// **'输出'**
  String get ioOutputLabel;

  /// No description provided for @ioAsioHwOutput.
  ///
  /// In zh, this message translates to:
  /// **'AuraDSP ASIO Client 硬件输出'**
  String get ioAsioHwOutput;

  /// No description provided for @ioChannelMap.
  ///
  /// In zh, this message translates to:
  /// **'声道映射'**
  String get ioChannelMap;

  /// No description provided for @ioChannelPair.
  ///
  /// In zh, this message translates to:
  /// **'通道 {p1} / {p2}'**
  String ioChannelPair(int p1, int p2);

  /// No description provided for @ioOutputStatus.
  ///
  /// In zh, this message translates to:
  /// **'输出状态'**
  String get ioOutputStatus;

  /// No description provided for @ioAsioPassthrough.
  ///
  /// In zh, this message translates to:
  /// **'正在直通硬件监听 (超低延迟)'**
  String get ioAsioPassthrough;

  /// No description provided for @ioAsioReadyStatus.
  ///
  /// In zh, this message translates to:
  /// **'就绪（等驱动会话）'**
  String get ioAsioReadyStatus;

  /// No description provided for @catInput.
  ///
  /// In zh, this message translates to:
  /// **'输入'**
  String get catInput;

  /// No description provided for @catTone.
  ///
  /// In zh, this message translates to:
  /// **'音色'**
  String get catTone;

  /// No description provided for @catEq.
  ///
  /// In zh, this message translates to:
  /// **'均衡'**
  String get catEq;

  /// No description provided for @catStage.
  ///
  /// In zh, this message translates to:
  /// **'声场'**
  String get catStage;

  /// No description provided for @catSpace.
  ///
  /// In zh, this message translates to:
  /// **'空间效果'**
  String get catSpace;

  /// No description provided for @catStereo.
  ///
  /// In zh, this message translates to:
  /// **'立体声'**
  String get catStereo;

  /// No description provided for @catOutput.
  ///
  /// In zh, this message translates to:
  /// **'输出'**
  String get catOutput;

  /// No description provided for @catEffect.
  ///
  /// In zh, this message translates to:
  /// **'效果'**
  String get catEffect;

  /// No description provided for @arbmagMinPoints.
  ///
  /// In zh, this message translates to:
  /// **'至少需要 2 个有效频点（频率 增益dB; …）'**
  String get arbmagMinPoints;

  /// No description provided for @arbmagGraphicEqInvalid.
  ///
  /// In zh, this message translates to:
  /// **'GraphicEQ 无效：{err}'**
  String arbmagGraphicEqInvalid(String err);

  /// No description provided for @arbmagReadFailed.
  ///
  /// In zh, this message translates to:
  /// **'读取文件失败: {err}'**
  String arbmagReadFailed(String err);

  /// No description provided for @arbmagPoints.
  ///
  /// In zh, this message translates to:
  /// **'{n} 频点'**
  String arbmagPoints(int n);

  /// No description provided for @arbmagNodes.
  ///
  /// In zh, this message translates to:
  /// **'已载入 {count} 个频点'**
  String arbmagNodes(int count);

  /// No description provided for @bassHintIntensity.
  ///
  /// In zh, this message translates to:
  /// **'增强低音量感与冲击力。越高低频下潜越震撼，建议适度提升防轰头。'**
  String get bassHintIntensity;

  /// No description provided for @bassHintFrequency.
  ///
  /// In zh, this message translates to:
  /// **'低音增强作用的最高频率。低于该频率的声音将被加厚，一般建议 60~120Hz。'**
  String get bassHintFrequency;

  /// No description provided for @irEnvelope.
  ///
  /// In zh, this message translates to:
  /// **'脉冲响应包络'**
  String get irEnvelope;

  /// No description provided for @irMirrorR.
  ///
  /// In zh, this message translates to:
  /// **'R (镜像)'**
  String get irMirrorR;

  /// No description provided for @convHintMix.
  ///
  /// In zh, this message translates to:
  /// **'卷积混响混合比。0% 为原始干声，100% 完全沉浸在采样的空间声学混响中。'**
  String get convHintMix;

  /// No description provided for @xfHintPreset.
  ///
  /// In zh, this message translates to:
  /// **'切换经典硬件耳机串扰模拟算法预设或自定义微调。消除耳机“头中效应”，还原自然音箱声场。'**
  String get xfHintPreset;

  /// No description provided for @xfHintCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义串扰低通截止频率与互馈衰减深度微调。'**
  String get xfHintCustom;

  /// No description provided for @xfHintCutoff.
  ///
  /// In zh, this message translates to:
  /// **'串扰低通滤波器的截止频率 (300 ~ 2000 Hz)。频率越高，被互馈到对侧声道的频带范围越宽。'**
  String get xfHintCutoff;

  /// No description provided for @xfHintFeed.
  ///
  /// In zh, this message translates to:
  /// **'低频串扰互馈衰减量 (1.0 ~ 15.0 dB)。数值越小互馈越多、声场越宽；数值越大串扰越轻微。'**
  String get xfHintFeed;

  /// No description provided for @dqHintAttack.
  ///
  /// In zh, this message translates to:
  /// **'频段能量越过阈值后压下来的速度。太慢吃掉瞬态，太快可能有咔哒感。'**
  String get dqHintAttack;

  /// No description provided for @dqHintRelease.
  ///
  /// In zh, this message translates to:
  /// **'能量跌回阈值以下后松开的速度。太短会有抽吸感，太长压住不放。'**
  String get dqHintRelease;

  /// No description provided for @dqShapeNote.
  ///
  /// In zh, this message translates to:
  /// **'Mid 为钟形带宽；Low/High 为搁架斜率共振。'**
  String get dqShapeNote;

  /// No description provided for @dqHintStaticGain.
  ///
  /// In zh, this message translates to:
  /// **'静态基础增益，常时有效；动态部分只做衰减。'**
  String get dqHintStaticGain;

  /// No description provided for @dqHintRange.
  ///
  /// In zh, this message translates to:
  /// **'频段能量超阈后最大再衰减多少。0 = 纯静态整形。'**
  String get dqHintRange;

  /// No description provided for @dqHintThreshold.
  ///
  /// In zh, this message translates to:
  /// **'该频段包络超过此电平才开始动态衰减。太低误杀，太高不动作。'**
  String get dqHintThreshold;

  /// No description provided for @dqIndepTiming.
  ///
  /// In zh, this message translates to:
  /// **'独立动态响应时常数'**
  String get dqIndepTiming;

  /// No description provided for @dqHintBandAttack.
  ///
  /// In zh, this message translates to:
  /// **'该频段专用的起音时间。'**
  String get dqHintBandAttack;

  /// No description provided for @dqHintBandRelease.
  ///
  /// In zh, this message translates to:
  /// **'该频段专用的释放时间。'**
  String get dqHintBandRelease;

  /// No description provided for @filterHintModes.
  ///
  /// In zh, this message translates to:
  /// **'HP 低于该频率衰减，LP 高于该频率衰减，BP 以该频率为中心通过。'**
  String get filterHintModes;

  /// No description provided for @filterHintResonance.
  ///
  /// In zh, this message translates to:
  /// **'谐振强度。BP 的带宽全靠它；HP/LP 只在转折处有峰。'**
  String get filterHintResonance;

  /// No description provided for @haasHintDelay.
  ///
  /// In zh, this message translates to:
  /// **'延迟侧 0~25ms（Haas 定位差）。12ms 附近声场出头中，太大则成回声。'**
  String get haasHintDelay;

  /// No description provided for @haasHintWet.
  ///
  /// In zh, this message translates to:
  /// **'湿声（延迟差分）比例。拉低保中央人声聚焦，单声道设备自动兼容。'**
  String get haasHintWet;

  /// No description provided for @inputGainTip.
  ///
  /// In zh, this message translates to:
  /// **'{label}: {gain} dB\n上下拖拽微调 · 双击归零'**
  String inputGainTip(String label, String gain);

  /// No description provided for @inputReset100.
  ///
  /// In zh, this message translates to:
  /// **'重置 100%'**
  String get inputReset100;

  /// No description provided for @inputFinal.
  ///
  /// In zh, this message translates to:
  /// **'最终: {desc}'**
  String inputFinal(String desc);

  /// No description provided for @inputResetHint.
  ///
  /// In zh, this message translates to:
  /// **'双击或点击恢复 100%'**
  String get inputResetHint;

  /// No description provided for @loudnessHint.
  ///
  /// In zh, this message translates to:
  /// **'小音量自动补低频和高频，大音量直通'**
  String get loudnessHint;

  /// No description provided for @postHintGain.
  ///
  /// In zh, this message translates to:
  /// **'全局总输出音量补偿，作用于限幅器之前。限幅器开启时上推会被门限兜住（表现为 LIMIT 表下坠），关掉限幅器才是纯输出增益。'**
  String get postHintGain;

  /// No description provided for @postCeiling.
  ///
  /// In zh, this message translates to:
  /// **'限幅阈值'**
  String get postCeiling;

  /// No description provided for @postHintCeiling.
  ///
  /// In zh, this message translates to:
  /// **'母带级前瞻限幅门限。超过此门限的瞬态将被透明压制，彻底防止任何削波失真与真峰值 (ISP) 溢出。'**
  String get postHintCeiling;

  /// No description provided for @postRelease.
  ///
  /// In zh, this message translates to:
  /// **'释放时间'**
  String get postRelease;

  /// No description provided for @postHintRelease.
  ///
  /// In zh, this message translates to:
  /// **'限幅器包络释放衰减时间。时间较短瞬态紧实有力，时间较长音质顺滑无抽吸感。'**
  String get postHintRelease;

  /// No description provided for @postLookahead.
  ///
  /// In zh, this message translates to:
  /// **'1.5ms 前瞻'**
  String get postLookahead;

  /// No description provided for @postHintLookahead.
  ///
  /// In zh, this message translates to:
  /// **'1.5ms 自适应平滑前瞻。开启后提供广播母带级零失真削峰，关闭则进入零延迟电竞/监听模式。'**
  String get postHintLookahead;

  /// No description provided for @postStereoLink.
  ///
  /// In zh, this message translates to:
  /// **'立体声联动'**
  String get postStereoLink;

  /// No description provided for @postHintStereoLink.
  ///
  /// In zh, this message translates to:
  /// **'开启后左右声道按能量最大侧联合限幅，防止大动态瞬态导致声像意外偏移。'**
  String get postHintStereoLink;

  /// No description provided for @reverbHintMix.
  ///
  /// In zh, this message translates to:
  /// **'混响声的音量占比。数值越高，空间空灵回荡感越强，如同置身音乐厅或教堂。'**
  String get reverbHintMix;

  /// No description provided for @reverbHintSize.
  ///
  /// In zh, this message translates to:
  /// **'模拟虚拟房间尺寸。尺寸越大，声场越开阔、反射间隔越长。'**
  String get reverbHintSize;

  /// No description provided for @reverbHintDecay.
  ///
  /// In zh, this message translates to:
  /// **'反射残响消散时间。数值越大，声音余韵回荡持续越久。'**
  String get reverbHintDecay;

  /// No description provided for @reverbHintWidth.
  ///
  /// In zh, this message translates to:
  /// **'立体声宽度作用于混响湿声与干声的差值：1.0 不改变原始宽度，大于 1 时放大 M/S 侧分量加宽，最高 2.0。'**
  String get reverbHintWidth;

  /// No description provided for @reverbHintDamp.
  ///
  /// In zh, this message translates to:
  /// **'高频阻尼吸收。越大音色越温暖柔和，越小越明亮通透。'**
  String get reverbHintDamp;

  /// No description provided for @reverbHintDry.
  ///
  /// In zh, this message translates to:
  /// **'原始直达声保留量。确保人声吐字清晰结实。'**
  String get reverbHintDry;

  /// No description provided for @reverbHintWidthMc.
  ///
  /// In zh, this message translates to:
  /// **'多声道 FDN 的宽度：只扩展 FL/FR、SL/SR、BL/BR 三对；中置与 LFE 不参与。'**
  String get reverbHintWidthMc;

  /// No description provided for @reverbEngineLabel.
  ///
  /// In zh, this message translates to:
  /// **'当前引擎'**
  String get reverbEngineLabel;

  /// No description provided for @reverbEngineStereo.
  ///
  /// In zh, this message translates to:
  /// **'立体声'**
  String get reverbEngineStereo;

  /// No description provided for @reverbEngineMc.
  ///
  /// In zh, this message translates to:
  /// **'多声道 FDN'**
  String get reverbEngineMc;

  /// No description provided for @reverbEngineOff.
  ///
  /// In zh, this message translates to:
  /// **'已关闭'**
  String get reverbEngineOff;

  /// No description provided for @reverbEngineInfo.
  ///
  /// In zh, this message translates to:
  /// **'混响根据当前声道拓扑自动选择：双声道立体声/双耳监听采用经典双通道扩散混响；离散多声道环境采用 8 阶反馈延迟网络 (FDN) 空间算法。'**
  String get reverbEngineInfo;

  /// No description provided for @reverbLfe.
  ///
  /// In zh, this message translates to:
  /// **'LFE 入混响'**
  String get reverbLfe;

  /// No description provided for @reverbLfeInfo.
  ///
  /// In zh, this message translates to:
  /// **'开启后 LFE 经 120Hz 低通与 -6dB 送入多声道混响；湿声回加前再经同一低通。立体声路径忽略。'**
  String get reverbLfeInfo;

  /// No description provided for @reverbPredelay.
  ///
  /// In zh, this message translates to:
  /// **'预延迟'**
  String get reverbPredelay;

  /// No description provided for @reverbPredelayInfo.
  ///
  /// In zh, this message translates to:
  /// **'混响前的延迟量（0–100ms）。与预设自带的基础预延迟相加；自定义模式从 0 起算。'**
  String get reverbPredelayInfo;

  /// No description provided for @reverbLegacyPreset.
  ///
  /// In zh, this message translates to:
  /// **'旧版预设 {id}'**
  String reverbLegacyPreset(int id);

  /// No description provided for @spatialHintRoom.
  ///
  /// In zh, this message translates to:
  /// **'模拟虚拟声学室的早期反射体量。数值越大反射越晚、空间感越开阔；晚期混响仍由混响卡独立承担。'**
  String get spatialHintRoom;

  /// No description provided for @spatialHintWidth.
  ///
  /// In zh, this message translates to:
  /// **'调整虚拟源张角（立体声虚拟与多声道双耳均生效；高度层同样应用）。拉大可获得脱箱广阔声场，适度调控以保声音饱满。'**
  String get spatialHintWidth;

  /// No description provided for @spatialHintFocus.
  ///
  /// In zh, this message translates to:
  /// **'控制中央人声与对白结像实体聚焦感。适度提升可令人声居中清晰且不被环绕声掩盖。'**
  String get spatialHintFocus;

  /// No description provided for @spatialHintGain.
  ///
  /// In zh, this message translates to:
  /// **'在静态能量归一化基础上的输出增益微调（−12 ~ +6 dB）。'**
  String get spatialHintGain;

  /// No description provided for @spatialHintLoudness.
  ///
  /// In zh, this message translates to:
  /// **'可选自动增益（默认关闭）：按本组件输入/输出 RMS 慢速平衡，避免空间化改变整体音量；不是测量级等响度校准。'**
  String get spatialHintLoudness;

  /// No description provided for @stereoHintWidth.
  ///
  /// In zh, this message translates to:
  /// **'拉伸左右耳声像边界。适度拉伸让耳机如大音箱脱箱，拉太大可能削弱中央人声聚焦。'**
  String get stereoHintWidth;

  /// No description provided for @tubeHintColor.
  ///
  /// In zh, this message translates to:
  /// **'模拟经典电子管偶次谐波失真。带来醇厚耐听的模拟胶片暖色调，消除数码干冷感。'**
  String get tubeHintColor;

  /// No description provided for @tubeHintTrim.
  ///
  /// In zh, this message translates to:
  /// **'电子管染色后的手动电平微调，只作用于湿信号（干声不动）。切换音色风格导致响度变化时用它找平。'**
  String get tubeHintTrim;

  /// No description provided for @tubeTriode.
  ///
  /// In zh, this message translates to:
  /// **'TRIODE (偶次谐波)'**
  String get tubeTriode;

  /// No description provided for @tubePentode.
  ///
  /// In zh, this message translates to:
  /// **'PENTODE (奇次谐波)'**
  String get tubePentode;

  /// No description provided for @tubeTape.
  ///
  /// In zh, this message translates to:
  /// **'TAPE (磁带温润)'**
  String get tubeTape;

  /// No description provided for @noAvailableDevice.
  ///
  /// In zh, this message translates to:
  /// **'无可用设备'**
  String get noAvailableDevice;

  /// No description provided for @vbBuses.
  ///
  /// In zh, this message translates to:
  /// **'VB 总线（关掉的那路直通）'**
  String get vbBuses;

  /// No description provided for @vbPluginTooltip.
  ///
  /// In zh, this message translates to:
  /// **'勾上 = 这路声音过插件（内置效果不受影响）'**
  String get vbPluginTooltip;

  /// No description provided for @vbPluginLockedHint.
  ///
  /// In zh, this message translates to:
  /// **'这路处理关着时插件不工作（设置都留着，打开就恢复）'**
  String get vbPluginLockedHint;

  /// No description provided for @vbAutoProtect.
  ///
  /// In zh, this message translates to:
  /// **'超预算自动保护'**
  String get vbAutoProtect;

  /// No description provided for @vbProtectHint.
  ///
  /// In zh, this message translates to:
  /// **'每个缓冲周期留给处理的时间很短（比如 128 帧 @ 48kHz 只有约 2.7 毫秒）。效果和插件要是持续超时，就会自动只保留当前监听这路的插件、其他路直通，避免爆音卡顿；负载降下来后自动恢复。'**
  String get vbProtectHint;

  /// No description provided for @vbProtectActiveTag.
  ///
  /// In zh, this message translates to:
  /// **'保护已激活'**
  String get vbProtectActiveTag;

  /// No description provided for @shelfHint.
  ///
  /// In zh, this message translates to:
  /// **'分频点以下整体托起/压低，补录音偏瘦的低频或收油腻的轰头'**
  String get shelfHint;

  /// No description provided for @shelfFreq.
  ///
  /// In zh, this message translates to:
  /// **'增益分频'**
  String get shelfFreq;

  /// No description provided for @shelfGain.
  ///
  /// In zh, this message translates to:
  /// **'增益'**
  String get shelfGain;

  /// No description provided for @bassShapingTitle.
  ///
  /// In zh, this message translates to:
  /// **'低音塑形'**
  String get bassShapingTitle;

  /// No description provided for @shelfFreqTooltip.
  ///
  /// In zh, this message translates to:
  /// **'设定低频搁架滤波器的分频截止频率点（40~400Hz），该频率以下的低音整体增减'**
  String get shelfFreqTooltip;

  /// No description provided for @shelfGainTooltip.
  ///
  /// In zh, this message translates to:
  /// **'分频点以下整体增益提升或衰减（-15~+15dB）。正值增强低频厚度，负值收紧轰鸣'**
  String get shelfGainTooltip;

  /// No description provided for @bassmonoFreqTooltip.
  ///
  /// In zh, this message translates to:
  /// **'低于此分频点的低频信号混合为单声道（20~300Hz），集中低音能量，消除低频相位抵消与混浊感'**
  String get bassmonoFreqTooltip;

  /// No description provided for @bassShapingMasterHint.
  ///
  /// In zh, this message translates to:
  /// **'总开关：任一模块开启即生效'**
  String get bassShapingMasterHint;

  /// No description provided for @bassShelfModule.
  ///
  /// In zh, this message translates to:
  /// **'低频搁架'**
  String get bassShelfModule;

  /// No description provided for @bassMonoModule.
  ///
  /// In zh, this message translates to:
  /// **'低频单声道化'**
  String get bassMonoModule;

  /// No description provided for @bassMonoDesc.
  ///
  /// In zh, this message translates to:
  /// **'把分频点以下的低频合并为单声道，消除相位抵消与浑浊。'**
  String get bassMonoDesc;

  /// No description provided for @channelSelection.
  ///
  /// In zh, this message translates to:
  /// **'声道选择'**
  String get channelSelection;

  /// No description provided for @bassShelfRoutingHint.
  ///
  /// In zh, this message translates to:
  /// **'选择应用低频搁架滤波的目标声道，未选择的声道直接直通。'**
  String get bassShelfRoutingHint;

  /// No description provided for @bassMonoPairsTooltip.
  ///
  /// In zh, this message translates to:
  /// **'选择低频单声道化作用的声道对。未勾选的声道对保持原样直通；立体声/双耳路径仅作用于 L/R。'**
  String get bassMonoPairsTooltip;

  /// No description provided for @bassMonoPairs.
  ///
  /// In zh, this message translates to:
  /// **'声道选择'**
  String get bassMonoPairs;

  /// No description provided for @bassMonoPairCount.
  ///
  /// In zh, this message translates to:
  /// **'已选 {count} 对'**
  String bassMonoPairCount(int count);

  /// No description provided for @bassMonoPairFront.
  ///
  /// In zh, this message translates to:
  /// **'前置'**
  String get bassMonoPairFront;

  /// No description provided for @bassMonoPairCenterLfe.
  ///
  /// In zh, this message translates to:
  /// **'中置+超低'**
  String get bassMonoPairCenterLfe;

  /// No description provided for @bassMonoPairSide.
  ///
  /// In zh, this message translates to:
  /// **'侧环绕'**
  String get bassMonoPairSide;

  /// No description provided for @bassMonoPairBack.
  ///
  /// In zh, this message translates to:
  /// **'后环绕'**
  String get bassMonoPairBack;

  /// No description provided for @bassMonoPairAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get bassMonoPairAll;

  /// No description provided for @bassMonoPairFrontOnly.
  ///
  /// In zh, this message translates to:
  /// **'仅前置'**
  String get bassMonoPairFrontOnly;

  /// No description provided for @bassMonoPairUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'当前输出无此声道对'**
  String get bassMonoPairUnavailable;

  /// No description provided for @bassMonoMerge.
  ///
  /// In zh, this message translates to:
  /// **'合并方式'**
  String get bassMonoMerge;

  /// No description provided for @bassMonoMergePerPair.
  ///
  /// In zh, this message translates to:
  /// **'每对独立'**
  String get bassMonoMergePerPair;

  /// No description provided for @bassMonoMergeGlobal.
  ///
  /// In zh, this message translates to:
  /// **'全部合并'**
  String get bassMonoMergeGlobal;

  /// No description provided for @bassMonoMergeSinglePairHint.
  ///
  /// In zh, this message translates to:
  /// **'仅选中一对时两种方式等价'**
  String get bassMonoMergeSinglePairHint;

  /// No description provided for @bassMonoNoneSelected.
  ///
  /// In zh, this message translates to:
  /// **'未选择声道对 · 当前不处理'**
  String get bassMonoNoneSelected;

  /// No description provided for @bassMonoIgnoredPairs.
  ///
  /// In zh, this message translates to:
  /// **'已忽略 {count} 对当前不存在的声道'**
  String bassMonoIgnoredPairs(int count);

  /// No description provided for @bassMonoLfeWarning.
  ///
  /// In zh, this message translates to:
  /// **'C/LFE 取平均会削弱中置与超低音的分离，通常不建议'**
  String get bassMonoLfeWarning;

  /// No description provided for @bassMonoStereoPathHint.
  ///
  /// In zh, this message translates to:
  /// **'立体声/矩阵/双耳路径：仅作用 L/R'**
  String get bassMonoStereoPathHint;

  /// No description provided for @retryNow.
  ///
  /// In zh, this message translates to:
  /// **'重试'**
  String get retryNow;

  /// No description provided for @sampleRateDeviceActual.
  ///
  /// In zh, this message translates to:
  /// **'设备实际：{rate} Hz'**
  String sampleRateDeviceActual(int rate);

  /// No description provided for @sampleRateFollowBridge.
  ///
  /// In zh, this message translates to:
  /// **'桥模式下采样率跟着 VB / ASIO 设备走；这里选的先存着，切回普通模式或下次启动时生效。'**
  String get sampleRateFollowBridge;

  /// No description provided for @sampleRateFollowApo.
  ///
  /// In zh, this message translates to:
  /// **'APO 模式下采样率由设备决定，这里设的是本机处理链想要的值。'**
  String get sampleRateFollowApo;

  /// No description provided for @channelsFollowApo.
  ///
  /// In zh, this message translates to:
  /// **'APO 模式下声道由设备决定，这里的设置不影响 APO 处理'**
  String get channelsFollowApo;

  /// Android 等平台采样率钉死态的卡内说明行；rate = 引擎/系统会话实际采样率（Hz）。仅在平台钉死时显示（替代「设备实际」行）。
  ///
  /// In zh, this message translates to:
  /// **'系统会话在用 {rate} Hz，由系统决定，暂时改不了'**
  String sampleRatePinnedBySystem(int rate);

  /// Android 等平台声道数量置灰时的说明行；count = 当前实际工作声道数（displayChannelCount）。
  ///
  /// In zh, this message translates to:
  /// **'宽度由系统会话决定（当前 {count} 声道）'**
  String channelWidthPinnedBySystem(int count);

  /// Android 等平台声道模式置灰时的说明行：等系统级多声道（HAL）支持落地后开放。
  ///
  /// In zh, this message translates to:
  /// **'系统级多声道支持就绪后，这里才能调'**
  String get channelModePendingHal;

  /// HAL 会话状态为 rebuilding（按新采样率重建会话）时，采样率钉死态的卡内说明行；rate = 会话上报的处理采样率（Hz）。
  ///
  /// In zh, this message translates to:
  /// **'正在用新采样率重建会话…（{rate} Hz）'**
  String sampleRatePinnedRebuilding(int rate);

  /// HAL 会话状态为 pass_through / degraded（旁通或降级）时，采样率钉死态的卡内说明行；reason = 已本地化的原因，rate = 会话上报的处理采样率（Hz）。
  ///
  /// In zh, this message translates to:
  /// **'已旁通（{reason}）· 会话 {rate} Hz'**
  String sampleRatePinnedBypassed(String reason, int rate);

  /// HAL 会话原因码 unsupported_width：该输出格式（采样率/格式组合）暂不支持。
  ///
  /// In zh, this message translates to:
  /// **'这个输出格式还不支持'**
  String get sessionReasonUnsupportedWidth;

  /// HAL 会话原因码 rate_out_of_range：系统会话的采样率超出引擎可处理范围。
  ///
  /// In zh, this message translates to:
  /// **'采样率超出范围'**
  String get sessionReasonRateOutOfRange;

  /// HAL 会话原因码 engine_reject：引擎初始化被拒绝或尚未就绪。
  ///
  /// In zh, this message translates to:
  /// **'引擎还没准备好'**
  String get sessionReasonEngineReject;

  /// HAL 会话原因码 geometry_mismatch：声道宽度（数据面几何）无法在原地重建，需重建会话。
  ///
  /// In zh, this message translates to:
  /// **'声道数不能直接改（要重建会话）'**
  String get sessionReasonGeometryMismatch;

  /// HAL 会话原因码未知/为 none 时的兜底文案（旁通或降级但未给出成因）。
  ///
  /// In zh, this message translates to:
  /// **'没说明原因'**
  String get sessionReasonUnspecified;

  /// HAL 会话处于旁通/降级态时，声道卡钉死态追加的原因行；reason = 已本地化的原因。
  ///
  /// In zh, this message translates to:
  /// **'声道数没生效：{reason}'**
  String channelWidthNotApplied(String reason);

  /// HAL 回放失败的参数条数提示（n > 0 时显示在采样率卡下方）；n = 失败条数。
  ///
  /// In zh, this message translates to:
  /// **'{n} 项参数未回放成功'**
  String sessionReplayFailedHint(int n);

  /// No description provided for @latencyLabel.
  ///
  /// In zh, this message translates to:
  /// **'延迟'**
  String get latencyLabel;

  /// No description provided for @latencyMs.
  ///
  /// In zh, this message translates to:
  /// **'延迟 {n}ms'**
  String latencyMs(int n);

  /// No description provided for @latencyTip.
  ///
  /// In zh, this message translates to:
  /// **'算法附加延迟：仅统计引入延迟的效果（如混响 +30ms）；低延迟效果计 0ms'**
  String get latencyTip;

  /// No description provided for @dspBypassHint.
  ///
  /// In zh, this message translates to:
  /// **'DSP 已旁路 · 点击激活处理'**
  String get dspBypassHint;

  /// No description provided for @dspActiveHint.
  ///
  /// In zh, this message translates to:
  /// **'DSP 正在处理 · 点击切换全局旁路'**
  String get dspActiveHint;

  /// No description provided for @pdcLatencyTooltip.
  ///
  /// In zh, this message translates to:
  /// **'DSP 链总延迟: {ms} ms\n点击逐个重新测量已启用效果器组件的脉冲延迟'**
  String pdcLatencyTooltip(String ms);

  /// 信号流面板：音频输入节点副标题（L-35）
  ///
  /// In zh, this message translates to:
  /// **'系统音频输入'**
  String get chainFlowDescInput;

  /// 信号流面板：输入门控节点副标题
  ///
  /// In zh, this message translates to:
  /// **'输入物理门控'**
  String get chainFlowDescInputGate;

  /// 信号流面板：输出门控节点副标题
  ///
  /// In zh, this message translates to:
  /// **'输出物理门控'**
  String get chainFlowDescOutputGate;

  /// 信号流面板：前瞻限幅器节点副标题
  ///
  /// In zh, this message translates to:
  /// **'1.5ms 前瞻限幅'**
  String get chainFlowDescLimiter;

  /// 信号流面板：音频输出节点副标题
  ///
  /// In zh, this message translates to:
  /// **'后级音频输出'**
  String get chainFlowDescOutput;

  /// 信号流面板：插件节点状态（启用）
  ///
  /// In zh, this message translates to:
  /// **'活跃'**
  String get chainFlowActive;

  /// 信号流面板：插件节点状态（旁路）
  ///
  /// In zh, this message translates to:
  /// **'旁路'**
  String get chainFlowBypass;

  /// 信号流面板：插件插槽节点状态（旁路）
  ///
  /// In zh, this message translates to:
  /// **'插槽旁路'**
  String get chainFlowSlotBypass;

  /// 信号流面板：插件插槽延迟（spl = samples）
  ///
  /// In zh, this message translates to:
  /// **'{latency}spl 延迟'**
  String chainFlowLatencySpl(int latency);

  /// No description provided for @chainFreqRefreshTooltip.
  ///
  /// In zh, this message translates to:
  /// **'重新测算全链路频响与端到端延迟'**
  String get chainFreqRefreshTooltip;

  /// No description provided for @chainFinalResponseTitle.
  ///
  /// In zh, this message translates to:
  /// **'最终频响'**
  String get chainFinalResponseTitle;

  /// No description provided for @chainLatencyMeasuredMsg.
  ///
  /// In zh, this message translates to:
  /// **'DSP 链延迟已更新为 {ms} ms'**
  String chainLatencyMeasuredMsg(String ms);

  /// No description provided for @chainLatencyMeasuredPartialMsg.
  ///
  /// In zh, this message translates to:
  /// **'DSP 链延迟已更新为 {ms} ms（部分组件为估算值）'**
  String chainLatencyMeasuredPartialMsg(String ms);

  /// No description provided for @bassBoost.
  ///
  /// In zh, this message translates to:
  /// **'低音增强'**
  String get bassBoost;

  /// No description provided for @bassGain.
  ///
  /// In zh, this message translates to:
  /// **'增强量'**
  String get bassGain;

  /// No description provided for @reverb.
  ///
  /// In zh, this message translates to:
  /// **'混响'**
  String get reverb;

  /// No description provided for @reverbPreset.
  ///
  /// In zh, this message translates to:
  /// **'预设'**
  String get reverbPreset;

  /// No description provided for @stereoWiden.
  ///
  /// In zh, this message translates to:
  /// **'立体声扩展'**
  String get stereoWiden;

  /// No description provided for @postGain.
  ///
  /// In zh, this message translates to:
  /// **'输出增益'**
  String get postGain;

  /// No description provided for @postPerChannelTrim.
  ///
  /// In zh, this message translates to:
  /// **'逐声道输出补偿'**
  String get postPerChannelTrim;

  /// No description provided for @postPerChannelTrimHint.
  ///
  /// In zh, this message translates to:
  /// **'对各个输出声道进行独立的电平微调（-15 ~ +15 dB）'**
  String get postPerChannelTrimHint;

  /// No description provided for @postResetAllTrim.
  ///
  /// In zh, this message translates to:
  /// **'全部归零'**
  String get postResetAllTrim;

  /// No description provided for @limiter.
  ///
  /// In zh, this message translates to:
  /// **'限制器'**
  String get limiter;

  /// No description provided for @engineInfo.
  ///
  /// In zh, this message translates to:
  /// **'引擎'**
  String get engineInfo;

  /// No description provided for @engineForm.
  ///
  /// In zh, this message translates to:
  /// **'Desktop（进程内）'**
  String get engineForm;

  /// No description provided for @theme.
  ///
  /// In zh, this message translates to:
  /// **'配色方案'**
  String get theme;

  /// No description provided for @themeAuraDark.
  ///
  /// In zh, this message translates to:
  /// **'Aura 暗色'**
  String get themeAuraDark;

  /// No description provided for @themeAuraLight.
  ///
  /// In zh, this message translates to:
  /// **'Aura 亮色'**
  String get themeAuraLight;

  /// No description provided for @themeAurora.
  ///
  /// In zh, this message translates to:
  /// **'Aura 极光'**
  String get themeAurora;

  /// No description provided for @language.
  ///
  /// In zh, this message translates to:
  /// **'语言'**
  String get language;

  /// No description provided for @about.
  ///
  /// In zh, this message translates to:
  /// **'关于'**
  String get about;

  /// No description provided for @aboutBody.
  ///
  /// In zh, this message translates to:
  /// **'AuraDSP Engines + AuraDSP UI。DSP 核心基于 libjamesdsp（源码整合，GPL 系许可）。'**
  String get aboutBody;

  /// No description provided for @spectrum.
  ///
  /// In zh, this message translates to:
  /// **'实时频谱'**
  String get spectrum;

  /// No description provided for @noAudio.
  ///
  /// In zh, this message translates to:
  /// **'空闲 — 无音频流经引擎'**
  String get noAudio;

  /// No description provided for @reverbPreset0.
  ///
  /// In zh, this message translates to:
  /// **'大音乐厅'**
  String get reverbPreset0;

  /// No description provided for @reverbPreset1.
  ///
  /// In zh, this message translates to:
  /// **'音乐厅'**
  String get reverbPreset1;

  /// No description provided for @reverbPreset2.
  ///
  /// In zh, this message translates to:
  /// **'中音乐厅'**
  String get reverbPreset2;

  /// No description provided for @reverbPreset3.
  ///
  /// In zh, this message translates to:
  /// **'小音乐厅'**
  String get reverbPreset3;

  /// No description provided for @reverbPreset4.
  ///
  /// In zh, this message translates to:
  /// **'录音棚'**
  String get reverbPreset4;

  /// No description provided for @reverbPreset5.
  ///
  /// In zh, this message translates to:
  /// **'房间'**
  String get reverbPreset5;

  /// No description provided for @reverbPreset6.
  ///
  /// In zh, this message translates to:
  /// **'大礼堂'**
  String get reverbPreset6;

  /// No description provided for @reverbPreset7.
  ///
  /// In zh, this message translates to:
  /// **'板式混响'**
  String get reverbPreset7;

  /// No description provided for @srcTone.
  ///
  /// In zh, this message translates to:
  /// **'测试音 440Hz'**
  String get srcTone;

  /// No description provided for @srcPink.
  ///
  /// In zh, this message translates to:
  /// **'粉噪'**
  String get srcPink;

  /// No description provided for @srcFile.
  ///
  /// In zh, this message translates to:
  /// **'打开 WAV 文件'**
  String get srcFile;

  /// No description provided for @srcStop.
  ///
  /// In zh, this message translates to:
  /// **'停止'**
  String get srcStop;

  /// No description provided for @testSrcTitle.
  ///
  /// In zh, this message translates to:
  /// **'测试音频源'**
  String get testSrcTitle;

  /// No description provided for @testWaveTitle.
  ///
  /// In zh, this message translates to:
  /// **'波形生成'**
  String get testWaveTitle;

  /// No description provided for @testUseSrcTitle.
  ///
  /// In zh, this message translates to:
  /// **'使用源测试'**
  String get testUseSrcTitle;

  /// No description provided for @testNoSource.
  ///
  /// In zh, this message translates to:
  /// **'未选择测试音频源'**
  String get testNoSource;

  /// No description provided for @testOpenAudio.
  ///
  /// In zh, this message translates to:
  /// **'打开音频'**
  String get testOpenAudio;

  /// No description provided for @wavePlay.
  ///
  /// In zh, this message translates to:
  /// **'播放'**
  String get wavePlay;

  /// No description provided for @waveSine.
  ///
  /// In zh, this message translates to:
  /// **'正弦波'**
  String get waveSine;

  /// No description provided for @waveSquare.
  ///
  /// In zh, this message translates to:
  /// **'方波'**
  String get waveSquare;

  /// No description provided for @waveTriangle.
  ///
  /// In zh, this message translates to:
  /// **'三角波'**
  String get waveTriangle;

  /// No description provided for @waveFreq.
  ///
  /// In zh, this message translates to:
  /// **'频率'**
  String get waveFreq;

  /// No description provided for @waveSweep.
  ///
  /// In zh, this message translates to:
  /// **'自动扫频'**
  String get waveSweep;

  /// No description provided for @waveSweepDesc.
  ///
  /// In zh, this message translates to:
  /// **'20 Hz – 20 kHz · 20 秒循环'**
  String get waveSweepDesc;

  /// No description provided for @testDebugTitle.
  ///
  /// In zh, this message translates to:
  /// **'调试'**
  String get testDebugTitle;

  /// No description provided for @testDebugMode.
  ///
  /// In zh, this message translates to:
  /// **'调试模式（需重启）'**
  String get testDebugMode;

  /// No description provided for @testAsioHint.
  ///
  /// In zh, this message translates to:
  /// **'只要输入或输出有一端是 ASIO，这里的测试信号就用不了（ASIO 不接受软件注入）。请用外部信号源。'**
  String get testAsioHint;

  /// No description provided for @testSrcHint.
  ///
  /// In zh, this message translates to:
  /// **'测试用的信号；停了就切回原来的声音来源'**
  String get testSrcHint;

  /// No description provided for @testAndroidDirectHint.
  ///
  /// In zh, this message translates to:
  /// **'直通试听：用系统播放器直接放，不经过效果链。Root 经典 / 系统全局模式下仍会被系统效果处理；普通独占会把媒体音量压到 0，听不到是正常的。'**
  String get testAndroidDirectHint;

  /// No description provided for @srcMp3.
  ///
  /// In zh, this message translates to:
  /// **'打开 MP3 文件'**
  String get srcMp3;

  /// No description provided for @bypassOn.
  ///
  /// In zh, this message translates to:
  /// **'旁路 ON（A/B）'**
  String get bypassOn;

  /// No description provided for @bypassOff.
  ///
  /// In zh, this message translates to:
  /// **'旁路 OFF'**
  String get bypassOff;

  /// No description provided for @engineFailed.
  ///
  /// In zh, this message translates to:
  /// **'引擎初始化失败'**
  String get engineFailed;

  /// No description provided for @engineFailedBody.
  ///
  /// In zh, this message translates to:
  /// **'引擎库未找到或初始化失败。若引擎库已随包存在，请查看下方错误详情定位（常见：音频设备/后端初始化问题）。'**
  String get engineFailedBody;

  /// No description provided for @channelMode.
  ///
  /// In zh, this message translates to:
  /// **'声道模式'**
  String get channelMode;

  /// No description provided for @channelsMatrix.
  ///
  /// In zh, this message translates to:
  /// **'矩阵下混'**
  String get channelsMatrix;

  /// No description provided for @channelsDiscrete.
  ///
  /// In zh, this message translates to:
  /// **'离散逐声道'**
  String get channelsDiscrete;

  /// No description provided for @channelPhaseA.
  ///
  /// In zh, this message translates to:
  /// **'多声道怎么处理：矩阵 = 先合成立体声处理，再还原回多声道（低音声道直通）；离散 = 每个声道单独处理。开了双耳虚拟环绕时以它为准。'**
  String get channelPhaseA;

  /// No description provided for @upmixFill.
  ///
  /// In zh, this message translates to:
  /// **'声道填充'**
  String get upmixFill;

  /// No description provided for @upmixFillHint.
  ///
  /// In zh, this message translates to:
  /// **'关掉后，立体声的声音不会铺满其他声道；环绕声不受影响，低音声道一直直通。'**
  String get upmixFillHint;

  /// No description provided for @meterBusScope.
  ///
  /// In zh, this message translates to:
  /// **'{bus} · {ch} 声道'**
  String meterBusScope(String bus, int ch);

  /// No description provided for @meterBusScopeMerged.
  ///
  /// In zh, this message translates to:
  /// **'{bus} · {ch} 声道 · 全总线合并'**
  String meterBusScopeMerged(String bus, int ch);

  /// No description provided for @audioMode.
  ///
  /// In zh, this message translates to:
  /// **'音频模式'**
  String get audioMode;

  /// No description provided for @audioParadigm.
  ///
  /// In zh, this message translates to:
  /// **'处理方式'**
  String get audioParadigm;

  /// No description provided for @audioParadigmHint.
  ///
  /// In zh, this message translates to:
  /// **'声音怎么进来、怎么处理：附加模式挂在系统设备上就地处理；普通管线把声音接进来、处理好再送出去；ASIO 模式给专业音乐软件和声卡用。'**
  String get audioParadigmHint;

  /// No description provided for @paradigmAttachment.
  ///
  /// In zh, this message translates to:
  /// **'附加模式'**
  String get paradigmAttachment;

  /// No description provided for @paradigmPipeline.
  ///
  /// In zh, this message translates to:
  /// **'普通管线模式'**
  String get paradigmPipeline;

  /// No description provided for @paradigmAsio.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 模式'**
  String get paradigmAsio;

  /// No description provided for @asioFlavorVirtual.
  ///
  /// In zh, this message translates to:
  /// **'虚拟 ASIO'**
  String get asioFlavorVirtual;

  /// No description provided for @asioFlavorClient.
  ///
  /// In zh, this message translates to:
  /// **'ASIO Client'**
  String get asioFlavorClient;

  /// No description provided for @modeVoicemeeterApi.
  ///
  /// In zh, this message translates to:
  /// **'Voicemeeter API'**
  String get modeVoicemeeterApi;

  /// No description provided for @pipelineIn.
  ///
  /// In zh, this message translates to:
  /// **'输入端'**
  String get pipelineIn;

  /// No description provided for @pipelineInHint.
  ///
  /// In zh, this message translates to:
  /// **'声音从哪里进来'**
  String get pipelineInHint;

  /// No description provided for @pipelineOut.
  ///
  /// In zh, this message translates to:
  /// **'输出端'**
  String get pipelineOut;

  /// No description provided for @pipelineOutHint.
  ///
  /// In zh, this message translates to:
  /// **'处理后的声音送到哪里'**
  String get pipelineOutHint;

  /// No description provided for @inputWasapi.
  ///
  /// In zh, this message translates to:
  /// **'WASAPI 标准模式'**
  String get inputWasapi;

  /// No description provided for @inputVaio.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 虚拟输入'**
  String get inputVaio;

  /// No description provided for @outputWasapi.
  ///
  /// In zh, this message translates to:
  /// **'WASAPI 标准输出'**
  String get outputWasapi;

  /// No description provided for @outputVaio.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 虚拟输出'**
  String get outputVaio;

  /// No description provided for @tooltipInputWasapi.
  ///
  /// In zh, this message translates to:
  /// **'WASAPI：用麦克风录音，或者把正在播放的声音录下来（内录）'**
  String get tooltipInputWasapi;

  /// No description provided for @tooltipInputVaio.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 虚拟输入：把系统声音或播放器输出送到 AuraVAIO 虚拟声卡（立体声 / 7.1）'**
  String get tooltipInputVaio;

  /// No description provided for @tooltipInputAsioDriver.
  ///
  /// In zh, this message translates to:
  /// **'虚拟 ASIO：注册在本机的 \"AuraDSP Driver\"，给 FL Studio、Cubase、Ableton 这类音乐软件把声音送进来'**
  String get tooltipInputAsioDriver;

  /// No description provided for @tooltipOutputWasapi.
  ///
  /// In zh, this message translates to:
  /// **'WASAPI：把处理后的声音送到扬声器、耳机或其他输出设备'**
  String get tooltipOutputWasapi;

  /// No description provided for @tooltipOutputVaio.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 虚拟输出：把声音送到虚拟设备，也可以同时在耳机里监听'**
  String get tooltipOutputVaio;

  /// No description provided for @tooltipOutputAsioClient.
  ///
  /// In zh, this message translates to:
  /// **'ASIO Client：把声音送到外置的专业 ASIO 声卡，延迟很低'**
  String get tooltipOutputAsioClient;

  /// No description provided for @driverLayerTitle.
  ///
  /// In zh, this message translates to:
  /// **'驱动信息与控制'**
  String get driverLayerTitle;

  /// No description provided for @osVersionLabel.
  ///
  /// In zh, this message translates to:
  /// **'操作系统'**
  String get osVersionLabel;

  /// No description provided for @inputLayerTitle.
  ///
  /// In zh, this message translates to:
  /// **'音频输入'**
  String get inputLayerTitle;

  /// No description provided for @outputLayerTitle.
  ///
  /// In zh, this message translates to:
  /// **'音频输出'**
  String get outputLayerTitle;

  /// No description provided for @inputDisabledNotice.
  ///
  /// In zh, this message translates to:
  /// **'输入已停用（不采集声音）'**
  String get inputDisabledNotice;

  /// No description provided for @outputDisabledNotice.
  ///
  /// In zh, this message translates to:
  /// **'输出已停用（静音）'**
  String get outputDisabledNotice;

  /// No description provided for @inputDeviceLabel.
  ///
  /// In zh, this message translates to:
  /// **'输入设备'**
  String get inputDeviceLabel;

  /// No description provided for @outputDeviceLabel.
  ///
  /// In zh, this message translates to:
  /// **'输出设备'**
  String get outputDeviceLabel;

  /// No description provided for @defaultInputDevice.
  ///
  /// In zh, this message translates to:
  /// **'系统默认设备（内录）'**
  String get defaultInputDevice;

  /// No description provided for @defaultOutputDevice.
  ///
  /// In zh, this message translates to:
  /// **'系统默认输出'**
  String get defaultOutputDevice;

  /// No description provided for @tagLoopback.
  ///
  /// In zh, this message translates to:
  /// **'[内录]'**
  String get tagLoopback;

  /// No description provided for @tagRecording.
  ///
  /// In zh, this message translates to:
  /// **'[录制]'**
  String get tagRecording;

  /// No description provided for @apoTargetEndpoint.
  ///
  /// In zh, this message translates to:
  /// **'附加目标端点'**
  String get apoTargetEndpoint;

  /// No description provided for @apoStatus.
  ///
  /// In zh, this message translates to:
  /// **'APO 状态'**
  String get apoStatus;

  /// No description provided for @apoAttached.
  ///
  /// In zh, this message translates to:
  /// **'已附加'**
  String get apoAttached;

  /// No description provided for @apoAttachedOn.
  ///
  /// In zh, this message translates to:
  /// **'已附加（{name}）'**
  String apoAttachedOn(String name);

  /// No description provided for @apoNotAttached.
  ///
  /// In zh, this message translates to:
  /// **'未附加'**
  String get apoNotAttached;

  /// No description provided for @apoActionAttach.
  ///
  /// In zh, this message translates to:
  /// **'一键附加'**
  String get apoActionAttach;

  /// No description provided for @apoActionDetach.
  ///
  /// In zh, this message translates to:
  /// **'一键卸载'**
  String get apoActionDetach;

  /// No description provided for @asioDriverCardTitle.
  ///
  /// In zh, this message translates to:
  /// **'AuraDSP 虚拟 ASIO 驱动'**
  String get asioDriverCardTitle;

  /// No description provided for @asioDriverChannels.
  ///
  /// In zh, this message translates to:
  /// **'驱动声道数'**
  String get asioDriverChannels;

  /// No description provided for @asioDriverChannelsHint.
  ///
  /// In zh, this message translates to:
  /// **'存在注册表里，音乐软件下次连接时生效'**
  String get asioDriverChannelsHint;

  /// No description provided for @asioDriverChannelsSaved.
  ///
  /// In zh, this message translates to:
  /// **'已保存，音乐软件下次连接时生效'**
  String get asioDriverChannelsSaved;

  /// No description provided for @asioDriverChannelsFailed.
  ///
  /// In zh, this message translates to:
  /// **'保存失败（注册表没写进去）'**
  String get asioDriverChannelsFailed;

  /// No description provided for @asioVirtualPendingHint.
  ///
  /// In zh, this message translates to:
  /// **'等待驱动确认：已请求 {n} ch；重开 DAW 或重载驱动后生效'**
  String asioVirtualPendingHint(int n);

  /// No description provided for @asioVirtualRecheck.
  ///
  /// In zh, this message translates to:
  /// **'重新检测'**
  String get asioVirtualRecheck;

  /// No description provided for @asioVirtualRecheckSent.
  ///
  /// In zh, this message translates to:
  /// **'请求已重发，等待驱动确认'**
  String get asioVirtualRecheckSent;

  /// No description provided for @vaioDriverCardTitle.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 虚拟声卡驱动'**
  String get vaioDriverCardTitle;

  /// No description provided for @wasapiDriverCardTitle.
  ///
  /// In zh, this message translates to:
  /// **'WASAPI 音频引擎'**
  String get wasapiDriverCardTitle;

  /// No description provided for @asioDriverStatus.
  ///
  /// In zh, this message translates to:
  /// **'驱动状态'**
  String get asioDriverStatus;

  /// No description provided for @asioDriverRegistered.
  ///
  /// In zh, this message translates to:
  /// **'已注册'**
  String get asioDriverRegistered;

  /// No description provided for @asioDriverNotRegistered.
  ///
  /// In zh, this message translates to:
  /// **'未注册'**
  String get asioDriverNotRegistered;

  /// No description provided for @asioDriverActionUnregister.
  ///
  /// In zh, this message translates to:
  /// **'注销驱动'**
  String get asioDriverActionUnregister;

  /// No description provided for @engineEffectiveTitle.
  ///
  /// In zh, this message translates to:
  /// **'实际生效值'**
  String get engineEffectiveTitle;

  /// No description provided for @engineEffectiveHint.
  ///
  /// In zh, this message translates to:
  /// **'引擎回读的实际生效值，与设置不一致时以此为准。'**
  String get engineEffectiveHint;

  /// No description provided for @effEngineLocal.
  ///
  /// In zh, this message translates to:
  /// **'本机引擎'**
  String get effEngineLocal;

  /// No description provided for @effEngineBridge.
  ///
  /// In zh, this message translates to:
  /// **'桥引擎'**
  String get effEngineBridge;

  /// No description provided for @effEngineApo.
  ///
  /// In zh, this message translates to:
  /// **'System APO'**
  String get effEngineApo;

  /// No description provided for @effModeMatrix.
  ///
  /// In zh, this message translates to:
  /// **'矩阵下混'**
  String get effModeMatrix;

  /// No description provided for @effModeDiscrete.
  ///
  /// In zh, this message translates to:
  /// **'离散逐声道'**
  String get effModeDiscrete;

  /// No description provided for @effFillLabel.
  ///
  /// In zh, this message translates to:
  /// **'声道填充'**
  String get effFillLabel;

  /// No description provided for @effOn.
  ///
  /// In zh, this message translates to:
  /// **'开'**
  String get effOn;

  /// No description provided for @effOff.
  ///
  /// In zh, this message translates to:
  /// **'关'**
  String get effOff;

  /// No description provided for @effNotRunning.
  ///
  /// In zh, this message translates to:
  /// **'未运行'**
  String get effNotRunning;

  /// No description provided for @effNoBridge.
  ///
  /// In zh, this message translates to:
  /// **'无桥引擎运行'**
  String get effNoBridge;

  /// No description provided for @effApplied.
  ///
  /// In zh, this message translates to:
  /// **'已应用参数'**
  String get effApplied;

  /// No description provided for @effChannelsUnit.
  ///
  /// In zh, this message translates to:
  /// **'声道'**
  String get effChannelsUnit;

  /// No description provided for @asioDawStatus.
  ///
  /// In zh, this message translates to:
  /// **'DAW 状态'**
  String get asioDawStatus;

  /// No description provided for @asioDawConnected.
  ///
  /// In zh, this message translates to:
  /// **'活跃连接中'**
  String get asioDawConnected;

  /// No description provided for @asioDawIdle.
  ///
  /// In zh, this message translates to:
  /// **'空闲（等待 DAW 接入）'**
  String get asioDawIdle;

  /// No description provided for @asioStatusCheck.
  ///
  /// In zh, this message translates to:
  /// **'检测'**
  String get asioStatusCheck;

  /// No description provided for @virtualSinkNotice.
  ///
  /// In zh, this message translates to:
  /// **'处理后的声音送进 AuraVAIO 扬声器，再由 AuraVAIO 麦克风送出去（在 OBS 或录音软件里选 AuraVAIO 麦克风）。开「本地监听」时，下方选的设备也会同时播放；关了则本机不出声，送出不受影响。'**
  String get virtualSinkNotice;

  /// No description provided for @virtualSinkNoticeVaioIn.
  ///
  /// In zh, this message translates to:
  /// **'播到 AuraVAIO 扬声器的声音，处理后直接送到 AuraVAIO 麦克风（在 OBS 或录音软件里选它）。开「本地监听」时，下方选的设备也会同时播放；关了则本机不出声，送出不受影响。'**
  String get virtualSinkNoticeVaioIn;

  /// No description provided for @ioMirrorTarget.
  ///
  /// In zh, this message translates to:
  /// **'监听镜像设备'**
  String get ioMirrorTarget;

  /// No description provided for @monitorMirroring.
  ///
  /// In zh, this message translates to:
  /// **'本地监听'**
  String get monitorMirroring;

  /// No description provided for @audioDevice.
  ///
  /// In zh, this message translates to:
  /// **'设备'**
  String get audioDevice;

  /// No description provided for @ioConfigTitle.
  ///
  /// In zh, this message translates to:
  /// **'输入与输出'**
  String get ioConfigTitle;

  /// No description provided for @driverCardTitle.
  ///
  /// In zh, this message translates to:
  /// **'驱动'**
  String get driverCardTitle;

  /// No description provided for @channelCardTitle.
  ///
  /// In zh, this message translates to:
  /// **'声道'**
  String get channelCardTitle;

  /// No description provided for @sampleRate.
  ///
  /// In zh, this message translates to:
  /// **'采样率'**
  String get sampleRate;

  /// No description provided for @buffer.
  ///
  /// In zh, this message translates to:
  /// **'缓冲区'**
  String get buffer;

  /// No description provided for @modeSysApo.
  ///
  /// In zh, this message translates to:
  /// **'System APO'**
  String get modeSysApo;

  /// No description provided for @linuxModeVirtual.
  ///
  /// In zh, this message translates to:
  /// **'虚拟声卡'**
  String get linuxModeVirtual;

  /// No description provided for @linuxModeDriver.
  ///
  /// In zh, this message translates to:
  /// **'内核驱动'**
  String get linuxModeDriver;

  /// No description provided for @linuxModeHint.
  ///
  /// In zh, this message translates to:
  /// **'虚拟声卡（推荐）：其他软件的声音送进来、处理好再播放。内核驱动：通过 snd-aloop 回环设备接入其他软件的声音，要先加载这个内核模块。'**
  String get linuxModeHint;

  /// No description provided for @linuxDriverMissingHint.
  ///
  /// In zh, this message translates to:
  /// **'没检测到 snd-aloop 内核模块。先在终端运行：sudo modprobe snd-aloop index=2 enable=1，然后再选一次内核驱动模式。'**
  String get linuxDriverMissingHint;

  /// No description provided for @linuxVirtualReadyHint.
  ///
  /// In zh, this message translates to:
  /// **'虚拟设备 auradsp_virtual 已就绪：在其他应用里把输出设备选成它，声音就会送进来。'**
  String get linuxVirtualReadyHint;

  /// No description provided for @linuxCaptureInactiveHint.
  ///
  /// In zh, this message translates to:
  /// **'现在采不到声音：PulseAudio 服务不可用，或采集源不存在。检查一下系统音频服务。'**
  String get linuxCaptureInactiveHint;

  /// No description provided for @linuxNoteVirtualUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'虚拟设备没建起来：PulseAudio 拒绝加载。检查音频服务后，再选一次虚拟声卡模式。'**
  String get linuxNoteVirtualUnavailable;

  /// No description provided for @linuxNoteLoopbackUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'snd-aloop 已加载，但没找到能用的回环采集源。刷新一下状态，或重新加载模块再试。'**
  String get linuxNoteLoopbackUnavailable;

  /// No description provided for @linuxNoteAlsaCaptureUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'ALSA 采集设备打不开：可能被占用，或者它的采样率和当前输出对不上。检查一下设备设置。'**
  String get linuxNoteAlsaCaptureUnavailable;

  /// No description provided for @linuxNotePulseUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'PulseAudio 服务不可用：确认系统音频服务在运行，再重新选一次模式。'**
  String get linuxNotePulseUnavailable;

  /// No description provided for @linuxNoteCaptureLost.
  ///
  /// In zh, this message translates to:
  /// **'采集断了：采集设备或音频服务掉线，现在是静音。重新选一次模式就能恢复。'**
  String get linuxNoteCaptureLost;

  /// No description provided for @linuxFeedbackWarning.
  ///
  /// In zh, this message translates to:
  /// **'注意：系统默认输出现在就是 auradsp_virtual，声音会绕回来形成啸叫。请到系统声音设置里把默认输出换成真实设备。'**
  String get linuxFeedbackWarning;

  /// No description provided for @linuxAlsaLoopbackWarning.
  ///
  /// In zh, this message translates to:
  /// **'注意：ALSA 输出设备现在是 default，会跟随系统默认输出，而默认输出正是 auradsp_virtual。处理后的声音会绕回虚拟声卡、再次被采集，形成回路（暂停播放后仍有电平）。请点上方「编辑」，把 ALSA 输出设备改成真实声卡（如 plughw:1,0）。'**
  String get linuxAlsaLoopbackWarning;

  /// No description provided for @linuxOutputToVirtualHint.
  ///
  /// In zh, this message translates to:
  /// **'提示：系统默认输出现在是 auradsp_virtual，处理后的声音会送进虚拟设备、本机听不到。到系统声音设置里换回真实设备就好。'**
  String get linuxOutputToVirtualHint;

  /// No description provided for @linuxOutputSink.
  ///
  /// In zh, this message translates to:
  /// **'输出设备'**
  String get linuxOutputSink;

  /// No description provided for @linuxOutputSinkDefault.
  ///
  /// In zh, this message translates to:
  /// **'跟随系统默认'**
  String get linuxOutputSinkDefault;

  /// No description provided for @linuxSinkChannels.
  ///
  /// In zh, this message translates to:
  /// **'设备声道布局'**
  String get linuxSinkChannels;

  /// No description provided for @linuxRefresh.
  ///
  /// In zh, this message translates to:
  /// **'刷新'**
  String get linuxRefresh;

  /// No description provided for @linuxSinkChannelsUnknown.
  ///
  /// In zh, this message translates to:
  /// **'未读取到'**
  String get linuxSinkChannelsUnknown;

  /// No description provided for @linuxSinkChannelsDetail.
  ///
  /// In zh, this message translates to:
  /// **'系统当前为该输出设备提供的最大声道数'**
  String get linuxSinkChannelsDetail;

  /// No description provided for @linuxSinkChannelsStereoHint.
  ///
  /// In zh, this message translates to:
  /// **'这个设备现在只给立体声（2.0）。到系统声音设置或 pavucontrol 的「配置」页看看有没有 5.1 / 7.1 布局；没有的话，换个支持多声道的 HDMI 或 USB 音频设备。改完点「刷新」。'**
  String get linuxSinkChannelsStereoHint;

  /// No description provided for @linuxSinkChannelsHint.
  ///
  /// In zh, this message translates to:
  /// **'想用 5.1 / 7.1：先在系统声音设置里给当前输出设备选对应的布局（KDE 在「系统设置 → 音频」里改，GNOME 在「设置 → 声音」里改，其他桌面可用 pavucontrol 的「配置」页），再回来点「刷新」。声道数量在下方「声道」卡里选。'**
  String get linuxSinkChannelsHint;

  /// No description provided for @linuxCaptureSource.
  ///
  /// In zh, this message translates to:
  /// **'采集源'**
  String get linuxCaptureSource;

  /// No description provided for @linuxCaptureNone.
  ///
  /// In zh, this message translates to:
  /// **'无（这个模式不采集）'**
  String get linuxCaptureNone;

  /// No description provided for @linuxVirtualDevice.
  ///
  /// In zh, this message translates to:
  /// **'虚拟设备'**
  String get linuxVirtualDevice;

  /// No description provided for @linuxVirtualPresent.
  ///
  /// In zh, this message translates to:
  /// **'auradsp_virtual 已就绪'**
  String get linuxVirtualPresent;

  /// No description provided for @linuxVirtualAbsent.
  ///
  /// In zh, this message translates to:
  /// **'未创建（切到虚拟声卡模式时自动创建）'**
  String get linuxVirtualAbsent;

  /// No description provided for @linuxDriverPresent.
  ///
  /// In zh, this message translates to:
  /// **'snd-aloop 已加载'**
  String get linuxDriverPresent;

  /// No description provided for @linuxDriverAbsent.
  ///
  /// In zh, this message translates to:
  /// **'snd-aloop 未加载'**
  String get linuxDriverAbsent;

  /// No description provided for @linuxDeviceHint.
  ///
  /// In zh, this message translates to:
  /// **'输出跟随上方选择；选「默认」时用系统默认设备。注意：不要把 auradsp_virtual 设为系统默认输出，处理后的声音会被它再次采集，形成反馈。'**
  String get linuxDeviceHint;

  /// No description provided for @linuxBackendLabel.
  ///
  /// In zh, this message translates to:
  /// **'音频后端'**
  String get linuxBackendLabel;

  /// No description provided for @linuxBackendPulse.
  ///
  /// In zh, this message translates to:
  /// **'PulseAudio（默认）'**
  String get linuxBackendPulse;

  /// No description provided for @linuxBackendAlsa.
  ///
  /// In zh, this message translates to:
  /// **'ALSA 直连（专家）'**
  String get linuxBackendAlsa;

  /// No description provided for @linuxAlsaOutDevice.
  ///
  /// In zh, this message translates to:
  /// **'ALSA 输出设备'**
  String get linuxAlsaOutDevice;

  /// No description provided for @linuxAlsaCapDevice.
  ///
  /// In zh, this message translates to:
  /// **'ALSA 采集设备'**
  String get linuxAlsaCapDevice;

  /// No description provided for @linuxAlsaDeviceEdit.
  ///
  /// In zh, this message translates to:
  /// **'编辑'**
  String get linuxAlsaDeviceEdit;

  /// No description provided for @linuxAlsaDeviceUnset.
  ///
  /// In zh, this message translates to:
  /// **'default（未指定）'**
  String get linuxAlsaDeviceUnset;

  /// No description provided for @linuxAlsaExpertHint.
  ///
  /// In zh, this message translates to:
  /// **'专家模式：直接连 ALSA 设备，延迟比 PulseAudio 低；换后端或设备后引擎会自动重启。输出设备留空 = 用 ALSA 的 default：如果装了 alsa-plugins-pulse，default 会绕回 PulseAudio，低延迟就没了，想真直连请填 hw:N。PipeWire 系统上 hw: 设备可能被会话管理器占用而打不开，失败原因会写在状态里。'**
  String get linuxAlsaExpertHint;

  /// No description provided for @asioDriver.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 驱动'**
  String get asioDriver;

  /// No description provided for @asioBufSize.
  ///
  /// In zh, this message translates to:
  /// **'缓冲档'**
  String get asioBufSize;

  /// No description provided for @asioBufAuto.
  ///
  /// In zh, this message translates to:
  /// **'自动（用驱动推荐的）'**
  String get asioBufAuto;

  /// No description provided for @asioOutPair.
  ///
  /// In zh, this message translates to:
  /// **'输出起始声道'**
  String get asioOutPair;

  /// No description provided for @asioDeviceChannels.
  ///
  /// In zh, this message translates to:
  /// **'设备通道'**
  String get asioDeviceChannels;

  /// No description provided for @asioTransportChannels.
  ///
  /// In zh, this message translates to:
  /// **'传输声道'**
  String get asioTransportChannels;

  /// No description provided for @asioRefresh.
  ///
  /// In zh, this message translates to:
  /// **'刷新驱动'**
  String get asioRefresh;

  /// No description provided for @vaioDeviceInUse.
  ///
  /// In zh, this message translates to:
  /// **'该设备正在被另一个人使用'**
  String get vaioDeviceInUse;

  /// No description provided for @asioSwitches.
  ///
  /// In zh, this message translates to:
  /// **'切换次数'**
  String get asioSwitches;

  /// No description provided for @asioSrMismatch.
  ///
  /// In zh, this message translates to:
  /// **'驱动在用 {sr} Hz，和这里设的 {cfg} Hz 不一样（ASIO 以驱动为准）'**
  String asioSrMismatch(String sr, String cfg);

  /// No description provided for @wasapiSrFallback.
  ///
  /// In zh, this message translates to:
  /// **'设备在用 {sr} Hz（想要的 {cfg} Hz 被拒绝了，已回退）'**
  String wasapiSrFallback(String sr, String cfg);

  /// No description provided for @asioLatChanged.
  ///
  /// In zh, this message translates to:
  /// **'驱动说延迟变了（下次连接时刷新）'**
  String get asioLatChanged;

  /// No description provided for @asioDropouts.
  ///
  /// In zh, this message translates to:
  /// **'掉音次数'**
  String get asioDropouts;

  /// No description provided for @catAppearance.
  ///
  /// In zh, this message translates to:
  /// **'外观'**
  String get catAppearance;

  /// No description provided for @catAudio.
  ///
  /// In zh, this message translates to:
  /// **'音频'**
  String get catAudio;

  /// No description provided for @catSystem.
  ///
  /// In zh, this message translates to:
  /// **'系统'**
  String get catSystem;

  /// No description provided for @catTest.
  ///
  /// In zh, this message translates to:
  /// **'测试'**
  String get catTest;

  /// No description provided for @catAbout.
  ///
  /// In zh, this message translates to:
  /// **'关于'**
  String get catAbout;

  /// No description provided for @aboutVersion.
  ///
  /// In zh, this message translates to:
  /// **'版本'**
  String get aboutVersion;

  /// No description provided for @aboutForm.
  ///
  /// In zh, this message translates to:
  /// **'形态'**
  String get aboutForm;

  /// No description provided for @aboutDeveloper.
  ///
  /// In zh, this message translates to:
  /// **'开发商'**
  String get aboutDeveloper;

  /// No description provided for @aboutRepo.
  ///
  /// In zh, this message translates to:
  /// **'开源地址'**
  String get aboutRepo;

  /// No description provided for @aboutLicense.
  ///
  /// In zh, this message translates to:
  /// **'开源协议'**
  String get aboutLicense;

  /// No description provided for @aboutRefs.
  ///
  /// In zh, this message translates to:
  /// **'参考项目'**
  String get aboutRefs;

  /// No description provided for @aboutDonateTitle.
  ///
  /// In zh, this message translates to:
  /// **'赞助 / 打赏'**
  String get aboutDonateTitle;

  /// No description provided for @aboutDonatePlaceholder.
  ///
  /// In zh, this message translates to:
  /// **'打赏链接与二维码尚未配置，后续将在此处展示。'**
  String get aboutDonatePlaceholder;

  /// No description provided for @aboutUsageCoreDsp.
  ///
  /// In zh, this message translates to:
  /// **'核心算法'**
  String get aboutUsageCoreDsp;

  /// No description provided for @aboutUsageLinux.
  ///
  /// In zh, this message translates to:
  /// **'Linux 后端'**
  String get aboutUsageLinux;

  /// No description provided for @aboutUsageAndroid.
  ///
  /// In zh, this message translates to:
  /// **'Android 实现'**
  String get aboutUsageAndroid;

  /// No description provided for @aboutUsagePluginHost.
  ///
  /// In zh, this message translates to:
  /// **'插件宿主'**
  String get aboutUsagePluginHost;

  /// No description provided for @aboutUsagePluginStandard.
  ///
  /// In zh, this message translates to:
  /// **'插件标准'**
  String get aboutUsagePluginStandard;

  /// No description provided for @aboutUsagePluginCompat.
  ///
  /// In zh, this message translates to:
  /// **'插件兼容'**
  String get aboutUsagePluginCompat;

  /// No description provided for @aboutUsageApo.
  ///
  /// In zh, this message translates to:
  /// **'系统 APO'**
  String get aboutUsageApo;

  /// No description provided for @aboutUsageDspAlgo.
  ///
  /// In zh, this message translates to:
  /// **'效果算法'**
  String get aboutUsageDspAlgo;

  /// No description provided for @aboutUsageChain.
  ///
  /// In zh, this message translates to:
  /// **'效果链'**
  String get aboutUsageChain;

  /// No description provided for @aboutUsageSpatial.
  ///
  /// In zh, this message translates to:
  /// **'空间声场'**
  String get aboutUsageSpatial;

  /// No description provided for @aboutUsageVirtualDriver.
  ///
  /// In zh, this message translates to:
  /// **'虚拟驱动'**
  String get aboutUsageVirtualDriver;

  /// No description provided for @aboutUsageAsioSync.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 同步'**
  String get aboutUsageAsioSync;

  /// No description provided for @aboutUsageVisualizer.
  ///
  /// In zh, this message translates to:
  /// **'可视化'**
  String get aboutUsageVisualizer;

  /// No description provided for @aboutUsageMilkdrop.
  ///
  /// In zh, this message translates to:
  /// **'MilkDrop 引擎'**
  String get aboutUsageMilkdrop;

  /// No description provided for @aboutUsageAppRef.
  ///
  /// In zh, this message translates to:
  /// **'应用参考'**
  String get aboutUsageAppRef;

  /// No description provided for @aboutOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'链接打开失败，请手动访问'**
  String get aboutOpenFailed;

  /// No description provided for @pageHomeEyebrow.
  ///
  /// In zh, this message translates to:
  /// **'控制台'**
  String get pageHomeEyebrow;

  /// No description provided for @pageHomeTitle.
  ///
  /// In zh, this message translates to:
  /// **'引擎总览'**
  String get pageHomeTitle;

  /// No description provided for @pageEffectsEyebrow.
  ///
  /// In zh, this message translates to:
  /// **'效果链'**
  String get pageEffectsEyebrow;

  /// No description provided for @pageEffectsTitle.
  ///
  /// In zh, this message translates to:
  /// **'音效控制'**
  String get pageEffectsTitle;

  /// No description provided for @pageVisualizerEyebrow.
  ///
  /// In zh, this message translates to:
  /// **'分析器'**
  String get pageVisualizerEyebrow;

  /// No description provided for @pageVisualizerTitle.
  ///
  /// In zh, this message translates to:
  /// **'实时频谱'**
  String get pageVisualizerTitle;

  /// No description provided for @pageSettingsTitle.
  ///
  /// In zh, this message translates to:
  /// **'设置'**
  String get pageSettingsTitle;

  /// No description provided for @statusLabel.
  ///
  /// In zh, this message translates to:
  /// **'状态'**
  String get statusLabel;

  /// No description provided for @levelsTitle.
  ///
  /// In zh, this message translates to:
  /// **'电平'**
  String get levelsTitle;

  /// No description provided for @peakLabel.
  ///
  /// In zh, this message translates to:
  /// **'峰值'**
  String get peakLabel;

  /// No description provided for @visualizerSettingsTip.
  ///
  /// In zh, this message translates to:
  /// **'可视化设置'**
  String get visualizerSettingsTip;

  /// No description provided for @visualizerShowLyricsTip.
  ///
  /// In zh, this message translates to:
  /// **'显示歌词'**
  String get visualizerShowLyricsTip;

  /// No description provided for @visualizerHideLyricsTip.
  ///
  /// In zh, this message translates to:
  /// **'隐藏歌词'**
  String get visualizerHideLyricsTip;

  /// No description provided for @visualizerLyricsNoMedia.
  ///
  /// In zh, this message translates to:
  /// **'未检测到正在播放的媒体'**
  String get visualizerLyricsNoMedia;

  /// No description provided for @visualizerLyricsNoMediaHint.
  ///
  /// In zh, this message translates to:
  /// **'在系统中播放音乐后，歌词会自动匹配并滚动显示'**
  String get visualizerLyricsNoMediaHint;

  /// No description provided for @visualizerLyricsSearching.
  ///
  /// In zh, this message translates to:
  /// **'正在检索歌词…'**
  String get visualizerLyricsSearching;

  /// No description provided for @visualizerLyricsSearchingHint.
  ///
  /// In zh, this message translates to:
  /// **'正在为当前曲目匹配在线歌词'**
  String get visualizerLyricsSearchingHint;

  /// No description provided for @visualizerLyricsNotFound.
  ///
  /// In zh, this message translates to:
  /// **'未找到匹配的歌词'**
  String get visualizerLyricsNotFound;

  /// No description provided for @visualizerLyricsNotFoundHint.
  ///
  /// In zh, this message translates to:
  /// **'可在右上角重新获取，或选择本地 LRC 文件手动加载'**
  String get visualizerLyricsNotFoundHint;

  /// No description provided for @visualizerLyricsReady.
  ///
  /// In zh, this message translates to:
  /// **'歌词已加载'**
  String get visualizerLyricsReady;

  /// No description provided for @visualizerLyricsRetry.
  ///
  /// In zh, this message translates to:
  /// **'重新获取'**
  String get visualizerLyricsRetry;

  /// No description provided for @visualizerLyricsPickLocal.
  ///
  /// In zh, this message translates to:
  /// **'本地 LRC'**
  String get visualizerLyricsPickLocal;

  /// No description provided for @visualizerLyricsPickLocalTitle.
  ///
  /// In zh, this message translates to:
  /// **'选择本地 LRC 歌词文件'**
  String get visualizerLyricsPickLocalTitle;

  /// No description provided for @visualizerLyricsPickLocalPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或粘贴 .lrc 歌词文件的完整路径：'**
  String get visualizerLyricsPickLocalPrompt;

  /// No description provided for @visualizerLyricsUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'当前平台暂不支持系统媒体会话'**
  String get visualizerLyricsUnsupported;

  /// No description provided for @visualizerLyricsUnsupportedHint.
  ///
  /// In zh, this message translates to:
  /// **'仍可在右上角选择本地 LRC 文件手动加载歌词'**
  String get visualizerLyricsUnsupportedHint;

  /// No description provided for @visualizerLyricsGrantAccess.
  ///
  /// In zh, this message translates to:
  /// **'授予通知使用权'**
  String get visualizerLyricsGrantAccess;

  /// No description provided for @visualizerLyricsPermissionHint.
  ///
  /// In zh, this message translates to:
  /// **'Android 需要「通知使用权」才能读取正在播放的歌曲信息'**
  String get visualizerLyricsPermissionHint;

  /// No description provided for @visualizerLyricsSource.
  ///
  /// In zh, this message translates to:
  /// **'歌词来源'**
  String get visualizerLyricsSource;

  /// No description provided for @visualizerLyricsSourceInfo.
  ///
  /// In zh, this message translates to:
  /// **'自动按顺序尝试各在线歌词库；也可固定使用某一个来源'**
  String get visualizerLyricsSourceInfo;

  /// No description provided for @visualizerLyricsSourceAuto.
  ///
  /// In zh, this message translates to:
  /// **'自动（依次回退）'**
  String get visualizerLyricsSourceAuto;

  /// No description provided for @visualizerLyricsSourceLrclib.
  ///
  /// In zh, this message translates to:
  /// **'LrcLib'**
  String get visualizerLyricsSourceLrclib;

  /// No description provided for @visualizerLyricsSourceNetease.
  ///
  /// In zh, this message translates to:
  /// **'网易云音乐'**
  String get visualizerLyricsSourceNetease;

  /// No description provided for @visualizerLyricsSourceQq.
  ///
  /// In zh, this message translates to:
  /// **'QQ 音乐'**
  String get visualizerLyricsSourceQq;

  /// No description provided for @visualizerLyricsSourceKugou.
  ///
  /// In zh, this message translates to:
  /// **'酷狗音乐'**
  String get visualizerLyricsSourceKugou;

  /// No description provided for @visualizerLyricsCalibrate.
  ///
  /// In zh, this message translates to:
  /// **'校准到这一行'**
  String get visualizerLyricsCalibrate;

  /// No description provided for @visualizerResetPeakTip.
  ///
  /// In zh, this message translates to:
  /// **'重置峰值保持'**
  String get visualizerResetPeakTip;

  /// No description provided for @visualizerDisplayRestoreTip.
  ///
  /// In zh, this message translates to:
  /// **'还原：标准页面布局'**
  String get visualizerDisplayRestoreTip;

  /// No description provided for @visualizerDisplayStageTip.
  ///
  /// In zh, this message translates to:
  /// **'软件全屏：视效铺满应用窗口'**
  String get visualizerDisplayStageTip;

  /// No description provided for @visualizerDisplayImmersiveTip.
  ///
  /// In zh, this message translates to:
  /// **'仅视效全屏：隐藏导航与电平，只留视觉内容（Esc 逐级退出）'**
  String get visualizerDisplayImmersiveTip;

  /// No description provided for @visualizerDrawerTitle.
  ///
  /// In zh, this message translates to:
  /// **'可视化设置'**
  String get visualizerDrawerTitle;

  /// No description provided for @visualizerScopeGlobal.
  ///
  /// In zh, this message translates to:
  /// **'全局设置'**
  String get visualizerScopeGlobal;

  /// No description provided for @visualizerScopePreset.
  ///
  /// In zh, this message translates to:
  /// **'当前预设'**
  String get visualizerScopePreset;

  /// No description provided for @visualizerScopePresetInherit.
  ///
  /// In zh, this message translates to:
  /// **'当前方案沿用全局设置，在此调整后将单独记住。'**
  String get visualizerScopePresetInherit;

  /// No description provided for @visualizerScopePresetActive.
  ///
  /// In zh, this message translates to:
  /// **'当前方案使用单独设置，与全局互不影响。'**
  String get visualizerScopePresetActive;

  /// No description provided for @visualizerScopeFollowGlobal.
  ///
  /// In zh, this message translates to:
  /// **'恢复跟随全局'**
  String get visualizerScopeFollowGlobal;

  /// No description provided for @visualizerDrawerCloseTip.
  ///
  /// In zh, this message translates to:
  /// **'关闭设置'**
  String get visualizerDrawerCloseTip;

  /// No description provided for @visualizerSectionPalette.
  ///
  /// In zh, this message translates to:
  /// **'色彩主题'**
  String get visualizerSectionPalette;

  /// No description provided for @visualizerSectionPaletteInfo.
  ///
  /// In zh, this message translates to:
  /// **'选择频谱与波形配色方案'**
  String get visualizerSectionPaletteInfo;

  /// No description provided for @visualizerSectionDynamics.
  ///
  /// In zh, this message translates to:
  /// **'动态与阻尼'**
  String get visualizerSectionDynamics;

  /// No description provided for @visualizerSectionDynamicsInfo.
  ///
  /// In zh, this message translates to:
  /// **'调节音频能量响应灵敏度与衰减物理'**
  String get visualizerSectionDynamicsInfo;

  /// No description provided for @visualizerSectionVisuals.
  ///
  /// In zh, this message translates to:
  /// **'画面与参考线'**
  String get visualizerSectionVisuals;

  /// No description provided for @visualizerSectionVisualsInfo.
  ///
  /// In zh, this message translates to:
  /// **'微调辉光、网格与刻度'**
  String get visualizerSectionVisualsInfo;

  /// No description provided for @visualizerSectionLyrics.
  ///
  /// In zh, this message translates to:
  /// **'歌词与字幕'**
  String get visualizerSectionLyrics;

  /// No description provided for @visualizerSectionLyricsInfo.
  ///
  /// In zh, this message translates to:
  /// **'配置同步滚动歌词显示'**
  String get visualizerSectionLyricsInfo;

  /// No description provided for @visualizerSensitivity.
  ///
  /// In zh, this message translates to:
  /// **'灵敏度'**
  String get visualizerSensitivity;

  /// No description provided for @visualizerSensitivityInfo.
  ///
  /// In zh, this message translates to:
  /// **'音频能量放大倍率，决定视觉跳动幅度'**
  String get visualizerSensitivityInfo;

  /// No description provided for @visualizerDecay.
  ///
  /// In zh, this message translates to:
  /// **'衰减阻尼'**
  String get visualizerDecay;

  /// No description provided for @visualizerDecayInfo.
  ///
  /// In zh, this message translates to:
  /// **'峰值与频谱下落时的空气阻尼阻力'**
  String get visualizerDecayInfo;

  /// No description provided for @visualizerGravity.
  ///
  /// In zh, this message translates to:
  /// **'重力'**
  String get visualizerGravity;

  /// No description provided for @visualizerGravityInfo.
  ///
  /// In zh, this message translates to:
  /// **'把峰值持续拉向底部的重力加速度'**
  String get visualizerGravityInfo;

  /// No description provided for @visualizerBloom.
  ///
  /// In zh, this message translates to:
  /// **'磷光辉光'**
  String get visualizerBloom;

  /// No description provided for @visualizerBloomInfo.
  ///
  /// In zh, this message translates to:
  /// **'阴极射线余辉与 LED 光晕强度'**
  String get visualizerBloomInfo;

  /// No description provided for @visualizerLineWidth.
  ///
  /// In zh, this message translates to:
  /// **'线条粗细'**
  String get visualizerLineWidth;

  /// No description provided for @visualizerLineWidthInfo.
  ///
  /// In zh, this message translates to:
  /// **'示波光束、相位曲线与向量线的描边宽度'**
  String get visualizerLineWidthInfo;

  /// No description provided for @visualizerBandsDensity.
  ///
  /// In zh, this message translates to:
  /// **'频段密度'**
  String get visualizerBandsDensity;

  /// No description provided for @visualizerBandsDensityInfo.
  ///
  /// In zh, this message translates to:
  /// **'选择 32 或 64 频段分辨率'**
  String get visualizerBandsDensityInfo;

  /// No description provided for @visualizerToggleGrid.
  ///
  /// In zh, this message translates to:
  /// **'参考网格'**
  String get visualizerToggleGrid;

  /// No description provided for @visualizerToggleGridInfo.
  ///
  /// In zh, this message translates to:
  /// **'显示 100Hz / 1kHz / 10kHz 倍频程与水平 dB 参考线'**
  String get visualizerToggleGridInfo;

  /// No description provided for @visualizerTogglePeaks.
  ///
  /// In zh, this message translates to:
  /// **'峰值保持线'**
  String get visualizerTogglePeaks;

  /// No description provided for @visualizerTogglePeaksInfo.
  ///
  /// In zh, this message translates to:
  /// **'在频谱柱顶部保留重力回落的峰值线'**
  String get visualizerTogglePeaksInfo;

  /// No description provided for @visualizerToggleDbScale.
  ///
  /// In zh, this message translates to:
  /// **'dBFS 刻度'**
  String get visualizerToggleDbScale;

  /// No description provided for @visualizerToggleDbScaleInfo.
  ///
  /// In zh, this message translates to:
  /// **'在右侧边框显示 0 至 -60 dBFS 声压刻度'**
  String get visualizerToggleDbScaleInfo;

  /// No description provided for @visualizerToggleLyrics.
  ///
  /// In zh, this message translates to:
  /// **'歌词叠加'**
  String get visualizerToggleLyrics;

  /// No description provided for @visualizerToggleLyricsInfo.
  ///
  /// In zh, this message translates to:
  /// **'在视效舞台上叠加同步歌词'**
  String get visualizerToggleLyricsInfo;

  /// No description provided for @visualizerToggleTranslation.
  ///
  /// In zh, this message translates to:
  /// **'双语翻译'**
  String get visualizerToggleTranslation;

  /// No description provided for @visualizerToggleTranslationInfo.
  ///
  /// In zh, this message translates to:
  /// **'在歌词主行下方显示可用译文（需先开启歌词）'**
  String get visualizerToggleTranslationInfo;

  /// No description provided for @visualizerResetDefaults.
  ///
  /// In zh, this message translates to:
  /// **'恢复出厂设置'**
  String get visualizerResetDefaults;

  /// No description provided for @visualizerResetDefaultsTip.
  ///
  /// In zh, this message translates to:
  /// **'将所有可视化参数恢复为默认值'**
  String get visualizerResetDefaultsTip;

  /// No description provided for @visualizerStyleBars.
  ///
  /// In zh, this message translates to:
  /// **'频谱柱'**
  String get visualizerStyleBars;

  /// No description provided for @visualizerStyleOscilloscope.
  ///
  /// In zh, this message translates to:
  /// **'示波器'**
  String get visualizerStyleOscilloscope;

  /// No description provided for @visualizerStyleGoniometer.
  ///
  /// In zh, this message translates to:
  /// **'相位仪'**
  String get visualizerStyleGoniometer;

  /// No description provided for @visualizerStyleCyberGrid.
  ///
  /// In zh, this message translates to:
  /// **'赛博网格'**
  String get visualizerStyleCyberGrid;

  /// No description provided for @visualizerStylePulseOrb.
  ///
  /// In zh, this message translates to:
  /// **'脉冲星云'**
  String get visualizerStylePulseOrb;

  /// No description provided for @visualizerStyleAurora.
  ///
  /// In zh, this message translates to:
  /// **'极光飘带'**
  String get visualizerStyleAurora;

  /// No description provided for @visualizerStyleTunnel.
  ///
  /// In zh, this message translates to:
  /// **'霓虹隧道'**
  String get visualizerStyleTunnel;

  /// No description provided for @visualizerStyleHarmonicWarp.
  ///
  /// In zh, this message translates to:
  /// **'极坐标谐波'**
  String get visualizerStyleHarmonicWarp;

  /// No description provided for @visualizerStyleMilkdrop.
  ///
  /// In zh, this message translates to:
  /// **'MilkDrop（模拟）'**
  String get visualizerStyleMilkdrop;

  /// No description provided for @visualizerStyleFluid.
  ///
  /// In zh, this message translates to:
  /// **'流体动力学'**
  String get visualizerStyleFluid;

  /// No description provided for @visualizerStyleTornado.
  ///
  /// In zh, this message translates to:
  /// **'粒子龙卷风'**
  String get visualizerStyleTornado;

  /// No description provided for @visualizerStyleNebulaFlow.
  ///
  /// In zh, this message translates to:
  /// **'星云'**
  String get visualizerStyleNebulaFlow;

  /// No description provided for @visualizerStyleProjectM.
  ///
  /// In zh, this message translates to:
  /// **'MilkDrop (projectM)'**
  String get visualizerStyleProjectM;

  /// No description provided for @visualizerMilkdropSection.
  ///
  /// In zh, this message translates to:
  /// **'MilkDrop 脚本预设 (.milk)'**
  String get visualizerMilkdropSection;

  /// No description provided for @visualizerPickMilkdropFile.
  ///
  /// In zh, this message translates to:
  /// **'打开预设'**
  String get visualizerPickMilkdropFile;

  /// No description provided for @visualizerPresetLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'这个预设没能加载出来，先用备用效果显示，换个预设试试'**
  String get visualizerPresetLoadFailed;

  /// No description provided for @visualizerPickMilkdropFolder.
  ///
  /// In zh, this message translates to:
  /// **'导入文件夹'**
  String get visualizerPickMilkdropFolder;

  /// No description provided for @visualizerOpenPresetAction.
  ///
  /// In zh, this message translates to:
  /// **'打开'**
  String get visualizerOpenPresetAction;

  /// No description provided for @visualizerImportFolderAction.
  ///
  /// In zh, this message translates to:
  /// **'导入'**
  String get visualizerImportFolderAction;

  /// No description provided for @visualizerCategoryNative.
  ///
  /// In zh, this message translates to:
  /// **'原生视效'**
  String get visualizerCategoryNative;

  /// No description provided for @visualizerCategoryMilkdrop.
  ///
  /// In zh, this message translates to:
  /// **'MilkDrop 预设'**
  String get visualizerCategoryMilkdrop;

  /// No description provided for @visualizerEngineNativeActive.
  ///
  /// In zh, this message translates to:
  /// **'libprojectM 硬件加速已就绪'**
  String get visualizerEngineNativeActive;

  /// No description provided for @visualizerEngineFallbackActive.
  ///
  /// In zh, this message translates to:
  /// **'内置着色器拓扑模拟'**
  String get visualizerEngineFallbackActive;

  /// No description provided for @visualizerDrawerSectionStyle.
  ///
  /// In zh, this message translates to:
  /// **'视效模式与预设'**
  String get visualizerDrawerSectionStyle;

  /// No description provided for @visualizerMilkdropPresetEmpty.
  ///
  /// In zh, this message translates to:
  /// **'点击下方按钮导入 .milk 预设脚本或预设包文件夹'**
  String get visualizerMilkdropPresetEmpty;

  /// No description provided for @visualizerMilkdropPresetBuiltin.
  ///
  /// In zh, this message translates to:
  /// **'内置精选'**
  String get visualizerMilkdropPresetBuiltin;

  /// No description provided for @visualizerThemeSystem.
  ///
  /// In zh, this message translates to:
  /// **'跟随系统'**
  String get visualizerThemeSystem;

  /// No description provided for @visualizerThemeNeonCyber.
  ///
  /// In zh, this message translates to:
  /// **'赛博霓虹'**
  String get visualizerThemeNeonCyber;

  /// No description provided for @visualizerThemeAmberTube.
  ///
  /// In zh, this message translates to:
  /// **'琥珀电子管'**
  String get visualizerThemeAmberTube;

  /// No description provided for @visualizerThemeMatrixGreen.
  ///
  /// In zh, this message translates to:
  /// **'矩阵磷光'**
  String get visualizerThemeMatrixGreen;

  /// No description provided for @visualizerThemeAuroraGlow.
  ///
  /// In zh, this message translates to:
  /// **'极光'**
  String get visualizerThemeAuroraGlow;

  /// No description provided for @visualizerThemeEmeraldMist.
  ///
  /// In zh, this message translates to:
  /// **'翡翠雾'**
  String get visualizerThemeEmeraldMist;

  /// No description provided for @themeSwitchTip.
  ///
  /// In zh, this message translates to:
  /// **'切换配色方案'**
  String get themeSwitchTip;

  /// No description provided for @heroHintProcessing.
  ///
  /// In zh, this message translates to:
  /// **'音频正流经效果链，改动即时生效'**
  String get heroHintProcessing;

  /// No description provided for @heroHintIdle.
  ///
  /// In zh, this message translates to:
  /// **'从下方选择音源开始处理'**
  String get heroHintIdle;

  /// No description provided for @stereoWidenHint.
  ///
  /// In zh, this message translates to:
  /// **'扩展度已做安全上限保护：过高比例会剥离中置人声（类卡拉OK效应），导致声像空洞'**
  String get stereoWidenHint;

  /// No description provided for @railCollapseTip.
  ///
  /// In zh, this message translates to:
  /// **'收起导航栏'**
  String get railCollapseTip;

  /// No description provided for @railExpandTip.
  ///
  /// In zh, this message translates to:
  /// **'展开导航栏'**
  String get railExpandTip;

  /// No description provided for @navLiveprog.
  ///
  /// In zh, this message translates to:
  /// **'脚本'**
  String get navLiveprog;

  /// No description provided for @lpUnload.
  ///
  /// In zh, this message translates to:
  /// **'卸载'**
  String get lpUnload;

  /// No description provided for @lpStatusOk.
  ///
  /// In zh, this message translates to:
  /// **'运行中'**
  String get lpStatusOk;

  /// No description provided for @lpStatusIdle.
  ///
  /// In zh, this message translates to:
  /// **'未加载'**
  String get lpStatusIdle;

  /// No description provided for @lpStatusError.
  ///
  /// In zh, this message translates to:
  /// **'编译失败'**
  String get lpStatusError;

  /// No description provided for @lpErrInitMissing.
  ///
  /// In zh, this message translates to:
  /// **'缺少 @init 段'**
  String get lpErrInitMissing;

  /// No description provided for @lpErrInitSyntax.
  ///
  /// In zh, this message translates to:
  /// **'@init 段语法错误'**
  String get lpErrInitSyntax;

  /// No description provided for @lpErrSampleMissing.
  ///
  /// In zh, this message translates to:
  /// **'缺少 @sample 段'**
  String get lpErrSampleMissing;

  /// No description provided for @lpErrSampleSyntax.
  ///
  /// In zh, this message translates to:
  /// **'@sample 段语法错误'**
  String get lpErrSampleSyntax;

  /// No description provided for @lpBlockedByLint.
  ///
  /// In zh, this message translates to:
  /// **'先修复标红的结构问题再编译'**
  String get lpBlockedByLint;

  /// No description provided for @lpCodeMismatch.
  ///
  /// In zh, this message translates to:
  /// **'预设存档时的脚本与当前代码不一致，滑块值可能对不上号'**
  String get lpCodeMismatch;

  /// No description provided for @lpCompiling.
  ///
  /// In zh, this message translates to:
  /// **'编译中…'**
  String get lpCompiling;

  /// No description provided for @lpCompileTook.
  ///
  /// In zh, this message translates to:
  /// **'上次编译耗时 {t}'**
  String lpCompileTook(String t);

  /// No description provided for @lpCompileSlow.
  ///
  /// In zh, this message translates to:
  /// **'偏慢，连击应用可能卡音频'**
  String get lpCompileSlow;

  /// No description provided for @lpSkipped.
  ///
  /// In zh, this message translates to:
  /// **'{n} 个超限或损坏的文件已跳过'**
  String lpSkipped(int n);

  /// No description provided for @lpDeleteTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除脚本'**
  String get lpDeleteTitle;

  /// No description provided for @lpDeleteBody.
  ///
  /// In zh, this message translates to:
  /// **'确定删除该脚本文件吗？不可撤销。'**
  String get lpDeleteBody;

  /// No description provided for @lpDeleteAction.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get lpDeleteAction;

  /// No description provided for @lpRenameTitle.
  ///
  /// In zh, this message translates to:
  /// **'重命名脚本'**
  String get lpRenameTitle;

  /// No description provided for @lpCompiledIdle.
  ///
  /// In zh, this message translates to:
  /// **'点击顶栏应用生效'**
  String get lpCompiledIdle;

  /// No description provided for @lpLibraryEmpty.
  ///
  /// In zh, this message translates to:
  /// **'库为空 — 用下方名称框保存当前代码'**
  String get lpLibraryEmpty;

  /// No description provided for @lpSave.
  ///
  /// In zh, this message translates to:
  /// **'已保存到库'**
  String get lpSave;

  /// No description provided for @lpApoDialogTitle.
  ///
  /// In zh, this message translates to:
  /// **'导入 EqualizerAPO 预设 (.txt)'**
  String get lpApoDialogTitle;

  /// No description provided for @lpApoDialogDesc.
  ///
  /// In zh, this message translates to:
  /// **'将 EqualizerAPO / Peace 参量均衡文本转换为高性能 EEL2 脚本'**
  String get lpApoDialogDesc;

  /// No description provided for @lpApoOpenFile.
  ///
  /// In zh, this message translates to:
  /// **'打开 .txt 文件'**
  String get lpApoOpenFile;

  /// No description provided for @lpApoImportFile.
  ///
  /// In zh, this message translates to:
  /// **'导入APO文件'**
  String get lpApoImportFile;

  /// No description provided for @lpApoPasteHint.
  ///
  /// In zh, this message translates to:
  /// **'在此粘贴 EqualizerAPO 配置文本（例如 Filter: ON PK Fc 1000 Hz Gain -3.0 dB Q 1.41）...'**
  String get lpApoPasteHint;

  /// No description provided for @lpApoSwapChannels.
  ///
  /// In zh, this message translates to:
  /// **'声道互换'**
  String get lpApoSwapChannels;

  /// No description provided for @lpApoInvertPolarity.
  ///
  /// In zh, this message translates to:
  /// **'极性反转'**
  String get lpApoInvertPolarity;

  /// No description provided for @lpApoFiltersDetected.
  ///
  /// In zh, this message translates to:
  /// **'检测到 {n} 个滤波器'**
  String lpApoFiltersDetected(int n);

  /// No description provided for @lpApoPreampDetected.
  ///
  /// In zh, this message translates to:
  /// **'前级增益: {gain} dB'**
  String lpApoPreampDetected(String gain);

  /// No description provided for @lpApoApply.
  ///
  /// In zh, this message translates to:
  /// **'填入编辑器'**
  String get lpApoApply;

  /// No description provided for @lpApoOutputTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'生成脚本超过引擎 256 KB 上限，请减少滤波器或拆分预设。'**
  String get lpApoOutputTooLarge;

  /// No description provided for @lpApoPreview.
  ///
  /// In zh, this message translates to:
  /// **'生成的 EEL2 代码预览'**
  String get lpApoPreview;

  /// No description provided for @lpFind.
  ///
  /// In zh, this message translates to:
  /// **'查找'**
  String get lpFind;

  /// No description provided for @lpReplace.
  ///
  /// In zh, this message translates to:
  /// **'替换'**
  String get lpReplace;

  /// No description provided for @lpReplaceAll.
  ///
  /// In zh, this message translates to:
  /// **'全部替换'**
  String get lpReplaceAll;

  /// No description provided for @lpFindNext.
  ///
  /// In zh, this message translates to:
  /// **'下一个'**
  String get lpFindNext;

  /// No description provided for @lpFindPrev.
  ///
  /// In zh, this message translates to:
  /// **'上一个'**
  String get lpFindPrev;

  /// No description provided for @lpMatchCase.
  ///
  /// In zh, this message translates to:
  /// **'区分大小写'**
  String get lpMatchCase;

  /// No description provided for @lpMatchCount.
  ///
  /// In zh, this message translates to:
  /// **'第 {current} 项，共 {total} 项'**
  String lpMatchCount(int current, int total);

  /// No description provided for @lpNoMatches.
  ///
  /// In zh, this message translates to:
  /// **'无匹配项'**
  String get lpNoMatches;

  /// No description provided for @lpOutline.
  ///
  /// In zh, this message translates to:
  /// **'代码大纲'**
  String get lpOutline;

  /// No description provided for @lpOutlineEmpty.
  ///
  /// In zh, this message translates to:
  /// **'未找到段指令或函数声明'**
  String get lpOutlineEmpty;

  /// No description provided for @lpTemplates.
  ///
  /// In zh, this message translates to:
  /// **'代码模板向导'**
  String get lpTemplates;

  /// No description provided for @lpTemplatesDesc.
  ///
  /// In zh, this message translates to:
  /// **'选择标准音频 DSP 起步模板，加速算法开发'**
  String get lpTemplatesDesc;

  /// No description provided for @lpTemplateUse.
  ///
  /// In zh, this message translates to:
  /// **'应用此模板'**
  String get lpTemplateUse;

  /// No description provided for @lpManualSearchHint.
  ///
  /// In zh, this message translates to:
  /// **'搜索 80+ EEL2 内置函数、关键字、寄存器...'**
  String get lpManualSearchHint;

  /// No description provided for @lpManualInsert.
  ///
  /// In zh, this message translates to:
  /// **'插入到光标处'**
  String get lpManualInsert;

  /// No description provided for @lpManualParamTitle.
  ///
  /// In zh, this message translates to:
  /// **'参数列表'**
  String get lpManualParamTitle;

  /// No description provided for @lpManualReturnTitle.
  ///
  /// In zh, this message translates to:
  /// **'返回值'**
  String get lpManualReturnTitle;

  /// No description provided for @lpManualExampleTitle.
  ///
  /// In zh, this message translates to:
  /// **'应用示例'**
  String get lpManualExampleTitle;

  /// No description provided for @lpAllCategories.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get lpAllCategories;

  /// No description provided for @convTitle.
  ///
  /// In zh, this message translates to:
  /// **'脉冲响应'**
  String get convTitle;

  /// No description provided for @convOpenIr.
  ///
  /// In zh, this message translates to:
  /// **'打开 IR 文件'**
  String get convOpenIr;

  /// No description provided for @convClear.
  ///
  /// In zh, this message translates to:
  /// **'清除 IR'**
  String get convClear;

  /// No description provided for @ddcClear.
  ///
  /// In zh, this message translates to:
  /// **'清除滤波器'**
  String get ddcClear;

  /// No description provided for @ddcClearVdc.
  ///
  /// In zh, this message translates to:
  /// **'清除 VDC'**
  String get ddcClearVdc;

  /// No description provided for @convNoIr.
  ///
  /// In zh, this message translates to:
  /// **'未加载脉冲文件（支持 WAV / FLAC；含格式嗅探、尺寸限额与健全性校验）'**
  String get convNoIr;

  /// No description provided for @convResampled.
  ///
  /// In zh, this message translates to:
  /// **'源采样率与设备不同，已自动重采样'**
  String get convResampled;

  /// No description provided for @fvDecayLabel.
  ///
  /// In zh, this message translates to:
  /// **'衰减'**
  String get fvDecayLabel;

  /// No description provided for @fvDampLabel.
  ///
  /// In zh, this message translates to:
  /// **'阻尼'**
  String get fvDampLabel;

  /// No description provided for @fvDryLabel.
  ///
  /// In zh, this message translates to:
  /// **'干声'**
  String get fvDryLabel;

  /// No description provided for @presetTitle.
  ///
  /// In zh, this message translates to:
  /// **'预设'**
  String get presetTitle;

  /// No description provided for @presetHint.
  ///
  /// In zh, this message translates to:
  /// **'保存/载入引擎全量参数快照（配置目录下 presets/）；T2 效果在音乐档下会被守卫拒绝（诚实提示）'**
  String get presetHint;

  /// No description provided for @presetSave.
  ///
  /// In zh, this message translates to:
  /// **'保存当前'**
  String get presetSave;

  /// No description provided for @presetSaved.
  ///
  /// In zh, this message translates to:
  /// **'预设已保存'**
  String get presetSaved;

  /// No description provided for @presetSaveFail.
  ///
  /// In zh, this message translates to:
  /// **'保存失败（名称非法或磁盘不可写）'**
  String get presetSaveFail;

  /// No description provided for @presetDirtyBadge.
  ///
  /// In zh, this message translates to:
  /// **'自定义（未保存）'**
  String get presetDirtyBadge;

  /// No description provided for @presetDeleted.
  ///
  /// In zh, this message translates to:
  /// **'预设已删除'**
  String get presetDeleted;

  /// No description provided for @presetDeleteFail.
  ///
  /// In zh, this message translates to:
  /// **'删除失败（文件可能被占用或已不存在）'**
  String get presetDeleteFail;

  /// No description provided for @navPlugins.
  ///
  /// In zh, this message translates to:
  /// **'插件'**
  String get navPlugins;

  /// No description provided for @navChain.
  ///
  /// In zh, this message translates to:
  /// **'处理链'**
  String get navChain;

  /// No description provided for @convMix.
  ///
  /// In zh, this message translates to:
  /// **'混合比例'**
  String get convMix;

  /// No description provided for @ddcTitle.
  ///
  /// In zh, this message translates to:
  /// **'VDC 空间校正'**
  String get ddcTitle;

  /// No description provided for @ddcOpen.
  ///
  /// In zh, this message translates to:
  /// **'打开 VDC 文件'**
  String get ddcOpen;

  /// No description provided for @ddcNoFile.
  ///
  /// In zh, this message translates to:
  /// **'未加载校正文件（.vdc：耳机/扬声器空间校正系数，兼容蝰蛇音效 DDC）'**
  String get ddcNoFile;

  /// No description provided for @ddcLoaded.
  ///
  /// In zh, this message translates to:
  /// **'已加载'**
  String get ddcLoaded;

  /// No description provided for @advanced.
  ///
  /// In zh, this message translates to:
  /// **'高级'**
  String get advanced;

  /// No description provided for @tubeTitle.
  ///
  /// In zh, this message translates to:
  /// **'电子管模拟器'**
  String get tubeTitle;

  /// No description provided for @tubeHint.
  ///
  /// In zh, this message translates to:
  /// **'模拟经典电子管放大器与开盘磁带机的非线性饱和特性。通过注入富有音乐感的偶次与奇次泛音，消除数字音频生硬冷涩感，赋予声音温润、饱满的模拟胶片暖色调。'**
  String get tubeHint;

  /// No description provided for @spatialReverbTitle.
  ///
  /// In zh, this message translates to:
  /// **'空间混响'**
  String get spatialReverbTitle;

  /// No description provided for @reverbCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义'**
  String get reverbCustom;

  /// No description provided for @reverbRoomSize.
  ///
  /// In zh, this message translates to:
  /// **'声场尺寸'**
  String get reverbRoomSize;

  /// No description provided for @reverbStereoWidth.
  ///
  /// In zh, this message translates to:
  /// **'声场宽度'**
  String get reverbStereoWidth;

  /// No description provided for @reverbMix.
  ///
  /// In zh, this message translates to:
  /// **'混响干湿比'**
  String get reverbMix;

  /// No description provided for @eqMultiBand.
  ///
  /// In zh, this message translates to:
  /// **'多段图形均衡器'**
  String get eqMultiBand;

  /// No description provided for @eqBands.
  ///
  /// In zh, this message translates to:
  /// **'{n}段'**
  String eqBands(int n);

  /// No description provided for @eqFlat.
  ///
  /// In zh, this message translates to:
  /// **'平直复位'**
  String get eqFlat;

  /// No description provided for @eqBypass.
  ///
  /// In zh, this message translates to:
  /// **'旁路对比'**
  String get eqBypass;

  /// No description provided for @eqResetShort.
  ///
  /// In zh, this message translates to:
  /// **'复位'**
  String get eqResetShort;

  /// No description provided for @eqBypassShort.
  ///
  /// In zh, this message translates to:
  /// **'旁路'**
  String get eqBypassShort;

  /// No description provided for @eqPresetLabel.
  ///
  /// In zh, this message translates to:
  /// **'预设'**
  String get eqPresetLabel;

  /// No description provided for @eqTapEditHint.
  ///
  /// In zh, this message translates to:
  /// **'点击频谱调整'**
  String get eqTapEditHint;

  /// No description provided for @eqEditDone.
  ///
  /// In zh, this message translates to:
  /// **'完成'**
  String get eqEditDone;

  /// No description provided for @eqQFactor.
  ///
  /// In zh, this message translates to:
  /// **'Q值锐度'**
  String get eqQFactor;

  /// No description provided for @eqFilterType.
  ///
  /// In zh, this message translates to:
  /// **'滤波器架构'**
  String get eqFilterType;

  /// No description provided for @eqInterpolation.
  ///
  /// In zh, this message translates to:
  /// **'插值算法'**
  String get eqInterpolation;

  /// No description provided for @bassIntensity.
  ///
  /// In zh, this message translates to:
  /// **'低音增强强度'**
  String get bassIntensity;

  /// No description provided for @bassMode.
  ///
  /// In zh, this message translates to:
  /// **'低音增强模式'**
  String get bassMode;

  /// No description provided for @bassModeDynamic.
  ///
  /// In zh, this message translates to:
  /// **'自然低音'**
  String get bassModeDynamic;

  /// No description provided for @bassModeShelf.
  ///
  /// In zh, this message translates to:
  /// **'纯净低音'**
  String get bassModeShelf;

  /// No description provided for @bassModeHarmonic.
  ///
  /// In zh, this message translates to:
  /// **'超重低音'**
  String get bassModeHarmonic;

  /// No description provided for @bassModeTooltip.
  ///
  /// In zh, this message translates to:
  /// **'低音增强声学模式：\n• 自然低音：纯线性动态低频增益，无谐波渲染，保留原生打击瞬态\n• 纯净低音：注入适量偶次谐波，增强中低频饱满度与结像轮廓\n• 超重低音：深度次谐波合成与能量共振，使紧凑型耳机/音箱重现深潜体感'**
  String get bassModeTooltip;

  /// No description provided for @bassCutoff.
  ///
  /// In zh, this message translates to:
  /// **'截止频率'**
  String get bassCutoff;

  /// No description provided for @bassHarmonics.
  ///
  /// In zh, this message translates to:
  /// **'谐波注入量'**
  String get bassHarmonics;

  /// No description provided for @bassHarmonicsInfo.
  ///
  /// In zh, this message translates to:
  /// **'心理声学低音：为低频带合成谐波，让小单元也能听见深低音。离散多声道模式下对每个声道独立处理。'**
  String get bassHarmonicsInfo;

  /// No description provided for @bassBlend.
  ///
  /// In zh, this message translates to:
  /// **'谐波混合比'**
  String get bassBlend;

  /// No description provided for @bassSubFloor.
  ///
  /// In zh, this message translates to:
  /// **'下潜保护切除'**
  String get bassSubFloor;

  /// No description provided for @tubeDrive.
  ///
  /// In zh, this message translates to:
  /// **'饱和驱动度'**
  String get tubeDrive;

  /// No description provided for @tubeStyle.
  ///
  /// In zh, this message translates to:
  /// **'电子管音色风格'**
  String get tubeStyle;

  /// No description provided for @tubeStyleTriode.
  ///
  /// In zh, this message translates to:
  /// **'经典三极管'**
  String get tubeStyleTriode;

  /// No description provided for @tubeStylePentode.
  ///
  /// In zh, this message translates to:
  /// **'现代五极管'**
  String get tubeStylePentode;

  /// No description provided for @tubeStyleTape.
  ///
  /// In zh, this message translates to:
  /// **'模拟磁带温润'**
  String get tubeStyleTape;

  /// No description provided for @tubeCompensation.
  ///
  /// In zh, this message translates to:
  /// **'输出电平补偿'**
  String get tubeCompensation;

  /// No description provided for @tubeMix.
  ///
  /// In zh, this message translates to:
  /// **'干湿混合比'**
  String get tubeMix;

  /// No description provided for @dlgCancel.
  ///
  /// In zh, this message translates to:
  /// **'取消'**
  String get dlgCancel;

  /// No description provided for @dlgSave.
  ///
  /// In zh, this message translates to:
  /// **'保存'**
  String get dlgSave;

  /// No description provided for @dlgClose.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get dlgClose;

  /// No description provided for @dlgUnload.
  ///
  /// In zh, this message translates to:
  /// **'卸载'**
  String get dlgUnload;

  /// No description provided for @memTitle.
  ///
  /// In zh, this message translates to:
  /// **'会话与配置'**
  String get memTitle;

  /// No description provided for @memHint.
  ///
  /// In zh, this message translates to:
  /// **'会话和设置都只存在这台设备上。'**
  String get memHint;

  /// No description provided for @memAutoRestore.
  ///
  /// In zh, this message translates to:
  /// **'启动时恢复上次会话'**
  String get memAutoRestore;

  /// No description provided for @memDir.
  ///
  /// In zh, this message translates to:
  /// **'配置存储目录: {path}'**
  String memDir(String path);

  /// No description provided for @memDataDir.
  ///
  /// In zh, this message translates to:
  /// **'数据存储目录: {path}'**
  String memDataDir(String path);

  /// No description provided for @memClear.
  ///
  /// In zh, this message translates to:
  /// **'清除会话记忆'**
  String get memClear;

  /// No description provided for @memCleared.
  ///
  /// In zh, this message translates to:
  /// **'已清除会话记忆，下次启动使用默认设置'**
  String get memCleared;

  /// No description provided for @memReset.
  ///
  /// In zh, this message translates to:
  /// **'恢复默认配置'**
  String get memReset;

  /// No description provided for @memResetDone.
  ///
  /// In zh, this message translates to:
  /// **'配置已恢复默认'**
  String get memResetDone;

  /// No description provided for @sysTitle.
  ///
  /// In zh, this message translates to:
  /// **'系统'**
  String get sysTitle;

  /// No description provided for @sysHint.
  ///
  /// In zh, this message translates to:
  /// **'修改后立即生效'**
  String get sysHint;

  /// No description provided for @sysTray.
  ///
  /// In zh, this message translates to:
  /// **'关闭时隐藏到托盘'**
  String get sysTray;

  /// No description provided for @sysTrayHint.
  ///
  /// In zh, this message translates to:
  /// **'音频继续播放；退出请用托盘菜单'**
  String get sysTrayHint;

  /// No description provided for @sysTrayHintOff.
  ///
  /// In zh, this message translates to:
  /// **'点关闭按钮直接退出应用'**
  String get sysTrayHintOff;

  /// No description provided for @sysAutostart.
  ///
  /// In zh, this message translates to:
  /// **'开机自启'**
  String get sysAutostart;

  /// No description provided for @trayShow.
  ///
  /// In zh, this message translates to:
  /// **'显示主窗口'**
  String get trayShow;

  /// No description provided for @trayQuit.
  ///
  /// In zh, this message translates to:
  /// **'退出'**
  String get trayQuit;

  /// No description provided for @sysAutostartHint.
  ///
  /// In zh, this message translates to:
  /// **'登录后自动启动，驻留在系统托盘'**
  String get sysAutostartHint;

  /// No description provided for @sysAutostartFailed.
  ///
  /// In zh, this message translates to:
  /// **'开机自启设置失败'**
  String get sysAutostartFailed;

  /// No description provided for @latUnmeasured.
  ///
  /// In zh, this message translates to:
  /// **'未测量'**
  String get latUnmeasured;

  /// No description provided for @latTipMeasured.
  ///
  /// In zh, this message translates to:
  /// **'组件处理延迟（脉冲响应实测）: {text}\n点击 ↻ 重新测量（约数十毫秒，不影响正在播放的音频）'**
  String latTipMeasured(String text);

  /// No description provided for @latTipProbing.
  ///
  /// In zh, this message translates to:
  /// **'正在测量组件延迟…'**
  String get latTipProbing;

  /// No description provided for @latTipUnmeasured.
  ///
  /// In zh, this message translates to:
  /// **'尚未测量该组件的延迟\n点击 ↻ 执行一次脉冲响应实测（约数十毫秒）'**
  String get latTipUnmeasured;

  /// Tooltip for a latency value derived from the nominal table or analytic estimate rather than a real impulse-response measurement.
  ///
  /// In zh, this message translates to:
  /// **'估算值（非实测）: {text}\n来自标称表或解析推算，未经脉冲响应测量'**
  String latTipEstimated(String text);

  /// No description provided for @eqBypassOn.
  ///
  /// In zh, this message translates to:
  /// **'旁路生效中 (Bypass)'**
  String get eqBypassOn;

  /// No description provided for @eqFilterMinphase.
  ///
  /// In zh, this message translates to:
  /// **'最小相位 FIR'**
  String get eqFilterMinphase;

  /// No description provided for @eqFilterIir6.
  ///
  /// In zh, this message translates to:
  /// **'6阶 IIR'**
  String get eqFilterIir6;

  /// No description provided for @eqFilterIir12.
  ///
  /// In zh, this message translates to:
  /// **'12阶 IIR'**
  String get eqFilterIir12;

  /// No description provided for @eqInterpMakima.
  ///
  /// In zh, this message translates to:
  /// **'Makima (平滑防冲)'**
  String get eqInterpMakima;

  /// No description provided for @eqInterpPchip.
  ///
  /// In zh, this message translates to:
  /// **'PCHIP (单调保形)'**
  String get eqInterpPchip;

  /// No description provided for @eqPresetFlat.
  ///
  /// In zh, this message translates to:
  /// **'平直 (Flat)'**
  String get eqPresetFlat;

  /// No description provided for @eqPresetPop.
  ///
  /// In zh, this message translates to:
  /// **'流行 (Pop)'**
  String get eqPresetPop;

  /// No description provided for @eqPresetRock.
  ///
  /// In zh, this message translates to:
  /// **'摇滚 (Rock)'**
  String get eqPresetRock;

  /// No description provided for @eqPresetJazz.
  ///
  /// In zh, this message translates to:
  /// **'爵士 (Jazz)'**
  String get eqPresetJazz;

  /// No description provided for @eqPresetClassical.
  ///
  /// In zh, this message translates to:
  /// **'古典 (Classical)'**
  String get eqPresetClassical;

  /// No description provided for @eqPresetVocal.
  ///
  /// In zh, this message translates to:
  /// **'人声增强 (Vocal)'**
  String get eqPresetVocal;

  /// No description provided for @eqPresetSmile.
  ///
  /// In zh, this message translates to:
  /// **'微笑增强 (V-Shape)'**
  String get eqPresetSmile;

  /// No description provided for @eqPresetBass.
  ///
  /// In zh, this message translates to:
  /// **'低音强化 (Bass+)'**
  String get eqPresetBass;

  /// No description provided for @eqPresetTreble.
  ///
  /// In zh, this message translates to:
  /// **'高音清晰 (Treble+)'**
  String get eqPresetTreble;

  /// No description provided for @eqPresetCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义 (Custom)'**
  String get eqPresetCustom;

  /// No description provided for @eqPresetPick.
  ///
  /// In zh, this message translates to:
  /// **'选择 EQ 风格预设'**
  String get eqPresetPick;

  /// No description provided for @eqQTip.
  ///
  /// In zh, this message translates to:
  /// **'Q-Factor 滤波器锐度 (0.3 ~ 10.0)\n垂直拖动调节 · 双击复位 1.41'**
  String get eqQTip;

  /// No description provided for @stGate.
  ///
  /// In zh, this message translates to:
  /// **'噪声门'**
  String get stGate;

  /// No description provided for @stFilter.
  ///
  /// In zh, this message translates to:
  /// **'滤波器'**
  String get stFilter;

  /// No description provided for @filterHint.
  ///
  /// In zh, this message translates to:
  /// **'链头第一道整形：HP 去隆隆声，LP/BP 按需'**
  String get filterHint;

  /// No description provided for @filterType.
  ///
  /// In zh, this message translates to:
  /// **'类型'**
  String get filterType;

  /// No description provided for @filterHP.
  ///
  /// In zh, this message translates to:
  /// **'高通'**
  String get filterHP;

  /// No description provided for @filterLP.
  ///
  /// In zh, this message translates to:
  /// **'低通'**
  String get filterLP;

  /// No description provided for @filterBP.
  ///
  /// In zh, this message translates to:
  /// **'带通'**
  String get filterBP;

  /// No description provided for @filterFreq.
  ///
  /// In zh, this message translates to:
  /// **'频率'**
  String get filterFreq;

  /// No description provided for @filterQ.
  ///
  /// In zh, this message translates to:
  /// **'Q 值'**
  String get filterQ;

  /// No description provided for @gateHint.
  ///
  /// In zh, this message translates to:
  /// **'滤波器与齿音消除之后的第三道：低于阈值的背景噪声被压掉，attack/release 控制开关速度'**
  String get gateHint;

  /// No description provided for @gateThreshold.
  ///
  /// In zh, this message translates to:
  /// **'阈值'**
  String get gateThreshold;

  /// No description provided for @gateAttack.
  ///
  /// In zh, this message translates to:
  /// **'开启时间'**
  String get gateAttack;

  /// No description provided for @gateRelease.
  ///
  /// In zh, this message translates to:
  /// **'释放时间'**
  String get gateRelease;

  /// No description provided for @gateAutoGain.
  ///
  /// In zh, this message translates to:
  /// **'自动增益补偿'**
  String get gateAutoGain;

  /// No description provided for @deesserTitle.
  ///
  /// In zh, this message translates to:
  /// **'齿音消除'**
  String get deesserTitle;

  /// No description provided for @deesserFreq.
  ///
  /// In zh, this message translates to:
  /// **'齿音频段'**
  String get deesserFreq;

  /// No description provided for @deesserAmount.
  ///
  /// In zh, this message translates to:
  /// **'压制强度'**
  String get deesserAmount;

  /// No description provided for @deesserThreshold.
  ///
  /// In zh, this message translates to:
  /// **'阈值'**
  String get deesserThreshold;

  /// No description provided for @stHaas.
  ///
  /// In zh, this message translates to:
  /// **'差分环绕'**
  String get stHaas;

  /// No description provided for @stExciter.
  ///
  /// In zh, this message translates to:
  /// **'激励器'**
  String get stExciter;

  /// No description provided for @stLoudness.
  ///
  /// In zh, this message translates to:
  /// **'响度补偿'**
  String get stLoudness;

  /// No description provided for @dyneqTitle.
  ///
  /// In zh, this message translates to:
  /// **'动态均衡器'**
  String get dyneqTitle;

  /// No description provided for @dyneqHint.
  ///
  /// In zh, this message translates to:
  /// **'三段全参数动态均衡：频段能量超阈后自动衰减，阈下只做静态整形'**
  String get dyneqHint;

  /// No description provided for @dyneqBandLow.
  ///
  /// In zh, this message translates to:
  /// **'低频段'**
  String get dyneqBandLow;

  /// No description provided for @dyneqBandMid.
  ///
  /// In zh, this message translates to:
  /// **'中频段'**
  String get dyneqBandMid;

  /// No description provided for @dyneqBandHigh.
  ///
  /// In zh, this message translates to:
  /// **'高频段'**
  String get dyneqBandHigh;

  /// No description provided for @dyneqFreq.
  ///
  /// In zh, this message translates to:
  /// **'频率'**
  String get dyneqFreq;

  /// No description provided for @dyneqQ.
  ///
  /// In zh, this message translates to:
  /// **'Q 值'**
  String get dyneqQ;

  /// No description provided for @dyneqGain.
  ///
  /// In zh, this message translates to:
  /// **'静态增益'**
  String get dyneqGain;

  /// No description provided for @dyneqRange.
  ///
  /// In zh, this message translates to:
  /// **'动态量'**
  String get dyneqRange;

  /// No description provided for @dyneqThreshold.
  ///
  /// In zh, this message translates to:
  /// **'阈值'**
  String get dyneqThreshold;

  /// No description provided for @dyneqAttack.
  ///
  /// In zh, this message translates to:
  /// **'启动时间'**
  String get dyneqAttack;

  /// No description provided for @dyneqRelease.
  ///
  /// In zh, this message translates to:
  /// **'释放时间'**
  String get dyneqRelease;

  /// No description provided for @loudnessAmount.
  ///
  /// In zh, this message translates to:
  /// **'补偿强度'**
  String get loudnessAmount;

  /// No description provided for @exciterAmount.
  ///
  /// In zh, this message translates to:
  /// **'谐波量'**
  String get exciterAmount;

  /// No description provided for @exciterHifreq.
  ///
  /// In zh, this message translates to:
  /// **'取频点'**
  String get exciterHifreq;

  /// No description provided for @exciterEven.
  ///
  /// In zh, this message translates to:
  /// **'偶次谐波'**
  String get exciterEven;

  /// No description provided for @exciterEvenInfo.
  ///
  /// In zh, this message translates to:
  /// **'在生成的谐波中混入偶次谐波（2 次、4 次），音色更暖、带电子管味。0 时只有奇次谐波。'**
  String get exciterEvenInfo;

  /// No description provided for @exciterHifreqInfo.
  ///
  /// In zh, this message translates to:
  /// **'只取该频率以上成分做谐波。MP3 缺高频时往低调，齿音重时往高调。'**
  String get exciterHifreqInfo;

  /// No description provided for @haasDelay.
  ///
  /// In zh, this message translates to:
  /// **'延迟量'**
  String get haasDelay;

  /// No description provided for @haasMix.
  ///
  /// In zh, this message translates to:
  /// **'差分混合比'**
  String get haasMix;

  /// No description provided for @haasSide.
  ///
  /// In zh, this message translates to:
  /// **'延迟侧'**
  String get haasSide;

  /// No description provided for @haasSideRight.
  ///
  /// In zh, this message translates to:
  /// **'右声道'**
  String get haasSideRight;

  /// No description provided for @haasSideLeft.
  ///
  /// In zh, this message translates to:
  /// **'左声道'**
  String get haasSideLeft;

  /// No description provided for @fxCatSpatial.
  ///
  /// In zh, this message translates to:
  /// **'空间效果'**
  String get fxCatSpatial;

  /// No description provided for @fxCatStereoOnly.
  ///
  /// In zh, this message translates to:
  /// **'立体声专用'**
  String get fxCatStereoOnly;

  /// No description provided for @fxCatLate.
  ///
  /// In zh, this message translates to:
  /// **'激励与输出'**
  String get fxCatLate;

  /// No description provided for @spatialTitle.
  ///
  /// In zh, this message translates to:
  /// **'空间音效'**
  String get spatialTitle;

  /// No description provided for @spatialHint.
  ///
  /// In zh, this message translates to:
  /// **'参数化 HRTF + 早期反射的虚拟声场；支持用户导入 HRIR、5.1.2 顶置声道、头部跟随与 3D 环绕。晚期混响仍由混响卡独立承担。'**
  String get spatialHint;

  /// No description provided for @spatialStyle.
  ///
  /// In zh, this message translates to:
  /// **'风格'**
  String get spatialStyle;

  /// No description provided for @spatialStyleInfo.
  ///
  /// In zh, this message translates to:
  /// **'精选空间声学预设：一键应用预置的房间反射、扬声器张角与人声对白聚焦参数。'**
  String get spatialStyleInfo;

  /// No description provided for @spatialStyleCinema.
  ///
  /// In zh, this message translates to:
  /// **'影院'**
  String get spatialStyleCinema;

  /// No description provided for @spatialStyleImaging.
  ///
  /// In zh, this message translates to:
  /// **'定位'**
  String get spatialStyleImaging;

  /// No description provided for @spatialStyleNeutral.
  ///
  /// In zh, this message translates to:
  /// **'中性'**
  String get spatialStyleNeutral;

  /// No description provided for @spatialStyleCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义'**
  String get spatialStyleCustom;

  /// No description provided for @spatialRoom.
  ///
  /// In zh, this message translates to:
  /// **'房间'**
  String get spatialRoom;

  /// No description provided for @spatialWidth.
  ///
  /// In zh, this message translates to:
  /// **'张角'**
  String get spatialWidth;

  /// No description provided for @spatialCenter.
  ///
  /// In zh, this message translates to:
  /// **'中置'**
  String get spatialCenter;

  /// No description provided for @spatialOutGain.
  ///
  /// In zh, this message translates to:
  /// **'输出'**
  String get spatialOutGain;

  /// No description provided for @spatialAutoGain.
  ///
  /// In zh, this message translates to:
  /// **'自动增益'**
  String get spatialAutoGain;

  /// No description provided for @spatialMix.
  ///
  /// In zh, this message translates to:
  /// **'空间化比例'**
  String get spatialMix;

  /// No description provided for @spatialMixInfo.
  ///
  /// In zh, this message translates to:
  /// **'干声与空间声的混合比例。0% 等同旁路，100% 为完整虚拟声场'**
  String get spatialMixInfo;

  /// No description provided for @spatialElevation.
  ///
  /// In zh, this message translates to:
  /// **'高度'**
  String get spatialElevation;

  /// No description provided for @spatialElevationInfo.
  ///
  /// In zh, this message translates to:
  /// **'全局高度线索：叠加到各虚拟源（含 5.1.2 的 TFL/TFR）并调整耳廓仰角提示。'**
  String get spatialElevationInfo;

  /// No description provided for @spatialBinaural.
  ///
  /// In zh, this message translates to:
  /// **'多声道虚拟环绕'**
  String get spatialBinaural;

  /// No description provided for @spatialBinauralInfo.
  ///
  /// In zh, this message translates to:
  /// **'耳机输出目标下，把 4/5.1/6.1/7.1/5.1.2 全部声道渲染为双耳立体声（FL/FR 输出；LFE 低通混入；其余声道不单独输出），并接管设置页的「声道模式」。扬声器输出目标下本开关不生效，保持物理多声道输出。'**
  String get spatialBinauralInfo;

  /// No description provided for @spatialOutput.
  ///
  /// In zh, this message translates to:
  /// **'输出目标'**
  String get spatialOutput;

  /// No description provided for @spatialOutputInfo.
  ///
  /// In zh, this message translates to:
  /// **'引擎按此目标选择渲染路径。耳机：允许多声道双耳虚拟环绕；扬声器：保持物理多声道输出并忽略双耳开关；自动：沿用旧行为（不改变现有路由）。'**
  String get spatialOutputInfo;

  /// No description provided for @spatialOutputAuto.
  ///
  /// In zh, this message translates to:
  /// **'自动'**
  String get spatialOutputAuto;

  /// No description provided for @spatialOutputHeadphones.
  ///
  /// In zh, this message translates to:
  /// **'耳机'**
  String get spatialOutputHeadphones;

  /// No description provided for @spatialOutputSpeakers.
  ///
  /// In zh, this message translates to:
  /// **'扬声器'**
  String get spatialOutputSpeakers;

  /// No description provided for @spatialBinauralUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'多声道虚拟环绕仅在输出目标为耳机、且工作声道 ≥ 4 时可用；扬声器目标下由物理多声道输出。'**
  String get spatialBinauralUnavailable;

  /// No description provided for @spatialHintBinauralAll.
  ///
  /// In zh, this message translates to:
  /// **'双耳渲染：全部输入声道经 HRTF/房间混成 FL/FR 双耳输出（LFE 低通混入）。'**
  String get spatialHintBinauralAll;

  /// No description provided for @spatialHintMatrixPath.
  ///
  /// In zh, this message translates to:
  /// **'矩阵路径：先折叠为立体声；耳机目标下本卡作用于折叠后的 L/R，扬声器目标下虚拟器被跳过以保持物理多声道。'**
  String get spatialHintMatrixPath;

  /// No description provided for @spatialMotion.
  ///
  /// In zh, this message translates to:
  /// **'声像运动'**
  String get spatialMotion;

  /// No description provided for @spatialMotionInfo.
  ///
  /// In zh, this message translates to:
  /// **'无=固定正前方；头部跟随=按头部朝向/跟踪器旋转声场；3D 环绕=引擎按速度自动旋转声像。'**
  String get spatialMotionInfo;

  /// No description provided for @spatialMotionNone.
  ///
  /// In zh, this message translates to:
  /// **'无'**
  String get spatialMotionNone;

  /// No description provided for @spatialMotionHead.
  ///
  /// In zh, this message translates to:
  /// **'头部跟随'**
  String get spatialMotionHead;

  /// No description provided for @spatialMotionOrbit.
  ///
  /// In zh, this message translates to:
  /// **'3D 环绕'**
  String get spatialMotionOrbit;

  /// No description provided for @spatialMotionNoneInfo.
  ///
  /// In zh, this message translates to:
  /// **'声像固定正前方，不随头部或时间变化。'**
  String get spatialMotionNoneInfo;

  /// No description provided for @spatialMotionSpeed.
  ///
  /// In zh, this message translates to:
  /// **'旋转速度'**
  String get spatialMotionSpeed;

  /// No description provided for @spatialMotionSpeedInfo.
  ///
  /// In zh, this message translates to:
  /// **'3D 环绕角速度（°/s）；0 为静止，负值反向旋转（逆时针）。'**
  String get spatialMotionSpeedInfo;

  /// No description provided for @spatialMotionDirection.
  ///
  /// In zh, this message translates to:
  /// **'旋转方向'**
  String get spatialMotionDirection;

  /// No description provided for @spatialMotionCw.
  ///
  /// In zh, this message translates to:
  /// **'顺时针'**
  String get spatialMotionCw;

  /// No description provided for @spatialMotionCcw.
  ///
  /// In zh, this message translates to:
  /// **'逆时针'**
  String get spatialMotionCcw;

  /// No description provided for @spatialMotionOrbitInfo.
  ///
  /// In zh, this message translates to:
  /// **'引擎在方位旋转的同时叠加 ±18° 仰角摆动，形成立体环绕（不依赖外部跟踪器）。'**
  String get spatialMotionOrbitInfo;

  /// No description provided for @spatialHeadTrack.
  ///
  /// In zh, this message translates to:
  /// **'自动跟随'**
  String get spatialHeadTrack;

  /// No description provided for @spatialHeadTrackInfo.
  ///
  /// In zh, this message translates to:
  /// **'开启后接收 OpenTrack UDP 姿态（端口可在输入框修改；只监听本机回环地址，OpenTrack 须与本程序在同一台机器上运行）；无数据时保持 0°。关闭时使用手动角度。'**
  String get spatialHeadTrackInfo;

  /// No description provided for @spatialHeadAzim.
  ///
  /// In zh, this message translates to:
  /// **'水平朝向'**
  String get spatialHeadAzim;

  /// No description provided for @spatialHeadAzimInfo.
  ///
  /// In zh, this message translates to:
  /// **'手动水平角；自动跟随时由外部数据覆盖。'**
  String get spatialHeadAzimInfo;

  /// No description provided for @spatialHeadPitch.
  ///
  /// In zh, this message translates to:
  /// **'垂直朝向'**
  String get spatialHeadPitch;

  /// No description provided for @spatialHeadPitchInfo.
  ///
  /// In zh, this message translates to:
  /// **'手动垂直角（第二自由度）；自动跟随时由外部数据覆盖。'**
  String get spatialHeadPitchInfo;

  /// No description provided for @spatialHeadPort.
  ///
  /// In zh, this message translates to:
  /// **'端口'**
  String get spatialHeadPort;

  /// No description provided for @spatialHeadNoData.
  ///
  /// In zh, this message translates to:
  /// **'自动跟随时若端口无数据，头部保持 0°；滑块不可手动修改。'**
  String get spatialHeadNoData;

  /// No description provided for @spatialHeadRoll.
  ///
  /// In zh, this message translates to:
  /// **'头部侧倾'**
  String get spatialHeadRoll;

  /// No description provided for @spatialHeadRollInfo.
  ///
  /// In zh, this message translates to:
  /// **'头部侧倾角；近似为双耳增益倾斜，OpenTrack 6DoF 数据会覆盖。'**
  String get spatialHeadRollInfo;

  /// OpenTrack 端口输入非法（非整数或越界）时的提示（APP-21）
  ///
  /// In zh, this message translates to:
  /// **'端口须为 1–65535 的整数'**
  String get spatialHeadPortInvalid;

  /// No description provided for @spatialHeadRecenter.
  ///
  /// In zh, this message translates to:
  /// **'头部回中'**
  String get spatialHeadRecenter;

  /// No description provided for @spatialDistance.
  ///
  /// In zh, this message translates to:
  /// **'源距离'**
  String get spatialDistance;

  /// No description provided for @spatialDistanceInfo.
  ///
  /// In zh, this message translates to:
  /// **'虚拟声源距离/空气吸收：0% 保持旧行为；增大时直达声衰减、高频随距离变暗。'**
  String get spatialDistanceInfo;

  /// No description provided for @spatialLateSend.
  ///
  /// In zh, this message translates to:
  /// **'空间混响送量'**
  String get spatialLateSend;

  /// No description provided for @spatialLateSendInfo.
  ///
  /// In zh, this message translates to:
  /// **'空间组件自带的双耳晚期混响送量（独立于混响卡）；0% 关闭。用于补齐耳机声场的外化感与尾韵。'**
  String get spatialLateSendInfo;

  /// No description provided for @spatialHrtfTitle.
  ///
  /// In zh, this message translates to:
  /// **'用户 HRIR'**
  String get spatialHrtfTitle;

  /// No description provided for @spatialHrtfImportTitle.
  ///
  /// In zh, this message translates to:
  /// **'选择 HRIR 目录（含 manifest.json）'**
  String get spatialHrtfImportTitle;

  /// No description provided for @spatialHrtfImport.
  ///
  /// In zh, this message translates to:
  /// **'导入 HRIR'**
  String get spatialHrtfImport;

  /// No description provided for @spatialHrtfClear.
  ///
  /// In zh, this message translates to:
  /// **'移除'**
  String get spatialHrtfClear;

  /// No description provided for @spatialHrtfHint.
  ///
  /// In zh, this message translates to:
  /// **'选择包含 manifest.json 与方向 WAV 的目录；仓库不内置任何第三方 HRIR。'**
  String get spatialHrtfHint;

  /// No description provided for @spatialHrtfLoaded.
  ///
  /// In zh, this message translates to:
  /// **'{name} · {count} 个方向 · {taps} taps'**
  String spatialHrtfLoaded(String name, int count, int taps);

  /// HRIR 导入在非本地引擎模式（System APO）下不可用时的原因
  ///
  /// In zh, this message translates to:
  /// **'HRIR 导入仅支持本地引擎模式（System APO 请切回本地引擎）'**
  String get spatialHrtfLocalOnly;

  /// HRIR 数据的数组长度与方向数/taps 不符，被拒收；detail 为机器可读的原因
  ///
  /// In zh, this message translates to:
  /// **'HRIR 数据形状不符，已拒收：{detail}'**
  String spatialHrtfShapeError(String detail);

  /// HRIR 导入错误：dirMissing
  ///
  /// In zh, this message translates to:
  /// **'目录不存在'**
  String get hrtfErrDirMissing;

  /// HRIR 导入错误：manifestMissing
  ///
  /// In zh, this message translates to:
  /// **'缺少 manifest.json'**
  String get hrtfErrManifestMissing;

  /// HRIR 导入错误：manifestReadFailed
  ///
  /// In zh, this message translates to:
  /// **'manifest.json 读取失败: {detail}'**
  String hrtfErrManifestReadFailed(String detail);

  /// HRIR 导入错误：manifestTooLarge
  ///
  /// In zh, this message translates to:
  /// **'manifest.json 过大（{size} B > {max} B）'**
  String hrtfErrManifestTooLarge(String size, String max);

  /// HRIR 导入错误：manifestNotObject
  ///
  /// In zh, this message translates to:
  /// **'manifest.json 必须是对象'**
  String get hrtfErrManifestNotObject;

  /// HRIR 导入错误：manifestParseFailed
  ///
  /// In zh, this message translates to:
  /// **'manifest.json 解析失败: {detail}'**
  String hrtfErrManifestParseFailed(String detail);

  /// HRIR 导入错误：versionUnsupported
  ///
  /// In zh, this message translates to:
  /// **'manifest.version 必须为 1'**
  String get hrtfErrVersionUnsupported;

  /// HRIR 导入错误：directionsEmpty
  ///
  /// In zh, this message translates to:
  /// **'directions 不能为空'**
  String get hrtfErrDirectionsEmpty;

  /// HRIR 导入错误：directionsTooMany
  ///
  /// In zh, this message translates to:
  /// **'方向数 {count} 超过上限 {max}'**
  String hrtfErrDirectionsTooMany(String count, String max);

  /// HRIR 导入错误：directionNotObject
  ///
  /// In zh, this message translates to:
  /// **'directions[{index}] 不是对象'**
  String hrtfErrDirectionNotObject(String index);

  /// HRIR 导入错误：directionAngleType
  ///
  /// In zh, this message translates to:
  /// **'directions[{index}].az/el 必须是数字'**
  String hrtfErrDirectionAngleType(String index);

  /// HRIR 导入错误：directionAngleRange
  ///
  /// In zh, this message translates to:
  /// **'directions[{index}] 角度越界'**
  String hrtfErrDirectionAngleRange(String index);

  /// HRIR 导入错误：directionFileChannels
  ///
  /// In zh, this message translates to:
  /// **'directions[{index}].file 必须是双声道 WAV（L/R），当前 {channels}ch'**
  String hrtfErrDirectionFileChannels(String index, String channels);

  /// HRIR 导入错误：directionPairMissing
  ///
  /// In zh, this message translates to:
  /// **'directions[{index}] 需要 file 或 left+right'**
  String hrtfErrDirectionPairMissing(String index);

  /// HRIR 导入错误：directionPairRateMismatch
  ///
  /// In zh, this message translates to:
  /// **'directions[{index}] L/R 采样率不一致'**
  String hrtfErrDirectionPairRateMismatch(String index);

  /// HRIR 导入错误：sampleRateMismatch
  ///
  /// In zh, this message translates to:
  /// **'各方向 WAV 采样率必须一致（{a} vs {b}）'**
  String hrtfErrSampleRateMismatch(String a, String b);

  /// HRIR 导入错误：tapsInvalid
  ///
  /// In zh, this message translates to:
  /// **'taps 非法'**
  String get hrtfErrTapsInvalid;

  /// HRIR 导入错误：tapsTooLarge
  ///
  /// In zh, this message translates to:
  /// **'taps 必须 ≤ {max}'**
  String hrtfErrTapsTooLarge(String max);

  /// HRIR 导入错误：fileTooShort
  ///
  /// In zh, this message translates to:
  /// **'HRIR 文件过短'**
  String get hrtfErrFileTooShort;

  /// HRIR 导入错误：fileMagicMismatch
  ///
  /// In zh, this message translates to:
  /// **'HRIR 文件 magic 不匹配'**
  String get hrtfErrFileMagicMismatch;

  /// HRIR 导入错误：fileVersionUnsupported
  ///
  /// In zh, this message translates to:
  /// **'HRIR 文件版本不支持'**
  String get hrtfErrFileVersionUnsupported;

  /// HRIR 导入错误：fileDirectionsInvalid
  ///
  /// In zh, this message translates to:
  /// **'HRIR 方向数非法'**
  String get hrtfErrFileDirectionsInvalid;

  /// HRIR 导入错误：fileTapsInvalid
  ///
  /// In zh, this message translates to:
  /// **'HRIR taps 非法'**
  String get hrtfErrFileTapsInvalid;

  /// HRIR 导入错误：fileTruncated
  ///
  /// In zh, this message translates to:
  /// **'HRIR 文件数据不完整'**
  String get hrtfErrFileTruncated;

  /// HRIR 导入错误：fileTooLarge
  ///
  /// In zh, this message translates to:
  /// **'HRIR 文件过大'**
  String get hrtfErrFileTooLarge;

  /// HRIR 导入错误：fileSampleRateInvalid
  ///
  /// In zh, this message translates to:
  /// **'HRIR 采样率非法'**
  String get hrtfErrFileSampleRateInvalid;

  /// HRIR 导入错误：fileNonFinite
  ///
  /// In zh, this message translates to:
  /// **'HRIR 文件含非有限值'**
  String get hrtfErrFileNonFinite;

  /// HRIR 导入错误：fileAngleRange
  ///
  /// In zh, this message translates to:
  /// **'HRIR 方向角度越界'**
  String get hrtfErrFileAngleRange;

  /// HRIR 导入错误：pathOutsidePackage
  ///
  /// In zh, this message translates to:
  /// **'文件路径必须位于 HRIR 包内: {path}'**
  String hrtfErrPathOutsidePackage(String path);

  /// HRIR 导入错误：pathEscapesDir
  ///
  /// In zh, this message translates to:
  /// **'文件路径越出 HRIR 目录: {path}'**
  String hrtfErrPathEscapesDir(String path);

  /// HRIR 导入错误：wavMissing
  ///
  /// In zh, this message translates to:
  /// **'WAV 不存在: {path}'**
  String hrtfErrWavMissing(String path);

  /// HRIR 导入错误：wavUnreadable
  ///
  /// In zh, this message translates to:
  /// **'WAV 不可访问: {path} ({detail})'**
  String hrtfErrWavUnreadable(String path, String detail);

  /// HRIR 导入错误：wavTooLarge
  ///
  /// In zh, this message translates to:
  /// **'WAV 过大（{size}B > {max}B）: {path}'**
  String hrtfErrWavTooLarge(String size, String max, String path);

  /// HRIR 导入错误：wavTooShort
  ///
  /// In zh, this message translates to:
  /// **'WAV 过短: {path}'**
  String hrtfErrWavTooShort(String path);

  /// HRIR 导入错误：notWav
  ///
  /// In zh, this message translates to:
  /// **'不是 WAV: {path}'**
  String hrtfErrNotWav(String path);

  /// HRIR 导入错误：wavMissingChunks
  ///
  /// In zh, this message translates to:
  /// **'WAV 缺少 fmt/data: {path}'**
  String hrtfErrWavMissingChunks(String path);

  /// HRIR 导入错误：wavChannelsUnsupported
  ///
  /// In zh, this message translates to:
  /// **'只支持单/双声道 WAV: {path}'**
  String hrtfErrWavChannelsUnsupported(String path);

  /// HRIR 导入错误：wavFormatUnsupported
  ///
  /// In zh, this message translates to:
  /// **'只支持 PCM/float WAV: {path}'**
  String hrtfErrWavFormatUnsupported(String path);

  /// HRIR 导入错误：wavSampleRateInvalid
  ///
  /// In zh, this message translates to:
  /// **'WAV 采样率非法（{rate}，需 8000–192000）: {path}'**
  String hrtfErrWavSampleRateInvalid(String rate, String path);

  /// HRIR 导入错误：wavBitDepthInvalid
  ///
  /// In zh, this message translates to:
  /// **'WAV 位深非法'**
  String get hrtfErrWavBitDepthInvalid;

  /// HRIR 导入错误：wavNoFrames
  ///
  /// In zh, this message translates to:
  /// **'WAV 无完整采样帧: {path}'**
  String hrtfErrWavNoFrames(String path);

  /// HRIR 导入错误：wavNonFinite
  ///
  /// In zh, this message translates to:
  /// **'WAV 含非有限采样（NaN/Inf）: {path}'**
  String hrtfErrWavNonFinite(String path);

  /// HRIR 导入错误：floatWavBitsUnsupported
  ///
  /// In zh, this message translates to:
  /// **'float WAV 仅支持 32/64 位'**
  String get hrtfErrFloatWavBitsUnsupported;

  /// HRIR 导入错误：pcmBitsUnsupported
  ///
  /// In zh, this message translates to:
  /// **'不支持 {bits} 位 PCM'**
  String hrtfErrPcmBitsUnsupported(String bits);

  /// HRIR 导入引擎回执超时
  ///
  /// In zh, this message translates to:
  /// **'HRIR 导入超时：引擎未回执'**
  String get hrtfErrImportTimeout;

  /// HRIR profile 保存失败
  ///
  /// In zh, this message translates to:
  /// **'保存 HRIR profile 失败: {detail}'**
  String hrtfErrSaveFailed(String detail);

  /// HRIR profile 恢复失败
  ///
  /// In zh, this message translates to:
  /// **'恢复 HRIR profile 失败: {detail}'**
  String hrtfErrRestoreFailed(String detail);

  /// HRIR profile 文件删除失败
  ///
  /// In zh, this message translates to:
  /// **'HRIR profile 文件删除失败（重启后可能被恢复）：{detail}'**
  String hrtfErrDeleteFailed(String detail);

  /// No description provided for @spatialHrtfError.
  ///
  /// In zh, this message translates to:
  /// **'HRIR 错误'**
  String get spatialHrtfError;

  /// No description provided for @spatialHrtfUse.
  ///
  /// In zh, this message translates to:
  /// **'使用导入 HRIR'**
  String get spatialHrtfUse;

  /// No description provided for @spatialHrtfUseInfo.
  ///
  /// In zh, this message translates to:
  /// **'开启时用导入 HRIR 替换参数化 HRTF；无 profile 时自动回退。'**
  String get spatialHrtfUseInfo;

  /// No description provided for @src51Fold.
  ///
  /// In zh, this message translates to:
  /// **'混缩'**
  String get src51Fold;

  /// No description provided for @src51Pass.
  ///
  /// In zh, this message translates to:
  /// **'直通'**
  String get src51Pass;

  /// No description provided for @src51Hint.
  ///
  /// In zh, this message translates to:
  /// **'多声道文件：混缩 = 送进引擎处理；直通 = 绕过引擎原样播放。输出设备声道不够时自动混缩。'**
  String get src51Hint;

  /// No description provided for @bassmonoFreq.
  ///
  /// In zh, this message translates to:
  /// **'低音单声道分频'**
  String get bassmonoFreq;

  /// No description provided for @stArbmag.
  ///
  /// In zh, this message translates to:
  /// **'任意响应 EQ'**
  String get stArbmag;

  /// No description provided for @stScript.
  ///
  /// In zh, this message translates to:
  /// **'脚本'**
  String get stScript;

  /// No description provided for @chainTitle.
  ///
  /// In zh, this message translates to:
  /// **'处理链'**
  String get chainTitle;

  /// No description provided for @chainOrderTitle.
  ///
  /// In zh, this message translates to:
  /// **'处理顺序'**
  String get chainOrderTitle;

  /// No description provided for @chainOrderHint.
  ///
  /// In zh, this message translates to:
  /// **'拖拽调整信号处理先后（自上而下）；改动后点\"应用\"。支持独立旁路/启用单节点；右侧显示每节点实时双声道电平。'**
  String get chainOrderHint;

  /// No description provided for @chainOrderMcHint.
  ///
  /// In zh, this message translates to:
  /// **'离散多声道模式下处理顺序由引擎固定，当前仅支持节点旁路/启用；右侧显示实时电平。'**
  String get chainOrderMcHint;

  /// No description provided for @chainReset.
  ///
  /// In zh, this message translates to:
  /// **'恢复默认'**
  String get chainReset;

  /// No description provided for @chainReserved.
  ///
  /// In zh, this message translates to:
  /// **'预留'**
  String get chainReserved;

  /// No description provided for @chainGrpInput.
  ///
  /// In zh, this message translates to:
  /// **'输入整形'**
  String get chainGrpInput;

  /// No description provided for @chainGrpTone.
  ///
  /// In zh, this message translates to:
  /// **'音色与动态'**
  String get chainGrpTone;

  /// No description provided for @chainGrpEqScript.
  ///
  /// In zh, this message translates to:
  /// **'均衡与脚本'**
  String get chainGrpEqScript;

  /// No description provided for @chainGrpSound.
  ///
  /// In zh, this message translates to:
  /// **'声场'**
  String get chainGrpSound;

  /// No description provided for @chainGrpSpatial.
  ///
  /// In zh, this message translates to:
  /// **'空间'**
  String get chainGrpSpatial;

  /// No description provided for @chainGrpOut.
  ///
  /// In zh, this message translates to:
  /// **'输出段'**
  String get chainGrpOut;

  /// No description provided for @lpManual.
  ///
  /// In zh, this message translates to:
  /// **'参考手册'**
  String get lpManual;

  /// No description provided for @exciterMode.
  ///
  /// In zh, this message translates to:
  /// **'模式'**
  String get exciterMode;

  /// No description provided for @exciterModeTooltip.
  ///
  /// In zh, this message translates to:
  /// **'通过非线性传递函数产生高频泛音与丰富谐波，补偿高频衰减，重塑空气感与通透细节。'**
  String get exciterModeTooltip;

  /// No description provided for @exciterAmountInfo.
  ///
  /// In zh, this message translates to:
  /// **'控制注入的高频谐波与原信号的混合比例。适度提升可显著增加声音光泽度，过高可能产生毛刺感。'**
  String get exciterAmountInfo;

  /// No description provided for @eqModeLabel.
  ///
  /// In zh, this message translates to:
  /// **'模式'**
  String get eqModeLabel;

  /// No description provided for @eqModeTooltip.
  ///
  /// In zh, this message translates to:
  /// **'频段模式切换。在频谱画布中上下拖动节点调整增益，双击复位为 0dB，右侧调节选定频点的 Q 值锐度。'**
  String get eqModeTooltip;

  /// No description provided for @haasSideTooltip.
  ///
  /// In zh, this message translates to:
  /// **'Haas 效应差分环绕：将单侧声道延迟 0~25ms，利用双耳到达时间差在耳机中营造自然脱箱的环绕包围感。'**
  String get haasSideTooltip;

  /// No description provided for @inputGate.
  ///
  /// In zh, this message translates to:
  /// **'输入门控'**
  String get inputGate;

  /// No description provided for @inputGain.
  ///
  /// In zh, this message translates to:
  /// **'总输入增益'**
  String get inputGain;

  /// No description provided for @channelBalanceHint.
  ///
  /// In zh, this message translates to:
  /// **'每个声道单独控制，默认100%。最终每个声道音量 = 总输入增益 × 该声道控制。'**
  String get channelBalanceHint;

  /// No description provided for @channelLeft.
  ///
  /// In zh, this message translates to:
  /// **'左声道 (L)'**
  String get channelLeft;

  /// No description provided for @channelRight.
  ///
  /// In zh, this message translates to:
  /// **'右声道 (R)'**
  String get channelRight;

  /// No description provided for @inputStageIn.
  ///
  /// In zh, this message translates to:
  /// **'DSP输入'**
  String get inputStageIn;

  /// No description provided for @inputStageOut.
  ///
  /// In zh, this message translates to:
  /// **'DSP输出'**
  String get inputStageOut;

  /// No description provided for @inputMeterIn.
  ///
  /// In zh, this message translates to:
  /// **'输入'**
  String get inputMeterIn;

  /// No description provided for @inputMeterOut.
  ///
  /// In zh, this message translates to:
  /// **'输出'**
  String get inputMeterOut;

  /// No description provided for @chainStagePreDsp.
  ///
  /// In zh, this message translates to:
  /// **'DSP 前置'**
  String get chainStagePreDsp;

  /// No description provided for @chainStagePreVendor.
  ///
  /// In zh, this message translates to:
  /// **'DSP 主音效链前置'**
  String get chainStagePreVendor;

  /// No description provided for @chainStagePostVendor.
  ///
  /// In zh, this message translates to:
  /// **'DSP 主音效链后置'**
  String get chainStagePostVendor;

  /// No description provided for @chainStagePostReverb.
  ///
  /// In zh, this message translates to:
  /// **'混响后置'**
  String get chainStagePostReverb;

  /// No description provided for @chainStagePostLimiter.
  ///
  /// In zh, this message translates to:
  /// **'限幅后置'**
  String get chainStagePostLimiter;

  /// No description provided for @chainSlotActive.
  ///
  /// In zh, this message translates to:
  /// **'插槽 {n}：{name} ({fmt})'**
  String chainSlotActive(int n, String name, String fmt);

  /// No description provided for @chainSlotEmpty.
  ///
  /// In zh, this message translates to:
  /// **'插槽 {n}：未挂载插件'**
  String chainSlotEmpty(int n);

  /// No description provided for @chainSlotBypassed.
  ///
  /// In zh, this message translates to:
  /// **'已旁路 (直通)'**
  String get chainSlotBypassed;

  /// No description provided for @chainSlotProcessing.
  ///
  /// In zh, this message translates to:
  /// **'正在处理'**
  String get chainSlotProcessing;

  /// No description provided for @chainSlotRemoteFailed.
  ///
  /// In zh, this message translates to:
  /// **'插件宿主已断开（已旁路）'**
  String get chainSlotRemoteFailed;

  /// No description provided for @chainPdcLabel.
  ///
  /// In zh, this message translates to:
  /// **'延迟补偿 (PDC)'**
  String get chainPdcLabel;

  /// No description provided for @chainPdcBridgeUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'桥/APO 模式下 PDC 同步不可用（仅进程内链路生效）'**
  String get chainPdcBridgeUnsupported;

  /// No description provided for @chainSlotStatusLine.
  ///
  /// In zh, this message translates to:
  /// **'状态：{a} • 延迟：{b} 采样'**
  String chainSlotStatusLine(String a, int b);

  /// No description provided for @chainSlotHint.
  ///
  /// In zh, this message translates to:
  /// **'可在“插件”页面选择效果器加载至本插槽'**
  String get chainSlotHint;

  /// No description provided for @chainOpenGui.
  ///
  /// In zh, this message translates to:
  /// **'打开原生界面 (GUI)'**
  String get chainOpenGui;

  /// No description provided for @chainBypassed.
  ///
  /// In zh, this message translates to:
  /// **'已旁路'**
  String get chainBypassed;

  /// No description provided for @lpChars.
  ///
  /// In zh, this message translates to:
  /// **'{n} 字符'**
  String lpChars(int n);

  /// No description provided for @lpReady.
  ///
  /// In zh, this message translates to:
  /// **'就绪'**
  String get lpReady;

  /// No description provided for @lpIssues.
  ///
  /// In zh, this message translates to:
  /// **'{n}'**
  String lpIssues(int n);

  /// No description provided for @lpIssueAt.
  ///
  /// In zh, this message translates to:
  /// **'第 {line} 行：{msg}'**
  String lpIssueAt(int line, String msg);

  /// No description provided for @lpAddDir.
  ///
  /// In zh, this message translates to:
  /// **'添加外部目录'**
  String get lpAddDir;

  /// No description provided for @convIrTitle.
  ///
  /// In zh, this message translates to:
  /// **'脉冲响应 (IR)'**
  String get convIrTitle;

  /// No description provided for @convFramesLine.
  ///
  /// In zh, this message translates to:
  /// **'{frames} 帧 · {dur} · {ch}ch · 峰值 {peak} dBFS · 源 {rate}Hz'**
  String convFramesLine(int frames, String dur, int ch, String peak, int rate);

  /// No description provided for @ddcFilterTitle.
  ///
  /// In zh, this message translates to:
  /// **'VDC 滤波器'**
  String get ddcFilterTitle;

  /// No description provided for @stBand0.
  ///
  /// In zh, this message translates to:
  /// **'低频段'**
  String get stBand0;

  /// No description provided for @stBand1.
  ///
  /// In zh, this message translates to:
  /// **'中低频'**
  String get stBand1;

  /// No description provided for @stBand2.
  ///
  /// In zh, this message translates to:
  /// **'中频'**
  String get stBand2;

  /// No description provided for @stBand3.
  ///
  /// In zh, this message translates to:
  /// **'中高频'**
  String get stBand3;

  /// No description provided for @stBand4.
  ///
  /// In zh, this message translates to:
  /// **'高频'**
  String get stBand4;

  /// No description provided for @stBandHint.
  ///
  /// In zh, this message translates to:
  /// **'分带微调：各频带基础扩展量将与上方总主控滑块进行动态乘数联动'**
  String get stBandHint;

  /// No description provided for @presetFactoryTitle.
  ///
  /// In zh, this message translates to:
  /// **'出厂经典调音预设'**
  String get presetFactoryTitle;

  /// No description provided for @presetUserTitle.
  ///
  /// In zh, this message translates to:
  /// **'我的自定义预设'**
  String get presetUserTitle;

  /// No description provided for @presetUserEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无用户自定义预设 — 调好参数后在下方保存'**
  String get presetUserEmpty;

  /// No description provided for @presetLoadedFactory.
  ///
  /// In zh, this message translates to:
  /// **'已载入出厂预设: {name}'**
  String presetLoadedFactory(String name);

  /// No description provided for @presetLoadedUser.
  ///
  /// In zh, this message translates to:
  /// **'已载入自定义预设: {name}'**
  String presetLoadedUser(String name);

  /// No description provided for @presetSaveHint.
  ///
  /// In zh, this message translates to:
  /// **'输入预设名称保存当前状态为用户预设'**
  String get presetSaveHint;

  /// No description provided for @sliderResetTip.
  ///
  /// In zh, this message translates to:
  /// **'点击重置默认值'**
  String get sliderResetTip;

  /// No description provided for @plugAddDirTitle.
  ///
  /// In zh, this message translates to:
  /// **'添加插件检索目录'**
  String get plugAddDirTitle;

  /// No description provided for @plugAddDirPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或粘贴包含 64 位 VST3 / CLAP 效果器的完整文件夹路径：'**
  String get plugAddDirPrompt;

  /// No description provided for @plugAddScan.
  ///
  /// In zh, this message translates to:
  /// **'添加并扫描'**
  String get plugAddScan;

  /// No description provided for @plugTitle.
  ///
  /// In zh, this message translates to:
  /// **'插件中心'**
  String get plugTitle;

  /// R4：非 Windows 平台插件宿主不可用时的占位提示
  ///
  /// In zh, this message translates to:
  /// **'插件功能在当前平台不可用'**
  String get plugUnsupported;

  /// No description provided for @plugLibTitle.
  ///
  /// In zh, this message translates to:
  /// **'第三方效果器库'**
  String get plugLibTitle;

  /// 深扫勾选：会加载每个插件 DLL 以读取精确元数据，明显更慢
  ///
  /// In zh, this message translates to:
  /// **'深度遍历'**
  String get plugDeepScan;

  /// No description provided for @plugScan.
  ///
  /// In zh, this message translates to:
  /// **'扫描'**
  String get plugScan;

  /// No description provided for @plugScanning.
  ///
  /// In zh, this message translates to:
  /// **'正在扫描...'**
  String get plugScanning;

  /// No description provided for @plugScanPreparing.
  ///
  /// In zh, this message translates to:
  /// **'正在枚举插件目录…'**
  String get plugScanPreparing;

  /// No description provided for @plugScanProgressCount.
  ///
  /// In zh, this message translates to:
  /// **'已扫描 {done}/{total} · 发现 {found} 个插件'**
  String plugScanProgressCount(int done, int total, int found);

  /// No description provided for @plugScanNoVerify.
  ///
  /// In zh, this message translates to:
  /// **'快扫不加载插件：仅读取文件元数据，插件在挂载时才验证'**
  String get plugScanNoVerify;

  /// No description provided for @plugOpenFolder.
  ///
  /// In zh, this message translates to:
  /// **'打开 VST3 标准目录'**
  String get plugOpenFolder;

  /// No description provided for @plugSearchHint.
  ///
  /// In zh, this message translates to:
  /// **'搜索插件名称、厂商或路径...'**
  String get plugSearchHint;

  /// No description provided for @plugSlot.
  ///
  /// In zh, this message translates to:
  /// **'插槽 {n} (Slot {n})'**
  String plugSlot(int n);

  /// No description provided for @plugBypassed.
  ///
  /// In zh, this message translates to:
  /// **'旁路'**
  String get plugBypassed;

  /// No description provided for @plugCustomTitle.
  ///
  /// In zh, this message translates to:
  /// **'插件扫描目录'**
  String get plugCustomTitle;

  /// No description provided for @plugCustomHint.
  ///
  /// In zh, this message translates to:
  /// **'勾选需要扫描的目录（平台标准目录已自动预置；内置目录不可移除）。扫描只遍历勾选项及其子目录。'**
  String get plugCustomHint;

  /// No description provided for @plugCustomAdd.
  ///
  /// In zh, this message translates to:
  /// **'添加目录'**
  String get plugCustomAdd;

  /// No description provided for @plugCustomEmpty.
  ///
  /// In zh, this message translates to:
  /// **'扫描目录列表为空。点击「添加目录」选择插件所在文件夹。'**
  String get plugCustomEmpty;

  /// No description provided for @plugMountTitle.
  ///
  /// In zh, this message translates to:
  /// **'挂载状态 (插槽 {n})'**
  String plugMountTitle(int n);

  /// No description provided for @plugMountEmpty.
  ///
  /// In zh, this message translates to:
  /// **'插槽 {n} 暂未挂载第三方插件'**
  String plugMountEmpty(int n);

  /// No description provided for @plugMountEmptyHint.
  ///
  /// In zh, this message translates to:
  /// **'请在下方效果器库列表中选择已安装的 VST3 / CLAP / VST2 插件进行加载'**
  String get plugMountEmptyHint;

  /// No description provided for @plugMountedTitleNamed.
  ///
  /// In zh, this message translates to:
  /// **'当前挂载插件 (插槽 {n})：{name}'**
  String plugMountedTitleNamed(int n, String name);

  /// No description provided for @plugEditorTitleNamed.
  ///
  /// In zh, this message translates to:
  /// **'{name}（插槽 {n}）'**
  String plugEditorTitleNamed(int n, String name);

  /// No description provided for @plugApoEditHint.
  ///
  /// In zh, this message translates to:
  /// **'APO 模式下编辑器调音默认关窗才生效，可用右侧动作即时生效：'**
  String get plugApoEditHint;

  /// No description provided for @plugApplyNow.
  ///
  /// In zh, this message translates to:
  /// **'立即应用'**
  String get plugApplyNow;

  /// No description provided for @plugAutoApply.
  ///
  /// In zh, this message translates to:
  /// **'自动应用'**
  String get plugAutoApply;

  /// No description provided for @plugRestoreOpen.
  ///
  /// In zh, this message translates to:
  /// **'恢复到打开时'**
  String get plugRestoreOpen;

  /// No description provided for @plugOpenGuiBtn.
  ///
  /// In zh, this message translates to:
  /// **'打开界面 (GUI)'**
  String get plugOpenGuiBtn;

  /// No description provided for @plugRouteBypassed.
  ///
  /// In zh, this message translates to:
  /// **'旁路'**
  String get plugRouteBypassed;

  /// No description provided for @abSlotA.
  ///
  /// In zh, this message translates to:
  /// **'A 预设'**
  String get abSlotA;

  /// No description provided for @abSlotB.
  ///
  /// In zh, this message translates to:
  /// **'B 预设'**
  String get abSlotB;

  /// No description provided for @abAutoSave.
  ///
  /// In zh, this message translates to:
  /// **'自动保存'**
  String get abAutoSave;

  /// No description provided for @abInheritFrom.
  ///
  /// In zh, this message translates to:
  /// **'继承自 {src}'**
  String abInheritFrom(String src);

  /// No description provided for @abReset.
  ///
  /// In zh, this message translates to:
  /// **'复原（清除当前预设，不影响来源）'**
  String get abReset;

  /// No description provided for @abResetDone.
  ///
  /// In zh, this message translates to:
  /// **'已复原当前预设'**
  String get abResetDone;

  /// No description provided for @plugRouteLocked.
  ///
  /// In zh, this message translates to:
  /// **'已锁定'**
  String get plugRouteLocked;

  /// No description provided for @plugChStereoOnly.
  ///
  /// In zh, this message translates to:
  /// **'VB 模式每通道仅立体声（L/R）进入插件链'**
  String get plugChStereoOnly;

  /// No description provided for @plugLoading.
  ///
  /// In zh, this message translates to:
  /// **'加载中…'**
  String get plugLoading;

  /// No description provided for @vbRouteLoading.
  ///
  /// In zh, this message translates to:
  /// **'加载中 · 直通'**
  String get vbRouteLoading;

  /// No description provided for @vbRouteReleasing.
  ///
  /// In zh, this message translates to:
  /// **'释放中 · 直通'**
  String get vbRouteReleasing;

  /// No description provided for @vbRouteFailed.
  ///
  /// In zh, this message translates to:
  /// **'失败 · 直通'**
  String get vbRouteFailed;

  /// No description provided for @vbRouteNotApplied.
  ///
  /// In zh, this message translates to:
  /// **'未生效 · 直通'**
  String get vbRouteNotApplied;

  /// No description provided for @plugUnloading.
  ///
  /// In zh, this message translates to:
  /// **'卸载中…'**
  String get plugUnloading;

  /// No description provided for @plugUnloadFromSlot.
  ///
  /// In zh, this message translates to:
  /// **'从当前槽卸载'**
  String get plugUnloadFromSlot;

  /// No description provided for @plugLoadToSlot.
  ///
  /// In zh, this message translates to:
  /// **'载入至插槽 {n}'**
  String plugLoadToSlot(int n);

  /// No description provided for @plugLatencyLabel.
  ///
  /// In zh, this message translates to:
  /// **'实测音频延迟'**
  String get plugLatencyLabel;

  /// No description provided for @plugStageLabel.
  ///
  /// In zh, this message translates to:
  /// **'信号处理链插入阶段：'**
  String get plugStageLabel;

  /// No description provided for @plugFilterAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get plugFilterAll;

  /// No description provided for @plugNoPlugins.
  ///
  /// In zh, this message translates to:
  /// **'未检测到已安装的第三方插件'**
  String get plugNoPlugins;

  /// No description provided for @plugNoPluginsHint.
  ///
  /// In zh, this message translates to:
  /// **'请确认插件已放置在系统 VST3 / CLAP 路径，或在上方添加自定义插件目录后重新扫描'**
  String get plugNoPluginsHint;

  /// No description provided for @plugNoMatch.
  ///
  /// In zh, this message translates to:
  /// **'未找到符合当前搜索和过滤条件的插件'**
  String get plugNoMatch;

  /// No description provided for @plugIncompatibleBadge.
  ///
  /// In zh, this message translates to:
  /// **'32 位不兼容'**
  String get plugIncompatibleBadge;

  /// No description provided for @plugIncompatibleHint.
  ///
  /// In zh, this message translates to:
  /// **'该插件为 32 位版本，AuraDSP 是 64 位宿主，无法加载；请安装对应的 64 位版本。'**
  String get plugIncompatibleHint;

  /// No description provided for @plugPlatformIncompatibleBadge.
  ///
  /// In zh, this message translates to:
  /// **'{platform} 平台不兼容'**
  String plugPlatformIncompatibleBadge(String platform);

  /// No description provided for @plugPlatformIncompatibleHint.
  ///
  /// In zh, this message translates to:
  /// **'该插件是 {platform} 平台的二进制，当前 {host} 版本无法加载；请安装对应平台的版本。'**
  String plugPlatformIncompatibleHint(String platform, String host);

  /// No description provided for @plugUnreadableBadge.
  ///
  /// In zh, this message translates to:
  /// **'无法加载'**
  String get plugUnreadableBadge;

  /// No description provided for @plugUnreadableHint.
  ///
  /// In zh, this message translates to:
  /// **'无法识别的二进制格式或文件已损坏。'**
  String get plugUnreadableHint;

  /// No description provided for @plugBundleContains.
  ///
  /// In zh, this message translates to:
  /// **'含 {count} 个'**
  String plugBundleContains(int count);

  /// No description provided for @plugSlotActive.
  ///
  /// In zh, this message translates to:
  /// **'插槽 {n} 活跃中'**
  String plugSlotActive(int n);

  /// No description provided for @plugSlotBypassed.
  ///
  /// In zh, this message translates to:
  /// **'插槽 {n} 旁路'**
  String plugSlotBypassed(int n);

  /// No description provided for @plugUnknownVendor.
  ///
  /// In zh, this message translates to:
  /// **'未知厂商'**
  String get plugUnknownVendor;

  /// No description provided for @plugThirdParty.
  ///
  /// In zh, this message translates to:
  /// **'第三方插件'**
  String get plugThirdParty;

  /// No description provided for @plugSlotPluginLine.
  ///
  /// In zh, this message translates to:
  /// **'{name} • [{stage}]'**
  String plugSlotPluginLine(String name, String stage);

  /// No description provided for @plugSlotNoFx.
  ///
  /// In zh, this message translates to:
  /// **'未挂载效果器'**
  String get plugSlotNoFx;

  /// No description provided for @chainActive.
  ///
  /// In zh, this message translates to:
  /// **'生效中'**
  String get chainActive;

  /// No description provided for @plugPartialBypass.
  ///
  /// In zh, this message translates to:
  /// **'部分旁路'**
  String get plugPartialBypass;

  /// No description provided for @chainBypass.
  ///
  /// In zh, this message translates to:
  /// **'旁路'**
  String get chainBypass;

  /// No description provided for @plugActive.
  ///
  /// In zh, this message translates to:
  /// **'生效'**
  String get plugActive;

  /// No description provided for @lpSaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'保存失败（名称非法或磁盘不可写）'**
  String get lpSaveFailed;

  /// No description provided for @lpFileImportFailed.
  ///
  /// In zh, this message translates to:
  /// **'脚本导入失败：文件无法读取或不是有效文本'**
  String get lpFileImportFailed;

  /// No description provided for @gateStateOpen.
  ///
  /// In zh, this message translates to:
  /// **'开启'**
  String get gateStateOpen;

  /// No description provided for @gateStateHold.
  ///
  /// In zh, this message translates to:
  /// **'保持'**
  String get gateStateHold;

  /// No description provided for @gateStateClosed.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get gateStateClosed;

  /// No description provided for @chainVstTitle.
  ///
  /// In zh, this message translates to:
  /// **'第三方插件挂载顺序'**
  String get chainVstTitle;

  /// No description provided for @chainVstHint.
  ///
  /// In zh, this message translates to:
  /// **'支持多插槽并行挂载；可在下方为每个插件单独设定在全局音频链上的插入阶段与处理先后。'**
  String get chainVstHint;

  /// No description provided for @compTitle.
  ///
  /// In zh, this message translates to:
  /// **'动态压缩器'**
  String get compTitle;

  /// No description provided for @compHint.
  ///
  /// In zh, this message translates to:
  /// **'平抑突发大音量，提亮微弱细节，让听感饱满统一。右侧仪表实时显示压限削减量 (GR)。'**
  String get compHint;

  /// No description provided for @compExpert.
  ///
  /// In zh, this message translates to:
  /// **'Expert / 引擎分析'**
  String get compExpert;

  /// No description provided for @compQuickHint.
  ///
  /// In zh, this message translates to:
  /// **'阈值决定从哪里开始压缩，比率决定压缩强度，Attack/Release 分别决定压缩起效与恢复速度。'**
  String get compQuickHint;

  /// No description provided for @compGranularity.
  ///
  /// In zh, this message translates to:
  /// **'分析颗粒度'**
  String get compGranularity;

  /// No description provided for @compGranularityVeryLow.
  ///
  /// In zh, this message translates to:
  /// **'极低'**
  String get compGranularityVeryLow;

  /// No description provided for @compGranularityLow.
  ///
  /// In zh, this message translates to:
  /// **'低'**
  String get compGranularityLow;

  /// No description provided for @compGranularityMedium.
  ///
  /// In zh, this message translates to:
  /// **'中等'**
  String get compGranularityMedium;

  /// No description provided for @compGranularityHigh.
  ///
  /// In zh, this message translates to:
  /// **'高'**
  String get compGranularityHigh;

  /// No description provided for @compGranularityVeryHigh.
  ///
  /// In zh, this message translates to:
  /// **'极高'**
  String get compGranularityVeryHigh;

  /// No description provided for @compGranularityCoarse.
  ///
  /// In zh, this message translates to:
  /// **'粗略 (低负荷)'**
  String get compGranularityCoarse;

  /// No description provided for @compGranularityNormal.
  ///
  /// In zh, this message translates to:
  /// **'标准 (平衡)'**
  String get compGranularityNormal;

  /// No description provided for @compGranularityFine.
  ///
  /// In zh, this message translates to:
  /// **'精细 (多频带)'**
  String get compGranularityFine;

  /// No description provided for @compGranularityUltraFine.
  ///
  /// In zh, this message translates to:
  /// **'超精细 (窄频带)'**
  String get compGranularityUltraFine;

  /// No description provided for @compGranularityMaximum.
  ///
  /// In zh, this message translates to:
  /// **'最高精度 (最窄频带)'**
  String get compGranularityMaximum;

  /// No description provided for @compTfresolution.
  ///
  /// In zh, this message translates to:
  /// **'时频分辨率'**
  String get compTfresolution;

  /// No description provided for @compTfresZeroLatencyShort.
  ///
  /// In zh, this message translates to:
  /// **'零延迟'**
  String get compTfresZeroLatencyShort;

  /// No description provided for @compTfresTransientShort.
  ///
  /// In zh, this message translates to:
  /// **'瞬态响应'**
  String get compTfresTransientShort;

  /// No description provided for @compTfresBalancedShort.
  ///
  /// In zh, this message translates to:
  /// **'平衡'**
  String get compTfresBalancedShort;

  /// No description provided for @compTfresFineShort.
  ///
  /// In zh, this message translates to:
  /// **'高频解析'**
  String get compTfresFineShort;

  /// No description provided for @compTfresTransient.
  ///
  /// In zh, this message translates to:
  /// **'瞬态响应'**
  String get compTfresTransient;

  /// No description provided for @compTfresBalanced.
  ///
  /// In zh, this message translates to:
  /// **'平衡'**
  String get compTfresBalanced;

  /// No description provided for @compTfresFine.
  ///
  /// In zh, this message translates to:
  /// **'高频解析'**
  String get compTfresFine;

  /// No description provided for @compTfresZeroLatency.
  ///
  /// In zh, this message translates to:
  /// **'零延迟 (全采样率)'**
  String get compTfresZeroLatency;

  /// No description provided for @compMultibandFineTune.
  ///
  /// In zh, this message translates to:
  /// **'频带权重（频谱压缩）'**
  String get compMultibandFineTune;

  /// No description provided for @compBandEffectiveRange.
  ///
  /// In zh, this message translates to:
  /// **'每段有效比率 {minRatio}:1 – {maxRatio}:1（全局 {ratio}:1 × 各段权重）'**
  String compBandEffectiveRange(String minRatio, String maxRatio, String ratio);

  /// No description provided for @compFreeFrequency.
  ///
  /// In zh, this message translates to:
  /// **'频率自由调节'**
  String get compFreeFrequency;

  /// No description provided for @compResetFrequencies.
  ///
  /// In zh, this message translates to:
  /// **'重置频率'**
  String get compResetFrequencies;

  /// No description provided for @compTransferIllustrative.
  ///
  /// In zh, this message translates to:
  /// **'传输曲线示意 · GR 为引擎实测（所选声道最大）· 输入球为 FL/FR 电平'**
  String get compTransferIllustrative;

  /// No description provided for @compModePairBadge.
  ///
  /// In zh, this message translates to:
  /// **'成对模式'**
  String get compModePairBadge;

  /// No description provided for @compModePairHint.
  ///
  /// In zh, this message translates to:
  /// **'性能模式按声道对分配压缩槽位以节省计算与内存：整对共享同一检测器；只选一半时该声道按单声道独立处理，不与邻声道联动。'**
  String get compModePairHint;

  /// No description provided for @compModeSemiSelectedWarning.
  ///
  /// In zh, this message translates to:
  /// **'半选对：该声道按单声道独立压缩，不与邻声道联动'**
  String get compModeSemiSelectedWarning;

  /// No description provided for @autoGainCompensation.
  ///
  /// In zh, this message translates to:
  /// **'自动增益补偿'**
  String get autoGainCompensation;

  /// No description provided for @autoGainCompensationTooltip.
  ///
  /// In zh, this message translates to:
  /// **'随音效提升动态平抑输出电平，防止多级叠加导致削波失真'**
  String get autoGainCompensationTooltip;

  /// No description provided for @outputGainGate.
  ///
  /// In zh, this message translates to:
  /// **'输出增益门'**
  String get outputGainGate;

  /// No description provided for @outputGainGateTooltip.
  ///
  /// In zh, this message translates to:
  /// **'微调该效果器出口电平 (-12.0 ~ +6.0 dB)'**
  String get outputGainGateTooltip;

  /// No description provided for @arbmagSubtitle.
  ///
  /// In zh, this message translates to:
  /// **'基于 8192 点因果最小相位 FIR 卷积引擎，支持导入 AutoEq GraphicEQ 曲线或自定义任意频响响应，高精度校正耳机与扬声器频响缺陷。'**
  String get arbmagSubtitle;

  /// No description provided for @arbmagPresetFlat.
  ///
  /// In zh, this message translates to:
  /// **'平直'**
  String get arbmagPresetFlat;

  /// No description provided for @arbmagPresetHarman.
  ///
  /// In zh, this message translates to:
  /// **'Harman曲线'**
  String get arbmagPresetHarman;

  /// No description provided for @arbmagPresetDiffuse.
  ///
  /// In zh, this message translates to:
  /// **'扩散场'**
  String get arbmagPresetDiffuse;

  /// No description provided for @arbmagImport.
  ///
  /// In zh, this message translates to:
  /// **'导入'**
  String get arbmagImport;

  /// No description provided for @arbmagPaste.
  ///
  /// In zh, this message translates to:
  /// **'粘贴'**
  String get arbmagPaste;

  /// No description provided for @arbmagClear.
  ///
  /// In zh, this message translates to:
  /// **'清空'**
  String get arbmagClear;

  /// No description provided for @arbmagEmptyHint.
  ///
  /// In zh, this message translates to:
  /// **'尚未加载曲线。可点击上方预设、导入 AutoEq GraphicEQ 文件或粘贴代码。'**
  String get arbmagEmptyHint;

  /// No description provided for @arbmagEditor.
  ///
  /// In zh, this message translates to:
  /// **'GraphicEQ 代码编辑器'**
  String get arbmagEditor;

  /// No description provided for @arbmagApply.
  ///
  /// In zh, this message translates to:
  /// **'应用'**
  String get arbmagApply;

  /// No description provided for @crossfeedTitle.
  ///
  /// In zh, this message translates to:
  /// **'串扰消除'**
  String get crossfeedTitle;

  /// No description provided for @crossfeedMode.
  ///
  /// In zh, this message translates to:
  /// **'模式'**
  String get crossfeedMode;

  /// No description provided for @crossfeedDesc.
  ///
  /// In zh, this message translates to:
  /// **'专为耳机设计，通过低通互馈消除头中效应与听觉疲劳'**
  String get crossfeedDesc;

  /// No description provided for @crossfeedModeDefault.
  ///
  /// In zh, this message translates to:
  /// **'默认标准'**
  String get crossfeedModeDefault;

  /// No description provided for @crossfeedModeChuMoy.
  ///
  /// In zh, this message translates to:
  /// **'经典耳放 (Chu Moy)'**
  String get crossfeedModeChuMoy;

  /// No description provided for @crossfeedModeJanMeier.
  ///
  /// In zh, this message translates to:
  /// **'增强互馈 (Jan Meier)'**
  String get crossfeedModeJanMeier;

  /// No description provided for @crossfeedModeCustom.
  ///
  /// In zh, this message translates to:
  /// **'自定义'**
  String get crossfeedModeCustom;

  /// No description provided for @crossfeedCutoff.
  ///
  /// In zh, this message translates to:
  /// **'截止频率'**
  String get crossfeedCutoff;

  /// No description provided for @crossfeedFeed.
  ///
  /// In zh, this message translates to:
  /// **'互馈电平'**
  String get crossfeedFeed;

  /// No description provided for @fxCatFront.
  ///
  /// In zh, this message translates to:
  /// **'前置整形'**
  String get fxCatFront;

  /// No description provided for @fxCatCore.
  ///
  /// In zh, this message translates to:
  /// **'核心处理'**
  String get fxCatCore;

  /// No description provided for @channelCenter.
  ///
  /// In zh, this message translates to:
  /// **'中央声道 (C)'**
  String get channelCenter;

  /// No description provided for @channelLfe.
  ///
  /// In zh, this message translates to:
  /// **'低频效果 (LFE)'**
  String get channelLfe;

  /// No description provided for @channelSurroundLeft.
  ///
  /// In zh, this message translates to:
  /// **'左环绕 (SL)'**
  String get channelSurroundLeft;

  /// No description provided for @channelSurroundRight.
  ///
  /// In zh, this message translates to:
  /// **'右环绕 (SR)'**
  String get channelSurroundRight;

  /// No description provided for @channelBackLeft.
  ///
  /// In zh, this message translates to:
  /// **'左后环绕 (BL)'**
  String get channelBackLeft;

  /// No description provided for @channelBackRight.
  ///
  /// In zh, this message translates to:
  /// **'右后环绕 (BR)'**
  String get channelBackRight;

  /// No description provided for @inputChannelsCount.
  ///
  /// In zh, this message translates to:
  /// **'{n} 声道'**
  String inputChannelsCount(int n);

  /// No description provided for @inputBalanceTuned.
  ///
  /// In zh, this message translates to:
  /// **'已微调 {n} 声道'**
  String inputBalanceTuned(int n);

  /// No description provided for @inputBalanceDefault.
  ///
  /// In zh, this message translates to:
  /// **'100% 默认平衡'**
  String get inputBalanceDefault;

  /// No description provided for @eqPresetElectronic.
  ///
  /// In zh, this message translates to:
  /// **'电子舞曲 (EDM)'**
  String get eqPresetElectronic;

  /// No description provided for @eqPresetHiphop.
  ///
  /// In zh, this message translates to:
  /// **'嘻哈说唱 (Hip-Hop)'**
  String get eqPresetHiphop;

  /// No description provided for @eqPresetAcoustic.
  ///
  /// In zh, this message translates to:
  /// **'原声不插电 (Acoustic)'**
  String get eqPresetAcoustic;

  /// No description provided for @eqPresetMetal.
  ///
  /// In zh, this message translates to:
  /// **'重金属 (Metal)'**
  String get eqPresetMetal;

  /// No description provided for @eqPresetPodcast.
  ///
  /// In zh, this message translates to:
  /// **'播客语音 (Podcast)'**
  String get eqPresetPodcast;

  /// No description provided for @convIrPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或选择脉冲响应 (IR) 文件路径：'**
  String get convIrPrompt;

  /// No description provided for @convLoadIr.
  ///
  /// In zh, this message translates to:
  /// **'加载 IR'**
  String get convLoadIr;

  /// No description provided for @ddcVdcPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或选择 VDC 空间校正文件路径：'**
  String get ddcVdcPrompt;

  /// No description provided for @ddcLoadVdc.
  ///
  /// In zh, this message translates to:
  /// **'加载 VDC'**
  String get ddcLoadVdc;

  /// No description provided for @arbmagPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或选择 AutoEq / GraphicEQ 曲线文件路径：'**
  String get arbmagPrompt;

  /// No description provided for @testAudioWavPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或选择测试音频 (WAV) 文件路径：'**
  String get testAudioWavPrompt;

  /// No description provided for @testAudioMp3Prompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或选择 MP3 音频文件路径：'**
  String get testAudioMp3Prompt;

  /// No description provided for @testAudioAnyPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入或选择测试音频 (WAV/MP3) 文件路径：'**
  String get testAudioAnyPrompt;

  /// No description provided for @testAudioLoad.
  ///
  /// In zh, this message translates to:
  /// **'加载音频'**
  String get testAudioLoad;

  /// No description provided for @pathPickerConfirm.
  ///
  /// In zh, this message translates to:
  /// **'确认'**
  String get pathPickerConfirm;

  /// No description provided for @pathPickerBrowse.
  ///
  /// In zh, this message translates to:
  /// **'浏览'**
  String get pathPickerBrowse;

  /// No description provided for @pathPickerClear.
  ///
  /// In zh, this message translates to:
  /// **'清空'**
  String get pathPickerClear;

  /// No description provided for @pathPickerSelectDir.
  ///
  /// In zh, this message translates to:
  /// **'选择此目录'**
  String get pathPickerSelectDir;

  /// No description provided for @pathPickerErrEmpty.
  ///
  /// In zh, this message translates to:
  /// **'路径不能为空'**
  String get pathPickerErrEmpty;

  /// No description provided for @pathPickerErrDirNotExist.
  ///
  /// In zh, this message translates to:
  /// **'指定的目录不存在或无访问权限'**
  String get pathPickerErrDirNotExist;

  /// No description provided for @pathPickerErrFileNotExist.
  ///
  /// In zh, this message translates to:
  /// **'指定的文件不存在或无访问权限'**
  String get pathPickerErrFileNotExist;

  /// No description provided for @pathPickerErrFormat.
  ///
  /// In zh, this message translates to:
  /// **'不支持的文件格式 (仅支持: {exts})'**
  String pathPickerErrFormat(String exts);

  /// No description provided for @pathPickerSupported.
  ///
  /// In zh, this message translates to:
  /// **'支持格式: {exts}'**
  String pathPickerSupported(String exts);

  /// No description provided for @errEngineClosed.
  ///
  /// In zh, this message translates to:
  /// **'引擎未运行'**
  String get errEngineClosed;

  /// No description provided for @errEngineBusy.
  ///
  /// In zh, this message translates to:
  /// **'引擎忙，请稍后重试'**
  String get errEngineBusy;

  /// No description provided for @errInvalidLength.
  ///
  /// In zh, this message translates to:
  /// **'长度无效'**
  String get errInvalidLength;

  /// No description provided for @errInvalidEncoding.
  ///
  /// In zh, this message translates to:
  /// **'编码无效'**
  String get errInvalidEncoding;

  /// No description provided for @errInvalidPath.
  ///
  /// In zh, this message translates to:
  /// **'路径无效'**
  String get errInvalidPath;

  /// No description provided for @errBufferTooSmall.
  ///
  /// In zh, this message translates to:
  /// **'缓冲区空间不足'**
  String get errBufferTooSmall;

  /// No description provided for @errFileTooSmall.
  ///
  /// In zh, this message translates to:
  /// **'文件过小'**
  String get errFileTooSmall;

  /// No description provided for @errFileTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'文件大小超出限制'**
  String get errFileTooLarge;

  /// No description provided for @errOutOfRange.
  ///
  /// In zh, this message translates to:
  /// **'数值超出允许范围'**
  String get errOutOfRange;

  /// No description provided for @errOutOfMemory.
  ///
  /// In zh, this message translates to:
  /// **'内存不足'**
  String get errOutOfMemory;

  /// No description provided for @errParseFailed.
  ///
  /// In zh, this message translates to:
  /// **'内容解析失败'**
  String get errParseFailed;

  /// No description provided for @errIoFailed.
  ///
  /// In zh, this message translates to:
  /// **'文件读写失败'**
  String get errIoFailed;

  /// No description provided for @errRejected.
  ///
  /// In zh, this message translates to:
  /// **'该值被引擎拒绝'**
  String get errRejected;

  /// No description provided for @errUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'不支持的操作'**
  String get errUnsupported;

  /// No description provided for @errReadOnly.
  ///
  /// In zh, this message translates to:
  /// **'该参数为只读'**
  String get errReadOnly;

  /// No description provided for @errInternal.
  ///
  /// In zh, this message translates to:
  /// **'引擎内部错误'**
  String get errInternal;

  /// No description provided for @errHostUnavailable.
  ///
  /// In zh, this message translates to:
  /// **'宿主不可用'**
  String get errHostUnavailable;

  /// No description provided for @lpConsole.
  ///
  /// In zh, this message translates to:
  /// **'控制台'**
  String get lpConsole;

  /// No description provided for @lpConfirmDiscardTitle.
  ///
  /// In zh, this message translates to:
  /// **'放弃未保存修改？'**
  String get lpConfirmDiscardTitle;

  /// No description provided for @lpConfirmDiscardBody.
  ///
  /// In zh, this message translates to:
  /// **'当前脚本包含未保存的修改。加载新内容将覆盖现有修改。是否继续？'**
  String get lpConfirmDiscardBody;

  /// No description provided for @lpConfirmDiscardAction.
  ///
  /// In zh, this message translates to:
  /// **'放弃并覆盖'**
  String get lpConfirmDiscardAction;

  /// No description provided for @lpConsoleClear.
  ///
  /// In zh, this message translates to:
  /// **'清空控制台'**
  String get lpConsoleClear;

  /// No description provided for @lpExpandEditor.
  ///
  /// In zh, this message translates to:
  /// **'全屏编辑'**
  String get lpExpandEditor;

  /// No description provided for @lpCollapseEditor.
  ///
  /// In zh, this message translates to:
  /// **'收起'**
  String get lpCollapseEditor;

  /// No description provided for @lpUncompiled.
  ///
  /// In zh, this message translates to:
  /// **'未编译'**
  String get lpUncompiled;

  /// No description provided for @lpRunningOldCode.
  ///
  /// In zh, this message translates to:
  /// **'当前应用旧代码'**
  String get lpRunningOldCode;

  /// No description provided for @lpCompileSuccess.
  ///
  /// In zh, this message translates to:
  /// **'编译成功'**
  String get lpCompileSuccess;

  /// No description provided for @lpCompilingScript.
  ///
  /// In zh, this message translates to:
  /// **'正在编译脚本…'**
  String get lpCompilingScript;

  /// No description provided for @lpEyebrowDsp.
  ///
  /// In zh, this message translates to:
  /// **'可编程 DSP'**
  String get lpEyebrowDsp;

  /// No description provided for @lpTitleEditor.
  ///
  /// In zh, this message translates to:
  /// **'EEL2 编辑器'**
  String get lpTitleEditor;

  /// No description provided for @lpTargetStereo.
  ///
  /// In zh, this message translates to:
  /// **'立体声脚本'**
  String get lpTargetStereo;

  /// No description provided for @lpTargetMultichannel.
  ///
  /// In zh, this message translates to:
  /// **'多声道脚本'**
  String get lpTargetMultichannel;

  /// No description provided for @lpMcApoUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'System APO 模式下多声道脚本不可用'**
  String get lpMcApoUnsupported;

  /// No description provided for @lpMcHint.
  ///
  /// In zh, this message translates to:
  /// **'多声道模式（声道数 > 2）下运行，可读写全部 8 个声道 spl0..spl7'**
  String get lpMcHint;

  /// No description provided for @lpBtnApplied.
  ///
  /// In zh, this message translates to:
  /// **'已应用'**
  String get lpBtnApplied;

  /// No description provided for @lpBtnUnapplied.
  ///
  /// In zh, this message translates to:
  /// **'应用'**
  String get lpBtnUnapplied;

  /// No description provided for @lpBtnCompile.
  ///
  /// In zh, this message translates to:
  /// **'编译'**
  String get lpBtnCompile;

  /// No description provided for @lpTooltipCompileFirst.
  ///
  /// In zh, this message translates to:
  /// **'代码已修改，需先编译后方可应用'**
  String get lpTooltipCompileFirst;

  /// No description provided for @lpMenuFile.
  ///
  /// In zh, this message translates to:
  /// **'文件'**
  String get lpMenuFile;

  /// No description provided for @lpMenuMore.
  ///
  /// In zh, this message translates to:
  /// **'更多'**
  String get lpMenuMore;

  /// No description provided for @lpFileNewBlank.
  ///
  /// In zh, this message translates to:
  /// **'新建空白脚本'**
  String get lpFileNewBlank;

  /// No description provided for @lpFileNewFromTemplate.
  ///
  /// In zh, this message translates to:
  /// **'从模板新建...'**
  String get lpFileNewFromTemplate;

  /// No description provided for @lpFileImportApo.
  ///
  /// In zh, this message translates to:
  /// **'导入 APO 预设...'**
  String get lpFileImportApo;

  /// No description provided for @lpFileImportEel.
  ///
  /// In zh, this message translates to:
  /// **'导入 EEL 脚本...'**
  String get lpFileImportEel;

  /// No description provided for @lpFileSaveAs.
  ///
  /// In zh, this message translates to:
  /// **'另存为...'**
  String get lpFileSaveAs;

  /// No description provided for @lpFileSaveAsPrompt.
  ///
  /// In zh, this message translates to:
  /// **'请输入保存路径与文件名：'**
  String get lpFileSaveAsPrompt;

  /// No description provided for @lpFileOverwriteConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'文件已存在'**
  String get lpFileOverwriteConfirmTitle;

  /// No description provided for @lpFileOverwriteConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'目标文件「{name}」已存在，是否确认覆盖？'**
  String lpFileOverwriteConfirmBody(String name);

  /// No description provided for @lpFileOverwriteConfirmAction.
  ///
  /// In zh, this message translates to:
  /// **'覆盖'**
  String get lpFileOverwriteConfirmAction;

  /// No description provided for @lpMenuEdit.
  ///
  /// In zh, this message translates to:
  /// **'编辑'**
  String get lpMenuEdit;

  /// No description provided for @lpEditFindReplace.
  ///
  /// In zh, this message translates to:
  /// **'查找与替换'**
  String get lpEditFindReplace;

  /// No description provided for @lpEditToggleOutline.
  ///
  /// In zh, this message translates to:
  /// **'代码大纲'**
  String get lpEditToggleOutline;

  /// No description provided for @lpEditFormat.
  ///
  /// In zh, this message translates to:
  /// **'格式化代码'**
  String get lpEditFormat;

  /// No description provided for @lpEditScrollToTop.
  ///
  /// In zh, this message translates to:
  /// **'跳回开头'**
  String get lpEditScrollToTop;

  /// No description provided for @lpBtnLibrary.
  ///
  /// In zh, this message translates to:
  /// **'脚本库'**
  String get lpBtnLibrary;

  /// No description provided for @lpLibDialogTitle.
  ///
  /// In zh, this message translates to:
  /// **'EEL2 脚本库'**
  String get lpLibDialogTitle;

  /// No description provided for @lpLibOpenInExplorer.
  ///
  /// In zh, this message translates to:
  /// **'在文件管理器中浏览'**
  String get lpLibOpenInExplorer;

  /// No description provided for @lpLibDirInvalid.
  ///
  /// In zh, this message translates to:
  /// **'目录不存在或已失效'**
  String get lpLibDirInvalid;

  /// No description provided for @lpLibSaveCurrent.
  ///
  /// In zh, this message translates to:
  /// **'保存当前'**
  String get lpLibSaveCurrent;

  /// No description provided for @lpSlidersCollapse.
  ///
  /// In zh, this message translates to:
  /// **'收起面板'**
  String get lpSlidersCollapse;

  /// No description provided for @lpSlidersExpand.
  ///
  /// In zh, this message translates to:
  /// **'展开面板'**
  String get lpSlidersExpand;

  /// No description provided for @lpTabScriptSliders.
  ///
  /// In zh, this message translates to:
  /// **'脚本参数'**
  String get lpTabScriptSliders;

  /// No description provided for @lpTabInputChannels.
  ///
  /// In zh, this message translates to:
  /// **'输入声道'**
  String get lpTabInputChannels;

  /// No description provided for @lpTabOutputChannels.
  ///
  /// In zh, this message translates to:
  /// **'输出声道'**
  String get lpTabOutputChannels;

  /// No description provided for @lpInputTrimHint.
  ///
  /// In zh, this message translates to:
  /// **'8 声道统一架构输入前级平衡与主增益'**
  String get lpInputTrimHint;

  /// No description provided for @lpOutputGainHint.
  ///
  /// In zh, this message translates to:
  /// **'8 声道后级独立输出增益补偿 (-15dB ~ +15dB)'**
  String get lpOutputGainHint;

  /// No description provided for @lpResetAll.
  ///
  /// In zh, this message translates to:
  /// **'全部复位'**
  String get lpResetAll;

  /// No description provided for @lpInputMasterGain.
  ///
  /// In zh, this message translates to:
  /// **'全局输入增益'**
  String get lpInputMasterGain;

  /// No description provided for @lpOutputMasterGain.
  ///
  /// In zh, this message translates to:
  /// **'全局输出增益'**
  String get lpOutputMasterGain;

  /// No description provided for @lpNoScriptSliders.
  ///
  /// In zh, this message translates to:
  /// **'脚本未声明可调变量'**
  String get lpNoScriptSliders;

  /// No description provided for @lpTooltipUnapplyToCompile.
  ///
  /// In zh, this message translates to:
  /// **'应用状态下禁止编译，请先取消应用'**
  String get lpTooltipUnapplyToCompile;

  /// No description provided for @lpLibSystemInitial.
  ///
  /// In zh, this message translates to:
  /// **'<系统初始>'**
  String get lpLibSystemInitial;

  /// No description provided for @lpLibDirs.
  ///
  /// In zh, this message translates to:
  /// **'脚本目录'**
  String get lpLibDirs;

  /// No description provided for @lpLibScriptList.
  ///
  /// In zh, this message translates to:
  /// **'脚本列表'**
  String get lpLibScriptList;

  /// No description provided for @lpApoParseError.
  ///
  /// In zh, this message translates to:
  /// **'第 {line} 行语法异常: {error}'**
  String lpApoParseError(int line, String error);

  /// No description provided for @lpApoNoFiltersPreampOnly.
  ///
  /// In zh, this message translates to:
  /// **'纯前级增益模式 (无滤波器)'**
  String get lpApoNoFiltersPreampOnly;

  /// No description provided for @lpApoUnsupportedDirectiveTitle.
  ///
  /// In zh, this message translates to:
  /// **'发现不受支持的指令'**
  String get lpApoUnsupportedDirectiveTitle;

  /// No description provided for @lpApoUnsupportedDirectiveHint.
  ///
  /// In zh, this message translates to:
  /// **'Device: / Include: / Copy 的限定词在此无法求值，请选择处理方式：'**
  String get lpApoUnsupportedDirectiveHint;

  /// No description provided for @lpApoPolicyDropAfter.
  ///
  /// In zh, this message translates to:
  /// **'丢弃之后内容'**
  String get lpApoPolicyDropAfter;

  /// No description provided for @lpApoPolicyDropScope.
  ///
  /// In zh, this message translates to:
  /// **'丢弃作用域内容'**
  String get lpApoPolicyDropScope;

  /// No description provided for @lpApoPolicyIgnore.
  ///
  /// In zh, this message translates to:
  /// **'无视限定词，继续导入'**
  String get lpApoPolicyIgnore;

  /// No description provided for @lpApoPolicyDropAfterHint.
  ///
  /// In zh, this message translates to:
  /// **'从第一条不受支持指令起，到文件末尾全部不导入'**
  String get lpApoPolicyDropAfterHint;

  /// No description provided for @lpApoPolicyDropScopeHint.
  ///
  /// In zh, this message translates to:
  /// **'只丢弃该指令自身作用域内的内容（Device 作用域整段丢弃；Include/Copy 仅跳过本行，后续照常导入）'**
  String get lpApoPolicyDropScopeHint;

  /// No description provided for @lpApoClearConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'清空输入？'**
  String get lpApoClearConfirmTitle;

  /// No description provided for @lpApoClearConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'当前输入内容将被清空，无法撤销。'**
  String get lpApoClearConfirmBody;

  /// No description provided for @lpApoReplaceConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'当前输入内容将被所选文件替换，无法撤销。'**
  String get lpApoReplaceConfirmBody;

  /// No description provided for @lpApoPolicyIgnoreHint.
  ///
  /// In zh, this message translates to:
  /// **'忽略该限定词，后续内容照常导入'**
  String get lpApoPolicyIgnoreHint;

  /// No description provided for @lpApoDroppedSummary.
  ///
  /// In zh, this message translates to:
  /// **'将跳过第 {range} 行'**
  String lpApoDroppedSummary(String range);

  /// No description provided for @lpApoTargetMultichannel.
  ///
  /// In zh, this message translates to:
  /// **'多声道脚本（liveprog.mc）'**
  String get lpApoTargetMultichannel;

  /// No description provided for @lpApoTargetStereo.
  ///
  /// In zh, this message translates to:
  /// **'立体声脚本'**
  String get lpApoTargetStereo;

  /// No description provided for @lpApoMultichannelDetectedHint.
  ///
  /// In zh, this message translates to:
  /// **'检测到多声道配置，将生成多声道脚本（liveprog.mc）'**
  String get lpApoMultichannelDetectedHint;

  /// No description provided for @lpApoOutOfRangeNotice.
  ///
  /// In zh, this message translates to:
  /// **'已拒收 {count} 行数值超限内容（第 {lines} 行）'**
  String lpApoOutOfRangeNotice(int count, String lines);

  /// No description provided for @lpApoMcUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'当前模式不支持多声道脚本，无法导入该配置'**
  String get lpApoMcUnsupported;

  /// No description provided for @lpApoInputTooLarge.
  ///
  /// In zh, this message translates to:
  /// **'输入过大：文本超过导入上限，未做解析。请删减内容或拆分预设。'**
  String get lpApoInputTooLarge;

  /// No description provided for @lpApoNoFiltersUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'未导入任何滤波器：该配置只含不受支持的指令，没有可应用的内容。'**
  String get lpApoNoFiltersUnsupported;

  /// No description provided for @plugScanDirsSelectAll.
  ///
  /// In zh, this message translates to:
  /// **'全选'**
  String get plugScanDirsSelectAll;

  /// No description provided for @plugScanDirsClear.
  ///
  /// In zh, this message translates to:
  /// **'清除全部勾选'**
  String get plugScanDirsClear;

  /// No description provided for @plugScanDirsEnabledCount.
  ///
  /// In zh, this message translates to:
  /// **'已启用 {enabled}/{total}'**
  String plugScanDirsEnabledCount(int enabled, int total);

  /// No description provided for @plugScanDirsBuiltin.
  ///
  /// In zh, this message translates to:
  /// **'内置'**
  String get plugScanDirsBuiltin;

  /// No description provided for @plugScanDirInvalid.
  ///
  /// In zh, this message translates to:
  /// **'目录不存在或已失效'**
  String get plugScanDirInvalid;

  /// No description provided for @plugScanDirsBuiltinHint.
  ///
  /// In zh, this message translates to:
  /// **'应用自带插件目录，自动创建且不可移除'**
  String get plugScanDirsBuiltinHint;

  /// No description provided for @plugScanDirsRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除该条'**
  String get plugScanDirsRemove;

  /// No description provided for @plugFormatSoon.
  ///
  /// In zh, this message translates to:
  /// **'该格式的扫描与挂载将在后续版本支持'**
  String get plugFormatSoon;

  /// No description provided for @pluginProbeTimeoutTitle.
  ///
  /// In zh, this message translates to:
  /// **'插件预检超时'**
  String get pluginProbeTimeoutTitle;

  /// No description provided for @pluginProbeTimeoutBody.
  ///
  /// In zh, this message translates to:
  /// **'该插件在 3 秒内没有返回信息，可能初始化卡住了。仍要尝试加载吗？（共享插件宿主可能失去响应，其上已挂的其他插件可能被旁路）'**
  String get pluginProbeTimeoutBody;

  /// No description provided for @pluginProbeTimeoutRetry.
  ///
  /// In zh, this message translates to:
  /// **'仍要尝试'**
  String get pluginProbeTimeoutRetry;

  /// No description provided for @liveprogFontReset.
  ///
  /// In zh, this message translates to:
  /// **'点击恢复默认'**
  String get liveprogFontReset;

  /// No description provided for @presetDeleteTitle.
  ///
  /// In zh, this message translates to:
  /// **'删除预设'**
  String get presetDeleteTitle;

  /// No description provided for @presetDeleteBody.
  ///
  /// In zh, this message translates to:
  /// **'确定删除该预设吗？不可撤销。'**
  String get presetDeleteBody;

  /// No description provided for @presetDeleteAction.
  ///
  /// In zh, this message translates to:
  /// **'删除'**
  String get presetDeleteAction;

  /// No description provided for @presetOverwritten.
  ///
  /// In zh, this message translates to:
  /// **'已覆盖同名预设「{name}」'**
  String presetOverwritten(String name);

  /// No description provided for @presetSavedAs.
  ///
  /// In zh, this message translates to:
  /// **'已保存为「{name}」（与出厂预设同名，已自动改名）'**
  String presetSavedAs(Object name);

  /// No description provided for @presetPartialApplied.
  ///
  /// In zh, this message translates to:
  /// **'预设「{name}」仅部分应用：当前模式下不支持的效果未改动'**
  String presetPartialApplied(Object name);

  /// No description provided for @plug32BitBadge.
  ///
  /// In zh, this message translates to:
  /// **'32位'**
  String get plug32BitBadge;

  /// No description provided for @plug32BitHint.
  ///
  /// In zh, this message translates to:
  /// **'32 位插件（支持加载）'**
  String get plug32BitHint;

  /// No description provided for @ambient.
  ///
  /// In zh, this message translates to:
  /// **'氛围背景'**
  String get ambient;

  /// No description provided for @ambientLabel.
  ///
  /// In zh, this message translates to:
  /// **'频谱光晕'**
  String get ambientLabel;

  /// No description provided for @ambientHint.
  ///
  /// In zh, this message translates to:
  /// **'主页与可视化页背景随音乐起伏的光晕；关闭后完全停绘，可省 GPU'**
  String get ambientHint;

  /// No description provided for @apoEndpointSelectedTag.
  ///
  /// In zh, this message translates to:
  /// **'选中'**
  String get apoEndpointSelectedTag;

  /// No description provided for @apoChannelsActual.
  ///
  /// In zh, this message translates to:
  /// **'引擎实际生效：{mode} · {fill}'**
  String apoChannelsActual(String mode, String fill);

  /// No description provided for @apoChannelsGlobal.
  ///
  /// In zh, this message translates to:
  /// **'APO 模式下，所有已附加的设备都用这份声道设置。'**
  String get apoChannelsGlobal;

  /// No description provided for @apoFillFill.
  ///
  /// In zh, this message translates to:
  /// **'铺满'**
  String get apoFillFill;

  /// No description provided for @apoFillGated.
  ///
  /// In zh, this message translates to:
  /// **'门控'**
  String get apoFillGated;

  /// No description provided for @asioChainDisabledNotice.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 已停用（处理暂停，现在是静音）'**
  String get asioChainDisabledNotice;

  /// No description provided for @asioRenderFollowDefault.
  ///
  /// In zh, this message translates to:
  /// **'跟随系统默认'**
  String get asioRenderFollowDefault;

  /// No description provided for @asioSinkActual.
  ///
  /// In zh, this message translates to:
  /// **'实际在用的设备'**
  String get asioSinkActual;

  /// No description provided for @asioSinkDefaultTag.
  ///
  /// In zh, this message translates to:
  /// **'系统默认'**
  String get asioSinkDefaultTag;

  /// No description provided for @milkdropLibraryTitle.
  ///
  /// In zh, this message translates to:
  /// **'MilkDrop 预设库'**
  String get milkdropLibraryTitle;

  /// No description provided for @milkdropAddDirectory.
  ///
  /// In zh, this message translates to:
  /// **'添加目录'**
  String get milkdropAddDirectory;

  /// No description provided for @milkdropClose.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get milkdropClose;

  /// No description provided for @milkdropEmptyLibrary.
  ///
  /// In zh, this message translates to:
  /// **'未找到可用的预设目录'**
  String get milkdropEmptyLibrary;

  /// No description provided for @milkdropBuiltinRoot.
  ///
  /// In zh, this message translates to:
  /// **'内置'**
  String get milkdropBuiltinRoot;

  /// No description provided for @milkdropFolderColumn.
  ///
  /// In zh, this message translates to:
  /// **'文件夹'**
  String get milkdropFolderColumn;

  /// No description provided for @milkdropEmptyColumn.
  ///
  /// In zh, this message translates to:
  /// **'空'**
  String get milkdropEmptyColumn;

  /// No description provided for @milkdropPresetLibrary.
  ///
  /// In zh, this message translates to:
  /// **'预设库'**
  String get milkdropPresetLibrary;

  /// No description provided for @milkdropAddPresetDirectory.
  ///
  /// In zh, this message translates to:
  /// **'添加 MilkDrop 预设目录'**
  String get milkdropAddPresetDirectory;

  /// No description provided for @milkdropPathRejected.
  ///
  /// In zh, this message translates to:
  /// **'MilkDrop 预设路径不受信任，未生效'**
  String get milkdropPathRejected;

  /// No description provided for @androidModeRoot.
  ///
  /// In zh, this message translates to:
  /// **'Root'**
  String get androidModeRoot;

  /// No description provided for @androidModeRootless.
  ///
  /// In zh, this message translates to:
  /// **'Rootless'**
  String get androidModeRootless;

  /// No description provided for @androidModePlain.
  ///
  /// In zh, this message translates to:
  /// **'普通独占'**
  String get androidModePlain;

  /// No description provided for @androidModeShizukuShort.
  ///
  /// In zh, this message translates to:
  /// **'Shizuku'**
  String get androidModeShizukuShort;

  /// No description provided for @androidModeClassic.
  ///
  /// In zh, this message translates to:
  /// **'经典'**
  String get androidModeClassic;

  /// No description provided for @androidModeEnhanced.
  ///
  /// In zh, this message translates to:
  /// **'增强'**
  String get androidModeEnhanced;

  /// No description provided for @androidModeSystemFx.
  ///
  /// In zh, this message translates to:
  /// **'系统全局'**
  String get androidModeSystemFx;

  /// No description provided for @androidModeSystemFxDesc.
  ///
  /// In zh, this message translates to:
  /// **'不用捕获，直接用系统效果处理'**
  String get androidModeSystemFxDesc;

  /// No description provided for @androidModeSystemFxHint.
  ///
  /// In zh, this message translates to:
  /// **'用系统自带的效果通道处理全系统声音：只有均衡、低音、压缩、限制这几项近似生效，其他效果用不了；和 Poweramp EQ、Wavelet 这类全局音效应用不能同时用。'**
  String get androidModeSystemFxHint;

  /// No description provided for @androidModePlainDesc.
  ///
  /// In zh, this message translates to:
  /// **'捕获并独占输出，无需 Root'**
  String get androidModePlainDesc;

  /// No description provided for @exclusiveNoticeTitle.
  ///
  /// In zh, this message translates to:
  /// **'关于普通独占模式'**
  String get exclusiveNoticeTitle;

  /// No description provided for @exclusiveNoticeMediaTag.
  ///
  /// In zh, this message translates to:
  /// **'媒体'**
  String get exclusiveNoticeMediaTag;

  /// No description provided for @exclusiveNoticeAlarmTag.
  ///
  /// In zh, this message translates to:
  /// **'闹钟'**
  String get exclusiveNoticeAlarmTag;

  /// No description provided for @exclusiveNoticeMedia.
  ///
  /// In zh, this message translates to:
  /// **'媒体声音输入：抓正在播放的媒体声音来处理。'**
  String get exclusiveNoticeMedia;

  /// No description provided for @exclusiveNoticeAlarm.
  ///
  /// In zh, this message translates to:
  /// **'闹钟声音输出：处理后的声音走闹钟通道，静音和勿扰都不会拦它。'**
  String get exclusiveNoticeAlarm;

  /// No description provided for @exclusiveNoticeMuted.
  ///
  /// In zh, this message translates to:
  /// **'独占期间，媒体音量会被压到 0，停止后自动恢复。如果通知和闹钟声音都不可用，这个模式开不了。'**
  String get exclusiveNoticeMuted;

  /// No description provided for @exclusiveNoticeConfirm.
  ///
  /// In zh, this message translates to:
  /// **'我已了解'**
  String get exclusiveNoticeConfirm;

  /// No description provided for @exclusiveNoticeWait.
  ///
  /// In zh, this message translates to:
  /// **'{seconds} 秒后可确认'**
  String exclusiveNoticeWait(int seconds);

  /// No description provided for @androidModeShizukuDesc.
  ///
  /// In zh, this message translates to:
  /// **'只处理勾选的应用（需 Shizuku）'**
  String get androidModeShizukuDesc;

  /// No description provided for @androidModeClassicDesc.
  ///
  /// In zh, this message translates to:
  /// **'接管全系统声音，装好模块后不用开着后台服务'**
  String get androidModeClassicDesc;

  /// No description provided for @androidModeEnhancedDesc.
  ///
  /// In zh, this message translates to:
  /// **'只处理名单里的应用，其他应用原样播放'**
  String get androidModeEnhancedDesc;

  /// No description provided for @androidEnhancedAttached.
  ///
  /// In zh, this message translates to:
  /// **'已接入 {count} 个应用会话'**
  String androidEnhancedAttached(int count);

  /// No description provided for @androidEnhancedAllHint.
  ///
  /// In zh, this message translates to:
  /// **'一个都不选 = 全部处理'**
  String get androidEnhancedAllHint;

  /// No description provided for @androidModeClassicHint.
  ///
  /// In zh, this message translates to:
  /// **'开启后全系统声音经 AuraDSP 处理；关闭电源即恢复原声。'**
  String get androidModeClassicHint;

  /// No description provided for @androidRootUnavailableHint.
  ///
  /// In zh, this message translates to:
  /// **'还没检测到 Root 或系统模块：先装好 AuraDSP Engine 模块（Magisk / KSU），并给本应用 Root 权限。'**
  String get androidRootUnavailableHint;

  /// No description provided for @androidModeHint.
  ///
  /// In zh, this message translates to:
  /// **'两种用法：Rootless 不用 Root，抓其他应用的声音来处理；Root 用系统效果模块，接管全系统声音。'**
  String get androidModeHint;

  /// No description provided for @androidPendingServiceHint.
  ///
  /// In zh, this message translates to:
  /// **'点底部电源开关，按提示允许录音和屏幕捕获，就能开始处理其他应用的声音了。'**
  String get androidPendingServiceHint;

  /// No description provided for @androidModeShizuku.
  ///
  /// In zh, this message translates to:
  /// **'Rootless · Shizuku'**
  String get androidModeShizuku;

  /// No description provided for @androidModeRootEnhanced.
  ///
  /// In zh, this message translates to:
  /// **'Root · 增强'**
  String get androidModeRootEnhanced;

  /// No description provided for @androidShizukuNotInstalled.
  ///
  /// In zh, this message translates to:
  /// **'未检测到 Shizuku，请先安装 Shizuku App'**
  String get androidShizukuNotInstalled;

  /// No description provided for @androidShizukuNotRunning.
  ///
  /// In zh, this message translates to:
  /// **'Shizuku 已安装但未运行，请先启动 Shizuku'**
  String get androidShizukuNotRunning;

  /// No description provided for @androidShizukuNotGranted.
  ///
  /// In zh, this message translates to:
  /// **'尚未授权 AuraDSP 使用 Shizuku'**
  String get androidShizukuNotGranted;

  /// No description provided for @androidShizukuReady.
  ///
  /// In zh, this message translates to:
  /// **'Shizuku 已就绪：可只处理勾选的应用'**
  String get androidShizukuReady;

  /// No description provided for @androidShizukuRequest.
  ///
  /// In zh, this message translates to:
  /// **'请求授权'**
  String get androidShizukuRequest;

  /// No description provided for @androidShizukuOpen.
  ///
  /// In zh, this message translates to:
  /// **'打开 Shizuku'**
  String get androidShizukuOpen;

  /// No description provided for @androidShizukuRefresh.
  ///
  /// In zh, this message translates to:
  /// **'刷新出声应用'**
  String get androidShizukuRefresh;

  /// No description provided for @androidSessionsTitle.
  ///
  /// In zh, this message translates to:
  /// **'当前出声应用'**
  String get androidSessionsTitle;

  /// No description provided for @androidSessionsEmpty.
  ///
  /// In zh, this message translates to:
  /// **'暂无正在播放的应用'**
  String get androidSessionsEmpty;

  /// No description provided for @androidSessionsHint.
  ///
  /// In zh, this message translates to:
  /// **'一个都不勾 = 全部处理；改动在下次开启处理时生效'**
  String get androidSessionsHint;

  /// No description provided for @androidSessionBlocked.
  ///
  /// In zh, this message translates to:
  /// **'该应用禁止捕获'**
  String get androidSessionBlocked;

  /// No description provided for @androidRootPendingHint.
  ///
  /// In zh, this message translates to:
  /// **'Root 模式需要系统效果模块：请先安装 AuraDSP Engine（Magisk / KSU）模块。'**
  String get androidRootPendingHint;

  /// No description provided for @androidCaptureLabel.
  ///
  /// In zh, this message translates to:
  /// **'捕获与接入'**
  String get androidCaptureLabel;

  /// No description provided for @androidBackendEngineTitle.
  ///
  /// In zh, this message translates to:
  /// **'Android 引擎'**
  String get androidBackendEngineTitle;

  /// No description provided for @androidRootModuleTitle.
  ///
  /// In zh, this message translates to:
  /// **'Root 系统模块（Magisk / KSU）'**
  String get androidRootModuleTitle;

  /// No description provided for @androidRootModulePending.
  ///
  /// In zh, this message translates to:
  /// **'需要先装 AuraDSP Engine 模块（安装指南在设置文档里）'**
  String get androidRootModulePending;

  /// No description provided for @androidRootModuleInstalled.
  ///
  /// In zh, this message translates to:
  /// **'已安装并注册（/vendor/lib64/soundfx）'**
  String get androidRootModuleInstalled;

  /// No description provided for @androidUsbDacTitle.
  ///
  /// In zh, this message translates to:
  /// **'USB DAC 独占直通'**
  String get androidUsbDacTitle;

  /// No description provided for @androidUsbDacReserved.
  ///
  /// In zh, this message translates to:
  /// **'专有输出通道预留（M-A6 规划）'**
  String get androidUsbDacReserved;

  /// No description provided for @androidEngineReadyStatus.
  ///
  /// In zh, this message translates to:
  /// **'本地引擎已就绪（可以开始 Rootless 捕获）'**
  String get androidEngineReadyStatus;

  /// No description provided for @androidEngineLoadingStatus.
  ///
  /// In zh, this message translates to:
  /// **'正在初始化本地 DSP 引擎'**
  String get androidEngineLoadingStatus;

  /// No description provided for @visualizerPrevPreset.
  ///
  /// In zh, this message translates to:
  /// **'上一个预设'**
  String get visualizerPrevPreset;

  /// No description provided for @visualizerNextPreset.
  ///
  /// In zh, this message translates to:
  /// **'下一个预设'**
  String get visualizerNextPreset;

  /// No description provided for @libShellSectionDir.
  ///
  /// In zh, this message translates to:
  /// **'目录'**
  String get libShellSectionDir;

  /// No description provided for @libShellSectionItems.
  ///
  /// In zh, this message translates to:
  /// **'列表'**
  String get libShellSectionItems;

  /// No description provided for @libShellImportDir.
  ///
  /// In zh, this message translates to:
  /// **'导入目录'**
  String get libShellImportDir;

  /// No description provided for @libShellNoDir.
  ///
  /// In zh, this message translates to:
  /// **'尚未配置目录'**
  String get libShellNoDir;

  /// No description provided for @libShellNoEntry.
  ///
  /// In zh, this message translates to:
  /// **'没有可用的资源'**
  String get libShellNoEntry;

  /// No description provided for @libShellNoMatch.
  ///
  /// In zh, this message translates to:
  /// **'没有匹配的资源'**
  String get libShellNoMatch;

  /// No description provided for @libShellSearchHint.
  ///
  /// In zh, this message translates to:
  /// **'搜索'**
  String get libShellSearchHint;

  /// No description provided for @libShellRemoveDir.
  ///
  /// In zh, this message translates to:
  /// **'移除该目录'**
  String get libShellRemoveDir;

  /// No description provided for @libShellOpenDir.
  ///
  /// In zh, this message translates to:
  /// **'在文件管理器中浏览'**
  String get libShellOpenDir;

  /// No description provided for @libShellDirInvalid.
  ///
  /// In zh, this message translates to:
  /// **'目录不存在或已失效'**
  String get libShellDirInvalid;

  /// No description provided for @libShellDirAlreadyAdded.
  ///
  /// In zh, this message translates to:
  /// **'该目录已在列表中'**
  String get libShellDirAlreadyAdded;

  /// No description provided for @libShellBuiltinTag.
  ///
  /// In zh, this message translates to:
  /// **'内置'**
  String get libShellBuiltinTag;

  /// No description provided for @libShellUserTag.
  ///
  /// In zh, this message translates to:
  /// **'用户'**
  String get libShellUserTag;

  /// No description provided for @libShellSourceBuiltin.
  ///
  /// In zh, this message translates to:
  /// **'内置'**
  String get libShellSourceBuiltin;

  /// No description provided for @libShellSourceUser.
  ///
  /// In zh, this message translates to:
  /// **'用户'**
  String get libShellSourceUser;

  /// No description provided for @libShellSkipped.
  ///
  /// In zh, this message translates to:
  /// **'{n} 个超限或损坏的文件已跳过'**
  String libShellSkipped(int n);

  /// No description provided for @libShellAddDirTitle.
  ///
  /// In zh, this message translates to:
  /// **'导入目录'**
  String get libShellAddDirTitle;

  /// No description provided for @libResKindDdc.
  ///
  /// In zh, this message translates to:
  /// **'VDC 滤波器'**
  String get libResKindDdc;

  /// No description provided for @libResKindIr.
  ///
  /// In zh, this message translates to:
  /// **'脉冲响应 (IR)'**
  String get libResKindIr;

  /// No description provided for @libResKindGeneric.
  ///
  /// In zh, this message translates to:
  /// **'资源库'**
  String get libResKindGeneric;

  /// No description provided for @lpLibUserDir.
  ///
  /// In zh, this message translates to:
  /// **'外部目录'**
  String get lpLibUserDir;

  /// No description provided for @lpLibLocalDir.
  ///
  /// In zh, this message translates to:
  /// **'本地库'**
  String get lpLibLocalDir;

  /// No description provided for @noticeEngineNotReady.
  ///
  /// In zh, this message translates to:
  /// **'引擎尚未就绪，稍候再试'**
  String get noticeEngineNotReady;

  /// No description provided for @noticeExclusiveUnavailableVolume.
  ///
  /// In zh, this message translates to:
  /// **'独占不可用：媒体音量为 0，或通知/闹钟流均被系统静音。请确认媒体音量>0、关闭静音/振动后重试'**
  String get noticeExclusiveUnavailableVolume;

  /// No description provided for @noticeExclusiveStartedAlarm.
  ///
  /// In zh, this message translates to:
  /// **'已开始独占处理（通知流受 DND/静音限制，处理音走闹钟流）'**
  String get noticeExclusiveStartedAlarm;

  /// No description provided for @noticeExclusiveStarted.
  ///
  /// In zh, this message translates to:
  /// **'已开始独占处理系统音频'**
  String get noticeExclusiveStarted;

  /// No description provided for @noticeCaptureSelectedApps.
  ///
  /// In zh, this message translates to:
  /// **'已开始处理选中应用（Shizuku）'**
  String get noticeCaptureSelectedApps;

  /// No description provided for @noticeCaptureSystemAudio.
  ///
  /// In zh, this message translates to:
  /// **'已开始处理系统音频'**
  String get noticeCaptureSystemAudio;

  /// No description provided for @noticeCapturePermissionDenied.
  ///
  /// In zh, this message translates to:
  /// **'未授予捕获权限，保持旁路'**
  String get noticeCapturePermissionDenied;

  /// No description provided for @noticeCaptureStartFailed.
  ///
  /// In zh, this message translates to:
  /// **'无法开始捕获：{error}'**
  String noticeCaptureStartFailed(String error);

  /// No description provided for @noticeSystemProcessingStopped.
  ///
  /// In zh, this message translates to:
  /// **'已停止系统级处理，恢复原声'**
  String get noticeSystemProcessingStopped;

  /// No description provided for @noticeRootClassicAttached.
  ///
  /// In zh, this message translates to:
  /// **'已接管系统全局音频（Root 经典模式）'**
  String get noticeRootClassicAttached;

  /// No description provided for @noticeEnhancedOnAllApps.
  ///
  /// In zh, this message translates to:
  /// **'增强模式已开启：未设置名单，将处理全部应用；勾选应用可只处理名单内'**
  String get noticeEnhancedOnAllApps;

  /// No description provided for @noticeEnhancedOnWaiting.
  ///
  /// In zh, this message translates to:
  /// **'增强模式已开启：等待名单内应用播放'**
  String get noticeEnhancedOnWaiting;

  /// No description provided for @noticeEnhancedStillRunning.
  ///
  /// In zh, this message translates to:
  /// **'增强模式仍在运行（守护进程）'**
  String get noticeEnhancedStillRunning;

  /// No description provided for @noticeEnhancedSessionsJoined.
  ///
  /// In zh, this message translates to:
  /// **'增强模式：已接入 {n} 个应用会话'**
  String noticeEnhancedSessionsJoined(int n);

  /// No description provided for @noticeSessionListFailed.
  ///
  /// In zh, this message translates to:
  /// **'获取会话列表失败（su 无响应）'**
  String get noticeSessionListFailed;

  /// No description provided for @noticeModeRootMissing.
  ///
  /// In zh, this message translates to:
  /// **'未检测到 Root 授权：请先在 Root 管理器中允许 AuraDSP 获得 su'**
  String get noticeModeRootMissing;

  /// No description provided for @noticeModeModuleMissing.
  ///
  /// In zh, this message translates to:
  /// **'未检测到系统效果模块：请安装 AuraDSP Engine（Magisk / KSU）模块'**
  String get noticeModeModuleMissing;

  /// No description provided for @noticeModeShizukuMissing.
  ///
  /// In zh, this message translates to:
  /// **'Shizuku 未就绪，Shizuku 模式不可用'**
  String get noticeModeShizukuMissing;

  /// No description provided for @noticeRootEffectDenied.
  ///
  /// In zh, this message translates to:
  /// **'系统拒绝了效果挂载请求，保持原声'**
  String get noticeRootEffectDenied;

  /// No description provided for @noticeRootEffectUnsupported.
  ///
  /// In zh, this message translates to:
  /// **'当前系统不支持该效果挂载方式，保持原声'**
  String get noticeRootEffectUnsupported;

  /// No description provided for @noticeRootEffectFailed.
  ///
  /// In zh, this message translates to:
  /// **'无法挂载系统效果（{code}），保持原声'**
  String noticeRootEffectFailed(String code);

  /// No description provided for @noticeCaptureProjectionStopped.
  ///
  /// In zh, this message translates to:
  /// **'系统已撤销捕获，处理已停止'**
  String get noticeCaptureProjectionStopped;

  /// No description provided for @noticeCaptureMicDenied.
  ///
  /// In zh, this message translates to:
  /// **'未授予录音权限，无法捕获系统音频'**
  String get noticeCaptureMicDenied;

  /// No description provided for @noticeCaptureUnsupportedApi.
  ///
  /// In zh, this message translates to:
  /// **'系统版本过低，不支持应用内捕获（需 Android 10 及以上）'**
  String get noticeCaptureUnsupportedApi;

  /// No description provided for @noticeCaptureBadArgs.
  ///
  /// In zh, this message translates to:
  /// **'捕获参数异常，已中止'**
  String get noticeCaptureBadArgs;

  /// No description provided for @noticeExclusiveMuteFailed.
  ///
  /// In zh, this message translates to:
  /// **'独占失败：无法压零媒体音量，已停止（避免双重音频）'**
  String get noticeExclusiveMuteFailed;

  /// No description provided for @noticeExclusiveUnavailableMuted.
  ///
  /// In zh, this message translates to:
  /// **'独占不可用（通知/闹钟流被系统静音），已停止以避免双重音频'**
  String get noticeExclusiveUnavailableMuted;

  /// No description provided for @noticeExclusiveLost.
  ///
  /// In zh, this message translates to:
  /// **'独占已失效（输出流被系统静音），已停止处理并恢复原声（避免双重音频）'**
  String get noticeExclusiveLost;

  /// No description provided for @noticeCaptureEngineChannels.
  ///
  /// In zh, this message translates to:
  /// **'引擎声道数不是立体声（{code}），无法接入捕获'**
  String noticeCaptureEngineChannels(String code);

  /// No description provided for @noticeCaptureAudioDevice.
  ///
  /// In zh, this message translates to:
  /// **'无法打开系统音频设备：{code}'**
  String noticeCaptureAudioDevice(String code);

  /// No description provided for @noticeCapturePumpFailed.
  ///
  /// In zh, this message translates to:
  /// **'音频泵异常，已停止：{code}'**
  String noticeCapturePumpFailed(String code);

  /// No description provided for @noticeCaptureFailed.
  ///
  /// In zh, this message translates to:
  /// **'捕获失败：{code}'**
  String noticeCaptureFailed(String code);

  /// No description provided for @noticeSystemFxStopped.
  ///
  /// In zh, this message translates to:
  /// **'已停止系统全局效果，恢复原声'**
  String get noticeSystemFxStopped;

  /// No description provided for @noticeSystemFxStoppedIgnored.
  ///
  /// In zh, this message translates to:
  /// **'已停止系统全局效果（释放异常已忽略）'**
  String get noticeSystemFxStoppedIgnored;

  /// No description provided for @noticeSystemFxNeedsApi28.
  ///
  /// In zh, this message translates to:
  /// **'系统全局模式不可用：需要 Android 9（API 28）及以上'**
  String get noticeSystemFxNeedsApi28;

  /// No description provided for @noticeSystemFxEnabled.
  ///
  /// In zh, this message translates to:
  /// **'已启用系统全局效果（就地处理，无双重音频）。仅均衡/低音/压限/限制器生效；与 Poweramp EQ、Wavelet 等全局效果应用互斥'**
  String get noticeSystemFxEnabled;

  /// No description provided for @noticeSystemFxAttachFailed.
  ///
  /// In zh, this message translates to:
  /// **'无法挂载系统全局效果：{error}'**
  String noticeSystemFxAttachFailed(String error);

  /// No description provided for @noticeSystemFxLost.
  ///
  /// In zh, this message translates to:
  /// **'系统全局效果已失效：{error}'**
  String noticeSystemFxLost(String error);

  /// No description provided for @noticeSystemFxUnknownError.
  ///
  /// In zh, this message translates to:
  /// **'未知错误'**
  String get noticeSystemFxUnknownError;

  /// No description provided for @noticeSystemFxUnsupportedApi.
  ///
  /// In zh, this message translates to:
  /// **'系统版本过低（需 Android 9+）'**
  String get noticeSystemFxUnsupportedApi;

  /// No description provided for @noticeSystemFxNoControl.
  ///
  /// In zh, this message translates to:
  /// **'系统未授予效果控制权（可能被其他效果应用占用）'**
  String get noticeSystemFxNoControl;

  /// No description provided for @noticeSystemFxConfigInvalid.
  ///
  /// In zh, this message translates to:
  /// **'参数配置被系统拒绝：{code}'**
  String noticeSystemFxConfigInvalid(String code);

  /// No description provided for @noticeSystemFxPermission.
  ///
  /// In zh, this message translates to:
  /// **'系统拒绝挂载（该机型不允许普通应用挂全局效果）'**
  String get noticeSystemFxPermission;

  /// No description provided for @noticeShizukuGranted.
  ///
  /// In zh, this message translates to:
  /// **'Shizuku 已授权'**
  String get noticeShizukuGranted;

  /// No description provided for @noticeShizukuDenied.
  ///
  /// In zh, this message translates to:
  /// **'Shizuku 授权未通过，Shizuku 模式不可用'**
  String get noticeShizukuDenied;

  /// No description provided for @noticeExclusiveFallbackShizuku.
  ///
  /// In zh, this message translates to:
  /// **'Shizuku 未就绪，已按普通 Rootless 处理全部应用'**
  String get noticeExclusiveFallbackShizuku;

  /// No description provided for @noticeApoFileEffectsOff.
  ///
  /// In zh, this message translates to:
  /// **'已进入 System APO 模式：卷积混响与 DDC 依赖外部文件、此模式下无法加载，已自动关闭'**
  String get noticeApoFileEffectsOff;

  /// No description provided for @noticeApoDetachBeforeSwitchFailed.
  ///
  /// In zh, this message translates to:
  /// **'切换模式前卸载 System APO 失败，已保持 System APO 模式'**
  String get noticeApoDetachBeforeSwitchFailed;

  /// No description provided for @noticeApoDetachBeforeSwitchFailedDetail.
  ///
  /// In zh, this message translates to:
  /// **'切换模式前卸载 System APO 失败，已保持 System APO 模式：{error}'**
  String noticeApoDetachBeforeSwitchFailedDetail(String error);

  /// No description provided for @noticeMonitorOverlapBlocked.
  ///
  /// In zh, this message translates to:
  /// **'监听设备与输入设备重叠，已阻止镜像以防啸叫自激'**
  String get noticeMonitorOverlapBlocked;

  /// No description provided for @noticeVaioMissingOutput.
  ///
  /// In zh, this message translates to:
  /// **'未检测到 AuraVAIO 虚拟声卡端点，无法以 VAIO 输出，请确认驱动已安装'**
  String get noticeVaioMissingOutput;

  /// No description provided for @noticeSameEndpointBlocked.
  ///
  /// In zh, this message translates to:
  /// **'输入与输出为同一端点，回录会自激啸叫，已阻止启动捕获链'**
  String get noticeSameEndpointBlocked;

  /// No description provided for @noticeSameEndpointStopped.
  ///
  /// In zh, this message translates to:
  /// **'输入与输出为同一端点，回录会自激啸叫，已停止捕获链'**
  String get noticeSameEndpointStopped;

  /// No description provided for @noticeDefaultDeviceSameEndpoint.
  ///
  /// In zh, this message translates to:
  /// **'系统默认设备已变更，输入与输出变为同一端点，已停止捕获链以防自激'**
  String get noticeDefaultDeviceSameEndpoint;

  /// No description provided for @noticeRemovedDevicesReset.
  ///
  /// In zh, this message translates to:
  /// **'已移除的设备（{names}）已自动改回默认设备'**
  String noticeRemovedDevicesReset(String names);

  /// No description provided for @noticeVaioDriverRestart.
  ///
  /// In zh, this message translates to:
  /// **'AuraVAIO 驱动已安装；旧驱动尚在内存中，请重启电脑使新驱动完全生效'**
  String get noticeVaioDriverRestart;

  /// No description provided for @noticeApoAutoAttached.
  ///
  /// In zh, this message translates to:
  /// **'System APO 已自动附加到上次使用的设备'**
  String get noticeApoAutoAttached;

  /// No description provided for @noticeApoAutoAttachIncomplete.
  ///
  /// In zh, this message translates to:
  /// **'System APO 自动附加未完成，请在设置页手动附加'**
  String get noticeApoAutoAttachIncomplete;

  /// No description provided for @noticeApoEndpointFallback.
  ///
  /// In zh, this message translates to:
  /// **'所选 APO 端点已消失，已回落到已附加端点「{name}」'**
  String noticeApoEndpointFallback(String name);

  /// No description provided for @noticeApoAllAttached.
  ///
  /// In zh, this message translates to:
  /// **'所勾选端点均已附加'**
  String get noticeApoAllAttached;

  /// No description provided for @noticeApoAttachedCount.
  ///
  /// In zh, this message translates to:
  /// **'已附加 {n} 个端点'**
  String noticeApoAttachedCount(int n);

  /// No description provided for @noticeApoAttachSummary.
  ///
  /// In zh, this message translates to:
  /// **'一键附加完成：成功 {ok} 个，失败 {fail} 个'**
  String noticeApoAttachSummary(int ok, int fail);

  /// No description provided for @noticeApoAttachSummaryShort.
  ///
  /// In zh, this message translates to:
  /// **'一键附加：成功 {ok} 个，失败 {fail} 个'**
  String noticeApoAttachSummaryShort(int ok, int fail);

  /// No description provided for @noticeApoNoCrossedToDetach.
  ///
  /// In zh, this message translates to:
  /// **'没有标叉的端点可卸载：先把要卸载的已附加端点点成叉'**
  String get noticeApoNoCrossedToDetach;

  /// No description provided for @noticeApoDetachedCount.
  ///
  /// In zh, this message translates to:
  /// **'已卸载 {n} 个端点'**
  String noticeApoDetachedCount(int n);

  /// No description provided for @noticeApoDetachSummary.
  ///
  /// In zh, this message translates to:
  /// **'一键卸载完成：成功 {ok} 个，失败 {fail} 个'**
  String noticeApoDetachSummary(int ok, int fail);

  /// No description provided for @noticeApoToolMissing.
  ///
  /// In zh, this message translates to:
  /// **'未找到 apo_config.exe 驱动管理工具'**
  String get noticeApoToolMissing;

  /// No description provided for @noticeApoStatusQueryFailed.
  ///
  /// In zh, this message translates to:
  /// **'APO 状态查询失败（脚本无有效输出）'**
  String get noticeApoStatusQueryFailed;

  /// No description provided for @noticeApoSelectEndpointFirst.
  ///
  /// In zh, this message translates to:
  /// **'请先选择需要附加的音频端点'**
  String get noticeApoSelectEndpointFirst;

  /// No description provided for @noticeApoAttachException.
  ///
  /// In zh, this message translates to:
  /// **'System APO 附加异常: {error}'**
  String noticeApoAttachException(String error);

  /// No description provided for @noticeApoDetachException.
  ///
  /// In zh, this message translates to:
  /// **'System APO 卸载异常: {error}'**
  String noticeApoDetachException(String error);

  /// No description provided for @noticeLiveProgUnsupportedSystemFx.
  ///
  /// In zh, this message translates to:
  /// **'系统全局模式不支持 LiveProg，已保持关闭'**
  String get noticeLiveProgUnsupportedSystemFx;

  /// No description provided for @noticeLiveProgMcUnsupportedSystemFx.
  ///
  /// In zh, this message translates to:
  /// **'系统全局模式不支持多声道 LiveProg，已保持关闭'**
  String get noticeLiveProgMcUnsupportedSystemFx;

  /// No description provided for @noticeFileEffectUnavailableApo.
  ///
  /// In zh, this message translates to:
  /// **'该效果依赖外部文件（卷积 IR / DDC 文件），在 System APO 模式下不可用'**
  String get noticeFileEffectUnavailableApo;

  /// No description provided for @noticeEngineRestarted.
  ///
  /// In zh, this message translates to:
  /// **'引擎已重启，系统音频处理已停止，请重新开启'**
  String get noticeEngineRestarted;

  /// No description provided for @noticeAsioTestSignalInvalid.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 链路下测试信号无效：输入或输出经 ASIO 时不接受软件注入'**
  String get noticeAsioTestSignalInvalid;

  /// No description provided for @noticeAndroidPreviewFailed.
  ///
  /// In zh, this message translates to:
  /// **'Android 试听启动失败：{error}'**
  String noticeAndroidPreviewFailed(String error);

  /// No description provided for @noticeVaioGuardSkipped.
  ///
  /// In zh, this message translates to:
  /// **'上次会话在 VAIO 桥运行期间异常结束，本次已跳过 VAIO 桥自动启动以防崩溃循环；如需使用，请手动重新选择 VAIO 模式。'**
  String get noticeVaioGuardSkipped;

  /// No description provided for @noticeApoFileTransitFailed.
  ///
  /// In zh, this message translates to:
  /// **'System APO 文件效果中转失败：{error}'**
  String noticeApoFileTransitFailed(String error);

  /// No description provided for @noticeApoTelemetryAbsent.
  ///
  /// In zh, this message translates to:
  /// **'System APO 已附加，但引擎遥测持续缺席：若正在播放仍无音效处理，请重新附加或检查驱动（设置页 APO 面板）'**
  String get noticeApoTelemetryAbsent;

  /// No description provided for @noticeApoEngineFaultPassthrough.
  ///
  /// In zh, this message translates to:
  /// **'System APO 引擎故障，已自动退回直通（当前无音频处理）'**
  String get noticeApoEngineFaultPassthrough;

  /// No description provided for @noticeApoEngineLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'System APO 引擎加载失败（阶段 {stage}，错误 {error}），当前无音频处理'**
  String noticeApoEngineLoadFailed(int stage, int error);

  /// No description provided for @noticeApoFileEffectLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'System APO 文件效果加载失败：{error}'**
  String noticeApoFileEffectLoadFailed(String error);

  /// No description provided for @noticeApoWorkerStuck.
  ///
  /// In zh, this message translates to:
  /// **'System APO worker 未及时退出，资源已保留等待安全清理'**
  String get noticeApoWorkerStuck;

  /// No description provided for @noticeAsioBridgeStopped.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 桥已停止：{note}'**
  String noticeAsioBridgeStopped(String note);

  /// No description provided for @noticeAsioBridgeStartFailed.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 桥启动失败：{note}'**
  String noticeAsioBridgeStartFailed(String note);

  /// No description provided for @noticeVaioBridgeStopped.
  ///
  /// In zh, this message translates to:
  /// **'VAIO 桥已停止：{note}'**
  String noticeVaioBridgeStopped(String note);

  /// No description provided for @noticeVaioBridgeStartFailed.
  ///
  /// In zh, this message translates to:
  /// **'VAIO 桥启动失败：{note}'**
  String noticeVaioBridgeStartFailed(String note);

  /// No description provided for @noticeCaptureInterrupted.
  ///
  /// In zh, this message translates to:
  /// **'音频捕获中断（设备断开或被占用），捕获链已停止'**
  String get noticeCaptureInterrupted;

  /// No description provided for @noticeCaptureRateMismatch.
  ///
  /// In zh, this message translates to:
  /// **'输出设备拒绝以当前引擎采样率运行，捕获链未启动'**
  String get noticeCaptureRateMismatch;

  /// No description provided for @noticeOutputOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'输出设备打开失败，捕获链未启动'**
  String get noticeOutputOpenFailed;

  /// No description provided for @noticeCaptureDeviceOpenFailed.
  ///
  /// In zh, this message translates to:
  /// **'捕获设备打开失败，捕获链未启动'**
  String get noticeCaptureDeviceOpenFailed;

  /// No description provided for @noticePdcAutoOff.
  ///
  /// In zh, this message translates to:
  /// **'插件延迟补偿（PDC）已自动关闭：延迟线分配失败'**
  String get noticePdcAutoOff;

  /// No description provided for @noticePluginFaultBypassed.
  ///
  /// In zh, this message translates to:
  /// **'插件故障（槽 {slot}：{category}），已自动旁路；点击该槽的旁路可重试加载'**
  String noticePluginFaultBypassed(int slot, String category);

  /// No description provided for @noticeIsolatedEditorFailed.
  ///
  /// In zh, this message translates to:
  /// **'隔离编辑器打开失败（槽 {slot}）：状态同步失败，参数未改动；请重试或关闭其它编辑器后重开'**
  String noticeIsolatedEditorFailed(int slot);

  /// No description provided for @noticePluginStateTooLargeApo.
  ///
  /// In zh, this message translates to:
  /// **'插件状态超过 512KB 上限，未能同步到 System APO'**
  String get noticePluginStateTooLargeApo;

  /// No description provided for @noticePluginPresetSaveFailed.
  ///
  /// In zh, this message translates to:
  /// **'插件预设保存失败（槽 {slot}）'**
  String noticePluginPresetSaveFailed(int slot);

  /// No description provided for @noticePluginPresetLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'插件预设加载失败（槽 {slot}）'**
  String noticePluginPresetLoadFailed(int slot);

  /// No description provided for @noticeOutputDeviceRecovering.
  ///
  /// In zh, this message translates to:
  /// **'输出设备失效，正在尝试自动恢复…'**
  String get noticeOutputDeviceRecovering;

  /// No description provided for @noticeOutputDeviceRecovered.
  ///
  /// In zh, this message translates to:
  /// **'输出设备已恢复'**
  String get noticeOutputDeviceRecovered;

  /// No description provided for @noticeAsioParamsTruncated.
  ///
  /// In zh, this message translates to:
  /// **'ASIO 参数超限：{n} 项未下发到 DAW，请减少 Liveprog 滑块'**
  String noticeAsioParamsTruncated(int n);

  /// No description provided for @noticePluginOpTimeout.
  ///
  /// In zh, this message translates to:
  /// **'插件操作超时未回执，槽位已解锁，可重试。'**
  String get noticePluginOpTimeout;

  /// No description provided for @noticePluginQuarantineBlocked.
  ///
  /// In zh, this message translates to:
  /// **'{name} 此前挂载曾引发异常崩溃，已被安全隔离保护。再次点击「载入」将强制尝试一次（可能再次崩溃）。'**
  String noticePluginQuarantineBlocked(String name);

  /// No description provided for @noticePluginIncompatible.
  ///
  /// In zh, this message translates to:
  /// **'{name} 与当前 AuraDSP 版本不兼容，无法加载。'**
  String noticePluginIncompatible(String name);

  /// No description provided for @noticePluginProbeCrashQuarantine.
  ///
  /// In zh, this message translates to:
  /// **'插件在挂载前检测中导致宿主崩溃（{error}），已加入隔离名单。再次点击「载入」将强制尝试一次（可能再次崩溃）。'**
  String noticePluginProbeCrashQuarantine(String error);

  /// No description provided for @noticePluginPackageExpanded.
  ///
  /// In zh, this message translates to:
  /// **'已展开「{name}」：包内 {n} 个插件，本次加载第一个。'**
  String noticePluginPackageExpanded(String name, int n);

  /// No description provided for @noticePluginCrashQuarantined.
  ///
  /// In zh, this message translates to:
  /// **'检测到插件上次在挂载时发生崩溃，已自动加入隔离名单以防再次闪退。'**
  String get noticePluginCrashQuarantined;

  /// No description provided for @noticePluginEditorCrashQuarantined.
  ///
  /// In zh, this message translates to:
  /// **'检测到 {n} 个插件上次在打开编辑器后崩溃，已记录到隔离名单；它们仍可加载，关闭时将使用安全 teardown。'**
  String noticePluginEditorCrashQuarantined(int n);

  /// No description provided for @noticePluginUnloadCrashQuarantined.
  ///
  /// In zh, this message translates to:
  /// **'检测到 {n} 个插件上次在卸载时导致崩溃，已记录到隔离名单；它们仍可加载，卸载时将跳过其自身 teardown。'**
  String noticePluginUnloadCrashQuarantined(int n);

  /// No description provided for @noticePluginFileMissing.
  ///
  /// In zh, this message translates to:
  /// **'插件文件不存在或已被移动：{name}。请重新扫描插件，或在「自定义检索目录」中重新添加其所在位置。'**
  String noticePluginFileMissing(String name);

  /// No description provided for @noticePluginLoadFailedDetail.
  ///
  /// In zh, this message translates to:
  /// **'插件加载失败：{name}。文件存在但引擎无法完成初始化，可能是格式不兼容、位数不符或文件已损坏。'**
  String noticePluginLoadFailedDetail(String name);

  /// No description provided for @noticePluginScanAborted.
  ///
  /// In zh, this message translates to:
  /// **'扫描中断：有插件在读取元数据时无响应（已超时跳过），已保留上次扫描结果。可取消「深度遍历」后重试。'**
  String get noticePluginScanAborted;

  /// No description provided for @noticePluginFaultNotFound.
  ///
  /// In zh, this message translates to:
  /// **'找不到插件文件'**
  String get noticePluginFaultNotFound;

  /// No description provided for @noticePluginFaultUnreadable.
  ///
  /// In zh, this message translates to:
  /// **'插件文件不可读'**
  String get noticePluginFaultUnreadable;

  /// No description provided for @noticePluginFaultArchMismatch.
  ///
  /// In zh, this message translates to:
  /// **'插件架构不匹配'**
  String get noticePluginFaultArchMismatch;

  /// No description provided for @noticePluginFaultInitCrash.
  ///
  /// In zh, this message translates to:
  /// **'插件初始化崩溃'**
  String get noticePluginFaultInitCrash;

  /// No description provided for @noticePluginFaultProcessCrash.
  ///
  /// In zh, this message translates to:
  /// **'插件处理崩溃'**
  String get noticePluginFaultProcessCrash;

  /// No description provided for @noticePluginFaultEntryMissing.
  ///
  /// In zh, this message translates to:
  /// **'插件入口缺失'**
  String get noticePluginFaultEntryMissing;

  /// No description provided for @noticePluginFaultLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'插件加载失败'**
  String get noticePluginFaultLoadFailed;

  /// No description provided for @noticeAudioEndpointFallback.
  ///
  /// In zh, this message translates to:
  /// **'音频端点 ({suffix})'**
  String noticeAudioEndpointFallback(String suffix);

  /// No description provided for @noticeDdcLoaded.
  ///
  /// In zh, this message translates to:
  /// **'已加载校准文件'**
  String get noticeDdcLoaded;

  /// No description provided for @libShellRemoveDirConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'移除该目录？'**
  String get libShellRemoveDirConfirmTitle;

  /// No description provided for @libShellRemoveDirConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'只是从列表中移除，不会删除磁盘上的文件。'**
  String get libShellRemoveDirConfirmBody;

  /// No description provided for @libRemove.
  ///
  /// In zh, this message translates to:
  /// **'移除'**
  String get libRemove;

  /// No description provided for @libResetAllConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'当前页签的全部数值将恢复默认值。'**
  String get libResetAllConfirmBody;

  /// No description provided for @libUndo.
  ///
  /// In zh, this message translates to:
  /// **'撤销'**
  String get libUndo;

  /// No description provided for @libReplacedCount.
  ///
  /// In zh, this message translates to:
  /// **'已替换 {n} 处'**
  String libReplacedCount(int n);

  /// No description provided for @libSnippetInserted.
  ///
  /// In zh, this message translates to:
  /// **'已插入代码片段'**
  String get libSnippetInserted;

  /// No description provided for @libEditorFontSmaller.
  ///
  /// In zh, this message translates to:
  /// **'减小字号'**
  String get libEditorFontSmaller;

  /// No description provided for @libEditorFontBigger.
  ///
  /// In zh, this message translates to:
  /// **'增大字号'**
  String get libEditorFontBigger;

  /// No description provided for @libLnCol.
  ///
  /// In zh, this message translates to:
  /// **'[{line}, {col}]'**
  String libLnCol(int line, int col);

  /// No description provided for @libSliderValueInput.
  ///
  /// In zh, this message translates to:
  /// **'输入数值'**
  String get libSliderValueInput;

  /// No description provided for @libSliderValueRange.
  ///
  /// In zh, this message translates to:
  /// **'范围 {min} – {max}'**
  String libSliderValueRange(String min, String max);

  /// No description provided for @libConsoleCleared.
  ///
  /// In zh, this message translates to:
  /// **'输出已清空。'**
  String get libConsoleCleared;

  /// No description provided for @libConsoleErrorExit.
  ///
  /// In zh, this message translates to:
  /// **'[错误] 退出码：{code}'**
  String libConsoleErrorExit(int code);

  /// No description provided for @libConsoleOk.
  ///
  /// In zh, this message translates to:
  /// **'[正常] 脚本编译成功，实时音频流就绪。'**
  String get libConsoleOk;

  /// No description provided for @libConsoleSlidersBound.
  ///
  /// In zh, this message translates to:
  /// **'已绑定滑块：{list}'**
  String libConsoleSlidersBound(String list);

  /// No description provided for @libDspFault.
  ///
  /// In zh, this message translates to:
  /// **'DSP 故障'**
  String get libDspFault;

  /// No description provided for @libDspBypass.
  ///
  /// In zh, this message translates to:
  /// **'DSP 旁路'**
  String get libDspBypass;

  /// No description provided for @libDspActive.
  ///
  /// In zh, this message translates to:
  /// **'DSP 处理中'**
  String get libDspActive;

  /// No description provided for @libDspStandby.
  ///
  /// In zh, this message translates to:
  /// **'DSP 待机'**
  String get libDspStandby;

  /// No description provided for @libPdcLabel.
  ///
  /// In zh, this message translates to:
  /// **'PDC'**
  String get libPdcLabel;

  /// No description provided for @libLatProbing.
  ///
  /// In zh, this message translates to:
  /// **'↻ 测定中'**
  String get libLatProbing;

  /// No description provided for @libLatZeroTip.
  ///
  /// In zh, this message translates to:
  /// **'零算法延迟（直通 / 实时）'**
  String get libLatZeroTip;

  /// No description provided for @libShellCommonGroup.
  ///
  /// In zh, this message translates to:
  /// **'根目录'**
  String get libShellCommonGroup;

  /// No description provided for @libShellSaveNameHint.
  ///
  /// In zh, this message translates to:
  /// **'my-script'**
  String get libShellSaveNameHint;

  /// No description provided for @libShellLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'列表加载失败'**
  String get libShellLoadFailed;

  /// No description provided for @libRetry.
  ///
  /// In zh, this message translates to:
  /// **'重试'**
  String get libRetry;

  /// No description provided for @libClear.
  ///
  /// In zh, this message translates to:
  /// **'清空'**
  String get libClear;

  /// No description provided for @libApoExample.
  ///
  /// In zh, this message translates to:
  /// **'示例'**
  String get libApoExample;

  /// No description provided for @libEditorExpandHeight.
  ///
  /// In zh, this message translates to:
  /// **'展开编辑区'**
  String get libEditorExpandHeight;

  /// No description provided for @libManualCatLanguage.
  ///
  /// In zh, this message translates to:
  /// **'语言结构与段指令'**
  String get libManualCatLanguage;

  /// No description provided for @libManualCatRegisters.
  ///
  /// In zh, this message translates to:
  /// **'音频流寄存器与常量'**
  String get libManualCatRegisters;

  /// No description provided for @libManualCatMath.
  ///
  /// In zh, this message translates to:
  /// **'初等数学与高精计算'**
  String get libManualCatMath;

  /// No description provided for @libManualCatMemory.
  ///
  /// In zh, this message translates to:
  /// **'向量、数组与内存管理'**
  String get libManualCatMemory;

  /// No description provided for @libManualCatSpectral.
  ///
  /// In zh, this message translates to:
  /// **'傅里叶与频域分析 (FFT/STFT)'**
  String get libManualCatSpectral;

  /// No description provided for @libManualCatFilter.
  ///
  /// In zh, this message translates to:
  /// **'滤波器与音频 DSP 模块'**
  String get libManualCatFilter;

  /// No description provided for @libManualCatMatrix.
  ///
  /// In zh, this message translates to:
  /// **'矩阵代数与求解器'**
  String get libManualCatMatrix;

  /// No description provided for @libManualCatAudioIo.
  ///
  /// In zh, this message translates to:
  /// **'音频文件解码与输出 (I/O)'**
  String get libManualCatAudioIo;

  /// No description provided for @libManualCatSystem.
  ///
  /// In zh, this message translates to:
  /// **'字符串、系统与调试'**
  String get libManualCatSystem;

  /// No description provided for @libManualEnglishNote.
  ///
  /// In zh, this message translates to:
  /// **'手册正文暂为英文'**
  String get libManualEnglishNote;

  /// No description provided for @libPathBrowseFailed.
  ///
  /// In zh, this message translates to:
  /// **'打开系统选择器失败，请手动输入路径'**
  String get libPathBrowseFailed;

  /// No description provided for @libChoiceMustPick.
  ///
  /// In zh, this message translates to:
  /// **'请先做出选择'**
  String get libChoiceMustPick;

  /// No description provided for @libCompileEmpty.
  ///
  /// In zh, this message translates to:
  /// **'脚本为空，先写点代码再编译'**
  String get libCompileEmpty;

  /// No description provided for @libScrollLeft.
  ///
  /// In zh, this message translates to:
  /// **'向左滚动分类'**
  String get libScrollLeft;

  /// No description provided for @libScrollRight.
  ///
  /// In zh, this message translates to:
  /// **'向右滚动分类'**
  String get libScrollRight;

  /// No description provided for @libDropdownSelect.
  ///
  /// In zh, this message translates to:
  /// **'请选择'**
  String get libDropdownSelect;

  /// No description provided for @libShellLockedTip.
  ///
  /// In zh, this message translates to:
  /// **'内置只读'**
  String get libShellLockedTip;

  /// No description provided for @libChannelFL.
  ///
  /// In zh, this message translates to:
  /// **'前左'**
  String get libChannelFL;

  /// No description provided for @libChannelFR.
  ///
  /// In zh, this message translates to:
  /// **'前右'**
  String get libChannelFR;

  /// No description provided for @libChannelC.
  ///
  /// In zh, this message translates to:
  /// **'中置'**
  String get libChannelC;

  /// No description provided for @libChannelLFE.
  ///
  /// In zh, this message translates to:
  /// **'低频效果'**
  String get libChannelLFE;

  /// No description provided for @libChannelSL.
  ///
  /// In zh, this message translates to:
  /// **'环绕左'**
  String get libChannelSL;

  /// No description provided for @libChannelSR.
  ///
  /// In zh, this message translates to:
  /// **'环绕右'**
  String get libChannelSR;

  /// No description provided for @libChannelBL.
  ///
  /// In zh, this message translates to:
  /// **'后左'**
  String get libChannelBL;

  /// No description provided for @libChannelBR.
  ///
  /// In zh, this message translates to:
  /// **'后右'**
  String get libChannelBR;

  /// No description provided for @shellPresetOverwriteTitle.
  ///
  /// In zh, this message translates to:
  /// **'覆盖同名预设？'**
  String get shellPresetOverwriteTitle;

  /// No description provided for @shellPresetOverwriteBody.
  ///
  /// In zh, this message translates to:
  /// **'已存在名为「{name}」的用户预设，保存将覆盖它。是否继续？'**
  String shellPresetOverwriteBody(String name);

  /// No description provided for @shellPresetOverwriteAction.
  ///
  /// In zh, this message translates to:
  /// **'覆盖'**
  String get shellPresetOverwriteAction;

  /// No description provided for @shellPresetDiscardTitle.
  ///
  /// In zh, this message translates to:
  /// **'放弃已输入的名称？'**
  String get shellPresetDiscardTitle;

  /// No description provided for @shellPresetDiscardBody.
  ///
  /// In zh, this message translates to:
  /// **'保存框里还有未保存的预设名称，关闭面板将丢失。是否继续？'**
  String get shellPresetDiscardBody;

  /// No description provided for @shellPresetDiscardAction.
  ///
  /// In zh, this message translates to:
  /// **'放弃'**
  String get shellPresetDiscardAction;

  /// No description provided for @shellChainOpenStage.
  ///
  /// In zh, this message translates to:
  /// **'打开该效果'**
  String get shellChainOpenStage;

  /// No description provided for @shellSpectrumRange.
  ///
  /// In zh, this message translates to:
  /// **'范围'**
  String get shellSpectrumRange;

  /// No description provided for @shellSpectrumToPolyline.
  ///
  /// In zh, this message translates to:
  /// **'切换至几何折线模式'**
  String get shellSpectrumToPolyline;

  /// No description provided for @shellSpectrumToSmooth.
  ///
  /// In zh, this message translates to:
  /// **'切换至平滑曲线模式'**
  String get shellSpectrumToSmooth;

  /// No description provided for @shellChannelAll.
  ///
  /// In zh, this message translates to:
  /// **'全部'**
  String get shellChannelAll;

  /// No description provided for @shellVbBus.
  ///
  /// In zh, this message translates to:
  /// **'VB 总线:'**
  String get shellVbBus;

  /// No description provided for @shellPdcLatency.
  ///
  /// In zh, this message translates to:
  /// **'延迟：{value} ms'**
  String shellPdcLatency(String value);

  /// No description provided for @shellFlowTitle.
  ///
  /// In zh, this message translates to:
  /// **'全局信号流顺序'**
  String get shellFlowTitle;

  /// No description provided for @shellFlowActive.
  ///
  /// In zh, this message translates to:
  /// **'{count} 活跃'**
  String shellFlowActive(int count);

  /// No description provided for @shellFlowPlugins.
  ///
  /// In zh, this message translates to:
  /// **'{count} 插件'**
  String shellFlowPlugins(int count);

  /// No description provided for @shellFlowBypassed.
  ///
  /// In zh, this message translates to:
  /// **'{count} 旁路'**
  String shellFlowBypassed(int count);

  /// No description provided for @shellFlowCollapse.
  ///
  /// In zh, this message translates to:
  /// **'收起面板'**
  String get shellFlowCollapse;

  /// No description provided for @shellFlowExpand.
  ///
  /// In zh, this message translates to:
  /// **'显示全景'**
  String get shellFlowExpand;

  /// No description provided for @shellFlowReset.
  ///
  /// In zh, this message translates to:
  /// **'{count}% 复位'**
  String shellFlowReset(int count);

  /// No description provided for @shellFlowResetLabel.
  ///
  /// In zh, this message translates to:
  /// **'复位'**
  String get shellFlowResetLabel;

  /// No description provided for @shellFlowGestureHint.
  ///
  /// In zh, this message translates to:
  /// **'拖拽平移 · 滚轮缩放 · 双击复位'**
  String get shellFlowGestureHint;

  /// No description provided for @shellPowerToBypass.
  ///
  /// In zh, this message translates to:
  /// **'点击旁路（当前处理中）'**
  String get shellPowerToBypass;

  /// No description provided for @shellPowerToStart.
  ///
  /// In zh, this message translates to:
  /// **'点击开启处理（当前旁路）'**
  String get shellPowerToStart;

  /// No description provided for @shellChainPinned.
  ///
  /// In zh, this message translates to:
  /// **'位置由引擎固定'**
  String get shellChainPinned;

  /// No description provided for @fxUndo.
  ///
  /// In zh, this message translates to:
  /// **'撤销'**
  String get fxUndo;

  /// No description provided for @fxApply.
  ///
  /// In zh, this message translates to:
  /// **'应用'**
  String get fxApply;

  /// No description provided for @fxValueRangeHint.
  ///
  /// In zh, this message translates to:
  /// **'范围 {min} – {max}'**
  String fxValueRangeHint(String min, String max);

  /// No description provided for @fxSpatialStageTitle.
  ///
  /// In zh, this message translates to:
  /// **'虚拟 5.0 声场'**
  String get fxSpatialStageTitle;

  /// No description provided for @fxSpatialWidthRoom.
  ///
  /// In zh, this message translates to:
  /// **'宽度 {w}% · 房间 {r}%'**
  String fxSpatialWidthRoom(String w, String r);

  /// No description provided for @fxSpatialEqLoudness.
  ///
  /// In zh, this message translates to:
  /// **'静态能量归一'**
  String get fxSpatialEqLoudness;

  /// No description provided for @fxSpatialOnlyFront.
  ///
  /// In zh, this message translates to:
  /// **'仅 FL/FR'**
  String get fxSpatialOnlyFront;

  /// No description provided for @fxTubeTransfer.
  ///
  /// In zh, this message translates to:
  /// **'传递曲线：{style}'**
  String fxTubeTransfer(String style);

  /// No description provided for @fxTubeHarmonic.
  ///
  /// In zh, this message translates to:
  /// **'谐波频谱'**
  String get fxTubeHarmonic;

  /// No description provided for @fxTubeStyleTriode.
  ///
  /// In zh, this message translates to:
  /// **'三极管'**
  String get fxTubeStyleTriode;

  /// No description provided for @fxTubeStylePentode.
  ///
  /// In zh, this message translates to:
  /// **'五极管'**
  String get fxTubeStylePentode;

  /// No description provided for @fxTubeStyleTape.
  ///
  /// In zh, this message translates to:
  /// **'磁带'**
  String get fxTubeStyleTape;

  /// No description provided for @fxCavityModel.
  ///
  /// In zh, this message translates to:
  /// **'声学腔体模型 · '**
  String get fxCavityModel;

  /// No description provided for @fxCavityActive.
  ///
  /// In zh, this message translates to:
  /// **'模拟中'**
  String get fxCavityActive;

  /// No description provided for @fxCavityStandby.
  ///
  /// In zh, this message translates to:
  /// **'待机'**
  String get fxCavityStandby;

  /// No description provided for @fxCavityHud.
  ///
  /// In zh, this message translates to:
  /// **'RT60 ~{rt}s · 扩散 {diff}% · 阻尼 {damp}%'**
  String fxCavityHud(String rt, String diff, String damp);

  /// No description provided for @fxCavityHudCompact.
  ///
  /// In zh, this message translates to:
  /// **'RT60 ~{rt}s · 阻尼 {damp}%'**
  String fxCavityHudCompact(String rt, String damp);

  /// No description provided for @fxCavityRoom.
  ///
  /// In zh, this message translates to:
  /// **'房间 {room}x'**
  String fxCavityRoom(String room);

  /// No description provided for @fxCavityVol.
  ///
  /// In zh, this message translates to:
  /// **'体积 ~{vol}m³ · 展开 {spread}%'**
  String fxCavityVol(String vol, String spread);

  /// No description provided for @fxIrLinear.
  ///
  /// In zh, this message translates to:
  /// **'线性'**
  String get fxIrLinear;

  /// No description provided for @fxIrLogDb.
  ///
  /// In zh, this message translates to:
  /// **'对数 dB'**
  String get fxIrLogDb;

  /// No description provided for @fxGateLabel.
  ///
  /// In zh, this message translates to:
  /// **'门限'**
  String get fxGateLabel;

  /// No description provided for @fxLimitLabel.
  ///
  /// In zh, this message translates to:
  /// **'限制'**
  String get fxLimitLabel;

  /// No description provided for @fxOn.
  ///
  /// In zh, this message translates to:
  /// **'开'**
  String get fxOn;

  /// No description provided for @fxOff.
  ///
  /// In zh, this message translates to:
  /// **'关'**
  String get fxOff;

  /// No description provided for @fxAgcState.
  ///
  /// In zh, this message translates to:
  /// **'AGC：{state}'**
  String fxAgcState(String state);

  /// No description provided for @fxEqFirInterp.
  ///
  /// In zh, this message translates to:
  /// **'FIR · {interp}'**
  String fxEqFirInterp(String interp);

  /// No description provided for @fxTubeMixComp.
  ///
  /// In zh, this message translates to:
  /// **'混合 {mix}% · 补偿 {comp} dB'**
  String fxTubeMixComp(String mix, String comp);

  /// No description provided for @fxHqOversampling.
  ///
  /// In zh, this message translates to:
  /// **'2x HQ 过采样'**
  String get fxHqOversampling;

  /// No description provided for @fxDyneqAttackLabel.
  ///
  /// In zh, this message translates to:
  /// **'{band} 起音'**
  String fxDyneqAttackLabel(String band);

  /// No description provided for @fxDyneqReleaseLabel.
  ///
  /// In zh, this message translates to:
  /// **'{band} 释放'**
  String fxDyneqReleaseLabel(String band);

  /// No description provided for @fxSelectedSuffix.
  ///
  /// In zh, this message translates to:
  /// **'（已选）'**
  String get fxSelectedSuffix;

  /// No description provided for @fxArbmagCustomHint.
  ///
  /// In zh, this message translates to:
  /// **'自定义曲线在高级区编辑代码'**
  String get fxArbmagCustomHint;

  /// No description provided for @fxClipboardEmpty.
  ///
  /// In zh, this message translates to:
  /// **'剪贴板是空的，没有可粘贴的内容'**
  String get fxClipboardEmpty;

  /// No description provided for @fxSystemFxBlocked.
  ///
  /// In zh, this message translates to:
  /// **'系统音效模式下这个效果不可用，设置都留着'**
  String get fxSystemFxBlocked;

  /// No description provided for @fxCompWeight.
  ///
  /// In zh, this message translates to:
  /// **'权重'**
  String get fxCompWeight;

  /// No description provided for @fxEqInterpFirOnly.
  ///
  /// In zh, this message translates to:
  /// **'仅 FIR 模式可用'**
  String get fxEqInterpFirOnly;

  /// No description provided for @fxExciterModeTanh.
  ///
  /// In zh, this message translates to:
  /// **'模式：tanh（固定）'**
  String get fxExciterModeTanh;

  /// No description provided for @vizResetConfirmTitle.
  ///
  /// In zh, this message translates to:
  /// **'确认复位？'**
  String get vizResetConfirmTitle;

  /// No description provided for @vizResetConfirmBody.
  ///
  /// In zh, this message translates to:
  /// **'当前调谐参数将恢复为出厂默认值，此操作无法撤销。'**
  String get vizResetConfirmBody;

  /// No description provided for @vizResetFollowGlobalBody.
  ///
  /// In zh, this message translates to:
  /// **'当前风格的单独设置将被清除，恢复跟随全局设置，此操作无法撤销。'**
  String get vizResetFollowGlobalBody;

  /// No description provided for @vizLyricsBackToCurrent.
  ///
  /// In zh, this message translates to:
  /// **'回到当前行'**
  String get vizLyricsBackToCurrent;

  /// No description provided for @vizMilkdropLooseCategory.
  ///
  /// In zh, this message translates to:
  /// **'直接导入'**
  String get vizMilkdropLooseCategory;

  /// No description provided for @vizUnknownPreset.
  ///
  /// In zh, this message translates to:
  /// **'未命名预设'**
  String get vizUnknownPreset;

  /// No description provided for @vizNoLyricsLoaded.
  ///
  /// In zh, this message translates to:
  /// **'尚未载入歌词'**
  String get vizNoLyricsLoaded;

  /// No description provided for @vizLrcLoadFailed.
  ///
  /// In zh, this message translates to:
  /// **'这个歌词文件没能读出来，换个 .lrc 文件试试'**
  String get vizLrcLoadFailed;

  /// No description provided for @vizMilkdropImportEmpty.
  ///
  /// In zh, this message translates to:
  /// **'这个文件夹里没有找到 .milk 预设'**
  String get vizMilkdropImportEmpty;

  /// No description provided for @vizNoAudioHint.
  ///
  /// In zh, this message translates to:
  /// **'播放音乐后这里会动起来；没声音时先检查引擎是否已开启'**
  String get vizNoAudioHint;

  /// No description provided for @vizDisplayGoStage.
  ///
  /// In zh, this message translates to:
  /// **'点击进入软件全屏'**
  String get vizDisplayGoStage;

  /// No description provided for @vizDisplayGoImmersive.
  ///
  /// In zh, this message translates to:
  /// **'点击进入仅视效全屏'**
  String get vizDisplayGoImmersive;

  /// No description provided for @vizDisplayGoRestore.
  ///
  /// In zh, this message translates to:
  /// **'点击回到标准布局'**
  String get vizDisplayGoRestore;

  /// No description provided for @setUxConfirmResetTitle.
  ///
  /// In zh, this message translates to:
  /// **'恢复默认配置？'**
  String get setUxConfirmResetTitle;

  /// No description provided for @setUxConfirmResetBody.
  ///
  /// In zh, this message translates to:
  /// **'效果参数立即恢复默认；音频模式与设备路由在下次启动生效。当前配置会被覆盖且无法撤销。预设与插件文件不受影响。'**
  String get setUxConfirmResetBody;

  /// No description provided for @setUxConfirmClearTitle.
  ///
  /// In zh, this message translates to:
  /// **'清除会话记忆？'**
  String get setUxConfirmClearTitle;

  /// No description provided for @setUxConfirmClearBody.
  ///
  /// In zh, this message translates to:
  /// **'下次启动将使用默认设置，不再恢复上次的会话状态。此操作无法撤销。'**
  String get setUxConfirmClearBody;

  /// No description provided for @setUxConfirmApoDetachTitle.
  ///
  /// In zh, this message translates to:
  /// **'卸载已标记的 APO？'**
  String get setUxConfirmApoDetachTitle;

  /// No description provided for @setUxConfirmApoDetachBody.
  ///
  /// In zh, this message translates to:
  /// **'带叉标记的端点将卸载系统音效钩子并还原原始驱动配置，之后这些设备不再有全局音效。'**
  String get setUxConfirmApoDetachBody;

  /// No description provided for @setUxConfirmDriverTitle.
  ///
  /// In zh, this message translates to:
  /// **'卸载虚拟声卡驱动？'**
  String get setUxConfirmDriverTitle;

  /// No description provided for @setUxConfirmDriverBody.
  ///
  /// In zh, this message translates to:
  /// **'卸载后虚拟声卡模式将不可用，需要时可重新安装。接下来还会弹出系统提权确认。'**
  String get setUxConfirmDriverBody;

  /// No description provided for @setUxConfirmAsioTitle.
  ///
  /// In zh, this message translates to:
  /// **'注销 ASIO 驱动？'**
  String get setUxConfirmAsioTitle;

  /// No description provided for @setUxConfirmAsioBody.
  ///
  /// In zh, this message translates to:
  /// **'注销后宿主软件将看不到 AuraDSP ASIO 设备，需要时可重新注册。接下来还会弹出系统提权确认。'**
  String get setUxConfirmAsioBody;

  /// No description provided for @setUxConfirmRemoveDirTitle.
  ///
  /// In zh, this message translates to:
  /// **'移除扫描目录？'**
  String get setUxConfirmRemoveDirTitle;

  /// No description provided for @setUxConfirmRemoveDirBody.
  ///
  /// In zh, this message translates to:
  /// **'将不再扫描 {path} 中的插件。目录本身和里面的文件不会被删除。'**
  String setUxConfirmRemoveDirBody(String path);

  /// No description provided for @setUxClearSearch.
  ///
  /// In zh, this message translates to:
  /// **'清除搜索'**
  String get setUxClearSearch;

  /// No description provided for @setUxClose.
  ///
  /// In zh, this message translates to:
  /// **'关闭'**
  String get setUxClose;

  /// No description provided for @setUxOk.
  ///
  /// In zh, this message translates to:
  /// **'知道了'**
  String get setUxOk;

  /// No description provided for @setUxPathCopied.
  ///
  /// In zh, this message translates to:
  /// **'路径已复制'**
  String get setUxPathCopied;

  /// No description provided for @setUxCopyPath.
  ///
  /// In zh, this message translates to:
  /// **'复制路径'**
  String get setUxCopyPath;

  /// No description provided for @setUxDiagFmtResyncs.
  ///
  /// In zh, this message translates to:
  /// **'格式重同步次数'**
  String get setUxDiagFmtResyncs;

  /// No description provided for @setUxDiagPhaseResyncs.
  ///
  /// In zh, this message translates to:
  /// **'相位校正次数'**
  String get setUxDiagPhaseResyncs;

  /// No description provided for @setUxDiagParamsFailed.
  ///
  /// In zh, this message translates to:
  /// **'参数应用失败次数'**
  String get setUxDiagParamsFailed;

  /// No description provided for @setUxDiagProc.
  ///
  /// In zh, this message translates to:
  /// **'处理调用 {proc} 次 · 输入 {input} · 输出 {output} · 最大差 {diff}'**
  String setUxDiagProc(String proc, String input, String output, String diff);

  /// No description provided for @setUxApoStateNone.
  ///
  /// In zh, this message translates to:
  /// **'未附加，点按加入待附加'**
  String get setUxApoStateNone;

  /// No description provided for @setUxApoStateQueued.
  ///
  /// In zh, this message translates to:
  /// **'待附加，点按取消'**
  String get setUxApoStateQueued;

  /// No description provided for @setUxApoStateAttached.
  ///
  /// In zh, this message translates to:
  /// **'已附加生效，点按标记待卸载'**
  String get setUxApoStateAttached;

  /// No description provided for @setUxApoStateLocked.
  ///
  /// In zh, this message translates to:
  /// **'已标记待卸载，点按取消标记'**
  String get setUxApoStateLocked;

  /// No description provided for @setUxModeUnavailableRoot.
  ///
  /// In zh, this message translates to:
  /// **'此模式需要 Root 权限，当前设备未检测到。'**
  String get setUxModeUnavailableRoot;

  /// No description provided for @setUxModeUnavailableModule.
  ///
  /// In zh, this message translates to:
  /// **'此模式需要先安装配套模块。'**
  String get setUxModeUnavailableModule;

  /// No description provided for @setUxModeUnavailableShizuku.
  ///
  /// In zh, this message translates to:
  /// **'此模式需要 Shizuku 正在运行并授权。'**
  String get setUxModeUnavailableShizuku;

  /// No description provided for @eqGain.
  ///
  /// In zh, this message translates to:
  /// **'增益'**
  String get eqGain;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ja', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ja':
      return AppLocalizationsJa();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
