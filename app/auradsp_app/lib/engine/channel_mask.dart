// channel_mask.dart — Windows WAVEFORMATEXTENSIBLE dwChannelMask 与引擎规范声道序的
// Dart 镜像（单一真相在 engine/chain/channel_mask.h）。
//
// Windows 位序：FL(0x1) FR(0x2) C(0x4) LFE(0x8) BL(0x10) BR(0x20) FLC(0x40)
// FRC(0x80) BC(0x100) SL(0x200) SR(0x400)。设备流按掩码位从低到高排列，
// 引擎/流序为 channel_map.h 的规范序（2=FL FR；4=FL FR BL BR；
// 6=FL FR C LFE SL SR；8=FL FR C LFE SL SR BL BR；奇宽见 layout_for）。
library;

import 'dart:typed_data';

import 'channel_map.dart';

const int kChMaskWinFL = 0x1;
const int kChMaskWinFR = 0x2;
const int kChMaskWinC = 0x4;
const int kChMaskWinLFE = 0x8;
const int kChMaskWinBL = 0x10;
const int kChMaskWinBR = 0x20;
const int kChMaskWinFLC = 0x40;
const int kChMaskWinFRC = 0x80;
const int kChMaskWinBC = 0x100;
const int kChMaskWinSL = 0x200;
const int kChMaskWinSR = 0x400;
const int kChMaskWinKnown = 0x7FF;

int _winBitSpeaker(int bit) {
  switch (bit) {
    case kChMaskWinFL:
      return chSpkFL;
    case kChMaskWinFR:
      return chSpkFR;
    case kChMaskWinC:
      return chSpkC;
    case kChMaskWinLFE:
      return chSpkLFE;
    case kChMaskWinBL:
      return chSpkBL;
    case kChMaskWinBR:
      return chSpkBR;
    case kChMaskWinFLC:
      return chSpkFLC;
    case kChMaskWinFRC:
      return chSpkFRC;
    case kChMaskWinBC:
      return chSpkBC;
    case kChMaskWinSL:
      return chSpkSL;
    case kChMaskWinSR:
      return chSpkSR;
    default:
      return chSpkNone;
  }
}

/// 按 Windows 掩码位序列出扬声器；非法位或超容量返回 null。
List<int>? _maskSpeakers(int mask) {
  if ((mask & ~kChMaskWinKnown) != 0) return null;
  final out = <int>[];
  for (var bit = 1; bit <= kChMaskWinSR; bit <<= 1) {
    if ((mask & bit) == 0) continue;
    final spk = _winBitSpeaker(bit);
    if (spk == chSpkNone) return null;
    out.add(spk);
  }
  return out;
}

/// 各宽度规范 Windows 掩码（与 channel_map.h 规范序对应；8 宽取 7.1 Surround）。
int chmapMaskCanonical(int ch) {
  switch (ch) {
    case 1:
      return kChMaskWinC;
    case 2:
      return kChMaskWinFL | kChMaskWinFR;
    case 3:
      return kChMaskWinFL | kChMaskWinFR | kChMaskWinC;
    case 4:
      return kChMaskWinFL | kChMaskWinFR | kChMaskWinBL | kChMaskWinBR;
    case 5:
      return kChMaskWinFL |
          kChMaskWinFR |
          kChMaskWinC |
          kChMaskWinSL |
          kChMaskWinSR;
    case 6:
      return kChMaskWinFL |
          kChMaskWinFR |
          kChMaskWinC |
          kChMaskWinLFE |
          kChMaskWinSL |
          kChMaskWinSR;
    case 7:
      return kChMaskWinFL |
          kChMaskWinFR |
          kChMaskWinC |
          kChMaskWinLFE |
          kChMaskWinBC |
          kChMaskWinSL |
          kChMaskWinSR;
    case 8:
      return kChMaskWinFL |
          kChMaskWinFR |
          kChMaskWinC |
          kChMaskWinLFE |
          kChMaskWinBL |
          kChMaskWinBR |
          kChMaskWinSL |
          kChMaskWinSR;
    default:
      return 0;
  }
}

/// 校验并返回可接受掩码；mask==0 按宽度取规范掩码；非法/未知返回 0。
int chmapMaskNormalize(int ch, int mask) {
  if (ch < 1 || ch > 8) return 0;
  if (mask == 0) return chmapMaskCanonical(ch);
  if ((mask & ~kChMaskWinKnown) != 0) return 0;
  final spk = _maskSpeakers(mask);
  if (spk == null || spk.length != ch) return 0;
  switch (ch) {
    case 1:
      return mask == kChMaskWinC ? mask : 0;
    case 2:
      return mask == (kChMaskWinFL | kChMaskWinFR) ? mask : 0;
    case 3:
      return mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC) ? mask : 0;
    case 4:
      return mask == (kChMaskWinFL | kChMaskWinFR | kChMaskWinBL | kChMaskWinBR)
          ? mask
          : 0;
    case 5:
      return mask ==
              (kChMaskWinFL |
                  kChMaskWinFR |
                  kChMaskWinC |
                  kChMaskWinSL |
                  kChMaskWinSR)
          ? mask
          : 0;
    case 6:
      if (mask ==
          (kChMaskWinFL |
              kChMaskWinFR |
              kChMaskWinC |
              kChMaskWinLFE |
              kChMaskWinBL |
              kChMaskWinBR)) {
        return mask;
      }
      if (mask ==
          (kChMaskWinFL |
              kChMaskWinFR |
              kChMaskWinC |
              kChMaskWinLFE |
              kChMaskWinSL |
              kChMaskWinSR)) {
        return mask;
      }
      return 0;
    case 7:
      return mask ==
              (kChMaskWinFL |
                  kChMaskWinFR |
                  kChMaskWinC |
                  kChMaskWinLFE |
                  kChMaskWinBC |
                  kChMaskWinSL |
                  kChMaskWinSR)
          ? mask
          : 0;
    case 8:
      if (mask ==
          (kChMaskWinFL |
              kChMaskWinFR |
              kChMaskWinC |
              kChMaskWinLFE |
              kChMaskWinBL |
              kChMaskWinBR |
              kChMaskWinSL |
              kChMaskWinSR)) {
        return mask;
      }
      if (mask ==
          (kChMaskWinFL |
              kChMaskWinFR |
              kChMaskWinC |
              kChMaskWinLFE |
              kChMaskWinBL |
              kChMaskWinBR |
              kChMaskWinFLC |
              kChMaskWinFRC)) {
        return mask;
      }
      return 0;
    default:
      return 0;
  }
}

/// Windows 位序位置 i → 引擎规范序位置 map[i]；非法/未知返回 null。
/// 2026-12-30 owner 真机裁定：7.1（0x63F）按 FL FR C LFE SL SR BL BR
/// 恒等直通，WAV/设备/VB 总线与引擎序一致。
List<int>? chmapMaskWinToEng(int ch, int mask) {
  final norm = chmapMaskNormalize(ch, mask);
  if (norm == 0) return null;
  if (ch == 8 && norm == (kChMaskWinFL | kChMaskWinFR | kChMaskWinC |
      kChMaskWinLFE | kChMaskWinSL | kChMaskWinSR |
      kChMaskWinBL | kChMaskWinBR)) {
    return List<int>.generate(8, (i) => i);
  }
  final win = _maskSpeakers(norm);
  if (win == null || win.length != ch) return null;
  final map = List<int>.filled(ch, 0);
  final used = List<bool>.filled(8, false);
  for (var i = 0; i < ch; i++) {
    final spk = win[i];
    var pos = chmapEnginePosOfSpeaker(ch, spk);
    if (pos < 0) {
      if (spk == chSpkBL || spk == chSpkBR) {
        pos = chmapEnginePosOfSpeaker(ch, spk == chSpkBL ? chSpkSL : chSpkSR);
      } else if (spk == chSpkSL || spk == chSpkSR) {
        pos = chmapEnginePosOfSpeaker(ch, spk == chSpkSL ? chSpkBL : chSpkBR);
      } else if (spk == chSpkFLC || spk == chSpkFRC) {
        pos = chmapEnginePosOfSpeaker(ch, spk == chSpkFLC ? chSpkSL : chSpkSR);
      } else if (spk == chSpkC && ch == 1) {
        pos = 0;
      }
    }
    if (pos < 0 || pos >= ch || used[pos]) return null;
    used[pos] = true;
    map[i] = pos;
  }
  return map;
}

/// 原地把 Windows 掩码序缓冲转成引擎规范序（多帧交织）。
void chmapMaskPermuteToEngine(
  Float32List buf,
  int frames,
  int ch,
  int mask,
) {
  if (ch <= 0 || ch > 8 || frames <= 0) return;
  final map = chmapMaskWinToEng(ch, mask);
  if (map == null) return;
  var identity = true;
  for (var i = 0; i < ch; i++) {
    if (map[i] != i) {
      identity = false;
      break;
    }
  }
  if (identity) return;
  final tmp = Float32List(ch);
  for (var f = 0; f < frames; f++) {
    final base = f * ch;
    for (var i = 0; i < ch; i++) {
      tmp[i] = buf[base + i];
    }
    for (var i = 0; i < ch; i++) {
      buf[base + map[i]] = tmp[i];
    }
  }
}

/// 设备 Windows 槽 d 对应的引擎源槽列表（srcCh 宽引擎 → devCh 宽设备，
/// 规范流序按扬声器位置散射，再按设备 Windows 掩码序输出）。
///
/// 返回长度 devCh 的列表；值为 -1 表示静音。srcCh > devCh 时保持旧
/// 顺序截断防御口径（生产侧能力钳制保证不触发）。掩码非法/未知按
/// 宽度取规范掩码（与 C++ chmap_mask_normalize 同口径）。
List<int> wasapiOutputChannelMap(int srcCh, int devCh, int channelMask) {
  if (devCh <= 0 || devCh > 8) return const <int>[];
  if (srcCh > devCh) {
    final inv = List<int>.filled(devCh, -1);
    for (var d = 0; d < devCh; d++) {
      inv[d] = d < srcCh ? d : -1;
    }
    return inv;
  }
  final winToEng = chmapMaskWinToEng(devCh, channelMask);
  if (winToEng == null) {
    // 兜底：非法掩码按规范序输出（等价于旧行为）。
    final inv = List<int>.filled(devCh, -1);
    for (var c = 0; c < srcCh; c++) {
      final pos = wasapiEngineSlotPosDart(srcCh, devCh, c);
      if (pos >= 0 && pos < devCh) inv[pos] = c;
    }
    return inv;
  }
  final engAtCanon = List<int>.filled(devCh, -1);
  for (var c = 0; c < srcCh; c++) {
    final pos = wasapiEngineSlotPosDart(srcCh, devCh, c);
    if (pos >= 0 && pos < devCh) engAtCanon[pos] = c;
  }
  final out = List<int>.filled(devCh, -1);
  for (var d = 0; d < devCh; d++) {
    out[d] = engAtCanon[winToEng[d]];
  }
  return out;
}

/// 与 audio_out_wasapi.dart 的 wasapiEngineSlotPos 同式（避免循环导入）。
int wasapiEngineSlotPosDart(int srcCh, int devCh, int slot) {
  return chmapStreamPos(srcCh, devCh, slot);
}
