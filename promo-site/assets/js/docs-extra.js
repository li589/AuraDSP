// 文档正文扩充：按文档 id 追加到 DOCUMENTS 对应语言正文之后。
// 数组顺序与站点语言一致：[zh-CN, en, ja]。

export const DOC_EXTRA = {
  quickstart: [
    `<h3>安装后的验收检查</h3>
<ol>
<li>输出设备出现在 AuraDSP 的设备列表中，并与系统当前输出一致。</li>
<li>播放一段熟悉的音乐，主页频谱和电平表有响应；如果表不动，先解决路由问题，不要继续调音。</li>
<li>依次旁路、开启一个效果单元，确认切换即时生效且播放不中断。</li>
<li>固定系统音量与输入增益，建立可重复的听音基准。</li>
</ol>
<h3>首次使用的三个问题</h3>
<ul>
<li><strong>没有声音</strong>：检查后端、输出设备与采样率，再确认没有效果处于极端衰减状态。</li>
<li><strong>声音很小或很脏</strong>：先恢复默认参数，再检查输入增益是否过低或过高。</li>
<li><strong>切换效果时爆音</strong>：降低增益，缩短处理链，逐一排查插件或脚本。</li>
</ul>
<div class="doc-callout">第一次调音只处理一个问题，例如齿音或低频轰鸣。同时改多项，很难判断因果。</div>`,
    `<h3>Checks after installation</h3>
<ol>
<li>The output device appears in AuraDSP's device list and matches the current system output.</li>
<li>Play familiar music; the spectrum and meters on Home should respond. If they do not, fix routing before tuning anything.</li>
<li>Bypass and enable one processor; it should take effect immediately without interrupting playback.</li>
<li>Fix system volume and input gain so listening tests are repeatable.</li>
</ol>
<h3>Three first-run issues</h3>
<ul>
<li><strong>No sound</strong>: check the backend, output device, and sample rate, then make sure no effect is applying extreme attenuation.</li>
<li><strong>Quiet or distorted sound</strong>: restore default parameters first, then check whether input gain is too low or too high.</li>
<li><strong>Clicks when switching effects</strong>: lower gain, shorten the chain, and isolate plug-ins or scripts one at a time.</li>
</ul>
<div class="doc-callout">Fix one problem at a time. Changing several settings at once makes it impossible to tell which change helped.</div>`,
    `<h3>インストール後の確認</h3>
<ol>
<li>出力デバイスが AuraDSP の一覧に表示され、システムの現在の出力と一致していることを確認します。</li>
<li>いつも聴く曲を再生し、ホームのスペクトラムとメーターが反応することを確認します。動かない場合は音の経路を先に解決し、その後に調整します。</li>
<li>エフェクトを一つだけバイパスと有効に切り替え、再生が途切れず即座に反映されることを確認します。</li>
<li>システム音量と入力ゲインを固定し、再現できる試聴条件を作ります。</li>
</ol>
<h3>初回によくある 3 つの問題</h3>
<ul>
<li><strong>音が出ない</strong>：バックエンド、出力デバイス、サンプルレートを確認し、極端に減衰するエフェクトがないか調べます。</li>
<li><strong>音が小さい・汚い</strong>：まず既定値に戻し、入力ゲインが低すぎるか高すぎるかを確認します。</li>
<li><strong>切り替え時にクリック音</strong>：ゲインを下げ、チェーンを短くし、プラグインやスクリプトを一つずつ切り分けます。</li>
</ul>
<div class="doc-callout">一度に一つの問題だけを調整します。複数を同時に変えると、どの変更が効いたのか判断できません。</div>`
  ],
  interface: [
    `<h3>页面与职责</h3>
<ul>
<li><strong>主页</strong>：引擎连接、音频格式、频谱与电平，用于判断链路是否正常。</li>
<li><strong>效果</strong>：24 个处理单元的参数与启停，单元按前级、经典链、后级分组。</li>
<li><strong>处理链</strong>：实际执行顺序、节点状态与插件插入点。</li>
<li><strong>脚本</strong>：EEL2 编辑、编译与运行观察。</li>
<li><strong>插件</strong>：扫描目录、加载桌面插件、选择插入级。</li>
<li><strong>可视化与设置</strong>：视觉反馈、主题、语言与资源目录。</li>
</ul>
<h3>两个操作习惯</h3>
<ul>
<li>改参数前先确认顶部引擎状态与输出设备；状态异常时调整参数没有意义。</li>
<li>用旁路做 A/B 对比：保持其他条件不变，只切换一个单元。</li>
</ul>`,
    `<h3>Pages and responsibilities</h3>
<ul>
<li><strong>Home</strong>: engine connection, audio format, spectrum, and meters; use it to confirm the chain is alive.</li>
<li><strong>Effects</strong>: parameters and switches for the 24 processors, grouped as pre-stage, classic chain, and post-stage.</li>
<li><strong>Processing chain</strong>: actual execution order, stage status, and plug-in insertion points.</li>
<li><strong>Script</strong>: EEL2 editing, compilation, and runtime observation.</li>
<li><strong>Plug-ins</strong>: scan folders, load desktop plug-ins, and choose an insertion stage.</li>
<li><strong>Visualization and Settings</strong>: visual feedback, theme, language, and resource folders.</li>
</ul>
<h3>Two habits worth keeping</h3>
<ul>
<li>Check the engine status and output device before changing parameters; tuning a disconnected chain is wasted work.</li>
<li>Use bypass for A/B: keep everything else unchanged and toggle one processor.</li>
</ul>`,
    `<h3>各ページの役割</h3>
<ul>
<li><strong>ホーム</strong>：エンジン接続、音声形式、スペクトラム、メーター。経路が正常かを判断します。</li>
<li><strong>エフェクト</strong>：24 の処理ユニットのパラメーターと有効化。前段、クラシックチェーン、後段のグループに分かれます。</li>
<li><strong>処理チェーン</strong>：実際の実行順序、各段の状態、プラグイン挿入位置。</li>
<li><strong>スクリプト</strong>：EEL2 の編集、コンパイル、動作確認。</li>
<li><strong>プラグイン</strong>：フォルダーのスキャン、デスクトップ用プラグインの読み込み、挿入段の選択。</li>
<li><strong>可視化と設定</strong>：映像フィードバック、テーマ、言語、リソースフォルダー。</li>
</ul>
<h3>身につけたい 2 つの習慣</h3>
<ul>
<li>パラメーターを変える前に、上部のエンジン状態と出力デバイスを確認します。接続が切れた状態での調整は無意味です。</li>
<li>バイパスで A/B 比較します。他の条件は固定し、一つのユニットだけを切り替えます。</li>
</ul>`
  ],
  effects: [
    `<h3>处理链中的位置</h3>
<p>24 个单元并非随意堆叠。独立滤波、齿音消除、噪声门、低音单声道与心理声学低音固定在前级；插件 Stage 0 之后是低频搁架与动态均衡；哈斯、空间、激励在经典链之后，等响度补偿与输出级收尾。经典算法链的 12 个单元中，11 个可以在链内重排，输出级固定在末尾。</p>
<h3>按用途选单元</h3>
<ul>
<li><strong>修问题</strong>：噪声门、齿音消除、独立滤波、低音单声道。</li>
<li><strong>改音色</strong>：图形均衡、任意响应 EQ、低频搁架、动态均衡、电子管模拟、激励器。</li>
<li><strong>控动态</strong>：动态压限器、输出级（增益与限幅）。</li>
<li><strong>造空间</strong>：卷积、DDC 空间校正、混响、多声道混响、哈斯环绕、串扰消除、立体声展宽。</li>
<li><strong>做实验</strong>：EEL2 脚本、心理声学低音、等响度补偿。</li>
</ul>
<h3>增益结构</h3>
<p>先让输入信号有足够余量，再逐级提升。每加一个提升类单元，都回头检查输出峰值；长时间贴着 0 dBFS 的素材，后续动态与空间处理几乎没有操作空间。</p>
<div class="doc-callout">建议顺序：去噪、修频响、调动态、加空间、限幅收尾。顺序反过来，通常只是把问题往后推。</div>`,
    `<h3>Where the units sit</h3>
<p>The 24 units are not a flat stack. Standalone filter, de-esser, noise gate, bass mono, and psychoacoustic bass are fixed in the pre-stage; low shelf and dynamic EQ sit after plug-in Stage 0. Haas, spatial, and exciter run after the classic chain, and loudness compensation plus the output stage close the path. Of the 12 classic-chain units, 11 can be reordered; the output stage stays fixed at the end.</p>
<h3>Choosing by task</h3>
<ul>
<li><strong>Fix problems</strong>: noise gate, de-esser, standalone filter, bass mono.</li>
<li><strong>Shape tone</strong>: graphic EQ, arbitrary-response EQ, low shelf, dynamic EQ, tube emulation, exciter.</li>
<li><strong>Control dynamics</strong>: compressor, output stage (gain and limiter).</li>
<li><strong>Create space</strong>: convolution, DDC correction, reverb, multichannel reverb, Haas surround, crossfeed, stereo widening.</li>
<li><strong>Experiment</strong>: EEL2 scripting, psychoacoustic bass, loudness compensation.</li>
</ul>
<h3>Gain structure</h3>
<p>Leave headroom at the input before boosting anything. After each boost stage, check the output peaks again; material that sits close to 0 dBFS leaves almost no room for dynamics and spatial processing downstream.</p>
<div class="doc-callout">A workable order: reduce noise, correct response, shape dynamics, add space, limit last. Reversing it usually just pushes the problem downstream.</div>`,
    `<h3>チェーン内の位置</h3>
<p>24 のユニットは単純な積み重ねではありません。独立フィルター、ディエッサー、ノイズゲート、低音モノラル、心理音響ベースは前段に固定され、低域シェルフとダイナミック EQ はプラグイン Stage 0 の後に位置します。ハース、空間、エキサイターはクラシックチェーンの後、ラウドネス補正と出力段が最後を締めます。クラシックチェーン 12 段のうち 11 段は並べ替え可能で、出力段は末尾に固定されます。</p>
<h3>用途別の選択</h3>
<ul>
<li><strong>問題を直す</strong>：ノイズゲート、ディエッサー、独立フィルター、低音モノラル。</li>
<li><strong>音色を整える</strong>：グラフィック EQ、任意応答 EQ、低域シェルフ、ダイナミック EQ、真空管エミュレーション、エキサイター。</li>
<li><strong>ダイナミクスを制御</strong>：コンプレッサー、出力段（ゲインとリミッター）。</li>
<li><strong>空間を作る</strong>：コンボリューション、DDC 補正、リバーブ、マルチチャンネルリバーブ、ハースサラウンド、クロスフィード、ステレオワイドニング。</li>
<li><strong>実験</strong>：EEL2 スクリプト、心理音響ベース、ラウドネス補正。</li>
</ul>
<h3>ゲイン構成</h3>
<p>入力に十分な余裕を残してから段階的に上げます。ブースト系を追加するたびに出力ピークを確認してください。0 dBFS 付近に張り付く素材では、後段のダイナミクス処理と空間処理に余地が残りません。</p>
<div class="doc-callout">目安の順序：ノイズ低減、周波数補正、ダイナミクス、空間、最後にリミッター。逆にすると問題を後段へ押し出すだけになりがちです。</div>`
  ],
  presets: [
    `<h3>预设、会话与资源的边界</h3>
<ul>
<li>预设保存效果参数组合，不包含插件二进制、IR 或 VDC 文件。</li>
<li>会话记录更完整的工作状态；迁移到另一台设备时，资源路径必须同样可用。</li>
<li>换设备后先加载预设，再逐个确认插件与资源是否就位，避免把“没声”误判成预设损坏。</li>
</ul>
<h3>命名与版本</h3>
<p>按“设备 + 用途”命名，例如“DT990 监听”“笔记本扬声器 夜间”。重大调整另存新版本，保留上一版用于回退，不要覆盖仍在使用中的预设。</p>`,
    `<h3>Presets, sessions, and resources</h3>
<ul>
<li>Presets store effect parameter sets; they do not contain plug-in binaries, IRs, or VDC files.</li>
<li>Sessions capture a broader working state; when moving to another device, resource paths must remain valid.</li>
<li>After switching devices, load the preset and then verify plug-ins and resources one by one, so a missing file is not mistaken for a broken preset.</li>
</ul>
<h3>Naming and versions</h3>
<p>Name by device and use, for example "DT990 monitoring" or "Laptop speakers, night". Save major revisions as a new version and keep the previous one for rollback; do not overwrite a preset that is still in use.</p>`,
    `<h3>プリセット、セッション、リソースの境界</h3>
<ul>
<li>プリセットはエフェクトのパラメーター群を保存します。プラグインのバイナリ、IR、VDC ファイルは含みません。</li>
<li>セッションはより広い作業状態を記録します。別の端末へ移す場合、リソースのパスが同じように有効である必要があります。</li>
<li>端末を変えたら、まずプリセットを読み込み、プラグインとリソースを一つずつ確認します。ファイル欠落をプリセット破損と誤認しないためです。</li>
</ul>
<h3>命名とバージョン</h3>
<p>「デバイス + 用途」で命名します。例：「DT990 モニター」「ノート PC スピーカー 夜間」。大きな変更は別バージョンとして保存し、前の版を戻し用に残します。使用中のプリセットは上書きしないでください。</p>`
  ],
  plugins: [
    `<h3>格式与位数</h3>
<ul>
<li>VST3、CLAP：Windows 与 Linux 桌面版。</li>
<li>VST2：Windows 与 Linux 桌面版。</li>
<li>32 位插件：Windows 上通过 plugin_host_x86 位桥隔离加载，会带来额外处理开销。</li>
</ul>
<h3>插入点</h3>
<p>桌面版提供 4 个插件槽，分布在 5 个插入级：Pre-DSP、Pre-Vendor、Post-Vendor、Post-Reverb、Post-Limiter。放在 Pre-DSP 级会影响后续所有原生单元；放在 Post-Limiter 级则不再受内置限幅保护。</p>
<h3>排查插件问题</h3>
<ol>
<li>扫描不到：确认目录、格式与位数，移除失效路径后重新扫描。</li>
<li>加载后无声：保持旁路，打开插件编辑器检查其内部旁路与输出电平。</li>
<li>周期性爆音或卡顿：先旁路该插件确认是否为原因，再降低其过采样或卷积规模。</li>
</ol>
<div class="doc-callout">插件运行在实时音频路径上，一个高负载插件就可能拖垮整条链。先用旁路确认稳定，再逐步启用。</div>`,
    `<h3>Formats and architectures</h3>
<ul>
<li>VST3 and CLAP: Windows and Linux desktop builds.</li>
<li>VST2: Windows and Linux desktop builds.</li>
<li>32-bit plug-ins load through the plugin_host_x86 bit bridge on Windows and add processing overhead.</li>
</ul>
<h3>Insertion points</h3>
<p>The desktop build provides four plug-in slots across five insertion stages: Pre-DSP, Pre-Vendor, Post-Vendor, Post-Reverb, and Post-Limiter. A plug-in in Pre-DSP affects every native processor after it; one in Post-Limiter is no longer protected by the built-in limiter.</p>
<h3>Troubleshooting</h3>
<ol>
<li>Not found by the scan: verify folder, format, and architecture; remove stale paths and scan again.</li>
<li>Loaded but silent: keep it bypassed, open its editor, and check internal bypass and output level.</li>
<li>Periodic clicks or stalls: bypass the plug-in to confirm the cause, then reduce its oversampling or convolution size.</li>
</ol>
<div class="doc-callout">Plug-ins run on the real-time audio path; one heavy plug-in can compromise the whole chain. Verify stability while bypassed, then enable it.</div>`,
    `<h3>形式とビット数</h3>
<ul>
<li>VST3、CLAP：Windows と Linux のデスクトップ版。</li>
<li>VST2：Windows と Linux のデスクトップ版。</li>
<li>32-bit プラグイン：Windows では plugin_host_x86 ビットブリッジ経由で分離読み込みされ、処理負荷が増えます。</li>
</ul>
<h3>挿入位置</h3>
<p>デスクトップ版は 5 つの挿入段に計 4 スロットを提供します：Pre-DSP、Pre-Vendor、Post-Vendor、Post-Reverb、Post-Limiter。Pre-DSP に置くと後続のネイティブ処理すべてに影響し、Post-Limiter に置くと内蔵リミッターの保護を受けません。</p>
<h3>プラグインのトラブルシューティング</h3>
<ol>
<li>スキャンで見つからない：フォルダー、形式、ビット数を確認し、無効なパスを削除して再スキャンします。</li>
<li>読み込めたが音が出ない：バイパスのままエディターを開き、内部バイパスと出力レベルを確認します。</li>
<li>定期的なクリック音や停止：そのプラグインをバイパスして原因か確認し、オーバーサンプリングやコンボリューションの規模を下げます。</li>
</ol>
<div class="doc-callout">プラグインはリアルタイムの音声経路で動作します。高負荷の一つがチェーン全体を圧迫するため、バイパス状態で安定を確認してから有効にします。</div>`
  ],
  routing: [
    `<h3>后端选择</h3>
<ul>
<li><strong>Windows</strong>：WASAPI 适合普通系统播放；ASIO 需要厂商驱动，延迟更低但占用设备；AuraVAIO 与系统 APO 用于系统级接入。</li>
<li><strong>Linux</strong>：PulseAudio（PipeWire 兼容）通过虚拟声卡或内核回环接入系统播放；ALSA 专家模式直接管理设备。</li>
</ul>
<h3>格式对齐</h3>
<p>设备采样率、声道数与 AuraDSP 当前会话应保持一致。切换后端或设备后，先播放测试音频确认频谱有响应，再继续调整效果。</p>
<h3>无声排查顺序</h3>
<ol>
<li>系统输出设备是否正确。</li>
<li>AuraDSP 是否连接到同一设备。</li>
<li>系统音量与静音状态。</li>
<li>旁路全部效果，再逐个恢复。</li>
<li>检查采样率、声道与独占状态。</li>
</ol>`,
    `<h3>Choosing a backend</h3>
<ul>
<li><strong>Windows</strong>: WASAPI suits regular system playback; ASIO requires the vendor driver, offers lower latency, and takes exclusive control of the device; AuraVAIO and system APO cover system-level routes.</li>
<li><strong>Linux</strong>: PulseAudio (PipeWire compatible) attaches to system playback through a virtual sink or kernel loopback; ALSA expert mode manages the device directly.</li>
</ul>
<h3>Format alignment</h3>
<p>Device sample rate and channel count should match the current AuraDSP session. After switching backend or device, play test audio and confirm the spectrum responds before tuning effects.</p>
<h3>Silence checklist</h3>
<ol>
<li>Is the system output device correct?</li>
<li>Is AuraDSP connected to that same device?</li>
<li>Check system volume and mute state.</li>
<li>Bypass all effects, then restore them one by one.</li>
<li>Verify sample rate, channel count, and exclusive access.</li>
</ol>`,
    `<h3>バックエンドの選択</h3>
<ul>
<li><strong>Windows</strong>：WASAPI は通常のシステム再生向け。ASIO はメーカードライバーが必要で低遅延ですがデバイスを占有します。AuraVAIO とシステム APO はシステムレベルの経路に使います。</li>
<li><strong>Linux</strong>：PulseAudio（PipeWire 互換）は仮想シンクまたはカーネルループバック経由でシステム再生に接続します。ALSA エキスパートモードはデバイスを直接管理します。</li>
</ul>
<h3>形式の整合</h3>
<p>デバイスのサンプルレートとチャンネル数は、現在の AuraDSP セッションと一致させます。バックエンドやデバイスを切り替えたら、まずテスト音声でスペクトラムの反応を確認し、その後にエフェクトを調整します。</p>
<h3>無音時の確認順序</h3>
<ol>
<li>システムの出力デバイスは正しいか。</li>
<li>AuraDSP が同じデバイスに接続されているか。</li>
<li>システム音量とミュート状態。</li>
<li>すべてのエフェクトをバイパスし、一つずつ戻す。</li>
<li>サンプルレート、チャンネル数、排他状態を確認する。</li>
</ol>`
  ],
  'signal-chain': [
    `<h3>实际执行顺序</h3>
<p>桌面端的信号依次经过：独立滤波 → 齿音消除 → 噪声门 → 低音单声道 → 心理声学低音 → 插件 Stage 0 → 低频搁架 → 动态均衡 → 插件 Stage 1 → 经典算法链（11 个可重排单元）→ 插件 Stage 2 → 哈斯环绕 → 空间音效 → 激励器 → 插件 Stage 3 → 等响度补偿 → 限幅器 → 插件 Stage 4。</p>
<h3>可重排范围</h3>
<p>只有经典链内部可以调整顺序；插件插入点固定在上述位置，不能移到链首或限幅器之后。限幅器位于等响度补偿之后，负责最终保护。</p>
<h3>改序后的检查</h3>
<ol>
<li>确认输出峰值没有持续贴近 0 dBFS。</li>
<li>用旁路对比确认顺序变化符合预期。</li>
<li>保存会话，避免下次启动回到默认顺序。</li>
</ol>`,
    `<h3>Actual execution order</h3>
<p>On desktop the signal passes through: standalone filter → de-esser → noise gate → bass mono → psychoacoustic bass → plug-in Stage 0 → low shelf → dynamic EQ → plug-in Stage 1 → classic chain (11 reorderable units) → plug-in Stage 2 → Haas surround → spatial → exciter → plug-in Stage 3 → loudness compensation → limiter → plug-in Stage 4.</p>
<h3>What can move</h3>
<p>Only the classic chain can be reordered. Plug-in insertion points stay at the positions above and cannot move to the head of the chain or after the limiter. The limiter follows loudness compensation and provides final protection.</p>
<h3>After reordering</h3>
<ol>
<li>Confirm output peaks do not sit close to 0 dBFS.</li>
<li>Compare with bypass to verify the new order behaves as expected.</li>
<li>Save the session so the next launch does not revert to the default order.</li>
</ol>`,
    `<h3>実際の実行順序</h3>
<p>デスクトップ版では、信号は次の順に通ります：独立フィルター → ディエッサー → ノイズゲート → 低音モノラル → 心理音響ベース → プラグイン Stage 0 → 低域シェルフ → ダイナミック EQ → プラグイン Stage 1 → クラシックチェーン（並べ替え可能な 11 ユニット）→ プラグイン Stage 2 → ハースサラウンド → 空間エフェクト → エキサイター → プラグイン Stage 3 → ラウドネス補正 → リミッター → プラグイン Stage 4。</p>
<h3>並べ替えできる範囲</h3>
<p>並べ替えできるのはクラシックチェーン内だけです。プラグイン挿入位置は上記の位置に固定され、チェーン先頭やリミッター後ろへは移動できません。リミッターはラウドネス補正の後に位置し、最終保護を担います。</p>
<h3>順序変更後の確認</h3>
<ol>
<li>出力ピークが 0 dBFS 付近に張り付いていないことを確認します。</li>
<li>バイパス比較で、順序変更が期待どおりか確認します。</li>
<li>次回起動時に既定順序へ戻らないよう、セッションを保存します。</li>
</ol>`
  ],
  'eel2-basics': [
    `<h3>脚本结构</h3>
<p>一个脚本至少包含一个执行段。段名以 <code>@</code> 开头，常用的是 <code>@init</code>、<code>@slider</code>、<code>@block</code>、<code>@sample</code>。变量默认是全局的，赋值用 <code>=</code>，语句以分号结束，注释用 <code>//</code>。</p>
<h3>采样值</h3>
<p><code>spl0</code>、<code>spl1</code> 分别是当前左右声道的采样值，<code>srate</code> 是当前采样率。处理立体声素材时两个声道通常要分别计算；只改 spl0 会得到单边效果。</p>
<h3>一个安全的最小脚本</h3>
<pre>@init
  gain = 1;

@sample
  spl0 *= gain;
  spl1 *= gain;</pre>
<p>先在固定增益下确认脚本能编译、能出声，再引入参数与滤波状态。不要在第一次运行时就加入复杂循环。</p>`,
    `<h3>Script structure</h3>
<p>A script needs at least one execution section. Section names start with <code>@</code>; the common ones are <code>@init</code>, <code>@slider</code>, <code>@block</code>, and <code>@sample</code>. Variables are global by default, assignment uses <code>=</code>, statements end with a semicolon, and comments start with <code>//</code>.</p>
<h3>Sample values</h3>
<p><code>spl0</code> and <code>spl1</code> are the current left and right samples; <code>srate</code> is the current sample rate. Stereo material usually needs both channels processed; touching only spl0 produces a one-sided effect.</p>
<h3>A safe minimal script</h3>
<pre>@init
  gain = 1;

@sample
  spl0 *= gain;
  spl1 *= gain;</pre>
<p>First confirm the script compiles and passes audio at a fixed gain, then add parameters and filter state. Do not start with complex loops.</p>`,
    `<h3>スクリプトの構造</h3>
<p>スクリプトには少なくとも 1 つの実行セクションが必要です。セクション名は <code>@</code> で始まり、通常は <code>@init</code>、<code>@slider</code>、<code>@block</code>、<code>@sample</code> を使います。変数は既定でグローバル、代入は <code>=</code>、文はセミコロンで終わり、コメントは <code>//</code> です。</p>
<h3>サンプル値</h3>
<p><code>spl0</code> と <code>spl1</code> は現在の左右サンプル、<code>srate</code> は現在のサンプルレートです。ステレオ素材では通常どちらも処理します。spl0 だけを変更すると片側だけの効果になります。</p>
<h3>安全な最小スクリプト</h3>
<pre>@init
  gain = 1;

@sample
  spl0 *= gain;
  spl1 *= gain;</pre>
<p>まず固定ゲインでコンパイルと出力を確認し、その後にパラメーターやフィルター状態を追加します。最初から複雑なループを入れないでください。</p>`
  ],
  'eel2-sections': [
    `<h3>执行频率</h3>
<ul>
<li><code>@init</code>：脚本加载时执行一次，用于初始化常量、状态与计数器。</li>
<li><code>@slider</code>：界面参数变化时执行，把用户值换算成系数。</li>
<li><code>@block</code>：每个音频块执行一次，适合按块更新缓存或做慢速控制。</li>
<li><code>@sample</code>：每个采样执行，只保留必须逐采样的运算。</li>
</ul>
<h3>状态与顺序</h3>
<p>四个段共享同一组变量。典型做法是在 <code>@init</code> 中把滤波器状态清零，在 <code>@slider</code> 中重算系数，在 <code>@sample</code> 中只做递推。把系数计算放进 <code>@sample</code>，在 48 kHz 下每秒会多执行数万次。</p>`,
    `<h3>Execution frequency</h3>
<ul>
<li><code>@init</code>: runs once when the script loads; initialize constants, state, and counters.</li>
<li><code>@slider</code>: runs when a UI parameter changes; convert user values into coefficients.</li>
<li><code>@block</code>: runs once per audio block; suitable for block-rate caches or slow control updates.</li>
<li><code>@sample</code>: runs per sample; keep only work that truly needs sample-rate execution.</li>
</ul>
<h3>State and ordering</h3>
<p>All four sections share the same variables. A typical split clears filter state in <code>@init</code>, recalculates coefficients in <code>@slider</code>, and leaves only the recurrence in <code>@sample</code>. Coefficient math inside <code>@sample</code> runs tens of thousands of extra times per second at 48 kHz.</p>`,
    `<h3>実行頻度</h3>
<ul>
<li><code>@init</code>：スクリプト読み込み時に 1 回。定数、状態、カウンターを初期化します。</li>
<li><code>@slider</code>：UI パラメーター変更時に実行。ユーザー値を係数へ変換します。</li>
<li><code>@block</code>：音声ブロックごとに 1 回。ブロック単位のキャッシュや低速な制御更新に適します。</li>
<li><code>@sample</code>：サンプルごとに実行。サンプルレートで必要な演算だけを残します。</li>
</ul>
<h3>状態と順序</h3>
<p>4 つのセクションは同じ変数を共有します。典型的には <code>@init</code> でフィルター状態を初期化し、<code>@slider</code> で係数を再計算し、<code>@sample</code> には漸化式だけを残します。係数計算を <code>@sample</code> に置くと、48 kHz では毎秒数万回の余分な実行になります。</p>`
  ],
  'eel2-functions': [
    `<h3>可用值的确认方式</h3>
<p>不同宿主暴露的寄存器并不完全相同。AuraDSP 中可以直接使用 <code>spl0</code>、<code>spl1</code> 与 <code>srate</code>；数学函数（如 <code>abs</code>、<code>min</code>、<code>max</code>、<code>sin</code>、<code>cos</code>）沿用 EEL2 的常用集合。具体列表以编辑器内置手册为准。</p>
<h3>移植他人脚本</h3>
<ol>
<li>先注释掉所有 UI、文件与宿主扩展调用。</li>
<li>保留核心 DSP 部分，确认能编译并出声。</li>
<li>再逐项恢复参数与扩展功能，每恢复一项验证一次。</li>
</ol>
<div class="doc-callout">遇到 AuraDSP 未提供的变量时，脚本会编译失败或静默不工作。不要凭其他宿主的经验假设它一定存在。</div>`,
    `<h3>Confirming what is available</h3>
<p>Registers differ between hosts. In AuraDSP you can use <code>spl0</code>, <code>spl1</code>, and <code>srate</code> directly; math functions such as <code>abs</code>, <code>min</code>, <code>max</code>, <code>sin</code>, and <code>cos</code> follow the common EEL2 set. The built-in editor manual is the reference for the exact list.</p>
<h3>Porting scripts</h3>
<ol>
<li>Comment out all UI, file, and host-extension calls.</li>
<li>Keep the core DSP and confirm it compiles and passes audio.</li>
<li>Restore parameters and extensions one item at a time, verifying after each step.</li>
</ol>
<div class="doc-callout">When AuraDSP does not provide a variable, a script either fails to compile or silently does nothing. Do not assume it exists based on another host.</div>`,
    `<h3>利用可能な値の確認</h3>
<p>公開されるレジスターはホストごとに異なります。AuraDSP では <code>spl0</code>、<code>spl1</code>、<code>srate</code> を直接利用できます。<code>abs</code>、<code>min</code>、<code>max</code>、<code>sin</code>、<code>cos</code> などの数学関数は EEL2 の一般的な集合に従います。正確な一覧はエディター内蔵マニュアルを参照してください。</p>
<h3>他者のスクリプトを移植する</h3>
<ol>
<li>UI、ファイル、ホスト拡張の呼び出しをすべてコメントアウトします。</li>
<li>中核の DSP だけを残し、コンパイルと出力を確認します。</li>
<li>パラメーターと拡張機能を一つずつ戻し、その都度確認します。</li>
</ol>
<div class="doc-callout">AuraDSP にない変数を使うと、コンパイルエラーになるか無言で動作しません。他のホストの経験から存在を仮定しないでください。</div>`
  ],
  'eel2-example': [
    `<h3>避免突变：一阶平滑</h3>
<p>直接给增益赋值会产生阶跃，听感上是“啪”的一声。用一阶平滑让当前值逐步逼近目标值，可以明显减少切换噪声：</p>
<pre>@init
  target = 0.7;
  gain = 0.7;

@sample
  gain += (target - gain) * 0.002;
  spl0 *= gain;
  spl1 *= gain;</pre>
<p>系数 0.002 在 48 kHz 下对应几十毫秒的过渡。调整增益时仍要观察输出电平，平滑只能消除阶跃，不能防止持续过载。</p>
<h3>dB 与线性增益</h3>
<p>界面上的 dB 值需要换算成线性系数后再相乘：<code>linear = 10 ^ (dB / 20)</code>。例如 -6 dB 约为 0.501，+3.5 dB 约为 1.5。</p>`,
    `<h3>Avoiding steps with one-pole smoothing</h3>
<p>Assigning a gain directly creates a step, which is audible as a click. A one-pole smoother moves the current value toward the target and greatly reduces switching noise:</p>
<pre>@init
  target = 0.7;
  gain = 0.7;

@sample
  gain += (target - gain) * 0.002;
  spl0 *= gain;
  spl1 *= gain;</pre>
<p>At 48 kHz the 0.002 coefficient gives a transition on the order of tens of milliseconds. Keep watching output levels while changing gain; smoothing removes the step but does not prevent sustained overload.</p>
<h3>dB and linear gain</h3>
<p>Convert UI dB values into a linear factor before multiplying: <code>linear = 10 ^ (dB / 20)</code>. For example, -6 dB is about 0.501 and +3.5 dB is about 1.5.</p>`,
    `<h3>段差を避ける一次平滑</h3>
<p>ゲインを直接代入するとステップが生じ、「パチッ」という音になります。一次平滑で現在値を目標値へ近づけると、切り替えノイズを大幅に減らせます。</p>
<pre>@init
  target = 0.7;
  gain = 0.7;

@sample
  gain += (target - gain) * 0.002;
  spl0 *= gain;
  spl1 *= gain;</pre>
<p>48 kHz では係数 0.002 が数十ミリ秒の遷移に相当します。ゲイン変更時は出力レベルも確認してください。平滑化は段差を消しますが、持続的な過負荷は防げません。</p>
<h3>dB と線形ゲイン</h3>
<p>UI の dB 値は線形係数に変換してから乗算します：<code>linear = 10 ^ (dB / 20)</code>。例えば -6 dB は約 0.501、+3.5 dB は約 1.5 です。</p>`
  ],
  'eel2-debug': [
    `<h3>按段隔离</h3>
<p>先只保留 <code>@init</code> 与一个直通的 <code>@sample</code>，确认脚本能编译、能出声；然后一次加回一段逻辑。问题出现的那一步就是范围，不需要同时猜测多个原因。</p>
<h3>常见症状对照</h3>
<ul>
<li><strong>无声</strong>：脚本被旁路、采样值被写成 0、或增益系数为负/为零。</li>
<li><strong>爆音或咔嗒</strong>：参数发生阶跃，加入平滑；或状态变量没有在 <code>@init</code> 初始化。</li>
<li><strong>负载过高</strong>：<code>@sample</code> 中有循环、除法或复杂函数，把它们移到 <code>@block</code> 或提前算好。</li>
<li><strong>只影响一边</strong>：只处理了 spl0，确认是否有意为之。</li>
</ul>`,
    `<h3>Isolate by section</h3>
<p>Start with only <code>@init</code> and a pass-through <code>@sample</code>; confirm the script compiles and passes audio. Add one piece of logic back at a time. The step where the problem appears defines the scope, and you avoid guessing at several causes at once.</p>
<h3>Symptom reference</h3>
<ul>
<li><strong>Silence</strong>: the script is bypassed, the sample value is written as zero, or the gain coefficient is zero or negative.</li>
<li><strong>Clicks or pops</strong>: a parameter steps; add smoothing. Or a state variable was not initialized in <code>@init</code>.</li>
<li><strong>High load</strong>: <code>@sample</code> contains loops, divisions, or heavy functions; move them to <code>@block</code> or precompute them.</li>
<li><strong>Only one side changes</strong>: only spl0 is processed; confirm that is intentional.</li>
</ul>`,
    `<h3>セクション単位で切り分ける</h3>
<p>まず <code>@init</code> と素通しの <code>@sample</code> だけにし、コンパイルと出力を確認します。その後、ロジックを一度に一つだけ戻します。問題が出た段階が範囲であり、複数の原因を同時に推測する必要はありません。</p>
<h3>症状別の確認</h3>
<ul>
<li><strong>無音</strong>：スクリプトがバイパスされている、サンプル値を 0 にしている、ゲイン係数が 0 または負になっている。</li>
<li><strong>クリックやポップ</strong>：パラメーターがステップ変化しているので平滑化する。または状態変数が <code>@init</code> で初期化されていない。</li>
<li><strong>負荷が高い</strong>：<code>@sample</code> にループ、除算、重い関数があるので <code>@block</code> へ移すか事前計算する。</li>
<li><strong>片側だけ変わる</strong>：spl0 だけを処理している。意図どおりか確認する。</li>
</ul>`
  ],
  'eel2-compat': [
    `<h3>通常可以直接移植的部分</h3>
<ul>
<li>数值表达式、条件与基本数学函数。</li>
<li><code>@init</code>、<code>@block</code>、<code>@sample</code> 的音频处理骨架。</li>
<li>基于 spl0 / spl1 的单声道与立体声运算。</li>
</ul>
<h3>通常不能直接移植的部分</h3>
<ul>
<li>图形界面与鼠标交互。</li>
<li>文件读写、网络等宿主扩展。</li>
<li>其他宿主私有的寄存器与多通道变量。</li>
</ul>
<div class="doc-callout">移植时先让 DSP 在 AuraDSP 中出声，再决定哪些外围功能需要重写。</div>`,
    `<h3>Usually portable</h3>
<ul>
<li>Numeric expressions, conditionals, and basic math functions.</li>
<li>The audio skeleton built from <code>@init</code>, <code>@block</code>, and <code>@sample</code>.</li>
<li>Mono and stereo arithmetic based on spl0 / spl1.</li>
</ul>
<h3>Usually not portable</h3>
<ul>
<li>Graphical UI and mouse interaction.</li>
<li>Host extensions such as file or network access.</li>
<li>Host-private registers and multichannel variables.</li>
</ul>
<div class="doc-callout">First make the DSP pass audio in AuraDSP, then decide which peripheral features need to be rewritten.</div>`,
    `<h3>通常そのまま移植できる部分</h3>
<ul>
<li>数値式、条件分岐、基本的な数学関数。</li>
<li><code>@init</code>、<code>@block</code>、<code>@sample</code> で構成される音声処理の骨格。</li>
<li>spl0 / spl1 に基づくモノラルとステレオの演算。</li>
</ul>
<h3>通常そのままでは移植できない部分</h3>
<ul>
<li>グラフィカル UI とマウス操作。</li>
<li>ファイル入出力やネットワークなどのホスト拡張。</li>
<li>他ホスト固有のレジスターとマルチチャンネル変数。</li>
</ul>
<div class="doc-callout">まず DSP が AuraDSP で音を出せるようにし、その後に外周機能の書き換え要否を判断します。</div>`
  ],
  visualization: [
    `<h3>页面构成</h3>
<ul>
<li>频谱：FFT 结果，用来比较处理前后各频段的相对变化。</li>
<li>波形与电平：观察峰值、削波与静音。</li>
<li>多声道电平：定位声道不平衡或路由错误。</li>
<li>MilkDrop 风格画面：音频响应式视觉反馈，预设与桥接能力随发行构建而定。</li>
</ul>
<h3>使用建议</h3>
<p>可视化用于快速判断“有没有信号、是否过载”，不用于精确测量。需要量化时回到频谱与电平读数。若画面帧率下降，关闭可视化页面不会中断音频处理。</p>`,
    `<h3>What the page shows</h3>
<ul>
<li>Spectrum: FFT output for comparing relative band changes before and after processing.</li>
<li>Waveform and meters: spotting peaks, clipping, and silence.</li>
<li>Multi-channel meters: locating channel imbalance or routing mistakes.</li>
<li>MilkDrop-style visuals: audio-reactive feedback; presets and bridge support depend on the release build.</li>
</ul>
<h3>How to use it</h3>
<p>Visualization answers "is there signal, and is it overloaded?"; it is not a measurement tool. Use the spectrum and meter readouts when you need numbers. If the frame rate drops, closing the visualization page does not interrupt audio processing.</p>`,
    `<h3>ページの構成</h3>
<ul>
<li>スペクトラム：FFT の結果。処理前後の帯域変化の比較に使います。</li>
<li>波形とメーター：ピーク、クリッピング、無音の確認。</li>
<li>マルチチャンネルメーター：チャンネル間の不平衡やルーティングミスの特定。</li>
<li>MilkDrop 風の映像：音声に反応するフィードバック。プリセットとブリッジ対応はリリース構成によります。</li>
</ul>
<h3>使い方</h3>
<p>可視化は「信号があるか、過負荷か」を素早く判断するためのもので、精密測定には向きません。数値が必要なときはスペクトラムとメーターの表示を使います。フレームレートが落ちても、可視化ページを閉じれば音声処理は中断しません。</p>`
  ],
  resources: [
    `<h3>资源类型</h3>
<ul>
<li><strong>IR</strong>：卷积混响使用的脉冲响应文件。</li>
<li><strong>VDC</strong>：耳机空间校正数据，用于 DDC 空间校正单元。</li>
<li><strong>脚本</strong>：EEL2 示例，可在脚本页打开后修改。</li>
</ul>
<h3>版本与迁移</h3>
<p>资源包按独立版本线发布。升级 AuraDSP 或迁移设备后，先在设置中确认资源目录，再重新扫描；预设只保存资源引用，不包含资源文件本身。</p>
<div class="doc-callout">加载失败时依次检查：目录是否正确、文件是否完整、当前构建是否支持该资源类型。</div>
<h3>AutoEQ 与任意响应 EQ</h3>
<p>AutoEQ 按耳机型号提供频响校正曲线。需要校正时，从 AutoEQ 在线数据库或项目结果中下载对应型号的 GraphicEQ 文本，再在「任意响应 EQ」中导入；该单元以 8192 点 FIR 卷积应用曲线。曲线与型号绑定，不要套用到差异较大的设备上。</p>
<div class="doc-callout">AutoEQ 为第三方项目，与 AuraDSP 无隶属关系；曲线数据的版权与使用条件归原作者及测量来源所有。离线环境可先下载曲线文件再导入；官网下载页的资源区提供入口。</div>`,
    `<h3>Resource types</h3>
<ul>
<li><strong>IR</strong>: impulse responses used by convolution reverb.</li>
<li><strong>VDC</strong>: headphone spatial correction data used by the DDC correction unit.</li>
<li><strong>Scripts</strong>: EEL2 examples that can be opened and edited on the Script page.</li>
</ul>
<h3>Versions and migration</h3>
<p>Resource packs follow a separate version line. After upgrading AuraDSP or moving to another device, confirm the resource folder in Settings and rescan. Presets store references only; they do not contain the resource files.</p>
<div class="doc-callout">On load failure, check in order: the folder path, file integrity, and whether the current build supports that resource type.</div>
<h3>AutoEQ and arbitrary-response EQ</h3>
<p>AutoEQ publishes frequency-response correction curves per headphone model. Download the GraphicEQ text for your model from the AutoEQ database or project results, then import it into arbitrary-response EQ, which applies the curve as an 8192-point FIR convolution. Curves are model-specific; do not apply one to a substantially different device.</p>
<div class="doc-callout">AutoEQ is a third-party project with no affiliation with AuraDSP; copyright and usage terms for curve data belong to the original authors and measurement sources. When offline, download the curve file first and import it later; the resource area on the download page provides an entry point.</div>`,
    `<h3>リソースの種類</h3>
<ul>
<li><strong>IR</strong>：コンボリューションリバーブが使うインパルスレスポンス。</li>
<li><strong>VDC</strong>：DDC 補正ユニットが使うヘッドホン空間補正データ。</li>
<li><strong>スクリプト</strong>：スクリプトページで開いて編集できる EEL2 の例。</li>
</ul>
<h3>バージョンと移行</h3>
<p>リソースパックは独立したバージョン線で配布されます。AuraDSP の更新や端末の移行後は、設定でリソースフォルダーを確認して再スキャンします。プリセットは参照だけを保存し、リソースファイル自体は含みません。</p>
<div class="doc-callout">読み込みに失敗したら、フォルダーのパス、ファイルの完全性、使用中のビルドがその種類に対応しているかを順に確認します。</div>
<h3>AutoEQ と任意応答 EQ</h3>
<p>AutoEQ はヘッドホン機種ごとの周波数特性補正カーブを提供します。補正が必要な場合は、AutoEQ のオンラインデータベースまたはプロジェクトの公開結果から該当機種の GraphicEQ テキストをダウンロードし、「任意応答 EQ」に読み込みます。このユニットは 8192 点の FIR コンボリューションとしてカーブを適用します。カーブは機種固有のため、特性が大きく異なる機器へ流用しないでください。</p>
<div class="doc-callout">AutoEQ は第三者のプロジェクトであり、AuraDSP とは提携関係にありません。カーブデータの著作権と利用条件は原作者および測定元に帰属します。オフライン時は先にカーブをダウンロードしてから読み込んでください。ダウンロードページのリソース欄に入口があります。</div>`
  ],
  'windows-requirements': [
    `<h3>安装方式</h3>
<ul>
<li><strong>安装包</strong>：适合常规使用，包含开始菜单入口与卸载信息。</li>
<li><strong>便携版</strong>：不写入系统目录，适合试用或多版本共存。</li>
</ul>
<h3>权限</h3>
<p>安装向导弹出管理员权限时，通常是在安装 ASIO 或虚拟音频驱动、写入全用户目录。拒绝提权时，需要管理员权限的组件不会安装；目标目录不可写时安装会直接失败，不会静默降级。</p>
<h3>驱动说明</h3>
<ul>
<li>ASIO：先安装音频接口厂商提供的驱动。</li>
<li>AuraVAIO：随发行版本提供的虚拟音频设备，安装后需在系统中确认它已出现。</li>
<li>系统 APO：用于系统级接入，具体能力以当前发行版本说明为准。</li>
</ul>`,
    `<h3>Installation options</h3>
<ul>
<li><strong>Installer</strong>: for regular use, with Start menu entries and uninstall information.</li>
<li><strong>Portable build</strong>: does not write into system folders; suitable for trials or side-by-side versions.</li>
</ul>
<h3>Permissions</h3>
<p>When the installer requests administrator rights, it is usually installing ASIO or a virtual audio driver, or writing to an all-users folder. If elevation is declined, components that need it are not installed; if the target folder is not writable, installation fails instead of silently degrading.</p>
<h3>Drivers</h3>
<ul>
<li>ASIO: install the audio interface vendor driver first.</li>
<li>AuraVAIO: a virtual audio device shipped with the release; confirm it appears in the system after installation.</li>
<li>System APO: used for system-level routing; exact capabilities follow the current release notes.</li>
</ul>`,
    `<h3>インストール方法</h3>
<ul>
<li><strong>インストーラー</strong>：通常利用向け。スタートメニューの項目とアンインストール情報を含みます。</li>
<li><strong>ポータブル版</strong>：システムフォルダーへ書き込まず、試用や複数バージョンの併存に適します。</li>
</ul>
<h3>権限</h3>
<p>インストーラーが管理者権限を求めるのは、ASIO や仮想オーディオドライバーの導入、全ユーザー向けフォルダーへの書き込み時です。昇格を拒否した場合、必要なコンポーネントはインストールされません。書き込み不可のフォルダーでは、暗黙に劣化せずインストールが失敗します。</p>
<h3>ドライバー</h3>
<ul>
<li>ASIO：オーディオインターフェースのメーカードライバーを先に導入します。</li>
<li>AuraVAIO：リリースに同梱される仮想オーディオデバイス。導入後にシステムへ表示されることを確認します。</li>
<li>システム APO：システムレベルの経路に使用します。詳細は現在のリリースノートに従います。</li>
</ul>`
  ],
  'linux-install': [
    `<h3>包格式</h3>
<ul>
<li><strong>deb</strong>：适用于 Debian、Ubuntu 及其衍生发行版。</li>
<li><strong>AppImage</strong>：单文件，赋予执行权限后直接运行，适合不便安装软件包的场景。</li>
<li><strong>tar.gz</strong>：解压后从目录运行，便于检查文件组成或并行保留多个版本。</li>
</ul>
<h3>常用命令</h3>
<pre># deb
sudo apt install ./auradsp-*.deb

# AppImage
chmod +x AuraDSP-*.AppImage
./AuraDSP-*.AppImage</pre>
<p>包名以实际下载文件为准。运行前确认 PipeWire 或 PulseAudio 服务正常；ALSA 专家模式需要当前用户具备音频设备访问权限。</p>`,
    `<h3>Package formats</h3>
<ul>
<li><strong>deb</strong>: for Debian, Ubuntu, and their derivatives.</li>
<li><strong>AppImage</strong>: a single file; make it executable and run it, useful when installing packages is inconvenient.</li>
<li><strong>tar.gz</strong>: extract and run from the folder, useful for inspecting contents or keeping multiple versions side by side.</li>
</ul>
<h3>Typical commands</h3>
<pre># deb
sudo apt install ./auradsp-*.deb

# AppImage
chmod +x AuraDSP-*.AppImage
./AuraDSP-*.AppImage</pre>
<p>Use the actual downloaded file names. Before starting, confirm PipeWire or PulseAudio is running; ALSA expert mode requires the current user to have access to the audio device.</p>`,
    `<h3>パッケージ形式</h3>
<ul>
<li><strong>deb</strong>：Debian、Ubuntu とその派生向け。</li>
<li><strong>AppImage</strong>：単一ファイル。実行権限を付けて直接起動でき、パッケージ導入が難しい場面に適します。</li>
<li><strong>tar.gz</strong>：展開してフォルダーから実行。内容の確認や複数バージョンの併存に便利です。</li>
</ul>
<h3>よく使うコマンド</h3>
<pre># deb
sudo apt install ./auradsp-*.deb

# AppImage
chmod +x AuraDSP-*.AppImage
./AuraDSP-*.AppImage</pre>
<p>パッケージ名は実際にダウンロードしたファイルに合わせてください。起動前に PipeWire または PulseAudio が動作していることを確認します。ALSA エキスパートモードでは、現在のユーザーに音声デバイスへのアクセス権が必要です。</p>`
  ],
  'android-install': [
    `<h3>Root 版组成</h3>
<ul>
<li>Root 经典：Root 管理器模块（AIDL effects HAL）把处理接入系统音频链路。</li>
<li>Root 增强：随包的 root 守护进程按名单 attach 到目标应用，不使用模块。</li>
<li>控制端 APK：参数、效果与状态界面，两种形态共用。</li>
</ul>
<h3>版本匹配</h3>
<p>模块、守护进程与 APK 应来自同一次发行。混装不同版本可能造成服务能启动但参数不生效。升级时先更新模块并重启，再更新 APK。</p>
<h3>无法启动时</h3>
<ol>
<li>经典形态：在 Root 管理器中确认模块已启用且重启已生效。</li>
<li>增强形态：确认守护进程已启动、目标应用在名单中，且会话可 attach。</li>
<li>检查系统是否阻止了音频相关服务。</li>
<li>查看 Root 管理器与系统日志，再到项目 Issues 检索同类设备。</li>
</ol>
<div class="doc-callout">修改系统音频链路前请确认可以恢复设备；研究版不承诺在所有设备与系统镜像上可用。</div>`,
    `<h3>What the Root edition contains</h3>
<ul>
<li>Root classic: a Root manager module (AIDL effects HAL) that connects processing to the system audio path.</li>
<li>Root enhanced: a bundled root daemon that attaches to selected apps per session, with no module.</li>
<li>A control APK for parameters, effects, and status, shared by both forms.</li>
</ul>
<h3>Version matching</h3>
<p>The module, daemon, and APK should come from the same release. Mixing versions can leave the service running while parameters have no effect. When upgrading, update the module and reboot first, then update the APK.</p>
<h3>If it does not start</h3>
<ol>
<li>Classic form: confirm the module is enabled in the Root manager and the reboot took effect.</li>
<li>Enhanced form: confirm the daemon is running, the target app is allow-listed, and the session can attach.</li>
<li>Check whether the system blocks the audio service.</li>
<li>Review Root manager and system logs, then search the issue tracker for the same device.</li>
</ol>
<div class="doc-callout">Make sure the device is recoverable before changing the system audio path. The research edition does not promise support for every device and system image.</div>`,
    `<h3>Root 版の構成</h3>
<ul>
<li>Root クラシック：Root 管理アプリのモジュール（AIDL effects HAL）が処理をシステムの音声経路へ接続します。</li>
<li>Root 拡張：同梱の root デーモンが対象アプリへセッション単位で attach し、モジュールを使いません。</li>
<li>制御用 APK：パラメーター、エフェクト、状態の画面。両形態で共用します。</li>
</ul>
<h3>バージョンの一致</h3>
<p>モジュール、デーモン、APK は同じリリースのものを使います。異なるバージョンを混在させると、サービスは起動してもパラメーターが反映されないことがあります。更新時は先にモジュールを更新して再起動し、その後 APK を更新します。</p>
<h3>起動しない場合</h3>
<ol>
<li>クラシック形態：Root 管理アプリでモジュールが有効になり、再起動が反映されたか確認します。</li>
<li>拡張形態：デーモンが起動し、対象アプリがリストにあり、セッションが attach できるか確認します。</li>
<li>システムが音声関連サービスを妨げていないか確認します。</li>
<li>Root 管理アプリとシステムのログを確認し、プロジェクトの Issues で同じ端末の事例を検索します。</li>
</ol>
<div class="doc-callout">システムの音声経路を変更する前に、端末を復元できることを確認してください。研究版はすべての端末とシステムイメージでの動作を保証しません。</div>`
  ],
  'capability-matrix': [
    `<h3>发行与包格式</h3>
<ul>
<li>桌面版 v0.1.0（即将发布）：Windows 安装包与便携版；Linux deb、AppImage 与 tar.gz。</li>
<li>Android 应用 v0.1.0（即将发布）：Rootless APK（普通独占 / 附加 / Shizuku / 系统全局）。</li>
<li>Android Root 独立版本线首版 v0.1.0（即将发布）：经典形态为 AIDL effects HAL（支持多声道 / 多采样率）；增强形态经 root 守护进程按应用接入。</li>
</ul>
<h3>口径说明</h3>
<p>“即将发布”指首个正式版正在筹备、尚未从 Releases 提供；“可用”表示功能已可用，但设备兼容范围随系统环境变化；“开发中”表示代码推进中，能力与接口都可能变化。</p>`,
    `<h3>Releases and package formats</h3>
<ul>
<li>Desktop v0.1.0 (coming soon): Windows installer and portable build; Linux deb, AppImage, and tar.gz.</li>
<li>Android app v0.1.0 (coming soon): Rootless APK (Plain exclusive / Attach / Shizuku / System-wide).</li>
<li>Android Root follows an independent version line (first release v0.1.0, coming soon): classic form is the AIDL effects HAL (multichannel / multirate); enhanced form attaches per app through a root daemon.</li>
</ul>
<h3>How to read the labels</h3>
<p>"Coming soon" means the first stable release is in preparation and not yet available from Releases. "Available" means the feature works, though device compatibility varies by system environment. "In development" means the code is moving and both capabilities and interfaces can change.</p>`,
    `<h3>リリースとパッケージ形式</h3>
<ul>
<li>デスクトップ版 v0.1.0（近日公開）：Windows インストーラーとポータブル版、Linux deb・AppImage・tar.gz。</li>
<li>Android アプリ v0.1.0（近日公開）：Rootless APK（通常独占 / アタッチ / Shizuku / システム全域）。</li>
<li>Android Root は独立バージョン線の初版 v0.1.0（近日公開）：クラシック形態は AIDL effects HAL（マルチチャンネル / マルチレート対応）、拡張形態は root デーモン経由でアプリ単位に attach します。</li>
</ul>
<h3>表記の意味</h3>
<p>「近日公開」は最初の正式版を準備中で、まだ Releases から取得できない状態を指します。「利用可能」は機能が利用できる状態で、端末互換範囲はシステム環境により変わります。「開発中」はコードが進行中で機能とインターフェースの双方が変わり得る状態です。</p>`
  ],
  'android-roadmap': [
    `<h3>阶段验收</h3>
<ul>
<li>M-A1 HAL 单核统一：HAL 与 App 内置引擎共用 engine/ 唯一内核与参数通道（2026-12-04 已完成）。</li>
<li>M-A2 的验收标准是应用可安装、资源可解包、文件可导入、前台服务可启动。</li>
<li>M-A3 的验收标准是播放捕获、原生 DSP 与输出环路连通，且无需 Root。</li>
<li>M-A4 的验收标准是 Root 与 Rootless 两种形态切换时参数与资源不丢失。</li>
</ul>
<h3>为什么分两条线</h3>
<p>Root 版通过 AIDL effects HAL 接入系统音频，覆盖面广但依赖设备环境；Rootless 版在应用会话内处理，部署门槛低，但受播放捕获能力约束。两条线共享同一引擎内核，M-A1 负责统一参数通道。</p>`,
    `<h3>Stage acceptance</h3>
<ul>
<li>M-A1 HAL single-core unification: the HAL and in-app engine share the engine/ core and parameter channel (completed 2026-12-04).</li>
<li>M-A2 is accepted when the app installs, resources unpack, files import, and the foreground service starts.</li>
<li>M-A3 is accepted when playback capture, native DSP, and the output loop connect without Root.</li>
<li>M-A4 is accepted when switching between Root and Rootless keeps parameters and resources intact.</li>
</ul>
<h3>Why two lines</h3>
<p>The Root edition attaches to system audio through the AIDL effects HAL: broad coverage, but dependent on the device environment. The Rootless edition processes inside the app session: a lower deployment barrier, but constrained by playback-capture capabilities. Both share one engine core; M-A1 has unified the parameter channel.</p>`,
    `<h3>段階ごとの受け入れ条件</h3>
<ul>
<li>M-A1 HAL 単一コア統合：HAL とアプリ内エンジンが engine/ のコアとパラメーターチャネルを共有（2026-12-04 完了）。</li>
<li>M-A2 は、アプリのインストール、リソース展開、ファイル取り込み、フォアグラウンドサービスの起動ができた時点で受け入れます。</li>
<li>M-A3 は、再生キャプチャ、ネイティブ DSP、出力ループが Root なしで接続できた時点で受け入れます。</li>
<li>M-A4 は、Root 版と Rootless 版の切り替えでパラメーターとリソースが失われない時点で受け入れます。</li>
</ul>
<h3>2 つのラインに分ける理由</h3>
<p>Root 版は AIDL effects HAL 経由でシステム音声に接続し、適用範囲は広いものの端末環境に依存します。Rootless 版はアプリのセッション内で処理し、導入の敷居は低いものの再生キャプチャの能力に制約されます。両者は同じエンジンコアを共有し、M-A1 でパラメーターチャネルを統合済みです。</p>`
  ]
};
