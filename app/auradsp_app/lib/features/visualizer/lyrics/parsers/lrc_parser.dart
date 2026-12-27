import '../models/lyric_models.dart';

/// Robust parser for standard and enhanced syllable-level LRC lyrics
abstract final class LrcParser {
  static final RegExp _tagRegex = RegExp(r'^\[([a-zA-Z]+):([^\]]*)\]');
  static final RegExp _timeRegex = RegExp(r'\[(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  static final RegExp _syllableRegex = RegExp(r'<(\d{1,2}):(\d{1,2})(?:[.:](\d{1,3}))?>([^<]*)');

  /// Parse LRC content string and optional translation content
  static LyricDocument parse(
    String lrcContent, {
    String? translationContent,
  }) {
    if (lrcContent.trim().isEmpty) {
      return LyricDocument.empty;
    }

    String? title;
    String? artist;
    String? album;
    Duration offset = Duration.zero;

    final rawLines = <_RawLine>[];

    for (final rawLine in lrcContent.split('\n')) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;

      // Parse metadata header tags (APP2-139: 同行后续歌词不丢)
      while (true) {
        final tagMatch = _tagRegex.firstMatch(line);
        if (tagMatch == null) break;
        final key = tagMatch.group(1)?.toLowerCase();
        final val = tagMatch.group(2)?.trim() ?? '';
        switch (key) {
          case 'ti':
            title = val;
            break;
          case 'ar':
            artist = val;
            break;
          case 'al':
            album = val;
            break;
          case 'offset':
            final ms = int.tryParse(val) ?? 0;
            offset = Duration(milliseconds: ms);
            break;
        }
        line = line.substring(tagMatch.end).trim();
        if (line.isEmpty) break;
      }
      if (line.isEmpty) continue;

      // 只认行首连续时间戳；行内时间戳是歌词文本 (APP2-139)
      final timeMatches = <RegExpMatch>[];
      var pos = 0;
      while (true) {
        final m = _timeRegex.matchAsPrefix(line, pos);
        if (m == null) break;
        timeMatches.add(m as RegExpMatch);
        pos = m.end;
        while (pos < line.length && line[pos] == ' ') {
          pos++;
        }
      }
      if (timeMatches.isEmpty) continue;
      final textPart = line.substring(pos).trim();

      final firstTime = _parseTimestamp(
          timeMatches.first.group(1)!, timeMatches.first.group(2)!,
          timeMatches.first.group(3));
      final syllables = _parseSyllables(textPart, firstTime);
      final plainText = syllables.isNotEmpty
          ? syllables.map((s) => s.text).join()
          : textPart;

      for (final tm in timeMatches) {
        final duration = _parseTimestamp(
          tm.group(1)!,
          tm.group(2)!,
          tm.group(3),
        );
        // APP2-139: 重复行音节绝对时间随行时间平移。
        final shift = duration - firstTime;
        rawLines.add(_RawLine(
          startTime: duration,
          text: plainText,
          syllables: syllables.isEmpty
              ? null
              : [
                  for (final sy in syllables)
                    LyricSyllable(
                      startTime: sy.startTime + shift,
                      endTime: sy.endTime + shift,
                      text: sy.text,
                    ),
                ],
        ));
      }
    }

    // Sort by start timestamp
    rawLines.sort((a, b) => a.startTime.compareTo(b.startTime));

    // Calculate line end times
    final parsedLines = <LyricLine>[];
    for (var i = 0; i < rawLines.length; i++) {
      final cur = rawLines[i];
      Duration endTime;
      if (i + 1 < rawLines.length) {
        final nextStart = rawLines[i + 1].startTime;
        final maxDuration = const Duration(seconds: 8);
        endTime = (nextStart - cur.startTime > maxDuration)
            ? cur.startTime + maxDuration
            : nextStart;
      } else {
        endTime = cur.startTime + const Duration(seconds: 4);
      }

      parsedLines.add(LyricLine(
        startTime: cur.startTime,
        endTime: endTime,
        text: cur.text,
        syllables: cur.syllables,
      ));
    }

    // Merge translation if provided
    if (translationContent != null && translationContent.trim().isNotEmpty) {
      _mergeTranslation(parsedLines, offset, translationContent);
    }

    return LyricDocument(
      lines: parsedLines,
      title: title,
      artist: artist,
      album: album,
      offset: offset,
    );
  }

  static List<LyricSyllable> _parseSyllables(String text, Duration lineStart) {
    final matches = _syllableRegex.allMatches(text).toList();
    if (matches.isEmpty) return const [];

    final result = <LyricSyllable>[];
    // APP2-139: 首个音节标签前的文本保留。
    final prefix = text.substring(0, matches.first.start);
    if (prefix.isNotEmpty) {
      result.add(LyricSyllable(
        startTime: lineStart,
        endTime: _parseTimestamp(matches.first.group(1)!,
            matches.first.group(2)!, matches.first.group(3)),
        text: prefix,
      ));
    }
    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      final start = _parseTimestamp(m.group(1)!, m.group(2)!, m.group(3));
      final word = m.group(4) ?? '';
      if (word.isEmpty) continue;

      Duration end;
      if (i + 1 < matches.length) {
        final nextM = matches[i + 1];
        end = _parseTimestamp(nextM.group(1)!, nextM.group(2)!, nextM.group(3));
      } else {
        end = start + const Duration(milliseconds: 400);
      }

      result.add(LyricSyllable(
        startTime: start,
        endTime: end,
        text: word,
      ));
    }
    return result;
  }

  static Duration _parseTimestamp(String minStr, String secStr, String? fracStr) {
    final minutes = int.tryParse(minStr) ?? 0;
    final seconds = int.tryParse(secStr) ?? 0;
    var millis = 0;
    if (fracStr != null && fracStr.isNotEmpty) {
      if (fracStr.length == 1) {
        millis = (int.tryParse(fracStr) ?? 0) * 100;
      } else if (fracStr.length == 2) {
        millis = (int.tryParse(fracStr) ?? 0) * 10;
      } else {
        millis = int.tryParse(fracStr.substring(0, 3)) ?? 0;
      }
    }
    return Duration(
      minutes: minutes,
      seconds: seconds,
      milliseconds: millis,
    );
  }

  /// 翻译对齐的容差：原文行与译文行的「实际显示时间」相差不超过它才合并。
  static const Duration kTranslationMatchTolerance = Duration(milliseconds: 350);

  /// 把译文并进原文行（`translation` 字段）。
  ///
  /// APP2-140（2026-12-20）：两侧都先换算到「实际显示时间」再比较——一行实际唱出的
  /// 时刻 = 原始时间戳 − 所在文件的 `[offset:]`（与 [LyricDocument.findLineIndex] 同号）。
  /// 此前用「叠加译文 offset」的时间定位候选行，却拿两侧的**原始**时间戳判 350ms
  /// 阈值：任一文件带 `[offset:]` 就会系统性错配（offset ≥ 350ms 时全军覆没）。
  /// 候选取有效时间最接近的译文行；间隙里不会再被「上一行」占住而漏掉更近的下一行。
  static void _mergeTranslation(
      List<LyricLine> lines, Duration origOffset, String transLrc) {
    final transDoc = parse(transLrc);
    if (transDoc.isEmpty) return;
    // 网易云等源会返回带时间戳但正文为空的译文骨架行；空行不参与匹配，
    // 否则会把原文行标成空译文并挡住真正可用的译文。
    final transLines = transDoc.lines
        .where((l) => l.text.trim().isNotEmpty)
        .toList(growable: false);
    if (transLines.isEmpty) return;
    Duration effective(LyricLine l, Duration off) => l.startTime - off;

    for (var i = 0; i < lines.length; i++) {
      final orig = lines[i];
      final oEff = effective(orig, origOffset);
      // 译文行按原始时间升序，减同一个 offset 不改变顺序：二分到首个不早于 oEff 的行。
      var lo = 0;
      var hi = transLines.length - 1;
      while (lo < hi) {
        final mid = (lo + hi) ~/ 2;
        if (effective(transLines[mid], transDoc.offset) < oEff) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      var best = lo;
      if (best > 0) {
        final prevGap = (oEff - effective(transLines[best - 1], transDoc.offset)).abs();
        final curGap = (effective(transLines[best], transDoc.offset) - oEff).abs();
        if (prevGap <= curGap) best--;
      }
      final tLine = transLines[best];
      final diff = (effective(tLine, transDoc.offset) - oEff).abs();
      if (diff <= kTranslationMatchTolerance) {
        lines[i] = orig.copyWith(translation: tLine.text);
      }
    }
  }
}

class _RawLine {
  final Duration startTime;
  final String text;
  final List<LyricSyllable>? syllables;

  const _RawLine({
    required this.startTime,
    required this.text,
    this.syllables,
  });
}
