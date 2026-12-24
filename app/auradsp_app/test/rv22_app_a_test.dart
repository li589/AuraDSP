// rv22_app_a_test.dart — RV22-APP-01/02/03/04/05/07/08/10/11 回归
//（2026-12-22 审查 diff-app.md Part A）。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/hrtf_profile.dart';
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:auradsp_app/engine/audio_isolate.dart';
import 'package:auradsp_app/engine/isolate/bridge_file_transport.dart';
import 'package:flutter_test/flutter_test.dart';

HrtfProfile _profile(String name) => HrtfProfile(
      name: name,
      sampleRate: 48000,
      taps: 8,
      dirs: Float32List(2),
      left: Float32List(8),
      right: Float32List(8),
    );

Map<String, dynamic> _scanJson(String id, String name) => {
      'defaultRender': id,
      'defaultCapture': '',
      'endpoints': [
        {
          'name': name,
          'direction': 'render',
          'id': id,
          'state': 1,
          'rate': 48000,
          'ch': 2,
          'bits': 16,
        },
      ],
    };

/// 最小 WAV（PCM16 立体声），frames/rate 可调。
Uint8List _wavBytes({required int frames, required int rate}) {
  final dataLen = frames * 2 * 2;
  final b = BytesBuilder();
  void u32(int v) =>
      b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u16(int v) =>
      b.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());
  b.add('RIFF'.codeUnits);
  u32(36 + dataLen);
  b.add('WAVE'.codeUnits);
  b.add('fmt '.codeUnits);
  u32(16);
  u16(1); // PCM
  u16(2); // ch
  u32(rate);
  u32(rate * 4);
  u16(4);
  u16(16);
  b.add('data'.codeUnits);
  u32(dataLen);
  b.add(Uint8List(dataLen));
  return b.toBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RV22-APP-01 quarantine 独立标志', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('auradsp_rv22_q_');
      ConfigManager.baseDirOverride = dir.path;
    });
    tearDown(() {
      ConfigManager.baseDirOverride = null;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('hold 期间 saveSessionNow 不覆盖原件；非用户编辑 autosave 不解除', () {
      const original = '{"version": 999, "parameters": {"zz": 1}}';
      File(SessionMemory.sessionPath).writeAsStringSync(original);
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.debugSetSessionQuarantineHold(true);

      expect(m.saveSessionNow(), isFalse,
          reason: 'quarantine hold 期间 saveSessionNow 必须查标志并拒绝落盘');
      expect(File(SessionMemory.sessionPath).readAsStringSync(), original);

      // 回放补存 / 引擎回执类 autosave 不是用户编辑，不得解除 hold。
      m.scheduleAutoSave(userEdit: false);
      expect(m.sessionQuarantineHoldForTesting, isTrue);
      expect(m.saveSessionNow(), isFalse);
      expect(File(SessionMemory.sessionPath).readAsStringSync(), original);

      // 显式用户编辑解除 hold，之后才允许落盘。
      m.scheduleAutoSave();
      expect(m.sessionQuarantineHoldForTesting, isFalse,
          reason: '仅显式用户编辑解除 quarantine hold');
      expect(m.saveSessionNow(), isTrue);
      expect(File(SessionMemory.sessionPath).readAsStringSync(),
          isNot(original));
    });

    test('启动隔离失败分支置独立 hold 而非共用抑制标志（源码形状）', () {
      final src = File('lib/core/state.dart').readAsStringSync();
      final i = src.indexOf('} else if (SessionMemory.originalLeftInPlace) {');
      expect(i, greaterThan(0));
      final branch = src.substring(i, src.indexOf('} else {', i));
      expect(branch, contains('_sessionQuarantineHold = true;'),
          reason: 'quarantine 失败须用独立标志，与清除会话抑制分开');
      final session =
          File('lib/core/state/state_session.dart').readAsStringSync();
      expect(session, contains('scheduleAutoSave(userEdit: false)'),
          reason: '回放补存不得按用户编辑解除 hold');
    });
  });

  group('RV22-APP-02 params 回包带 rid', () {
    test('isolate params 回包回显请求 rid（跨 isolate 契约，源码形状）', () {
      final src = File('lib/engine/audio_isolate.dart').readAsStringSync();
      final i = src.indexOf("'evt': 'params',");
      expect(i, greaterThan(0));
      final sendBlock = src.substring(i, i + 400);
      expect(sendBlock, contains("'rid': m['rid']"),
          reason: 'getParams 回包必须回显 rid，否则接收侧守卫是死代码');
    });
  });

  group('RV22-APP-03 解码期 transport 意图', () {
    test('PendingSourceTransport 记录 pause/seek，take 后清空，旧 req 不串扰', () {
      final p = PendingSourceTransport();
      p.begin(7);
      p.recordPause(true);
      p.recordSeek(0.5);
      final intent = p.take(7);
      expect(intent, isNotNull);
      expect(intent!.paused, isTrue);
      expect(intent.seekRatio, 0.5);
      expect(p.take(7), isNull, reason: 'take 后意图必须清空，不得重复应用');

      p.begin(8);
      p.recordPause(true);
      expect(p.take(7), isNull, reason: '旧请求不得取走新请求的意图');
      p.begin(9); // 新源命令覆盖旧意图
      expect(p.take(9)!.paused, isNull,
          reason: '新源自未暂停态起，旧暂停意图不得残留');
    });

    test('桥切走补失败回执、start 后应用意图（源码形状）', () {
      final src = File('lib/engine/audio_isolate.dart').readAsStringSync();
      expect(src, contains('pendingTransport.begin(reqId)'));
      expect(src, contains('pendingTransport.recordPause(paused)'));
      expect(src, contains('pendingTransport.recordSeek(ratio)'));
      expect(src, contains('pendingTransport.take(reqId)'));
      // 桥在解码期被切走且仍是当前请求：必须发失败回执纠正 UI 乐观态。
      final i = src.indexOf('bridgeManager.active != srcBridge');
      expect(i, greaterThan(0));
      expect(src.substring(i, i + 600), contains('reportSourceStartFailure'),
          reason: '桥切走不得静默 break');
    });
  });

  group('RV22-APP-04/05 HRIR restore 补跑与代际', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('auradsp_rv22_hrtf_');
      ConfigManager.baseDirOverride = dir.path;
      File('${dir.path}/hrtf_profile.bin')
          .writeAsBytesSync(_profile('Old Saved').toBytes());
    });
    tearDown(() {
      ConfigManager.baseDirOverride = null;
      hrtfDirectoryLoaderForTesting = HrtfProfile.loadDirectory;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('04 pending 导入失败后补 restore 旧档', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      hrtfDirectoryLoaderForTesting = (_) async => _profile('New');
      await m.importHrtfDirectory('new-dir');
      expect(m.hrtfBusy, isTrue);
      // pending 挡住 restore（既有口径），失败回执后必须补跑。
      await m.restoreSavedHrtfProfile(force: true);
      expect(m.hrtfName, isNot('Saved HRIR'));
      m.handleMessageForTesting(
          {'evt': 'hrtfStatus', 'gen': 1, 'error': 'hrtf_shape'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(m.hrtfName, 'Saved HRIR',
          reason: '导入失败后旧档必须补 restore 进引擎/字段');
      expect(m.hrtfBusy, isFalse);
    });

    test('04 导入超时推进代际：迟到成功回执不得三方分叉', () async {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.hrtfImportTimeoutForTesting = const Duration(milliseconds: 30);
      hrtfDirectoryLoaderForTesting = (_) async => _profile('New');
      await m.importHrtfDirectory('new-dir');
      expect(m.hrtfBusy, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(m.hrtfBusy, isFalse, reason: '超时必须清 pending');
      expect(m.hrtfName, 'Saved HRIR', reason: '超时后补 restore 旧档');
      // 迟到的 gen=1 成功回执：代际已推进，必须整份忽略。
      m.handleMessageForTesting(
          {'evt': 'hrtfStatus', 'gen': 1, 'count': 99, 'taps': 99});
      expect(m.hrtfCount, isNot(99));
      expect(m.hrtfName, 'Saved HRIR');
      expect(m.hrtfPath, isNot('new-dir'));
    });

    test('05 restore catch 查代际：旧失败不覆盖新状态', () async {
      File('${dir.path}/hrtf_profile.bin').writeAsBytesSync([1, 2, 3]);
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      final restore = m.restoreSavedHrtfProfile(force: true);
      m.clearHrtfProfile(); // await 窗口内推进代际
      await restore;
      expect(m.hrtfError, isNull,
          reason: '已被取代的 restore 失败不得写 hrtfError');
    });

    test('05 restore 被引擎拒绝时 name 一并清', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.hrtfName = 'Saved HRIR';
      m.hrtfCount = 4;
      m.hrtfTaps = 8;
      m.handleMessageForTesting(
          {'evt': 'hrtfStatus', 'gen': 0, 'error': 'hrtf_shape'});
      expect(m.hrtfCount, 0);
      expect(m.hrtfTaps, 0);
      expect(m.hrtfName, '', reason: '引擎拒绝后 name 不得残留谎报已生效');
    });
  });

  group('RV22-APP-07 设备扫描序号', () {
    test('旧序号扫描不得覆盖新扫描结果', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.applyDeviceScanForTesting(_scanJson('id-new', 'NewDev'), seq: 2);
      expect(m.wasapiDevices.map((d) => d.name), contains('NewDev'));
      m.applyDeviceScanForTesting(_scanJson('id-old', 'OldDev'), seq: 1);
      expect(m.wasapiDevices.map((d) => d.name), contains('NewDev'),
          reason: '先启动后完成的旧扫描不得覆盖新结果');
      expect(m.wasapiDevices.map((d) => d.name), isNot(contains('OldDev')));
      // 同序号复apply（sysmon tick 调和复核）允许。
      m.applyDeviceScanForTesting(_scanJson('id-new', 'NewDev'), seq: 2);
      expect(m.wasapiDevices.map((d) => d.name), contains('NewDev'));
    });

    test('手动刷新 impl 期间置 inFlight 与监听互斥（源码形状）', () {
      final src =
          File('lib/core/state/state_audio_pipeline.dart').readAsStringSync();
      final i = src.indexOf('Future<void> _refreshAudioDevicesImpl()');
      final body = src.substring(i, src.indexOf('_applyDeviceScan', i));
      expect(body, contains('_deviceRefreshInFlight = true'));
      expect(src, contains('_deviceRefreshFuture != null'),
          reason: '监听应用须与手动刷新 future 互斥');
    });
  });

  group('RV22-APP-08 插件 loadCache 代际与未启用根', () {
    late Directory dir;
    late Directory enabledRoot;
    late Directory disabledRoot;
    late String missingRoot;

    Map<String, dynamic> entry(String path, String id) => {
          'id': id,
          'name': id,
          'vendor': 'V',
          'format': 'CLAP',
          'path': path,
          'is64Bit': true,
        };

    setUp(() {
      dir = Directory.systemTemp.createTempSync('auradsp_rv22_plug_');
      ConfigManager.baseDirOverride = dir.path;
      enabledRoot = Directory('${dir.path}/enabled')..createSync();
      disabledRoot = Directory('${dir.path}/disabled')..createSync();
      missingRoot = '${dir.path}/missing-drive';
      File('${enabledRoot.path}/a.clap').writeAsStringSync('x');
      File('${disabledRoot.path}/b.clap').writeAsStringSync('x');
      final cacheDir = Directory('${dir.path}/plugins')..createSync();
      File('${cacheDir.path}/plugin_cache.json').writeAsStringSync(jsonEncode({
        'schema': 2,
        'plugins': [
          entry('${enabledRoot.path}/a.clap', 'a'),
          entry('${disabledRoot.path}/b.clap', 'b'),
          entry('$missingRoot/c.clap', 'c'),
          entry('${dir.path}/forged.clap', 'forged'),
        ],
      }));
      File('${dir.path}/forged.clap').writeAsStringSync('x');
    });
    tearDown(() {
      ConfigManager.baseDirOverride = null;
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('未启用/缺失根只隐藏不剔除落盘，根外伪造条目剔除', () async {
      final manager = PluginManager();
      addTearDown(manager.dispose);
      manager.setKnownScanDirs(
          [enabledRoot.path, disabledRoot.path, missingRoot]);
      manager.setScanDirs([enabledRoot.path]);
      await manager.loadCache();
      expect(manager.plugins.map((p) => p.id), ['a'],
          reason: '只有启用根条目可见');
      await manager.saveCache();
      final decoded = jsonDecode(
              File('${dir.path}/plugins/plugin_cache.json').readAsStringSync())
          as Map;
      final ids = (decoded['plugins'] as List)
          .map((e) => (e as Map)['id'] as String)
          .toSet();
      expect(ids, containsAll(['a', 'b', 'c']),
          reason: '禁用目录/外置盘未挂载的条目不得被剔除落盘');
      expect(ids, isNot(contains('forged')),
          reason: '已知根之外的伪造条目必须剔除');
    });

    test('loadCache 期间扫描完成：旧缓存不得覆盖扫描结果', () async {
      final manager = PluginManager();
      addTearDown(manager.dispose);
      manager.setKnownScanDirs([enabledRoot.path]);
      manager.setScanDirs([enabledRoot.path]);
      final loading = manager.loadCache();
      // loadCache 在逐条信任解析 await 窗口内，扫描先完成。
      manager.onPluginScanned(
        1,
        jsonEncode([entry('${enabledRoot.path}/a.clap', 'scanned')]),
      );
      await loading;
      expect(manager.plugins.map((p) => p.id), ['scanned'],
          reason: 'loadCache 代际已被扫描取代，不得回写覆盖');
    });

    test('loadCache 期间改扫描目录：完成复验作废', () async {
      final manager = PluginManager();
      addTearDown(manager.dispose);
      manager.setKnownScanDirs([enabledRoot.path, disabledRoot.path]);
      manager.setScanDirs([enabledRoot.path]);
      final loading = manager.loadCache();
      manager.setScanDirs([disabledRoot.path]);
      await loading;
      expect(manager.plugins, isEmpty,
          reason: '按旧 scanDirs 判定的缓存结果不得在改目录后落地');
    });
  });

  group('RV22-APP-10 延迟失效映射补齐', () {
    test('crossfeed.enable / comp.channels / spatial 三参失效实测', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);

      m.debugSetMeasuredLatency('crossfeed', 1.0);
      m.setInt('crossfeed.enable', 0);
      expect(m.componentLatency('crossfeed').measured, isFalse,
          reason: '关 crossfeed 后不得继续显示旧实测');

      m.debugSetMeasuredLatency('comp', 2.0);
      m.setInt('comp.channels', 0);
      expect(m.componentLatency('comp').measured, isFalse,
          reason: 'comp.channels 掩码变化影响 comp 延迟');

      for (final id in ['spatial.enable', 'spatial.binaural', 'spatial.output']) {
        m.debugSetMeasuredLatency('spatial', 1.0);
        m.debugSetMeasuredLatency('comp', 2.0);
        m.debugSetMeasuredLatency('tube', 3.0);
        m.setInt(id, 1);
        expect(m.componentLatency('spatial').measured, isFalse, reason: id);
        expect(m.componentLatency('comp').measured, isFalse,
            reason: '$id 影响 comp 工作率');
        expect(m.componentLatency('tube').measured, isFalse,
            reason: '$id 影响 tube 工作率');
      }
    });
  });

  group('RV22-APP-11 播放源大小闸门', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('auradsp_rv22_wav_'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('0 帧 WAV 与越界采样率判失败', () {
      final empty = File('${dir.path}/empty.wav')
        ..writeAsBytesSync(_wavBytes(frames: 0, rate: 48000));
      expect(decodeWavFile(empty.path), isNull, reason: '0 帧不得判成功');
      final fast = File('${dir.path}/fast.wav')
        ..writeAsBytesSync(_wavBytes(frames: 10, rate: 999999));
      expect(decodeWavFile(fast.path), isNull, reason: '采样率须有上限');
      final ok = File('${dir.path}/ok.wav')
        ..writeAsBytesSync(_wavBytes(frames: 10, rate: 48000));
      expect(decodeWavFile(ok.path), isNotNull);
    });

    test('MP3 同样受 maxBytes 闸（stat 先行，不进引擎解码）', () {
      final mp3 = File('${dir.path}/big.mp3')
        ..writeAsBytesSync(Uint8List(2048));
      final r = decodePlaybackSourceWorker(
          {'path': mp3.path, 'mp3': true, 'maxBytes': 1024});
      expect(r['ok'], isFalse, reason: 'MP3 超 maxBytes 必须 fail-closed');
    });

    test('上限与引擎 gate 同源钳制 [1,4096]MiB，非法回退 64MiB', () {
      expect(playbackSourceMaxBytes(64), 64 * 1024 * 1024);
      expect(playbackSourceMaxBytes(0.001), 1 * 1024 * 1024,
          reason: '引擎 gate 下限 1MiB，Dart 侧不得钳到 1 字节');
      expect(playbackSourceMaxBytes(99999), 4096 * 1024 * 1024);
      expect(playbackSourceMaxBytes(double.nan), 64 * 1024 * 1024);
      expect(playbackSourceMaxBytes(0), 64 * 1024 * 1024);
      expect(playbackSourceMaxBytes(-5), 64 * 1024 * 1024);
    });
  });
}
