// liveprog_superseded_event_test.dart — APP1-20 修法二 1A superseded 回执。
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('superseded 回执不写 lpError/lpCompileMs，真实错误仍照常上报', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);

    model.setLiveprogCode('@init\ng = 1;\n@sample\nspl0 *= 0.5;\n');
    expect(model.lpError, isNull);
    expect(model.lpCompileMs, -1);
    // 2026-12-27：下发即在途，直到这次请求自己的回执到达。
    expect(model.lpCompile.pending, isTrue);

    model.handleMessageForTesting({
      'evt': 'paramResult',
      'id': 'liveprog.code',
      'value': 'len=32',
      'rc': -4,
      'msg': 'superseded',
      'tookMs': 0,
      'superseded': true,
      'reqSeq': model.lpCompile.seq,
    });
    expect(model.lpError, isNull);
    expect(model.lpCompileMs, -1);
    expect(model.lpCompile.outcomeOk, isNull, reason: '被顶替的请求没有结果');
    expect(model.lpCompile.pending, isFalse, reason: '顶替回执同样要在途销账');

    model.handleMessageForTesting({
      'evt': 'paramResult',
      'id': 'liveprog.code',
      'value': 'len=32',
      'rc': -1,
      'msg': 'Syntax error at @init section',
      'tookMs': 12,
      'reqSeq': model.lpCompile.seq,
    });
    expect(model.lpError, contains('Syntax error'));
    expect(model.lpCompileMs, 12);
    expect(model.lpCompile.outcomeOk, isFalse);
  });
}
