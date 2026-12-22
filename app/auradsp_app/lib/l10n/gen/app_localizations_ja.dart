// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get appName => 'AuraDSP';

  @override
  String get navHome => 'ホーム';

  @override
  String get navEffects => 'エフェクト';

  @override
  String get navVisualizer => 'ビジュアライザー';

  @override
  String get navSettings => '設定';

  @override
  String get stateProcessing => '処理中';

  @override
  String get stateBypass => 'バイパス';

  @override
  String get stateError => 'エラー';

  @override
  String get stateIdle => 'アイドル';

  @override
  String get routingChFl => 'フロントL';

  @override
  String get routingChFr => 'フロントR';

  @override
  String get routingChC => 'センター';

  @override
  String get routingChLfe => 'サブウーファー';

  @override
  String get routingChSl => 'サラウンドL';

  @override
  String get routingChSr => 'サラウンドR';

  @override
  String get routingChBl => 'バックL';

  @override
  String get routingChBr => 'バックR';

  @override
  String routingSelectedCount(int count, int total) {
    return '$count/$total 選択';
  }

  @override
  String get routingStereoPathSummary => '直通 (ステレオ/マトリクス)';

  @override
  String get routingStereoPathHint =>
      'ステレオまたはマトリクスダウンミックス経路のため、全チャンネルが一括処理され、個別チャンネルマスクは無効です。';

  @override
  String get flfrOnlyHint => 'フロント FL/FR ペアにのみ適用（マルチチャンネル独立時、サラウンドと LFE は直通）';

  @override
  String get channelRouting => '詳細チャンネルルーティング';

  @override
  String get routingPresetAll => '全て';

  @override
  String get routingPresetFront => 'フロントのみ';

  @override
  String get routingPresetBack => 'リアのみ';

  @override
  String get routingPresetStereo => 'ステレオ';

  @override
  String get routingPresetNoLfe => 'サブなし';

  @override
  String get routingPresetSurround => 'サラウンド';

  @override
  String get routingPresetHeight => '高さのみ';

  @override
  String get channelCount => 'チャンネル数';

  @override
  String get channelCountHint =>
      '入力ソースと出力デバイスに自動で追従します。2.0 / 4.0 / 5.1 / 7.1 に手動で固定もできます。';

  @override
  String get channelCountAuto => '自動';

  @override
  String channelCountAutoDesc(int count) {
    return '自動ネゴシエーション中 · 現在のトポロジ：$count チャンネル';
  }

  @override
  String channelCountClampedDesc(int count) {
    return '現在の出力経路は最大 $count チャンネルです（エンドポイント/デバイス形式の制限）。それ以上の設定は反映されません。';
  }

  @override
  String get setConnStatus => '接続状態';

  @override
  String get setConnActive => '接続済み';

  @override
  String get setConnIdle => '未接続（Voicemeeter 起動待ち）';

  @override
  String get setVbNotEnabled => 'Voicemeeter が有効になっていません';

  @override
  String get setDeviceDisconnected => 'デバイス未接続';

  @override
  String get setEndpointShort => 'エンドポイント';

  @override
  String setEndpointWithId(String shortId) {
    return 'オーディオエンドポイント（$shortId）';
  }

  @override
  String setOfflineSuffix(String name) {
    return '$name [オフライン/未接続]';
  }

  @override
  String get setDefaultEndpoint => '既定のオーディオエンドポイント (Default Render)';

  @override
  String get setNoEndpoint => '利用可能なオーディオエンドポイントなし';

  @override
  String get setApoAttached => '接続済み（再生ストリーム待ち）';

  @override
  String get setProcessing => '処理中...';

  @override
  String get setApoRegistered => '対象デバイスに System APO フックを登録しサービス同期完了';

  @override
  String get setApoAttachFailed => 'APO アタッチ未完了';

  @override
  String get setApoUnregistered => 'APO フックを安全に解除し元のオーディオドライバーを復元';

  @override
  String get setApoUnregisterFailed => 'APO アンインストール未完了';

  @override
  String get setCompositeSlot => '複合スロット';

  @override
  String get apoCompositeTip => '複合スロットは接続前にのみ選択できます。変更するには先に取り外してください';

  @override
  String get setRefreshStatus => '状態を更新';

  @override
  String get setApoSafetyNote =>
      'レジストリ保護：すべての変更は HKLM\\SOFTWARE\\AuraDSP\\Child APOs とディスク二層スナップショットで原子的に保護され、アンインストール時に元のドライバー構成を 100% 復元します。';

  @override
  String get apoModeHint => 'モード切替は附加先の選択のみです。実際の附加 / 解除は下の「一括附加」「一括解除」で実行します。';

  @override
  String get apoSwitchDetachTitle => 'System APO をアンインストール中';

  @override
  String get apoSwitchDetachHint =>
      'モード切替の前に APO のアンインストールが必要です。完了するまでモード選択はロックされ、完了後に自動で切り替わります。';

  @override
  String get apoEngineNoteActive =>
      'APO エンジン処理中：このエンドポイントを通る音声は AuraDSP エンジンでリアルタイム処理されます（プラグインチェーンは APO モードでは動作しません）。';

  @override
  String apoEngineDetail(String rate, String ch, String n) {
    return 'エンジン実測：$rate Hz · $ch チャンネル · $n パラメータ適用済';
  }

  @override
  String get apoEngineNoteWaiting => 'APO は装着済みです。エンジンの準備ができるまで音声はスルーされます。';

  @override
  String get apoEngineNoteFault =>
      'APO エンジンで障害が発生し、自動的にスルーへ戻りました（システム音声への影響はありません）。APO の再装着かアプリの再起動で再試行してください。';

  @override
  String get apoEngineNoteLoadFailed =>
      'APO は装着済みですが、エンジンの読み込みに失敗し、音声はスルーされます。インストールが完全か確認し、再装着または再インストールしてください。';

  @override
  String setApoHeartbeat(int sr, int frames) {
    return 'ハートビート応答中（$sr Hz · $frames フレーム）';
  }

  @override
  String setDriverOffline(String name) {
    return '$name [未検出/オフライン]';
  }

  @override
  String setVaioReady(String track) {
    return 'auravaio kmdf $track ドライバー準備完了（sysvad）';
  }

  @override
  String get setVaioMissing => 'AuraVAIO 仮想サウンドカードドライバーが見つかりません';

  @override
  String get setVaioGuardPaused =>
      '前回のセッションが異常終了したため、VAIO ブリッジの自動起動を停止しています（クラッシュ保護）';

  @override
  String get setVaioStartAnyway => 'それでも起動';

  @override
  String get setVaioUnknown => '未検出';

  @override
  String get vaioStatusNotInstalled => '未インストール';

  @override
  String get vaioStatusLoadFailed => '読み込み失敗';

  @override
  String vaioStatusReady(String track) {
    return '$track ドライバーの準備完了';
  }

  @override
  String get setInstallDriverUac => 'ドライバーをインストール（UAC）';

  @override
  String get setInstallDriverUacPrompt =>
      '管理者権限をリクエストしています。システムのプロンプトでドライバーコンポーネントのインストールを許可してください…';

  @override
  String get setVaioInstallOk => 'AuraVAIO ドライバーのインストールと検証が完了しました！';

  @override
  String get setVaioInstallUnverified =>
      'ドライバーのインストールが反映されていません：AuraVAIO デバイスが検出されません（テスト署名が無効な環境ではドライバーを読み込めません。有効化して再試行してください）';

  @override
  String get setDriverInstallFailed => 'ドライバーのインストールが完了しませんでした';

  @override
  String get setUninstallDriver => 'ドライバーをアンインストール';

  @override
  String get setVaioUninstallOk => 'AuraVAIO ドライバーをアンインストールしました';

  @override
  String get setVaioUninstallUnverified =>
      'ドライバーのアンインストールが反映されていません：AuraVAIO デバイスがまだ検出されます';

  @override
  String get setDriverUninstallFailed => 'アンインストールが完了しませんでした';

  @override
  String get setRedetect => '検出';

  @override
  String get setWasapiDesc => 'システム標準の WASAPI 共有/排他オーディオエンジン。追加ドライバー不要';

  @override
  String get setRefreshDevice => '検出';

  @override
  String get setAsioRegisterUac => 'ドライバーを登録（UAC）';

  @override
  String get setAsioRegisterPrompt => '仮想オーディオドライバーを登録するため管理者権限をリクエストしています…';

  @override
  String get setAsioRegisterOk => '仮想 ASIO ドライバーの登録に成功しました。DAW で選択可能になりました';

  @override
  String get setAsioRegisterFailed => '登録に失敗しました。管理者権限で再試行してください';

  @override
  String get setAsioUnregisterOk => '仮想 ASIO ドライバーを登録解除しました';

  @override
  String get setAsioUnregisterFailed => '登録解除に失敗しました。管理者権限で再試行してください';

  @override
  String get gateHintThreshold =>
      'このレベル以下の暗騒音を減衰します。高すぎると弱い余韻が消え、低すぎるとゲートがほとんど動作しません。';

  @override
  String get gateHysteresis => 'ヒステリシス';

  @override
  String get gateHintHysteresis =>
      '開閉間のレベル差。しきい値付近での往復動作を防ぎ、ボーカルの起伏でも安定したゲート動作を保ちます。';

  @override
  String get gateRange => 'レンジ（減衰下限）';

  @override
  String get gateHintRange =>
      '全閉時の最大減衰量。-60 dB は無音、-12〜-24 dB は自然な暗騒音を残し、デジタル的な息苦しさを避けます。';

  @override
  String get gateHold => 'ホールド';

  @override
  String get gateHintHold =>
      '信号が閉じしきい値を下回ってから全開を保つ時間（ms）。語間の無音やドラムの余韻の早期遮断を防ぎます。';

  @override
  String get gateHintAttack =>
      '開きしきい値を越えてから開く速さ。遅すぎるとアタックが削れ、速すぎるとクリックが出ることがあります。';

  @override
  String get gateHintRelease => 'ホールド後に減衰下限まで滑らかに閉じる時間。長いほど自然なフェードになります。';

  @override
  String get gateHintSidechain => 'ゲート出力のラウドネス自動補正。';

  @override
  String get gateHintDeess => '歯擦音（s/sh/ch）を動的に抑え、低域の豊かさは保ちます。';

  @override
  String get gateHintDeessFreq => '歯擦音を検出するサイドチェーン帯域。歯擦音が強い場合は下げ、こもる場合は上げます。';

  @override
  String get gateHintDeessAmount => '歯擦音の抑圧量。高域のみを減衰し、低域の声は変えません。';

  @override
  String get gateHintDeessThreshold =>
      '歯擦音の検出しきい値（dBFS）。低いほど検出されやすく、抑圧が強くなります。';

  @override
  String get gateHintAutoGain => 'ゲートによる全体レベルの低下をリアルタイムに補正します。';

  @override
  String get compThreshold => 'しきい値';

  @override
  String get compHintThreshold =>
      'コンプレッションの中心しきい値。ソフトニーは「しきい値 − ニー/2」から始まり、それ以下はそのまま、以上はレシオに従って抑えます。';

  @override
  String get compRatio => 'レシオ';

  @override
  String get compKnee => 'ニー';

  @override
  String get compHintKnee => '0 = ハードニー。大きくするとしきい値付近の圧縮が滑らかになります。';

  @override
  String get compAttack => 'アタック';

  @override
  String get compHintAttack => '圧縮が効き始める速さ。短いほどトランジェントを捉え、長いと衝撃を逃します。';

  @override
  String get compRelease => 'リリース';

  @override
  String get compModeClassic => 'クラシック';

  @override
  String get compMode => 'モード';

  @override
  String get compModeHint =>
      'クラシックは全体設定を1組使い、クロスオーバーは1–7バンドを個別に設定します。しきい値は圧縮の開始点、レシオは圧縮の強さ、アタックとリリースは応答速度を決めます。';

  @override
  String get compBandSection => 'バンド';

  @override
  String get compBandFrequency => '周波数';

  @override
  String get compHintBandFrequency => 'このバンドの周波数位置。隣接バンドは順序を保つよう調整されます。';

  @override
  String get compModeCrossover => 'クロスオーバー';

  @override
  String get compGlobalGroup => 'グローバル';

  @override
  String get compAdvanced => '詳細';

  @override
  String get compAutoGainCard => 'オートゲイン';

  @override
  String get compChannelRoutingCard => 'チャンネルルーティング';

  @override
  String get compChannelMode => 'ルーティングモード';

  @override
  String get compChannelModeChannel => 'チャンネル単位';

  @override
  String get compChannelModePair => 'ペア単位';

  @override
  String get compSystemFxPartialHint =>
      'システム全体モードではしきい値・レシオ・ニー・アタック・リリースのみ同期します。その他の項目はシステム側に対応機能がないため無効です。';

  @override
  String get compScHpf => 'サイドチェーン HPF';

  @override
  String get compHintScHpf => '検波のみに作用。この周波数以下の音は圧縮をトリガーしません。0 = オフ。';

  @override
  String get compQuickHintMultiband =>
      'マルチバンド：各バンドの threshold/ratio/attack/release を使用。knee/Mix/出力は全体設定です。';

  @override
  String compMultibandSummary(int n) {
    return 'マルチバンド · $n バンド参加';
  }

  @override
  String get compMultibandCardHint =>
      'マルチバンドでは全体の threshold/ratio/attack/release は使用しません。Expert で各バンドを調整してください。';

  @override
  String get compMultiband => 'マルチバンド圧縮';

  @override
  String get compMultibandUnsupported =>
      'Android のシステム音声では真のマルチバンドは未対応です。デスクトップ/Windows で使用してください。';

  @override
  String compBandLabel(int n) {
    return 'バンド $n';
  }

  @override
  String get compBandEnable => '有効';

  @override
  String get compBandSolo => 'ソロ';

  @override
  String get compBandMute => 'ミュート';

  @override
  String get compBandWeightIgnored =>
      'マルチバンドモードは各バンドの独立パラメータを使用し、単段のスペクトル重みグラフは非表示です。';

  @override
  String get compMix => 'ミックス';

  @override
  String get compHintMix => '100% は全ウェット（圧縮後の音のみ）。下げると原音を混ぜてパラレル圧縮になります。';

  @override
  String get compHintRatio =>
      'レシオは圧縮区間の傾きです。4.0 はしきい値を超える 4 dB ごとに出力が 1 dB だけ増えることを意味し、実際の傾きはバンド重みでスケールされます。';

  @override
  String get compHintBandRatio =>
      'このバンドのレシオ。4.0 はしきい値を超える 4 dB ごとに出力が 1 dB だけ増えることを意味し、サマリーはこのバンドの重みを反映します。';

  @override
  String compRatioEffective(String effective, String ratio, String weight) {
    return '実効レシオ $effective:1（全体 $ratio:1 × 7 バンド平均重み $weight。負は圧縮、正は拡張）';
  }

  @override
  String get compHintRelease => '圧縮後の回復速度。短いほど俊敏でトランジェントが強調され、長いほど滑らかで透明感が出ます。';

  @override
  String get compHintBandwidth =>
      '周波数分析の分解能。粗い設定は応答が速く電子音楽向き、精密設定は帯域分離が良くボーカル・器楽向き。';

  @override
  String get compHintTiming =>
      'フィルター時定数の方式。トランジェントは微細なダイナミクスを保持、バランスは汎用、ゼロレイテンシはバッファ遅延なし。';

  @override
  String get compBandsTitle => '帯域別ダイナミクス微調整（7 バンド）';

  @override
  String get compHintBands =>
      '7 バンドごとに中心周波数と圧縮/拡張の重みを設定できます。重みは全体の threshold/ratio による圧縮量を掛け算し、バンド固有のしきい値は作りません（負は圧縮、正は拡張）。';

  @override
  String get compBandsFlatWarning => '全バンドの圧縮量が 0 のため、コンプレッサーはゲインを下げません。';

  @override
  String get compBandsRestoreDefault => '既定のバンドに戻す';

  @override
  String get bandSub => '超低域';

  @override
  String get bandLow => '低域';

  @override
  String get bandLowMid => '中低域';

  @override
  String get bandMid => '中域';

  @override
  String get bandHighMid => '中高域';

  @override
  String get bandHigh => '高域';

  @override
  String get bandUltra => '超高域';

  @override
  String get compBandFreq => '中心周波数';

  @override
  String get compBandAmount => '圧縮 / 拡張量';

  @override
  String get compHintBandAmount => '負で圧縮、正で拡張。既定値 -0.35。';

  @override
  String get eelUnclosedString => '文字列が閉じていません（複数行）';

  @override
  String eelUnmatchedClose(String ch) {
    return '余分な \"$ch\"（対応する開き括弧なし）';
  }

  @override
  String get eelBlockCommentUnclosed => 'ブロックコメントが閉じていません（対応する */ なし）';

  @override
  String eelUnclosedQuote(String ch, int line, int col) {
    return '\"$ch\" が閉じていません（$line 行 $col 列から）';
  }

  @override
  String get eelMissingInit => '@init セクションがありません（エンジンがコンパイルを拒否します）';

  @override
  String get eelMissingSample => '@sample セクションがありません（エンジンがコンパイルを拒否します）';

  @override
  String get eelEmptyInit => '@init セクションが空です（@init には少なくとも1つの実行文または初期化が必要です）';

  @override
  String get eelEmptySample => '@sample セクションが空です（出力は無音になります）。意図した記述ですか？';

  @override
  String eelReadonlyAssign(String name) {
    return '$name は読み取り専用です。代入は無効です';
  }

  @override
  String get ioNoInputDevices => '利用可能な入力デバイスがありません';

  @override
  String get ioRefreshDevice => 'デバイスを更新';

  @override
  String get ioLoopbackDesc => '既定のループバックモード：システムのメイン再生エンドポイントをリアルタイムに取り込みます';

  @override
  String get ioExclusiveDesc => '選択したハードウェア/仮想ポートから低レイテンシの WASAPI 排他/共有キャプチャ';

  @override
  String get ioInputLabel => '入力エンドポイント';

  @override
  String get ioVaioEndpointDesc => 'AuraVAIO 仮想入力エンドポイント（Stereo / 7.1 ch）';

  @override
  String ioVaioEndpointDescLayout(String layout) {
    return 'AuraVAIO 仮想入力エンドポイント ($layout)';
  }

  @override
  String get ioWorkFormat => '動作フォーマット';

  @override
  String ioWorkFormatValue(int bits, String rate) {
    return '$bits ビット / $rate';
  }

  @override
  String get ioChannelStatus => 'チャンネル状態';

  @override
  String get ioVaioActive => '転送中';

  @override
  String get ioVaioReady => '準備完了';

  @override
  String get ioVaioGuideShort =>
      'システムのサウンド設定または再生ソフトで、既定の出力を AuraVAIO にしてください。';

  @override
  String get ioAsioChannelLabel => '入力チャンネル';

  @override
  String get ioAsioActive => 'DAW ライブ注入（動作中）';

  @override
  String get ioAsioWait => 'DAW 接続待ち（ホスト未起動）';

  @override
  String get ioAsioGuide =>
      'DAW（FL Studio / Cubase / Reaper / Ableton）のオーディオデバイスで「AuraDSP Driver」を選択すると、プロジェクトの音声がここにルーティングされます。';

  @override
  String get ioModeLabel => 'モード';

  @override
  String get ioNoOutputDevices => '利用可能な出力デバイスがありません';

  @override
  String get ioNoAvailableSoundCard => '利用可能なサウンドカードなし';

  @override
  String get ioInputOverriddenByVaio =>
      'VAIOブリッジチェーンで駆動中です。この入力の選択は無効です。プレーヤーの出力を AuraVAIO エンドポイントに向けてください';

  @override
  String get ioOnlyVirtualOutputs => '仮想出力エンドポイントのみ（物理サウンドカードなし）';

  @override
  String get ioPhysicalOutput => '物理出力';

  @override
  String get ioAutoSelect => '自動選択（非 AuraVAIO）';

  @override
  String get ioNoPhysicalOutputs => '利用可能な物理出力デバイスがありません';

  @override
  String get ioProcessedFrames => '処理済みフレーム';

  @override
  String get ioOutputLabel => '出力エンドポイント';

  @override
  String get ioAsioHwOutput => 'AuraDSP ASIO Client ハードウェア出力';

  @override
  String get ioChannelMap => 'チャンネルマッピング';

  @override
  String ioChannelPair(int p1, int p2) {
    return 'チャンネル $p1 / $p2';
  }

  @override
  String get ioOutputStatus => '出力状態';

  @override
  String get ioAsioPassthrough => 'ハードウェア直通モニタリング中（超低レイテンシ）';

  @override
  String get ioAsioReadyStatus => '準備完了（ドライバーセッション待ち）';

  @override
  String get catInput => '入力';

  @override
  String get catTone => 'トーン';

  @override
  String get catEq => 'イコライザー';

  @override
  String get catStage => 'ステージ';

  @override
  String get catSpace => '空間効果';

  @override
  String get catStereo => 'ステレオ';

  @override
  String get catOutput => '出力';

  @override
  String get catEffect => 'エフェクト';

  @override
  String get arbmagMinPoints => '有効なポイントが 2 つ以上必要です（周波数 ゲインdB; …）';

  @override
  String arbmagGraphicEqInvalid(String err) {
    return 'GraphicEQ が無効です：$err';
  }

  @override
  String arbmagReadFailed(String err) {
    return 'ファイルの読み取りに失敗しました: $err';
  }

  @override
  String arbmagPoints(int n) {
    return '$n ポイント';
  }

  @override
  String arbmagNodes(int count) {
    return '$count 個の周波数ポイントを読み込みました';
  }

  @override
  String get bassHintIntensity => '低域の重さとパンチを強化。上げるほど深い低域になりますが、過剰は避けてください。';

  @override
  String get bassHintFrequency => '低音ブーストの上限周波数。これ以下が増厚されます。60〜120 Hz が目安です。';

  @override
  String get irEnvelope => 'インパルス包絡';

  @override
  String get irMirrorR => 'R（ミラー）';

  @override
  String get convHintMix =>
      'コンボリューションリバーブのミックス。0% でドライ、100% でサンプル空間の残響に完全に浸ります。';

  @override
  String get xfHintPreset => '定番のクロスフィード プリセットとカスタムを切り替え。頭の中響きを解消し自然なスピーカー定位に。';

  @override
  String get xfHintCustom => 'クロスフィードのローパス カットオフとフィード量を微調整。';

  @override
  String get xfHintCutoff =>
      'クロスフィード用ローパスのカットオフ（300〜2000 Hz）。高いほど反対チャンネルへ渡る帯域が広がります。';

  @override
  String get xfHintFeed => '低域クロスフィードの減衰量（1.0〜15.0 dB）。小さいほど広い音場、大きいほど控えめ。';

  @override
  String get dqHintAttack =>
      '帯域エネルギーがしきい値を超えた後の抑え込み速度。遅いとトランジェントを削り、速いとクリック感が出ます。';

  @override
  String get dqHintRelease => 'しきい値を下回ってからの解放速度。短いとポンピング、長いと抑えっぱなしになります。';

  @override
  String get dqShapeNote => 'Mid はベル型、Low/High はシェルフ特性です。';

  @override
  String get dqHintStaticGain => '常時有効な静的ゲイン。動的部は減衰のみ行います。';

  @override
  String get dqHintRange => 'しきい値超過時の最大追加減衰。0 で静的整形のみ。';

  @override
  String get dqHintThreshold => 'このレベルを超えると動的減衰を開始。低すぎると過剰に、高すぎると動作しません。';

  @override
  String get dqIndepTiming => '独立した動的応答時定数';

  @override
  String get dqHintBandAttack => 'この帯域専用のアタック時間。';

  @override
  String get dqHintBandRelease => 'この帯域専用のリリース時間。';

  @override
  String get filterHintModes => 'HP はこれより下を減衰、LP は上を減衰、BP は中心を通過。';

  @override
  String get filterHintResonance => 'レゾナンスの強さ。BP の帯域幅を決め、HP/LP は変換点にピークを作ります。';

  @override
  String get haasHintDelay =>
      '遅延側 0〜25 ms（Haas オフセット）。約 12 ms で定位が広がり、大きすぎるとエコーになります。';

  @override
  String get haasHintWet => 'ウェット（遅延差分）の比率。下げるとセンターの声が際立ち、モノラル再生にも対応。';

  @override
  String inputGainTip(String label, String gain) {
    return '$label: $gain dB\nドラッグで微調整 · ダブルクリックでリセット';
  }

  @override
  String get inputReset100 => '100% にリセット';

  @override
  String inputFinal(String desc) {
    return '最終: $desc';
  }

  @override
  String get inputResetHint => 'ダブルクリックまたはタップで 100% に戻します';

  @override
  String get loudnessHint => '小音量で低域と高域を自動補正、大音量ではスルー';

  @override
  String get postHintGain =>
      '全体出力レベルの補正。リミッターより前に適用されます。リミッター ON の場合は天井で抑止され（LIMIT メーターが下がります）、OFF の場合は純粋な出力ゲインになります。';

  @override
  String get postCeiling => 'リミットしきい値';

  @override
  String get postHintCeiling =>
      'マスタリング級ルックアヘッドのしきい値。超過トランジェントを透明に抑え、クリッピングと ISP を防止します。';

  @override
  String get postRelease => 'リリース';

  @override
  String get postHintRelease => 'リミッターのリリース時間。短いとタイトで力強く、長いと滑らかでポンピングしません。';

  @override
  String get postLookahead => '1.5ms ルックアヘッド';

  @override
  String get postHintLookahead =>
      '1.5ms の適応型ルックアヘッド。オンで放送級の無歪みピーク制御、オフでゼロレイテンシのモニタリングmode。';

  @override
  String get postStereoLink => 'ステレオリンク';

  @override
  String get postHintStereoLink => '左右を連動して制限し、大きなトランジェントによる定位の揺れを防ぎます。';

  @override
  String get reverbHintMix => 'リバーブの割合。上げるほどホールや教会のような空間感が強まります。';

  @override
  String get reverbHintSize => '仮想ルームサイズ。大きいほど広い音場と長い反射間隔に。';

  @override
  String get reverbHintDecay => '残響の減衰時間。大きいほど余韻が長く続きます。';

  @override
  String get reverbHintWidth =>
      'リバーブのウェット差分に適用するステレオ幅：1.0 で元の幅のまま、1.0 超では M/S サイド成分を増幅して広げます（最大 2.0）。';

  @override
  String get reverbHintDamp => '高域ダンピング。大きいと温かみ、小さいと明るく透通った音色。';

  @override
  String get reverbHintDry => 'ドライ信号の残量。声の明瞭さと芯を保ちます。';

  @override
  String get reverbHintWidthMc =>
      'マルチチャンネル FDN の広がり。FL/FR・SL/SR・BL/BR の3ペアのみ拡張し、C と LFE は変更しません。';

  @override
  String get reverbEngineLabel => '現在のエンジン';

  @override
  String get reverbEngineStereo => 'ステレオ';

  @override
  String get reverbEngineMc => 'マルチチャンネル FDN';

  @override
  String get reverbEngineOff => 'オフ';

  @override
  String get reverbEngineInfo =>
      '現在のチャンネル構成に応じてリバーブエンジンが自動選択されます：ステレオおよびバイノーラル経路ではクラシックなデュアルチャンネル拡散リバーブ、多チャンネル環境では8次FDN（フィードバック遅延ネットワーク）アルゴリズムが動作します。';

  @override
  String get reverbLfe => 'LFE をリバーブへ';

  @override
  String get reverbLfeInfo =>
      'LFE を 120Hz ローパス＋-6dB でマルチチャンネルリバーブへ送り、ウェット戻しにも同じローパスをかけます。ステレオ経路では無効です。';

  @override
  String get reverbPredelay => 'プリディレイ';

  @override
  String get reverbPredelayInfo =>
      'リバーブ前の遅延（0〜100ms）。プリセットの基本プリディレイに加算され、カスタムでは 0 から始まります。';

  @override
  String reverbLegacyPreset(int id) {
    return '旧プリセット $id';
  }

  @override
  String get spatialHintRoom =>
      '仮想音響室の早期反射量。大きいほど反射が遅く空間が広がります。後期残響はリバーブカードが担当します。';

  @override
  String get spatialHintWidth =>
      '仮想音源の広がり（ステレオ仮想化・マルチチャンネル両耳・高さ層に適用）。中程度が自然です。';

  @override
  String get spatialHintFocus => 'センターの声の結像を制御。適度に上げるとボーカルが明瞭に中央へ。';

  @override
  String get spatialHintGain => '静的等エネルギー正規化に基づく出力ゲイン微調整（-12〜+6 dB）。';

  @override
  String get spatialHintLoudness =>
      '任意の自動ゲイン（既定オフ）：本コンポーネントの入出力 RMS をゆっくり平衡し、空間化で全体音量が変わるのを防ぎます。測定級の等ラウドネス校正ではありません。';

  @override
  String get stereoHintWidth => 'ステレオ像の広がり。適度でスピーカーのような抜け、強すぎるとセンターが薄れます。';

  @override
  String get tubeHintColor => '真空管の偶数次高調波サチュレーション。温かみのあるアナログ的トーン。';

  @override
  String get tubeHintTrim => 'チューブ演出後の手動レベル調整（ウェットのみ）。モード切替時の音量合わせに。';

  @override
  String get tubeTriode => 'TRIODE（偶数次高調波）';

  @override
  String get tubePentode => 'PENTODE（奇数次高調波）';

  @override
  String get tubeTape => 'TAPE（温もりのあるテープ）';

  @override
  String get noAvailableDevice => '利用可能なデバイスなし';

  @override
  String get vbBuses => 'VBバス（オフ=スルー）';

  @override
  String get vbPluginTooltip =>
      'チェック時：マウント済みプラグインがこのバスを処理します（内蔵DSPエフェクトには影響しません）';

  @override
  String get vbPluginLockedHint => 'バス処理オフ中はプラグイン動作停止（状態保持、オンで即時復帰）';

  @override
  String get vbAutoProtect => '自動過負荷保護';

  @override
  String get vbProtectHint =>
      '音声処理期限はドライバのバッファサイズに基づきます（例：128フレーム@48kHz=2.7ms）。処理時間（EMA）が予算の85%を超え続けると、音飛びを防ぐためプラグインを監視バスに自動絞り込みし、負荷回復後に自動復帰します。';

  @override
  String get vbProtectActiveTag => '保護作動中';

  @override
  String get shelfHint => 'コーナー以下を持ち上げ/抑えて薄い低音や膨らみを整える';

  @override
  String get shelfFreq => 'ゲイン周波数';

  @override
  String get shelfGain => 'ゲイン';

  @override
  String get bassShapingTitle => '低音シェイピング';

  @override
  String get shelfFreqTooltip => 'ローシェルフのカットオフ周波数（40～400Hz）。この周波数以下の低域を一括増減';

  @override
  String get shelfGainTooltip => 'カットオフ以下のゲイン増減（-15～+15dB）。厚みの強調や膨らみの抑制に';

  @override
  String get bassmonoFreqTooltip => 'この周波数（20～300Hz）以下の低域をモノラル化し、位相干渉と濁りを排除';

  @override
  String get bassShapingMasterHint => 'マスター：いずれかのモジュールが有効なら動作';

  @override
  String get bassShelfModule => 'ローシェルフ';

  @override
  String get bassMonoModule => '低域モノラル化';

  @override
  String get bassMonoDesc => 'クロスオーバー以下の低域をモノラル化し、位相打消しと濁りを解消します。';

  @override
  String get channelSelection => 'チャンネル選択';

  @override
  String get bassShelfRoutingHint =>
      'ローシェルフフィルターを適用するチャンネルを選択します。未選択のチャンネルはそのままスルーされます。';

  @override
  String get bassMonoPairsTooltip =>
      '低域モノラル化を適用するチャンネルペアを選択します。未選択ペアはスルーされます。ステレオ/バイノーラルはL/Rのみ対象です。';

  @override
  String get bassMonoPairs => 'チャンネル選択';

  @override
  String bassMonoPairCount(int count) {
    return '$count ペア';
  }

  @override
  String get bassMonoPairFront => 'フロント';

  @override
  String get bassMonoPairCenterLfe => 'センター+LFE';

  @override
  String get bassMonoPairSide => 'サイド';

  @override
  String get bassMonoPairBack => 'リア';

  @override
  String get bassMonoPairAll => 'すべて';

  @override
  String get bassMonoPairFrontOnly => 'フロントのみ';

  @override
  String get bassMonoPairUnavailable => '現在の出力にこのペアはありません';

  @override
  String get bassMonoMerge => '結合方法';

  @override
  String get bassMonoMergePerPair => 'ペアごと';

  @override
  String get bassMonoMergeGlobal => 'すべて結合';

  @override
  String get bassMonoMergeSinglePairHint => 'ペアが1組のみの場合、両モードは同じです';

  @override
  String get bassMonoNoneSelected => 'チャンネルペア未選択 · 処理しません';

  @override
  String bassMonoIgnoredPairs(int count) {
    return '現在の出力にない $count ペアを無視しました';
  }

  @override
  String get bassMonoLfeWarning => 'C/LFE の平均化はセンターと LFE の分離を損ないます（非推奨）';

  @override
  String get bassMonoStereoPathHint => 'ステレオ/マトリックス/バイノーラル：L/R のみに適用';

  @override
  String get retryNow => '再試行';

  @override
  String sampleRateDeviceActual(int rate) {
    return 'デバイス実測：$rate Hz';
  }

  @override
  String get sampleRateFollowBridge =>
      'ブリッジモードではVB/ASIOデバイスに追従。本選択は優先度として保存されるのみ（プロセス内モードへ戻すか次回起動時に適用）';

  @override
  String get sampleRateFollowApo =>
      'System APO モードではサンプルレートはエンドポイントのストリーム形式に従います（これはローカルチェーンの要求値です）';

  @override
  String get channelsFollowApo =>
      'System APO モードではチャンネルはエンドポイントのストリーム形式に従い、本設定は APO 処理に影響しません';

  @override
  String sampleRatePinnedBySystem(int rate) {
    return 'システムセッション実測：$rate Hz · システムセッションが決定（現在は変更不可）';
  }

  @override
  String channelWidthPinnedBySystem(int count) {
    return '幅はシステムセッションが決定します（現在 $count チャンネル）';
  }

  @override
  String get channelModePendingHal => 'システムレベルのマルチチャンネル対応が入るとチャンネルモードを変更できます';

  @override
  String sampleRatePinnedRebuilding(int rate) {
    return '新しいサンプルレートでシステムセッションを再構築しています…（$rate Hz）';
  }

  @override
  String sampleRatePinnedBypassed(String reason, int rate) {
    return 'バイパス中（$reason）· セッション $rate Hz';
  }

  @override
  String get sessionReasonUnsupportedWidth => 'この出力形式はまだ未対応';

  @override
  String get sessionReasonRateOutOfRange => 'サンプルレートがエンジンの範囲外';

  @override
  String get sessionReasonEngineReject => 'エンジンが未準備';

  @override
  String get sessionReasonGeometryMismatch => 'チャンネル幅はその場では変更できません';

  @override
  String get sessionReasonUnspecified => '具体的な理由は未報告';

  @override
  String channelWidthNotApplied(String reason) {
    return '幅は未適用：$reason';
  }

  @override
  String sessionReplayFailedHint(int n) {
    return '$n 件のパラメータの再適用に失敗しました';
  }

  @override
  String get latencyLabel => '遅延';

  @override
  String latencyMs(int n) {
    return '遅延 ${n}ms';
  }

  @override
  String get latencyTip => 'アルゴリズム追加レイテンシ：遅延を生む効果のみ加算（例：リバーブ +30ms）。低遅延効果は 0ms';

  @override
  String get dspBypassHint => 'DSP バイパス中 · クリックで処理を再開';

  @override
  String get dspActiveHint => 'DSP 処理中 · クリックでグローバルバイパスを切り替え';

  @override
  String pdcLatencyTooltip(String ms) {
    return 'DSPチェーン総遅延: $ms ms\nクリックで有効なエフェクトのパルス遅延を個別に再測定';
  }

  @override
  String get chainFlowDescInput => 'システム音声入力';

  @override
  String get chainFlowDescInputGate => '入力物理ゲート';

  @override
  String get chainFlowDescOutputGate => '出力物理ゲート';

  @override
  String get chainFlowDescLimiter => '1.5ms 先読みリミッター';

  @override
  String get chainFlowDescOutput => '後段音声出力';

  @override
  String get chainFlowActive => 'アクティブ';

  @override
  String get chainFlowBypass => 'バイパス';

  @override
  String get chainFlowSlotBypass => 'スロットバイパス';

  @override
  String chainFlowLatencySpl(int latency) {
    return '${latency}spl レイテンシ';
  }

  @override
  String get chainFreqRefreshTooltip => '全チェーンの周波数応答と端到端遅延を再測定';

  @override
  String get chainFinalResponseTitle => '最終周波数応答';

  @override
  String chainLatencyMeasuredMsg(String ms) {
    return 'DSPチェーン遅延を $ms ms に更新しました';
  }

  @override
  String chainLatencyMeasuredPartialMsg(String ms) {
    return 'DSPチェーン遅延を $ms ms に更新しました（一部コンポーネントは推定値）';
  }

  @override
  String get bassBoost => 'ベースブースト';

  @override
  String get bassGain => 'ブースト量';

  @override
  String get reverb => 'リバーブ';

  @override
  String get reverbPreset => 'プリセット';

  @override
  String get stereoWiden => 'ステレオ拡張';

  @override
  String get postGain => '出力ゲイン';

  @override
  String get postPerChannelTrim => 'チャンネル別出力補正';

  @override
  String get postPerChannelTrimHint => '各出力チャンネルの音量を個別に微調整します（-15 〜 +15 dB）';

  @override
  String get postResetAllTrim => 'すべてリセット';

  @override
  String get limiter => 'リミッター';

  @override
  String get engineInfo => 'エンジン';

  @override
  String get engineForm => 'Desktop（プロセス内）';

  @override
  String get theme => 'カラースキーム';

  @override
  String get themeAuraDark => 'Aura ダーク';

  @override
  String get themeAuraLight => 'Aura ライト';

  @override
  String get themeAurora => 'Aurora';

  @override
  String get language => '言語';

  @override
  String get about => '情報';

  @override
  String get aboutBody =>
      'AuraDSP Engines + AuraDSP UI。DSP コアは libjamesdsp（ソース統合、GPL 系）。';

  @override
  String get spectrum => 'リアルタイムスペクトル';

  @override
  String get noAudio => 'アイドル — エンジンに音声ストリームなし';

  @override
  String get reverbPreset0 => '大ホール';

  @override
  String get reverbPreset1 => 'コンサートホール';

  @override
  String get reverbPreset2 => '中ホール';

  @override
  String get reverbPreset3 => '小ホール';

  @override
  String get reverbPreset4 => 'スタジオ';

  @override
  String get reverbPreset5 => 'ルーム';

  @override
  String get reverbPreset6 => '大講堂';

  @override
  String get reverbPreset7 => 'プレート';

  @override
  String get srcTone => 'テストトーン 440Hz';

  @override
  String get srcPink => 'ピンクノイズ';

  @override
  String get srcFile => 'WAV ファイルを開く';

  @override
  String get srcStop => '停止';

  @override
  String get testSrcTitle => 'テスト音源';

  @override
  String get testWaveTitle => '波形生成';

  @override
  String get testUseSrcTitle => 'ソーステスト';

  @override
  String get testNoSource => 'テスト音源が選択されていません';

  @override
  String get testOpenAudio => '音声を開く';

  @override
  String get wavePlay => '再生';

  @override
  String get waveSine => '正弦波';

  @override
  String get waveSquare => '矩形波';

  @override
  String get waveTriangle => '三角波';

  @override
  String get waveFreq => '周波数';

  @override
  String get waveSweep => '自動スイープ';

  @override
  String get waveSweepDesc => '20 Hz – 20 kHz · 20 秒ループ';

  @override
  String get testDebugTitle => 'デバッグ';

  @override
  String get testDebugMode => 'デバッグモード（再起動が必要）';

  @override
  String get testAsioHint =>
      '入力または出力のいずれかが ASIO の場合、テスト信号（波形・ファイル）は無効です：ASIO 経路はソフトウェア注入を受け付けません。外部ソースをご利用ください。';

  @override
  String get testSrcHint => '測定用信号；停止すると正式ソースに戻ります';

  @override
  String get testAndroidDirectHint =>
      'Android 直通試聴：システムプレーヤーで再生し、ローカル効果チェーンは通りません。Root クラシック/システム全域モードではシステム効果で処理され、通常独占ではメディア音量が 0 になります（無音は正常です）。';

  @override
  String get srcMp3 => 'MP3 を開く';

  @override
  String get bypassOn => 'バイパス ON（A/B）';

  @override
  String get bypassOff => 'バイパス OFF';

  @override
  String get engineFailed => 'エンジン初期化に失敗';

  @override
  String get engineFailedBody =>
      'エンジンライブラリが見つからないか、初期化に失敗しました。同梱済みの場合は下のエラー詳細を確認してください（音声デバイス / バックエンド初期化が主因）。';

  @override
  String get channelMode => 'チャンネルモード';

  @override
  String get channelsMatrix => 'マトリクスダウンミックス';

  @override
  String get channelsDiscrete => 'チャンネル別処理';

  @override
  String get channelPhaseA =>
      'マルチチャンネル処理方針：マトリックス＝ステレオに折り畳んで処理し、アップミックスで復元（LFE はスルー）。ディスクリート＝全チャンネルを独立処理。バイノーラル仮想サラウンド有効時はそちらが優先されます。';

  @override
  String get upmixFill => 'チャンネル充填';

  @override
  String get upmixFillHint =>
      'オフにするとステレオ音源は未使用チャンネルを埋めません。サラウンド音源は影響を受けず、LFE は直通します。';

  @override
  String meterBusScope(String bus, int ch) {
    return '$bus · $ch ch';
  }

  @override
  String meterBusScopeMerged(String bus, int ch) {
    return '$bus · $ch ch · 全バス統合';
  }

  @override
  String get audioMode => 'オーディオモード';

  @override
  String get audioParadigm => '処理パラダイム';

  @override
  String get audioParadigmHint =>
      'オーディオ接続形態の選択：アタッチメントモードはインプレース傍受、パイプラインモードはエンドツーエンド転送、ASIOモードはプロ向けホストとデバイスに接続';

  @override
  String get paradigmAttachment => 'アタッチメントモード';

  @override
  String get paradigmPipeline => 'パイプラインモード';

  @override
  String get paradigmAsio => 'ASIOモード';

  @override
  String get asioFlavorVirtual => '仮想 ASIO';

  @override
  String get asioFlavorClient => 'ASIO Client';

  @override
  String get modeVoicemeeterApi => 'Voicemeeter API';

  @override
  String get pipelineIn => '入力端';

  @override
  String get pipelineInHint => 'AuraDSP 処理パイプラインへ送るオーディオストリームの入力元を選択します';

  @override
  String get pipelineOut => '出力端';

  @override
  String get pipelineOutHint => 'AuraDSP で処理されたオーディオの最終出力先を選択します';

  @override
  String get inputWasapi => 'WASAPI 標準モード';

  @override
  String get inputVaio => 'AuraVAIO 仮想入力';

  @override
  String get outputWasapi => 'WASAPI 標準出力';

  @override
  String get outputVaio => 'AuraVAIO 仮想出力';

  @override
  String get tooltipInputWasapi =>
      'WASAPI 標準モード：物理マイク録音、または再生デバイスのループバック録音からキャプチャします';

  @override
  String get tooltipInputVaio =>
      'AuraVAIO 仮想入力：AuraVAIO 仮想オーディオデバイスへ送られた音声を受信します';

  @override
  String get tooltipInputAsioDriver =>
      '仮想 ASIO：この PC に登録された「AuraDSP Driver」仮想ドライバを、FL Studio や Cubase などの DAW がホストして音声を入力します';

  @override
  String get tooltipOutputWasapi =>
      'WASAPI 標準出力：物理スピーカー、ヘッドホン、または外部仮想デバイスへ再生出力します';

  @override
  String get tooltipOutputVaio =>
      'AuraVAIO 仮想出力：仮想オーディオ端点へ出力し、ヘッドホンモニターミラーリングにも対応します';

  @override
  String get tooltipOutputAsioClient =>
      'AuraDSP ASIO Client：外部のプロ向け物理 ASIO オーディオインターフェースへ超低遅延出力します';

  @override
  String get driverLayerTitle => 'ドライバ情報と制御';

  @override
  String get osVersionLabel => 'OS';

  @override
  String get inputLayerTitle => 'オーディオ入力';

  @override
  String get outputLayerTitle => 'オーディオ出力';

  @override
  String get inputDisabledNotice => '入力端が無効になっています（録音キャプチャ一時停止中）';

  @override
  String get outputDisabledNotice => '出力端が無効になっています（再生ミュート中）';

  @override
  String get inputDeviceLabel => '入力デバイス';

  @override
  String get outputDeviceLabel => '出力デバイス';

  @override
  String get defaultInputDevice => 'システム既定デバイス [ループバック]';

  @override
  String get defaultOutputDevice => 'システム既定出力 (Default Render)';

  @override
  String get tagLoopback => '[ループバック]';

  @override
  String get tagRecording => '[録音]';

  @override
  String get apoTargetEndpoint => '対象エンドポイント';

  @override
  String get apoStatus => 'APO 状態';

  @override
  String get apoAttached => 'アタッチ済み';

  @override
  String apoAttachedOn(String name) {
    return '$name に接続済み';
  }

  @override
  String get apoNotAttached => '未アタッチ';

  @override
  String get apoActionAttach => 'APO をアタッチ';

  @override
  String get apoActionDetach => 'APO を解除';

  @override
  String get asioDriverCardTitle => 'AuraDSP 仮想 ASIO ドライバー';

  @override
  String get asioDriverChannels => 'ドライバーチャンネル数';

  @override
  String get asioDriverChannelsHint =>
      'レジストリに保存され、DAW の次回接続時（ドライバー再作成時）に適用されます';

  @override
  String get asioDriverChannelsSaved =>
      'ASIO ドライバーのチャンネル数を保存しました。DAW の次回接続時に適用されます';

  @override
  String get asioDriverChannelsFailed =>
      'ASIO ドライバーのチャンネル数の保存に失敗しました（レジストリ書き込み失敗）';

  @override
  String asioVirtualPendingHint(int n) {
    return 'ドライバの確認待ち：$n ch を要求済み。DAW を再起動するかドライバを再読み込みすると確定します';
  }

  @override
  String get asioVirtualRecheck => '再確認';

  @override
  String get asioVirtualRecheckSent => '要求を再送信しました。ドライバの確認を待っています';

  @override
  String get vaioDriverCardTitle => 'AuraVAIO 仮想オーディオドライバ';

  @override
  String get wasapiDriverCardTitle => 'WASAPI オーディオエンジン';

  @override
  String get asioDriverStatus => 'ドライバー状態';

  @override
  String get asioDriverRegistered => '登録済み';

  @override
  String get asioDriverNotRegistered => '未登録';

  @override
  String get asioDriverActionUnregister => 'ドライバー登録を解除';

  @override
  String get engineEffectiveTitle => 'エンジン実効値';

  @override
  String get engineEffectiveHint => 'エンジンから読み戻した実際の値です。設定と異なる場合はこちらが正です。';

  @override
  String get effEngineLocal => 'ローカルエンジン';

  @override
  String get effEngineBridge => 'ブリッジエンジン';

  @override
  String get effEngineApo => 'System APO';

  @override
  String get effModeMatrix => 'マトリクスダウンミックス';

  @override
  String get effModeDiscrete => 'ディスクリート（チャンネル別）';

  @override
  String get effFillLabel => 'チャンネル充填';

  @override
  String get effOn => 'オン';

  @override
  String get effOff => 'オフ';

  @override
  String get effNotRunning => '未実行';

  @override
  String get effNoBridge => 'ブリッジエンジン未実行';

  @override
  String get effApplied => '適用済みパラメータ';

  @override
  String get effChannelsUnit => 'ch';

  @override
  String get asioDawStatus => 'DAW 接続状態';

  @override
  String get asioDawConnected => '接続中';

  @override
  String get asioDawIdle => '待機中 (DAW の接続待ち)';

  @override
  String get asioStatusCheck => '検出';

  @override
  String get virtualSinkNotice =>
      '処理後の音声は AuraVAIO スピーカーエンドポイントへレンダリングされ、仮想マイクから配信されます（OBS や録音ソフトで AuraVAIO マイクを選択してください）。ローカルモニターをオンにすると、同じ音声が下で選んだ物理デバイスからも再生されます。オフでは本機は無音になりますが、配信は継続します。';

  @override
  String get virtualSinkNoticeVaioIn =>
      'AuraVAIO スピーカーエンドポイントへ再生された音声は処理され、そのまま VAIO 仮想マイクへ送られます（OBS や録音ソフトで AuraVAIO マイクを選択してください）。ローカルモニターをオンにすると、同じ音声が下で選んだ物理デバイスからも再生されます。オフでは本機は無音になりますが、配信は継続します。';

  @override
  String get ioMirrorTarget => 'モニターミラー先';

  @override
  String get monitorMirroring => 'ローカルモニター';

  @override
  String get audioDevice => 'デバイス';

  @override
  String get ioConfigTitle => 'I/O設定';

  @override
  String get driverCardTitle => 'ドライバ';

  @override
  String get channelCardTitle => 'チャンネル';

  @override
  String get sampleRate => 'サンプルレート';

  @override
  String get buffer => 'バッファ';

  @override
  String get modeSysApo => 'System APO';

  @override
  String get linuxModeVirtual => '仮想サウンド';

  @override
  String get linuxModeDriver => 'カーネルドライバ';

  @override
  String get linuxModeHint =>
      '仮想サウンド：他のアプリが AuraDSP 仮想デバイスに出力し、処理後にシステムへ戻します。カーネルドライバ：snd-aloop ループバックカード経由（カーネルモジュールの事前ロードが必要）。';

  @override
  String get linuxDriverMissingHint =>
      'snd-aloop カーネルモジュールが読み込まれていません。ターミナルで sudo modprobe snd-aloop index=2 enable=1 を実行してから、カーネルドライバモードを選び直してください。';

  @override
  String get linuxVirtualReadyHint =>
      '仮想デバイス auradsp_virtual の準備ができました。他アプリの出力デバイスでこれを選ぶと AuraDSP 経由になります。';

  @override
  String get linuxCaptureInactiveHint =>
      'キャプチャパイプラインが確立していません：PulseAudio サーバーが利用できないか、キャプチャソースがありません。';

  @override
  String get linuxNoteVirtualUnavailable =>
      '仮想デバイスを作成できませんでした：PulseAudio が仮想シンクモジュールの読み込みを拒否しました。オーディオサービスを確認してから、仮想デバイスモードを選び直してください。';

  @override
  String get linuxNoteLoopbackUnavailable =>
      'snd-aloop は読み込まれていますが、利用可能なループバックキャプチャソースが見つかりません。ステータスを更新するか、モジュールを再読み込みしてからお試しください。';

  @override
  String get linuxNoteAlsaCaptureUnavailable =>
      'ALSA キャプチャデバイスを開けませんでした：デバイスが使用中の可能性、または交渉されたサンプルレートが現在の出力と異なります。デバイス設定を確認してください。';

  @override
  String get linuxNotePulseUnavailable =>
      'PulseAudio サービスを利用できません。システムのオーディオサービスが動作していることを確認してから、モードを選び直してください。';

  @override
  String get linuxNoteCaptureLost =>
      'キャプチャが中断されました：キャプチャデバイスまたはオーディオサービスが切断され、出力は無音になっています。モードを選び直すと復旧します。';

  @override
  String get linuxFeedbackWarning =>
      '警告：システムのデフォルト出力が auradsp_virtual 自体になっており、フィードバックループが発生します。システムのサウンド設定でデフォルト出力を実デバイスに戻してください。';

  @override
  String get linuxAlsaLoopbackWarning =>
      '注意：ALSA 出力デバイスが default のため、システムのデフォルト出力（auradsp_virtual 自体）へ送られます。処理後の音声が仮想シンクに戻って再び取り込まれ、ループします（再生を止めてもレベルが残ります）。上の「編集」から ALSA 出力デバイスを実際のサウンドカード（例：plughw:1,0）に変更してください。';

  @override
  String get linuxOutputToVirtualHint =>
      '注意：システムのデフォルト出力が現在 auradsp_virtual のため、処理後の音声は仮想デバイスへ送られ、本機では聞こえません。システムのサウンド設定で実デバイスに戻すことをおすすめします。';

  @override
  String get linuxOutputSink => '出力デバイス';

  @override
  String get linuxOutputSinkDefault => 'PulseAudio の既定出力';

  @override
  String get linuxSinkChannels => 'システムのチャンネル構成';

  @override
  String get linuxRefresh => '更新';

  @override
  String get linuxSinkChannelsUnknown => '取得できません';

  @override
  String get linuxSinkChannelsDetail => '現在システムが提供する最大出力チャンネル数';

  @override
  String get linuxSinkChannelsStereoHint =>
      '現在、システムから AuraDSP へステレオ（2.0）出力が提供されています。システムのサウンド設定または pavucontrol の「設定」タブで 5.1 / 7.1 プロファイルを確認してください。表示されない場合は、マルチチャンネル対応の HDMI / USB 音声機器が必要です。変更後に「更新」を押してください。';

  @override
  String get linuxSinkChannelsHint =>
      '5.1 / 7.1 を使うには、システムのサウンド設定で現在の出力デバイスを対応する構成にします。KDE：システム設定 → オーディオ → 出力デバイス → プロファイル；GNOME：設定 → サウンド → 出力 → 構成；その他：pavucontrol の「設定」タブ。変更後ここに戻って「更新」を押し、下の「チャンネル」カードでチャンネル数を選択してください。';

  @override
  String get linuxCaptureSource => 'キャプチャ元';

  @override
  String get linuxCaptureNone => 'なし（このモードではキャプチャしません）';

  @override
  String get linuxVirtualDevice => '仮想デバイス';

  @override
  String get linuxVirtualPresent => 'auradsp_virtual 準備完了';

  @override
  String get linuxVirtualAbsent => '未作成（仮想サウンドモードで自動作成）';

  @override
  String get linuxDriverPresent => 'snd-aloop 読み込み済み';

  @override
  String get linuxDriverAbsent => 'snd-aloop 未読み込み';

  @override
  String get linuxDeviceHint =>
      '出力は常に PulseAudio の既定シンクへ送られます。auradsp_virtual をシステムの既定出力に設定しないでください。処理後の音声が再キャプチャされ、フィードバックループになります。';

  @override
  String get linuxBackendLabel => 'オーディオバックエンド';

  @override
  String get linuxBackendPulse => 'PulseAudio（既定）';

  @override
  String get linuxBackendAlsa => 'ALSA 直接接続（エキスパート）';

  @override
  String get linuxAlsaOutDevice => 'ALSA 出力デバイス';

  @override
  String get linuxAlsaCapDevice => 'ALSA キャプチャデバイス';

  @override
  String get linuxAlsaDeviceEdit => '編集';

  @override
  String get linuxAlsaDeviceUnset => 'default（未指定）';

  @override
  String get linuxAlsaExpertHint =>
      'エキスパートモードは ALSA デバイスへ直接接続し（period 256 フレーム）、PulseAudio より低遅延です。バックエンド/デバイス変更後はオーディオエンジンが自動再起動します。出力デバイスを空欄にすると ALSA の default を使います。alsa-plugins-pulse が導入されている場合、default は PulseAudio 経由になり低遅延が失われるため、真の直接接続には hw:N を指定してください。PipeWire 環境では hw: デバイスがセッションマネージャに占有され開けない場合があり、失敗理由はステータスに表示されます。';

  @override
  String get asioDriver => 'ASIO ドライバー';

  @override
  String get asioBufSize => 'バッファサイズ';

  @override
  String get asioBufAuto => '自動（ドライバー推奨）';

  @override
  String get asioOutPair => '出力ブロック開始';

  @override
  String get asioDeviceChannels => 'デバイスチャンネル';

  @override
  String get asioTransportChannels => '伝送チャンネル';

  @override
  String get asioRefresh => '更新';

  @override
  String get vaioDeviceInUse => 'このデバイスは別のユーザーが使用中です';

  @override
  String get asioSwitches => 'コールバック';

  @override
  String asioSrMismatch(String sr, String cfg) {
    return 'ドライバーは $sr Hz で動作中（グローバル設定 $cfg Hz と不一致、ASIO はドライバーに従います）';
  }

  @override
  String wasapiSrFallback(String sr, String cfg) {
    return 'デバイスは $sr Hz で動作中（要求 $cfg Hz は拒否されフォールバック）';
  }

  @override
  String get asioLatChanged => 'ドライバーがレイテンシ変更を報告（次セッションで更新）';

  @override
  String get asioDropouts => 'アンダーラン';

  @override
  String get catAppearance => '外観';

  @override
  String get catAudio => 'オーディオ';

  @override
  String get catSystem => 'システム';

  @override
  String get catTest => 'テスト';

  @override
  String get catAbout => 'について';

  @override
  String get aboutVersion => 'バージョン';

  @override
  String get aboutForm => '形態';

  @override
  String get aboutDeveloper => '開発者';

  @override
  String get aboutRepo => 'ソースコード';

  @override
  String get aboutLicense => 'ライセンス';

  @override
  String get aboutRefs => '参照プロジェクト';

  @override
  String get aboutDonateTitle => 'サポート / 投げ銭';

  @override
  String get aboutDonatePlaceholder => '投げ銭リンクとQRコードは未設定です。後日ここに表示されます。';

  @override
  String get aboutUsageCoreDsp => 'コアDSP';

  @override
  String get aboutUsageLinux => 'Linuxバックエンド';

  @override
  String get aboutUsageAndroid => 'Android実装';

  @override
  String get aboutUsagePluginHost => 'プラグイン宿主';

  @override
  String get aboutUsagePluginStandard => 'プラグイン規格';

  @override
  String get aboutUsagePluginCompat => 'プラグイン互換';

  @override
  String get aboutUsageApo => 'システムAPO';

  @override
  String get aboutUsageDspAlgo => 'DSPアルゴリズム';

  @override
  String get aboutUsageChain => 'エフェクトチェーン';

  @override
  String get aboutUsageSpatial => '空間オーディオ';

  @override
  String get aboutUsageVirtualDriver => '仮想ドライバ';

  @override
  String get aboutUsageAsioSync => 'ASIO同期';

  @override
  String get aboutUsageVisualizer => 'ビジュアライザ';

  @override
  String get aboutUsageMilkdrop => 'MilkDropエンジン';

  @override
  String get aboutUsageAppRef => 'アプリ参考';

  @override
  String get aboutOpenFailed => 'リンクを開けませんでした。手動でアクセスしてください';

  @override
  String get pageHomeEyebrow => 'コンソール';

  @override
  String get pageHomeTitle => 'エンジン概要';

  @override
  String get pageEffectsEyebrow => 'DSPチェーン';

  @override
  String get pageEffectsTitle => 'エフェクト';

  @override
  String get pageVisualizerEyebrow => 'アナライザー';

  @override
  String get pageVisualizerTitle => 'リアルタイムスペクトル';

  @override
  String get pageSettingsTitle => '設定';

  @override
  String get statusLabel => 'ステータス';

  @override
  String get levelsTitle => 'レベル';

  @override
  String get peakLabel => 'ピーク';

  @override
  String get visualizerSettingsTip => 'ビジュアライザー設定';

  @override
  String get visualizerShowLyricsTip => '歌詞を表示';

  @override
  String get visualizerHideLyricsTip => '歌詞を非表示';

  @override
  String get visualizerLyricsNoMedia => '再生中のメディアがありません';

  @override
  String get visualizerLyricsNoMediaHint => '音楽を再生すると歌詞が自動で照合・表示されます';

  @override
  String get visualizerLyricsSearching => '歌詞を検索中…';

  @override
  String get visualizerLyricsSearchingHint => '現在の曲のオンライン歌詞を照合しています';

  @override
  String get visualizerLyricsNotFound => '一致する歌詞が見つかりません';

  @override
  String get visualizerLyricsNotFoundHint =>
      '右上の操作から再取得、またはローカル LRC ファイルを選択してください';

  @override
  String get visualizerLyricsReady => '歌詞を読み込みました';

  @override
  String get visualizerLyricsRetry => '再取得';

  @override
  String get visualizerLyricsPickLocal => 'ローカル LRC';

  @override
  String get visualizerLyricsPickLocalTitle => 'ローカル LRC 歌詞ファイルを選択';

  @override
  String get visualizerLyricsPickLocalPrompt => '.lrc ファイルのフルパスを入力または貼り付け：';

  @override
  String get visualizerLyricsUnsupported => 'このプラットフォームではシステムメディアセッションを利用できません';

  @override
  String get visualizerLyricsUnsupportedHint => '右上の操作からローカル LRC ファイルを選択できます';

  @override
  String get visualizerLyricsGrantAccess => '通知へのアクセスを許可';

  @override
  String get visualizerLyricsPermissionHint =>
      'Android で再生中の曲情報を読むには通知へのアクセスが必要です';

  @override
  String get visualizerLyricsSource => '歌詞ソース';

  @override
  String get visualizerLyricsSourceInfo =>
      '自動では各オンライン歌詞ライブラリを順に試します。単一ソースに固定することもできます';

  @override
  String get visualizerLyricsSourceAuto => '自動（順次フォールバック）';

  @override
  String get visualizerLyricsSourceLrclib => 'LrcLib';

  @override
  String get visualizerLyricsSourceNetease => 'NetEase Cloud Music';

  @override
  String get visualizerLyricsSourceQq => 'QQ Music';

  @override
  String get visualizerLyricsSourceKugou => 'Kugou Music';

  @override
  String get visualizerLyricsCalibrate => 'この行に合わせる';

  @override
  String get visualizerResetPeakTip => 'ピークホールドをリセット';

  @override
  String get visualizerDisplayRestoreTip => '標準レイアウトに戻す';

  @override
  String get visualizerDisplayStageTip => 'アプリ内全画面：ステージをウィンドウ全体に表示';

  @override
  String get visualizerDisplayImmersiveTip =>
      'ビジュアライザーのみ：ナビゲーションとメーターを隠す（Esc で段階的に戻る）';

  @override
  String get visualizerDrawerTitle => 'ビジュアライザー設定';

  @override
  String get visualizerScopeGlobal => '全体設定';

  @override
  String get visualizerScopePreset => '現在のプリセット';

  @override
  String get visualizerScopePresetInherit =>
      'このスタイルは全体設定に従っています。ここで調整すると個別に記憶されます。';

  @override
  String get visualizerScopePresetActive => 'このスタイルは個別設定を使用しています（全体設定とは独立）。';

  @override
  String get visualizerScopeFollowGlobal => '全体設定に戻す';

  @override
  String get visualizerDrawerCloseTip => '設定を閉じる';

  @override
  String get visualizerSectionPalette => 'カラーパレット';

  @override
  String get visualizerSectionPaletteInfo => 'スペクトルと波形の配色テーマを選択';

  @override
  String get visualizerSectionDynamics => 'ダイナミクスと減衰';

  @override
  String get visualizerSectionDynamicsInfo => '音声エネルギーへの応答感度と減衰物理を調整';

  @override
  String get visualizerSectionVisuals => '表示とガイド';

  @override
  String get visualizerSectionVisualsInfo => 'グロー、グリッド、スケールを微調整';

  @override
  String get visualizerSectionLyrics => '歌詞と字幕';

  @override
  String get visualizerSectionLyricsInfo => '同期スクロール歌詞の表示を設定';

  @override
  String get visualizerSensitivity => '感度';

  @override
  String get visualizerSensitivityInfo => '音量エネルギーの倍率（視覚的な跳ね返り量）';

  @override
  String get visualizerDecay => '減衰ダンピング';

  @override
  String get visualizerDecayInfo => 'ピークとスペクトルが落下する際の空気抵抗';

  @override
  String get visualizerGravity => '重力';

  @override
  String get visualizerGravityInfo => 'ピークを下へ引き戻す重力加速度';

  @override
  String get visualizerBloom => 'リン光グロー';

  @override
  String get visualizerBloomInfo => 'ブラウン管の残光と LED 発光の強さ';

  @override
  String get visualizerLineWidth => '線の太さ';

  @override
  String get visualizerLineWidthInfo => 'オシロスコープのビーム、位相曲線、ベクター線の描線幅';

  @override
  String get visualizerBandsDensity => 'バンド密度';

  @override
  String get visualizerBandsDensityInfo => '32 または 64 バンドの周波数分解能を選択';

  @override
  String get visualizerToggleGrid => '参照グリッド';

  @override
  String get visualizerToggleGridInfo => '100Hz / 1kHz / 10kHz と水平 dB 参照線を表示';

  @override
  String get visualizerTogglePeaks => 'ピークホールド線';

  @override
  String get visualizerTogglePeaksInfo => 'スペクトルバー上に重力落下するピーク線を残す';

  @override
  String get visualizerToggleDbScale => 'dBFS スケール';

  @override
  String get visualizerToggleDbScaleInfo => '右端に 0 〜 -60 dBFS の音圧スケールを表示';

  @override
  String get visualizerToggleLyrics => '歌詞オーバーレイ';

  @override
  String get visualizerToggleLyricsInfo => 'ビジュアライザーステージに同期歌詞を重ねる';

  @override
  String get visualizerToggleTranslation => '二言語翻訳';

  @override
  String get visualizerToggleTranslationInfo => '歌詞の下に利用可能な訳文を表示（歌詞表示が前提）';

  @override
  String get visualizerResetDefaults => '初期設定に戻す';

  @override
  String get visualizerResetDefaultsTip => 'ビジュアライザーの全パラメータを初期値に戻す';

  @override
  String get visualizerStyleBars => 'スペクトルバー';

  @override
  String get visualizerStyleOscilloscope => 'オシロスコープ';

  @override
  String get visualizerStyleGoniometer => 'フェーズスコープ';

  @override
  String get visualizerStyleCyberGrid => 'サイバーグリッド';

  @override
  String get visualizerStylePulseOrb => 'パルスネビュラ';

  @override
  String get visualizerStyleAurora => 'オーロラリボン';

  @override
  String get visualizerStyleTunnel => 'ネオンタワー';

  @override
  String get visualizerStyleHarmonicWarp => 'ハーモニック・ワープ';

  @override
  String get visualizerStyleMilkdrop => 'MilkDrop（シミュレーション）';

  @override
  String get visualizerStyleFluid => '流体力学';

  @override
  String get visualizerStyleTornado => 'パーティクル竜巻';

  @override
  String get visualizerStyleNebulaFlow => '星雲';

  @override
  String get visualizerStyleProjectM => 'MilkDrop (projectM)';

  @override
  String get visualizerMilkdropSection => 'MilkDrop プリセット (.milk)';

  @override
  String get visualizerPickMilkdropFile => 'プリセットファイルを開く (.milk)';

  @override
  String get visualizerPresetLoadFailed =>
      'このプリセットを読み込めませんでした。代わりのエフェクトで表示しています。別のプリセットを試してください';

  @override
  String get visualizerPickMilkdropFolder => 'プリセットフォルダをインポート';

  @override
  String get visualizerOpenPresetAction => '開く';

  @override
  String get visualizerImportFolderAction => 'インポート';

  @override
  String get visualizerCategoryNative => 'ネイティブ';

  @override
  String get visualizerCategoryMilkdrop => 'MilkDrop プリセット';

  @override
  String get visualizerEngineNativeActive => 'libprojectM ハードウェアアクセラレーション';

  @override
  String get visualizerEngineFallbackActive => '内蔵プロシージャルシミュレーション';

  @override
  String get visualizerDrawerSectionStyle => 'ビジュアライザスタイル＆プリセット';

  @override
  String get visualizerMilkdropPresetEmpty => '下のボタンから .milk プリセットやフォルダをインポート';

  @override
  String get visualizerMilkdropPresetBuiltin => '内蔵';

  @override
  String get visualizerThemeSystem => 'システムテーマ';

  @override
  String get visualizerThemeNeonCyber => 'サイバーネオン';

  @override
  String get visualizerThemeAmberTube => 'アンバー真空管';

  @override
  String get visualizerThemeMatrixGreen => 'マトリックスリン光';

  @override
  String get visualizerThemeAuroraGlow => 'オーロラグロー';

  @override
  String get visualizerThemeEmeraldMist => 'エメラルドミスト';

  @override
  String get themeSwitchTip => '配色を切り替え';

  @override
  String get heroHintProcessing => '音声がチェーンを通過中 — 変更は即時反映';

  @override
  String get heroHintIdle => '下のソースを選んで開始';

  @override
  String get stereoWidenHint => '過度な拡張は中央ボーカル等を打ち消すため上限保護されています';

  @override
  String get railCollapseTip => 'サイドバーを折りたたむ';

  @override
  String get railExpandTip => 'サイドバーを展開';

  @override
  String get navLiveprog => 'スクリプト';

  @override
  String get lpUnload => '解放';

  @override
  String get lpStatusOk => '実行中';

  @override
  String get lpStatusIdle => '未読込';

  @override
  String get lpStatusError => 'コンパイル失敗';

  @override
  String get lpErrInitMissing => '@init セクションがありません';

  @override
  String get lpErrInitSyntax => '@init セクションの構文エラー';

  @override
  String get lpErrSampleMissing => '@sample セクションがありません';

  @override
  String get lpErrSampleSyntax => '@sample セクションの構文エラー';

  @override
  String get lpBlockedByLint => '赤く表示された構造上の問題を修正してからコンパイルしてください';

  @override
  String get lpCodeMismatch => 'プリセット保存時とスクリプトが異なります。スライダー値が対応しない可能性があります';

  @override
  String get lpCompiling => 'コンパイル中…';

  @override
  String lpCompileTook(String t) {
    return '前回コンパイル $t';
  }

  @override
  String get lpCompileSlow => '遅いです。連続適用は音切れの恐れ';

  @override
  String lpSkipped(int n) {
    return '$n 件の巨大/破損ファイルをスキップ';
  }

  @override
  String get lpDeleteTitle => 'スクリプト削除';

  @override
  String get lpDeleteBody => 'このファイルを削除しますか？元に戻せません。';

  @override
  String get lpDeleteAction => '削除';

  @override
  String get lpRenameTitle => 'スクリプト名変更';

  @override
  String get lpCompiledIdle => '適用をクリック';

  @override
  String get lpLibraryEmpty => 'ライブラリは空です — 下の名前欄から保存できます';

  @override
  String get lpSave => 'ライブラリに保存しました';

  @override
  String get lpApoDialogTitle => 'EqualizerAPO プリセットをインポート (.txt)';

  @override
  String get lpApoDialogDesc =>
      'EqualizerAPO / Peace パラメトリックEQ設定を高効率なEEL2スクリプトに変換';

  @override
  String get lpApoOpenFile => '.txt ファイルを開く';

  @override
  String get lpApoImportFile => 'APOファイルをインポート';

  @override
  String get lpApoPasteHint => 'ここにEqualizerAPO設定テキストを貼り付けます...';

  @override
  String get lpApoSwapChannels => 'チャンネル入替';

  @override
  String get lpApoInvertPolarity => '極性反転';

  @override
  String lpApoFiltersDetected(int n) {
    return '$n 個のフィルターを検出';
  }

  @override
  String lpApoPreampDetected(String gain) {
    return 'プリアンプ: $gain dB';
  }

  @override
  String get lpApoApply => 'エディタに読み込む';

  @override
  String get lpApoOutputTooLarge =>
      '生成スクリプトがエンジンの 256 KB 上限を超えています。フィルターを減らすかプリセットを分割してください。';

  @override
  String get lpApoPreview => '生成された EEL2 コードプレビュー';

  @override
  String get lpFind => '検索';

  @override
  String get lpReplace => '置換';

  @override
  String get lpReplaceAll => 'すべて置換';

  @override
  String get lpFindNext => '次へ';

  @override
  String get lpFindPrev => '前へ';

  @override
  String get lpMatchCase => '大文字小文字を区別';

  @override
  String lpMatchCount(int current, int total) {
    return '$total 件中 $current 件目';
  }

  @override
  String get lpNoMatches => '一致なし';

  @override
  String get lpOutline => 'コードアウトライン';

  @override
  String get lpOutlineEmpty => 'セクションまたは関数が見つかりません';

  @override
  String get lpTemplates => 'スクリプトテンプレート';

  @override
  String get lpTemplatesDesc => 'DSPスターターテンプレートを選択して開発を高速化';

  @override
  String get lpTemplateUse => 'このテンプレートを使用';

  @override
  String get lpManualSearchHint => '80+ の EEL2 関数、キーワード、レジスタを検索...';

  @override
  String get lpManualInsert => 'カーソル位置に挿入';

  @override
  String get lpManualParamTitle => 'パラメータ';

  @override
  String get lpManualReturnTitle => '戻り値';

  @override
  String get lpManualExampleTitle => '使用例';

  @override
  String get lpAllCategories => 'すべて';

  @override
  String get convTitle => 'インパルス応答';

  @override
  String get convOpenIr => 'IR ファイルを開く';

  @override
  String get convClear => 'IR をクリア';

  @override
  String get ddcClear => 'DDC をクリア';

  @override
  String get ddcClearVdc => 'VDC をクリア';

  @override
  String get convNoIr => 'IR 未読込（WAV / FLAC。形式判定・サイズ制限・健全性チェック付き）';

  @override
  String get convResampled => 'ソースのサンプルレートが異なるため自動リサンプルしました';

  @override
  String get fvDecayLabel => '減衰';

  @override
  String get fvDampLabel => 'ダンピング';

  @override
  String get fvDryLabel => 'ドライ';

  @override
  String get presetTitle => 'プリセット';

  @override
  String get presetHint =>
      'エンジン全パラメータのスナップショット保存/読込（設定ディレクトリ配下の presets/）。T2 効果は音楽モードでガード拒否（明示）';

  @override
  String get presetSave => '現在を保存';

  @override
  String get presetSaved => 'プリセットを保存しました';

  @override
  String get presetSaveFail => '保存失敗（名式またはディスク）';

  @override
  String get presetDirtyBadge => 'カスタム（未保存）';

  @override
  String get presetDeleted => 'プリセットを削除しました';

  @override
  String get presetDeleteFail => '削除に失敗しました（ファイルが使用中か、既に存在しません）';

  @override
  String get navPlugins => 'プラグイン';

  @override
  String get navChain => 'チェーン';

  @override
  String get convMix => 'ミックス';

  @override
  String get ddcTitle => 'VDC 空間補正';

  @override
  String get ddcOpen => 'VDC ファイルを開く';

  @override
  String get ddcNoFile => '補正ファイル未読込（.vdc：イヤホン/スピーカー空間補正、ViPER DDC 互換）';

  @override
  String get ddcLoaded => '読込済';

  @override
  String get advanced => '詳細設定';

  @override
  String get tubeTitle => '真空管シミュレーター';

  @override
  String get tubeHint =>
      'ビンテージ真空管プリアンプやアナログテープの非直線的な飽和特性を再現します。音楽的な偶数・奇数倍音を付加してデジタルの冷たさを解消し、温かみのあるアナログ質感を付与します。';

  @override
  String get spatialReverbTitle => '空間リバーブ';

  @override
  String get reverbCustom => 'カスタム';

  @override
  String get reverbRoomSize => '部屋サイズ';

  @override
  String get reverbStereoWidth => 'ステレオ幅';

  @override
  String get reverbMix => 'リバーブミックス';

  @override
  String get eqMultiBand => 'グラフィックイコライザー';

  @override
  String eqBands(int n) {
    return '$nバンド';
  }

  @override
  String get eqFlat => 'フラットリセット';

  @override
  String get eqBypass => 'バイパス';

  @override
  String get eqResetShort => 'リセット';

  @override
  String get eqBypassShort => 'バイパス';

  @override
  String get eqPresetLabel => 'プリセット';

  @override
  String get eqTapEditHint => 'スペクトルをタップして編集';

  @override
  String get eqEditDone => '完了';

  @override
  String get eqQFactor => 'Q値';

  @override
  String get eqFilterType => 'フィルター形式';

  @override
  String get eqInterpolation => '補間アルゴリズム';

  @override
  String get bassIntensity => '低音強度';

  @override
  String get bassMode => '低音モード';

  @override
  String get bassModeDynamic => 'ナチュラルベース';

  @override
  String get bassModeShelf => 'ピュアベース+';

  @override
  String get bassModeHarmonic => 'サブウーファー';

  @override
  String get bassModeTooltip =>
      '低音強化アコースティックモード：\n• ナチュラル：倍音付加のないリニアダイナミックブースト、原音のアタック感を維持\n• ピュア低音+：適度な偶数次倍音を付加し、太さと輪郭を補強\n• サブウーファー：サブハーモニック合成により、小型ドライバーでも深い重低音の沈み込みを再現';

  @override
  String get bassCutoff => 'カットオフ周波数';

  @override
  String get bassHarmonics => '高調波注入量';

  @override
  String get bassHarmonicsInfo =>
      '心理音響ベース：低域の倍音を合成し、小型スピーカーでも深い低音を感じさせます。ディスクリートマルチチャンネル時は全チャンネル独立に処理します。';

  @override
  String get bassBlend => 'ブレンドバランス';

  @override
  String get bassSubFloor => 'サブロー保護';

  @override
  String get tubeDrive => 'ドライブ飽和度';

  @override
  String get tubeStyle => '真空管スタイル';

  @override
  String get tubeStyleTriode => '三極管 12AX7';

  @override
  String get tubeStylePentode => '五極管 EL34';

  @override
  String get tubeStyleTape => 'テープウォームス';

  @override
  String get tubeCompensation => '出力レベル補正';

  @override
  String get tubeMix => 'ドライ/ウェット';

  @override
  String get dlgCancel => 'キャンセル';

  @override
  String get dlgSave => '保存';

  @override
  String get dlgClose => '閉じる';

  @override
  String get dlgUnload => 'アンロード';

  @override
  String get memTitle => 'セッションと設定';

  @override
  String get memHint => 'セッション状態と設定ファイルはローカルに保存されます。';

  @override
  String get memAutoRestore => '起動時に前回のセッションを復元';

  @override
  String memDir(String path) {
    return '設定ディレクトリ：$path';
  }

  @override
  String memDataDir(String path) {
    return 'データディレクトリ：$path';
  }

  @override
  String get memClear => 'セッションメモリをクリア';

  @override
  String get memCleared => 'セッションメモリをクリアしました。次回はデフォルトで起動します';

  @override
  String get memReset => '設定をデフォルトに戻す';

  @override
  String get memResetDone => '設定をデフォルトに戻しました';

  @override
  String get sysTitle => 'システム';

  @override
  String get sysHint => '変更はすぐに反映されます';

  @override
  String get sysTray => '閉じるとトレイに隠す';

  @override
  String get sysTrayHint => '音声は再生を続けます。終了はトレイメニューから';

  @override
  String get sysTrayHintOff => '閉じるボタンでアプリを終了します';

  @override
  String get sysAutostart => 'ログイン時起動';

  @override
  String get trayShow => '主ウィンドウを表示';

  @override
  String get trayQuit => '終了';

  @override
  String get sysAutostartHint => 'ログイン時に自動起動し、トレイに常駐します';

  @override
  String get sysAutostartFailed => '自動起動の設定に失敗しました';

  @override
  String get latUnmeasured => '未測定';

  @override
  String latTipMeasured(String text) {
    return 'コンポーネント遅延（インパルス応答実測）: $text\n↻タップで再測定（数十ms、再生に影響しません）';
  }

  @override
  String get latTipProbing => 'コンポーネント遅延を測定中…';

  @override
  String get latTipUnmeasured => '未測定です\n↻タップでインパルス応答を1回測定（数十ms）';

  @override
  String latTipEstimated(String text) {
    return '推定値（実測ではない）: $text\n公称値または解析推定。インパルス応答測定は未実施';
  }

  @override
  String get eqBypassOn => 'バイパス中';

  @override
  String get eqFilterMinphase => '最小位相 FIR';

  @override
  String get eqFilterIir6 => '6次IIR';

  @override
  String get eqFilterIir12 => '12次IIR';

  @override
  String get eqInterpMakima => 'Makima（スムーズ・オーバーシュート防止）';

  @override
  String get eqInterpPchip => 'PCHIP（単調形状保持）';

  @override
  String get eqPresetFlat => 'フラット';

  @override
  String get eqPresetPop => 'ポップ';

  @override
  String get eqPresetRock => 'ロック';

  @override
  String get eqPresetJazz => 'ジャズ';

  @override
  String get eqPresetClassical => 'クラシック';

  @override
  String get eqPresetVocal => 'ボーカルブースト';

  @override
  String get eqPresetSmile => 'スマイル (V-Shape)';

  @override
  String get eqPresetBass => 'バスブースト';

  @override
  String get eqPresetTreble => 'トレブルクリア';

  @override
  String get eqPresetCustom => 'カスタム';

  @override
  String get eqPresetPick => 'EQスタイルプリセットを選択';

  @override
  String get eqQTip => 'Qファクター鮮鋭度 (0.3～10.0)\n垂直ドラッグで調整 · ダブルタップで1.41にリセット';

  @override
  String get stGate => 'ノイズゲート';

  @override
  String get stFilter => 'フィルター';

  @override
  String get filterHint => 'チェーン先頭の整形：HP でローカット、LP/BP は用途別';

  @override
  String get filterType => '種類';

  @override
  String get filterHP => 'ハイパス';

  @override
  String get filterLP => 'ローパス';

  @override
  String get filterBP => 'バンドパス';

  @override
  String get filterFreq => '周波数';

  @override
  String get filterQ => 'Q 値';

  @override
  String get gateHint =>
      'フィルターとデエッサーの後の3段目：閾値以下の背景ノイズをゲート、attack/release でエッジ整形';

  @override
  String get gateThreshold => '閾値';

  @override
  String get gateAttack => 'アタック';

  @override
  String get gateRelease => 'リリース';

  @override
  String get gateAutoGain => '自動ゲイン補償';

  @override
  String get deesserTitle => 'デエッサー';

  @override
  String get deesserFreq => '歯擦音帯域';

  @override
  String get deesserAmount => '減衰量';

  @override
  String get deesserThreshold => '閾値';

  @override
  String get stHaas => '差分サラウンド';

  @override
  String get stExciter => 'エキサイター';

  @override
  String get stLoudness => 'ラウドネス';

  @override
  String get dyneqTitle => 'ダイナミックイコライザー';

  @override
  String get dyneqHint => '3バンドフルパラメトリックダイナミックEQ：スレッショルド超過で減衰、以下ではスタティック整形';

  @override
  String get dyneqBandLow => '低域バンド';

  @override
  String get dyneqBandMid => '中域バンド';

  @override
  String get dyneqBandHigh => '高域バンド';

  @override
  String get dyneqFreq => '周波数';

  @override
  String get dyneqQ => 'Q';

  @override
  String get dyneqGain => 'スタティックゲイン';

  @override
  String get dyneqRange => 'ダイナミックレンジ';

  @override
  String get dyneqThreshold => 'スレッショルド';

  @override
  String get dyneqAttack => 'アタック';

  @override
  String get dyneqRelease => 'リリース';

  @override
  String get loudnessAmount => '補正量';

  @override
  String get exciterAmount => '倍音量';

  @override
  String get exciterHifreq => '抽出周波数';

  @override
  String get exciterEven => '偶数倍音';

  @override
  String get exciterEvenInfo =>
      '生成倍音に偶数倍音（2次・4次）を混ぜ、真空管のような温かみを加えます。0 では奇数倍音のみ。';

  @override
  String get exciterHifreqInfo => 'この周波数以上の成分のみ倍音化。高域不足のMP3は低め、歯擦音は高めに。';

  @override
  String get haasDelay => '遅延量';

  @override
  String get haasMix => '差分ミックス';

  @override
  String get haasSide => '遅延側';

  @override
  String get haasSideRight => '右チャンネル';

  @override
  String get haasSideLeft => '左チャンネル';

  @override
  String get fxCatSpatial => '空間効果';

  @override
  String get fxCatStereoOnly => 'ステレオ専用';

  @override
  String get fxCatLate => 'エキサイター・出力';

  @override
  String get spatialTitle => '空間オーディオ';

  @override
  String get spatialHint =>
      'パラメトリック HRTF と早期反射による仮想ステージ。ユーザー HRIR、5.1.2 高さチャンネル、頭部追従、3D 周回に対応。後期残響はリバーブカードが担当します。';

  @override
  String get spatialStyle => 'スタイル';

  @override
  String get spatialStyleInfo =>
      '空間音響プリセット：調整された部屋の初期反射・音場幅・ボーカルフォーカスを一括適用します。';

  @override
  String get spatialStyleCinema => 'シネマ';

  @override
  String get spatialStyleImaging => 'イメージング';

  @override
  String get spatialStyleNeutral => 'ニュートラル';

  @override
  String get spatialStyleCustom => 'カスタム';

  @override
  String get spatialRoom => 'ルーム';

  @override
  String get spatialWidth => '広がり';

  @override
  String get spatialCenter => 'センター';

  @override
  String get spatialOutGain => '出力';

  @override
  String get spatialAutoGain => '自動ゲイン';

  @override
  String get spatialMix => '空間化ミックス';

  @override
  String get spatialMixInfo => 'ドライ音と空間音の混合比。0% はバイパス相当、100% で完全な仮想音場';

  @override
  String get spatialElevation => '高さ';

  @override
  String get spatialElevationInfo =>
      '全仮想音源（5.1.2 の TFL/TFR を含む）と耳介フィルタに適用する高さ手がかり。';

  @override
  String get spatialBinaural => 'マルチチャンネル両耳';

  @override
  String get spatialBinauralInfo =>
      'ヘッドホン出力先では 4/5.1/6.1/7.1/5.1.2 の全チャンネルを両耳ステレオへレンダリング（出力は FL/FR、LFE はローパスで混合、他は個別出力なし）し、「チャンネルモード」を接管します。スピーカー出力先では本スイッチは無効で、物理マルチチャンネル出力を維持します。';

  @override
  String get spatialOutput => '出力先';

  @override
  String get spatialOutputInfo =>
      'レンダリング経路を選択します。ヘッドホン：マルチチャンネル両耳を許可。スピーカー：物理マルチチャンネル出力を維持し両耳スイッチを無視。自動：従来動作（経路不変）。';

  @override
  String get spatialOutputAuto => '自動';

  @override
  String get spatialOutputHeadphones => 'ヘッドホン';

  @override
  String get spatialOutputSpeakers => 'スピーカー';

  @override
  String get spatialBinauralUnavailable =>
      'マルチチャンネル両耳は出力先がヘッドホンかつ動作チャンネルが 4 以上でのみ有効です。スピーカー出力先では物理出力を維持します。';

  @override
  String get spatialHintBinauralAll =>
      '両耳レンダリング：全入力チャンネルを HRTF/ルームで FL/FR の両耳出力へ合成（LFE はローパスで混合）。';

  @override
  String get spatialHintMatrixPath =>
      'マトリクス経路：ステレオへ折り畳みます。ヘッドホン出力先では折り畳み後の L/R に作用し、スピーカー出力先では仮想化をスキップします。';

  @override
  String get spatialMotion => '音像モーション';

  @override
  String get spatialMotionInfo =>
      'なし=正面固定、頭部追従=頭部姿勢/トラッカーで音場を回転、3D 周回=エンジンが設定速度で音像を自動回転。';

  @override
  String get spatialMotionNone => 'なし';

  @override
  String get spatialMotionHead => '頭部追従';

  @override
  String get spatialMotionOrbit => '3D 周回';

  @override
  String get spatialMotionNoneInfo => '音像は正面に固定され、頭部や時間に追従しません。';

  @override
  String get spatialMotionSpeed => '周回速度';

  @override
  String get spatialMotionSpeedInfo => '3D 周回の角速度（°/s）。0 で静止、負値で逆回転。';

  @override
  String get spatialMotionDirection => '回転方向';

  @override
  String get spatialMotionCw => '時計回り';

  @override
  String get spatialMotionCcw => '反時計回り';

  @override
  String get spatialMotionOrbitInfo =>
      '方位回転に ±18° の仰角揺れを加え、外部トラッカーなしで立体周回を作ります。';

  @override
  String get spatialHeadTrack => '自動追従';

  @override
  String get spatialHeadTrackInfo =>
      'OpenTrack UDP の姿勢を受信（ポートは入力欄で変更可。このマシンのループバックアドレスのみ待ち受けるため、OpenTrack は同じ PC で動かす必要があります）。データがない間は 0° を保持。オフ時は手動角度。';

  @override
  String get spatialHeadAzim => '水平角度';

  @override
  String get spatialHeadAzimInfo => '手動ヨー角。自動追従オン時は外部データで上書き。';

  @override
  String get spatialHeadPitch => '垂直角度';

  @override
  String get spatialHeadPitchInfo => '手動ピッチ角（2 自由度目）。自動追従オン時は外部データで上書き。';

  @override
  String get spatialHeadPort => 'ポート';

  @override
  String get spatialHeadNoData => '自動追従中にデータがない場合、頭部は 0° を保持し、スライダーは操作できません。';

  @override
  String get spatialHeadRoll => '頭部ロール';

  @override
  String get spatialHeadRollInfo =>
      '頭部のロール角。両耳ゲインの傾きとして近似し、OpenTrack 6DoF データで上書きされます。';

  @override
  String get spatialHeadPortInvalid => 'ポートは 1〜65535 の整数で入力してください';

  @override
  String get spatialHeadRecenter => '頭部をリセンター';

  @override
  String get spatialDistance => '音源距離';

  @override
  String get spatialDistanceInfo =>
      '仮想音源の距離/空気吸収：0% で従来動作。値を上げると直接音が減衰し、距離に応じて高域が暗くなります。';

  @override
  String get spatialLateSend => '空間リバーブ送量';

  @override
  String get spatialLateSendInfo =>
      '空間コンポーネント内蔵の両耳後期リバーブ送量（リバーブカードとは独立）。0% でオフ。ヘッドホンの外化感と余韻を補います。';

  @override
  String get spatialHrtfTitle => 'ユーザー HRIR';

  @override
  String get spatialHrtfImportTitle => 'HRIR フォルダを選択（manifest.json を含む）';

  @override
  String get spatialHrtfImport => 'HRIR をインポート';

  @override
  String get spatialHrtfClear => '削除';

  @override
  String get spatialHrtfHint =>
      'manifest.json と方向別 WAV を含むフォルダを選択してください。第三者 HRIR は同梱しません。';

  @override
  String spatialHrtfLoaded(String name, int count, int taps) {
    return '$name · $count 方向 · $taps taps';
  }

  @override
  String get spatialHrtfLocalOnly =>
      'HRIR のインポートはローカルエンジンモードのみ対応です（System APO はローカルエンジンに切り替えてください）';

  @override
  String spatialHrtfShapeError(String detail) {
    return 'HRIR データの形状が一致しないため拒否しました: $detail';
  }

  @override
  String get hrtfErrDirMissing => 'フォルダーが存在しません';

  @override
  String get hrtfErrManifestMissing => 'manifest.json がありません';

  @override
  String hrtfErrManifestReadFailed(String detail) {
    return 'manifest.json の読み込みに失敗しました: $detail';
  }

  @override
  String hrtfErrManifestTooLarge(String size, String max) {
    return 'manifest.json が大きすぎます（$size B > $max B）';
  }

  @override
  String get hrtfErrManifestNotObject => 'manifest.json はオブジェクトである必要があります';

  @override
  String hrtfErrManifestParseFailed(String detail) {
    return 'manifest.json の解析に失敗しました: $detail';
  }

  @override
  String get hrtfErrVersionUnsupported => 'manifest.version は 1 である必要があります';

  @override
  String get hrtfErrDirectionsEmpty => 'directions は空にできません';

  @override
  String hrtfErrDirectionsTooMany(String count, String max) {
    return '方向数 $count が上限 $max を超えています';
  }

  @override
  String hrtfErrDirectionNotObject(String index) {
    return 'directions[$index] はオブジェクトではありません';
  }

  @override
  String hrtfErrDirectionAngleType(String index) {
    return 'directions[$index].az/el は数値である必要があります';
  }

  @override
  String hrtfErrDirectionAngleRange(String index) {
    return 'directions[$index] の角度が範囲外です';
  }

  @override
  String hrtfErrDirectionFileChannels(String index, String channels) {
    return 'directions[$index].file はステレオ WAV（L/R）である必要があります（現在 ${channels}ch）';
  }

  @override
  String hrtfErrDirectionPairMissing(String index) {
    return 'directions[$index] には file または left+right が必要です';
  }

  @override
  String hrtfErrDirectionPairRateMismatch(String index) {
    return 'directions[$index] の L/R サンプルレートが一致しません';
  }

  @override
  String hrtfErrSampleRateMismatch(String a, String b) {
    return '各方向の WAV のサンプルレートは一致する必要があります（$a vs $b）';
  }

  @override
  String get hrtfErrTapsInvalid => 'taps が不正です';

  @override
  String hrtfErrTapsTooLarge(String max) {
    return 'taps は $max 以下である必要があります';
  }

  @override
  String get hrtfErrFileTooShort => 'HRIR ファイルが短すぎます';

  @override
  String get hrtfErrFileMagicMismatch => 'HRIR ファイルのマジックが一致しません';

  @override
  String get hrtfErrFileVersionUnsupported => 'HRIR ファイルのバージョンは未対応です';

  @override
  String get hrtfErrFileDirectionsInvalid => 'HRIR の方向数が不正です';

  @override
  String get hrtfErrFileTapsInvalid => 'HRIR の taps が不正です';

  @override
  String get hrtfErrFileTruncated => 'HRIR ファイルのデータが不完全です';

  @override
  String get hrtfErrFileTooLarge => 'HRIR ファイルが大きすぎます';

  @override
  String get hrtfErrFileSampleRateInvalid => 'HRIR のサンプルレートが不正です';

  @override
  String get hrtfErrFileNonFinite => 'HRIR ファイルに非有限値が含まれています';

  @override
  String get hrtfErrFileAngleRange => 'HRIR の方向角度が範囲外です';

  @override
  String hrtfErrPathOutsidePackage(String path) {
    return 'ファイルパスは HRIR パッケージ内である必要があります: $path';
  }

  @override
  String hrtfErrPathEscapesDir(String path) {
    return 'ファイルパスが HRIR フォルダー外を指しています: $path';
  }

  @override
  String hrtfErrWavMissing(String path) {
    return 'WAV が見つかりません: $path';
  }

  @override
  String hrtfErrWavUnreadable(String path, String detail) {
    return 'WAV にアクセスできません: $path ($detail)';
  }

  @override
  String hrtfErrWavTooLarge(String size, String max, String path) {
    return 'WAV が大きすぎます（${size}B > ${max}B）: $path';
  }

  @override
  String hrtfErrWavTooShort(String path) {
    return 'WAV が短すぎます: $path';
  }

  @override
  String hrtfErrNotWav(String path) {
    return 'WAV ファイルではありません: $path';
  }

  @override
  String hrtfErrWavMissingChunks(String path) {
    return 'WAV に fmt/data チャンクがありません: $path';
  }

  @override
  String hrtfErrWavChannelsUnsupported(String path) {
    return 'モノラル/ステレオ WAV のみ対応しています: $path';
  }

  @override
  String hrtfErrWavFormatUnsupported(String path) {
    return 'PCM/float WAV のみ対応しています: $path';
  }

  @override
  String hrtfErrWavSampleRateInvalid(String rate, String path) {
    return 'WAV のサンプルレートが不正です（$rate、8000–192000 が必要）: $path';
  }

  @override
  String get hrtfErrWavBitDepthInvalid => 'WAV のビット深度が不正です';

  @override
  String hrtfErrWavNoFrames(String path) {
    return 'WAV に完全なサンプルフレームがありません: $path';
  }

  @override
  String hrtfErrWavNonFinite(String path) {
    return 'WAV に非有限のサンプル（NaN/Inf）が含まれています: $path';
  }

  @override
  String get hrtfErrFloatWavBitsUnsupported => 'float WAV は 32/64 ビットのみ対応しています';

  @override
  String hrtfErrPcmBitsUnsupported(String bits) {
    return '$bits ビット PCM は未対応です';
  }

  @override
  String get hrtfErrImportTimeout => 'HRIR のインポートがタイムアウトしました：エンジンから応答がありません';

  @override
  String hrtfErrSaveFailed(String detail) {
    return 'HRIR プロファイルの保存に失敗しました: $detail';
  }

  @override
  String hrtfErrRestoreFailed(String detail) {
    return 'HRIR プロファイルの復元に失敗しました: $detail';
  }

  @override
  String hrtfErrDeleteFailed(String detail) {
    return 'HRIR プロファイルファイルの削除に失敗しました（再起動後に復元される可能性があります）: $detail';
  }

  @override
  String get spatialHrtfError => 'HRIR エラー';

  @override
  String get spatialHrtfUse => 'インポート HRIR を使用';

  @override
  String get spatialHrtfUseInfo =>
      'インポートした HRIR でパラメトリック HRTF を置換します。profile がない場合は自動フォールバックします。';

  @override
  String get src51Fold => 'ミックスダウン';

  @override
  String get src51Pass => 'パススルー';

  @override
  String get src51Hint =>
      'マルチチャンネルファイル：ミックスダウンはエンジン処理、パススルーはバイパス。機器ch不足時は自動でフォールバック';

  @override
  String get bassmonoFreq => '低域モノラル周波数';

  @override
  String get stArbmag => '任意応答EQ';

  @override
  String get stScript => 'スクリプト';

  @override
  String get chainTitle => '処理チェーン';

  @override
  String get chainOrderTitle => '順序と状態';

  @override
  String get chainOrderHint =>
      'ドラッグで処理順を調整（上から下へ）。変更後は「適用」をタップ。各ノードは独立してバイパス/有効化可能。右側にノード別ライブステレオメーター。';

  @override
  String get chainOrderMcHint =>
      '離散マルチチャンネルモードでは処理順がエンジンで固定されます。ノードのバイパス/有効化とライブメーターは利用できます。';

  @override
  String get chainReset => 'デフォルトに戻す';

  @override
  String get chainReserved => '予約済み';

  @override
  String get chainGrpInput => '入力整形';

  @override
  String get chainGrpTone => '音色・ダイナミクス';

  @override
  String get chainGrpEqScript => 'EQ・スクリプト';

  @override
  String get chainGrpSound => '音場';

  @override
  String get chainGrpSpatial => '空間';

  @override
  String get chainGrpOut => '出力段';

  @override
  String get lpManual => 'マニュアル';

  @override
  String get exciterMode => 'モード';

  @override
  String get exciterModeTooltip => '非線形伝達関数により高域倍音を生成し、高域減衰を補償して空気感と透明感を復元します。';

  @override
  String get exciterAmountInfo => '生成された高域倍音と原音の混合比率を制御します。適度な設定で音の艶やかさが向上します。';

  @override
  String get eqModeLabel => 'モード';

  @override
  String get eqModeTooltip =>
      'バンド数モード切替。キャンバス上でドラッグしてゲイン調整、ダブルクリックで0dBにリセット、右側でQ値を調節します。';

  @override
  String get haasSideTooltip =>
      'ハース効果サラウンド：片側チャンネルを0〜25ms遅延させ、両耳時間差により自然な立体サラウンド音場を生成します。';

  @override
  String get inputGate => '入力ゲート';

  @override
  String get inputGain => '全体入力ゲイン';

  @override
  String get channelBalanceHint => '各チャンネルの独立音量制御。最終音量 = 全体入力ゲイン × 各チャンネルバランス。';

  @override
  String get channelLeft => '左チャンネル (L)';

  @override
  String get channelRight => '右チャンネル (R)';

  @override
  String get inputStageIn => 'DSP入力';

  @override
  String get inputStageOut => 'DSP出力';

  @override
  String get inputMeterIn => '入力';

  @override
  String get inputMeterOut => '出力';

  @override
  String get chainStagePreDsp => 'DSP 前';

  @override
  String get chainStagePreVendor => 'DSPメインチェーン前';

  @override
  String get chainStagePostVendor => 'DSPメインチェーン後';

  @override
  String get chainStagePostReverb => 'リバーブ後';

  @override
  String get chainStagePostLimiter => 'リミッター後';

  @override
  String chainSlotActive(int n, String name, String fmt) {
    return 'スロット$n：$name（$fmt）';
  }

  @override
  String chainSlotEmpty(int n) {
    return 'スロット$n：未マウント';
  }

  @override
  String get chainSlotBypassed => 'バイパス中（スルー）';

  @override
  String get chainSlotProcessing => '処理中';

  @override
  String get chainSlotRemoteFailed => 'プラグインホスト切断（バイパス中）';

  @override
  String get chainPdcLabel => 'レイテンシ補正 (PDC)';

  @override
  String get chainPdcBridgeUnsupported =>
      'ブリッジ/APO モードでは PDC 同期は利用できません（インプロセスチェーンのみ）';

  @override
  String chainSlotStatusLine(String a, int b) {
    return '状態：$a • 遅延：$bサンプル';
  }

  @override
  String get chainSlotHint => '「プラグイン」ページでエフェクトを選んで本スロットにロード';

  @override
  String get chainOpenGui => 'ネイティブUIを開く (GUI)';

  @override
  String get chainBypassed => 'バイパス中';

  @override
  String lpChars(int n) {
    return '$n文字';
  }

  @override
  String get lpReady => 'OK';

  @override
  String lpIssues(int n) {
    return '$n';
  }

  @override
  String lpIssueAt(int line, String msg) {
    return '$line行目：$msg';
  }

  @override
  String get lpAddDir => '外部フォルダを追加';

  @override
  String get convIrTitle => 'インパルス応答 (IR)';

  @override
  String convFramesLine(int frames, String dur, int ch, String peak, int rate) {
    return '$framesフレーム · $dur · ${ch}ch · ピーク$peak dBFS · ソース${rate}Hz';
  }

  @override
  String get ddcFilterTitle => 'VDCフィルター';

  @override
  String get stBand0 => '低域';

  @override
  String get stBand1 => '低中域';

  @override
  String get stBand2 => '中域';

  @override
  String get stBand3 => '高中域';

  @override
  String get stBand4 => '高域';

  @override
  String get stBandHint => '帯域別微調整：各帯域の拡がり量は上のマスター拡張スライダーと連動して拡大縮小されます';

  @override
  String get presetFactoryTitle => '工場出荷時チューニングプリセット';

  @override
  String get presetUserTitle => 'マイカスタムプリセット';

  @override
  String get presetUserEmpty => 'カスタムプリセットはまだありません — 調整後に下で保存';

  @override
  String presetLoadedFactory(String name) {
    return '工場プリセットを読み込みました: $name';
  }

  @override
  String presetLoadedUser(String name) {
    return 'カスタムプリセットを読み込みました: $name';
  }

  @override
  String get presetSaveHint => 'プリセット名を入力して現在の状態を保存';

  @override
  String get sliderResetTip => 'クリックでデフォルトにリセット';

  @override
  String get plugAddDirTitle => 'プラグイン検索フォルダを追加';

  @override
  String get plugAddDirPrompt => '64ビットVST3 / CLAPエフェクトを含むフォルダのフルパスを入力または貼り付け：';

  @override
  String get plugAddScan => '追加してスキャン';

  @override
  String get plugTitle => 'プラグインセンター';

  @override
  String get plugUnsupported => 'このプラットフォームではプラグインは利用できません';

  @override
  String get plugLibTitle => 'サードパーティエフェクトライブラリ';

  @override
  String get plugDeepScan => 'ディープスキャン';

  @override
  String get plugScan => 'スキャン';

  @override
  String get plugScanning => 'スキャン中…';

  @override
  String get plugScanPreparing => 'プラグインフォルダを列挙中…';

  @override
  String plugScanProgressCount(int done, int total, int found) {
    return 'スキャン済み $done/$total · $found 件見つかりました';
  }

  @override
  String get plugScanNoVerify => 'クイックスキャンはプラグインを読み込みません：メタデータのみ、マウント時に検証';

  @override
  String get plugOpenFolder => '標準VST3フォルダを開く';

  @override
  String get plugSearchHint => 'プラグイン名・ベンダー・パスを検索…';

  @override
  String plugSlot(int n) {
    return 'スロット$n (Slot $n)';
  }

  @override
  String get plugBypassed => 'バイパス中';

  @override
  String get plugCustomTitle => 'プラグインスキャンフォルダ';

  @override
  String get plugCustomHint =>
      'スキャンするフォルダにチェックを入れます（標準フォルダは自動登録済み、内蔵フォルダは削除不可）。チェックしたフォルダとそのサブフォルダのみ走査します。';

  @override
  String get plugCustomAdd => 'フォルダを追加';

  @override
  String get plugCustomEmpty => 'スキャンフォルダが空です。「フォルダを追加」からプラグインの場所を選択してください。';

  @override
  String plugMountTitle(int n) {
    return 'マウント状態（スロット$n）';
  }

  @override
  String plugMountEmpty(int n) {
    return 'スロット$nにサードパーティプラグインがありません';
  }

  @override
  String get plugMountEmptyHint =>
      '下のライブラリからインストール済み VST3 / CLAP / VST2 を選んでロード';

  @override
  String plugMountedTitleNamed(int n, String name) {
    return '現在マウント中のプラグイン（スロット$n）：$name';
  }

  @override
  String plugEditorTitleNamed(int n, String name) {
    return '$name（スロット$n）';
  }

  @override
  String get plugApoEditHint => 'APO モードではエディタの変更は閉じたときに反映されます。今すぐ反映するには：';

  @override
  String get plugApplyNow => '今すぐ適用';

  @override
  String get plugAutoApply => '自動適用';

  @override
  String get plugRestoreOpen => '開いた時点に戻す';

  @override
  String get plugOpenGuiBtn => 'UIを開く (GUI)';

  @override
  String get plugRouteBypassed => 'バイパス';

  @override
  String get abSlotA => 'プリセットA';

  @override
  String get abSlotB => 'プリセットB';

  @override
  String get abAutoSave => '自動保存';

  @override
  String abInheritFrom(String src) {
    return '$src から継承';
  }

  @override
  String get abReset => 'リセット（このプリセットを消去、ソースはそのまま）';

  @override
  String get abResetDone => 'プリセットをリセットしました';

  @override
  String get plugRouteLocked => 'ロック中';

  @override
  String get plugChStereoOnly => 'VBモードでは各バスのステレオ（L/R）のみプラグインチェーンへ';

  @override
  String get plugLoading => 'ロード中…';

  @override
  String get vbRouteLoading => '読み込み中・スルー';

  @override
  String get vbRouteReleasing => '解放中・スルー';

  @override
  String get vbRouteFailed => '失敗・スルー';

  @override
  String get vbRouteNotApplied => '未反映・スルー';

  @override
  String get plugUnloading => 'アンロード中…';

  @override
  String get plugUnloadFromSlot => 'このスロットからアンロード';

  @override
  String plugLoadToSlot(int n) {
    return 'スロット$nへロード';
  }

  @override
  String get plugLatencyLabel => '実測オーディオ遅延';

  @override
  String get plugStageLabel => 'シグナルチェーン挿入ステージ：';

  @override
  String get plugFilterAll => 'すべて';

  @override
  String get plugNoPlugins => 'サードパーティプラグインが検出されません';

  @override
  String get plugNoPluginsHint =>
      'システムVST3 / CLAPパスに配置済みか確認し、上のカスタムフォルダ追加後に再スキャン';

  @override
  String get plugNoMatch => '検索・フィルター条件に合うプラグインがありません';

  @override
  String get plugIncompatibleBadge => '32ビット非対応';

  @override
  String get plugIncompatibleHint =>
      'このプラグインは32ビット版です。AuraDSPは64ビットホストのため読み込めません。64ビット版をインストールしてください。';

  @override
  String plugPlatformIncompatibleBadge(String platform) {
    return '$platform版は非対応';
  }

  @override
  String plugPlatformIncompatibleHint(String platform, String host) {
    return 'このプラグインは$platform用のバイナリです。現在の$host版では読み込めません。';
  }

  @override
  String get plugUnreadableBadge => '読み込み不可';

  @override
  String get plugUnreadableHint => 'バイナリ形式を認識できないか、ファイルが破損しています。';

  @override
  String plugBundleContains(int count) {
    return '$count個';
  }

  @override
  String plugSlotActive(int n) {
    return 'スロット$n動作中';
  }

  @override
  String plugSlotBypassed(int n) {
    return 'スロット $n バイパス';
  }

  @override
  String get plugUnknownVendor => '不明なベンダー';

  @override
  String get plugThirdParty => 'サードパーティプラグイン';

  @override
  String plugSlotPluginLine(String name, String stage) {
    return '$name • [$stage]';
  }

  @override
  String get plugSlotNoFx => 'エフェクト未マウント';

  @override
  String get chainActive => '有効中';

  @override
  String get plugPartialBypass => '部分バイパス';

  @override
  String get chainBypass => 'バイパス';

  @override
  String get plugActive => '有効';

  @override
  String get lpSaveFailed => '保存に失敗しました（不正な名前または書き込み不可）';

  @override
  String get lpFileImportFailed => 'スクリプトの読み込みに失敗しました（ファイルが読めないか無効なテキストです）';

  @override
  String get gateStateOpen => '開';

  @override
  String get gateStateHold => '保持';

  @override
  String get gateStateClosed => '閉';

  @override
  String get chainVstTitle => 'サードパーティVST / CLAPプラグインスロットとステージ順序';

  @override
  String get chainVstHint => '複数スロットを並行マウント。下で各プラグインの挿入ステージと順序を個別設定。';

  @override
  String get compTitle => 'ダイナミックコンプレッサー';

  @override
  String get compHint =>
      '突発的な大音量を抑え、微弱な音のディテールを持ち上げて音圧を均一化します。右側のメーターはリアルタイムのゲインリダクション（GR）を表示します。';

  @override
  String get compExpert => 'Expert / エンジン解析';

  @override
  String get compQuickHint =>
      'Threshold は圧縮開始点、Ratio は圧縮の強さ、Attack/Release は圧縮の立ち上がりと回復の速さを決めます。';

  @override
  String get compGranularity => '粒度';

  @override
  String get compGranularityVeryLow => '超低';

  @override
  String get compGranularityLow => '低';

  @override
  String get compGranularityMedium => '中';

  @override
  String get compGranularityHigh => '高';

  @override
  String get compGranularityVeryHigh => '超高';

  @override
  String get compGranularityCoarse => '低負荷';

  @override
  String get compGranularityNormal => '標準 (バランス)';

  @override
  String get compGranularityFine => '高精細 (マルチバンド)';

  @override
  String get compGranularityUltraFine => '超高精細 (狭帯域)';

  @override
  String get compGranularityMaximum => '最高精度 (最狭帯域)';

  @override
  String get compTfresolution => '時間周波数分解能';

  @override
  String get compTfresZeroLatencyShort => 'ゼロレイテンシ';

  @override
  String get compTfresTransientShort => '過渡応答';

  @override
  String get compTfresBalancedShort => 'バランス';

  @override
  String get compTfresFineShort => '高周波数分解能';

  @override
  String get compTfresTransient => '過渡応答';

  @override
  String get compTfresBalanced => 'バランス';

  @override
  String get compTfresFine => '高周波';

  @override
  String get compTfresZeroLatency => 'ゼロレイテンシ (全サンプルレート)';

  @override
  String get compMultibandFineTune => 'バンド重み（スペクトル圧縮）';

  @override
  String compBandEffectiveRange(
    String minRatio,
    String maxRatio,
    String ratio,
  ) {
    return '各バンドの実効レシオ $minRatio:1 – $maxRatio:1（全体 $ratio:1 × 各バンド重み）';
  }

  @override
  String get compFreeFrequency => '周波数を自由調整';

  @override
  String get compResetFrequencies => '周波数をリセット';

  @override
  String get compTransferIllustrative =>
      '伝達曲線は概念図 · GR はエンジン実測（選択チャンネル最大）· 入力ボールは FL/FR レベル';

  @override
  String get compModePairBadge => 'ペアモード';

  @override
  String get compModePairHint =>
      'CPUとメモリを節約するため、チャンネルペア単位でコンプレッサースロットを割り当てます。ペア全体は検出器を共有し、片方のみの場合は選択したチャンネルを単独で処理します（隣接チャンネルとは連動しません）。';

  @override
  String get compModeSemiSelectedWarning => '片側のみ選択：選択したチャンネルはペア連動なしで単独圧縮されます';

  @override
  String get autoGainCompensation => '自動ゲイン補正';

  @override
  String get autoGainCompensationTooltip =>
      '音量増加に応じて出力レベルを動的に調整し、クリッピングを防止します。';

  @override
  String get outputGainGate => '出力ゲインゲート';

  @override
  String get outputGainGateTooltip => 'このエフェクトの出力レベルを微調整 (-12.0 ~ +6.0 dB)。';

  @override
  String get arbmagSubtitle =>
      '8192点因果的最小位相FIR畳み込みエンジンに基づき、AutoEq GraphicEQ曲線や任意の周波数応答曲線を適用して音響特性を高精度に補正します。';

  @override
  String get arbmagPresetFlat => 'フラット';

  @override
  String get arbmagPresetHarman => 'Harman カーブ';

  @override
  String get arbmagPresetDiffuse => '拡散音場';

  @override
  String get arbmagImport => 'インポート';

  @override
  String get arbmagPaste => '貼り付け';

  @override
  String get arbmagClear => '曲線をクリア';

  @override
  String get arbmagEmptyHint =>
      '曲線が読み込まれていません。上のプリセットを選択するか、AutoEqファイルをインポートまたはコードを貼り付けてください。';

  @override
  String get arbmagEditor => 'GraphicEQ コードエディタ';

  @override
  String get arbmagApply => '適用';

  @override
  String get crossfeedTitle => 'クロスフィード';

  @override
  String get crossfeedMode => 'モード';

  @override
  String get crossfeedDesc => 'ヘッドホン特有の頭内定位感を緩和し、長時間のリスニング疲労を軽減';

  @override
  String get crossfeedModeDefault => 'デフォルト標準';

  @override
  String get crossfeedModeChuMoy => 'Chu Moy クラシック';

  @override
  String get crossfeedModeJanMeier => 'Jan Meier 拡張';

  @override
  String get crossfeedModeCustom => 'カスタム';

  @override
  String get crossfeedCutoff => 'カットオフ周波数';

  @override
  String get crossfeedFeed => 'クロスフィード量';

  @override
  String get fxCatFront => '前段整形';

  @override
  String get fxCatCore => 'コア処理';

  @override
  String get channelCenter => 'センター (C)';

  @override
  String get channelLfe => '低域効果 (LFE)';

  @override
  String get channelSurroundLeft => '左サラウンド (SL)';

  @override
  String get channelSurroundRight => '右サラウンド (SR)';

  @override
  String get channelBackLeft => '左後サラウンド (BL)';

  @override
  String get channelBackRight => '右後サラウンド (BR)';

  @override
  String inputChannelsCount(int n) {
    return '$n チャンネル';
  }

  @override
  String inputBalanceTuned(int n) {
    return '$n ch 微調整済み';
  }

  @override
  String get inputBalanceDefault => '100% デフォルトバランス';

  @override
  String get eqPresetElectronic => 'エレクトロニック (EDM)';

  @override
  String get eqPresetHiphop => 'ヒップホップ';

  @override
  String get eqPresetAcoustic => 'アコースティック';

  @override
  String get eqPresetMetal => 'メタル';

  @override
  String get eqPresetPodcast => 'ポッドキャスト';

  @override
  String get convIrPrompt => 'インパルス応答 (IR) ファイルのパスを入力または選択してください：';

  @override
  String get convLoadIr => 'IR を読み込む';

  @override
  String get ddcVdcPrompt => 'VDC 空間補正ファイルのパスを入力または選択してください：';

  @override
  String get ddcLoadVdc => 'VDC を読み込む';

  @override
  String get arbmagPrompt => 'AutoEq / GraphicEQ 曲線ファイルのパスを入力または選択してください：';

  @override
  String get testAudioWavPrompt => 'テストオーディオ (WAV) ファイルのパスを入力または選択してください：';

  @override
  String get testAudioMp3Prompt => 'MP3 オーディオファイルのパスを入力または選択してください：';

  @override
  String get testAudioAnyPrompt => 'テスト音源 (WAV/MP3) のパスを入力または選択してください：';

  @override
  String get testAudioLoad => 'オーディオを読み込む';

  @override
  String get pathPickerConfirm => '確認';

  @override
  String get pathPickerBrowse => '参照...';

  @override
  String get pathPickerClear => 'クリア';

  @override
  String get pathPickerSelectDir => 'このディレクトリを選択';

  @override
  String get pathPickerErrEmpty => 'パスを入力してください';

  @override
  String get pathPickerErrDirNotExist => '指定されたディレクトリが存在しないか、アクセス権がありません';

  @override
  String get pathPickerErrFileNotExist => '指定されたファイルが存在しないか、アクセス権がありません';

  @override
  String pathPickerErrFormat(String exts) {
    return 'サポートされていないファイル形式です (対応: $exts)';
  }

  @override
  String pathPickerSupported(String exts) {
    return '対応形式: $exts';
  }

  @override
  String get errEngineClosed => 'エンジン未起動';

  @override
  String get errEngineBusy => 'エンジンビジー、後ほど再試行';

  @override
  String get errInvalidLength => '長さが無効';

  @override
  String get errInvalidEncoding => 'エンコーディングが無効';

  @override
  String get errInvalidPath => 'パスが無効';

  @override
  String get errBufferTooSmall => 'バッファ空間不足';

  @override
  String get errFileTooSmall => 'ファイルが小さすぎます';

  @override
  String get errFileTooLarge => 'ファイルサイズが上限を超えています';

  @override
  String get errOutOfRange => '値が許容範囲外です';

  @override
  String get errOutOfMemory => 'メモリ不足';

  @override
  String get errParseFailed => 'コンテンツの解析に失敗';

  @override
  String get errIoFailed => 'ファイル読み書きに失敗';

  @override
  String get errRejected => 'エンジンにより値が拒否されました';

  @override
  String get errUnsupported => '非サポートの操作';

  @override
  String get errReadOnly => 'このパラメータは読み取り専用です';

  @override
  String get errInternal => 'エンジン内部エラー';

  @override
  String get errHostUnavailable => 'ホストが利用できません';

  @override
  String get lpConsole => 'コンソール';

  @override
  String get lpConfirmDiscardTitle => '変更を破棄しますか？';

  @override
  String get lpConfirmDiscardBody =>
      '現在のスクリプトには未保存の変更があります。新しいスクリプトを読み込むと現在の変更は失われます。続行しますか？';

  @override
  String get lpConfirmDiscardAction => '破棄して読み込む';

  @override
  String get lpConsoleClear => '出力をクリア';

  @override
  String get lpExpandEditor => '全画面編集';

  @override
  String get lpCollapseEditor => '折りたたむ';

  @override
  String get lpUncompiled => '未コンパイル';

  @override
  String get lpRunningOldCode => '前回のコードを実行中';

  @override
  String get lpCompileSuccess => 'コンパイル成功';

  @override
  String get lpCompilingScript => 'スクリプトをコンパイル中…';

  @override
  String get lpEyebrowDsp => 'プログラマブル DSP';

  @override
  String get lpTitleEditor => 'EEL2 エディタ';

  @override
  String get lpTargetStereo => 'ステレオスクリプト';

  @override
  String get lpTargetMultichannel => 'マルチチャンネルスクリプト';

  @override
  String get lpMcApoUnsupported => 'System APO モードではマルチチャンネルスクリプトは使用できません';

  @override
  String get lpMcHint =>
      'マルチチャンネルモード（チャンネル数 > 2）で動作し、全 8 チャンネル spl0..spl7 を読み書きできます';

  @override
  String get lpBtnApplied => '適用中';

  @override
  String get lpBtnUnapplied => '適用';

  @override
  String get lpBtnCompile => 'コンパイル';

  @override
  String get lpTooltipCompileFirst => 'コードが変更されました。適用前にコンパイルしてください';

  @override
  String get lpMenuFile => 'ファイル';

  @override
  String get lpMenuMore => 'その他';

  @override
  String get lpFileNewBlank => '新規空白スクリプト';

  @override
  String get lpFileNewFromTemplate => 'テンプレートから新規作成...';

  @override
  String get lpFileImportApo => 'Equalizer APO プリセットのインポート...';

  @override
  String get lpFileImportEel => 'EEL スクリプトのインポート...';

  @override
  String get lpFileSaveAs => '名前を付けて保存...';

  @override
  String get lpFileSaveAsPrompt => '保存先のパスとファイル名を入力してください：';

  @override
  String get lpFileOverwriteConfirmTitle => 'ファイルが既に存在します';

  @override
  String lpFileOverwriteConfirmBody(String name) {
    return 'ファイル「$name」は既に存在します。上書きしますか？';
  }

  @override
  String get lpFileOverwriteConfirmAction => '上書き';

  @override
  String get lpMenuEdit => '編集';

  @override
  String get lpEditFindReplace => '検索と置換';

  @override
  String get lpEditToggleOutline => 'コードアウトライン';

  @override
  String get lpEditFormat => 'コード整形';

  @override
  String get lpEditScrollToTop => '先頭へ移動';

  @override
  String get lpBtnLibrary => 'スクリプトライブラリ';

  @override
  String get lpLibDialogTitle => 'EEL2 スクリプトライブラリ';

  @override
  String get lpLibOpenInExplorer => 'ファイルマネージャーで開く';

  @override
  String get lpLibDirInvalid => 'ディレクトリが存在しないか無効です';

  @override
  String get lpLibSaveCurrent => '現在を保存';

  @override
  String get lpSlidersCollapse => 'パネルを折りたたむ';

  @override
  String get lpSlidersExpand => 'パネルを展開';

  @override
  String get lpTabScriptSliders => 'スクリプトパラメータ';

  @override
  String get lpTabInputChannels => '入力チャンネル';

  @override
  String get lpTabOutputChannels => '出力チャンネル';

  @override
  String get lpInputTrimHint => '8チャンネル統一アーキテクチャの入力トリムとマスターゲイン';

  @override
  String get lpOutputGainHint => '8チャンネル後段独立出力ゲイン調整 (-15dB ~ +15dB)';

  @override
  String get lpResetAll => 'すべてリセット';

  @override
  String get lpInputMasterGain => 'マスター入力ゲイン';

  @override
  String get lpOutputMasterGain => 'マスター出力ゲイン';

  @override
  String get lpNoScriptSliders => 'スクリプト内に調整可能な変数が宣言されていません';

  @override
  String get lpTooltipUnapplyToCompile => '適用中はコンパイルできません。先に適用を解除してください';

  @override
  String get lpLibSystemInitial => '<システム既定>';

  @override
  String get lpLibDirs => 'スクリプトディレクトリ';

  @override
  String get lpLibScriptList => 'スクリプト一覧';

  @override
  String lpApoParseError(int line, String error) {
    return '$line 行目の構文エラー: $error';
  }

  @override
  String get lpApoNoFiltersPreampOnly => 'プリアンプのみモード (フィルタなし)';

  @override
  String get lpApoUnsupportedDirectiveTitle => 'サポートされていない命令を検出しました';

  @override
  String get lpApoUnsupportedDirectiveHint =>
      'Device: / Include: / Copy の修飾詞はここでは評価できません。処理方法を選択してください：';

  @override
  String get lpApoPolicyDropAfter => '以降の内容を破棄';

  @override
  String get lpApoPolicyDropScope => 'スコープの内容を破棄';

  @override
  String get lpApoPolicyIgnore => '修飾詞を無視して取り込み続ける';

  @override
  String get lpApoPolicyDropAfterHint => '最初の未対応命令からファイル末尾までを取り込みません';

  @override
  String get lpApoPolicyDropScopeHint =>
      'その命令のスコープ内の内容だけを取り込みません（Device スコープは全体を破棄、Include/Copy はその行だけをスキップし後続は通常どおり取り込みます）';

  @override
  String get lpApoClearConfirmTitle => '入力をクリアしますか？';

  @override
  String get lpApoClearConfirmBody => '現在の入力内容がクリアされます。元に戻せません。';

  @override
  String get lpApoReplaceConfirmBody => '現在の入力内容が選択したファイルで置き換えられます。元に戻せません。';

  @override
  String get lpApoPolicyIgnoreHint => '修飾詞を無視し、後続の行は通常どおり取り込みます';

  @override
  String lpApoDroppedSummary(String range) {
    return '$range 行目をスキップします';
  }

  @override
  String get lpApoTargetMultichannel => 'マルチチャネルスクリプト (liveprog.mc)';

  @override
  String get lpApoTargetStereo => 'ステレオスクリプト';

  @override
  String get lpApoMultichannelDetectedHint =>
      'マルチチャネル設定を検出しました — マルチチャネルスクリプトを生成します';

  @override
  String lpApoOutOfRangeNotice(int count, String lines) {
    return '値が範囲外で $count 行を却下しました（$lines 行目）';
  }

  @override
  String get lpApoMcUnsupported => '現在のモードではマルチチャネルスクリプトを使用できないため、この設定は取り込めません';

  @override
  String get lpApoInputTooLarge =>
      '入力が大きすぎます：テキストがインポート上限を超えたため解析していません。内容を減らすかプリセットを分割してください。';

  @override
  String get lpApoNoFiltersUnsupported =>
      'フィルターがインポートされていません：この設定には未対応のディレクティブしか含まれていないため、適用できる内容がありません。';

  @override
  String get plugScanDirsSelectAll => 'すべて選択';

  @override
  String get plugScanDirsClear => 'すべてのチェックを外す';

  @override
  String plugScanDirsEnabledCount(int enabled, int total) {
    return '$enabled/$total 件有効';
  }

  @override
  String get plugScanDirsBuiltin => '内蔵';

  @override
  String get plugScanDirInvalid => 'フォルダが存在しないか、無効になっています';

  @override
  String get plugScanDirsBuiltinHint => 'アプリ同梱のフォルダー。自動作成され、削除できません';

  @override
  String get plugScanDirsRemove => 'この項目を削除';

  @override
  String get plugFormatSoon => 'この形式のスキャンとホスト機能は今後のバージョンで対応予定です';

  @override
  String get pluginProbeTimeoutTitle => 'プラグインの事前チェックがタイムアウト';

  @override
  String get pluginProbeTimeoutBody =>
      'このプラグインは 3 秒以内に応答せず、初期化で固まっている可能性があります。それでも読み込みを試しますか？（共有プラグインホストが応答しなくなり、そのホスト上の他のプラグインがバイパスされる可能性があります）';

  @override
  String get pluginProbeTimeoutRetry => 'それでも試す';

  @override
  String get liveprogFontReset => 'クリックで既定値に戻す';

  @override
  String get presetDeleteTitle => 'プリセットを削除';

  @override
  String get presetDeleteBody => 'このプリセットを削除しますか？元に戻せません。';

  @override
  String get presetDeleteAction => '削除';

  @override
  String presetOverwritten(String name) {
    return '同名のプリセット「$name」を上書きしました';
  }

  @override
  String presetSavedAs(Object name) {
    return '「$name」として保存しました（工場プリセットと同名のため自動改名）';
  }

  @override
  String presetPartialApplied(Object name) {
    return 'プリセット「$name」は一部のみ適用されました：現在のモードで未対応のエフェクトは変更されていません';
  }

  @override
  String get plug32BitBadge => '32bit';

  @override
  String get plug32BitHint => '32ビットプラグイン（対応）';

  @override
  String get ambient => 'アンビエント背景';

  @override
  String get ambientLabel => 'スペクトルのグロー';

  @override
  String get ambientHint =>
      'ホームとビジュアライザー背景で音楽に反応するグロー。オフにすると描画を完全に停止し GPU を節約します';

  @override
  String get apoEndpointSelectedTag => '選択中';

  @override
  String apoChannelsActual(String mode, String fill) {
    return 'エンジン実効：$mode · $fill';
  }

  @override
  String get apoChannelsGlobal =>
      'System APO モードでもこの全体設定がすべての接続先エンドポイントに適用されます';

  @override
  String get apoFillFill => '填充';

  @override
  String get apoFillGated => 'ゲート';

  @override
  String get asioChainDisabledNotice => 'ASIO チェーンは無効です（処理停止中、無音）';

  @override
  String get asioRenderFollowDefault => 'システム既定に従う';

  @override
  String get asioSinkActual => '実際に有効な出力先';

  @override
  String get asioSinkDefaultTag => 'システム既定';

  @override
  String get milkdropLibraryTitle => 'MilkDrop プリセット';

  @override
  String get milkdropAddDirectory => 'フォルダーを追加';

  @override
  String get milkdropClose => '閉じる';

  @override
  String get milkdropEmptyLibrary => '利用できるプリセットフォルダーがありません';

  @override
  String get milkdropBuiltinRoot => '内蔵';

  @override
  String get milkdropFolderColumn => 'フォルダ';

  @override
  String get milkdropEmptyColumn => '空';

  @override
  String get milkdropPresetLibrary => 'プリセットライブラリ';

  @override
  String get milkdropAddPresetDirectory => 'MilkDrop プリセットフォルダを追加';

  @override
  String get milkdropPathRejected => 'MilkDrop プリセットのパスは信頼できないため適用されませんでした';

  @override
  String get androidModeRoot => 'Root';

  @override
  String get androidModeRootless => 'Rootless';

  @override
  String get androidModePlain => '通常独占';

  @override
  String get androidModeShizukuShort => 'Shizuku';

  @override
  String get androidModeClassic => 'クラシック';

  @override
  String get androidModeEnhanced => '拡張';

  @override
  String get androidModeSystemFx => 'システム全域';

  @override
  String get androidModeSystemFxDesc => 'キャプチャなし・重複なし・内蔵エフェクト';

  @override
  String get androidModeSystemFxHint =>
      'システムの DynamicsProcessing でグローバル出力をその場で処理します。EQ/低音/コンプ/リミッターの近似のみ有効で、他のエフェクトは適用されません。Poweramp EQ や Wavelet など同じ方式のアプリとは併用できません。';

  @override
  String get androidModePlainDesc => 'キャプチャして独占出力（Root 不要）';

  @override
  String get exclusiveNoticeTitle => '通常独占モードの説明';

  @override
  String get exclusiveNoticeMediaTag => 'メディア';

  @override
  String get exclusiveNoticeAlarmTag => 'アラーム';

  @override
  String get exclusiveNoticeMedia => 'メディア音声入力：メディアアプリで再生中の音声をキャプチャして処理します。';

  @override
  String get exclusiveNoticeAlarm =>
      'アラーム音声出力：処理後の音声は「アラーム」音声ストリームで再生され、サイレント/集中モードの影響を受けません。';

  @override
  String get exclusiveNoticeMuted =>
      '独占中はメディア音量が 0 に設定され、停止すると自動で復元されます。通知ストリームとアラームストリームの両方が使用できない場合は開始できません。';

  @override
  String get exclusiveNoticeConfirm => '了解しました';

  @override
  String exclusiveNoticeWait(int seconds) {
    return '$seconds 秒後に確認できます';
  }

  @override
  String get androidModeShizukuDesc => '選択したアプリのみ処理（Shizuku が必要）';

  @override
  String get androidModeClassicDesc => 'モジュール登録でシステム全体を処理（常駐サービス不要）';

  @override
  String get androidModeEnhancedDesc => 'アプリ別リストで個別接続、リスト外は素通し';

  @override
  String androidEnhancedAttached(int count) {
    return '$count 個のアプリセッションに接続中';
  }

  @override
  String get androidEnhancedAllHint => '未選択 = すべてのアプリを処理';

  @override
  String get androidModeClassicHint =>
      'オンの間、システム全体の音声は AuraDSP で処理されます。電源を切ると元の音声に戻ります。';

  @override
  String get androidRootUnavailableHint =>
      'Root 権限またはシステムモジュールが見つかりません。AuraDSP Engine（Magisk / KSU）モジュールをインストールし、Root を許可してください。';

  @override
  String get androidModeHint =>
      '2つの接続形態：Rootless は Root なしで他アプリの再生音声をキャプチャして処理します。Root はシステムエフェクトモジュールで全システム音声を処理します。';

  @override
  String get androidPendingServiceHint =>
      '下部の電源コントロールをタップし、録音と画面キャプチャの許可を行ってください。許可後、他アプリの再生音声を処理できます。';

  @override
  String get androidModeShizuku => 'Rootless・Shizuku';

  @override
  String get androidModeRootEnhanced => 'Root・拡張';

  @override
  String get androidShizukuNotInstalled =>
      'Shizuku が見つかりません。先に Shizuku アプリをインストールしてください。';

  @override
  String get androidShizukuNotRunning =>
      'Shizuku はインストールされていますが起動していません。先に Shizuku を起動してください。';

  @override
  String get androidShizukuNotGranted => 'AuraDSP に Shizuku の使用権限がありません。';

  @override
  String get androidShizukuReady => 'Shizuku 準備完了：チェックしたアプリのみ処理します';

  @override
  String get androidShizukuRequest => '権限をリクエスト';

  @override
  String get androidShizukuOpen => 'Shizuku を開く';

  @override
  String get androidShizukuRefresh => '再生中アプリを更新';

  @override
  String get androidSessionsTitle => '現在再生中のアプリ';

  @override
  String get androidSessionsEmpty => '再生中のアプリはありません';

  @override
  String get androidSessionsHint => '未選択 = すべて処理；変更は次回の処理開始時に反映されます';

  @override
  String get androidSessionBlocked => 'このアプリはキャプチャを禁止しています';

  @override
  String get androidRootPendingHint =>
      'Root モードにはシステムエフェクトモジュールが必要です。先に AuraDSP Engine（Magisk / KSU）モジュールをインストールしてください。';

  @override
  String get androidCaptureLabel => 'キャプチャと接続';

  @override
  String get androidBackendEngineTitle => 'Android DSP コア';

  @override
  String get androidRootModuleTitle => 'Root モジュール (Magisk / KSU)';

  @override
  String get androidRootModulePending => 'AuraDSP Engine モジュールが必要です（設定ガイド参照）';

  @override
  String get androidRootModuleInstalled =>
      'インストール済み・登録済み（/vendor/lib64/soundfx）';

  @override
  String get androidUsbDacTitle => 'HiFi USB DAC ダイレクト';

  @override
  String get androidUsbDacReserved => '専用出力パス予約済み（M-A6 予定）';

  @override
  String get androidEngineReadyStatus => 'ローカルエンジン準備完了（Rootless キャプチャを開始できます）';

  @override
  String get androidEngineLoadingStatus => 'ローカル DSP コアを初期化中';

  @override
  String get visualizerPrevPreset => '前のプリセット';

  @override
  String get visualizerNextPreset => '次のプリセット';

  @override
  String get libShellSectionDir => 'ディレクトリ';

  @override
  String get libShellSectionItems => '一覧';

  @override
  String get libShellImportDir => 'フォルダを追加';

  @override
  String get libShellNoDir => 'ディレクトリが未設定です';

  @override
  String get libShellNoEntry => '利用できるリソースがありません';

  @override
  String get libShellNoMatch => '一致するリソースがありません';

  @override
  String get libShellSearchHint => '検索';

  @override
  String get libShellRemoveDir => 'このディレクトリを削除';

  @override
  String get libShellOpenDir => 'ファイルマネージャーで開く';

  @override
  String get libShellDirInvalid => 'ディレクトリが存在しないか無効です';

  @override
  String get libShellDirAlreadyAdded => 'このディレクトリは既に追加されています';

  @override
  String get libShellBuiltinTag => '内蔵';

  @override
  String get libShellUserTag => 'ユーザー';

  @override
  String get libShellSourceBuiltin => '内蔵';

  @override
  String get libShellSourceUser => 'ユーザー';

  @override
  String libShellSkipped(int n) {
    return '$n 個のサイズ超過または破損ファイルをスキップしました';
  }

  @override
  String get libShellAddDirTitle => 'フォルダを追加';

  @override
  String get libResKindDdc => 'VDC フィルター';

  @override
  String get libResKindIr => 'インパルス応答 (IR)';

  @override
  String get libResKindGeneric => 'リソースライブラリ';

  @override
  String get lpLibUserDir => '外部ディレクトリ';

  @override
  String get lpLibLocalDir => 'ローカルライブラリ';

  @override
  String get noticeEngineNotReady => 'エンジンの準備がまだできていません。少し待ってからもう一度お試しください';

  @override
  String get noticeExclusiveUnavailableVolume =>
      '排他モードは使えません：メディア音量が0か、通知/アラームがミュートされています。メディア音量を上げ、ミュート/バイブを切ってから再試行してください';

  @override
  String get noticeExclusiveStartedAlarm =>
      '排他処理を開始しました（通知ストリームはDND/ミュート制限のため、処理音はアラームストリーム経由）';

  @override
  String get noticeExclusiveStarted => 'システム音声の排他処理を開始しました';

  @override
  String get noticeCaptureSelectedApps => '選択したアプリの処理を開始しました（Shizuku）';

  @override
  String get noticeCaptureSystemAudio => 'システム音声の処理を開始しました';

  @override
  String get noticeCapturePermissionDenied => 'キャプチャ権限が許可されていません。バイパスのままです';

  @override
  String noticeCaptureStartFailed(String error) {
    return 'キャプチャを開始できません：$error';
  }

  @override
  String get noticeSystemProcessingStopped => 'システムレベルの処理を停止しました。元の音声に戻ります';

  @override
  String get noticeRootClassicAttached => 'システム全体の音声を引き継ぎました（Rootクラシックモード）';

  @override
  String get noticeEnhancedOnAllApps =>
      '拡張モードON：リスト未設定のため全アプリを処理します。アプリにチェックすると対象を絞れます';

  @override
  String get noticeEnhancedOnWaiting => '拡張モードON：リスト内のアプリの再生を待っています';

  @override
  String get noticeEnhancedStillRunning => '拡張モードはまだ動作中です（デーモン）';

  @override
  String noticeEnhancedSessionsJoined(int n) {
    return '拡張モード：$n 個のアプリセッションに接続しました';
  }

  @override
  String get noticeSessionListFailed => 'セッション一覧の取得に失敗しました（su無応答）';

  @override
  String get noticeModeRootMissing =>
      'Root権限が検出されません：RootマネージャーでAuraDSPにsuを許可してください';

  @override
  String get noticeModeModuleMissing =>
      'システムエフェクトモジュールが見つかりません：AuraDSP Engine（Magisk / KSU）モジュールをインストールしてください';

  @override
  String get noticeModeShizukuMissing => 'Shizukuの準備ができていません。Shizukuモードは使えません';

  @override
  String get noticeRootEffectDenied => 'システムがエフェクト装着を拒否しました。元の音声のままです';

  @override
  String get noticeRootEffectUnsupported =>
      'このシステムはそのエフェクト装着方式に対応していません。元の音声のままです';

  @override
  String noticeRootEffectFailed(String code) {
    return 'システムエフェクトを装着できません（$code）。元の音声のままです';
  }

  @override
  String get noticeCaptureProjectionStopped => 'システムがキャプチャを取り消しました。処理を停止しました';

  @override
  String get noticeCaptureMicDenied => 'マイク権限が許可されていません。システム音声をキャプチャできません';

  @override
  String get noticeCaptureUnsupportedApi =>
      'システムバージョンが古く、アプリ内キャプチャに対応していません（Android 10以上が必要）';

  @override
  String get noticeCaptureBadArgs => 'キャプチャパラメータが異常なため中止しました';

  @override
  String get noticeExclusiveMuteFailed => '排他モード失敗：メディア音量をゼロにできず停止しました（二重音声回避）';

  @override
  String get noticeExclusiveUnavailableMuted =>
      '排他モードは使えません（通知/アラームがミュート）。二重音声を避けるため停止しました';

  @override
  String get noticeExclusiveLost =>
      '排他モードが失われました（出力がミュート）。処理を停止し元の音声に戻しました（二重音声回避）';

  @override
  String noticeCaptureEngineChannels(String code) {
    return 'エンジンのチャンネル数がステレオではありません（$code）。キャプチャに接続できません';
  }

  @override
  String noticeCaptureAudioDevice(String code) {
    return 'システム音声デバイスを開けません：$code';
  }

  @override
  String noticeCapturePumpFailed(String code) {
    return 'オーディオポンプ異常のため停止しました：$code';
  }

  @override
  String noticeCaptureFailed(String code) {
    return 'キャプチャ失敗：$code';
  }

  @override
  String get noticeSystemFxStopped => 'システム全体のエフェクトを停止しました。元の音声に戻ります';

  @override
  String get noticeSystemFxStoppedIgnored => 'システム全体のエフェクトを停止しました（解放エラーは無視）';

  @override
  String get noticeSystemFxNeedsApi28 =>
      'システム全体モードは使えません：Android 9（API 28）以上が必要です';

  @override
  String get noticeSystemFxEnabled =>
      'システム全体のエフェクトを有効化しました（その場処理、二重音声なし）。EQ/低音/コンプ/リミッターのみ有効。Poweramp EQやWaveletなど他の全体エフェクトアプリとは競合します';

  @override
  String noticeSystemFxAttachFailed(String error) {
    return 'システム全体のエフェクトを装着できません：$error';
  }

  @override
  String noticeSystemFxLost(String error) {
    return 'システム全体のエフェクトが無効になりました：$error';
  }

  @override
  String get noticeSystemFxUnknownError => '不明なエラー';

  @override
  String get noticeSystemFxUnsupportedApi => 'システムバージョンが古すぎます（Android 9以上が必要）';

  @override
  String get noticeSystemFxNoControl =>
      'システムがエフェクト制御権を許可しませんでした（他のエフェクトアプリが占有している可能性）';

  @override
  String noticeSystemFxConfigInvalid(String code) {
    return 'パラメータ設定がシステムに拒否されました：$code';
  }

  @override
  String get noticeSystemFxPermission =>
      'システムが装着を拒否しました（この機種は通常アプリの全体エフェクト装着を許可しません）';

  @override
  String get noticeShizukuGranted => 'Shizukuが許可されました';

  @override
  String get noticeShizukuDenied => 'Shizukuの許可が通りませんでした。Shizukuモードは使えません';

  @override
  String get noticeExclusiveFallbackShizuku =>
      'Shizukuの準備ができていないため、通常のRootlessで全アプリを処理します';

  @override
  String get noticeApoFileEffectsOff =>
      'System APOモードに入りました：畳み込みリバーブとDDCは外部ファイルが必要でこのモードでは読み込めないため、自動でオフにしました';

  @override
  String get noticeApoDetachBeforeSwitchFailed =>
      'モード切替前のSystem APO解除に失敗しました。System APOモードのままです';

  @override
  String noticeApoDetachBeforeSwitchFailedDetail(String error) {
    return 'モード切替前のSystem APO解除に失敗しました。System APOモードのままです：$error';
  }

  @override
  String get noticeMonitorOverlapBlocked =>
      'モニターデバイスと入力デバイスが重なっています。ハウリング防止のためミラーリングを止めました';

  @override
  String get noticeVaioMissingOutput =>
      'AuraVAIO仮想サウンドカードのエンドポイントが見つかりません。VAIO出力できません。ドライバーのインストールを確認してください';

  @override
  String get noticeSameEndpointBlocked =>
      '入力と出力が同じエンドポイントです。ループバックはハウリングするため、キャプチャチェーンの開始を止めました';

  @override
  String get noticeSameEndpointStopped =>
      '入力と出力が同じエンドポイントです。ループバックはハウリングするため、キャプチャチェーンを停止しました';

  @override
  String get noticeDefaultDeviceSameEndpoint =>
      'システムの既定デバイスが変わり、入力と出力が同じエンドポイントになりました。フィードバック防止のためキャプチャチェーンを停止しました';

  @override
  String noticeRemovedDevicesReset(String names) {
    return '削除されたデバイス（$names）を既定デバイスに戻しました';
  }

  @override
  String get noticeVaioDriverRestart =>
      'AuraVAIOドライバーをインストールしました。旧ドライバーがメモリに残っているため、PCを再起動して新ドライバーを完全に有効化してください';

  @override
  String get noticeApoAutoAttached => 'System APOを前回使用したデバイスに自動で装着しました';

  @override
  String get noticeApoAutoAttachIncomplete =>
      'System APOの自動装着が完了しませんでした。設定ページで手動装着してください';

  @override
  String noticeApoEndpointFallback(String name) {
    return '選択したAPOエンドポイントが消えたため、装着済みエンドポイント「$name」に戻しました';
  }

  @override
  String get noticeApoAllAttached => 'チェックしたエンドポイントはすべて装着済みです';

  @override
  String noticeApoAttachedCount(int n) {
    return '$n 個のエンドポイントを装着しました';
  }

  @override
  String noticeApoAttachSummary(int ok, int fail) {
    return '一括装着完了：成功 $ok 件、失敗 $fail 件';
  }

  @override
  String noticeApoAttachSummaryShort(int ok, int fail) {
    return '一括装着：成功 $ok 件、失敗 $fail 件';
  }

  @override
  String get noticeApoNoCrossedToDetach =>
      '解除できる×印のエンドポイントがありません：まず解除したい装着済みエンドポイントを×にしてください';

  @override
  String noticeApoDetachedCount(int n) {
    return '$n 個のエンドポイントを解除しました';
  }

  @override
  String noticeApoDetachSummary(int ok, int fail) {
    return '一括解除完了：成功 $ok 件、失敗 $fail 件';
  }

  @override
  String get noticeApoToolMissing => 'apo_config.exe ドライバーツールが見つかりません';

  @override
  String get noticeApoStatusQueryFailed => 'APO状態の照会に失敗しました（スクリプトの有効な出力なし）';

  @override
  String get noticeApoSelectEndpointFirst => 'まず装着するオーディオエンドポイントを選択してください';

  @override
  String noticeApoAttachException(String error) {
    return 'System APO装着エラー：$error';
  }

  @override
  String noticeApoDetachException(String error) {
    return 'System APO解除エラー：$error';
  }

  @override
  String get noticeLiveProgUnsupportedSystemFx =>
      'システム全体モードではLiveProgに対応していません。オフのままです';

  @override
  String get noticeLiveProgMcUnsupportedSystemFx =>
      'システム全体モードではマルチチャンネルLiveProgに対応していません。オフのままです';

  @override
  String get noticeFileEffectUnavailableApo =>
      'このエフェクトは外部ファイル（畳み込みIR / DDCファイル）が必要で、System APOモードでは使えません';

  @override
  String get noticeEngineRestarted => 'エンジンが再起動し、システム音声処理が停止しました。もう一度オンにしてください';

  @override
  String get noticeAsioTestSignalInvalid =>
      'ASIO経路ではテスト信号は無効です：入力または出力がASIO経由のとき、ソフトウェア注入は受け付けません';

  @override
  String noticeAndroidPreviewFailed(String error) {
    return 'Android試聴の開始に失敗しました：$error';
  }

  @override
  String get noticeVaioGuardSkipped =>
      '前回セッションはVAIOブリッジ動作中に異常終了したため、クラッシュループ回避のため今回はVAIOブリッジの自動起動をスキップしました。必要な場合はVAIOモードを手動で選び直してください。';

  @override
  String noticeApoFileTransitFailed(String error) {
    return 'System APOのファイルエフェクト中継に失敗しました：$error';
  }

  @override
  String get noticeApoTelemetryAbsent =>
      'System APOは装着済みですが、エンジンテレメトリが届きません：再生中でも処理が効いていない場合は、再装着するかドライバーを確認してください（設定のAPOパネル）';

  @override
  String get noticeApoEngineFaultPassthrough =>
      'System APOエンジン故障のためパススルーに戻しました（現在音声処理なし）';

  @override
  String noticeApoEngineLoadFailed(int stage, int error) {
    return 'System APOエンジンの読み込みに失敗しました（段階 $stage、エラー $error）。現在音声処理なし';
  }

  @override
  String noticeApoFileEffectLoadFailed(String error) {
    return 'System APOのファイルエフェクト読み込みに失敗しました：$error';
  }

  @override
  String get noticeApoWorkerStuck =>
      'System APOワーカーが時間内に終了しませんでした。安全な後始末のためリソースを保持しています';

  @override
  String noticeAsioBridgeStopped(String note) {
    return 'ASIOブリッジが停止しました：$note';
  }

  @override
  String noticeAsioBridgeStartFailed(String note) {
    return 'ASIOブリッジの開始に失敗しました：$note';
  }

  @override
  String noticeVaioBridgeStopped(String note) {
    return 'VAIOブリッジが停止しました：$note';
  }

  @override
  String noticeVaioBridgeStartFailed(String note) {
    return 'VAIOブリッジの開始に失敗しました：$note';
  }

  @override
  String get noticeCaptureInterrupted =>
      '音声キャプチャが中断されました（デバイス切断または使用中）。キャプチャチェーンを停止しました';

  @override
  String get noticeCaptureRateMismatch =>
      '出力デバイスが現在のエンジンサンプリングレートを拒否しました。キャプチャチェーンは開始していません';

  @override
  String get noticeOutputOpenFailed => '出力デバイスを開けませんでした。キャプチャチェーンは開始していません';

  @override
  String get noticeCaptureDeviceOpenFailed =>
      'キャプチャデバイスを開けませんでした。キャプチャチェーンは開始していません';

  @override
  String get noticePdcAutoOff => 'プラグイン遅延補償（PDC）を自動でオフにしました：遅延ラインの確保に失敗';

  @override
  String noticePluginFaultBypassed(int slot, String category) {
    return 'プラグイン故障（スロット $slot：$category）。自動でバイパスしました。スロットのバイパスをタップすると再読み込みを試せます';
  }

  @override
  String noticeIsolatedEditorFailed(int slot) {
    return '分離エディタを開けませんでした（スロット $slot）：状態同期に失敗し、パラメータは変更されていません。再試行するか、他のエディタを閉じて開き直してください';
  }

  @override
  String get noticePluginStateTooLargeApo =>
      'プラグイン状態が512KB上限を超えたため、System APOに同期できませんでした';

  @override
  String noticePluginPresetSaveFailed(int slot) {
    return 'プラグインプリセットの保存に失敗しました（スロット $slot）';
  }

  @override
  String noticePluginPresetLoadFailed(int slot) {
    return 'プラグインプリセットの読み込みに失敗しました（スロット $slot）';
  }

  @override
  String get noticeOutputDeviceRecovering => '出力デバイスが失われました。自動復旧を試みています…';

  @override
  String get noticeOutputDeviceRecovered => '出力デバイスが復旧しました';

  @override
  String noticeAsioParamsTruncated(int n) {
    return 'ASIOパラメータが上限を超えました：$n 件がDAWに送られていません。Liveprogスライダーを減らしてください';
  }

  @override
  String get noticePluginOpTimeout =>
      'プラグイン操作がタイムアウトし応答がありません。スロットを解除したので再試行できます。';

  @override
  String noticePluginQuarantineBlocked(String name) {
    return '$name は以前読み込み時にクラッシュしたため、安全のため隔離されています。もう一度「読み込み」をタップすると強制的に1回試します（再びクラッシュする可能性）。';
  }

  @override
  String noticePluginIncompatible(String name) {
    return '$name は現在のAuraDSPバージョンと互換性がなく、読み込めません。';
  }

  @override
  String noticePluginProbeCrashQuarantine(String error) {
    return 'プラグインが読み込み前チェックでホストをクラッシュさせたため（$error）、隔離リストに入れました。もう一度「読み込み」をタップすると強制的に1回試します（再びクラッシュする可能性）。';
  }

  @override
  String noticePluginPackageExpanded(String name, int n) {
    return '「$name」を展開しました：パッケージ内 $n 個のプラグイン。今回は最初のものを読み込みます。';
  }

  @override
  String get noticePluginCrashQuarantined =>
      '前回読み込み時にクラッシュしたプラグインを検出し、再クラッシュ防止のため自動で隔離リストに入れました。';

  @override
  String noticePluginEditorCrashQuarantined(int n) {
    return '前回エディタを開いた後にクラッシュしたプラグイン $n 個を隔離リストに記録しました。読み込みは可能で、閉じるときは安全なteardownを使います。';
  }

  @override
  String noticePluginUnloadCrashQuarantined(int n) {
    return '前回アンロード時にクラッシュしたプラグイン $n 個を隔離リストに記録しました。読み込みは可能で、アンロード時は自身のteardownをスキップします。';
  }

  @override
  String noticePluginFileMissing(String name) {
    return 'プラグインファイルが存在しないか移動されています：$name。プラグインを再スキャンするか、「カスタム検索フォルダ」に場所を追加し直してください。';
  }

  @override
  String noticePluginLoadFailedDetail(String name) {
    return 'プラグインの読み込みに失敗しました：$name。ファイルはありますがエンジンが初期化できませんでした。形式の非互換、ビット数の不一致、ファイル破損の可能性があります。';
  }

  @override
  String get noticePluginScanAborted =>
      'スキャン中断：メタデータ読み取り中に応答しないプラグインがありました（タイムアウトでスキップ）。前回のスキャン結果を保持しています。「詳細スキャン」をオフにして再試行できます。';

  @override
  String get noticePluginFaultNotFound => 'プラグインファイルが見つかりません';

  @override
  String get noticePluginFaultUnreadable => 'プラグインファイルが読めません';

  @override
  String get noticePluginFaultArchMismatch => 'プラグインのアーキテクチャが一致しません';

  @override
  String get noticePluginFaultInitCrash => 'プラグインが初期化中にクラッシュしました';

  @override
  String get noticePluginFaultProcessCrash => 'プラグインが処理中にクラッシュしました';

  @override
  String get noticePluginFaultEntryMissing => 'プラグインのエントリポイントがありません';

  @override
  String get noticePluginFaultLoadFailed => 'プラグインの読み込みに失敗しました';

  @override
  String noticeAudioEndpointFallback(String suffix) {
    return 'オーディオエンドポイント ($suffix)';
  }

  @override
  String get noticeDdcLoaded => 'キャリブレーションファイルを読み込みました';

  @override
  String get libShellRemoveDirConfirmTitle => 'このフォルダを削除しますか？';

  @override
  String get libShellRemoveDirConfirmBody => 'リストから外すだけで、ディスク上のファイルは削除されません。';

  @override
  String get libRemove => '削除';

  @override
  String get libResetAllConfirmBody => 'このタブのすべての値が既定値に戻ります。';

  @override
  String get libUndo => '元に戻す';

  @override
  String libReplacedCount(int n) {
    return '$n 件を置換しました';
  }

  @override
  String get libSnippetInserted => 'スニペットを挿入しました';

  @override
  String get libEditorFontSmaller => '文字を小さく';

  @override
  String get libEditorFontBigger => '文字を大きく';

  @override
  String libLnCol(int line, int col) {
    return '[$line, $col]';
  }

  @override
  String get libSliderValueInput => '値を入力';

  @override
  String libSliderValueRange(String min, String max) {
    return '範囲 $min – $max';
  }

  @override
  String get libConsoleCleared => '出力をクリアしました。';

  @override
  String libConsoleErrorExit(int code) {
    return '[エラー] 終了コード: $code';
  }

  @override
  String get libConsoleOk => '[OK] スクリプトのコンパイルに成功しました。';

  @override
  String libConsoleSlidersBound(String list) {
    return 'バインド済みスライダー: $list';
  }

  @override
  String get libDspFault => 'DSP 故障';

  @override
  String get libDspBypass => 'DSP バイパス';

  @override
  String get libDspActive => 'DSP 処理中';

  @override
  String get libDspStandby => 'DSP 待機';

  @override
  String get libPdcLabel => 'PDC';

  @override
  String get libLatProbing => '↻ 測定中';

  @override
  String get libLatZeroTip => 'アルゴリズム遅延ゼロ（パススルー / リアルタイム）';

  @override
  String get libShellCommonGroup => 'ルートフォルダ';

  @override
  String get libShellSaveNameHint => 'my-script';

  @override
  String get libShellLoadFailed => 'リストの読み込みに失敗しました';

  @override
  String get libRetry => '再試行';

  @override
  String get libClear => 'クリア';

  @override
  String get libApoExample => 'サンプル';

  @override
  String get libEditorExpandHeight => 'エディタを展開';

  @override
  String get libManualCatLanguage => '言語構造とセクション';

  @override
  String get libManualCatRegisters => 'レジスタと定数';

  @override
  String get libManualCatMath => '数学関数';

  @override
  String get libManualCatMemory => 'ベクトルとメモリ';

  @override
  String get libManualCatSpectral => 'FFT とスペクトル解析';

  @override
  String get libManualCatFilter => 'フィルタと DSP';

  @override
  String get libManualCatMatrix => '線形代数';

  @override
  String get libManualCatAudioIo => '音声ファイル I/O';

  @override
  String get libManualCatSystem => '文字列とシステム';

  @override
  String get libManualEnglishNote => 'マニュアル本文は現在英語です';

  @override
  String get libPathBrowseFailed => 'システムピッカーを開けませんでした。パスを手入力してください';

  @override
  String get libChoiceMustPick => 'まず選択してください';

  @override
  String get libCompileEmpty => 'スクリプトが空です。コードを書いてからコンパイルしてください';

  @override
  String get libScrollLeft => 'カテゴリを左へスクロール';

  @override
  String get libScrollRight => 'カテゴリを右へスクロール';

  @override
  String get libDropdownSelect => '選択してください';

  @override
  String get libShellLockedTip => '内蔵（読み取り専用）';

  @override
  String get libChannelFL => 'フロント左';

  @override
  String get libChannelFR => 'フロント右';

  @override
  String get libChannelC => 'センター';

  @override
  String get libChannelLFE => 'LFE';

  @override
  String get libChannelSL => 'サラウンド左';

  @override
  String get libChannelSR => 'サラウンド右';

  @override
  String get libChannelBL => 'リア左';

  @override
  String get libChannelBR => 'リア右';

  @override
  String get shellPresetOverwriteTitle => '同名プリセットを上書きしますか？';

  @override
  String shellPresetOverwriteBody(String name) {
    return '「$name」というユーザープリセットが既に存在し、上書きされます。続行しますか？';
  }

  @override
  String get shellPresetOverwriteAction => '上書き';

  @override
  String get shellPresetDiscardTitle => '入力した名前を破棄しますか？';

  @override
  String get shellPresetDiscardBody =>
      '保存ボックスに未保存のプリセット名があります。閉じると失われます。続行しますか？';

  @override
  String get shellPresetDiscardAction => '破棄';

  @override
  String get shellChainOpenStage => 'このエフェクトを開く';

  @override
  String get shellSpectrumRange => '範囲';

  @override
  String get shellSpectrumToPolyline => '折れ線モードに切替';

  @override
  String get shellSpectrumToSmooth => '滑らかな曲線モードに切替';

  @override
  String get shellChannelAll => 'すべて';

  @override
  String get shellVbBus => 'VB バス:';

  @override
  String shellPdcLatency(String value) {
    return '遅延: $value ms';
  }

  @override
  String get shellFlowTitle => '全体の信号フロー順序';

  @override
  String shellFlowActive(int count) {
    return '$count 有効';
  }

  @override
  String shellFlowPlugins(int count) {
    return '$count プラグイン';
  }

  @override
  String shellFlowBypassed(int count) {
    return '$count バイパス';
  }

  @override
  String get shellFlowCollapse => 'パネルを閉じる';

  @override
  String get shellFlowExpand => '全景を表示';

  @override
  String shellFlowReset(int count) {
    return '$count% リセット';
  }

  @override
  String get shellFlowResetLabel => 'リセット';

  @override
  String get shellFlowGestureHint => 'ドラッグで移動 · スクロールでズーム · ダブルタップでリセット';

  @override
  String get shellPowerToBypass => 'タップでバイパス（現在処理中）';

  @override
  String get shellPowerToStart => 'タップで処理開始（現在バイパス）';

  @override
  String get shellChainPinned => '位置はエンジンで固定';

  @override
  String get fxUndo => '元に戻す';

  @override
  String get fxApply => '適用';

  @override
  String fxValueRangeHint(String min, String max) {
    return '範囲 $min – $max';
  }

  @override
  String get fxSpatialStageTitle => 'バーチャル 5.0 音場';

  @override
  String fxSpatialWidthRoom(String w, String r) {
    return '幅 $w% · 部屋 $r%';
  }

  @override
  String get fxSpatialEqLoudness => '静的エネルギー正規';

  @override
  String get fxSpatialOnlyFront => 'FL/FR のみ';

  @override
  String fxTubeTransfer(String style) {
    return '伝達曲線：$style';
  }

  @override
  String get fxTubeHarmonic => '高調波スペクトル';

  @override
  String get fxTubeStyleTriode => '三極管';

  @override
  String get fxTubeStylePentode => '五極管';

  @override
  String get fxTubeStyleTape => 'テープ';

  @override
  String get fxCavityModel => '音響キャビティモデル · ';

  @override
  String get fxCavityActive => 'シミュレーション中';

  @override
  String get fxCavityStandby => '待機';

  @override
  String fxCavityHud(String rt, String diff, String damp) {
    return 'RT60 ~${rt}s · 拡散 $diff% · 減衰 $damp%';
  }

  @override
  String fxCavityHudCompact(String rt, String damp) {
    return 'RT60 ~${rt}s · 減衰 $damp%';
  }

  @override
  String fxCavityRoom(String room) {
    return '部屋 ${room}x';
  }

  @override
  String fxCavityVol(String vol, String spread) {
    return '体積 ~${vol}m³ · 広がり $spread%';
  }

  @override
  String get fxIrLinear => 'リニア';

  @override
  String get fxIrLogDb => '対数 dB';

  @override
  String get fxGateLabel => 'ゲート';

  @override
  String get fxLimitLabel => 'リミット';

  @override
  String get fxOn => 'オン';

  @override
  String get fxOff => 'オフ';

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
    return 'ミックス $mix% · 補償 $comp dB';
  }

  @override
  String get fxHqOversampling => '2x HQ オーバーサンプリング';

  @override
  String fxDyneqAttackLabel(String band) {
    return '$band アタック';
  }

  @override
  String fxDyneqReleaseLabel(String band) {
    return '$band リリース';
  }

  @override
  String get fxSelectedSuffix => '（選択中）';

  @override
  String get fxArbmagCustomHint => 'カスタム曲線は詳細セクションで編集';

  @override
  String get fxClipboardEmpty => 'クリップボードが空です';

  @override
  String get fxSystemFxBlocked => 'システム音響モードでは使用できません。設定は保持されます';

  @override
  String get fxCompWeight => '重み';

  @override
  String get fxEqInterpFirOnly => 'FIR モードのみ';

  @override
  String get fxExciterModeTanh => 'モード：tanh（固定）';

  @override
  String get vizResetConfirmTitle => 'リセットしますか？';

  @override
  String get vizResetConfirmBody => '調整パラメーターが出荷時設定に戻ります。この操作は取り消せません。';

  @override
  String get vizResetFollowGlobalBody =>
      'このスタイルの個別設定が消去され、グローバル設定に従うようになります。この操作は取り消せません。';

  @override
  String get vizLyricsBackToCurrent => '現在の行に戻る';

  @override
  String get vizMilkdropLooseCategory => '直接インポート';

  @override
  String get vizUnknownPreset => '無題のプリセット';

  @override
  String get vizNoLyricsLoaded => '歌詞が読み込まれていません';

  @override
  String get vizLrcLoadFailed => 'この歌詞ファイルを読み込めませんでした。別の .lrc ファイルをお試しください';

  @override
  String get vizMilkdropImportEmpty => 'このフォルダに .milk プリセットが見つかりません';

  @override
  String get vizNoAudioHint => '音楽を再生すると動き出します。静かなままならエンジンがオンか確認してください';

  @override
  String get vizDisplayGoStage => 'タップでアプリ内全画面';

  @override
  String get vizDisplayGoImmersive => 'タップでビジュアライザーのみ全画面';

  @override
  String get vizDisplayGoRestore => 'タップで標準レイアウトに戻る';

  @override
  String get setUxConfirmResetTitle => '設定を初期状態に戻しますか？';

  @override
  String get setUxConfirmResetBody =>
      'エフェクトパラメータは直ちに初期値へ戻り、オーディオモードとデバイスルーティングは次回起動時に反映されます。現在の設定は上書きされ、元に戻せません。プリセットとプラグインファイルには影響しません。';

  @override
  String get setUxConfirmClearTitle => 'セッション記憶を消去しますか？';

  @override
  String get setUxConfirmClearBody => '次回起動時は前回のセッションを復元せず、初期設定で起動します。元に戻せません。';

  @override
  String get setUxConfirmApoDetachTitle => 'マークした APO を解除しますか？';

  @override
  String get setUxConfirmApoDetachBody =>
      '×マークの付いたエンドポイントはシステム効果フックが解除され、元のドライバ設定に戻ります。以後そのデバイスに全体効果はかかりません。';

  @override
  String get setUxConfirmDriverTitle => '仮想サウンドカードドライバをアンインストールしますか？';

  @override
  String get setUxConfirmDriverBody =>
      'アンインストール後は仮想サウンドカードモードが使えなくなります。必要なら再インストールできます。続いてシステムの昇格確認が表示されます。';

  @override
  String get setUxConfirmAsioTitle => 'ASIO ドライバの登録を解除しますか？';

  @override
  String get setUxConfirmAsioBody =>
      '解除後はホストアプリから AuraDSP ASIO デバイスが見えなくなります。必要なら再登録できます。続いてシステムの昇格確認が表示されます。';

  @override
  String get setUxConfirmRemoveDirTitle => 'スキャンフォルダを削除しますか？';

  @override
  String setUxConfirmRemoveDirBody(String path) {
    return '$path 内のプラグインはスキャンされなくなります。フォルダとファイル自体は削除されません。';
  }

  @override
  String get setUxClearSearch => '検索をクリア';

  @override
  String get setUxClose => '閉じる';

  @override
  String get setUxOk => '了解';

  @override
  String get setUxPathCopied => 'パスをコピーしました';

  @override
  String get setUxCopyPath => 'パスをコピー';

  @override
  String get setUxDiagFmtResyncs => 'フォーマット再同期回数';

  @override
  String get setUxDiagPhaseResyncs => '位相補正回数';

  @override
  String get setUxDiagParamsFailed => 'パラメータ適用失敗回数';

  @override
  String setUxDiagProc(String proc, String input, String output, String diff) {
    return '処理呼び出し $proc 回 · 入力 $input · 出力 $output · 最大差 $diff';
  }

  @override
  String get setUxApoStateNone => '未接続。タップで接続待ちに追加';

  @override
  String get setUxApoStateQueued => '接続待ち。タップで取消';

  @override
  String get setUxApoStateAttached => '接続済みで有効。タップで解除マーク';

  @override
  String get setUxApoStateLocked => '解除マーク済み。タップで取消';

  @override
  String get setUxModeUnavailableRoot => 'このモードには Root が必要ですが、検出されませんでした。';

  @override
  String get setUxModeUnavailableModule => 'このモードには専用モジュールのインストールが必要です。';

  @override
  String get setUxModeUnavailableShizuku => 'このモードには Shizuku の起動と許可が必要です。';

  @override
  String get eqGain => 'ゲイン';
}
