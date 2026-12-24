/*
 * runner_single_instance_test.dart — Windows runner 的单实例保护不被静默绕过
 *（APP-34，批 D19，2026-12-21）。
 *
 * runner 是原生代码，Dart 单测驱动不了；这里读源码钉住两道闸的接线形状：
 *   1. AURADSP_UI_TEST_INSTANCE 放不下缓冲区 / 字符集非法 → 拒绝启动。不得用
 *      未定义的缓冲内容拼互斥名，也不得退回真实实例名（测试进程会去激活
 *      开发者的真实窗口）；
 *   2. CreateMutexW 返回空句柄 → 显式失败退出，不得当成「没有别的实例」继续启动。
 * 实际编译与运行由 Windows 构建与真机验证覆盖。
 */
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late String src;

  setUp(() {
    src = File('windows/runner/main.cpp').readAsStringSync();
  });

  test('环境变量标记先过长度与字符集校验，再拼窗口标题 / 互斥名', () {
    final guard = src.indexOf('!IsValidUiTestInstanceTag(ui_test_instance)');
    expect(guard, greaterThan(0));
    final guardStart = src.lastIndexOf('if (ui_test_len > 0', guard);
    expect(guardStart, greaterThan(0));
    expect(
      src.substring(guardStart, guard),
      contains('ui_test_len >= static_cast<DWORD>(std::size(ui_test_instance))'),
      reason: 'GetEnvironmentVariableW 的返回值 >= 缓冲区长度即放不下，此时缓冲内容未定义',
    );
    final guardEnd = src.indexOf('return EXIT_FAILURE;', guard);
    expect(guardEnd, greaterThan(guard));
    expect(src.substring(guardStart, guardEnd), isNot(contains('mutex_name')),
        reason: '无效标记不得退回真实实例名去拼互斥名');
    expect(guardEnd, lessThan(src.indexOf('const std::wstring window_title')),
        reason: '校验必须先于窗口标题构造');
    expect(guardEnd, lessThan(src.indexOf('const std::wstring mutex_name')),
        reason: '校验必须先于互斥名构造');
  });

  test('RV22-APP-53：环境变量设为空串时拒绝启动，不退回真实实例', () {
    final lenRead = src.indexOf('const DWORD ui_test_len');
    expect(lenRead, greaterThan(0));
    final emptyGuard = src.indexOf('ERROR_ENVVAR_NOT_FOUND', lenRead);
    expect(emptyGuard, greaterThan(lenRead),
        reason: '必须用 ERROR_ENVVAR_NOT_FOUND 区分未设置与空串');
    final guardBody = src.substring(lenRead, src.indexOf(
        'const bool is_ui_test_instance', lenRead));
    expect(guardBody, contains('ui_test_len == 0'));
    expect(guardBody, contains('return EXIT_FAILURE;'),
        reason: '空串按无效标记拒绝，不得按真实实例启动');
    expect(emptyGuard,
        lessThan(src.indexOf('const std::wstring mutex_name')),
        reason: '空串闸必须先于互斥名构造');
  });

  test('CreateMutexW 返回空句柄时显式失败，不再继续启动', () {
    final create = src.indexOf('::CreateMutexW(nullptr, TRUE, mutex_name.c_str());');
    expect(create, greaterThan(0));
    final errRead = src.indexOf('const DWORD mutex_error = ::GetLastError();', create);
    final nullCheck = src.indexOf('if (!single_instance_mutex) {', create);
    final existsCheck =
        src.indexOf('if (mutex_error == ERROR_ALREADY_EXISTS) {', create);
    expect(errRead, greaterThan(create),
        reason: '错误码必须紧跟 CreateMutexW 读取，中间夹别的调用会被冲掉');
    expect(nullCheck, greaterThan(errRead));
    expect(nullCheck, lessThan(existsCheck),
        reason: '空句柄判断必须先于 ERROR_ALREADY_EXISTS 比对');
    final body = src.substring(nullCheck, existsCheck);
    expect(body, contains('return EXIT_FAILURE;'));
    expect(src.indexOf('FlutterWindow window(project)', create),
        greaterThan(existsCheck), reason: '失败后不得走到创建窗口');
  });

  test('标记字符集：只放行字母、数字、下划线与连字符', () {
    final fn = src.indexOf('bool IsValidUiTestInstanceTag(');
    expect(fn, greaterThan(0));
    final body = src.substring(fn, src.indexOf('}  // namespace', fn));
    expect(body, contains("c == L'_' || c == L'-'"));
    expect(body, contains("c >= L'0' && c <= L'9'"));
    expect(body, isNot(contains(r"L'\\'")),
        reason: '反斜杠会改写对象命名空间路径，不得放行');
  });
}
