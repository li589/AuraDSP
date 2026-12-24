// APO 文件效果中转缓存失效回归（2026-12-22）。
//
// 旧实现只比较源路径文本：同路径文件被覆盖/删除或中转副本被删除时，
// 发布者仍返回旧路径。这里覆盖源 stamp、目标存在性、源删除三种失效。
import 'dart:io';

import 'package:crypto/crypto.dart';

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

  test('RV22-APP-06 发布者缓存：目标截断/同尺寸覆写（mtime 变）必须自愈', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_corrupt_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final source = File('${temp.path}/ir.wav')
      ..writeAsBytesSync([1, 2, 3, 4, 5, 6]);
    final transit = Directory('${temp.path}/transit');
    final publisher = ApoParamPublisher()..transitRootOverride = transit.path;

    final first = publisher.debugConvertFileEffect(
      ParamId.convIrPath,
      source.path,
    )!;
    expect(File(first).readAsBytesSync(), [1, 2, 3, 4, 5, 6]);

    // 目标被截断：size 不符，缓存命中不得继续返回坏副本。
    File(first).writeAsBytesSync([9, 9]);
    final healed = publisher.debugConvertFileEffect(
      ParamId.convIrPath,
      source.path,
    );
    expect(healed, first);
    expect(File(healed!).readAsBytesSync(), [1, 2, 3, 4, 5, 6],
        reason: '截断的目标副本必须被重新落盘修复');

    // 同尺寸覆写 + mtime 变化：重验哈希后自愈。
    File(first).writeAsBytesSync([9, 9, 9, 9, 9, 9]);
    File(first).setLastModifiedSync(
      DateTime.now().add(const Duration(minutes: 5)),
    );
    final healed2 = publisher.debugConvertFileEffect(
      ParamId.convIrPath,
      source.path,
    );
    expect(healed2, first);
    expect(File(healed2!).readAsBytesSync(), [1, 2, 3, 4, 5, 6],
        reason: '同尺寸覆写且 mtime 变化时必须重验哈希并修复');
  });

  test('RV22-APP-06 异步中转：已复制目标被截断后不得命中坏副本', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_async_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final source = File('${temp.path}/ddc.vdc')
      ..writeAsBytesSync([7, 7, 7, 7]);
    final transit = Directory('${temp.path}/transit');
    final first = await ApoTransit.transitPathForAsync(
      source.path,
      rootOverride: transit.path,
    );
    expect(first, isNotNull);
    File(first!).writeAsBytesSync([1]);
    final second = await ApoTransit.transitPathForAsync(
      source.path,
      rootOverride: transit.path,
    );
    expect(second, first);
    expect(File(second!).readAsBytesSync(), [7, 7, 7, 7]);
  });

  test('RV22-APP-06 根内源：文件名=内容哈希才直通，否则复制到哈希名', () {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_inroot_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final transit = Directory('${temp.path}/transit')..createSync();

    // 非哈希名的根内文件不得冒充已校验副本直通。
    final evil = File('${transit.path}/evil.wav')
      ..writeAsBytesSync([3, 1, 4, 1]);
    final evilHash = sha256.convert([3, 1, 4, 1]).toString();
    final evilOut = ApoTransit.transitFileEffect(
      evil.path,
      rootOverride: transit.path,
    );
    expect(
      evilOut.path,
      '${transit.path}${Platform.pathSeparator}$evilHash.wav',
    );
    expect(File(evilOut.path!).readAsBytesSync(), [3, 1, 4, 1]);

    // 哈希名与内容一致：直通自身。
    final good = File('${transit.path}/$evilHash.wav');
    final goodOut = ApoTransit.transitFileEffect(
      good.path,
      rootOverride: transit.path,
    );
    expect(goodOut.path, good.path);

    // 哈希名与内容不一致：不得直通，改落到真实内容哈希名。
    final wrongName = sha256.convert([0, 0, 0]).toString();
    final impostor = File('${transit.path}/$wrongName.wav')
      ..writeAsBytesSync([8, 8, 8, 8]);
    final realHash = sha256.convert([8, 8, 8, 8]).toString();
    final impostorOut = ApoTransit.transitFileEffect(
      impostor.path,
      rootOverride: transit.path,
    );
    expect(
      impostorOut.path,
      '${transit.path}${Platform.pathSeparator}$realHash.wav',
    );
    expect(File(impostorOut.path!).readAsBytesSync(), [8, 8, 8, 8]);
  });

  test('RV22-APP-14 symlink 源解析后中转；未知扩展名结构化拒绝', () {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_link_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final transit = Directory('${temp.path}/transit');
    final real = File('${temp.path}/real.wav')..writeAsBytesSync([1, 2, 3]);
    final link = Link('${temp.path}/link.wav')..createSync(real.path);
    expect(ApoTransit.sourceStamp(link.path), isNotNull,
        reason: 'symlink 源必须有身份戳');
    final out = ApoTransit.transitFileEffect(
      link.path,
      rootOverride: transit.path,
    );
    expect(out.path, isNotNull, reason: '链接路径下的 IR 在 APO 模式不得失效');
    expect(File(out.path!).readAsBytesSync(), [1, 2, 3]);

    final aiff = File('${temp.path}/ir.aiff')..writeAsBytesSync([1, 2, 3]);
    final rejected = ApoTransit.transitFileEffect(
      aiff.path,
      rootOverride: transit.path,
    );
    expect(rejected.path, isNull);
    expect(rejected.errorMessage, contains('unsupported file extension'),
        reason: '未知扩展名不得剥除后假装成功');
  });
  test('RV22-APP-14 异步发布者转换：源覆盖/目标删除/目标覆写/源删除', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_async_pub_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final source = File('${temp.path}/ir.wav')..writeAsBytesSync([1, 2, 3, 4]);
    final transit = Directory('${temp.path}/transit');
    final publisher = ApoParamPublisher()..transitRootOverride = transit.path;

    final first = await publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      source.path,
    );
    expect(first, isNotNull);
    expect(File(first!).existsSync(), isTrue);
    final concurrent = await Future.wait([
      publisher.debugConvertFileEffectAsync(ParamId.convIrPath, source.path),
      publisher.debugConvertFileEffectAsync(ParamId.convIrPath, source.path),
    ]);
    expect(concurrent, [first, first], reason: '同一 (id, text) 在途任务应复用');
    expect(
      await publisher.debugConvertFileEffectAsync(
        ParamId.convIrPath,
        source.path,
      ),
      first,
      reason: '源与目标均未变化时应返回同一中转路径',
    );

    await Future<void>.delayed(const Duration(milliseconds: 10));
    source.writeAsBytesSync([5, 6, 7, 8]);
    final second = await publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      source.path,
    );
    expect(second, isNotNull);
    expect(second, isNot(first), reason: '同路径源覆盖后必须生成新中转副本');
    expect(File(second!).existsSync(), isTrue);

    File(second).deleteSync();
    final third = await publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      source.path,
    );
    expect(third, second, reason: '内容哈希相同，目标被删后应重新落盘');
    expect(File(third!).existsSync(), isTrue);

    File(third).writeAsBytesSync([9, 9, 9, 9]);
    final repaired = await publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      source.path,
    );
    expect(repaired, third, reason: '目标被同尺寸覆写后必须重验哈希并自愈');
    expect(File(repaired!).readAsBytesSync(), [5, 6, 7, 8]);

    source.deleteSync();
    final gone = await publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      source.path,
    );
    expect(gone, isNull, reason: '源删除后不得继续返回旧中转路径');
    expect(publisher.referencedTransitPaths, isEmpty);
    expect(publisher.hasTransitError(ParamId.convIrPath), isTrue);
  });

  test('RV22-APP-14 离线程中转：symlink 与未知扩展名', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_offthread_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final transit = Directory('${temp.path}/transit');
    final real = File('${temp.path}/real.wav')..writeAsBytesSync([1, 2, 3]);
    final link = Link('${temp.path}/link.wav')..createSync(real.path);
    final out = await ApoTransit.transitFileEffectOffThread(
      link.path,
      rootOverride: transit.path,
    );
    expect(out.path, isNotNull, reason: '链接路径下的 IR 在 APO 模式不得失效');
    expect(File(out.path!).readAsBytesSync(), [1, 2, 3]);

    final aiff = File('${temp.path}/ir.aiff')..writeAsBytesSync([1, 2, 3]);
    final rejected = await ApoTransit.transitFileEffectOffThread(
      aiff.path,
      rootOverride: transit.path,
    );
    expect(rejected.path, isNull);
    expect(rejected.errorMessage, contains('unsupported file extension'),
        reason: '未知扩展名不得剥除后假装成功');
  });

  test('RV22-APP-14 异步发布者：旧转换晚到不覆盖新状态', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_stale_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final transit = Directory('${temp.path}/transit');
    final slow = File('${temp.path}/slow.wav')
      ..writeAsBytesSync(List<int>.filled(16 * 1024 * 1024, 1));
    final fast = File('${temp.path}/fast.wav')..writeAsBytesSync([2, 3, 4]);
    final publisher = ApoParamPublisher()..transitRootOverride = transit.path;

    final slowFuture = publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      slow.path,
    );
    final fastFuture = publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      fast.path,
    );
    final results = await Future.wait([slowFuture, fastFuture]);
    expect(results[1], isNotNull);
    expect(publisher.referencedTransitPaths, {results[1]});
    expect(publisher.hasTransitError(ParamId.convIrPath), isFalse);
  });

  test('RV22-APP-14 异步发布者：空串清除使在途转换失效', () async {
    final temp = Directory.systemTemp.createTempSync('auradsp_effect_clear_');
    addTearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });
    final transit = Directory('${temp.path}/transit');
    final source = File('${temp.path}/ir.wav')..writeAsBytesSync([1, 2, 3]);
    final publisher = ApoParamPublisher()..transitRootOverride = transit.path;

    final pending = publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      source.path,
    );
    final cleared = await publisher.debugConvertFileEffectAsync(
      ParamId.convIrPath,
      '',
    );
    expect(cleared, '');
    await pending;
    expect(publisher.referencedTransitPaths, isEmpty);
    expect(publisher.hasTransitError(ParamId.convIrPath), isFalse);
  });
}
