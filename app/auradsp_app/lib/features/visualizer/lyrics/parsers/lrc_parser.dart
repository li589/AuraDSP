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
      _mergeTranslation(parsedLines, translationContent);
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

  static void _mergeTranslation(List<LyricLine> lines, String transLrc) {
    final transDoc = parse(transLrc);
    if (transDoc.isEmpty) return;

    for (var i = 0; i < lines.length; i++) {
      final orig = lines[i];
      final bestIdx = transDoc.findLineIndex(orig.startTime);
      if (bestIdx >= 0 && bestIdx < transDoc.lines.length) {
        final tLine = transDoc.lines[bestIdx];
        final diff = (tLine.startTime - orig.startTime).inMilliseconds.abs();
        if (diff <= 350) {
          lines[i] = orig.copyWith(translation: tLine.text);
        }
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
