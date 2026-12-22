// APO 文件效果中转缓存失效回归（2026-12-22）。
//
// 旧实现只比较源路径文本：同路径文件被覆盖/删除或中转副本被删除时，
// 发布者仍返回旧路径。这里覆盖源 stamp、目标存在性、源删除三种失效。
import 'dart:io';

import 'package:auradsp_app/engine/apo_transit.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/engine/auradsp_ffi.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('源 stamp 随覆盖变化，删除/非普通文件返回 null', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_stamp_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final source = File('${temp.path}/ir.wav')..writeAsBytesSync([1, 2, 3, 4]);
    final first = ApoTransit.sourceStamp(source.path);
    expect(first, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    source.writeAsBytesSync([5, 6, 7, 8]);
    final second = ApoTransit.sourceStamp(source.path);
    expect(second, isNotNull);
    expect(second, isNot(first), reason: 'mtime/size 变化必须改变身份戳');
    source.deleteSync();
    expect(ApoTransit.sourceStamp(source.path), isNull);
    expect(ApoTransit.sourceStamp(temp.path), isNull, reason: '目录不是文件');
  });

  test('发布者缓存对源覆盖、目标删除、源删除均失效', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_cache_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final source = File('${temp.path}/ir.wav')..writeAsBytesSync([1, 2, 3, 4]);
    final transit = Directory('${temp.path}/transit');
    final publisher = ApoParamPublisher()..transitRootOverride = transit.path;

    final first = publisher.debugConvertFileEffect(
      ParamId.convIrPath,
      source.path,
    );
    expect(first, isNotNull);
    expect(File(first!).existsSync(), isTrue);
    expect(
      publisher.debugConvertFileEffect(ParamId.convIrPath, source.path),
      first,
      reason: '源与目标均未变化时应命中缓存',
    );

    await Future<void>.delayed(const Duration(milliseconds: 10));
    source.writeAsBytesSync([5, 6, 7, 8]);
    final second = publisher.debugConvertFileEffect(
      ParamId.convIrPath,
      source.path,
    );
    expect(second, isNotNull);
    expect(second, isNot(first), reason: '同路径源覆盖后必须生成新中转副本');
    expect(File(second!).existsSync(), isTrue);

    File(second).deleteSync();
    final third = publisher.debugConvertFileEffect(
      ParamId.convIrPath,
      source.path,
    );
    expect(third, second, reason: '内容哈希相同，目标被删后应重新落盘');
    expect(File(third!).existsSync(), isTrue);

    source.deleteSync();
    final gone = publisher.debugConvertFileEffect(
      ParamId.convIrPath,
      source.path,
    );
    expect(gone, isNull, reason: '源删除后不得继续返回旧中转路径');
    expect(publisher.referencedTransitPaths, isEmpty);
    expect(publisher.hasTransitError(ParamId.convIrPath), isTrue);
  });
}
