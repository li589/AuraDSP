// session_quarantine_guard_test.dart — 会话文件隔离失败时不得覆盖原件
//（APP-27，批 D11，2026-12-20）。
//
// load() 读不出文件 / 非当前 schema 时会把原件改名留证再返回 null，启动流程
// 随后保存默认态。此前隔离失败被吞掉：原件（可能是未来版本写的数据）还在原位，
// 紧接着的默认态保存就把它覆盖了。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

const _futureVersion = '{"version": 999, "parameters": {"zz": 1}}';
const _corrupt = '{"version": 10, "parameters": [oops';

void main() {
  late Directory dir;
  late String prevBase;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('auradsp_quarantine_');
    prevBase = ConfigManager.baseDir;
    ConfigManager.baseDirOverride = dir.path;
    SessionMemory.quarantineRenameForTesting = null;
    SessionMemory.originalLeftInPlace = false;
  });

  tearDown(() {
    SessionMemory.quarantineRenameForTesting = null;
    SessionMemory.originalLeftInPlace = false;
    ConfigManager.baseDirOverride = prevBase;
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  String sessionPath() => SessionMemory.sessionPath;

  List<String> quarantined() => dir
      .listSync()
      .map((e) => e.path.split(Platform.pathSeparator).last)
      .where((n) => n.startsWith('session_state.json.corrupt-'))
      .toList()
    ..sort();

  test('没有会话文件：load 为空，不触发抑制', () {
    expect(SessionMemory.load(), isNull);
    expect(SessionMemory.originalLeftInPlace, isFalse);
  });

  test('未来版本文件：隔离留证（内容原样），load 为空，不触发抑制', () {
    File(sessionPath()).writeAsStringSync(_futureVersion);
    expect(SessionMemory.load(), isNull);
    expect(SessionMemory.originalLeftInPlace, isFalse);
    expect(File(sessionPath()).existsSync(), isFalse);
    final names = quarantined();
    expect(names, hasLength(1));
    expect(File('${dir.path}${Platform.pathSeparator}${names.single}')
        .readAsStringSync(), _futureVersion, reason: '留证副本必须逐字节保留原件');
  });

  test('语法损坏文件：同样隔离留证', () {
    File(sessionPath()).writeAsStringSync(_corrupt);
    expect(SessionMemory.load(), isNull);
    expect(SessionMemory.originalLeftInPlace, isFalse);
    expect(quarantined(), hasLength(1));
  });

  test('隔离改名失败：原件留在原位 → 置位 originalLeftInPlace，内容不变', () {
    File(sessionPath()).writeAsStringSync(_futureVersion);
    SessionMemory.quarantineRenameForTesting = (from, to) {
      throw const FileSystemException('sharing violation (simulated)');
    };
    expect(SessionMemory.load(), isNull);
    expect(SessionMemory.originalLeftInPlace, isTrue,
        reason: '调用方据此跳过启动默认保存，否则原件被默认态覆盖');
    expect(File(sessionPath()).readAsStringSync(), _futureVersion);
    expect(quarantined(), isEmpty);
  });

  test('改名失败但原件已不在（竞态）：不置位', () {
    // existsSync 与 rename 之间文件被别的进程清掉：rename 抛出，但原位已经
    // 没有要保护的东西，不该为它抑制启动保存。
    File(sessionPath()).writeAsStringSync(_futureVersion);
    SessionMemory.quarantineRenameForTesting = (from, to) {
      File(from).deleteSync();
      throw const FileSystemException('race (simulated)');
    };
    expect(SessionMemory.load(), isNull);
    expect(File(sessionPath()).existsSync(), isFalse);
    expect(SessionMemory.originalLeftInPlace, isFalse,
        reason: '原件不在原位时置位会让启动白白跳过一次默认保存');
  });

  test('置位不粘连：隔离恢复可用后，下一次 load 重新清零', () {
    File(sessionPath()).writeAsStringSync(_futureVersion);
    SessionMemory.quarantineRenameForTesting = (from, to) {
      throw const FileSystemException('locked');
    };
    SessionMemory.load();
    expect(SessionMemory.originalLeftInPlace, isTrue);

    SessionMemory.quarantineRenameForTesting = null;
    SessionMemory.load();
    expect(SessionMemory.originalLeftInPlace, isFalse);
    expect(quarantined(), hasLength(1));
  });

  test('启动流程：隔离失败分支抑制保存，而不是落默认态（源码形状）', () {
    // 该分支只在非 testing 构造下执行，无法在单测里直接驱动，钉住接线形状。
    final src = readRepoSource('lib/core/state.dart');
    final i = src.indexOf('} else if (SessionMemory.originalLeftInPlace) {');
    expect(i, greaterThan(0), reason: '启动流程必须区分「隔离失败」与「没有会话文件」');
    final j = src.indexOf('} else {', i);
    final k = src.indexOf('saveSessionNow();', j);
    expect(j, greaterThan(i));
    final guardBranch = src.substring(i, j);
    expect(guardBranch, contains('_sessionSaveSuppressed = true;'));
    expect(guardBranch, isNot(contains('saveSessionNow()')),
        reason: '隔离失败时保存默认态会覆盖仍在原位的原件');
    expect(k, greaterThan(j));
    final plainBranch = src.substring(j, src.indexOf('}', k + 1));
    expect(plainBranch, contains('saveSessionNow();'),
        reason: '没有会话文件（或已成功隔离）时照常落默认态');
  });
}
