// hrtf_profile.dart — 用户 HRIR 目录解析与持久化（Phase 2，2026-12-17）
//
// 目录格式（纯用户自带数据，仓库不内置任何第三方 HRIR）：
//   <dir>/manifest.json
//   <dir>/<任意 WAV 文件名>.wav
// manifest:
//   {
//     "version": 1,
//     "name": "My HRIR",
//     "taps": 64,                    // 可选；缺省取各文件最大长度（≤128）
//     "directions": [
//       {"az": -180, "el": 0, "file": "az-180_el0.wav"},   // 立体声 L/R
//       {"az": 0, "el": 0, "left": "L.wav", "right": "R.wav"} // 或单声道分文件
//     ]
//   }
//
// WAV 支持 PCM 16/24/32 与 IEEE float32；单/双声道；各文件采样率必须一致。
// 引擎在导入时按当前设备采样率重采样（见 auradsp_hrtf_load）。
//
// 持久化格式（AHR1）：magic(4) + u32 version + u32 count + u32 taps +
// u32 sampleRate + count×2 f32 方向 + count×taps f32 左耳 + 右耳。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class HrtfProfileException implements Exception {
  final String message;
  const HrtfProfileException(this.message);
  @override
  String toString() => message;
}

class HrtfProfile {
  static const int maxDirections = 32;
  static const int maxTaps = 128;
  static const int minTaps = 8;

  final String name;
  final int sampleRate;
  final int taps;
  final Float32List dirs; // count×2: az, el
  final Float32List left; // count×taps
  final Float32List right;

  const HrtfProfile({
    required this.name,
    required this.sampleRate,
    required this.taps,
    required this.dirs,
    required this.left,
    required this.right,
  });

  int get count => taps > 0 ? left.length ~/ taps : 0;

  static Future<HrtfProfile> loadDirectory(String directory,
      {String? fallbackName}) async {
    final dir = Directory(directory);
    if (!dir.existsSync()) {
      throw const HrtfProfileException('目录不存在');
    }
    final manifestFile = File('${dir.path}/manifest.json');
    if (!manifestFile.existsSync()) {
      throw const HrtfProfileException('缺少 manifest.json');
    }
    // manifest 是不可信输入：先看文件大小再读取/解码，避免超大文件在 UI
    // isolate 上一次性吃进内存后才走到方向数校验。
    const int maxManifestBytes = 64 * 1024;
    final int manifestSize;
    try {
      manifestSize = await manifestFile.length();
    } on FileSystemException catch (e) {
      throw HrtfProfileException('manifest.json 读取失败: $e');
    }
    if (manifestSize > maxManifestBytes) {
      throw HrtfProfileException(
          'manifest.json 过大（$manifestSize B > $maxManifestBytes B）');
    }
    Map<String, dynamic> manifest;
    try {
      final decoded = jsonDecode(await manifestFile.readAsString());
      if (decoded is! Map<String, dynamic>) {
        throw const HrtfProfileException('manifest.json 必须是对象');
      }
      manifest = decoded;
    } on HrtfProfileException {
      rethrow;
    } catch (e) {
      throw HrtfProfileException('manifest.json 解析失败: $e');
    }
    final version = manifest['version'];
    if (version is! int || version != 1) {
      throw const HrtfProfileException('manifest.version 必须为 1');
    }
    final name = (manifest['name'] as String?)?.trim().isNotEmpty == true
        ? (manifest['name'] as String).trim()
        : (fallbackName ?? 'Imported HRIR');
    final directions = manifest['directions'];
    if (directions is! List || directions.isEmpty) {
      throw const HrtfProfileException('directions 不能为空');
    }
    if (directions.length > maxDirections) {
      throw HrtfProfileException('方向数 ${directions.length} 超过上限 $maxDirections');
    }

    final loaded = <_LoadedDirection>[];
    int? commonRate;
    int maxLen = 0;
    for (var i = 0; i < directions.length; ++i) {
      final item = directions[i];
      if (item is! Map<String, dynamic>) {
        throw HrtfProfileException('directions[$i] 不是对象');
      }
      final az = item['az'];
      final el = item['el'];
      if (az is! num || el is! num) {
        throw HrtfProfileException('directions[$i].az/el 必须是数字');
      }
      if (az < -180 || az > 180 || el < -90 || el > 90) {
        throw HrtfProfileException('directions[$i] 角度越界');
      }
      Float32List l;
      Float32List r;
      int rate;
      final file = item['file'];
      if (file is String && file.isNotEmpty) {
        final wav = await _readWav(_safeChild(dir, file));
        if (wav.channels != 2) {
          throw HrtfProfileException(
              'directions[$i].file 必须是双声道 WAV（L/R），当前 ${wav.channels}ch');
        }
        l = wav.left;
        r = wav.right;
        rate = wav.sampleRate;
      } else {
        final lf = item['left'];
        final rf = item['right'];
        if (lf is! String || rf is! String || lf.isEmpty || rf.isEmpty) {
          throw HrtfProfileException(
              'directions[$i] 需要 file 或 left+right');
        }
        final lw = await _readWav(_safeChild(dir, lf));
        final rw = await _readWav(_safeChild(dir, rf));
        if (lw.sampleRate != rw.sampleRate) {
          throw HrtfProfileException('directions[$i] L/R 采样率不一致');
        }
        l = lw.monoOrFirst;
        r = rw.monoOrFirst;
        rate = lw.sampleRate;
      }
      if (commonRate == null) {
        commonRate = rate;
      } else if (commonRate != rate) {
        throw HrtfProfileException('各方向 WAV 采样率必须一致（$commonRate vs $rate）');
      }
      if (l.length > maxLen) maxLen = l.length;
      if (r.length > maxLen) maxLen = r.length;
      loaded.add(_LoadedDirection(az.toDouble(), el.toDouble(), l, r));
    }

    var taps = manifest['taps'];
    if (taps is num) {
      taps = taps.toInt();
    } else {
      taps = maxLen > maxTaps ? maxTaps : maxLen;
    }
    if (taps is! int) {
      throw HrtfProfileException('taps 非法');
    }
    if (taps < minTaps) {
      // 过短 HRIR 由引擎侧要求至少 8 tap；补零即可，不必让用户改文件。
      taps = minTaps;
    }
    if (taps > maxTaps) {
      throw HrtfProfileException('taps 必须 ≤ $maxTaps');
    }

    final count = loaded.length;
    final dirs = Float32List(count * 2);
    final left = Float32List(count * taps);
    final right = Float32List(count * taps);
    for (var d = 0; d < count; ++d) {
      dirs[d * 2] = loaded[d].az;
      dirs[d * 2 + 1] = loaded[d].el;
      for (var t = 0; t < taps; ++t) {
        left[d * taps + t] = t < loaded[d].left.length ? loaded[d].left[t] : 0.0;
        right[d * taps + t] =
            t < loaded[d].right.length ? loaded[d].right[t] : 0.0;
      }
    }
    return HrtfProfile(
      name: name,
      sampleRate: commonRate!,
      taps: taps,
      dirs: dirs,
      left: left,
      right: right,
    );
  }

  Uint8List toBytes() {
    final fixed = Uint8List(20 + dirs.lengthInBytes +
        left.lengthInBytes + right.lengthInBytes);
    final fbd = ByteData.sublistView(fixed);
    fbd.setUint8(0, 0x41);
    fbd.setUint8(1, 0x48);
    fbd.setUint8(2, 0x52);
    fbd.setUint8(3, 0x31);
    fbd.setUint32(4, 1, Endian.little);
    fbd.setUint32(8, count, Endian.little);
    fbd.setUint32(12, taps, Endian.little);
    fbd.setUint32(16, sampleRate, Endian.little);
    var off = 20;
    for (final v in dirs) {
      fbd.setFloat32(off, v, Endian.little);
      off += 4;
    }
    for (final v in left) {
      fbd.setFloat32(off, v, Endian.little);
      off += 4;
    }
    for (final v in right) {
      fbd.setFloat32(off, v, Endian.little);
      off += 4;
    }
    return fixed;
  }

  static HrtfProfile fromBytes(Uint8List bytes) {
    if (bytes.length < 20) throw const HrtfProfileException('HRIR 文件过短');
    final bd = ByteData.sublistView(bytes);
    if (bd.getUint8(0) != 0x41 ||
        bd.getUint8(1) != 0x48 ||
        bd.getUint8(2) != 0x52 ||
        bd.getUint8(3) != 0x31) {
      throw const HrtfProfileException('HRIR 文件 magic 不匹配');
    }
    final version = bd.getUint32(4, Endian.little);
    if (version != 1) throw const HrtfProfileException('HRIR 文件版本不支持');
    final count = bd.getUint32(8, Endian.little);
    final taps = bd.getUint32(12, Endian.little);
    final sampleRate = bd.getUint32(16, Endian.little);
    if (count < 1 || count > maxDirections) {
      throw const HrtfProfileException('HRIR 方向数非法');
    }
    if (taps < minTaps || taps > maxTaps) {
      throw const HrtfProfileException('HRIR taps 非法');
    }
    final need = 20 + count * 2 * 4 + count * taps * 4 * 2;
    if (bytes.length < need) throw const HrtfProfileException('HRIR 文件数据不完整');
    var off = 20;
    final dirs = Float32List(count * 2);
    for (var i = 0; i < dirs.length; ++i) {
      dirs[i] = bd.getFloat32(off, Endian.little);
      off += 4;
    }
    final left = Float32List(count * taps);
    for (var i = 0; i < left.length; ++i) {
      left[i] = bd.getFloat32(off, Endian.little);
      off += 4;
    }
    final right = Float32List(count * taps);
    for (var i = 0; i < right.length; ++i) {
      right[i] = bd.getFloat32(off, Endian.little);
      off += 4;
    }
    return HrtfProfile(
      name: 'Saved HRIR',
      sampleRate: sampleRate,
      taps: taps,
      dirs: dirs,
      left: left,
      right: right,
    );
  }
}

class _LoadedDirection {
  final double az;
  final double el;
  final Float32List left;
  final Float32List right;
  _LoadedDirection(this.az, this.el, this.left, this.right);
}

File _safeChild(Directory dir, String relative) {
  // 2026-12-18（审查 M-7）：manifest 是不可信输入——只允许解析包目录内的
  // 相对路径：拒绝 .. 段、绝对路径、盘符、UNC 与控制字符；并对最终 URI
  // 再做一次「仍在 dir 内」的前缀校验（第二道闸，防拼接差异）。
  if (relative.isEmpty ||
      relative.contains('\u0000') ||
      relative.startsWith('/') ||
      relative.startsWith(r'\') ||
      relative.contains(':') ||
      relative.split(RegExp(r'[\\/]')).any((seg) => seg == '..')) {
    throw HrtfProfileException('文件路径必须位于 HRIR 包内: $relative');
  }
  final f = File('${dir.path}${Platform.pathSeparator}$relative');
  var root = dir.absolute.uri.normalizePath().toString();
  if (!root.endsWith('/')) root = '$root/';
  final target = f.absolute.uri.normalizePath().toString();
  if (!target.startsWith(root)) {
    throw HrtfProfileException('文件路径越出 HRIR 目录: $relative');
  }
  return f;
}

class _WavData {
  final int sampleRate;
  final int channels;
  final Float32List left;
  final Float32List right;
  const _WavData(this.sampleRate, this.channels, this.left, this.right);
  Float32List get monoOrFirst => channels == 1 ? left : left;
}

Future<_WavData> _readWav(File file) async {
  if (!file.existsSync()) throw HrtfProfileException('WAV 不存在: ${file.path}');
  // 2026-12-18（审查 M-7）：HRIR 只取前 maxTaps 帧；先限整文件大小，避免
  // readAsBytes 一次性吃进超大文件（UI isolate 长卡顿/OOM）。
  const int maxFileBytes = 4 * 1024 * 1024;
  final int fileLength = await file.length();
  if (fileLength > maxFileBytes) {
    throw HrtfProfileException(
        'WAV 过大（${fileLength}B > ${maxFileBytes}B）: ${file.path}');
  }
  final bytes = await file.readAsBytes();
  if (bytes.length < 44) throw HrtfProfileException('WAV 过短: ${file.path}');
  final bd = ByteData.sublistView(bytes);
  if (_fourcc(bytes, 0) != 'RIFF' || _fourcc(bytes, 8) != 'WAVE') {
    throw HrtfProfileException('不是 WAV: ${file.path}');
  }
  int? fmtOffset;
  int? dataOffset;
  int dataSize = 0;
  var pos = 12;
  while (pos + 8 <= bytes.length) {
    final id = _fourcc(bytes, pos);
    final size = bd.getUint32(pos + 4, Endian.little);
    final body = pos + 8;
    if (id == 'fmt ' && body + 16 <= bytes.length) {
      fmtOffset = body;
    } else if (id == 'data') {
      dataOffset = body;
      dataSize = size;
      break;
    }
    pos = body + size + (size & 1);
  }
  if (fmtOffset == null || dataOffset == null) {
    throw HrtfProfileException('WAV 缺少 fmt/data: ${file.path}');
  }
  final format = bd.getUint16(fmtOffset, Endian.little);
  final channels = bd.getUint16(fmtOffset + 2, Endian.little);
  final sampleRate = bd.getUint32(fmtOffset + 4, Endian.little);
    final bits = bd.getUint16(fmtOffset + 14, Endian.little);
  if (channels < 1 || channels > 2) {
    throw HrtfProfileException('只支持单/双声道 WAV: ${file.path}');
  }
  if (format != 1 && format != 3) {
    throw HrtfProfileException('只支持 PCM/float WAV: ${file.path}');
  }
  dataSize = dataSize.clamp(0, bytes.length - dataOffset);
  final frameBytes = (bits ~/ 8) * channels;
  if (frameBytes <= 0) throw HrtfProfileException('WAV 位深非法');
  // 上层本就只取前 maxTaps(128) 帧，这里不再按巨大 dataSize 分配。
  final frames = (dataSize ~/ frameBytes).clamp(0, HrtfProfile.maxTaps);
  if (frames <= 0) {
    // 空 data 或不完整帧：若放行会被补零成 min-taps 的全零 HRIR，
    // 启用后双耳直达声会被整体静音，必须按无效配置拒绝。
    throw HrtfProfileException('WAV 无完整采样帧: ${file.path}');
  }
  final left = Float32List(frames);
  final right = Float32List(frames);
  var p = dataOffset;
  for (var i = 0; i < frames; ++i) {
    final l = _readSample(bd, p, bits, format);
    final r = channels == 2
        ? _readSample(bd, p + bits ~/ 8, bits, format)
        : l;
    left[i] = l;
    right[i] = r;
    p += frameBytes;
  }
  return _WavData(sampleRate, channels, left, right);
}

double _readSample(ByteData bd, int off, int bits, int format) {
  if (format == 3) {
    if (bits == 32) return bd.getFloat32(off, Endian.little);
    if (bits == 64) return bd.getFloat64(off, Endian.little);
    throw HrtfProfileException('float WAV 仅支持 32/64 位');
  }
  if (bits == 16) {
    return bd.getInt16(off, Endian.little) / 32768.0;
  }
  if (bits == 24) {
    final lo = bd.getUint8(off);
    final mid = bd.getUint8(off + 1);
    final hi = bd.getInt8(off + 2);
    final v = (hi << 16) | (mid << 8) | lo;
    return v / 8388608.0;
  }
  if (bits == 32) {
    return bd.getInt32(off, Endian.little) / 2147483648.0;
  }
  throw HrtfProfileException('不支持 $bits 位 PCM');
}

String _fourcc(Uint8List bytes, int off) =>
    String.fromCharCodes(bytes.sublist(off, off + 4));
