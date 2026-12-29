import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/engine/local_channel_policy.dart';

int _ch({
  bool hasRaw = true,
  int rawCh = 6,
  bool passthrough51 = false,
  bool bypass = false,
  int devCh = 2,
  int mode = 0,
  bool binaural = false,
}) =>
    localEngineChannels(
      hasRaw: hasRaw,
      rawCh: rawCh,
      passthrough51: passthrough51,
      bypass: bypass,
      devCh: devCh,
      channelsMode: mode,
      binauralActive: binaural,
    );

void main() {
  group('B2b local engine channel policy', () {
    test('no raw / stereo → 2 (fold path)', () {
      expect(_ch(hasRaw: false, rawCh: 2), 2);
      expect(_ch(hasRaw: true, rawCh: 2), 2);
    });

    test('auto engine width is capped by device capability (matrix)', () {
      for (final ch in [4, 6, 8]) {
        expect(_ch(rawCh: ch, devCh: 2, mode: 0), 2,
            reason: 'auto width = min(rawCh, devCap); pump folds raw→engine');
      }
      expect(_ch(rawCh: 8, devCh: 6, mode: 0), 6);
      expect(_ch(rawCh: 8, devCh: 4, mode: 0), 4);
    });

    test('multichannel device (devCh>=rawCh) → engine channels', () {
      expect(_ch(rawCh: 6, devCh: 6, mode: 1), 6);
      expect(_ch(rawCh: 8, devCh: 8, mode: 1), 8);
    });

    test('discrete mode is capped by device width, no fold in policy', () {
      expect(_ch(rawCh: 6, devCh: 2, mode: 1, binaural: false), 2,
          reason: 'pump gathers discrete FL/FR; surround dropped, not folded');
      expect(_ch(rawCh: 8, devCh: 6, mode: 1, binaural: false), 6);
      expect(_ch(rawCh: 8, devCh: 4, mode: 1, binaural: false), 4);
    });

    test('binaural folds Nch to stereo regardless of mode → engine channels',
        () {
      expect(_ch(rawCh: 6, devCh: 2, mode: 1, binaural: true), 6);
      expect(_ch(rawCh: 8, devCh: 2, mode: 0, binaural: true), 8);
    });

    test('unsupported channel counts (3/5/7) → 2 (fold)', () {
      for (final ch in [3, 5, 7]) {
        expect(_ch(rawCh: ch, devCh: 8, mode: 0), 2,
            reason: 'rawCh=$ch is not a legal channels.count');
      }
    });

    test('passthrough51 / bypass force fold', () {
      expect(_ch(rawCh: 6, devCh: 8, passthrough51: true), 2);
      expect(_ch(rawCh: 6, devCh: 8, bypass: true), 2);
    });
  });

  group('r42 S1 clampChannelsToCapability', () {
    test('within capability → unchanged', () {
      expect(clampChannelsToCapability(2, 2), 2);
      expect(clampChannelsToCapability(4, 8), 4);
      expect(clampChannelsToCapability(8, 8), 8);
    });

    test('over capability → largest legal value within cap', () {
      expect(clampChannelsToCapability(8, 2), 2);
      expect(clampChannelsToCapability(8, 4), 4);
      expect(clampChannelsToCapability(8, 6), 6);
      expect(clampChannelsToCapability(6, 4), 4);
    });

    test('odd capability normalizes down to the legal set', () {
      expect(clampChannelsToCapability(8, 5), 4);
      expect(clampChannelsToCapability(8, 7), 6);
      expect(clampChannelsToCapability(8, 3), 2);
      expect(clampChannelsToCapability(8, 1), 2);
      expect(clampChannelsToCapability(8, 0), 2);
    });

    test('illegal want falls back to 2', () {
      expect(clampChannelsToCapability(3, 8), 2);
      expect(clampChannelsToCapability(5, 8), 2);
      expect(clampChannelsToCapability(0, 8), 2);
    });
  });
}
