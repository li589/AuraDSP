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

    model.handleMessageForTesting({
      'evt': 'paramResult',
      'id': 'liveprog.code',
      'value': 'len=32',
      'rc': -4,
      'msg': 'superseded',
      'tookMs': 0,
      'superseded': true,
    });
    expect(model.lpError, isNull);
    expect(model.lpCompileMs, -1);

    model.handleMessageForTesting({
      'evt': 'paramResult',
      'id': 'liveprog.code',
      'value': 'len=32',
      'rc': -1,
      'msg': 'Syntax error at @init section',
      'tookMs': 12,
    });
    expect(model.lpError, contains('Syntax error'));
    expect(model.lpCompileMs, 12);
  });
}
