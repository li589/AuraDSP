// part of audio_isolate.dart —— P1 按区拆分，纯搬运零改行。
part of 'audio_isolate.dart';
/* ---------------- WAV 解码 ---------------- */

final class DecodedWav {
  final Float32List data; // stereo interleaved（fold=true）或 Nch 交织（raw）
  final int sampleRate;

  /// 源文件声道数（fold/raw 一致；直通与 UI 芯片据此判定）。
  final int channels;
  DecodedWav(this.data, this.sampleRate, [this.channels = 2]);
}

DecodedWav? decodeWavFile(
  String path, {
  bool fold = true,
  int maxBytes = 64 * 1024 * 1024,
}) {
  final file = File(path);
  try {
    if (!file.existsSync()) return null;
    // 先闸大小再整读：源文件来自 UI/会话，超限时必须 fail-closed，
    // 不能先 readAsBytesSync 把内存打满。
    if (maxBytes > 0 && file.statSync().size > maxBytes) return null;
  } catch (e) {
    // swallow: 文件不存在/不可 stat 时视为不可解码源，返回 null
    return null;
  }
  final bytes = file.readAsBytesSync();
  final bd = ByteData.sublistView(bytes);
  if (bytes.length < 44) return null;
  if (bytes[0] != 0x52 || bytes[1] != 0x49) return null; // "RI"
  var off = 12; // 跳过 RIFF size + WAVE
  int fmtTag = 0, ch = 0, rate = 0, bits = 0, channelMask = 0;
  int dataOff = -1, dataLen = 0;
  while (off + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(off, off + 4));
    final sz = bd.getUint32(off + 4, Endian.little);
    if (id == 'fmt ') {
      // APP1-128：fmt chunk 长度/剩余校验，畸形不 RangeError
      if (sz < 16 || off + 8 + 16 > bytes.length) return null;
      fmtTag = bd.getUint16(off + 8, Endian.little);
      ch = bd.getUint16(off + 10, Endian.little);
      rate = bd.getUint32(off + 12, Endian.little);
      bits = bd.getUint16(off + 8 + 14, Endian.little);
      if (fmtTag == 0xFFFE && sz >= 40) {
        // WAVEFORMATEXTENSIBLE：dwChannelMask @ 偏移 20；
        // SubFormat 首个 DWORD 即 subtype 序号（PCM=1/FLOAT=3）
        channelMask = bd.getUint32(off + 8 + 20, Endian.little);
        fmtTag = bd.getUint32(off + 8 + 24, Endian.little);
      }
    } else if (id == 'data') {
      dataOff = off + 8;
      dataLen = math.min(sz, bytes.length - dataOff);
    }
    off += 8 + sz + (sz & 1); // RIFF chunk 对齐 2
  }
  // RV22-APP-11：采样率须有上限（与 HRIR 导入契约 8000–192000
  // 同口径），畸形 rate 不得让桥/泵按天文采样率起播。
  if (dataOff < 0 || ch < 1 || ch > 32 || rate < 8000 || rate > 192000) {
    return null;
  }
  // APP1-128：仅 PCM(1)/IEEE float(3)，其余编码拒绝而非按 PCM 误解
  if (fmtTag != 1 && fmtTag != 3) return null;

  if (bits != 16 && bits != 24 && bits != 32) return null;
  // raw 直通上限 8 声道（VB 组宽）；超限只给 fold 版（raw=null 由调用方处理）。
  final wantRaw = !fold && ch > 2 && ch <= 8;
  final outCh = wantRaw ? ch : 2;
  final frames = dataLen ~/ (bits ~/ 8 * ch);
  // RV22-APP-11：0 帧判失败——此前返回成功，桥 testStart(frames=0)
  // 后 UI 仍 playing=true，本地 FileSource 同样空转。
  if (frames <= 0) return null;
  final out = Float32List(frames * outCh);
  const scale = 1.0 / 2147483648.0;
  // WAV 声道掩码归一：文件按 Windows 掩码位序存放，引擎/下游按
  // channel_map.h 规范序（6/8 宽 BL/BR 与 SL/SR 位序不同，7 宽 BC
  // 在 Windows 位序中先于 SL/SR）。建立「规范位 → 文件槽」反查表；
  // 普通 PCM（无掩码）按宽度取规范掩码，同样完成归一。
  List<int>? canonSlot;
  if (ch >= 1 && ch <= 8) {
    final winToEng = chmapMaskWinToEng(ch, channelMask);
    if (winToEng != null) {
      canonSlot = List<int>.filled(ch, 0);
      for (var i = 0; i < ch; i++) {
        canonSlot[winToEng[i]] = i;
      }
    }
  }
  // 通道采样读取：c 为规范序声道号。
  double rd(int f, int c) {
    final slot = canonSlot != null ? canonSlot[c] : c;
    final base = dataOff + f * ch * (bits ~/ 8) + slot * (bits ~/ 8);
    switch (bits) {
      case 16:
        return bd.getInt16(base, Endian.little) / 32768.0;
      case 24:
        // 符号扩展 24 位 → [-1,1)
        final s = ((bytes[base + 2] << 24) |
                (bytes[base + 1] << 16) |
                (bytes[base] << 8)) >>
            8;
        return s / 8388608.0;
      case 32:
        return fmtTag == 3
            ? bd.getFloat32(base, Endian.little)
            : bd.getInt32(base, Endian.little) * scale;
      default:
        return 0.0;
    }
  }

  // Phase 2：多声道 5.1 混缩（WAVE 声道序 L R C LFE LS RS；4 声道为
  // L R LS RS；3 声道为 L R C）。叠加后钳位（热 5.1 允许削峰，不断尾）。
  // wantRaw 时原样搬运 Nch（供直通；fold 版仍由调用方另行解码）。
  const kC = 0.70710678;
  if (wantRaw) {
    for (var f = 0; f < frames; f++) {
      for (var c = 0; c < ch; c++) {
        final v = rd(f, c);
        out[f * ch + c] = v.isFinite ? v.clamp(-1.0, 1.0) : 0.0;
      }
    }
    return DecodedWav(out, rate, ch);
  }
  for (var f = 0; f < frames; f++) {
    double l, r;
    if (ch == 1) {
      l = r = rd(f, 0);
    } else {
      l = rd(f, 0);
      r = rd(f, 1);
      if (ch == 3) {
        final c = rd(f, 2) * kC;
        l += c;
        r += c;
      } else if (ch == 4) {
        l += rd(f, 2) * kC;
        r += rd(f, 3) * kC;
      } else if (ch >= 5) {
        final c = rd(f, 2) * kC;
        l += c;
        r += c;
        // 6 声道才有 LFE（ch==5 无 LFE，环绕前移一位）。第 9 轮 owner
        // 裁定：折叠到立体声时丢弃 LFE（与 engine/chain/channel_map.h
        // 的 chmap_fold_frame 同口径），不得混入 L/R——7.1 测试文件
        // 的 LFE 段在 2ch 下应保持静音不亮灯。
        final ls = rd(f, ch >= 6 ? 4 : 3) * kC;
        final rs = rd(f, ch >= 6 ? 5 : 4) * kC;
        l += ls;
        r += rs;
        if (ch >= 8) {
          // APP1-128：7.1 后环绕 BL/BR 折入（旧实现丢弃）
          l += rd(f, 6) * kC;
          r += rd(f, 7) * kC;
        }
      }
    }
    out[f * 2] = l.isFinite ? l.clamp(-1.0, 1.0) : 0.0;
    out[f * 2 + 1] = r.isFinite ? r.clamp(-1.0, 1.0) : 0.0;
  }
  return DecodedWav(out, rate, ch);
}

/// MP3 解码（engine_audiofile.cpp `auradsp_decode_audio_file`，dr_mp3）。
/// 输出契约与 decodeWavFile 一致（stereo interleave float32）；失败 null。
/// 大文件一次性进内存（与 WAV 路径同等暴露；engine 侧限源文件 64MB）。
DecodedWav? decodeMp3File(
  AuraDspLib lib,
  String path, {
  int maxBytes = 64 * 1024 * 1024,
}) {
  // RV22-APP-11：MP3 同样先 stat 闸 maxBytes 再进引擎解码——此前
  // 只靠引擎 64MB 硬限，用户调小/调大 maxFileSizeMb 对 MP3 无效。
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    if (maxBytes > 0 && file.statSync().size > maxBytes) return null;
  } catch (e) {
    // swallow: MP3 文件不存在/不可 stat 时视为不可解码源，返回 null
    return null;
  }
  final p = path.toNativeUtf8();
  final ratePtr = malloc<Int32>();
  final framesPtr = malloc<Uint64>();
  try {
    final out = lib.decodeAudioFile(p, ratePtr, framesPtr);
    if (out.address == 0) return null;
    try {
      final n = framesPtr.value.toInt() * 2;
      if (n <= 0 || ratePtr.value < 8000 || ratePtr.value > 192000) {
        return null;
      }
      final data = Float32List(n);
      data.setAll(0, out.asTypedList(n));
      return DecodedWav(data, ratePtr.value);
    } finally {
      lib.freeAudioBuffer(out.cast());
    }
  } finally {
    malloc.free(p);
    malloc.free(ratePtr);
    malloc.free(framesPtr);
  }
}

/// 播放源解码 worker（WAV/MP3 统一入口）。
///
/// 必须只在一次性 worker isolate 里调用：音频 isolate 不得同步读文件、
/// 解析 WAV 或调用 dr_mp3；worker 返回可发送的 Map（Float32List 由
/// Isolate.run 复制回音频 isolate）。
Map<String, Object?> decodePlaybackSourceWorker(Map<String, Object?> args) {
  final path = args['path'] as String;
  final mp3 = args['mp3'] as bool;
  final maxBytes = args['maxBytes'] as int;
  try {
    if (mp3) {
      // RV22-APP-11：stat 闸在加载引擎库之前，超限直接 fail-closed。
      try {
        final file = File(path);
        if (!file.existsSync() ||
            (maxBytes > 0 && file.statSync().size > maxBytes)) {
          return {'ok': false};
        }
      } catch (e) {
        // swallow: MP3 源 stat 失败按读取失败返回，不加载引擎
        return {'ok': false};
      }
      final enginePath = args['enginePath'] as String?;
      final l = AuraDspLib.load(
        enginePath != null && enginePath.isNotEmpty ? enginePath : null,
      );
      final d = decodeMp3File(l, path, maxBytes: maxBytes);
      if (d == null) return {'ok': false};
      return {
        'ok': true,
        'mp3': true,
        'fold': d.data,
        'rate': d.sampleRate,
        'channels': d.channels,
      };
    }
    final fold = decodeWavFile(path, fold: true, maxBytes: maxBytes);
    if (fold == null) return {'ok': false};
    final raw = fold.channels > 2
        ? decodeWavFile(path, fold: false, maxBytes: maxBytes)
        : null;
    return {
      'ok': true,
      'mp3': false,
      'fold': fold.data,
      'rate': fold.sampleRate,
      'channels': fold.channels,
      if (raw != null) 'raw': raw.data,
      if (raw != null) 'rawChannels': raw.channels,
    };
  } catch (e) {
    return {'ok': false, 'error': '$e'};
  }
}

Future<Map<String, Object?>> decodePlaybackSourceOffThread({
  required String path,
  required bool mp3,
  required int maxBytes,
}) {
  final args = <String, Object?>{
    'path': path,
    'mp3': mp3,
    'maxBytes': maxBytes,
    'enginePath': AuraDspLib.loadedPath,
  };
  return Isolate.run(() => decodePlaybackSourceWorker(args));
}
