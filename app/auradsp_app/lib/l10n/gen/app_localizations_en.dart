// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'AuraDSP';

  @override
  String get navHome => 'Home';

  @override
  String get navEffects => 'Effects';

  @override
  String get navVisualizer => 'Visualizer';

  @override
  String get navSettings => 'Settings';

  @override
  String get stateProcessing => 'Processing';

  @override
  String get stateBypass => 'Bypass';

  @override
  String get stateError => 'Error';

  @override
  String get stateIdle => 'Idle';

  @override
  String get routingChFl => 'Front Left';

  @override
  String get routingChFr => 'Front Right';

  @override
  String get routingChC => 'Center';

  @override
  String get routingChLfe => 'Subwoofer';

  @override
  String get routingChSl => 'Surround L';

  @override
  String get routingChSr => 'Surround R';

  @override
  String get routingChBl => 'Back L';

  @override
  String get routingChBr => 'Back R';

  @override
  String routingSelectedCount(int count, int total) {
    return '$count/$total Selected';
  }

  @override
  String get routingStereoPathSummary => 'Direct (Stereo/Matrix Path)';

  @override
  String get routingStereoPathHint =>
      'Current path is stereo or matrix downmix; all channels are processed together and channel masks are inactive.';

  @override
  String get flfrOnlyHint =>
      'Applies to the front FL/FR pair only (surrounds and LFE pass through in discrete multichannel)';

  @override
  String get channelRouting => 'Channel Routing';

  @override
  String get routingPresetAll => 'All';

  @override
  String get routingPresetFront => 'Front Only';

  @override
  String get routingPresetBack => 'Back Only';

  @override
  String get routingPresetStereo => 'Stereo';

  @override
  String get routingPresetNoLfe => 'No LFE';

  @override
  String get routingPresetSurround => 'Surround';

  @override
  String get routingPresetHeight => 'Height only';

  @override
  String get channelCount => 'Channel Count';

  @override
  String get channelCountHint =>
      'Auto follows your input and output devices. You can also lock it to 2.0 / 4.0 / 5.1 / 7.1.';

  @override
  String get channelCountAuto => 'Auto';

  @override
  String channelCountAutoDesc(int count) {
    return 'Auto-negotiating · currently $count channels';
  }

  @override
  String channelCountClampedDesc(int count) {
    return 'The current output path supports up to $count channels (limited by the endpoint/device format); higher settings won\'t take effect.';
  }

  @override
  String get setConnStatus => 'Connection';

  @override
  String get setConnActive => 'Connected';

  @override
  String get setConnIdle => 'Not connected (waiting for Voicemeeter)';

  @override
  String get setVbNotEnabled => 'Voicemeeter not enabled';

  @override
  String get setDeviceDisconnected => 'Device not connected';

  @override
  String get setEndpointShort => 'Endpoint';

  @override
  String setEndpointWithId(String shortId) {
    return 'Audio endpoint ($shortId)';
  }

  @override
  String setOfflineSuffix(String name) {
    return '$name [offline/not connected]';
  }

  @override
  String get setDefaultEndpoint => 'Default audio endpoint (Default Render)';

  @override
  String get setNoEndpoint => 'No audio endpoint available';

  @override
  String get setApoAttached => 'Attached (starts when something plays)';

  @override
  String get setProcessing => 'Processing...';

  @override
  String get setApoRegistered =>
      'System APO hook registered on the target device; service synced';

  @override
  String get setApoAttachFailed => 'APO attach incomplete';

  @override
  String get setApoUnregistered =>
      'APO hook safely removed; original audio drivers restored';

  @override
  String get setApoUnregisterFailed => 'APO uninstall incomplete';

  @override
  String get setCompositeSlot => 'Composite slot';

  @override
  String get apoCompositeTip =>
      'The composite slot can only be chosen before attaching; detach first to change it.';

  @override
  String get setRefreshStatus => 'Refresh status';

  @override
  String get setApoSafetyNote =>
      'Don\'t worry: every change is snapshot-protected, and uninstalling restores your original driver setup completely.';

  @override
  String get apoModeHint =>
      'Pick the target device here first, then press Attach below to actually apply it (Detach removes it). Checking a device also selects it; meters and visuals follow the selected device.';

  @override
  String get apoSwitchDetachTitle => 'Uninstalling System APO';

  @override
  String get apoSwitchDetachHint =>
      'The mode switch first uninstalls the APO. Mode options stay locked until it finishes; the switch then applies automatically.';

  @override
  String get apoEngineNoteActive =>
      'Processing: sound through this device is handled by AuraDSP in real time (the plugin chain doesn\'t run in APO mode).';

  @override
  String apoEngineDetail(String rate, String ch, String n) {
    return 'Engine actual: $rate Hz · $ch ch · $n parameters in effect';
  }

  @override
  String get apoEngineNoteWaiting =>
      'APO attached; the engine is still getting ready, and sound passes through until it is.';

  @override
  String get apoEngineNoteFault =>
      'The engine ran into a problem and switched back to pass-through; system sound is unaffected. Attach again, or restart the app and retry.';

  @override
  String get apoEngineNoteLoadFailed =>
      'APO is attached, but the engine couldn\'t start, so sound passes through for now. Check the install is complete, then attach again or reinstall.';

  @override
  String setApoHeartbeat(int sr, int frames) {
    return 'Heartbeat OK ($sr Hz · $frames frames)';
  }

  @override
  String setDriverOffline(String name) {
    return '$name [not detected/offline]';
  }

  @override
  String setVaioReady(String track) {
    return 'auravaio kmdf $track driver ready (sysvad)';
  }

  @override
  String get setVaioMissing =>
      'AuraVAIO virtual sound card driver not detected';

  @override
  String get setVaioGuardPaused =>
      'The last session didn\'t exit cleanly, so the VAIO bridge won\'t auto-start (crash protection)';

  @override
  String get setVaioStartAnyway => 'Start anyway';

  @override
  String get setVaioUnknown => 'Not detected';

  @override
  String get vaioStatusNotInstalled => 'Not installed';

  @override
  String get vaioStatusLoadFailed => 'Load failed';

  @override
  String vaioStatusReady(String track) {
    return '$track driver ready';
  }

  @override
  String get setInstallDriverUac => 'Install driver (UAC)';

  @override
  String get setInstallDriverUacPrompt =>
      'Requesting administrator permission; please approve the system prompt to install the driver…';

  @override
  String get setVaioInstallOk =>
      'AuraVAIO driver installed and verified successfully!';

  @override
  String get setVaioInstallUnverified =>
      'Installed, but no AuraVAIO device shows up — most likely test signing is off and the driver can\'t load. Turn test signing on and retry.';

  @override
  String get setDriverInstallFailed => 'Driver installation incomplete';

  @override
  String get setUninstallDriver => 'Uninstall driver';

  @override
  String get setVaioUninstallOk => 'AuraVAIO driver uninstalled successfully';

  @override
  String get setVaioUninstallUnverified =>
      'Driver uninstall had no effect: AuraVAIO device is still detected';

  @override
  String get setDriverUninstallFailed => 'Uninstall incomplete';

  @override
  String get setRedetect => 'Detect';

  @override
  String get setWasapiDesc =>
      'Uses the system\'s built-in WASAPI audio engine; no extra driver needed';

  @override
  String get setRefreshDevice => 'Detect';

  @override
  String get setAsioRegisterUac => 'Register driver (UAC)';

  @override
  String get setAsioRegisterPrompt =>
      'Requesting administrator permission to register the virtual driver…';

  @override
  String get setAsioRegisterOk =>
      'Virtual ASIO driver registered — you can now pick it in your music software';

  @override
  String get setAsioRegisterFailed =>
      'Registration failed; retry with administrator privileges';

  @override
  String get setAsioUnregisterOk => 'Virtual ASIO driver unregistered';

  @override
  String get setAsioUnregisterFailed =>
      'Unregister failed; retry with administrator privileges';

  @override
  String get gateHintThreshold =>
      'Background noise below this level is attenuated. Too high eats quiet tails; too low and the gate barely acts.';

  @override
  String get gateHysteresis => 'Hysteresis';

  @override
  String get gateHintHysteresis =>
      'Level gap between opening and closing; prevents chatter at the threshold so the gate stays stable through vocal dynamics.';

  @override
  String get gateRange => 'Range';

  @override
  String get gateHintRange =>
      'Maximum attenuation when fully closed. -60 dB is silence; -12…-24 dB keeps natural ambience and avoids a digital-dead feel.';

  @override
  String get gateHold => 'Hold';

  @override
  String get gateHintHold =>
      'Milliseconds to stay fully open after the signal drops below the close threshold; avoids cutting pauses or drum tails.';

  @override
  String get gateHintAttack =>
      'How fast the gate opens after crossing the open threshold. Too slow eats attacks; too fast can click.';

  @override
  String get gateHintRelease =>
      'Time to close smoothly to the range floor after hold; longer values give a more natural fade.';

  @override
  String get gateHintSidechain =>
      'Automatic loudness compensation for the gate output.';

  @override
  String get gateHintDeess =>
      'Dynamically tames sibilance (s/sh/ch) while keeping low-end body.';

  @override
  String get gateHintDeessFreq =>
      'Sidechain band used to detect sibilance. Heavy sibilance → lower; dull → higher.';

  @override
  String get gateHintDeessAmount =>
      'Sibilance reduction strength; only the high band is attenuated.';

  @override
  String get gateHintDeessThreshold =>
      'Sibilance detector threshold in dBFS. Lower values trigger more easily for stronger reduction.';

  @override
  String get gateHintAutoGain =>
      'Compensates the level drop caused by gating in real time.';

  @override
  String get compThreshold => 'Threshold';

  @override
  String get compHintThreshold =>
      'Center threshold for compression. The soft knee starts at threshold − knee/2; below that audio is untouched, above it is reduced by the ratio.';

  @override
  String get compRatio => 'Ratio';

  @override
  String get compKnee => 'Knee';

  @override
  String get compHintKnee =>
      '0 = hard knee; increasing it softens the compression transition around the threshold.';

  @override
  String get compAttack => 'Attack';

  @override
  String get compHintAttack =>
      'How fast compression engages. Shorter catches transients; longer can miss impacts.';

  @override
  String get compRelease => 'Release';

  @override
  String get compModeClassic => 'Classic';

  @override
  String get compMode => 'Mode';

  @override
  String get compModeHint =>
      'Classic applies one global setting; Crossover configures bands 1–7 independently. Threshold sets where compression begins, Ratio sets how strong it is, Attack and Release set how fast it responds.';

  @override
  String get compBandSection => 'Bands';

  @override
  String get compBandFrequency => 'Frequency';

  @override
  String get compHintBandFrequency =>
      'Frequency position of this band; neighboring band frequencies are kept in order.';

  @override
  String get compModeCrossover => 'Crossover';

  @override
  String get compGlobalGroup => 'Global';

  @override
  String get compAdvanced => 'Advanced';

  @override
  String get compAutoGainCard => 'Auto Gain';

  @override
  String get compChannelRoutingCard => 'Channel Routing';

  @override
  String get compChannelMode => 'Routing Mode';

  @override
  String get compChannelModeChannel => 'Per Channel';

  @override
  String get compChannelModePair => 'Per Pair';

  @override
  String get compSystemFxPartialHint =>
      'System-wide mode syncs threshold, ratio, knee, attack, and release only. Other controls have no system counterpart and are disabled.';

  @override
  String get compScHpf => 'Sidechain HPF';

  @override
  String get compHintScHpf =>
      'Detector-only high-pass: sound below this frequency does not trigger compression; 0 = off.';

  @override
  String get compQuickHintMultiband =>
      'Multiband: per-band threshold/ratio/attack/release; knee/Mix/output stay global.';

  @override
  String compMultibandSummary(int n) {
    return 'Multiband · $n bands active';
  }

  @override
  String get compMultibandCardHint =>
      'Global threshold/ratio/attack/release are bypassed in multiband mode; edit per-band values in Expert.';

  @override
  String get compMultiband => 'Multiband compressor';

  @override
  String get compMultibandUnsupported =>
      'True multiband is not available in Android system effects yet; use desktop/Windows.';

  @override
  String compBandLabel(int n) {
    return 'Band $n';
  }

  @override
  String get compBandEnable => 'Enable';

  @override
  String get compBandSolo => 'Solo';

  @override
  String get compBandMute => 'Mute';

  @override
  String get compBandWeightIgnored =>
      'Multiband mode uses per-band parameters; the single-band spectral weight graph is hidden.';

  @override
  String get compMix => 'Mix';

  @override
  String get compHintMix =>
      '100% is fully wet (compressed output only); lowering it blends in the dry signal for parallel compression.';

  @override
  String get compHintRatio =>
      'Ratio sets the compressed slope: 4.0 means every 4 dB above threshold produces only 1 dB more output; band weights scale the actual slope.';

  @override
  String get compHintBandRatio =>
      'Ratio for this band: 4.0 means every 4 dB above threshold produces only 1 dB more output; the summary folds in this band\'s weight.';

  @override
  String compRatioEffective(String effective, String ratio, String weight) {
    return 'Effective ratio $effective:1 (global $ratio:1 × average band weight $weight; negative compresses, positive expands)';
  }

  @override
  String get compHintRelease =>
      'Recovery speed after compression. Short = more agile, punchier transients; long = smoother and more transparent.';

  @override
  String get compHintBandwidth =>
      'Frequency-analysis resolution. Coarse responds fastest (electronic/pop); precise separates bands better (vocals, instruments).';

  @override
  String get compHintTiming =>
      'Filter time-constant strategy. Transient keeps micro-dynamics; Balanced is general purpose; Zero-latency adds no buffering delay.';

  @override
  String get compBandsTitle => 'Per-band dynamics trim (7 bands)';

  @override
  String get compHintBands =>
      'Customize center frequency and compression/expansion weight per band. The weight multiplies the global threshold/ratio amount; there is no per-band threshold (negative = compress, positive = expand).';

  @override
  String get compBandsFlatWarning =>
      'All band weights are 0 — the compressor produces no gain reduction.';

  @override
  String get compBandsRestoreDefault => 'Restore default bands';

  @override
  String get bandSub => 'Sub';

  @override
  String get bandLow => 'Low';

  @override
  String get bandLowMid => 'Low-mid';

  @override
  String get bandMid => 'Mid';

  @override
  String get bandHighMid => 'High-mid';

  @override
  String get bandHigh => 'High';

  @override
  String get bandUltra => 'Ultra-high';

  @override
  String get compBandFreq => 'Center frequency';

  @override
  String get compBandAmount => 'Compress / expand';

  @override
  String get compHintBandAmount =>
      'Negative compresses, positive expands. Default -0.35.';

  @override
  String get eelUnclosedString => 'Unclosed string (spans lines)';

  @override
  String eelUnmatchedClose(String ch) {
    return 'Unexpected \"$ch\" (no matching opener)';
  }

  @override
  String get eelBlockCommentUnclosed => 'Block comment not closed (missing */)';

  @override
  String eelUnclosedQuote(String ch, int line, int col) {
    return '\"$ch\" not closed (started at line $line, col $col)';
  }

  @override
  String get eelMissingInit =>
      'Missing @init section (engine will refuse to compile)';

  @override
  String get eelMissingSample =>
      'Missing @sample section (engine will refuse to compile)';

  @override
  String get eelEmptyInit =>
      'Empty @init section (@init requires at least one statement or variable initialization)';

  @override
  String get eelEmptySample =>
      'Empty @sample section (output will be silent) — sure this is intended?';

  @override
  String eelReadonlyAssign(String name) {
    return '$name is read-only; assignment has no effect';
  }

  @override
  String get ioNoInputDevices => 'No input devices available';

  @override
  String get ioRefreshDevice => 'Refresh devices';

  @override
  String get ioLoopbackDesc =>
      'Default loopback mode: captures the system main playback endpoint in real time';

  @override
  String get ioExclusiveDesc =>
      'Low-latency WASAPI exclusive/shared capture from the selected hardware/virtual port';

  @override
  String get ioInputLabel => 'Input';

  @override
  String get ioVaioEndpointDesc => 'AuraVAIO virtual input (Stereo / 7.1)';

  @override
  String ioVaioEndpointDescLayout(String layout) {
    return 'AuraVAIO virtual input endpoint ($layout)';
  }

  @override
  String get ioWorkFormat => 'Working format';

  @override
  String ioWorkFormatValue(int bits, String rate) {
    return '$bits bit / $rate';
  }

  @override
  String get ioChannelStatus => 'Channel status';

  @override
  String get ioVaioActive => 'Active';

  @override
  String get ioVaioReady => 'Ready';

  @override
  String get ioVaioGuideShort =>
      'In system sound settings or your player, set the output to AuraVAIO.';

  @override
  String get ioAsioChannelLabel => 'Input channels';

  @override
  String get ioAsioActive => 'Music software connected, streaming';

  @override
  String get ioAsioWait => 'Waiting for music software (not open yet)';

  @override
  String get ioAsioGuide =>
      'In your music software (FL Studio / Cubase / Reaper / Ableton), pick \"AuraDSP Driver\" as the audio device and your project audio will be routed here.';

  @override
  String get ioModeLabel => 'Mode';

  @override
  String get ioNoOutputDevices => 'No output devices available';

  @override
  String get ioNoAvailableSoundCard => 'No sound card available';

  @override
  String get ioInputOverriddenByVaio =>
      'The VAIO bridge is driving the chain right now, so this input choice has no effect. Point your player\'s output at the AuraVAIO device instead.';

  @override
  String get ioOnlyVirtualOutputs =>
      'Only virtual outputs (no physical sound card)';

  @override
  String get ioPhysicalOutput => 'Physical output';

  @override
  String get ioAutoSelect => 'Auto select (non-AuraVAIO)';

  @override
  String get ioNoPhysicalOutputs => 'No physical output devices available';

  @override
  String get ioProcessedFrames => 'Frames processed';

  @override
  String get ioOutputLabel => 'Output';

  @override
  String get ioAsioHwOutput => 'AuraDSP ASIO Client hardware output';

  @override
  String get ioChannelMap => 'Channel mapping';

  @override
  String ioChannelPair(int p1, int p2) {
    return 'Channel $p1 / $p2';
  }

  @override
  String get ioOutputStatus => 'Output status';

  @override
  String get ioAsioPassthrough =>
      'Hardware passthrough monitoring (ultra-low latency)';

  @override
  String get ioAsioReadyStatus => 'Ready (waiting for a driver session)';

  @override
  String get catInput => 'Input';

  @override
  String get catTone => 'Tone';

  @override
  String get catEq => 'EQ';

  @override
  String get catStage => 'Field';

  @override
  String get catSpace => 'Spatial Effects';

  @override
  String get catStereo => 'Stereo';

  @override
  String get catOutput => 'Output';

  @override
  String get catEffect => 'FX';

  @override
  String get arbmagMinPoints =>
      'Need at least 2 valid points (freq gain dB; …)';

  @override
  String arbmagGraphicEqInvalid(String err) {
    return 'Invalid GraphicEQ: $err';
  }

  @override
  String arbmagReadFailed(String err) {
    return 'Failed to read file: $err';
  }

  @override
  String arbmagPoints(int n) {
    return '$n points';
  }

  @override
  String arbmagNodes(int count) {
    return '$count nodes loaded';
  }

  @override
  String get bassHintIntensity =>
      'Adds low-end weight and punch. Higher = deeper bass; raise moderately to avoid boomy highs.';

  @override
  String get bassHintFrequency =>
      'Upper limit of the bass boost. Audio below it is thickened; 60–120 Hz is a good range.';

  @override
  String get irEnvelope => 'Impulse envelope';

  @override
  String get irMirrorR => 'R (mirrored)';

  @override
  String get convHintMix =>
      'Convolution reverb mix. 0% is dry; 100% fully immerses in the sampled space.';

  @override
  String get xfHintPreset =>
      'Switch between classic headphone crossfeed presets or custom tuning; removes the in-head effect for natural speaker staging.';

  @override
  String get xfHintCustom =>
      'Fine-tune the crossfeed low-pass cutoff and feed level.';

  @override
  String get xfHintCutoff =>
      'Crossfeed low-pass cutoff (300–2000 Hz). Higher = wider band fed to the opposite channel.';

  @override
  String get xfHintFeed =>
      'Low-band crossfeed attenuation (1.0–15.0 dB). Lower = more feed, wider stage; higher = subtler crossfeed.';

  @override
  String get dqHintAttack =>
      'How fast a band compresses after crossing threshold. Too slow eats transients; too fast can click.';

  @override
  String get dqHintRelease =>
      'How fast the band releases after dropping below threshold. Too short pumps; too long holds.';

  @override
  String get dqShapeNote => 'Mid is a bell shape; Low/High use shelf slopes.';

  @override
  String get dqHintStaticGain =>
      'Static base gain, always active; the dynamic part only attenuates.';

  @override
  String get dqHintRange =>
      'Maximum extra attenuation once over threshold. 0 = pure static shaping.';

  @override
  String get dqHintThreshold =>
      'Band envelope level where dynamic attenuation starts. Too low over-triggers; too high never acts.';

  @override
  String get dqIndepTiming => 'Independent dynamic timing';

  @override
  String get dqHintBandAttack => 'Attack time dedicated to this band.';

  @override
  String get dqHintBandRelease => 'Release time dedicated to this band.';

  @override
  String get filterHintModes =>
      'HP cuts below, LP cuts above, BP passes centered on this frequency.';

  @override
  String get filterHintResonance =>
      'Resonance strength. It sets BP bandwidth; HP/LP only peak at the corner.';

  @override
  String get haasHintDelay =>
      'Delayed side 0–25 ms (Haas offset). ~12 ms widens the stage; beyond that it becomes echo.';

  @override
  String get haasHintWet =>
      'Wet (delayed difference) ratio. Lower keeps vocals centered; mono devices stay compatible.';

  @override
  String inputGainTip(String label, String gain) {
    return '$label: $gain dB\ndrag to fine-tune · double-click to reset';
  }

  @override
  String get inputReset100 => 'Reset 100%';

  @override
  String inputFinal(String desc) {
    return 'Final: $desc';
  }

  @override
  String get inputResetHint => 'Double-click or tap to restore 100%';

  @override
  String get loudnessHint =>
      'Auto boosts lows and highs at quiet levels, transparent when loud';

  @override
  String get postHintGain =>
      'Global output level trim, applied BEFORE the limiter. With the limiter on, raising it is absorbed by the ceiling (the LIMIT meter drops); with the limiter off it is a pure output gain.';

  @override
  String get postCeiling => 'Ceiling';

  @override
  String get postHintCeiling =>
      'Mastering-grade lookahead ceiling. Transients above it are transparently reduced, preventing clipping and true-peak (ISP) overs.';

  @override
  String get postRelease => 'Release';

  @override
  String get postHintRelease =>
      'Limiter envelope release. Short = tight and punchy; long = smooth without pumping.';

  @override
  String get postLookahead => '1.5 ms lookahead';

  @override
  String get postHintLookahead =>
      '1.5 ms adaptive smoothing lookahead. On = broadcast-grade distortion-free peak control; off = zero-latency esports/monitoring mode.';

  @override
  String get postStereoLink => 'Stereo link';

  @override
  String get postHintStereoLink =>
      'Links both channels, limiting on the louder side to keep the image from wandering on big transients.';

  @override
  String get reverbHintMix =>
      'Reverb level ratio. Higher = more spacious, hall-like ambience.';

  @override
  String get reverbHintSize =>
      'Simulated room size. Larger = wider stage and longer reflection gaps.';

  @override
  String get reverbHintDecay => 'Reverb decay time. Higher = longer tails.';

  @override
  String get reverbHintWidth =>
      'Stereo width applied to the reverb wet difference: 1.0 keeps the original width; above 1.0 the M/S side component is amplified, up to 2.0.';

  @override
  String get reverbHintDamp =>
      'High-frequency damping. Higher = warmer; lower = brighter.';

  @override
  String get reverbHintDry =>
      'Dry signal retention; keeps vocals articulate and solid.';

  @override
  String get reverbHintWidthMc =>
      'Multichannel FDN width: only FL/FR, SL/SR and BL/BR are widened; C and LFE stay untouched.';

  @override
  String get reverbEngineLabel => 'Engine';

  @override
  String get reverbEngineStereo => 'Stereo';

  @override
  String get reverbEngineMc => 'Multichannel FDN';

  @override
  String get reverbEngineOff => 'Off';

  @override
  String get reverbEngineInfo =>
      'Reverb automatically adapts to the channel topology: stereo and binaural paths use classic dual-channel diffusion reverb, while discrete multichannel configurations engage an 8-delay-line Feedback Delay Network (FDN).';

  @override
  String get reverbLfe => 'LFE into reverb';

  @override
  String get reverbLfeInfo =>
      'Sends LFE through a 120 Hz low-pass at -6 dB into the multichannel reverb; the wet return is low-passed again. Ignored on the stereo path.';

  @override
  String get reverbPredelay => 'Pre-delay';

  @override
  String get reverbPredelayInfo =>
      'Delay before the reverb (0–100 ms), added to the preset\'s base pre-delay; custom mode starts from 0.';

  @override
  String reverbLegacyPreset(int id) {
    return 'Legacy preset $id';
  }

  @override
  String get spatialHintRoom =>
      'Early-reflection volume of the simulated room. Higher values place reflections later and widen the space; late reverb stays in the reverb card.';

  @override
  String get spatialHintWidth =>
      'Virtual source spread (stereo virtual and multichannel binaural; height layer included); moderate settings keep the sound full.';

  @override
  String get spatialHintFocus =>
      'Controls center-vocal focus. Moderate boost keeps vocals centered and clear above the surrounds.';

  @override
  String get spatialHintGain =>
      'Output gain trim on top of static equal-energy normalization (-12…+6 dB).';

  @override
  String get spatialHintLoudness =>
      'Optional auto gain (off by default): slow RMS balancing of this component so spatialization does not change overall loudness; not a measured equal-loudness calibration.';

  @override
  String get stereoHintWidth =>
      'Stretches the stereo image. Moderate stretch = out-of-head speaker feel; too much thins the center.';

  @override
  String get tubeHintColor =>
      'Classic tube even-harmonic saturation; warm, filmic tone that removes digital harshness.';

  @override
  String get tubeHintTrim =>
      'Manual level trim after tube coloration, wet path only. Use it to match loudness when switching modes.';

  @override
  String get tubeTriode => 'TRIODE (even harmonics)';

  @override
  String get tubePentode => 'PENTODE (odd harmonics)';

  @override
  String get tubeTape => 'TAPE (warm tape)';

  @override
  String get noAvailableDevice => 'No device available';

  @override
  String get vbBuses => 'VB buses (off = passthrough)';

  @override
  String get vbPluginTooltip =>
      'Checked = plugins process this bus (built-in effects are unaffected)';

  @override
  String get vbPluginLockedHint =>
      'Plugins don\'t run while this bus\'s processing is off (settings are kept; they resume the moment you turn it on)';

  @override
  String get vbAutoProtect => 'Auto over-budget protection';

  @override
  String get vbProtectHint =>
      'Each buffer cycle leaves very little time for processing (128 frames at 48 kHz is only about 2.7 ms). If effects and plugins keep overrunning, the heavy plugins are automatically kept only on the bus you\'re monitoring and the rest pass through, to avoid crackles and dropouts; everything restores itself once the load drops.';

  @override
  String get vbProtectActiveTag => 'Protection Active';

  @override
  String get shelfHint =>
      'Lift or cut everything below the corner; fixes thin recordings or boomy lows';

  @override
  String get shelfFreq => 'Gain Frequency';

  @override
  String get shelfGain => 'Gain';

  @override
  String get bassShapingTitle => 'Bass Shaping';

  @override
  String get shelfFreqTooltip =>
      'Cutoff frequency for the low-shelf filter (40–400Hz); boosts or cuts everything below';

  @override
  String get shelfGainTooltip =>
      'Gain boost or cut below the cutoff frequency (-15 to +15dB). Boosts body or tightens rumble';

  @override
  String get bassmonoFreqTooltip =>
      'Frequencies below this cutoff (20–300Hz) are summed to mono to prevent phase cancellation and muddy bass';

  @override
  String get bassShapingMasterHint => 'Master: active when either module is on';

  @override
  String get bassShelfModule => 'Low Shelf';

  @override
  String get bassMonoModule => 'Bass Mono';

  @override
  String get bassMonoDesc =>
      'Sums bass below the crossover to mono to remove phase cancellation and muddiness.';

  @override
  String get channelSelection => 'Channel Selection';

  @override
  String get bassShelfRoutingHint =>
      'Select channels to apply low-shelf filtering. Unselected channels pass through unchanged.';

  @override
  String get bassMonoPairsTooltip =>
      'Select channel pairs for bass mono. Unselected pairs pass through unchanged; stereo/binaural paths only affect L/R.';

  @override
  String get bassMonoPairs => 'Channel Selection';

  @override
  String bassMonoPairCount(int count) {
    return '$count pair(s)';
  }

  @override
  String get bassMonoPairFront => 'Front';

  @override
  String get bassMonoPairCenterLfe => 'Center+LFE';

  @override
  String get bassMonoPairSide => 'Side';

  @override
  String get bassMonoPairBack => 'Back';

  @override
  String get bassMonoPairAll => 'All';

  @override
  String get bassMonoPairFrontOnly => 'Front only';

  @override
  String get bassMonoPairUnavailable =>
      'This pair is not present in the current output';

  @override
  String get bassMonoMerge => 'Merge Mode';

  @override
  String get bassMonoMergePerPair => 'Per pair';

  @override
  String get bassMonoMergeGlobal => 'Merge all';

  @override
  String get bassMonoMergeSinglePairHint =>
      'With a single pair selected, both modes are identical';

  @override
  String get bassMonoNoneSelected =>
      'No channel pair selected · not processing';

  @override
  String bassMonoIgnoredPairs(int count) {
    return '$count pair(s) ignored (not present in current output)';
  }

  @override
  String get bassMonoLfeWarning =>
      'Averaging C/LFE weakens center/LFE separation; not recommended';

  @override
  String get bassMonoStereoPathHint =>
      'Stereo/matrix/binaural path: applies to L/R only';

  @override
  String get retryNow => 'Retry';

  @override
  String sampleRateDeviceActual(int rate) {
    return 'Device actual: $rate Hz';
  }

  @override
  String get sampleRateFollowBridge =>
      'In bridge mode the rate follows the VB / ASIO device; your choice here is saved and applies when you switch back to a normal mode or relaunch.';

  @override
  String get sampleRateFollowApo =>
      'In APO mode the device decides the rate; this sets what the local chain asks for.';

  @override
  String get channelsFollowApo =>
      'In APO mode the device decides the channels; this setting doesn\'t affect APO processing';

  @override
  String sampleRatePinnedBySystem(int rate) {
    return 'The system session is running at $rate Hz, set by the system — can\'t be changed yet';
  }

  @override
  String channelWidthPinnedBySystem(int count) {
    return 'Width is set by the system session (currently $count ch)';
  }

  @override
  String get channelModePendingHal =>
      'This unlocks once system-level multichannel support is ready';

  @override
  String sampleRatePinnedRebuilding(int rate) {
    return 'Rebuilding the session at the new rate… ($rate Hz)';
  }

  @override
  String sampleRatePinnedBypassed(String reason, int rate) {
    return 'Bypassed ($reason) · session $rate Hz';
  }

  @override
  String get sessionReasonUnsupportedWidth =>
      'this output format isn\'t supported yet';

  @override
  String get sessionReasonRateOutOfRange => 'the sample rate is out of range';

  @override
  String get sessionReasonEngineReject => 'the engine isn\'t ready yet';

  @override
  String get sessionReasonGeometryMismatch =>
      'the channel count can\'t be changed in place (needs a rebuild)';

  @override
  String get sessionReasonUnspecified => 'no reason given';

  @override
  String channelWidthNotApplied(String reason) {
    return 'Channel count didn\'t take effect: $reason';
  }

  @override
  String sessionReplayFailedHint(int n) {
    return '$n parameters were not replayed successfully';
  }

  @override
  String get latencyLabel => 'Latency';

  @override
  String latencyMs(int n) {
    return 'Latency ${n}ms';
  }

  @override
  String get latencyTip =>
      'Added algorithmic latency: only latency-introducing effects count (e.g. reverb +30ms); low-latency effects add 0ms';

  @override
  String get dspBypassHint => 'DSP bypassed · Click to resume processing';

  @override
  String get dspActiveHint => 'DSP processing · Click to toggle global bypass';

  @override
  String pdcLatencyTooltip(String ms) {
    return 'Total DSP-chain latency: $ms ms\nClick to re-measure enabled components with pulse probes';
  }

  @override
  String get chainFlowDescInput => 'System audio in';

  @override
  String get chainFlowDescInputGate => 'Input physical gate';

  @override
  String get chainFlowDescOutputGate => 'Output physical gate';

  @override
  String get chainFlowDescLimiter => '1.5 ms look-ahead limiter';

  @override
  String get chainFlowDescOutput => 'Post-stage audio out';

  @override
  String get chainFlowActive => 'Active';

  @override
  String get chainFlowBypass => 'Bypass';

  @override
  String get chainFlowSlotBypass => 'Slot bypass';

  @override
  String chainFlowLatencySpl(int latency) {
    return '$latency spl latency';
  }

  @override
  String get chainFreqRefreshTooltip =>
      'Re-measure full-chain frequency response and end-to-end latency';

  @override
  String get chainFinalResponseTitle => 'Final Response';

  @override
  String chainLatencyMeasuredMsg(String ms) {
    return 'DSP-chain latency updated to $ms ms';
  }

  @override
  String chainLatencyMeasuredPartialMsg(String ms) {
    return 'DSP-chain latency updated to $ms ms (some components are estimates)';
  }

  @override
  String get bassBoost => 'Bass Boost';

  @override
  String get bassGain => 'Amount';

  @override
  String get reverb => 'Reverb';

  @override
  String get reverbPreset => 'Preset';

  @override
  String get stereoWiden => 'Stereo Expansion';

  @override
  String get postGain => 'Post Gain';

  @override
  String get postPerChannelTrim => 'Per-Channel Output Trim';

  @override
  String get postPerChannelTrimHint =>
      'Fine-tune individual output channel levels (-15 to +15 dB)';

  @override
  String get postResetAllTrim => 'Reset All';

  @override
  String get limiter => 'Limiter';

  @override
  String get engineInfo => 'Engine';

  @override
  String get engineForm => 'Desktop (in-process)';

  @override
  String get theme => 'Color scheme';

  @override
  String get themeAuraDark => 'Aura Dark';

  @override
  String get themeAuraLight => 'Aura Light';

  @override
  String get themeAurora => 'Aurora';

  @override
  String get language => 'Language';

  @override
  String get about => 'About';

  @override
  String get aboutBody =>
      'AuraDSP Engines + AuraDSP UI. DSP core built from libjamesdsp sources (GPL-family licensed).';

  @override
  String get spectrum => 'Live spectrum';

  @override
  String get noAudio => 'Idle — no audio stream through the engine';

  @override
  String get reverbPreset0 => 'Large Hall';

  @override
  String get reverbPreset1 => 'Concert Hall';

  @override
  String get reverbPreset2 => 'Medium Hall';

  @override
  String get reverbPreset3 => 'Small Hall';

  @override
  String get reverbPreset4 => 'Studio';

  @override
  String get reverbPreset5 => 'Room';

  @override
  String get reverbPreset6 => 'Auditorium';

  @override
  String get reverbPreset7 => 'Plate Reverb';

  @override
  String get srcTone => 'Test Tone 440Hz';

  @override
  String get srcPink => 'Pink Noise';

  @override
  String get srcFile => 'Open WAV File';

  @override
  String get srcStop => 'Stop';

  @override
  String get testSrcTitle => 'Test Audio Source';

  @override
  String get testWaveTitle => 'Waveform';

  @override
  String get testUseSrcTitle => 'Source Test';

  @override
  String get testNoSource => 'No test audio selected';

  @override
  String get testOpenAudio => 'Open Audio';

  @override
  String get wavePlay => 'Play';

  @override
  String get waveSine => 'Sine';

  @override
  String get waveSquare => 'Square';

  @override
  String get waveTriangle => 'Triangle';

  @override
  String get waveFreq => 'Frequency';

  @override
  String get waveSweep => 'Auto Sweep';

  @override
  String get waveSweepDesc => '20 Hz – 20 kHz · 20 s loop';

  @override
  String get testDebugTitle => 'Debug';

  @override
  String get testDebugMode => 'Debug Mode (restart required)';

  @override
  String get testAsioHint =>
      'If either side is ASIO, the test signals here won\'t work (ASIO doesn\'t accept software-injected audio). Use an external source instead.';

  @override
  String get testSrcHint =>
      'Signals for testing; stopping returns to your normal source';

  @override
  String get testAndroidDirectHint =>
      'Direct listening: plays through the system player, bypassing the effect chain. In Root Classic / System Global modes it\'s still processed by system effects; in Plain Exclusive the media volume is forced to 0, so hearing nothing is normal.';

  @override
  String get srcMp3 => 'Open MP3 File';

  @override
  String get bypassOn => 'Bypass ON (A/B)';

  @override
  String get bypassOff => 'Bypass OFF';

  @override
  String get engineFailed => 'Engine Initialization Failed';

  @override
  String get engineFailedBody =>
      'The engine library was not found or failed to initialize. If it is already bundled, check the error details below (common causes: audio device / backend initialization).';

  @override
  String get channelMode => 'Channel Mode';

  @override
  String get channelsMatrix => 'Matrix downmix';

  @override
  String get channelsDiscrete => 'Discrete per-channel';

  @override
  String get channelPhaseA =>
      'How multichannel is handled: Matrix folds everything to stereo for processing, then spreads it back (the LFE channel passes through); Discrete processes every channel on its own. Binaural virtual surround wins when it\'s on.';

  @override
  String get upmixFill => 'Channel fill';

  @override
  String get upmixFillHint =>
      'When off, stereo sound won\'t fill the other channels; surround sources are unaffected, and LFE always passes through.';

  @override
  String meterBusScope(String bus, int ch) {
    return '$bus · $ch ch';
  }

  @override
  String meterBusScopeMerged(String bus, int ch) {
    return '$bus · $ch ch · all buses';
  }

  @override
  String get audioMode => 'Audio Mode';

  @override
  String get audioParadigm => 'Processing mode';

  @override
  String get audioParadigmHint =>
      'How sound gets in and gets processed: Attachment mode hooks onto a system device and processes in place; Pipeline mode takes audio in, processes it and sends it out; ASIO mode is for pro music software and interfaces.';

  @override
  String get paradigmAttachment => 'Attachment Mode';

  @override
  String get paradigmPipeline => 'Pipeline Mode';

  @override
  String get paradigmAsio => 'ASIO Mode';

  @override
  String get asioFlavorVirtual => 'Virtual ASIO';

  @override
  String get asioFlavorClient => 'ASIO Client';

  @override
  String get modeVoicemeeterApi => 'Voicemeeter API';

  @override
  String get pipelineIn => 'Input Endpoint';

  @override
  String get pipelineInHint => 'Where the sound comes in';

  @override
  String get pipelineOut => 'Output Endpoint';

  @override
  String get pipelineOutHint => 'Where the processed sound goes';

  @override
  String get inputWasapi => 'WASAPI Standard Mode';

  @override
  String get inputVaio => 'AuraVAIO Virtual Input';

  @override
  String get outputWasapi => 'WASAPI Standard Output';

  @override
  String get outputVaio => 'AuraVAIO Virtual Output';

  @override
  String get tooltipInputWasapi =>
      'WASAPI: record from a microphone, or capture what\'s playing (loopback)';

  @override
  String get tooltipInputVaio =>
      'AuraVAIO virtual input: sends system or player audio to the AuraVAIO virtual device (stereo / 7.1)';

  @override
  String get tooltipInputAsioDriver =>
      'Virtual ASIO: the \"AuraDSP Driver\" registered on this machine, so DAWs like FL Studio, Cubase and Ableton can send audio in';

  @override
  String get tooltipOutputWasapi =>
      'WASAPI: sends the processed sound to speakers, headphones or other outputs';

  @override
  String get tooltipOutputVaio =>
      'AuraVAIO virtual output: sends sound to the virtual device, with optional headphone monitoring';

  @override
  String get tooltipOutputAsioClient =>
      'ASIO Client: sends sound to an external pro ASIO interface at very low latency';

  @override
  String get driverLayerTitle => 'Driver Information & Controls';

  @override
  String get osVersionLabel => 'Operating system';

  @override
  String get inputLayerTitle => 'Audio Input';

  @override
  String get outputLayerTitle => 'Audio Output';

  @override
  String get inputDisabledNotice => 'Input is off (not capturing)';

  @override
  String get outputDisabledNotice => 'Output is off (muted)';

  @override
  String get inputDeviceLabel => 'Input Device';

  @override
  String get outputDeviceLabel => 'Output Device';

  @override
  String get defaultInputDevice => 'System default device (loopback)';

  @override
  String get defaultOutputDevice => 'System default output';

  @override
  String get tagLoopback => '[Loopback]';

  @override
  String get tagRecording => '[Recording]';

  @override
  String get apoTargetEndpoint => 'Target Endpoint';

  @override
  String get apoStatus => 'APO status';

  @override
  String get apoAttached => 'Attached';

  @override
  String apoAttachedOn(String name) {
    return 'Attached on $name';
  }

  @override
  String get apoNotAttached => 'Not Attached';

  @override
  String get apoActionAttach => 'Attach APO';

  @override
  String get apoActionDetach => 'Detach APO';

  @override
  String get asioDriverCardTitle => 'AuraDSP Virtual ASIO Driver';

  @override
  String get asioDriverChannels => 'Driver channels';

  @override
  String get asioDriverChannelsHint =>
      'Saved in the registry; applies the next time music software connects';

  @override
  String get asioDriverChannelsSaved =>
      'Saved; applies the next time music software connects';

  @override
  String get asioDriverChannelsFailed =>
      'Couldn\'t save (registry write failed)';

  @override
  String asioVirtualPendingHint(int n) {
    return 'Waiting for driver confirmation: requested $n ch. Reopen the DAW or reload the driver to apply';
  }

  @override
  String get asioVirtualRecheck => 'Recheck';

  @override
  String get asioVirtualRecheckSent =>
      'Request re-sent; waiting for driver confirmation';

  @override
  String get vaioDriverCardTitle => 'AuraVAIO Virtual Audio Driver';

  @override
  String get wasapiDriverCardTitle => 'WASAPI Audio Engine';

  @override
  String get asioDriverStatus => 'Driver Status';

  @override
  String get asioDriverRegistered => 'Registered';

  @override
  String get asioDriverNotRegistered => 'Not Registered';

  @override
  String get asioDriverActionUnregister => 'Unregister Driver';

  @override
  String get engineEffectiveTitle => 'Effective values';

  @override
  String get engineEffectiveHint =>
      'Values read back from the engines themselves. If they differ from the settings, trust these.';

  @override
  String get effEngineLocal => 'Local engine';

  @override
  String get effEngineBridge => 'Bridge engine';

  @override
  String get effEngineApo => 'System APO';

  @override
  String get effModeMatrix => 'Matrix downmix';

  @override
  String get effModeDiscrete => 'Discrete per-channel';

  @override
  String get effFillLabel => 'Channel fill';

  @override
  String get effOn => 'On';

  @override
  String get effOff => 'Off';

  @override
  String get effNotRunning => 'Not running';

  @override
  String get effNoBridge => 'No bridge engine running';

  @override
  String get effApplied => 'parameters applied';

  @override
  String get effChannelsUnit => 'ch';

  @override
  String get asioDawStatus => 'DAW Status';

  @override
  String get asioDawConnected => 'Active Connection';

  @override
  String get asioDawIdle => 'Idle (Waiting for DAW)';

  @override
  String get asioStatusCheck => 'Detect';

  @override
  String get virtualSinkNotice =>
      'Processed sound goes into the AuraVAIO speaker and out through the AuraVAIO microphone (pick the AuraVAIO microphone in OBS or your recorder). With local monitoring on, the device selected below plays it too; off means silence on this machine while delivery continues.';

  @override
  String get virtualSinkNoticeVaioIn =>
      'Sound played into the AuraVAIO speaker is processed and sent straight to the AuraVAIO microphone (pick it in OBS or your recorder). With local monitoring on, the device selected below plays it too; off means silence on this machine while delivery continues.';

  @override
  String get ioMirrorTarget => 'Monitor mirror device';

  @override
  String get monitorMirroring => 'Local monitoring';

  @override
  String get audioDevice => 'Device';

  @override
  String get ioConfigTitle => 'Inputs & outputs';

  @override
  String get driverCardTitle => 'Drivers';

  @override
  String get channelCardTitle => 'Channels';

  @override
  String get sampleRate => 'Sample Rate';

  @override
  String get buffer => 'Buffer';

  @override
  String get modeSysApo => 'System APO';

  @override
  String get linuxModeVirtual => 'Virtual';

  @override
  String get linuxModeDriver => 'Kernel driver';

  @override
  String get linuxModeHint =>
      'Virtual sound card (recommended): other apps send their sound in, it gets processed, then played. Kernel driver: captures other apps through the snd-aloop loopback device; that kernel module has to be loaded first.';

  @override
  String get linuxDriverMissingHint =>
      'The snd-aloop kernel module isn\'t loaded. Run this in a terminal first: sudo modprobe snd-aloop index=2 enable=1, then pick the kernel driver mode again.';

  @override
  String get linuxVirtualReadyHint =>
      'The virtual device auradsp_virtual is ready: pick it as the output device in other apps and their sound will come in.';

  @override
  String get linuxCaptureInactiveHint =>
      'Nothing is being captured: the PulseAudio service is unavailable, or the capture source is missing. Check your system audio service.';

  @override
  String get linuxNoteVirtualUnavailable =>
      'The virtual device couldn\'t be created: PulseAudio refused to load it. Check the audio service, then pick the virtual sound card mode again.';

  @override
  String get linuxNoteLoopbackUnavailable =>
      'snd-aloop is loaded, but no usable loopback capture source was found. Refresh the status, or reload the module and try again.';

  @override
  String get linuxNoteAlsaCaptureUnavailable =>
      'The ALSA capture device won\'t open: it may be busy, or its sample rate doesn\'t match the current output. Check the device settings.';

  @override
  String get linuxNotePulseUnavailable =>
      'The PulseAudio service is unavailable. Make sure the system audio service is running, then pick the mode again.';

  @override
  String get linuxNoteCaptureLost =>
      'Capture stopped: the device or audio service went away, so it\'s silent now. Picking the mode again restores it.';

  @override
  String get linuxFeedbackWarning =>
      'Careful: the system default output is auradsp_virtual itself, so sound will loop back and squeal. Set the default output back to a real device in your system sound settings.';

  @override
  String get linuxAlsaLoopbackWarning =>
      'Careful: the ALSA output device is default, which follows the system default output — and that is auradsp_virtual itself. Processed sound loops back into the virtual sink and is captured again (levels stay up even after playback is paused). Use Edit above and set the ALSA output device to a real sound card (e.g. plughw:1,0).';

  @override
  String get linuxOutputToVirtualHint =>
      'Note: the system default output is auradsp_virtual right now, so processed sound goes into the virtual device and you won\'t hear it here. Set it back to a real device in your system sound settings.';

  @override
  String get linuxOutputSink => 'Output device';

  @override
  String get linuxOutputSinkDefault => 'Follow system default';

  @override
  String get linuxSinkChannels => 'Device channel layout';

  @override
  String get linuxRefresh => 'Refresh';

  @override
  String get linuxSinkChannelsUnknown => 'Not available';

  @override
  String get linuxSinkChannelsDetail =>
      'Max channels currently offered by the system for this output';

  @override
  String get linuxSinkChannelsStereoHint =>
      'This device currently gives stereo (2.0) only. Check your sound settings or the Configuration tab in pavucontrol for a 5.1 / 7.1 layout; if there is none, use an HDMI or USB audio device that supports multichannel. Press Refresh after changing it.';

  @override
  String get linuxSinkChannelsHint =>
      'For 5.1 / 7.1, first pick that layout for the current output device in your system sound settings (KDE: System Settings → Audio; GNOME: Settings → Sound; other desktops: the Configuration tab in pavucontrol), then come back and press Refresh. Pick the channel count in the Channels card below.';

  @override
  String get linuxCaptureSource => 'Capture source';

  @override
  String get linuxCaptureNone => 'None (this mode doesn\'t capture)';

  @override
  String get linuxVirtualDevice => 'Virtual device';

  @override
  String get linuxVirtualPresent => 'auradsp_virtual ready';

  @override
  String get linuxVirtualAbsent =>
      'Not created (created automatically in virtual sound card mode)';

  @override
  String get linuxDriverPresent => 'snd-aloop loaded';

  @override
  String get linuxDriverAbsent => 'snd-aloop not loaded';

  @override
  String get linuxDeviceHint =>
      'Output follows the choice above; \"Default\" means the system default device. Careful: don\'t set auradsp_virtual as the system default output — the processed sound would be captured again and loop.';

  @override
  String get linuxBackendLabel => 'Audio backend';

  @override
  String get linuxBackendPulse => 'PulseAudio (default)';

  @override
  String get linuxBackendAlsa => 'ALSA direct (expert)';

  @override
  String get linuxAlsaOutDevice => 'ALSA output device';

  @override
  String get linuxAlsaCapDevice => 'ALSA capture device';

  @override
  String get linuxAlsaDeviceEdit => 'Edit';

  @override
  String get linuxAlsaDeviceUnset => 'default (unset)';

  @override
  String get linuxAlsaExpertHint =>
      'Expert mode: talks to the ALSA device directly, with lower latency than PulseAudio; changing the backend or device restarts the engine. Leaving the output device blank uses ALSA\'s default — if alsa-plugins-pulse is installed, default loops back through PulseAudio and the low latency is gone, so enter hw:N for a true direct connection. On PipeWire systems an hw: device may be held by the session manager and fail to open; the reason shows in the status.';

  @override
  String get asioDriver => 'ASIO Driver';

  @override
  String get asioBufSize => 'Buffer Size';

  @override
  String get asioBufAuto => 'Auto (driver\'s choice)';

  @override
  String get asioOutPair => 'Output starts at channel';

  @override
  String get asioDeviceChannels => 'Device Channels';

  @override
  String get asioTransportChannels => 'Transport Channels';

  @override
  String get asioRefresh => 'Refresh';

  @override
  String get vaioDeviceInUse => 'This device is being used by another person';

  @override
  String get asioSwitches => 'Switches';

  @override
  String asioSrMismatch(String sr, String cfg) {
    return 'The driver is running at $sr Hz, which differs from the $cfg Hz set here (ASIO follows the driver)';
  }

  @override
  String wasapiSrFallback(String sr, String cfg) {
    return 'The device is running at $sr Hz (the requested $cfg Hz was refused, so it fell back)';
  }

  @override
  String get asioLatChanged =>
      'The driver reported a latency change (refreshes on the next session)';

  @override
  String get asioDropouts => 'Dropouts';

  @override
  String get catAppearance => 'Appearance';

  @override
  String get catAudio => 'Audio';

  @override
  String get catSystem => 'System';

  @override
  String get catTest => 'Test';

  @override
  String get catAbout => 'About';

  @override
  String get aboutVersion => 'Version';

  @override
  String get aboutForm => 'Form';

  @override
  String get aboutDeveloper => 'Developer';

  @override
  String get aboutRepo => 'Source code';

  @override
  String get aboutLicense => 'License';

  @override
  String get aboutRefs => 'Reference projects';

  @override
  String get aboutDonateTitle => 'Support / Donate';

  @override
  String get aboutDonatePlaceholder =>
      'Donation link and QR code are not configured yet; they will appear here.';

  @override
  String get aboutUsageCoreDsp => 'Core DSP';

  @override
  String get aboutUsageLinux => 'Linux backend';

  @override
  String get aboutUsageAndroid => 'Android implementation';

  @override
  String get aboutUsagePluginHost => 'Plugin host';

  @override
  String get aboutUsagePluginStandard => 'Plugin standard';

  @override
  String get aboutUsagePluginCompat => 'Plugin compatibility';

  @override
  String get aboutUsageApo => 'System APO';

  @override
  String get aboutUsageDspAlgo => 'DSP algorithms';

  @override
  String get aboutUsageChain => 'Effect chain';

  @override
  String get aboutUsageSpatial => 'Spatial audio';

  @override
  String get aboutUsageVirtualDriver => 'Virtual driver';

  @override
  String get aboutUsageAsioSync => 'ASIO sync';

  @override
  String get aboutUsageVisualizer => 'Visualizer';

  @override
  String get aboutUsageMilkdrop => 'MilkDrop engine';

  @override
  String get aboutUsageAppRef => 'App reference';

  @override
  String get aboutOpenFailed =>
      'Couldn\'t open the link — please visit it manually';

  @override
  String get pageHomeEyebrow => 'CONSOLE';

  @override
  String get pageHomeTitle => 'Engine Overview';

  @override
  String get pageEffectsEyebrow => 'DSP CHAIN';

  @override
  String get pageEffectsTitle => 'Effects';

  @override
  String get pageVisualizerEyebrow => 'ANALYZER';

  @override
  String get pageVisualizerTitle => 'Live Spectrum';

  @override
  String get pageSettingsTitle => 'Settings';

  @override
  String get statusLabel => 'STATUS';

  @override
  String get levelsTitle => 'Levels';

  @override
  String get peakLabel => 'Peak';

  @override
  String get visualizerSettingsTip => 'Visualizer settings';

  @override
  String get visualizerShowLyricsTip => 'Show lyrics';

  @override
  String get visualizerHideLyricsTip => 'Hide lyrics';

  @override
  String get visualizerLyricsNoMedia => 'No active media session';

  @override
  String get visualizerLyricsNoMediaHint =>
      'Play music in any app and lyrics will be matched automatically';

  @override
  String get visualizerLyricsSearching => 'Searching for lyrics…';

  @override
  String get visualizerLyricsSearchingHint =>
      'Matching online lyrics for the current track';

  @override
  String get visualizerLyricsNotFound => 'No matching lyrics found';

  @override
  String get visualizerLyricsNotFoundHint =>
      'Use the top-right actions to retry or pick a local LRC file';

  @override
  String get visualizerLyricsReady => 'Lyrics loaded';

  @override
  String get visualizerLyricsRetry => 'Retry';

  @override
  String get visualizerLyricsPickLocal => 'Local LRC';

  @override
  String get visualizerLyricsPickLocalTitle => 'Select local LRC lyrics file';

  @override
  String get visualizerLyricsPickLocalPrompt =>
      'Enter or paste the full path of the .lrc file:';

  @override
  String get visualizerLyricsUnsupported =>
      'System media session is unavailable on this platform';

  @override
  String get visualizerLyricsUnsupportedHint =>
      'You can still pick a local LRC file from the top-right action';

  @override
  String get visualizerLyricsGrantAccess => 'Grant notification access';

  @override
  String get visualizerLyricsPermissionHint =>
      'Android needs notification access to read the playing track info';

  @override
  String get visualizerLyricsSource => 'Lyrics source';

  @override
  String get visualizerLyricsSourceInfo =>
      'Auto tries each online lyrics library in order; or pin a single source';

  @override
  String get visualizerLyricsSourceAuto => 'Auto (fallback chain)';

  @override
  String get visualizerLyricsSourceLrclib => 'LrcLib';

  @override
  String get visualizerLyricsSourceNetease => 'NetEase Cloud Music';

  @override
  String get visualizerLyricsSourceQq => 'QQ Music';

  @override
  String get visualizerLyricsSourceKugou => 'Kugou Music';

  @override
  String get visualizerLyricsCalibrate => 'Calibrate to this line';

  @override
  String get visualizerResetPeakTip => 'Reset peak hold';

  @override
  String get visualizerDisplayRestoreTip => 'Restore: standard page layout';

  @override
  String get visualizerDisplayStageTip =>
      'App fullscreen: stage fills the window';

  @override
  String get visualizerDisplayImmersiveTip =>
      'Visualizer only: hide navigation and meters (Esc steps back)';

  @override
  String get visualizerDrawerTitle => 'Visualizer Settings';

  @override
  String get visualizerScopeGlobal => 'Global';

  @override
  String get visualizerScopePreset => 'Current preset';

  @override
  String get visualizerScopePresetInherit =>
      'This style currently follows the global settings; edits here will be remembered for it separately.';

  @override
  String get visualizerScopePresetActive =>
      'This style uses its own settings, independent of the global ones.';

  @override
  String get visualizerScopeFollowGlobal => 'Follow global again';

  @override
  String get visualizerDrawerCloseTip => 'Close settings';

  @override
  String get visualizerSectionPalette => 'COLOR PALETTE';

  @override
  String get visualizerSectionPaletteInfo =>
      'Select spectrum and waveform color theme';

  @override
  String get visualizerSectionDynamics => 'DYNAMICS & DAMPING';

  @override
  String get visualizerSectionDynamicsInfo =>
      'Configure audio energy response sensitivity and decay physics';

  @override
  String get visualizerSectionVisuals => 'VISUALS & GUIDES';

  @override
  String get visualizerSectionVisualsInfo =>
      'Fine-tune phosphor bloom, grid lines, and scales';

  @override
  String get visualizerSectionLyrics => 'LYRICS & SUBTITLES';

  @override
  String get visualizerSectionLyricsInfo =>
      'Configure synchronized scrolling lyrics display';

  @override
  String get visualizerSensitivity => 'Sensitivity';

  @override
  String get visualizerSensitivityInfo =>
      'Audio energy scaling multiplier for visual bounce';

  @override
  String get visualizerDecay => 'Falloff Decay';

  @override
  String get visualizerDecayInfo =>
      'Air damping resistance for peak and spectrum decay';

  @override
  String get visualizerGravity => 'Gravity';

  @override
  String get visualizerGravityInfo =>
      'Gravitational acceleration pulling peak meters downward';

  @override
  String get visualizerBloom => 'Phosphor Bloom';

  @override
  String get visualizerBloomInfo =>
      'Cathode-ray persistence and LED glow intensity';

  @override
  String get visualizerLineWidth => 'Line Thickness';

  @override
  String get visualizerLineWidthInfo =>
      'Stroke width of oscilloscope beam, phase curves, and vector lines';

  @override
  String get visualizerBandsDensity => 'Bands Density';

  @override
  String get visualizerBandsDensityInfo =>
      'Select 32 or 64 frequency resolution bands';

  @override
  String get visualizerToggleGrid => 'Reference Grid';

  @override
  String get visualizerToggleGridInfo =>
      'Display 100Hz, 1kHz, 10kHz octave and horizontal dB lines';

  @override
  String get visualizerTogglePeaks => 'Peak Hold Lines';

  @override
  String get visualizerTogglePeaksInfo =>
      'Retain physical gravity bounce lines on top of spectrum bars';

  @override
  String get visualizerToggleDbScale => 'dBFS Vertical Scale';

  @override
  String get visualizerToggleDbScaleInfo =>
      'Show 0 to -60 dBFS acoustic scale along right border';

  @override
  String get visualizerToggleLyrics => 'Lyrics Overlay';

  @override
  String get visualizerToggleLyricsInfo =>
      'Overlay synchronized lyrics above the visualizer stage';

  @override
  String get visualizerToggleTranslation => 'Bilingual Translation';

  @override
  String get visualizerToggleTranslationInfo =>
      'Show translated lyrics beneath the primary line (lyrics overlay must be on)';

  @override
  String get visualizerResetDefaults => 'Reset Defaults';

  @override
  String get visualizerResetDefaultsTip =>
      'Restore all visualizer parameters to factory defaults';

  @override
  String get visualizerStyleBars => 'Spectrum Bars';

  @override
  String get visualizerStyleOscilloscope => 'Oscilloscope';

  @override
  String get visualizerStyleGoniometer => 'Phase Scope';

  @override
  String get visualizerStyleCyberGrid => 'Cyber Grid';

  @override
  String get visualizerStylePulseOrb => 'Pulse Nebula';

  @override
  String get visualizerStyleAurora => 'Aurora Ribbon';

  @override
  String get visualizerStyleTunnel => 'Neon Tunnel';

  @override
  String get visualizerStyleHarmonicWarp => 'Harmonic Warp';

  @override
  String get visualizerStyleMilkdrop => 'MilkDrop (Simulated)';

  @override
  String get visualizerStyleFluid => 'Fluid Dynamics';

  @override
  String get visualizerStyleTornado => 'Particle Tornado';

  @override
  String get visualizerStyleNebulaFlow => 'Nebula';

  @override
  String get visualizerStyleProjectM => 'MilkDrop (projectM)';

  @override
  String get visualizerMilkdropSection => 'MilkDrop Presets (.milk)';

  @override
  String get visualizerPickMilkdropFile => 'Open Preset File (.milk)';

  @override
  String get visualizerPresetLoadFailed =>
      'That preset couldn\'t be loaded — showing a fallback effect for now. Try another preset.';

  @override
  String get visualizerPickMilkdropFolder => 'Import Preset Directory';

  @override
  String get visualizerOpenPresetAction => 'Open';

  @override
  String get visualizerImportFolderAction => 'Import';

  @override
  String get visualizerCategoryNative => 'Native Styles';

  @override
  String get visualizerCategoryMilkdrop => 'MilkDrop Presets';

  @override
  String get visualizerEngineNativeActive => 'libprojectM Hardware Accelerated';

  @override
  String get visualizerEngineFallbackActive => 'Built-in Procedural Simulation';

  @override
  String get visualizerDrawerSectionStyle => 'Visualizer Style & Presets';

  @override
  String get visualizerMilkdropPresetEmpty =>
      'Import .milk preset scripts or folders using the buttons below';

  @override
  String get visualizerMilkdropPresetBuiltin => 'Built-in';

  @override
  String get visualizerThemeSystem => 'System Theme';

  @override
  String get visualizerThemeNeonCyber => 'Cyber Neon';

  @override
  String get visualizerThemeAmberTube => 'Amber Tube';

  @override
  String get visualizerThemeMatrixGreen => 'Matrix Phosphor';

  @override
  String get visualizerThemeAuroraGlow => 'Aurora Glow';

  @override
  String get visualizerThemeEmeraldMist => 'Emerald Mist';

  @override
  String get themeSwitchTip => 'Cycle color scheme';

  @override
  String get heroHintProcessing =>
      'Audio is flowing through the chain — changes apply instantly';

  @override
  String get heroHintIdle => 'Pick a source below to start processing';

  @override
  String get stereoWidenHint =>
      'Expansion is safely capped: extreme widening strips the center image (karaoke effect) and hollows the mix';

  @override
  String get railCollapseTip => 'Collapse sidebar';

  @override
  String get railExpandTip => 'Expand sidebar';

  @override
  String get navLiveprog => 'Scripts';

  @override
  String get lpUnload => 'Unload';

  @override
  String get lpStatusOk => 'Running';

  @override
  String get lpStatusIdle => 'Not loaded';

  @override
  String get lpStatusError => 'Compile failed';

  @override
  String get lpErrInitMissing => 'Missing @init section';

  @override
  String get lpErrInitSyntax => 'Syntax error in @init section';

  @override
  String get lpErrSampleMissing => 'Missing @sample section';

  @override
  String get lpErrSampleSyntax => 'Syntax error in @sample section';

  @override
  String get lpBlockedByLint =>
      'Fix the highlighted structural problems before compiling';

  @override
  String get lpCodeMismatch =>
      'Preset was saved with different script code; slider values may not match';

  @override
  String get lpCompiling => 'Compiling…';

  @override
  String lpCompileTook(String t) {
    return 'Last compile took $t';
  }

  @override
  String get lpCompileSlow => 'slow — hammering Apply may stall audio';

  @override
  String lpSkipped(int n) {
    return 'Skipped $n oversized or broken files';
  }

  @override
  String get lpDeleteTitle => 'Delete script';

  @override
  String get lpDeleteBody => 'Delete this script file? This cannot be undone.';

  @override
  String get lpDeleteAction => 'Delete';

  @override
  String get lpRenameTitle => 'Rename script';

  @override
  String get lpCompiledIdle => 'Click Apply in toolbar to run';

  @override
  String get lpLibraryEmpty =>
      'Library is empty — save current code with the name field below';

  @override
  String get lpSave => 'Saved to library';

  @override
  String get lpApoDialogTitle => 'Import EqualizerAPO Preset (.txt)';

  @override
  String get lpApoDialogDesc =>
      'Convert EqualizerAPO / Peace parametric EQ text into a high-performance EEL2 script';

  @override
  String get lpApoOpenFile => 'Open .txt file';

  @override
  String get lpApoImportFile => 'Import APO File';

  @override
  String get lpApoPasteHint =>
      'Paste EqualizerAPO configuration text here (e.g. Filter: ON PK Fc 1000 Hz Gain -3.0 dB Q 1.41)...';

  @override
  String get lpApoSwapChannels => 'Swap Channels';

  @override
  String get lpApoInvertPolarity => 'Invert Polarity';

  @override
  String lpApoFiltersDetected(int n) {
    return 'Detected $n filters';
  }

  @override
  String lpApoPreampDetected(String gain) {
    return 'Preamp: $gain dB';
  }

  @override
  String get lpApoApply => 'Load into Editor';

  @override
  String get lpApoOutputTooLarge =>
      'Generated script exceeds the engine 256 KB limit. Reduce filters or split the preset.';

  @override
  String get lpApoPreview => 'Generated EEL2 Code Preview';

  @override
  String get lpFind => 'Find';

  @override
  String get lpReplace => 'Replace';

  @override
  String get lpReplaceAll => 'Replace All';

  @override
  String get lpFindNext => 'Next match';

  @override
  String get lpFindPrev => 'Previous match';

  @override
  String get lpMatchCase => 'Match case';

  @override
  String lpMatchCount(int current, int total) {
    return '$current of $total';
  }

  @override
  String get lpNoMatches => 'No matches';

  @override
  String get lpOutline => 'Code Outline';

  @override
  String get lpOutlineEmpty => 'No sections or functions found';

  @override
  String get lpTemplates => 'Script Templates';

  @override
  String get lpTemplatesDesc =>
      'Select a starter DSP template to accelerate your audio script development';

  @override
  String get lpTemplateUse => 'Use Template';

  @override
  String get lpManualSearchHint =>
      'Search 80+ EEL2 functions, keywords, registers...';

  @override
  String get lpManualInsert => 'Insert into Editor';

  @override
  String get lpManualParamTitle => 'Parameters';

  @override
  String get lpManualReturnTitle => 'Return Value';

  @override
  String get lpManualExampleTitle => 'Example';

  @override
  String get lpAllCategories => 'All';

  @override
  String get convTitle => 'Impulse Response';

  @override
  String get convOpenIr => 'Open IR file';

  @override
  String get convClear => 'Clear IR';

  @override
  String get ddcClear => 'Clear DDC';

  @override
  String get ddcClearVdc => 'Clear VDC';

  @override
  String get convNoIr =>
      'No IR loaded (WAV / FLAC; sniffed, size-capped, sanity-checked)';

  @override
  String get convResampled =>
      'Source rate differs from device — resampled automatically';

  @override
  String get fvDecayLabel => 'Decay';

  @override
  String get fvDampLabel => 'Damping';

  @override
  String get fvDryLabel => 'Dry';

  @override
  String get presetTitle => 'Presets';

  @override
  String get presetHint =>
      'Save/load full engine parameter snapshots (under the config dir/presets); T2 effects get guard-rejected in Music tier (honest, not silent)';

  @override
  String get presetSave => 'Save current';

  @override
  String get presetSaved => 'Preset saved';

  @override
  String get presetSaveFail => 'Save failed (invalid name or disk)';

  @override
  String get presetDirtyBadge => 'Custom (unsaved)';

  @override
  String get presetDeleted => 'Preset deleted';

  @override
  String get presetDeleteFail =>
      'Delete failed (file may be locked or already gone)';

  @override
  String get navPlugins => 'Plugins';

  @override
  String get navChain => 'Chain';

  @override
  String get convMix => 'Mix';

  @override
  String get ddcTitle => 'VDC Spatial Correction';

  @override
  String get ddcOpen => 'Open VDC file';

  @override
  String get ddcNoFile =>
      'No correction file loaded (.vdc: earphone/speaker spatial correction, ViPER DDC compatible)';

  @override
  String get ddcLoaded => 'Loaded';

  @override
  String get advanced => 'Advanced';

  @override
  String get tubeTitle => 'Tube Simulator';

  @override
  String get tubeHint =>
      'Simulates the harmonic saturation characteristics of classic vacuum tube preamps and analog tape machines. Introduces musical even/odd harmonics to eliminate digital harshness, imparting warmth, analog body, and pleasant saturation.';

  @override
  String get spatialReverbTitle => 'Spatial Reverb';

  @override
  String get reverbCustom => 'Custom';

  @override
  String get reverbRoomSize => 'Room Size';

  @override
  String get reverbStereoWidth => 'Stereo Width';

  @override
  String get reverbMix => 'Wet/Dry Mix';

  @override
  String get eqMultiBand => 'Multi-Band Equalizer';

  @override
  String eqBands(int n) {
    return '$n bands';
  }

  @override
  String get eqFlat => 'Flat Reset';

  @override
  String get eqBypass => 'Bypass';

  @override
  String get eqResetShort => 'Reset';

  @override
  String get eqBypassShort => 'Bypass';

  @override
  String get eqPresetLabel => 'Preset';

  @override
  String get eqTapEditHint => 'Tap spectrum to edit';

  @override
  String get eqEditDone => 'Done';

  @override
  String get eqQFactor => 'Q-Factor';

  @override
  String get eqFilterType => 'Filter Architecture';

  @override
  String get eqInterpolation => 'Interpolation';

  @override
  String get bassIntensity => 'Bass Intensity';

  @override
  String get bassMode => 'Bass Mode';

  @override
  String get bassModeDynamic => 'Natural Bass';

  @override
  String get bassModeShelf => 'Pure Bass+';

  @override
  String get bassModeHarmonic => 'Sub-woofer';

  @override
  String get bassModeTooltip =>
      'Bass acoustic modes:\n• Natural: Pure linear dynamic bass boost with zero harmonic coloration, preserving original transients\n• Pure Bass+: Generates subtle even harmonics to enhance warmth and body contouring\n• Sub-woofer: Deep subharmonic synthesis for profound bass extension on compact drivers';

  @override
  String get bassCutoff => 'Cutoff Scope';

  @override
  String get bassHarmonics => 'Harmonics';

  @override
  String get bassHarmonicsInfo =>
      'Psychoacoustic bass: synthesizes harmonics of the low band so small speakers suggest deep bass. In discrete multichannel mode it runs independently on every channel.';

  @override
  String get bassBlend => 'Harmonic Blend';

  @override
  String get bassSubFloor => 'Sub Floor';

  @override
  String get tubeDrive => 'Drive / Saturation';

  @override
  String get tubeStyle => 'Tube Style';

  @override
  String get tubeStyleTriode => 'Triode 12AX7';

  @override
  String get tubeStylePentode => 'Pentode EL34';

  @override
  String get tubeStyleTape => 'Tape Warmth';

  @override
  String get tubeCompensation => 'Output Compensation';

  @override
  String get tubeMix => 'Dry/Wet Mix';

  @override
  String get dlgCancel => 'Cancel';

  @override
  String get dlgSave => 'Save';

  @override
  String get dlgClose => 'Close';

  @override
  String get dlgUnload => 'Unload';

  @override
  String get memTitle => 'Session & Config';

  @override
  String get memHint => 'Sessions and settings are stored only on this device.';

  @override
  String get memAutoRestore => 'Restore last session at startup';

  @override
  String memDir(String path) {
    return 'Config directory: $path';
  }

  @override
  String memDataDir(String path) {
    return 'Data directory: $path';
  }

  @override
  String get memClear => 'Clear Session Memory';

  @override
  String get memCleared => 'Session memory cleared; next launch uses defaults';

  @override
  String get memReset => 'Restore default config';

  @override
  String get memResetDone => 'Config restored to defaults';

  @override
  String get sysTitle => 'System';

  @override
  String get sysHint => 'Changes apply immediately';

  @override
  String get sysTray => 'Hide to tray on close';

  @override
  String get sysTrayHint => 'Audio keeps playing; quit from the tray menu';

  @override
  String get sysTrayHintOff => 'The close button quits the app directly';

  @override
  String get sysAutostart => 'Launch at login';

  @override
  String get trayShow => 'Show Main Window';

  @override
  String get trayQuit => 'Quit';

  @override
  String get sysAutostartHint =>
      'Starts automatically at sign-in and stays in the tray';

  @override
  String get sysAutostartFailed => 'Failed to change the autostart setting';

  @override
  String get latUnmeasured => 'Unmeasured';

  @override
  String latTipMeasured(String text) {
    return 'Component latency (impulse-response measured): $text\nTap ↻ to re-measure (tens of ms, playback unaffected)';
  }

  @override
  String get latTipProbing => 'Measuring component latency…';

  @override
  String get latTipUnmeasured =>
      'Component latency not measured yet\nTap ↻ for one impulse-response measurement (tens of ms)';

  @override
  String latTipEstimated(String text) {
    return 'Estimated (not measured): $text\nFrom the nominal table or an analytic estimate; no impulse-response measurement was run';
  }

  @override
  String get eqBypassOn => 'Bypass active';

  @override
  String get eqFilterMinphase => 'Minimum-phase FIR';

  @override
  String get eqFilterIir6 => '6th-order IIR';

  @override
  String get eqFilterIir12 => '12th-order IIR';

  @override
  String get eqInterpMakima => 'Makima (smooth, overshoot-free)';

  @override
  String get eqInterpPchip => 'PCHIP (monotone shape-preserving)';

  @override
  String get eqPresetFlat => 'Flat';

  @override
  String get eqPresetPop => 'Pop';

  @override
  String get eqPresetRock => 'Rock';

  @override
  String get eqPresetJazz => 'Jazz';

  @override
  String get eqPresetClassical => 'Classical';

  @override
  String get eqPresetVocal => 'Vocal Boost';

  @override
  String get eqPresetSmile => 'Smile (V-Shape)';

  @override
  String get eqPresetBass => 'Bass Boost';

  @override
  String get eqPresetTreble => 'Treble Clarity';

  @override
  String get eqPresetCustom => 'Custom';

  @override
  String get eqPresetPick => 'Pick an EQ style preset';

  @override
  String get eqQTip =>
      'Q-Factor filter sharpness (0.3 - 10.0)\nDrag vertically · double-tap to reset 1.41';

  @override
  String get stGate => 'Noise Gate';

  @override
  String get stFilter => 'Filter';

  @override
  String get filterHint =>
      'Chain head shaper: HP kills rumble, LP/BP as needed';

  @override
  String get filterType => 'Type';

  @override
  String get filterHP => 'High-pass';

  @override
  String get filterLP => 'Low-pass';

  @override
  String get filterBP => 'Band-pass';

  @override
  String get filterFreq => 'Frequency';

  @override
  String get filterQ => 'Q';

  @override
  String get gateHint =>
      'Third stage after filter and de-esser: background below threshold is gated, attack/release shape the edges';

  @override
  String get gateThreshold => 'Threshold';

  @override
  String get gateAttack => 'Attack';

  @override
  String get gateRelease => 'Release';

  @override
  String get gateAutoGain => 'Auto gain compensation';

  @override
  String get deesserTitle => 'De-esser';

  @override
  String get deesserFreq => 'Sibilance band';

  @override
  String get deesserAmount => 'Reduction';

  @override
  String get deesserThreshold => 'Threshold';

  @override
  String get stHaas => 'Differential Surround';

  @override
  String get stExciter => 'Exciter';

  @override
  String get stLoudness => 'Loudness';

  @override
  String get dyneqTitle => 'Dynamic Equalizer';

  @override
  String get dyneqHint =>
      '3-band fully parametric dynamic EQ: cuts band energy above threshold, static shaping below';

  @override
  String get dyneqBandLow => 'Low Band';

  @override
  String get dyneqBandMid => 'Mid Band';

  @override
  String get dyneqBandHigh => 'High Band';

  @override
  String get dyneqFreq => 'Frequency';

  @override
  String get dyneqQ => 'Q';

  @override
  String get dyneqGain => 'Static Gain';

  @override
  String get dyneqRange => 'Dynamic Range';

  @override
  String get dyneqThreshold => 'Threshold';

  @override
  String get dyneqAttack => 'Attack';

  @override
  String get dyneqRelease => 'Release';

  @override
  String get loudnessAmount => 'Amount';

  @override
  String get exciterAmount => 'Amount';

  @override
  String get exciterHifreq => 'Pickup freq';

  @override
  String get exciterEven => 'Even harmonics';

  @override
  String get exciterEvenInfo =>
      'Blends even-order harmonics (2nd, 4th) into the generated harmonics for a warmer, tube-like tone. 0 keeps odd-only harmonics.';

  @override
  String get exciterHifreqInfo =>
      'Harmonics from content above this freq only. Go lower for MP3s lacking highs, higher for harsh sibilance.';

  @override
  String get haasDelay => 'Delay';

  @override
  String get haasMix => 'Differential mix';

  @override
  String get haasSide => 'Delay side';

  @override
  String get haasSideRight => 'Right channel';

  @override
  String get haasSideLeft => 'Left channel';

  @override
  String get fxCatSpatial => 'Spatial Effects';

  @override
  String get fxCatStereoOnly => 'Stereo Only';

  @override
  String get fxCatLate => 'Exciter & Output';

  @override
  String get spatialTitle => 'Spatial';

  @override
  String get spatialHint =>
      'Parametric-HRTF and early-reflection virtual stage with optional user HRIR, 5.1.2 height channels, head following and 3D orbit. Late reverb stays in the reverb card.';

  @override
  String get spatialStyle => 'Style';

  @override
  String get spatialStyleInfo =>
      'Curated spatial presets: instantly applies calibrated room reflections, speaker width, and vocal focus.';

  @override
  String get spatialStyleCinema => 'Cinema';

  @override
  String get spatialStyleImaging => 'Imaging';

  @override
  String get spatialStyleNeutral => 'Neutral';

  @override
  String get spatialStyleCustom => 'Custom';

  @override
  String get spatialRoom => 'Room';

  @override
  String get spatialWidth => 'Width';

  @override
  String get spatialCenter => 'Center';

  @override
  String get spatialOutGain => 'Output';

  @override
  String get spatialAutoGain => 'Auto gain';

  @override
  String get spatialMix => 'Spatial mix';

  @override
  String get spatialMixInfo =>
      'Dry/spatial blend. 0% equals bypass, 100% is full virtualization';

  @override
  String get spatialElevation => 'Elevation';

  @override
  String get spatialElevationInfo =>
      'Global height cue applied to virtual sources (including 5.1.2 TFL/TFR) and the pinna elevation hint.';

  @override
  String get spatialBinaural => 'Multichannel binaural';

  @override
  String get spatialBinauralInfo =>
      'With the headphone output target, renders all 4/5.1/6.1/7.1/5.1.2 channels to binaural stereo (FL/FR output; LFE is low-pass mixed in; other channels are not output separately) and takes over \'Channel Mode\'. With the speaker target this switch has no effect and the physical multichannel output is kept.';

  @override
  String get spatialOutput => 'Output target';

  @override
  String get spatialOutputInfo =>
      'Selects the render path. Headphones: allow multichannel binaural virtualization. Speakers: keep the physical multichannel output and ignore the binaural switch. Auto: legacy behavior, routing unchanged.';

  @override
  String get spatialOutputAuto => 'Auto';

  @override
  String get spatialOutputHeadphones => 'Headphones';

  @override
  String get spatialOutputSpeakers => 'Speakers';

  @override
  String get spatialBinauralUnavailable =>
      'Multichannel binaural is available only with the headphone target and at least 4 working channels; with speakers the physical output is kept.';

  @override
  String get spatialHintBinauralAll =>
      'Binaural render: all input channels are HRTF/room-mixed into FL/FR binaural output (LFE is low-pass mixed in).';

  @override
  String get spatialHintMatrixPath =>
      'Matrix path: folds to stereo; with headphones this card acts on the folded L/R, while with speakers the virtualizer is skipped to keep physical multichannel.';

  @override
  String get spatialMotion => 'Image motion';

  @override
  String get spatialMotionInfo =>
      'None = fixed front; Head follow = rotate the stage with head orientation/tracker; 3D orbit = engine auto-rotates the image at the configured speed.';

  @override
  String get spatialMotionNone => 'None';

  @override
  String get spatialMotionHead => 'Head follow';

  @override
  String get spatialMotionOrbit => '3D orbit';

  @override
  String get spatialMotionNoneInfo =>
      'The image stays fixed at front and does not follow the head or time.';

  @override
  String get spatialMotionSpeed => 'Orbit speed';

  @override
  String get spatialMotionSpeedInfo =>
      '3D orbit angular speed (°/s); 0 keeps it static, negative reverses direction.';

  @override
  String get spatialMotionDirection => 'Orbit direction';

  @override
  String get spatialMotionCw => 'Clockwise';

  @override
  String get spatialMotionCcw => 'Counter-clockwise';

  @override
  String get spatialMotionOrbitInfo =>
      'The engine rotates azimuth while adding a ±18° elevation sway, producing 3D motion without an external tracker.';

  @override
  String get spatialHeadTrack => 'Auto follow';

  @override
  String get spatialHeadTrackInfo =>
      'Receives OpenTrack UDP pose (port editable in the field; listens on this machine\'s loopback address only, so OpenTrack must run on the same computer); without data the head stays at 0°. Off uses the manual angles.';

  @override
  String get spatialHeadAzim => 'Horizontal angle';

  @override
  String get spatialHeadAzimInfo =>
      'Manual yaw; overridden by external data while auto follow is on.';

  @override
  String get spatialHeadPitch => 'Vertical angle';

  @override
  String get spatialHeadPitchInfo =>
      'Manual pitch (second degree of freedom); overridden by external data while auto follow is on.';

  @override
  String get spatialHeadPort => 'Port';

  @override
  String get spatialHeadNoData =>
      'While auto follow is on and no data arrives, the head stays at 0°; the sliders are read-only.';

  @override
  String get spatialHeadRoll => 'Head roll';

  @override
  String get spatialHeadRollInfo =>
      'Head roll; approximated as a binaural gain tilt and overridden by OpenTrack 6DoF data.';

  @override
  String get spatialHeadPortInvalid =>
      'Port must be an integer from 1 to 65535';

  @override
  String get spatialHeadRecenter => 'Recenter head';

  @override
  String get spatialDistance => 'Source distance';

  @override
  String get spatialDistanceInfo =>
      'Virtual source distance/air absorption: 0% keeps legacy behavior; higher values attenuate direct sound and darken highs with distance.';

  @override
  String get spatialLateSend => 'Spatial reverb send';

  @override
  String get spatialLateSendInfo =>
      'Late binaural reverb send inside the spatial component (independent of the reverb card); 0% is off. Adds out-of-head depth and a tail to headphone rendering.';

  @override
  String get spatialHrtfTitle => 'User HRIR';

  @override
  String get spatialHrtfImportTitle =>
      'Select HRIR folder (with manifest.json)';

  @override
  String get spatialHrtfImport => 'Import HRIR';

  @override
  String get spatialHrtfClear => 'Remove';

  @override
  String get spatialHrtfHint =>
      'Choose a folder containing manifest.json and per-direction WAVs; no third-party HRIR is bundled.';

  @override
  String spatialHrtfLoaded(String name, int count, int taps) {
    return '$name · $count directions · $taps taps';
  }

  @override
  String get spatialHrtfLocalOnly =>
      'HRIR import is only available in local engine mode (switch System APO back to the local engine)';

  @override
  String spatialHrtfShapeError(String detail) {
    return 'HRIR payload has an unexpected shape and was rejected: $detail';
  }

  @override
  String get hrtfErrDirMissing => 'HRIR folder does not exist';

  @override
  String get hrtfErrManifestMissing => 'manifest.json is missing';

  @override
  String hrtfErrManifestReadFailed(String detail) {
    return 'Failed to read manifest.json: $detail';
  }

  @override
  String hrtfErrManifestTooLarge(String size, String max) {
    return 'manifest.json is too large ($size B > $max B)';
  }

  @override
  String get hrtfErrManifestNotObject => 'manifest.json must be an object';

  @override
  String hrtfErrManifestParseFailed(String detail) {
    return 'Failed to parse manifest.json: $detail';
  }

  @override
  String get hrtfErrVersionUnsupported => 'manifest.version must be 1';

  @override
  String get hrtfErrDirectionsEmpty => 'directions must not be empty';

  @override
  String hrtfErrDirectionsTooMany(String count, String max) {
    return 'Too many directions: $count (max $max)';
  }

  @override
  String hrtfErrDirectionNotObject(String index) {
    return 'directions[$index] is not an object';
  }

  @override
  String hrtfErrDirectionAngleType(String index) {
    return 'directions[$index].az/el must be numbers';
  }

  @override
  String hrtfErrDirectionAngleRange(String index) {
    return 'directions[$index] angle out of range';
  }

  @override
  String hrtfErrDirectionFileChannels(String index, String channels) {
    return 'directions[$index].file must be a stereo WAV (L/R), got ${channels}ch';
  }

  @override
  String hrtfErrDirectionPairMissing(String index) {
    return 'directions[$index] needs file or left+right';
  }

  @override
  String hrtfErrDirectionPairRateMismatch(String index) {
    return 'directions[$index] L/R sample rates differ';
  }

  @override
  String hrtfErrSampleRateMismatch(String a, String b) {
    return 'All direction WAVs must share one sample rate ($a vs $b)';
  }

  @override
  String get hrtfErrTapsInvalid => 'Invalid taps';

  @override
  String hrtfErrTapsTooLarge(String max) {
    return 'taps must be ≤ $max';
  }

  @override
  String get hrtfErrFileTooShort => 'HRIR file is too short';

  @override
  String get hrtfErrFileMagicMismatch => 'HRIR file magic mismatch';

  @override
  String get hrtfErrFileVersionUnsupported => 'Unsupported HRIR file version';

  @override
  String get hrtfErrFileDirectionsInvalid => 'Invalid HRIR direction count';

  @override
  String get hrtfErrFileTapsInvalid => 'Invalid HRIR taps';

  @override
  String get hrtfErrFileTruncated => 'HRIR file data is truncated';

  @override
  String get hrtfErrFileTooLarge => 'HRIR file is too large';

  @override
  String get hrtfErrFileSampleRateInvalid => 'Invalid HRIR sample rate';

  @override
  String get hrtfErrFileNonFinite => 'HRIR file contains non-finite values';

  @override
  String get hrtfErrFileAngleRange => 'HRIR direction angle out of range';

  @override
  String hrtfErrPathOutsidePackage(String path) {
    return 'File path must stay inside the HRIR package: $path';
  }

  @override
  String hrtfErrPathEscapesDir(String path) {
    return 'File path escapes the HRIR folder: $path';
  }

  @override
  String hrtfErrWavMissing(String path) {
    return 'WAV not found: $path';
  }

  @override
  String hrtfErrWavUnreadable(String path, String detail) {
    return 'WAV is not accessible: $path ($detail)';
  }

  @override
  String hrtfErrWavTooLarge(String size, String max, String path) {
    return 'WAV is too large (${size}B > ${max}B): $path';
  }

  @override
  String hrtfErrWavTooShort(String path) {
    return 'WAV is too short: $path';
  }

  @override
  String hrtfErrNotWav(String path) {
    return 'Not a WAV file: $path';
  }

  @override
  String hrtfErrWavMissingChunks(String path) {
    return 'WAV is missing fmt/data chunks: $path';
  }

  @override
  String hrtfErrWavChannelsUnsupported(String path) {
    return 'Only mono/stereo WAV is supported: $path';
  }

  @override
  String hrtfErrWavFormatUnsupported(String path) {
    return 'Only PCM/float WAV is supported: $path';
  }

  @override
  String hrtfErrWavSampleRateInvalid(String rate, String path) {
    return 'Invalid WAV sample rate ($rate; must be 8000–192000): $path';
  }

  @override
  String get hrtfErrWavBitDepthInvalid => 'Invalid WAV bit depth';

  @override
  String hrtfErrWavNoFrames(String path) {
    return 'WAV has no complete sample frames: $path';
  }

  @override
  String hrtfErrWavNonFinite(String path) {
    return 'WAV contains non-finite samples (NaN/Inf): $path';
  }

  @override
  String get hrtfErrFloatWavBitsUnsupported =>
      'Float WAV supports only 32/64-bit';

  @override
  String hrtfErrPcmBitsUnsupported(String bits) {
    return 'Unsupported $bits-bit PCM';
  }

  @override
  String get hrtfErrImportTimeout =>
      'HRIR import timed out: no reply from the engine';

  @override
  String hrtfErrSaveFailed(String detail) {
    return 'Failed to save the HRIR profile: $detail';
  }

  @override
  String hrtfErrRestoreFailed(String detail) {
    return 'Failed to restore the HRIR profile: $detail';
  }

  @override
  String hrtfErrDeleteFailed(String detail) {
    return 'Failed to delete the HRIR profile file (it may come back after restart): $detail';
  }

  @override
  String get spatialHrtfError => 'HRIR error';

  @override
  String get spatialHrtfUse => 'Use imported HRIR';

  @override
  String get spatialHrtfUseInfo =>
      'Replaces parametric HRTF with the imported profile; falls back automatically when no profile is loaded.';

  @override
  String get src51Fold => 'Fold-down';

  @override
  String get src51Pass => 'Passthrough';

  @override
  String get src51Hint =>
      'Multichannel files: Fold-down runs them through the engine; Passthrough plays them untouched. If the output device has fewer channels, it folds down automatically.';

  @override
  String get bassmonoFreq => 'Bass Mono Frequency';

  @override
  String get stArbmag => 'Arbitrary-response EQ';

  @override
  String get stScript => 'Script';

  @override
  String get chainTitle => 'Processing Chain';

  @override
  String get chainOrderTitle => 'Order & Status';

  @override
  String get chainOrderHint =>
      'Drag to reorder processing (top-down); tap \"Apply\" when changed. Each node can be bypassed/enabled independently; per-node live stereo meters on the right.';

  @override
  String get chainOrderMcHint =>
      'In discrete multichannel mode the engine fixes the processing order. Nodes can still be bypassed or enabled; live meters remain available.';

  @override
  String get chainReset => 'Reset to Defaults';

  @override
  String get chainReserved => 'Reserved';

  @override
  String get chainGrpInput => 'Input Shaping';

  @override
  String get chainGrpTone => 'Tone & Dynamics';

  @override
  String get chainGrpEqScript => 'EQ & Script';

  @override
  String get chainGrpSound => 'Soundstage';

  @override
  String get chainGrpSpatial => 'Spatial';

  @override
  String get chainGrpOut => 'Output Stage';

  @override
  String get lpManual => 'Manual';

  @override
  String get exciterMode => 'Mode';

  @override
  String get exciterModeTooltip =>
      'Generates high-frequency harmonics via nonlinear transfer functions to restore presence.';

  @override
  String get exciterAmountInfo =>
      'Controls the blend level of generated high-frequency harmonics. Enhances airiness and clarity.';

  @override
  String get eqModeLabel => 'Mode';

  @override
  String get eqModeTooltip =>
      'EQ band mode. Drag nodes vertically on the canvas to adjust gain, double click to reset to 0dB, and tune Q sharpness on the right.';

  @override
  String get haasSideTooltip =>
      'Haas Effect surround: Delays one channel by 0~25ms to create an expansive, out-of-head 3D soundstage using binaural time arrival differences.';

  @override
  String get inputGate => 'Input Gate';

  @override
  String get inputGain => 'Master Input Gain';

  @override
  String get channelBalanceHint =>
      'Per-channel independent level scaling. Final channel volume = master input gain × individual balance.';

  @override
  String get channelLeft => 'Left Channel (L)';

  @override
  String get channelRight => 'Right Channel (R)';

  @override
  String get inputStageIn => 'DSP Input';

  @override
  String get inputStageOut => 'DSP Output';

  @override
  String get inputMeterIn => 'Input';

  @override
  String get inputMeterOut => 'Output';

  @override
  String get chainStagePreDsp => 'Pre-DSP';

  @override
  String get chainStagePreVendor => 'Pre-DSP Chain';

  @override
  String get chainStagePostVendor => 'Post-DSP Chain';

  @override
  String get chainStagePostReverb => 'Post-Reverb';

  @override
  String get chainStagePostLimiter => 'Post-Limiter';

  @override
  String chainSlotActive(int n, String name, String fmt) {
    return 'Slot $n: $name ($fmt)';
  }

  @override
  String chainSlotEmpty(int n) {
    return 'Slot $n: no plugin loaded';
  }

  @override
  String get chainSlotBypassed => 'Bypassed (thru)';

  @override
  String get chainSlotProcessing => 'Processing';

  @override
  String get chainSlotRemoteFailed => 'Plugin host lost - bypassed';

  @override
  String get chainPdcLabel => 'Delay compensation (PDC)';

  @override
  String get chainPdcBridgeUnsupported =>
      'PDC sync is unavailable in bridge/APO modes (in-process chain only)';

  @override
  String chainSlotStatusLine(String a, int b) {
    return 'Status: $a • latency: $b samples';
  }

  @override
  String get chainSlotHint =>
      'Pick an effect on the Plugins page to load into this slot';

  @override
  String get chainOpenGui => 'Open Native UI (GUI)';

  @override
  String get chainBypassed => 'Bypassed';

  @override
  String lpChars(int n) {
    return '$n chars';
  }

  @override
  String get lpReady => 'Ready';

  @override
  String lpIssues(int n) {
    return '$n';
  }

  @override
  String lpIssueAt(int line, String msg) {
    return 'Line $line: $msg';
  }

  @override
  String get lpAddDir => 'Add External Folder';

  @override
  String get convIrTitle => 'Impulse Response (IR)';

  @override
  String convFramesLine(int frames, String dur, int ch, String peak, int rate) {
    return '$frames frames · $dur · ${ch}ch · peak $peak dBFS · src ${rate}Hz';
  }

  @override
  String get ddcFilterTitle => 'VDC Filter';

  @override
  String get stBand0 => 'Low';

  @override
  String get stBand1 => 'Low-Mid';

  @override
  String get stBand2 => 'Mid';

  @override
  String get stBand3 => 'High-Mid';

  @override
  String get stBand4 => 'High';

  @override
  String get stBandHint =>
      'Per-band fine tuning: individual band amounts scale dynamically with the master expansion slider above';

  @override
  String get presetFactoryTitle => 'Factory tuning presets';

  @override
  String get presetUserTitle => 'My custom presets';

  @override
  String get presetUserEmpty =>
      'No custom presets yet — save below after tuning';

  @override
  String presetLoadedFactory(String name) {
    return 'Loaded factory preset: $name';
  }

  @override
  String presetLoadedUser(String name) {
    return 'Loaded custom preset: $name';
  }

  @override
  String get presetSaveHint =>
      'Enter a name to save current state as a user preset';

  @override
  String get sliderResetTip => 'Click to reset to default';

  @override
  String get plugAddDirTitle => 'Add Plugin Search Folder';

  @override
  String get plugAddDirPrompt =>
      'Enter or paste the full folder path containing 64-bit VST3 / CLAP effects:';

  @override
  String get plugAddScan => 'Add & Scan';

  @override
  String get plugTitle => 'Plugin Center';

  @override
  String get plugUnsupported => 'Plugins are not available on this platform';

  @override
  String get plugLibTitle => 'Third-party Effect Library';

  @override
  String get plugDeepScan => 'Deep scan';

  @override
  String get plugScan => 'Scan';

  @override
  String get plugScanning => 'Scanning...';

  @override
  String get plugScanPreparing => 'Enumerating plugin folders…';

  @override
  String plugScanProgressCount(int done, int total, int found) {
    return 'Scanned $done/$total · $found plugins found';
  }

  @override
  String get plugScanNoVerify =>
      'Quick scan never loads plugins: metadata only, verified on mount';

  @override
  String get plugOpenFolder => 'Open Standard VST3 Folder';

  @override
  String get plugSearchHint => 'Search plugin name, vendor or path...';

  @override
  String plugSlot(int n) {
    return 'Slot $n (Slot $n)';
  }

  @override
  String get plugBypassed => 'Bypassed';

  @override
  String get plugCustomTitle => 'Plugin Scan Folders';

  @override
  String get plugCustomHint =>
      'Check the folders to scan (standard platform folders are pre-added; the built-in folder cannot be removed). Only checked folders and their subfolders are scanned.';

  @override
  String get plugCustomAdd => 'Add Folder';

  @override
  String get plugCustomEmpty =>
      'The scan folder list is empty. Use \"Add folder\" to pick a plugin directory.';

  @override
  String plugMountTitle(int n) {
    return 'Mount Status (Slot $n)';
  }

  @override
  String plugMountEmpty(int n) {
    return 'Slot $n has no third-party plugin loaded';
  }

  @override
  String get plugMountEmptyHint =>
      'Pick an installed VST3 / CLAP / VST2 plugin from the library list below to load';

  @override
  String plugMountedTitleNamed(int n, String name) {
    return 'Currently Loaded Plugin (Slot $n): $name';
  }

  @override
  String plugEditorTitleNamed(int n, String name) {
    return '$name (Slot $n)';
  }

  @override
  String get plugApoEditHint =>
      'In APO mode, editor changes normally apply when the editor closes. Apply them right away:';

  @override
  String get plugApplyNow => 'Apply now';

  @override
  String get plugAutoApply => 'Auto apply';

  @override
  String get plugRestoreOpen => 'Restore as opened';

  @override
  String get plugOpenGuiBtn => 'Open UI (GUI)';

  @override
  String get plugRouteBypassed => 'Bypass';

  @override
  String get abSlotA => 'Preset A';

  @override
  String get abSlotB => 'Preset B';

  @override
  String get abAutoSave => 'Auto save';

  @override
  String abInheritFrom(String src) {
    return 'Inherit from $src';
  }

  @override
  String get abReset => 'Reset (clear this preset, source untouched)';

  @override
  String get abResetDone => 'Preset reset';

  @override
  String get plugRouteLocked => 'Locked';

  @override
  String get plugChStereoOnly =>
      'VB mode feeds only stereo (L/R) per bus into the plugin chain';

  @override
  String get plugLoading => 'Loading…';

  @override
  String get vbRouteLoading => 'Loading · passthrough';

  @override
  String get vbRouteReleasing => 'Releasing · passthrough';

  @override
  String get vbRouteFailed => 'Failed · passthrough';

  @override
  String get vbRouteNotApplied => 'Not active · passthrough';

  @override
  String get plugUnloading => 'Unloading…';

  @override
  String get plugUnloadFromSlot => 'Unload from This Slot';

  @override
  String plugLoadToSlot(int n) {
    return 'Load into Slot $n';
  }

  @override
  String get plugLatencyLabel => 'Measured Audio Latency';

  @override
  String get plugStageLabel => 'Signal-chain insert stage:';

  @override
  String get plugFilterAll => 'All';

  @override
  String get plugNoPlugins => 'No third-party plugins detected';

  @override
  String get plugNoPluginsHint =>
      'Make sure plugins live in system VST3 / CLAP paths, or add a custom folder above and rescan';

  @override
  String get plugNoMatch => 'No plugins match the current search/filter';

  @override
  String get plugIncompatibleBadge => '32-bit incompatible';

  @override
  String get plugIncompatibleHint =>
      'This is a 32-bit plugin. AuraDSP is a 64-bit host and cannot load it; please install the 64-bit version.';

  @override
  String plugPlatformIncompatibleBadge(String platform) {
    return '$platform plugin — incompatible';
  }

  @override
  String plugPlatformIncompatibleHint(String platform, String host) {
    return 'This plugin is a $platform binary. The current $host build cannot load it; install the build for that platform.';
  }

  @override
  String get plugUnreadableBadge => 'Unsupported';

  @override
  String get plugUnreadableHint =>
      'Unrecognized binary format or the file is corrupted.';

  @override
  String plugBundleContains(int count) {
    return '$count plugins';
  }

  @override
  String plugSlotActive(int n) {
    return 'Slot $n active';
  }

  @override
  String plugSlotBypassed(int n) {
    return 'Slot $n bypassed';
  }

  @override
  String get plugUnknownVendor => 'Unknown vendor';

  @override
  String get plugThirdParty => 'Third-party plugin';

  @override
  String plugSlotPluginLine(String name, String stage) {
    return '$name • [$stage]';
  }

  @override
  String get plugSlotNoFx => 'No effect loaded';

  @override
  String get chainActive => 'Active';

  @override
  String get plugPartialBypass => 'Partial bypass';

  @override
  String get chainBypass => 'Bypass';

  @override
  String get plugActive => 'Active';

  @override
  String get lpSaveFailed => 'Save failed (bad name or unwritable disk)';

  @override
  String get lpFileImportFailed =>
      'Script import failed: the file is unreadable or not valid text';

  @override
  String get gateStateOpen => 'OPEN';

  @override
  String get gateStateHold => 'HOLD';

  @override
  String get gateStateClosed => 'CLOSED';

  @override
  String get chainVstTitle =>
      'Third-party VST / CLAP Plugin Slots & Stage Order';

  @override
  String get chainVstHint =>
      'Mount multiple slots in parallel; set each plugin\'s insert stage and order on the global chain below.';

  @override
  String get compTitle => 'Dynamic Compressor';

  @override
  String get compHint =>
      'Smooths out loud peaks and lifts subtle details for a cohesive sound. The right meter displays real-time gain reduction (GR).';

  @override
  String get compExpert => 'Expert / Engine analysis';

  @override
  String get compQuickHint =>
      'Threshold sets where compression starts, Ratio sets how hard it compresses, and Attack/Release set how fast it engages and recovers.';

  @override
  String get compGranularity => 'Granularity';

  @override
  String get compGranularityVeryLow => 'Very low';

  @override
  String get compGranularityLow => 'Low';

  @override
  String get compGranularityMedium => 'Medium';

  @override
  String get compGranularityHigh => 'High';

  @override
  String get compGranularityVeryHigh => 'Very high';

  @override
  String get compGranularityCoarse => 'Coarse (Low Load)';

  @override
  String get compGranularityNormal => 'Standard (Balanced)';

  @override
  String get compGranularityFine => 'Fine (Multi-band)';

  @override
  String get compGranularityUltraFine => 'Ultra-fine (Narrow-band)';

  @override
  String get compGranularityMaximum => 'Maximum (Narrowest-band)';

  @override
  String get compTfresolution => 'TF Resolution';

  @override
  String get compTfresZeroLatencyShort => 'Zero';

  @override
  String get compTfresTransientShort => 'Transient';

  @override
  String get compTfresBalancedShort => 'Balanced';

  @override
  String get compTfresFineShort => 'Fine';

  @override
  String get compTfresTransient => 'Transient';

  @override
  String get compTfresBalanced => 'Balanced';

  @override
  String get compTfresFine => 'High Frequency';

  @override
  String get compTfresZeroLatency => 'Zero Latency (Full-rate)';

  @override
  String get compMultibandFineTune => 'Band weights (spectral compression)';

  @override
  String compBandEffectiveRange(
    String minRatio,
    String maxRatio,
    String ratio,
  ) {
    return 'Per-band effective ratio $minRatio:1 – $maxRatio:1 (global $ratio:1 × band weights)';
  }

  @override
  String get compFreeFrequency => 'Free frequency adjustment';

  @override
  String get compResetFrequencies => 'Reset frequencies';

  @override
  String get compTransferIllustrative =>
      'Transfer curve illustrative · GR: engine-measured (max of selected channels) · Input ball: FL/FR';

  @override
  String get compModePairBadge => 'Pair mode';

  @override
  String get compModePairHint =>
      'Allocates compression slots per channel pair to save CPU and memory: a full pair shares one detector; a half-selected pair processes the chosen channel on its own, without pair linking.';

  @override
  String get compModeSemiSelectedWarning =>
      'Half-selected pair: the chosen channel compresses on its own, without pair linking';

  @override
  String get autoGainCompensation => 'Auto Gain Compensation';

  @override
  String get autoGainCompensationTooltip =>
      'Dynamically compensates output level to prevent inter-stage clipping.';

  @override
  String get outputGainGate => 'Output Gain Trim';

  @override
  String get outputGainGateTooltip =>
      'Fine-tune the output level of this stage (-12.0 to +6.0 dB).';

  @override
  String get arbmagSubtitle =>
      'Based on an 8192-point causal minimum-phase FIR convolution engine. Supports AutoEq GraphicEQ curves or custom frequency responses to calibrate headphones and speakers with high precision.';

  @override
  String get arbmagPresetFlat => 'Flat';

  @override
  String get arbmagPresetHarman => 'Harman Curve';

  @override
  String get arbmagPresetDiffuse => 'Diffuse Field';

  @override
  String get arbmagImport => 'Import';

  @override
  String get arbmagPaste => 'Paste';

  @override
  String get arbmagClear => 'Clear Curve';

  @override
  String get arbmagEmptyHint =>
      'No curve loaded. Select a target preset above, import an AutoEq GraphicEQ file, or paste code.';

  @override
  String get arbmagEditor => 'GraphicEQ Code Editor';

  @override
  String get arbmagApply => 'Apply';

  @override
  String get crossfeedTitle => 'Crossfeed';

  @override
  String get crossfeedMode => 'Mode';

  @override
  String get crossfeedDesc =>
      'Simulates acoustic crosstalk to relieve headphone in-the-head listening fatigue';

  @override
  String get crossfeedModeDefault => 'Default Standard';

  @override
  String get crossfeedModeChuMoy => 'Chu Moy Classic';

  @override
  String get crossfeedModeJanMeier => 'Jan Meier Enhanced';

  @override
  String get crossfeedModeCustom => 'Custom';

  @override
  String get crossfeedCutoff => 'Cutoff Frequency';

  @override
  String get crossfeedFeed => 'Feed Level';

  @override
  String get fxCatFront => 'Front Shaping';

  @override
  String get fxCatCore => 'Core Processing';

  @override
  String get channelCenter => 'Center (C)';

  @override
  String get channelLfe => 'LFE';

  @override
  String get channelSurroundLeft => 'Surround Left (SL)';

  @override
  String get channelSurroundRight => 'Surround Right (SR)';

  @override
  String get channelBackLeft => 'Back Left (BL)';

  @override
  String get channelBackRight => 'Back Right (BR)';

  @override
  String inputChannelsCount(int n) {
    return '$n Channels';
  }

  @override
  String inputBalanceTuned(int n) {
    return 'Tuned $n ch';
  }

  @override
  String get inputBalanceDefault => '100% Default Balance';

  @override
  String get eqPresetElectronic => 'Electronic (EDM)';

  @override
  String get eqPresetHiphop => 'Hip-Hop';

  @override
  String get eqPresetAcoustic => 'Acoustic';

  @override
  String get eqPresetMetal => 'Metal';

  @override
  String get eqPresetPodcast => 'Podcast';

  @override
  String get convIrPrompt => 'Enter or select Impulse Response (IR) file path:';

  @override
  String get convLoadIr => 'Load IR';

  @override
  String get ddcVdcPrompt => 'Enter or select VDC calibration file path:';

  @override
  String get ddcLoadVdc => 'Load VDC';

  @override
  String get arbmagPrompt =>
      'Enter or select AutoEq / GraphicEQ curve file path:';

  @override
  String get testAudioWavPrompt =>
      'Enter or select test audio (WAV) file path:';

  @override
  String get testAudioMp3Prompt => 'Enter or select MP3 audio file path:';

  @override
  String get testAudioAnyPrompt =>
      'Enter or select a test audio (WAV/MP3) file path:';

  @override
  String get testAudioLoad => 'Load Audio';

  @override
  String get pathPickerConfirm => 'Confirm';

  @override
  String get pathPickerBrowse => 'Browse...';

  @override
  String get pathPickerClear => 'Clear';

  @override
  String get pathPickerSelectDir => 'Select This Directory';

  @override
  String get pathPickerErrEmpty => 'Path cannot be empty';

  @override
  String get pathPickerErrDirNotExist =>
      'Directory does not exist or access denied';

  @override
  String get pathPickerErrFileNotExist =>
      'File does not exist or access denied';

  @override
  String pathPickerErrFormat(String exts) {
    return 'Unsupported file format (supported: $exts)';
  }

  @override
  String pathPickerSupported(String exts) {
    return 'Supported formats: $exts';
  }

  @override
  String get errEngineClosed => 'Engine is not running';

  @override
  String get errEngineBusy => 'Engine busy, retry later';

  @override
  String get errInvalidLength => 'Invalid length';

  @override
  String get errInvalidEncoding => 'Invalid encoding';

  @override
  String get errInvalidPath => 'Invalid path';

  @override
  String get errBufferTooSmall => 'Insufficient buffer space';

  @override
  String get errFileTooSmall => 'File too small';

  @override
  String get errFileTooLarge => 'File size exceeds the limit';

  @override
  String get errOutOfRange => 'Value out of allowed range';

  @override
  String get errOutOfMemory => 'Out of memory';

  @override
  String get errParseFailed => 'Content parsing failed';

  @override
  String get errIoFailed => 'File I/O failed';

  @override
  String get errRejected => 'Value rejected by engine';

  @override
  String get errUnsupported => 'Unsupported operation';

  @override
  String get errReadOnly => 'Parameter is read-only';

  @override
  String get errInternal => 'Internal engine error';

  @override
  String get errHostUnavailable => 'Host unavailable';

  @override
  String get lpConsole => 'Console';

  @override
  String get lpConfirmDiscardTitle => 'Discard Changes?';

  @override
  String get lpConfirmDiscardBody =>
      'The current script has unsaved modifications. Loading new content will discard these changes. Proceed?';

  @override
  String get lpConfirmDiscardAction => 'Discard & Load';

  @override
  String get lpConsoleClear => 'Clear Output';

  @override
  String get lpExpandEditor => 'Fullscreen editor';

  @override
  String get lpCollapseEditor => 'Collapse';

  @override
  String get lpUncompiled => 'Uncompiled';

  @override
  String get lpRunningOldCode => 'Running previous code';

  @override
  String get lpCompileSuccess => 'Compiled successfully';

  @override
  String get lpCompilingScript => 'Compiling script…';

  @override
  String get lpEyebrowDsp => 'Programmable DSP';

  @override
  String get lpTitleEditor => 'EEL2 Editor';

  @override
  String get lpTargetStereo => 'Stereo Script';

  @override
  String get lpTargetMultichannel => 'Multichannel Script';

  @override
  String get lpMcApoUnsupported =>
      'Multichannel scripts are unavailable in System APO mode';

  @override
  String get lpMcHint =>
      'Runs in multichannel mode (channels > 2); reads/writes all 8 channels spl0..spl7';

  @override
  String get lpBtnApplied => 'Applied';

  @override
  String get lpBtnUnapplied => 'Apply';

  @override
  String get lpBtnCompile => 'Compile';

  @override
  String get lpTooltipCompileFirst => 'Code modified; compile before applying';

  @override
  String get lpMenuFile => 'File';

  @override
  String get lpMenuMore => 'More';

  @override
  String get lpFileNewBlank => 'New Blank Script';

  @override
  String get lpFileNewFromTemplate => 'New from Template...';

  @override
  String get lpFileImportApo => 'Import APO Preset...';

  @override
  String get lpFileImportEel => 'Import EEL Script...';

  @override
  String get lpFileSaveAs => 'Save As...';

  @override
  String get lpFileSaveAsPrompt => 'Enter destination path and filename:';

  @override
  String get lpFileOverwriteConfirmTitle => 'File Already Exists';

  @override
  String lpFileOverwriteConfirmBody(String name) {
    return 'The file \"$name\" already exists. Overwrite it?';
  }

  @override
  String get lpFileOverwriteConfirmAction => 'Overwrite';

  @override
  String get lpMenuEdit => 'Edit';

  @override
  String get lpEditFindReplace => 'Find & Replace';

  @override
  String get lpEditToggleOutline => 'Code Outline';

  @override
  String get lpEditFormat => 'Format Code';

  @override
  String get lpEditScrollToTop => 'Scroll to Top';

  @override
  String get lpBtnLibrary => 'Script Library';

  @override
  String get lpLibDialogTitle => 'EEL2 Script Library';

  @override
  String get lpLibOpenInExplorer => 'Browse in File Manager';

  @override
  String get lpLibDirInvalid => 'Directory does not exist or is invalid';

  @override
  String get lpLibSaveCurrent => 'Save current';

  @override
  String get lpSlidersCollapse => 'Collapse Panel';

  @override
  String get lpSlidersExpand => 'Expand Panel';

  @override
  String get lpTabScriptSliders => 'Script Sliders';

  @override
  String get lpTabInputChannels => 'Input Channels (8)';

  @override
  String get lpTabOutputChannels => 'Output Channels (8)';

  @override
  String get lpInputTrimHint =>
      '8-channel unified architecture input trim & master gain';

  @override
  String get lpOutputGainHint =>
      '8-channel independent output post-gain trim (-15dB ~ +15dB)';

  @override
  String get lpResetAll => 'Reset All';

  @override
  String get lpInputMasterGain => 'Master Input Gain';

  @override
  String get lpOutputMasterGain => 'Master Output Gain';

  @override
  String get lpNoScriptSliders => 'No adjustable variables declared in script';

  @override
  String get lpTooltipUnapplyToCompile =>
      'Compilation disabled while applied; unapply first';

  @override
  String get lpLibSystemInitial => '<System Default>';

  @override
  String get lpLibDirs => 'Script Directories';

  @override
  String get lpLibScriptList => 'Script list';

  @override
  String lpApoParseError(int line, String error) {
    return 'Syntax issue on line $line: $error';
  }

  @override
  String get lpApoNoFiltersPreampOnly => 'Preamp Only Mode (No Filters)';

  @override
  String get lpApoUnsupportedDirectiveTitle => 'Unsupported directives found';

  @override
  String get lpApoUnsupportedDirectiveHint =>
      'Device: / Include: / Copy cannot be evaluated here — choose how to handle them:';

  @override
  String get lpApoPolicyDropAfter => 'Drop everything after';

  @override
  String get lpApoPolicyDropScope => 'Drop the directive scope';

  @override
  String get lpApoPolicyIgnore => 'Ignore the qualifier, keep importing';

  @override
  String get lpApoPolicyDropAfterHint =>
      'Everything from the first unsupported directive to the end of file is skipped';

  @override
  String get lpApoPolicyDropScopeHint =>
      'Only the content scoped by the directive is skipped (a Device scope is dropped whole; Include/Copy skip just their own line, following lines import as usual)';

  @override
  String get lpApoClearConfirmTitle => 'Clear the input?';

  @override
  String get lpApoClearConfirmBody =>
      'The current input will be cleared. This cannot be undone.';

  @override
  String get lpApoReplaceConfirmBody =>
      'The current input will be replaced by the selected file. This cannot be undone.';

  @override
  String get lpApoPolicyIgnoreHint =>
      'The qualifier is ignored; following lines are imported as usual';

  @override
  String lpApoDroppedSummary(String range) {
    return 'Will skip lines $range';
  }

  @override
  String get lpApoTargetMultichannel => 'Multichannel script (liveprog.mc)';

  @override
  String get lpApoTargetStereo => 'Stereo script';

  @override
  String get lpApoMultichannelDetectedHint =>
      'Multichannel configuration detected — a multichannel script will be generated';

  @override
  String lpApoOutOfRangeNotice(int count, String lines) {
    return 'Rejected $count line(s) with out-of-range values (line $lines)';
  }

  @override
  String get lpApoMcUnsupported =>
      'Multichannel scripts are not available in the current mode — this configuration cannot be imported';

  @override
  String get lpApoInputTooLarge =>
      'Input too large: the text exceeds the import limit and was not parsed. Trim it or split the preset.';

  @override
  String get lpApoNoFiltersUnsupported =>
      'No filters were imported: this configuration only contains unsupported directives, so there is nothing to apply.';

  @override
  String get plugScanDirsSelectAll => 'Select all';

  @override
  String get plugScanDirsClear => 'Clear all checks';

  @override
  String plugScanDirsEnabledCount(int enabled, int total) {
    return '$enabled/$total enabled';
  }

  @override
  String get plugScanDirsBuiltin => 'Built-in';

  @override
  String get plugScanDirInvalid => 'Folder missing or no longer valid';

  @override
  String get plugScanDirsBuiltinHint =>
      'Folder shipped with the app; created automatically and cannot be removed';

  @override
  String get plugScanDirsRemove => 'Remove this folder';

  @override
  String get plugFormatSoon =>
      'Scanning and hosting for this format will arrive in a later release';

  @override
  String get pluginProbeTimeoutTitle => 'Plugin pre-check timed out';

  @override
  String get pluginProbeTimeoutBody =>
      'This plugin did not respond within 3 seconds and may be stuck during initialization. Try loading it anyway? (The shared plugin host may become unresponsive; other plugins loaded on that host can be bypassed.)';

  @override
  String get pluginProbeTimeoutRetry => 'Try anyway';

  @override
  String get liveprogFontReset => 'click to reset';

  @override
  String get presetDeleteTitle => 'Delete preset';

  @override
  String get presetDeleteBody => 'Delete this preset? This cannot be undone.';

  @override
  String get presetDeleteAction => 'Delete';

  @override
  String presetOverwritten(String name) {
    return 'Overwrote the existing preset \"$name\"';
  }

  @override
  String presetSavedAs(Object name) {
    return 'Saved as \"$name\" (renamed to avoid a factory preset name)';
  }

  @override
  String presetPartialApplied(Object name) {
    return 'Preset \"$name\" was only partially applied: effects unsupported in the current mode were left unchanged';
  }

  @override
  String get plug32BitBadge => '32-bit';

  @override
  String get plug32BitHint => '32-bit plugin (supported)';

  @override
  String get ambient => 'Ambient background';

  @override
  String get ambientLabel => 'Spectrum glow';

  @override
  String get ambientHint =>
      'Glow behind the home and visualizer pages that follows the music. Turn it off to stop drawing entirely and save GPU.';

  @override
  String get apoEndpointSelectedTag => 'Selected';

  @override
  String apoChannelsActual(String mode, String fill) {
    return 'Engine in effect: $mode · $fill';
  }

  @override
  String get apoChannelsGlobal =>
      'In APO mode, every attached device uses this same channel setup.';

  @override
  String get apoFillFill => 'Fill';

  @override
  String get apoFillGated => 'Gated';

  @override
  String get asioChainDisabledNotice =>
      'ASIO is off (processing paused, currently silent)';

  @override
  String get asioRenderFollowDefault => 'Follow system default';

  @override
  String get asioSinkActual => 'Device actually in use';

  @override
  String get asioSinkDefaultTag => 'system default';

  @override
  String get milkdropLibraryTitle => 'MilkDrop presets';

  @override
  String get milkdropAddDirectory => 'Add folder';

  @override
  String get milkdropClose => 'Close';

  @override
  String get milkdropEmptyLibrary => 'No preset folder found';

  @override
  String get milkdropBuiltinRoot => 'Built-in';

  @override
  String get milkdropFolderColumn => 'Folders';

  @override
  String get milkdropEmptyColumn => 'Empty';

  @override
  String get milkdropPresetLibrary => 'Preset Library';

  @override
  String get milkdropAddPresetDirectory => 'Add MilkDrop Preset Folder';

  @override
  String get milkdropPathRejected =>
      'MilkDrop preset path is not trusted and was not applied';

  @override
  String get androidModeRoot => 'Root';

  @override
  String get androidModeRootless => 'Rootless';

  @override
  String get androidModePlain => 'Exclusive';

  @override
  String get androidModeShizukuShort => 'Shizuku';

  @override
  String get androidModeClassic => 'Classic';

  @override
  String get androidModeEnhanced => 'Enhanced';

  @override
  String get androidModeSystemFx => 'System Global';

  @override
  String get androidModeSystemFxDesc =>
      'No capture — processes through the system\'s own effects';

  @override
  String get androidModeSystemFxHint =>
      'Processes all system sound through the system\'s built-in effect channel: only EQ, bass, compression and limiting apply (approximately); other effects don\'t take part. Can\'t be used together with global effect apps like Poweramp EQ or Wavelet.';

  @override
  String get androidModePlainDesc =>
      'Capture and exclusive output, no root needed';

  @override
  String get exclusiveNoticeTitle => 'About Plain Exclusive mode';

  @override
  String get exclusiveNoticeMediaTag => 'Media';

  @override
  String get exclusiveNoticeAlarmTag => 'Alarm';

  @override
  String get exclusiveNoticeMedia =>
      'Media input: captures the media sound that\'s playing and processes it.';

  @override
  String get exclusiveNoticeAlarm =>
      'Alarm output: processed sound plays through the alarm channel, so silent mode and Do Not Disturb won\'t block it.';

  @override
  String get exclusiveNoticeMuted =>
      'While exclusive mode is on, media volume is forced to 0 and comes back when processing stops. If both the notification and alarm channels are unavailable, this mode can\'t start.';

  @override
  String get exclusiveNoticeConfirm => 'Got it';

  @override
  String exclusiveNoticeWait(int seconds) {
    return 'Confirm in ${seconds}s';
  }

  @override
  String get androidModeShizukuDesc =>
      'Process only the selected apps (needs Shizuku)';

  @override
  String get androidModeClassicDesc =>
      'Takes over all system sound; no background service needed once the module is in';

  @override
  String get androidModeEnhancedDesc =>
      'Only the apps on the list are processed; everything else plays untouched';

  @override
  String androidEnhancedAttached(int count) {
    return '$count app session(s) attached';
  }

  @override
  String get androidEnhancedAllHint => 'None selected = process everything';

  @override
  String get androidModeClassicHint =>
      'While on, all system audio is processed by AuraDSP; turn the power off to restore the original sound.';

  @override
  String get androidRootUnavailableHint =>
      'No root or system module detected yet: install the AuraDSP Engine module (Magisk / KSU) first, and grant this app root permission.';

  @override
  String get androidModeHint =>
      'Two ways in: Rootless needs no root and captures other apps\' sound to process it; Root uses a system effect module and takes over all system audio.';

  @override
  String get androidPendingServiceHint =>
      'Tap the power switch at the bottom and allow the recording and screen-capture prompts — then other apps\' playback can be processed.';

  @override
  String get androidModeShizuku => 'Rootless · Shizuku';

  @override
  String get androidModeRootEnhanced => 'Root · Enhanced';

  @override
  String get androidShizukuNotInstalled =>
      'Shizuku is not installed. Please install the Shizuku app first.';

  @override
  String get androidShizukuNotRunning =>
      'Shizuku is installed but not running. Please start Shizuku first.';

  @override
  String get androidShizukuNotGranted =>
      'AuraDSP is not authorized to use Shizuku yet.';

  @override
  String get androidShizukuReady =>
      'Shizuku ready: only the checked apps will be processed';

  @override
  String get androidShizukuRequest => 'Request authorization';

  @override
  String get androidShizukuOpen => 'Open Shizuku';

  @override
  String get androidShizukuRefresh => 'Refresh playing apps';

  @override
  String get androidSessionsTitle => 'Currently playing apps';

  @override
  String get androidSessionsEmpty => 'No app is playing right now';

  @override
  String get androidSessionsHint =>
      'None checked = process everything; changes apply the next time processing starts';

  @override
  String get androidSessionBlocked => 'This app blocks capture';

  @override
  String get androidRootPendingHint =>
      'Root mode requires the system effect module. Install the AuraDSP Engine (Magisk / KSU) module first.';

  @override
  String get androidCaptureLabel => 'Capture';

  @override
  String get androidBackendEngineTitle => 'Android engine';

  @override
  String get androidRootModuleTitle => 'Root Module (Magisk / KSU)';

  @override
  String get androidRootModulePending =>
      'The AuraDSP Engine module is needed first (see the install guide in the setup docs)';

  @override
  String get androidRootModuleInstalled =>
      'Installed and registered (/vendor/lib64/soundfx)';

  @override
  String get androidUsbDacTitle => 'HiFi USB DAC Direct';

  @override
  String get androidUsbDacReserved => 'Direct output hook reserved (M-A6)';

  @override
  String get androidEngineReadyStatus =>
      'Local engine ready (Rootless capture can start)';

  @override
  String get androidEngineLoadingStatus => 'Initializing local DSP core';

  @override
  String get visualizerPrevPreset => 'Previous preset';

  @override
  String get visualizerNextPreset => 'Next preset';

  @override
  String get libShellSectionDir => 'Directories';

  @override
  String get libShellSectionItems => 'Items';

  @override
  String get libShellImportDir => 'Import folder';

  @override
  String get libShellNoDir => 'No directories configured';

  @override
  String get libShellNoEntry => 'No resources available';

  @override
  String get libShellNoMatch => 'No matching resources';

  @override
  String get libShellSearchHint => 'Search';

  @override
  String get libShellRemoveDir => 'Remove this directory';

  @override
  String get libShellOpenDir => 'Browse in file manager';

  @override
  String get libShellDirInvalid => 'Directory missing or invalid';

  @override
  String get libShellDirAlreadyAdded => 'Directory is already in the list';

  @override
  String get libShellBuiltinTag => 'Built-in';

  @override
  String get libShellUserTag => 'User';

  @override
  String get libShellSourceBuiltin => 'Built-in';

  @override
  String get libShellSourceUser => 'User';

  @override
  String libShellSkipped(int n) {
    return '$n oversized or corrupt files skipped';
  }

  @override
  String get libShellAddDirTitle => 'Import folder';

  @override
  String get libResKindDdc => 'VDC filter';

  @override
  String get libResKindIr => 'Impulse response (IR)';

  @override
  String get libResKindGeneric => 'Resource library';

  @override
  String get lpLibUserDir => 'External folder';

  @override
  String get lpLibLocalDir => 'Local library';

  @override
  String get noticeEngineNotReady =>
      'The engine isn\'t ready yet — try again in a moment';

  @override
  String get noticeExclusiveUnavailableVolume =>
      'Exclusive mode unavailable: media volume is 0, or notification/alarm streams are muted. Raise media volume above 0, turn off mute/vibrate, then retry';

  @override
  String get noticeExclusiveStartedAlarm =>
      'Exclusive processing started (notification stream is limited by DND/mute; processed audio uses the alarm stream)';

  @override
  String get noticeExclusiveStarted =>
      'Exclusive processing of system audio started';

  @override
  String get noticeCaptureSelectedApps =>
      'Processing selected apps started (Shizuku)';

  @override
  String get noticeCaptureSystemAudio => 'Processing system audio started';

  @override
  String get noticeCapturePermissionDenied =>
      'Capture permission not granted — staying in bypass';

  @override
  String noticeCaptureStartFailed(String error) {
    return 'Couldn\'t start capture: $error';
  }

  @override
  String get noticeSystemProcessingStopped =>
      'System-level processing stopped — original audio restored';

  @override
  String get noticeRootClassicAttached =>
      'System-wide audio taken over (Root classic mode)';

  @override
  String get noticeEnhancedOnAllApps =>
      'Enhanced mode on: no app list set, so all apps will be processed. Tick apps to process only those';

  @override
  String get noticeEnhancedOnWaiting =>
      'Enhanced mode on: waiting for a listed app to play';

  @override
  String get noticeEnhancedStillRunning =>
      'Enhanced mode is still running (daemon)';

  @override
  String noticeEnhancedSessionsJoined(int n) {
    return 'Enhanced mode: $n app session(s) connected';
  }

  @override
  String get noticeSessionListFailed =>
      'Couldn\'t get the session list (su not responding)';

  @override
  String get noticeModeRootMissing =>
      'No Root grant detected: allow AuraDSP to get su in your Root manager first';

  @override
  String get noticeModeModuleMissing =>
      'System effect module not found: install the AuraDSP Engine (Magisk / KSU) module';

  @override
  String get noticeModeShizukuMissing =>
      'Shizuku isn\'t ready — Shizuku mode unavailable';

  @override
  String get noticeRootEffectDenied =>
      'The system refused the effect attach request — original audio kept';

  @override
  String get noticeRootEffectUnsupported =>
      'This system doesn\'t support that effect attach method — original audio kept';

  @override
  String noticeRootEffectFailed(String code) {
    return 'Couldn\'t attach the system effect ($code) — original audio kept';
  }

  @override
  String get noticeCaptureProjectionStopped =>
      'The system revoked capture — processing stopped';

  @override
  String get noticeCaptureMicDenied =>
      'Microphone permission not granted — can\'t capture system audio';

  @override
  String get noticeCaptureUnsupportedApi =>
      'System version too old for in-app capture (Android 10+ required)';

  @override
  String get noticeCaptureBadArgs =>
      'Capture parameters were invalid — aborted';

  @override
  String get noticeExclusiveMuteFailed =>
      'Exclusive mode failed: couldn\'t zero the media volume — stopped (to avoid double audio)';

  @override
  String get noticeExclusiveUnavailableMuted =>
      'Exclusive mode unavailable (notification/alarm streams muted) — stopped to avoid double audio';

  @override
  String get noticeExclusiveLost =>
      'Exclusive mode lost (output stream muted) — processing stopped, original audio restored (to avoid double audio)';

  @override
  String noticeCaptureEngineChannels(String code) {
    return 'Engine channel count isn\'t stereo ($code) — can\'t join capture';
  }

  @override
  String noticeCaptureAudioDevice(String code) {
    return 'Couldn\'t open the system audio device: $code';
  }

  @override
  String noticeCapturePumpFailed(String code) {
    return 'Audio pump error — stopped: $code';
  }

  @override
  String noticeCaptureFailed(String code) {
    return 'Capture failed: $code';
  }

  @override
  String get noticeSystemFxStopped =>
      'System-wide effect stopped — original audio restored';

  @override
  String get noticeSystemFxStoppedIgnored =>
      'System-wide effect stopped (release error ignored)';

  @override
  String get noticeSystemFxNeedsApi28 =>
      'System-wide mode unavailable: Android 9 (API 28) or later required';

  @override
  String get noticeSystemFxEnabled =>
      'System-wide effect enabled (in-place processing, no double audio). Only EQ/bass/compressor/limiter apply; it conflicts with other global effect apps such as Poweramp EQ and Wavelet';

  @override
  String noticeSystemFxAttachFailed(String error) {
    return 'Couldn\'t attach the system-wide effect: $error';
  }

  @override
  String noticeSystemFxLost(String error) {
    return 'System-wide effect stopped working: $error';
  }

  @override
  String get noticeSystemFxUnknownError => 'Unknown error';

  @override
  String get noticeSystemFxUnsupportedApi =>
      'System version too old (Android 9+ required)';

  @override
  String get noticeSystemFxNoControl =>
      'The system didn\'t grant effect control (another effect app may hold it)';

  @override
  String noticeSystemFxConfigInvalid(String code) {
    return 'Parameter config rejected by the system: $code';
  }

  @override
  String get noticeSystemFxPermission =>
      'The system refused the attach (this device doesn\'t allow regular apps to attach global effects)';

  @override
  String get noticeShizukuGranted => 'Shizuku authorized';

  @override
  String get noticeShizukuDenied =>
      'Shizuku authorization didn\'t pass — Shizuku mode unavailable';

  @override
  String get noticeExclusiveFallbackShizuku =>
      'Shizuku isn\'t ready — processing all apps in plain Rootless mode';

  @override
  String get noticeApoFileEffectsOff =>
      'Entered System APO mode: convolution reverb and DDC need external files and can\'t load in this mode, so they were turned off';

  @override
  String get noticeApoDetachBeforeSwitchFailed =>
      'Couldn\'t detach System APO before switching modes — staying in System APO mode';

  @override
  String noticeApoDetachBeforeSwitchFailedDetail(String error) {
    return 'Couldn\'t detach System APO before switching modes — staying in System APO mode: $error';
  }

  @override
  String get noticeMonitorOverlapBlocked =>
      'Monitor device overlaps the input device — mirroring blocked to prevent feedback howl';

  @override
  String get noticeVaioMissingOutput =>
      'No AuraVAIO virtual sound card endpoint found — can\'t output via VAIO. Check the driver is installed';

  @override
  String get noticeSameEndpointBlocked =>
      'Input and output are the same endpoint; loopback would howl — capture chain start blocked';

  @override
  String get noticeSameEndpointStopped =>
      'Input and output are the same endpoint; loopback would howl — capture chain stopped';

  @override
  String get noticeDefaultDeviceSameEndpoint =>
      'The system default device changed and input/output became the same endpoint — capture chain stopped to prevent feedback';

  @override
  String noticeRemovedDevicesReset(String names) {
    return 'Removed device(s) ($names) were switched back to the default device';
  }

  @override
  String get noticeVaioDriverRestart =>
      'AuraVAIO driver installed; the old driver is still in memory — restart the PC for the new driver to fully take effect';

  @override
  String get noticeApoAutoAttached =>
      'System APO auto-attached to the last used device';

  @override
  String get noticeApoAutoAttachIncomplete =>
      'System APO auto-attach didn\'t finish — attach manually in Settings';

  @override
  String noticeApoEndpointFallback(String name) {
    return 'The selected APO endpoint is gone — fell back to the attached endpoint \"$name\"';
  }

  @override
  String get noticeApoAllAttached =>
      'All ticked endpoints are already attached';

  @override
  String noticeApoAttachedCount(int n) {
    return 'Attached $n endpoint(s)';
  }

  @override
  String noticeApoAttachSummary(int ok, int fail) {
    return 'Attach-all done: $ok succeeded, $fail failed';
  }

  @override
  String noticeApoAttachSummaryShort(int ok, int fail) {
    return 'Attach-all: $ok succeeded, $fail failed';
  }

  @override
  String get noticeApoNoCrossedToDetach =>
      'No crossed endpoints to detach: first mark the attached endpoints you want to detach with a cross';

  @override
  String noticeApoDetachedCount(int n) {
    return 'Detached $n endpoint(s)';
  }

  @override
  String noticeApoDetachSummary(int ok, int fail) {
    return 'Detach-all done: $ok succeeded, $fail failed';
  }

  @override
  String get noticeApoToolMissing => 'apo_config.exe driver tool not found';

  @override
  String get noticeApoStatusQueryFailed =>
      'APO status query failed (script produced no valid output)';

  @override
  String get noticeApoSelectEndpointFirst =>
      'Select the audio endpoint to attach first';

  @override
  String noticeApoAttachException(String error) {
    return 'System APO attach error: $error';
  }

  @override
  String noticeApoDetachException(String error) {
    return 'System APO detach error: $error';
  }

  @override
  String get noticeLiveProgUnsupportedSystemFx =>
      'LiveProg isn\'t supported in system-wide mode — kept off';

  @override
  String get noticeLiveProgMcUnsupportedSystemFx =>
      'Multichannel LiveProg isn\'t supported in system-wide mode — kept off';

  @override
  String get noticeFileEffectUnavailableApo =>
      'This effect needs an external file (convolution IR / DDC file) and isn\'t available in System APO mode';

  @override
  String get noticeEngineRestarted =>
      'The engine restarted and system audio processing stopped — please turn it on again';

  @override
  String get noticeAsioTestSignalInvalid =>
      'Test signal is invalid on an ASIO path: software injection isn\'t accepted when input or output goes through ASIO';

  @override
  String noticeAndroidPreviewFailed(String error) {
    return 'Android preview failed to start: $error';
  }

  @override
  String get noticeVaioGuardSkipped =>
      'The last session ended abnormally while the VAIO bridge was running, so VAIO bridge auto-start was skipped this time to avoid a crash loop. Re-select VAIO mode manually if you need it.';

  @override
  String noticeApoFileTransitFailed(String error) {
    return 'System APO file-effect relay failed: $error';
  }

  @override
  String get noticeApoTelemetryAbsent =>
      'System APO is attached but engine telemetry stays absent: if audio is playing with no processing, re-attach or check the driver (APO panel in Settings)';

  @override
  String get noticeApoEngineFaultPassthrough =>
      'System APO engine fault — fell back to passthrough (no audio processing now)';

  @override
  String noticeApoEngineLoadFailed(int stage, int error) {
    return 'System APO engine failed to load (stage $stage, error $error) — no audio processing now';
  }

  @override
  String noticeApoFileEffectLoadFailed(String error) {
    return 'System APO file effect failed to load: $error';
  }

  @override
  String get noticeApoWorkerStuck =>
      'The System APO worker didn\'t exit in time — resources kept for safe cleanup';

  @override
  String noticeAsioBridgeStopped(String note) {
    return 'ASIO bridge stopped: $note';
  }

  @override
  String noticeAsioBridgeStartFailed(String note) {
    return 'ASIO bridge failed to start: $note';
  }

  @override
  String noticeVaioBridgeStopped(String note) {
    return 'VAIO bridge stopped: $note';
  }

  @override
  String noticeVaioBridgeStartFailed(String note) {
    return 'VAIO bridge failed to start: $note';
  }

  @override
  String get noticeCaptureInterrupted =>
      'Audio capture interrupted (device disconnected or busy) — capture chain stopped';

  @override
  String get noticeCaptureRateMismatch =>
      'The output device refuses the current engine sample rate — capture chain not started';

  @override
  String get noticeOutputOpenFailed =>
      'Couldn\'t open the output device — capture chain not started';

  @override
  String get noticeCaptureDeviceOpenFailed =>
      'Couldn\'t open the capture device — capture chain not started';

  @override
  String get noticePdcAutoOff =>
      'Plugin delay compensation (PDC) turned off automatically: delay line allocation failed';

  @override
  String noticePluginFaultBypassed(int slot, String category) {
    return 'Plugin fault (slot $slot: $category) — bypassed automatically. Tap the slot\'s bypass to retry loading';
  }

  @override
  String noticeIsolatedEditorFailed(int slot) {
    return 'Isolated editor failed to open (slot $slot): state sync failed, parameters unchanged. Retry, or close other editors and reopen';
  }

  @override
  String get noticePluginStateTooLargeApo =>
      'Plugin state exceeds the 512KB limit — couldn\'t sync to System APO';

  @override
  String noticePluginPresetSaveFailed(int slot) {
    return 'Plugin preset failed to save (slot $slot)';
  }

  @override
  String noticePluginPresetLoadFailed(int slot) {
    return 'Plugin preset failed to load (slot $slot)';
  }

  @override
  String get noticeOutputDeviceRecovering =>
      'Output device lost — trying to recover automatically…';

  @override
  String get noticeOutputDeviceRecovered => 'Output device recovered';

  @override
  String noticeAsioParamsTruncated(int n) {
    return 'ASIO parameters over the limit: $n item(s) not sent to the DAW — reduce Liveprog sliders';
  }

  @override
  String get noticePluginOpTimeout =>
      'Plugin operation timed out with no reply — slot unlocked, you can retry.';

  @override
  String noticePluginQuarantineBlocked(String name) {
    return '$name caused a crash when loaded before and is quarantined for safety. Tap Load again to force one attempt (it may crash again).';
  }

  @override
  String noticePluginIncompatible(String name) {
    return '$name isn\'t compatible with this AuraDSP version and can\'t be loaded.';
  }

  @override
  String noticePluginProbeCrashQuarantine(String error) {
    return 'The plugin crashed the host during pre-load probing ($error) and was quarantined. Tap Load again to force one attempt (it may crash again).';
  }

  @override
  String noticePluginPackageExpanded(String name, int n) {
    return 'Expanded \"$name\": $n plugin(s) in the package — loading the first one this time.';
  }

  @override
  String get noticePluginCrashQuarantined =>
      'A plugin crashed while loading last time and was quarantined automatically to prevent another crash.';

  @override
  String noticePluginEditorCrashQuarantined(int n) {
    return '$n plugin(s) crashed after opening their editor last time and were recorded in quarantine; they can still load, with safe teardown on close.';
  }

  @override
  String noticePluginUnloadCrashQuarantined(int n) {
    return '$n plugin(s) caused a crash while unloading last time and were recorded in quarantine; they can still load, and their own teardown will be skipped on unload.';
  }

  @override
  String noticePluginFileMissing(String name) {
    return 'Plugin file doesn\'t exist or was moved: $name. Rescan plugins, or re-add its location under Custom search folders.';
  }

  @override
  String noticePluginLoadFailedDetail(String name) {
    return 'Plugin failed to load: $name. The file exists but the engine couldn\'t initialize it — maybe an incompatible format, wrong bitness, or a damaged file.';
  }

  @override
  String get noticePluginScanAborted =>
      'Scan interrupted: a plugin didn\'t respond while reading metadata (skipped after timeout) — last scan results kept. You can turn off Deep scan and retry.';

  @override
  String get noticePluginFaultNotFound => 'Plugin file not found';

  @override
  String get noticePluginFaultUnreadable => 'Plugin file unreadable';

  @override
  String get noticePluginFaultArchMismatch => 'Plugin architecture mismatch';

  @override
  String get noticePluginFaultInitCrash =>
      'Plugin crashed during initialization';

  @override
  String get noticePluginFaultProcessCrash =>
      'Plugin crashed during processing';

  @override
  String get noticePluginFaultEntryMissing => 'Plugin entry point missing';

  @override
  String get noticePluginFaultLoadFailed => 'Plugin failed to load';

  @override
  String noticeAudioEndpointFallback(String suffix) {
    return 'Audio endpoint ($suffix)';
  }

  @override
  String get noticeDdcLoaded => 'Calibration file loaded';

  @override
  String get libShellRemoveDirConfirmTitle => 'Remove this folder?';

  @override
  String get libShellRemoveDirConfirmBody =>
      'This only removes it from the list; files on disk are kept.';

  @override
  String get libRemove => 'Remove';

  @override
  String get libResetAllConfirmBody =>
      'All values on this tab will return to their defaults.';

  @override
  String get libUndo => 'Undo';

  @override
  String libReplacedCount(int n) {
    return 'Replaced $n occurrence(s)';
  }

  @override
  String get libSnippetInserted => 'Snippet inserted';

  @override
  String get libEditorFontSmaller => 'Decrease font size';

  @override
  String get libEditorFontBigger => 'Increase font size';

  @override
  String libLnCol(int line, int col) {
    return '[$line, $col]';
  }

  @override
  String get libSliderValueInput => 'Enter value';

  @override
  String libSliderValueRange(String min, String max) {
    return 'Range $min – $max';
  }

  @override
  String get libConsoleCleared => 'Output cleared.';

  @override
  String libConsoleErrorExit(int code) {
    return '[ERROR] Exit code: $code';
  }

  @override
  String get libConsoleOk =>
      '[OK] Script compiled successfully. Real-time audio stream ready.';

  @override
  String libConsoleSlidersBound(String list) {
    return 'Sliders bound: $list';
  }

  @override
  String get libDspFault => 'DSP FAULT';

  @override
  String get libDspBypass => 'DSP BYPASS';

  @override
  String get libDspActive => 'DSP ACTIVE';

  @override
  String get libDspStandby => 'DSP STANDBY';

  @override
  String get libPdcLabel => 'PDC';

  @override
  String get libLatProbing => '↻ Measuring';

  @override
  String get libLatZeroTip =>
      'Zero algorithmic latency (pass-through / real-time)';

  @override
  String get libShellCommonGroup => 'Root folder';

  @override
  String get libShellSaveNameHint => 'my-script';

  @override
  String get libShellLoadFailed => 'Failed to load the list';

  @override
  String get libRetry => 'Retry';

  @override
  String get libClear => 'Clear';

  @override
  String get libApoExample => 'Example';

  @override
  String get libEditorExpandHeight => 'Expand editor';

  @override
  String get libManualCatLanguage => 'Language & Sections';

  @override
  String get libManualCatRegisters => 'Registers & Constants';

  @override
  String get libManualCatMath => 'Math & Transcendentals';

  @override
  String get libManualCatMemory => 'Vectors & Memory';

  @override
  String get libManualCatSpectral => 'FFT & Spectral DSP';

  @override
  String get libManualCatFilter => 'Filters & Audio DSP';

  @override
  String get libManualCatMatrix => 'Linear Algebra & Solvers';

  @override
  String get libManualCatAudioIo => 'Audio File I/O';

  @override
  String get libManualCatSystem => 'System & Utilities';

  @override
  String get libManualEnglishNote => 'Manual text is currently in English';

  @override
  String get libPathBrowseFailed =>
      'Could not open the system picker; please type the path';

  @override
  String get libChoiceMustPick => 'Please make a choice first';

  @override
  String get libCompileEmpty =>
      'The script is empty; write some code before compiling';

  @override
  String get libScrollLeft => 'Scroll categories left';

  @override
  String get libScrollRight => 'Scroll categories right';

  @override
  String get libDropdownSelect => 'Please select';

  @override
  String get libShellLockedTip => 'Built-in, read-only';

  @override
  String get libChannelFL => 'Front Left';

  @override
  String get libChannelFR => 'Front Right';

  @override
  String get libChannelC => 'Center';

  @override
  String get libChannelLFE => 'Low Frequency Effects';

  @override
  String get libChannelSL => 'Surround Left';

  @override
  String get libChannelSR => 'Surround Right';

  @override
  String get libChannelBL => 'Back Left';

  @override
  String get libChannelBR => 'Back Right';

  @override
  String get shellPresetOverwriteTitle => 'Overwrite preset?';

  @override
  String shellPresetOverwriteBody(String name) {
    return 'A user preset named \"$name\" already exists and will be overwritten. Continue?';
  }

  @override
  String get shellPresetOverwriteAction => 'Overwrite';

  @override
  String get shellPresetDiscardTitle => 'Discard typed name?';

  @override
  String get shellPresetDiscardBody =>
      'The save box still has an unsaved preset name; closing will lose it. Continue?';

  @override
  String get shellPresetDiscardAction => 'Discard';

  @override
  String get shellChainOpenStage => 'Open this effect';

  @override
  String get shellSpectrumRange => 'Range';

  @override
  String get shellSpectrumToPolyline => 'Switch to polyline mode';

  @override
  String get shellSpectrumToSmooth => 'Switch to smooth curve mode';

  @override
  String get shellChannelAll => 'All';

  @override
  String get shellVbBus => 'VB bus:';

  @override
  String shellPdcLatency(String value) {
    return 'Latency: $value ms';
  }

  @override
  String get shellFlowTitle => 'Global signal flow order';

  @override
  String shellFlowActive(int count) {
    return '$count active';
  }

  @override
  String shellFlowPlugins(int count) {
    return '$count plugins';
  }

  @override
  String shellFlowBypassed(int count) {
    return '$count bypassed';
  }

  @override
  String get shellFlowCollapse => 'Collapse panel';

  @override
  String get shellFlowExpand => 'Show panorama';

  @override
  String shellFlowReset(int count) {
    return '$count% reset';
  }

  @override
  String get shellFlowResetLabel => 'Reset view';

  @override
  String get shellFlowGestureHint =>
      'Drag to pan · scroll to zoom · double-tap to reset';

  @override
  String get shellPowerToBypass => 'Tap to bypass (currently processing)';

  @override
  String get shellPowerToStart =>
      'Tap to start processing (currently bypassed)';

  @override
  String get shellChainPinned => 'Position fixed by engine';

  @override
  String get fxUndo => 'Undo';

  @override
  String get fxApply => 'Apply';

  @override
  String fxValueRangeHint(String min, String max) {
    return 'Range $min – $max';
  }

  @override
  String get fxSpatialStageTitle => 'Virtual 5.0 soundstage';

  @override
  String fxSpatialWidthRoom(String w, String r) {
    return 'Width $w% · Room $r%';
  }

  @override
  String get fxSpatialEqLoudness => 'Static energy norm';

  @override
  String get fxSpatialOnlyFront => 'FL/FR only';

  @override
  String fxTubeTransfer(String style) {
    return 'Transfer: $style';
  }

  @override
  String get fxTubeHarmonic => 'Harmonic spectrum';

  @override
  String get fxTubeStyleTriode => 'Triode';

  @override
  String get fxTubeStylePentode => 'Pentode';

  @override
  String get fxTubeStyleTape => 'Tape';

  @override
  String get fxCavityModel => 'Acoustic cavity model · ';

  @override
  String get fxCavityActive => 'Simulating';

  @override
  String get fxCavityStandby => 'Standby';

  @override
  String fxCavityHud(String rt, String diff, String damp) {
    return 'RT60 ~${rt}s · Diff $diff% · Damp $damp%';
  }

  @override
  String fxCavityHudCompact(String rt, String damp) {
    return 'RT60 ~${rt}s · Damp $damp%';
  }

  @override
  String fxCavityRoom(String room) {
    return 'Room ${room}x';
  }

  @override
  String fxCavityVol(String vol, String spread) {
    return 'Vol ~${vol}m³ · Spread $spread%';
  }

  @override
  String get fxIrLinear => 'Linear';

  @override
  String get fxIrLogDb => 'Log dB';

  @override
  String get fxGateLabel => 'Gate';

  @override
  String get fxLimitLabel => 'Limit';

  @override
  String get fxOn => 'On';

  @override
  String get fxOff => 'Off';

  @override
  String fxAgcState(String state) {
    return 'AGC: $state';
  }

  @override
  String fxEqFirInterp(String interp) {
    return 'FIR · $interp';
  }

  @override
  String fxTubeMixComp(String mix, String comp) {
    return 'Mix $mix% · Comp $comp dB';
  }

  @override
  String get fxHqOversampling => '2x HQ Oversampling';

  @override
  String fxDyneqAttackLabel(String band) {
    return '$band Attack';
  }

  @override
  String fxDyneqReleaseLabel(String band) {
    return '$band Release';
  }

  @override
  String get fxSelectedSuffix => ' (Selected)';

  @override
  String get fxArbmagCustomHint =>
      'Edit custom curve code in the advanced section';

  @override
  String get fxClipboardEmpty => 'Clipboard is empty, nothing to paste';

  @override
  String get fxSystemFxBlocked =>
      'Unavailable in system-effects mode; settings are kept';

  @override
  String get fxCompWeight => 'Weight';

  @override
  String get fxEqInterpFirOnly => 'FIR mode only';

  @override
  String get fxExciterModeTanh => 'Mode: tanh (fixed)';

  @override
  String get vizResetConfirmTitle => 'Reset settings?';

  @override
  String get vizResetConfirmBody =>
      'Tuning parameters will return to factory defaults. This cannot be undone.';

  @override
  String get vizResetFollowGlobalBody =>
      'This style\'s custom settings will be cleared and it will follow the global settings again. This cannot be undone.';

  @override
  String get vizLyricsBackToCurrent => 'Back to current line';

  @override
  String get vizMilkdropLooseCategory => 'Imported files';

  @override
  String get vizUnknownPreset => 'Untitled preset';

  @override
  String get vizNoLyricsLoaded => 'No lyrics loaded';

  @override
  String get vizLrcLoadFailed =>
      'That lyrics file couldn\'t be read — try another .lrc file';

  @override
  String get vizMilkdropImportEmpty => 'No .milk presets found in that folder';

  @override
  String get vizNoAudioHint =>
      'Play some music and this stage comes alive; if it stays still, check the engine is on';

  @override
  String get vizDisplayGoStage => 'Tap for app fullscreen';

  @override
  String get vizDisplayGoImmersive => 'Tap for visualizer-only fullscreen';

  @override
  String get vizDisplayGoRestore => 'Tap to restore standard layout';

  @override
  String get setUxConfirmResetTitle => 'Restore default settings?';

  @override
  String get setUxConfirmResetBody =>
      'Effect parameters reset immediately; audio mode and device routing take effect on the next launch. The current configuration is overwritten and cannot be undone. Presets and plugin files are not affected.';

  @override
  String get setUxConfirmClearTitle => 'Clear session memory?';

  @override
  String get setUxConfirmClearBody =>
      'The next launch uses default settings instead of restoring the last session. This cannot be undone.';

  @override
  String get setUxConfirmApoDetachTitle => 'Detach the marked APO endpoints?';

  @override
  String get setUxConfirmApoDetachBody =>
      'Endpoints marked with a cross will have the system effects hook removed and their original driver configuration restored; those devices will no longer have global effects.';

  @override
  String get setUxConfirmDriverTitle =>
      'Uninstall the virtual sound card driver?';

  @override
  String get setUxConfirmDriverBody =>
      'Virtual sound card mode becomes unavailable after uninstalling; you can reinstall later. A system elevation prompt follows.';

  @override
  String get setUxConfirmAsioTitle => 'Unregister the ASIO driver?';

  @override
  String get setUxConfirmAsioBody =>
      'Host apps will no longer see the AuraDSP ASIO device; you can register it again later. A system elevation prompt follows.';

  @override
  String get setUxConfirmRemoveDirTitle => 'Remove this scan folder?';

  @override
  String setUxConfirmRemoveDirBody(String path) {
    return 'Plugins in $path will no longer be scanned. The folder and its files are not deleted.';
  }

  @override
  String get setUxClearSearch => 'Clear search';

  @override
  String get setUxClose => 'Close';

  @override
  String get setUxOk => 'Got it';

  @override
  String get setUxPathCopied => 'Path copied';

  @override
  String get setUxCopyPath => 'Copy path';

  @override
  String get setUxDiagFmtResyncs => 'Format resyncs';

  @override
  String get setUxDiagPhaseResyncs => 'Phase corrections';

  @override
  String get setUxDiagParamsFailed => 'Failed parameter updates';

  @override
  String setUxDiagProc(String proc, String input, String output, String diff) {
    return 'Process calls $proc · in $input · out $output · max diff $diff';
  }

  @override
  String get setUxApoStateNone => 'Not attached; tap to queue for attach';

  @override
  String get setUxApoStateQueued => 'Queued for attach; tap to cancel';

  @override
  String get setUxApoStateAttached =>
      'Attached and active; tap to mark for detach';

  @override
  String get setUxApoStateLocked => 'Marked for detach; tap to unmark';

  @override
  String get setUxModeUnavailableRoot =>
      'This mode needs root, which was not detected on this device.';

  @override
  String get setUxModeUnavailableModule =>
      'This mode needs the companion module installed first.';

  @override
  String get setUxModeUnavailableShizuku =>
      'This mode needs Shizuku running and authorized.';

  @override
  String get eqGain => 'Gain';
}
