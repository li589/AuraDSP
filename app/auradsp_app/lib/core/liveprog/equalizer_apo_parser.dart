/*
 * equalizer_apo_parser.dart — EqualizerAPO / Peace TXT 纯 Dart 规范解析器
 *
 * 遵循 Clean-Room 原则自研实现，解析 Equalizer APO / Peace 生成的 .txt 均衡配置文件：
 * - Channel: all / L / R / C / LFE / RL / RR / SL / SR 路由指令（未知标识符整段跳过）
 * - Preamp: -X.X dB 前级增益（全局 all + 单声道）
 * - Filter [N]: ON/OFF [PK|LSC|HSC|LP|HP|BP|NO] Fc [Freq] Hz [Gain [Gain] dB] [Q [Q]]
 * - Device: / Include: / Copy: 不受支持 → 处置策略由 [ApoDirectivePolicy] 决定
 *
 * 导入口径（2026-12-21 owner 裁定，ADR-016）：拿不准的行宁可跳过并逐条记 issue；
 * 作用域指令由调用方选策略（丢弃之后内容 / 丢弃作用域内容 / 无视限定词）；
 * 多声道配置由生成器转成多声道脚本（`liveprog.mc`）。
 * 数值合法域见 [EqualizerApoParser]。
 */

/// 滤波器类型
enum ApoFilterType {
  peaking('PK', 'Peaking EQ'),
  lowShelf('LSC', 'Low Shelf'),
  highShelf('HSC', 'High Shelf'),
  lowPass('LP', 'Low Pass'),
  highPass('HP', 'High Pass'),
  bandPass('BP', 'Band Pass'),
  notch('NO', 'Notch Filter');

  final String code;
  final String displayName;
  const ApoFilterType(this.code, this.displayName);

  /// 不认识的代码返回 null——调用方必须跳过该行，不得回退成 peaking。
  static ApoFilterType? fromCode(String code) {
    final upper = code.toUpperCase();
    for (final t in values) {
      if (t.code == upper) return t;
    }
    // 特殊别名容错
    if (upper == 'LS' || upper == 'LOWSHELF') return ApoFilterType.lowShelf;
    if (upper == 'HS' || upper == 'HIGHSHELF') return ApoFilterType.highShelf;
    if (upper == 'PEAK' || upper == 'PEAKING') return ApoFilterType.peaking;
    if (upper == 'NOTCH') return ApoFilterType.notch;
    return null;
  }

  /// 是否使用 Gain 参数；LP / HP / BP / NO 即使写了 Gain 也不参与计算。
  bool get usesGain => switch (this) {
        ApoFilterType.peaking ||
        ApoFilterType.lowShelf ||
        ApoFilterType.highShelf =>
          true,
        _ => false,
      };
}

/// APO 声道标识符 → 引擎多声道槽的语义集合。
///
/// 缓冲序映射见《EEL 多声道脚本级实施方案》§2.2：2ch FL/FR；4ch FL/FR/BL/BR；
/// 6ch FL/FR/C/LFE/SL/SR；8ch FL/FR/C/LFE/SL/SR/BL/BR。
enum ApoChannel {
  left('L', 'Left'),
  right('R', 'Right'),
  center('C', 'Center'),
  lfe('LFE', 'Subwoofer'),
  rearLeft('RL', 'Rear Left'),
  rearRight('RR', 'Rear Right'),
  sideLeft('SL', 'Side Left'),
  sideRight('SR', 'Side Right');

  /// APO 配置文件里的标识符（官方大小写）。
  final String code;

  /// 界面显示名。
  final String displayName;

  const ApoChannel(this.code, this.displayName);

  /// 解析单个标识符；不认识返回 null（调用方必须跳过该段，不得猜测）。
  ///
  /// 官方标识符见 Equalizer APO 配置参考的 Channel 表：L / R / C / LFE / RL / RR /
  /// RC / SL / SR。RC（后中置）在本仓引擎布局里没有对应槽位 → 不支持。
  static ApoChannel? fromToken(String raw) {
    switch (raw.trim().toUpperCase()) {
      case 'L':
      case 'LEFT':
        return ApoChannel.left;
      case 'R':
      case 'RIGHT':
        return ApoChannel.right;
      case 'C':
      case 'CENTER':
        return ApoChannel.center;
      case 'LFE':
        return ApoChannel.lfe;
      case 'RL':
        return ApoChannel.rearLeft;
      case 'RR':
        return ApoChannel.rearRight;
      case 'SL':
        return ApoChannel.sideLeft;
      case 'SR':
        return ApoChannel.sideRight;
      default:
        return null;
    }
  }

  /// 是否为立体声脚本级可表达的声道（L / R）。
  bool get isStereo => this == ApoChannel.left || this == ApoChannel.right;
}

/// 不受支持的作用域指令的处置策略（2026-12-21 owner 裁定，ADR-016 §决策 2）。
enum ApoDirectivePolicy {
  /// 丢弃之后内容：从第一条不受支持指令起，到文件末尾全部不导入（失败关闭默认）。
  dropAfter,

  /// 丢弃作用域内容：只丢弃该指令自身作用域内的内容，其余照常导入。
  ///
  /// `Device:` 的作用域延伸到下一条 `Device:`（或文件末尾）——APO 的设备作用域
  /// 是顺序的、不可求值，故设备作用域内的内容整体丢弃；`Include:` / `Copy:` 的
  /// 作用域只剩本行（被引用文件不可得 / 拷贝运算不可求值），等价于跳过该行。
  dropScope,

  /// 无视限定词：该指令行忽略，后续内容继续导入。
  ignore,
}

/// 解析问题的类别（供界面区分「拒收」与「跳过」，以及行内着色分级）。
enum ApoIssueKind {
  /// 语法不合法（Channel 空值、Filter 畸形、参数值读不出等）。
  malformedSyntax,

  /// 数值超出合法域（Fc / Q / Gain）——该行被拒收。
  outOfRange,

  /// 不认识的滤波器类型——该行被拒收（不默认成 PK）。
  unknownFilterType,

  /// 不认识的滤波器参数——该行被拒收。
  unknownParameter,

  /// 不支持的声道标识符 / 声道号——该段被跳过。
  unsupportedChannel,

  /// 不受支持的指令（Device / Include / Copy）——按策略处置。
  unsupportedDirective,

  /// 因策略或作用域被跳过。
  skippedByPolicy,

  /// 完全不认识的指令。
  unknownDirective,

  /// 输入超过解析前闸门（长度/行数）——整份未解析（RV22-APP-22）。
  inputTooLarge,
}

/// 一条解析问题（带行号，可回跳定位）。
class ApoParseIssue {
  final int line;
  final String rawText;
  final String message;
  final ApoIssueKind kind;

  /// 聚合计数（RV22-APP-22）：连续同类 skippedByPolicy 行合并为一条，
  /// [line] 为首行、[lastLine] 为末行，避免 issue 洪水拖慢界面。
  final int count;
  final int lastLine;

  const ApoParseIssue({
    required this.line,
    required this.rawText,
    required this.message,
    required this.kind,
    this.count = 1,
    int? lastLine,
  }) : lastLine = lastLine ?? line;

  @override
  String toString() => 'Line $line: $message ("$rawText")';
}

/// 一条不受支持的指令的命中位置（供界面列出）。
class ApoDirectiveHit {
  final int line;
  final String name;
  final String rawText;

  const ApoDirectiveHit({
    required this.line,
    required this.name,
    required this.rawText,
  });

  @override
  String toString() => 'Line $line: $name';
}

/// 一段被丢弃的行区间（1-based，闭区间），供界面显示策略后果。
class ApoLineRange {
  final int start;
  final int end;

  const ApoLineRange(this.start, this.end);

  bool get isSingle => start == end;

  @override
  String toString() => isSingle ? '$start' : '$start-$end';
}

/// 单个解析出的滤波器定义。
class ApoFilter {
  final int index;
  final bool enabled;
  final ApoFilterType type;
  final double freq;
  final double gainDb;
  final double q;

  /// 是否来自 `Channel: all`——语义是「当前布局的全部声道」（立体声 = L/R，
  /// 多声道 = 8 槽），与显式列出的声道集合不同。
  final bool allChannels;

  /// 显式声道集合（`allChannels` 为真时为空集）。
  final Set<ApoChannel> channels;

  final String rawText;

  const ApoFilter({
    required this.index,
    required this.enabled,
    required this.type,
    required this.freq,
    required this.gainDb,
    required this.q,
    required this.allChannels,
    required this.channels,
    required this.rawText,
  });

  /// 该滤波器是否作用于声道 [c]。
  bool appliesTo(ApoChannel c) => allChannels || channels.contains(c);

  /// 是否为立体声脚本级可表达（只涉及 L / R）。
  bool get isStereoOnly =>
      allChannels || channels.every((c) => c.isStereo);

  /// 数值可用于生成 RBJ 系数：全部有限且 Fc > 0、Q > 0。
  ///
  /// 解析器拒收不满足的行（APP1-41）；生成器对直接构造的 [ApoFilter]
  /// 再按它守一次——Infinity 会让 `toStringAsFixed` 抛错，Q=0 让系数变 NaN。
  bool get hasValidNumbers =>
      freq.isFinite &&
      gainDb.isFinite &&
      q.isFinite &&
      freq >= EqualizerApoParser.minFreqHz &&
      q >= EqualizerApoParser.minQ;

  @override
  String toString() =>
      'ApoFilter#$index[$channels, $type, Fc=${freq}Hz, Gain=${gainDb}dB, Q=$q, on=$enabled]';
}

/// 完整解析结果。
class ApoConfiguration {
  /// `Channel: all` 段的前级增益（dB 和）。
  final double globalPreamp;

  /// 单声道段的前级增益（dB 和，按声道）。
  final Map<ApoChannel, double> channelPreamp;

  final List<ApoFilter> filters;
  final List<ApoParseIssue> issues;

  /// 输入超过解析前闸门、整份未解析（RV22-APP-22）。
  final bool inputTooLarge;

  /// 因策略 / 作用域被丢弃的行区间。
  final List<ApoLineRange> droppedRanges;

  const ApoConfiguration({
    this.globalPreamp = 0.0,
    this.channelPreamp = const {},
    this.filters = const [],
    this.issues = const [],
    this.droppedRanges = const [],
    this.inputTooLarge = false,
  });

  /// 是否包含解析异常
  bool get hasIssues => issues.isNotEmpty;

  /// 是否有单声道差异（单声道前级或单声道滤波器）。
  bool get hasStereoDifference {
    if (channelPreamp.isNotEmpty) return true;
    for (final f in activeFilters) {
      if (!f.allChannels) return true;
    }
    return false;
  }

  /// 有效激活的滤波器
  List<ApoFilter> get activeFilters =>
      filters.where((f) => f.enabled).toList();

  /// 是否需要多声道脚本（出现 L / R 之外的声道）。
  ///
  /// 多声道脚本级由 `liveprog.mc` 承载（spl0..spl7 + num_ch）；
  /// 只要出现 C / LFE / RL / RR / SL / SR，就必须走那条路。
  bool get requiresMultichannel {
    for (final f in activeFilters) {
      if (!f.isStereoOnly) return true;
    }
    for (final c in channelPreamp.keys) {
      if (!c.isStereo) return true;
    }
    return false;
  }

  /// 声道 [c] 的总前级增益（dB）：全局 + 该声道专属。
  double preampFor(ApoChannel c) =>
      globalPreamp + (channelPreamp[c] ?? 0.0);

  /// 兼容 getter：左声道专属前级（不含全局部分）。
  double get leftPreamp => channelPreamp[ApoChannel.left] ?? 0.0;

  /// 兼容 getter：右声道专属前级（不含全局部分）。
  double get rightPreamp => channelPreamp[ApoChannel.right] ?? 0.0;

  /// 兼容 getter：`Channel: all` 的滤波器（立体声路径按「全部声道」处理）。
  List<ApoFilter> get globalFilters => filters
      .where((f) => f.enabled && f.allChannels)
      .toList();

  /// 兼容 getter：只作用于左声道的滤波器。
  List<ApoFilter> get leftFilters => filters
      .where(
        (f) =>
            f.enabled &&
            !f.allChannels &&
            f.channels.length == 1 &&
            f.channels.contains(ApoChannel.left),
      )
      .toList();

  /// 兼容 getter：只作用于右声道的滤波器。
  List<ApoFilter> get rightFilters => filters
      .where(
        (f) =>
            f.enabled &&
            !f.allChannels &&
            f.channels.length == 1 &&
            f.channels.contains(ApoChannel.right),
      )
      .toList();
}

/// 解析作用域状态（失败关闭的内部状态机）。
enum _Scope {
  /// 正常导入。
  open,

  /// 当前 `Channel:` 段含不认识的声道标识符：段内 Preamp / Filter 跳过，
  /// 直到下一条 `Channel:`。
  unsupportedChannels,

  /// dropAfter：其后全部内容丢弃到文件末尾。
  dropRest,

  /// dropScope：处于被丢弃的 `Device:` 作用域内。
  dropDeviceScope,
}

/// EqualizerAPO 纯 Dart 语法解析引擎
class EqualizerApoParser {
  EqualizerApoParser._();

  /// 数值合法域（导入口径，APP1-41）。越界即拒收该行：Q=0 会让 RBJ 系数
  /// 变成 NaN（静音或爆音），Infinity 会让后续格式化抛错。上界取常见音频
  /// 范围之外的宽松值，只为拦住明显损坏的数值，不代替 EqualizerAPO 的校验。
  static const double maxFreqHz = 96000.0;

  /// Fc/Q 下限（RV22-APP-21）：极小正值会被 12 位定点格式化成 0.0，
  /// Q=0 除零 NaN、LP Fc=0 全静音——与 0 同等拒收。
  static const double minFreqHz = 1.0;
  static const double minQ = 0.01;
  static const double minGainDb = -60.0;
  static const double maxGainDb = 40.0;
  static const double maxQ = 100.0;

  /// Preamp 合法域（RV22-APP-19）：与 Filter Gain 同量级。单行与累加值
  /// 任一越界即拒收该行——多打一个 0 的前级不得直达 EEL 爆音。
  static const double minPreampDb = -60.0;
  static const double maxPreampDb = 40.0;

  /// 解析前闸门（RV22-APP-22）：2048 滤波器 / 256KiB 生成物上限之下，
  /// 合法配置远小于此；超限整份不解析，避免大输入先卡死 UI isolate。
  static const int maxInputChars = 1024 * 1024;
  static const int maxInputLines = 16384;

  /// 输入是否超过解析前闸门（长度 O(1)、行数早停扫描）。
  static bool exceedsInputGate(String content) {
    if (content.length > maxInputChars) return true;
    var lines = 1;
    for (var i = 0; i < content.length; i++) {
      if (content.codeUnitAt(i) == 0x0A && ++lines > maxInputLines) {
        return true;
      }
    }
    return false;
  }

  /// 省略 Q 时的取值（RBJ Cookbook 的 Butterworth 值）。
  static const double defaultQ = 0.707;

  // 正则：Channel: all / Channel: L / Channel: L C / Channel: 1 2
  // 目标集合原样取出，由 [_parseChannelSet] 判定。
  static final RegExp _channelRegex = RegExp(
    r'^Channel:\s*(.*)$',
    caseSensitive: false,
  );

  // 正则：Preamp: -3.5 dB
  static final RegExp _preampRegex = RegExp(
    r'^Preamp:\s*([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*dB\s*$',
    caseSensitive: false,
  );

  // 正则：Filter 1: ON PK Fc 1000 Hz Gain -3.5 dB Q 1.41
  // 容错：Filter: ON ... 或 Filter 1: ON ...
  // 这里只取「编号 + 开关 + 参数串」；参数按键值对逐个解析（见 _parseFilter）。
  static final RegExp _filterRegex = RegExp(
    r'^Filter(?:\s+(\d+))?\s*:\s*(ON|OFF)\b\s*(.*)$',
    caseSensitive: false,
  );

  // 参数串首 token：滤波器类型（PK / LSC / …）。
  static final RegExp _typeToken = RegExp(r'^([A-Za-z]+)\s*(.*)$');

  // 键值对：Fc 1000 Hz / Gain -3.5 dB / Q 1.41（单位可选，键大小写不敏感）。
  static final RegExp _kvToken = RegExp(
    r'^(Fc|Gain|Q)\s+([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*(Hz|kHz|dB)?\b\s*(.*)$',
    caseSensitive: false,
  );

  static final RegExp _whitespace = RegExp(r'\s+');
  static final RegExp _word = RegExp(r'^[A-Za-z][A-Za-z0-9_-]*$');

  /// 在此无法求值、且会改变其后内容含义的作用域指令。
  static const List<String> _scopeDirectives = ['Device', 'Include', 'Copy'];

  /// 不导入、但只影响自身一行的效果指令（与「完全不认识」区分开报）。
  static const List<String> _effectDirectives = [
    'GraphicEQ',
    'Convolution',
    'Delay',
    'Eval',
    'Stage',
    'Trigger',
  ];

  /// 扫描文本里不受支持的作用域指令——界面据此列出
  /// 「Device:（第 3 行）」之类的清单。
  ///
  /// RV22-APP-31：给了 [policy] 时按该策略的作用域模拟，只列用户
  /// 还需要为之选策略的指令：dropAfter 首条之后的不再列（已被整段
  /// 丢弃）；dropScope 的 Device 作用域内指令不列（下一条 Device
  /// 本身开启新作用域，仍列）。不给策略 = 全列（兼容口径）。
  static List<ApoDirectiveHit> scanDirectives(
    String content, {
    ApoDirectivePolicy? policy,
  }) {
    if (exceedsInputGate(content)) return const [];
    final hits = <ApoDirectiveHit>[];
    final lines = content.split(RegExp(r'\r?\n'));
    var inDeviceScope = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }
      final name = _directiveOf(line, _scopeDirectives);
      if (name == null) continue;
      if (policy == ApoDirectivePolicy.dropScope && inDeviceScope) {
        if (name != 'Device') continue; // 已在被丢弃区间内，不多报
      }
      hits.add(ApoDirectiveHit(line: i + 1, name: name, rawText: line));
      if (policy == ApoDirectivePolicy.dropAfter) break;
      if (policy == ApoDirectivePolicy.dropScope && name == 'Device') {
        inDeviceScope = true;
      }
    }
    return hits;
  }

  /// RV22-APP-28：Channel/Preamp/Filter 行的行尾注释剥离
  /// （` #...` / ` ;...`）。只对这三类行处理——GraphicEQ 的分号是
  /// 数据分隔符、Include 路径可含 #，不得误剥。
  static String _stripTrailingComment(String line) {
    if (!RegExp(r'^(channel|preamp|filter)\b', caseSensitive: false)
        .hasMatch(line)) {
      return line;
    }
    var cut = -1;
    for (final marker in const [' #', '\t#', ' ;', '\t;']) {
      final idx = line.indexOf(marker);
      if (idx > 0 && (cut < 0 || idx < cut)) cut = idx;
    }
    return cut < 0 ? line : line.substring(0, cut).trimRight();
  }

  /// 解析 EqualizerAPO 配置字符串
  static ApoConfiguration parse(
    String content, {
    ApoDirectivePolicy directivePolicy = ApoDirectivePolicy.dropAfter,
  }) {
    if (exceedsInputGate(content)) {
      return const ApoConfiguration(
        inputTooLarge: true,
        issues: [
          ApoParseIssue(
            line: 1,
            rawText: '',
            message: 'Input too large: not parsed '
                '(limit $maxInputChars characters / $maxInputLines lines)',
            kind: ApoIssueKind.inputTooLarge,
          ),
        ],
      );
    }
    var globalPreamp = 0.0;
    final channelPreamp = <ApoChannel, double>{};
    final filters = <ApoFilter>[];
    final issues = <ApoParseIssue>[];
    final dropped = <ApoLineRange>[];

    var allChannels = true;
    var currentChannels = <ApoChannel>{};
    var scope = _Scope.open;
    // RV22-APP-31：被跳过的行逐行记账（策略区间 + Include/Copy 本行
    // + 不支持声道段），收尾合并成区间——汇总与实际导入对账。
    final droppedLines = <int>{};

    final lines = content.split(RegExp(r'\r?\n'));
    var autoIndex = 1;

    void addIssue(
      int lineNum,
      String line,
      String message, [
      ApoIssueKind kind = ApoIssueKind.malformedSyntax,
    ]) {
      // RV22-APP-22：连续同类 skippedByPolicy 聚合计数，不逐行建 issue。
      if (kind == ApoIssueKind.skippedByPolicy && issues.isNotEmpty) {
        final last = issues.last;
        if (last.kind == kind && last.message == message) {
          issues[issues.length - 1] = ApoParseIssue(
            line: last.line,
            rawText: last.rawText,
            message: message,
            kind: kind,
            count: last.count + 1,
            lastLine: lineNum,
          );
          return;
        }
      }
      issues.add(
        ApoParseIssue(
          line: lineNum,
          rawText: line,
          message: message,
          kind: kind,
        ),
      );
    }


    for (var i = 0; i < lines.length; i++) {
      final lineNum = i + 1;
      final rawLine = lines[i];
      final line = _stripTrailingComment(rawLine.trim());
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }

      // 0. dropAfter：已整段丢弃，后续行不再逐条记 issue（否则长文件刷屏）。
      if (scope == _Scope.dropRest) {
        droppedLines.add(lineNum);
        continue;
      }

      // 1. 声道路由行
      final chMatch = _channelRegex.firstMatch(line);
      if (chMatch != null) {
        final raw = chMatch.group(1)!.trim();
        if (scope == _Scope.dropDeviceScope) {
          // 设备作用域内的 Channel: 行随作用域一起丢弃。
          droppedLines.add(lineNum);
          continue;
        }
        final parsed = _parseChannelSet(raw);
        if (raw.isEmpty) {
          // RV22-APP-26：空值与未知标识符同口径失败关闭——整段跳过，
          // 不得保留旧段把后续滤波器静默归到旧声道。
          scope = _Scope.unsupportedChannels;
          droppedLines.add(lineNum);
          addIssue(
            lineNum,
            line,
            'Malformed channel syntax: this section was skipped',
            ApoIssueKind.unsupportedChannel,
          );
        } else if (parsed == null) {
          scope = _Scope.unsupportedChannels;
          droppedLines.add(lineNum);
          addIssue(
            lineNum,
            line,
            'Unsupported channel target "$raw" '
            '(only L / R / C / LFE / RL / RR / SL / SR / all are imported): '
            'this section was skipped',
            ApoIssueKind.unsupportedChannel,
          );
        } else {
          allChannels = parsed.allChannels;
          currentChannels = parsed.channels;
          scope = _Scope.open;
        }
        continue;
      }

      // 2. 不受支持的作用域指令（Device / Include / Copy）
      final directive = _directiveOf(line, _scopeDirectives);
      if (directive != null) {
        if (scope == _Scope.dropDeviceScope) {
          // 仍在被丢弃的设备作用域内（下一条 Device: 开启新作用域，
          // 同样不可求值 → 丢弃；逐行记账自然连成区间）。
          droppedLines.add(lineNum);
          if (directive != 'Device') {
            addIssue(
              lineNum,
              line,
              'Skipped: inside a skipped device scope',
              ApoIssueKind.skippedByPolicy,
            );
          }
          continue;
        }
        switch (directivePolicy) {
          case ApoDirectivePolicy.dropAfter:
            scope = _Scope.dropRest;
            droppedLines.add(lineNum);
            addIssue(
              lineNum,
              line,
              'Unsupported directive "$directive:" '
              '(its effect cannot be evaluated here): '
              'everything after it was skipped',
              ApoIssueKind.unsupportedDirective,
            );
          case ApoDirectivePolicy.dropScope:
            droppedLines.add(lineNum);
            if (directive == 'Device') {
              scope = _Scope.dropDeviceScope;
              addIssue(
                lineNum,
                line,
                'Unsupported directive "Device:" '
                '(its device scope cannot be evaluated here): '
                'this device scope was skipped',
                ApoIssueKind.unsupportedDirective,
              );
            } else {
              addIssue(
                lineNum,
                line,
                'Unsupported directive "$directive:" '
                '(its effect cannot be evaluated here): '
                'the line was skipped, following lines are imported',
                ApoIssueKind.unsupportedDirective,
              );
            }
          case ApoDirectivePolicy.ignore:
            addIssue(
              lineNum,
              line,
              'Unsupported directive "$directive:" '
              '(its effect cannot be evaluated here): '
              'ignored, following lines are imported',
              ApoIssueKind.unsupportedDirective,
            );
        }
        continue;
      }

      // 3. Preamp 行
      final preMatch = _preampRegex.firstMatch(line);
      if (preMatch != null) {
        if (scope != _Scope.open) {
          droppedLines.add(lineNum);
          addIssue(
            lineNum,
            line,
            _skippedMessage(scope),
            ApoIssueKind.skippedByPolicy,
          );
          continue;
        }
        final val = double.parse(preMatch.group(1)!);
        // RV22-APP-19：单行与累加值都在合法域内才入账（声道整行原子）；
        // 超长数字解析为 Infinity 同样在此拒收并记 issue，不静默归零。
        bool inDomain(double v) =>
            v.isFinite && v >= minPreampDb && v <= maxPreampDb;
        final targets = allChannels
            ? const <ApoChannel>[]
            : currentChannels.toList();
        final sums = allChannels
            ? [globalPreamp + val]
            : [for (final c in targets) (channelPreamp[c] ?? 0.0) + val];
        if (!inDomain(val) || sums.any((v) => !inDomain(v))) {
          addIssue(
            lineNum,
            line,
            'Preamp out of range '
            '($minPreampDb <= Preamp <= $maxPreampDb dB, cumulative): '
            'line skipped',
            ApoIssueKind.outOfRange,
          );
          continue;
        }
        if (allChannels) {
          globalPreamp = sums.single; // APP1-40 APO 顺序执行累加
        } else {
          for (var i = 0; i < targets.length; i++) {
            channelPreamp[targets[i]] = sums[i];
          }
        }
        continue;
      }

      // 4. Filter 行
      final fMatch = _filterRegex.firstMatch(line);
      if (fMatch != null) {
        final idxStr = fMatch.group(1);
        final index =
            idxStr != null ? (int.tryParse(idxStr) ?? autoIndex) : autoIndex;
        autoIndex = index + 1;

        if (scope != _Scope.open) {
          droppedLines.add(lineNum);
          addIssue(
            lineNum,
            line,
            _skippedMessage(scope),
            ApoIssueKind.skippedByPolicy,
          );
          continue;
        }
        final filter = _parseFilter(
          params: fMatch.group(3)!,
          index: index,
          enabled: fMatch.group(2)!.toUpperCase() == 'ON',
          allChannels: allChannels,
          channels: currentChannels,
          rawText: line,
          lineNum: lineNum,
          addIssue: addIssue,
        );
        if (filter != null) filters.add(filter);
        continue;
      }

      // 5. 未识别或格式异常的行
      if (scope != _Scope.open) {
        droppedLines.add(lineNum);
        addIssue(
          lineNum,
          line,
          _skippedMessage(scope),
          ApoIssueKind.skippedByPolicy,
        );
        continue;
      }
      final lower = line.toLowerCase();
      final effect = _directiveOf(line, _effectDirectives);
      if (lower.startsWith('filter')) {
        addIssue(lineNum, line, 'Malformed filter syntax');
      } else if (lower.startsWith('preamp')) {
        addIssue(lineNum, line, 'Malformed preamp syntax');
      } else if (lower.startsWith('channel')) {
        addIssue(lineNum, line, 'Malformed channel syntax');
      } else if (effect != null) {
        addIssue(
          lineNum,
          line,
          'Unsupported directive "$effect:" (this effect is not imported)',
          ApoIssueKind.unsupportedDirective,
        );
      } else {
        addIssue(
          lineNum,
          line,
          'Unrecognized directive',
          ApoIssueKind.unknownDirective,
        );
      }
    }

    // 收尾：逐行记账合并为连续区间。
    final sortedDropped = droppedLines.toList()..sort();
    for (final ln in sortedDropped) {
      if (dropped.isNotEmpty && dropped.last.end == ln - 1) {
        dropped[dropped.length - 1] = ApoLineRange(dropped.last.start, ln);
      } else {
        dropped.add(ApoLineRange(ln, ln));
      }
    }

    return ApoConfiguration(
      globalPreamp: globalPreamp,
      channelPreamp: channelPreamp,
      filters: filters,
      issues: issues,
      droppedRanges: dropped,
    );
  }

  /// 行是否以 [names] 之一的 `Name:` 指令开头（大小写不敏感）；命中返回规范名。
  static String? _directiveOf(String line, List<String> names) {
    final colon = line.indexOf(':');
    if (colon <= 0) return null;
    final head = line.substring(0, colon).trim();
    for (final name in names) {
      if (head.toUpperCase() == name.toUpperCase()) return name;
    }
    return null;
  }

  /// 解析 `Channel:` 的目标：全声道 or 显式集合；不认识返回 null。
  ///
  /// 数字声道号（`Channel: 1 2 3`）不解析：APO 的数字序随布局变（5.1 有两种、
  /// 7.1 与本仓引擎槽序不同），按序号猜会串错声道 → 记 issue 跳过该段。
  static ({bool allChannels, Set<ApoChannel> channels})? _parseChannelSet(
    String raw,
  ) {
    final tokens = raw
        .split(RegExp(r'[\s,]+'))
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return null;
    final out = <ApoChannel>{};
    var sawAll = false;
    var sawExplicit = false;
    for (final t in tokens) {
      if (t.toUpperCase() == 'ALL') {
        sawAll = true;
        continue;
      }
      final ch = ApoChannel.fromToken(t);
      if (ch == null) return null;
      sawExplicit = true;
      out.add(ch);
    }
    // RV22-APP-26：all 与显式声道混写是拿不准输入——不猜成 all
    // （旧实现还把 channels 填满 8，与「all 时为空集」契约矛盾），
    // 整段按不支持跳过。纯 all（可重复）时 channels 保持空集。
    if (sawAll && sawExplicit) return null;
    // 只有显式 `ALL` token 才是「当前布局全部声道」。若把 8 个声道
    // 逐个列全也当成 all，会走立体声分支并丢掉 C/LFE/RL/RR/SL/SR
    // 的处理（2026-12-21 APP 高危）。
    return (allChannels: sawAll, channels: out);
  }

  static String _skippedMessage(_Scope scope) => switch (scope) {
        _Scope.unsupportedChannels =>
          'Skipped: inside a channel section that is not imported',
        _Scope.dropDeviceScope =>
          'Skipped: inside a skipped device scope',
        _Scope.dropRest =>
          'Skipped: after an unsupported directive',
        _Scope.open => 'Skipped',
      };

  /// 解析一条 Filter 行的参数串；失败时记一条 issue 并返回 null（不猜测）。
  static ApoFilter? _parseFilter({
    required String params,
    required int index,
    required bool enabled,
    required bool allChannels,
    required Set<ApoChannel> channels,
    required String rawText,
    required int lineNum,
    required void Function(int lineNum, String line, String message, [ApoIssueKind kind])
    addIssue,
  }) {
    void reject(String message, [ApoIssueKind kind = ApoIssueKind.malformedSyntax]) =>
        addIssue(lineNum, rawText, message, kind);

    final typeMatch = _typeToken.firstMatch(params);
    if (typeMatch == null) {
      reject('Malformed filter syntax');
      return null;
    }
    // 旧实现对未知类型回退成 PK：不认识的滤波器被当成峰值均衡进了链。
    final type = ApoFilterType.fromCode(typeMatch.group(1)!);
    if (type == null) {
      reject(
        'Unknown filter type "${typeMatch.group(1)}": filter skipped',
        ApoIssueKind.unknownFilterType,
      );
      return null;
    }

    var rest = typeMatch.group(2)!.trim();
    final values = <String, double>{};
    while (rest.isNotEmpty) {
      final kv = _kvToken.firstMatch(rest);
      if (kv == null) {
        // 认识的键但值读不出（如科学计数法）→ 语法错误；其它 → 未知参数。
        final head = rest.split(_whitespace).first;
        final upperHead = head.toUpperCase();
        final knownKey =
            upperHead == 'FC' || upperHead == 'GAIN' || upperHead == 'Q';
        reject(
          _word.hasMatch(head) && !knownKey
              ? 'Unknown filter parameter "$head": filter skipped'
              : 'Malformed filter syntax',
          _word.hasMatch(head) && !knownKey
              ? ApoIssueKind.unknownParameter
              : ApoIssueKind.malformedSyntax,
        );
        return null;
      }
      final key = kv.group(1)!.toUpperCase();
      if (values.containsKey(key)) {
        reject('Malformed filter syntax');
        return null;
      }
      // RV22-APP-27：单位按键校验——Fc 带 dB / Gain 带 Hz / Q 带
      // 单位是串列损坏行，不照单全收。
      final unit = kv.group(3)?.toUpperCase();
      final unitOk = switch (key) {
        'FC' => unit == null || unit == 'HZ' || unit == 'KHZ',
        'GAIN' => unit == null || unit == 'DB',
        _ => unit == null, // Q 无单位
      };
      if (!unitOk) {
        reject(
          'Invalid unit "${kv.group(3)}" for $key: filter skipped',
        );
        return null;
      }
      var value = double.parse(kv.group(2)!);
      if (key == 'FC' && kv.group(3)?.toUpperCase() == 'KHZ') value *= 1000;
      values[key] = value;
      rest = kv.group(4)!.trim();
    }

    final freq = values['FC'];
    if (freq == null) {
      reject('Missing Fc: filter skipped');
      return null;
    }
    final q = values['Q'] ?? defaultQ;
    final gain = type.usesGain ? (values['GAIN'] ?? 0.0) : 0.0;

    if (freq < minFreqHz || freq > maxFreqHz) {
      reject(
        'Fc out of range '
        '(${minFreqHz.toInt()} <= Fc <= ${maxFreqHz.toInt()} Hz): '
        'filter skipped',
        ApoIssueKind.outOfRange,
      );
      return null;
    }
    if (q < minQ || q > maxQ) {
      reject(
        'Q out of range ($minQ <= Q <= ${maxQ.toInt()}): filter skipped',
        ApoIssueKind.outOfRange,
      );
      return null;
    }
    if (gain < minGainDb || gain > maxGainDb) {
      reject(
        'Gain out of range '
        '($minGainDb <= Gain <= $maxGainDb dB): filter skipped',
        ApoIssueKind.outOfRange,
      );
      return null;
    }

    return ApoFilter(
      index: index,
      enabled: enabled,
      type: type,
      freq: freq,
      gainDb: gain,
      q: q,
      allChannels: allChannels,
      channels: channels,
      rawText: rawText,
    );
  }
}
