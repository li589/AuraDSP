// live_spectrum_gate_test.dart — 频谱门 liveSpectrum 的活体信号覆盖。
//
// 2026-12-02 真机定罪（第三例同型遗漏）：WASAPI 录制 × WASAPI
// 输出时电平在跳、viz 帧带真实频谱在流，但主页频谱与可视化舞台
// 恒显「空闲 — 无音频流经引擎」——liveSpectrum 只认 playing /
// VB / ASIO / VAIO / Linux 捕获 / APO 六路，漏了 Windows 捕获链
// （captureActive）。前两例：Linux 捕获（2026-11-02）、APO
// （2026-11-11），修法都是把漏掉的活体信号补进门。
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('liveSpectrum gate', () {
    test('windows capture chain counts as live', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      expect(m.liveSpectrum, isFalse);
      m.captureActive = true;
      expect(m.liveSpectrum, isTrue);
      m.captureActive = false;
      expect(m.liveSpectrum, isFalse);
    });

    test('existing sources still count as live', () {
      final m = AppModel(testing: true);
      addTearDown(m.dispose);
      m.playing = true;
      expect(m.liveSpectrum, isTrue);
      m.playing = false;
      m.vaioActive = true;
      expect(m.liveSpectrum, isTrue);
    });
  });
}
