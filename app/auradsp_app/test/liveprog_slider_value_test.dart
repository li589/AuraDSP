import 'package:auradsp_app/features/liveprog/sliders/liveprog_sliders_panel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('APP2-67 enum slider min offset', () {
    test('index/value round-trip with min=1', () {
      expect(enumIndexForValue(1, minVal: 1, step: 1, count: 4), 0);
      expect(enumIndexForValue(4, minVal: 1, step: 1, count: 4), 3);
      expect(enumValueForIndex(0, minVal: 1, step: 1), 1);
      expect(enumValueForIndex(3, minVal: 1, step: 1), 4);
    });
    test('step scales enum values and clamps', () {
      expect(enumIndexForValue(6, minVal: 2, step: 2, count: 3), 2);
      expect(enumIndexForValue(99, minVal: 2, step: 2, count: 3), 2);
      expect(enumIndexForValue(double.nan, minVal: 2, step: 2, count: 3), 0);
    });
  });

  group('APP2-68 step snapping anchored at min', () {
    test('grid is min + k*step', () {
      expect(snapSliderValue(0.13, minVal: 0.05, maxVal: 1, step: 0.1),
          closeTo(0.15, 1e-9));
      expect(snapSliderValue(0.08, minVal: 0.05, maxVal: 1, step: 0.1),
          closeTo(0.05, 1e-9));
    });
    test('non-finite inputs degrade safely', () {
      expect(
          snapSliderValue(double.infinity,
              minVal: 0, maxVal: 1, step: 0.1),
          1);
      expect(
          snapSliderValue(double.nan, minVal: 0.05, maxVal: 1, step: 0.1),
          0.05);
      expect(
          snapSliderValue(0.5,
              minVal: 0, maxVal: 1, step: double.infinity),
          0.5);
    });
  });
}
