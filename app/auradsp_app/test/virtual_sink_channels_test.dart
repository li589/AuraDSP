import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/engine/audio_out/pulse_context.dart';
import 'package:auradsp_app/engine/audio_out/pulse_simple_ffi.dart';

void main() {
  group('virtual sink width follow (2026-12-09)', () {
    test('normEngineChannels clamps to the legal set', () {
      expect(normEngineChannels(2), 2);
      expect(normEngineChannels(4), 4);
      expect(normEngineChannels(6), 6);
      expect(normEngineChannels(8), 8);
      expect(normEngineChannels(0), 2);
      expect(normEngineChannels(3), 2);
      expect(normEngineChannels(5), 2);
      expect(normEngineChannels(16), 2);
    });

    test('channel map arg follows the engine layout order', () {
      expect(engineChannelMapArg(2), '');
      expect(engineChannelMapArg(4),
          'front-left,front-right,rear-left,rear-right');
      expect(engineChannelMapArg(6),
          'front-left,front-right,front-center,lfe,side-left,side-right');
      expect(
          engineChannelMapArg(8),
          'front-left,front-right,front-center,lfe,side-left,side-right,'
          'rear-left,rear-right');
      expect(engineChannelMapArg(7), '');
    });

    test('position names and numeric positions stay in lockstep', () {
      // module args use names, stream open uses numbers: both tables
      // must describe the same layout per width or channels swap.
      const nameToPos = {
        'front-left': paPosFrontLeft,
        'front-right': paPosFrontRight,
        'front-center': paPosFrontCenter,
        'rear-left': paPosRearLeft,
        'rear-right': paPosRearRight,
        'lfe': paPosLfe,
        'side-left': paPosSideLeft,
        'side-right': paPosSideRight,
      };
      for (final ch in [2, 4, 6, 8]) {
        final names = engineChannelPositionNames[ch]!;
        final positions = engineChannelPositions[ch]!;
        expect(names.length, ch);
        expect(positions.length, ch);
        for (var i = 0; i < ch; i++) {
          expect(nameToPos[names[i]], positions[i],
              reason: 'width $ch index $i');
        }
      }
    });

    test('stereo module args keep the historical string verbatim', () {
      expect(
          virtualSinkModuleArgs(2),
          'sink_name=auradsp_virtual '
          'sink_properties=device.description=AuraDSP-Virtual');
      expect(virtualSinkModuleArgs(1), virtualSinkModuleArgs(2));
    });

    test('multichannel module args carry channels and engine-order map', () {
      expect(
          virtualSinkModuleArgs(8),
          'sink_name=auradsp_virtual '
          'sink_properties=device.description=AuraDSP-Virtual '
          'channels=8 channel_map=front-left,front-right,front-center,'
          'lfe,side-left,side-right,rear-left,rear-right');
      expect(
          virtualSinkModuleArgs(6),
          'sink_name=auradsp_virtual '
          'sink_properties=device.description=AuraDSP-Virtual '
          'channels=6 channel_map=front-left,front-right,front-center,'
          'lfe,side-left,side-right');
    });
  });
}
