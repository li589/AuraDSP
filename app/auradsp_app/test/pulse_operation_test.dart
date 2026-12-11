// APP1-15/16：Pulse eol 负数是错误不是完成；虚拟 sink 就绪
// 必须模块加载成功且实际宽度与期望一致。
import 'package:auradsp_app/engine/audio_out/pulse_context.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('APP1-15 eol 判读：正=完成、负=错误、零=继续', () {
    expect(pulseEolStatus(1), 1);
    expect(pulseEolStatus(-1), -1);
    expect(pulseEolStatus(0), 0);
  });

  test('APP1-16 virtualSinkReady 四条件', () {
    expect(
        virtualSinkReady(
            loadedIdx: 42, present: true, actualCh: 8, wantCh: 8),
        isTrue);
    // 加载失败（0xFFFFFFFF）但旧 sink 还在：不得冒充新宽度就绪。
    expect(
        virtualSinkReady(
            loadedIdx: 0xFFFFFFFF, present: true, actualCh: 2, wantCh: 8),
        isFalse);
    expect(
        virtualSinkReady(
            loadedIdx: 42, present: true, actualCh: 2, wantCh: 8),
        isFalse);
    expect(
        virtualSinkReady(
            loadedIdx: 42, present: false, actualCh: 8, wantCh: 8),
        isFalse);
  });
}
