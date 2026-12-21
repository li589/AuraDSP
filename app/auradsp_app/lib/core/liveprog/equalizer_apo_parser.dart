/*
 * equalizer_apo_parser.dart — EqualizerAPO / Peace TXT 纯 Dart 规范解析器
 *
 * 遵循 Clean-Room 原则自研实现，解析 Equalizer APO / Peace 生成的 .txt 均衡配置文件：
 * - Channel: all / L / R 路由指令（其余声道段整段跳过，不回退成 all）
 * - Preamp: -X.X dB 前级增益（支持全局与单通道）
 * - Filter [N]: ON/OFF [PK|LSC|HSC|LP|HP|BP|NO] Fc [Freq] Hz [Gain [Gain] dB] [Q [Q]]
 *   滤波器参数按键值对解析（顺序无关，按类型取缺省值）
 * - Device: / Include: / Copy: 在此无法求值 → 其后内容不导入
 *
 * 导入口径是失败关闭（2026-12-19，APP1-12 / 13 / 41）：拿不准的行宁可跳过并
 * 逐条记 issue，不把不确定的滤波器串到 L/R 上。数值合法域见 [EqualizerApoParser]。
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

/// 声道目标
enum ApoTargetChannel {
  all('all', 'L + R (All Channels)'),
  left('L', 'Left Channel'),
  right('R', 'Right Channel');

  final String id;
  final String label;
  const ApoTargetChannel(this.id, this.label);

  /// 解析单个声道 token；L / R / ALL 之外返回 null。
  static ApoTargetChannel? fromString(String raw) {
    final s = raw.trim().toUpperCase();
    if (s == 'L' || s == 'LEFT') return ApoTargetChannel.left;
    if (s == 'R' || s == 'RIGHT') return ApoTargetChannel.right;
    if (s == 'ALL') return ApoTargetChannel.all;
    return null;
  }

  /// 解析 `Channel:` 的目标集合（空白或逗号分隔）。
  ///
  /// 仅当集合是 ALL 或 ⊆ {L, R} 时返回目标（同时含 L 与 R 等价 all）；
  /// 含其它声道（C / SUB / RL / SL …）或为空时返回 null——调用方必须跳过
  /// 该段，不得归入 all（APP1-12：`RL RR` 曾因同时含 L、R 被判成 all）。
  static ApoTargetChannel? parseTargets(String raw) {
    final tokens = raw.split(RegExp(r'[\s,]+')).where((t) => t.isNotEmpty);
    var sawAll = false;
    var sawLeft = false;
    var sawRight = false;
    for (final token in tokens) {
      switch (fromString(token)) {
        case ApoTargetChannel.all:
          sawAll = true;
        case ApoTargetChannel.left:
          sawLeft = true;
        case ApoTargetChannel.right:
          sawRight = true;
        case null:
          return null;
      }
    }
    if (sawAll) {
      return (sawLeft || sawRight) ? null : ApoTargetChannel.all;
    }
    if (sawLeft && sawRight) return ApoTargetChannel.all;
    if (sawLeft) return ApoTargetChannel.left;
    if (sawRight) return ApoTargetChannel.right;
    return null;
  }
}

/// 单个解析出的滤波器定义
class ApoFilter {
  final int index;
  final bool enabled;
  final ApoFilterType type;
  final double freq;
  final double gainDb;
  final double q;
  final ApoTargetChannel channel;
  final String rawText;

  const ApoFilter({
    required this.index,
    required this.enabled,
    required this.type,
    required this.freq,
    required this.gainDb,
    required this.q,
    required this.channel,
    required this.rawText,
  });

  /// 数值可用于生成 RBJ 系数：全部有限且 Fc > 0、Q > 0。
  ///
  /// 解析器拒收不满足的行（APP1-41）；生成器对直接构造的 [ApoFilter]
  /// 再按它守一次——Infinity 会让 `toStringAsFixed` 抛错，Q=0 让系数变 NaN。
  bool get hasValidNumbers =>
      freq.isFinite && gainDb.isFinite && q.isFinite && freq > 0 && q > 0;

  @override
  String toString() =>
      'ApoFilter#$index[$channel, $type, Fc=${freq}Hz, Gain=${gainDb}dB, Q=$q, on=$enabled]';
}

/// 解析异常或警告
class ApoParseIssue {
  final int line;
  final String rawText;
  final String message;

  const ApoParseIssue({
    required this.line,
    required this.rawText,
    required this.message,
  });

  @override
  String toString() => 'Line $line: $message ("$rawText")';
}

/// 完整解析结果
class ApoConfiguration {
  final double globalPreamp;
  final double leftPreamp;
  final double rightPreamp;
  final List<ApoFilter> filters;
  final List<ApoParseIssue> issues;

  const ApoConfiguration({
    this.globalPreamp = 0.0,
    this.leftPreamp = 0.0,
    this.rightPreamp = 0.0,
    this.filters = const [],
    this.issues = const [],
  });

  /// 是否包含解析异常
  bool get hasIssues => issues.isNotEmpty;

  /// 左右声道是否包含独立的非全声道配置
  bool get hasStereoDifference {
    if (leftPreamp != rightPreamp) return true;
    for (final f in filters) {
      if (f.channel != ApoTargetChannel.all) return true;
    }
    return false;
  }

  /// 有效激活的全局/立体声滤波器
  List<ApoFilter> get activeFilters => filters.where((f) => f.enabled).toList();

  List<ApoFilter> get globalFilters =>
      filters.where((f) => f.enabled && f.channel == ApoTargetChannel.all).toList();

  List<ApoFilter> get leftFilters =>
      filters.where((f) => f.enabled && f.channel == ApoTargetChannel.left).toList();

  List<ApoFilter> get rightFilters =>
      filters.where((f) => f.enabled && f.channel == ApoTargetChannel.right).toList();
}

/// 作用域状态（失败关闭）。
enum _Scope {
  /// 正常导入。
  open,

  /// 当前 `Channel:` 段含 L/R 以外的声道：段内 Preamp / Filter 跳过，
  /// 直到下一条 `Channel:`。
  unsupportedChannels,

  /// 遇到无法求值的 `Device:` / `Include:` / `Copy:`：其后全部跳过到文件
  /// 末尾。`Channel:` 不能解除——这些指令的作用域跨越声道段。
  unevaluable,
}

/// EqualizerAPO 纯 Dart 语法解析引擎
class EqualizerApoParser {
  EqualizerApoParser._();

  /// 数值合法域（导入口径，APP1-41）。越界即拒收该行：Q=0 会让 RBJ 系数
  /// 变成 NaN（静音或爆音），Infinity 会让后续格式化抛错。上界取常见音频
  /// 范围之外的宽松值，只为拦住明显损坏的数值，不代替 EqualizerAPO 的校验。
  static const double maxFreqHz = 96000.0;
  static const double minGainDb = -60.0;
  static const double maxGainDb = 40.0;
  static const double maxQ = 100.0;

  /// 省略 Q 时的取值（RBJ Cookbook 的 Butterworth 值）。
  static const double defaultQ = 0.707;

  // 正则：Channel: all / Channel: L / Channel: R / Channel: L R
  // 目标集合原样取出，由 ApoTargetChannel.parseTargets 判定。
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

  /// 解析 EqualizerAPO 配置字符串
  static ApoConfiguration parse(String content) {
    var globalPreamp = 0.0;
    var leftPreamp = 0.0;
    var rightPreamp = 0.0;
    final filters = <ApoFilter>[];
    final issues = <ApoParseIssue>[];

    var currentChannel = ApoTargetChannel.all;
    var scope = _Scope.open;
    final lines = content.split(RegExp(r'\r?\n'));
    var autoIndex = 1;

    void addIssue(int lineNum, String line, String message) => issues.add(
          ApoParseIssue(line: lineNum, rawText: line, message: message),
        );

    for (var i = 0; i < lines.length; i++) {
      final lineNum = i + 1;
      final rawLine = lines[i];
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith(';')) {
        continue;
      }

      // 1. 声道路由行
      final chMatch = _channelRegex.firstMatch(line);
      if (chMatch != null) {
        final raw = chMatch.group(1)!.trim();
        final target = ApoTargetChannel.parseTargets(raw);
        if (raw.isEmpty) {
          addIssue(lineNum, line, 'Malformed channel syntax');
        } else if (target == null) {
          scope = _Scope.unsupportedChannels;
          addIssue(
            lineNum,
            line,
            'Unsupported channel target "$raw" '
            '(only all / L / R are imported): this section was skipped',
          );
        } else if (scope != _Scope.unevaluable) {
          currentChannel = target;
          scope = _Scope.open;
        }
        continue;
      }

      // 2. 无法求值的作用域指令（APP1-12）
      final directive = _directiveOf(line, _scopeDirectives);
      if (directive != null) {
        scope = _Scope.unevaluable;
        addIssue(
          lineNum,
          line,
          'Unsupported scope directive "$directive:" '
          '(its effect cannot be evaluated here): '
          'everything after it was skipped',
        );
        continue;
      }

      // 3. Preamp 行
      final preMatch = _preampRegex.firstMatch(line);
      if (preMatch != null) {
        if (scope != _Scope.open) {
          addIssue(lineNum, line, _skippedMessage(scope));
          continue;
        }
        final val = double.parse(preMatch.group(1)!);
        switch (currentChannel) {
          case ApoTargetChannel.all:
            globalPreamp += val; // APP1-40 APO 顺序执行累加
          case ApoTargetChannel.left:
            leftPreamp += val;
          case ApoTargetChannel.right:
            rightPreamp += val;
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
          addIssue(lineNum, line, _skippedMessage(scope));
          continue;
        }
        final filter = _parseFilter(
          params: fMatch.group(3)!,
          index: index,
          enabled: fMatch.group(2)!.toUpperCase() == 'ON',
          channel: currentChannel,
          rawText: line,
          lineNum: lineNum,
          addIssue: addIssue,
        );
        if (filter != null) filters.add(filter);
        continue;
      }

      // 5. 未识别或格式异常的行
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
        );
      } else {
        addIssue(lineNum, line, 'Unrecognized directive');
      }
    }

    return ApoConfiguration(
      globalPreamp: globalPreamp,
      leftPreamp: leftPreamp,
      rightPreamp: rightPreamp,
      filters: filters,
      issues: issues,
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

  static String _skippedMessage(_Scope scope) => switch (scope) {
        _Scope.unsupportedChannels =>
          'Skipped: inside a channel section that is not imported',
        _ => 'Skipped: after an unsupported scope directive',
      };

  /// 解析一条 Filter 行的参数串；失败时记一条 issue 并返回 null（不猜测）。
  static ApoFilter? _parseFilter({
    required String params,
    required int index,
    required bool enabled,
    required ApoTargetChannel channel,
    required String rawText,
    required int lineNum,
    required void Function(int lineNum, String line, String message) addIssue,
  }) {
    void reject(String message) => addIssue(lineNum, rawText, message);

    final typeMatch = _typeToken.firstMatch(params);
    if (typeMatch == null) {
      reject('Malformed filter syntax');
      return null;
    }
    // 旧实现对未知类型回退成 PK：不认识的滤波器被当成峰值均衡进了链。
    final type = ApoFilterType.fromCode(typeMatch.group(1)!);
    if (type == null) {
      reject('Unknown filter type "${typeMatch.group(1)}": filter skipped');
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
        reject(_word.hasMatch(head) && !knownKey
            ? 'Unknown filter parameter "$head": filter skipped'
            : 'Malformed filter syntax');
        return null;
      }
      final key = kv.group(1)!.toUpperCase();
      if (values.containsKey(key)) {
        reject('Malformed filter syntax');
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

    if (freq <= 0 || freq > maxFreqHz) {
      reject('Fc out of range (0 < Fc <= ${maxFreqHz.toInt()} Hz): '
          'filter skipped');
      return null;
    }
    if (q <= 0 || q > maxQ) {
      reject('Q out of range (0 < Q <= ${maxQ.toInt()}): filter skipped');
      return null;
    }
    if (gain < minGainDb || gain > maxGainDb) {
      reject('Gain out of range '
          '($minGainDb <= Gain <= $maxGainDb dB): filter skipped');
      return null;
    }

    return ApoFilter(
      index: index,
      enabled: enabled,
      type: type,
      freq: freq,
      gainDb: gain,
      q: q,
      channel: channel,
      rawText: rawText,
    );
  }
}
