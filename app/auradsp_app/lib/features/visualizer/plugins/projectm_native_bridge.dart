import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../../../core/debug/debug_trace.dart';
import '../../../core/error_sink.dart';
import '../../../platform/platform_profile.dart';
import '../../../engine/native_library_loader.dart';
import 'milkdrop_preset.dart';
import 'projectm_bridge_contract.dart';

typedef _CreateC = Pointer<Void> Function(Int32, Int32, Float, Int32);
typedef _CreateDart = Pointer<Void> Function(int, int, double, int);
typedef _DestroyC = Int32 Function(Pointer<Void>);
typedef _DestroyDart = int Function(Pointer<Void>);
typedef _ResizeC = Int32 Function(Pointer<Void>, Int32, Int32);
typedef _ResizeDart = int Function(Pointer<Void>, int, int);
typedef _SetActiveC = Int32 Function(Pointer<Void>, Int32);
typedef _SetActiveDart = int Function(Pointer<Void>, int);
typedef _HasContextC = Int32 Function();
typedef _HasContextDart = int Function();
typedef _GetSizeC = Int32 Function(Pointer<Void>);
typedef _GetSizeDart = int Function(Pointer<Void>);
typedef _FeedC = Int32 Function(Pointer<Void>, Pointer<Float>, Int32, Int32);
typedef _FeedDart = int Function(Pointer<Void>, Pointer<Float>, int, int);
typedef _LoadC = Int32 Function(Pointer<Void>, Pointer<Utf8>);
typedef _LoadDart = int Function(Pointer<Void>, Pointer<Utf8>);
typedef _RequestLoadC = Uint64 Function(Pointer<Void>, Pointer<Utf8>);
typedef RequestLoadDart = int Function(Pointer<Void>, Pointer<Utf8>);
typedef _ReadLoadC = Int32 Function(
  Pointer<Void>,
  Uint64,
  Pointer<Utf8>,
  IntPtr,
);
typedef ReadLoadDart = int Function(Pointer<Void>, int, Pointer<Utf8>, int);
typedef _RenderC = Int32 Function(Pointer<Void>, Pointer<Uint8>);
typedef _RenderDart = int Function(Pointer<Void>, Pointer<Uint8>);

typedef ProjectMCreateResult = ({int handle, int width, int height});
typedef ProjectMCreator = Future<ProjectMCreateResult> Function(
  int width,
  int height,
  double fps,
  bool active,
);

Future<void> _destroyProjectMOffUi(int address) {
  return Isolate.run(() {
    final library = NativeLibraryLoader.openFirst(
      PlatformProfile.projectMBridgeLibraryCandidates,
      what: 'projectM bridge',
    );
    final destroy = library.lookupFunction<_DestroyC, _DestroyDart>(
      'auradsp_projectm_destroy',
    );
    if (destroy(Pointer<Void>.fromAddress(address)) != 0) {
      throw StateError('projectM destroy failed');
    }
  });
}

Future<ProjectMCreateResult> _createProjectMOffUi(
  int width,
  int height,
  double fps,
  bool active,
) {
  return Isolate.run(() {
    final library = NativeLibraryLoader.openFirst(
      PlatformProfile.projectMBridgeLibraryCandidates,
      what: 'projectM bridge',
    );
    final hasContext = library.lookupFunction<_HasContextC, _HasContextDart>(
      'auradsp_projectm_has_current_gl_context',
    );
    if (hasContext() == 0) return (handle: 0, width: 0, height: 0);
    final create = library.lookupFunction<_CreateC, _CreateDart>(
      'auradsp_projectm_create_with_activity',
    );
    final getWidth = library.lookupFunction<_GetSizeC, _GetSizeDart>(
      'auradsp_projectm_get_width',
    );
    final getHeight = library.lookupFunction<_GetSizeC, _GetSizeDart>(
      'auradsp_projectm_get_height',
    );
    final handle = create(width, height, fps, active ? 1 : 0);
    if (handle == nullptr) return (handle: 0, width: 0, height: 0);
    return (
      handle: handle.address,
      width: getWidth(handle),
      height: getHeight(handle),
    );
  });
}

/// Real FFI implementation of the optional libprojectM bridge.
///
/// Context ownership (amended 2026-11-23, wiring round W3/W4): the
/// native bridge owns its GL context on its own render thread, so
/// the host no longer proves or provides any context — the previous
/// verifier gate could never pass from a Flutter host and kept the
/// whole chain permanently unavailable.
class ProjectMNativeBridge
    implements
        ProjectMBridge,
        ProjectMAsyncPresetBridge,
        ProjectMActivityController {
  final ValueNotifier<ui.Image?> _frame = ValueNotifier<ui.Image?>(null);
  DynamicLibrary? _library;
  Pointer<Void> _handle = nullptr;
  int _width = 0;
  int _height = 0;
  MilkdropPreset? _preset;

  /// 最近一次发出的异步加载请求 id（VIZ-10）：迟到完成只许更新
  /// 返回给调用方的选择结果，不得回写 [_preset]——与控制器一侧
  /// 的代际裁决对齐（桥此前不认取代关系，A 被 B 取代后迟到成功
  /// 会把 currentPreset 写回 A，dispatcher 在 B 落地前按 A 构造
  /// painter、delegate key 多翻一次）。
  int _latestLoadRequestId = 0;
  bool _disposed = false;
  bool _desiredActive = true;
  Future<bool>? _initializing;
  Pointer<Void>? _pendingHandle;
  Future<void>? _cleanupInFlight;
  Pointer<Void>? _cleanupHandle;
  final ProjectMCreator? creator;
  late _ResizeDart _resize;
  late _SetActiveDart _setActive;
  late _FeedDart _feed;
  late _LoadDart _load;
  late RequestLoadDart _requestLoad;
  late ReadLoadDart _readLoad;
  late _RenderDart _render;
  late _HasContextDart _hasCurrentGlContext;

  bool _ffiBound = false;
  bool _firstFrameLogged = false;
  bool _feedFailureLogged = false;
  bool _renderFailureLogged = false;

  /// 复用的 native 像素缓冲（2026-12-08 内存优化）：
  /// 旧实现每次 renderFrame 都 calloc 一整幅 RGBA，再用
  /// `Uint8List.fromList` 完整拷一份，30fps 下 640×360 每帧 0.88MB、
  /// 每秒 26MB 的分配 churn；核显上这些字节落在共享系统内存，稳态
  /// 驻留会涨到 1.2GB 量级。缓冲改为按尺寸复用，尺寸变化才重建。
  ///
  /// 为什么复用是安全的：`ui.decodeImageFromPixels` 内部走
  /// `ImmutableBuffer.fromUint8List`，该 API 明确「Creates a copy of
  /// the data」（见 flutter/lib/ui/painting.dart），即调用返回时数据已
  /// 被引擎复制走；因此下一次 renderFrame 覆写这块缓冲不会影响仍
  /// 在解码中的图像。
  Pointer<Uint8>? _pixelBuffer;
  int _pixelBufferBytes = 0;

  /// 复用的 PCM 暂存缓冲（2026-12-08）：见 [feedPcm]。
  Pointer<Float>? _pcmBuffer;
  int _pcmBufferLength = 0;

  ProjectMNativeBridge({this.creator});

  /// VIZ-10 可测缝：以脚本化假 FFI 替身 request/read 两函数并置
  /// 可用态，使 requestPresetLoad 的轮询裁决可在单测里演练
  /// （测试环境无原生桥库）。句柄为占位地址，假函数不得解引用。
  @visibleForTesting
  void debugInstallFakeLoadFfi({
    required RequestLoadDart requestLoad,
    required ReadLoadDart readLoad,
  }) {
    _requestLoad = requestLoad;
    _readLoad = readLoad;
    _library = DynamicLibrary.process();
    _handle = Pointer<Void>.fromAddress(0x1);
  }

  @override
  bool get isNative => true;

  @override
  bool get isAvailable => !_disposed && _library != null && _handle != nullptr;

  @override
  bool get isLoaded => _preset != null && isAvailable;

  @override
  String get statusDescription => isAvailable
      ? 'libprojectM hardware accelerated'
      : 'libprojectM bridge not initialized (procedural fallback)';

  @override
  MilkdropPreset? get currentPreset => _preset;

  @override
  ui.Image? get currentFrame => _frame.value;

  @override
  ValueListenable<ui.Image?> get frameListenable => _frame;

  @override
  Future<bool> initialize({
    int width = 1280,
    int height = 720,
    double fps = 60.0,
  }) {
    if (_disposed) return Future<bool>.value(false);
    if (isAvailable) {
      _applyActive();
      return Future<bool>.value(true);
    }
    final existing = _initializing;
    if (existing != null) return existing;
    final future = _initialize(width: width, height: height, fps: fps);
    _initializing = future;
    return future.whenComplete(() {
      if (identical(_initializing, future)) _initializing = null;
    });
  }

  Future<bool> _initialize({
    required int width,
    required int height,
    required double fps,
  }) async {
    if (_pendingHandle != null || _handle != nullptr) {
      await _cleanupPending();
      if (_pendingHandle != null || _handle != nullptr) return false;
    }
    try {
      final created = await (creator ?? _createProjectMOffUi)(
        width,
        height,
        fps,
        _desiredActive,
      );
      if (created.handle == 0) return false;
      final handle = Pointer<Void>.fromAddress(created.handle);
      _pendingHandle = handle;
      final library = NativeLibraryLoader.openFirst(
        PlatformProfile.projectMBridgeLibraryCandidates,
        what: 'projectM bridge',
      );
      _library = library;
      if (!_ffiBound) {
        _resize = library.lookupFunction<_ResizeC, _ResizeDart>(
          'auradsp_projectm_resize',
        );
        _setActive = library.lookupFunction<_SetActiveC, _SetActiveDart>(
          'auradsp_projectm_set_active',
        );
        _hasCurrentGlContext = library
            .lookupFunction<_HasContextC, _HasContextDart>(
              'auradsp_projectm_has_current_gl_context',
            );
        _feed = library.lookupFunction<_FeedC, _FeedDart>(
          'auradsp_projectm_feed_pcm',
        );
        _load = library.lookupFunction<_LoadC, _LoadDart>(
          'auradsp_projectm_load_preset',
        );
        _requestLoad = library.lookupFunction<_RequestLoadC, RequestLoadDart>(
          'auradsp_projectm_request_preset_load',
        );
        _readLoad = library.lookupFunction<_ReadLoadC, ReadLoadDart>(
          'auradsp_projectm_read_preset_load',
        );
        _render = library.lookupFunction<_RenderC, _RenderDart>(
          'auradsp_projectm_render_pixels',
        );
        _ffiBound = true;
      }
      if (_hasCurrentGlContext() == 0) {
        throw StateError('projectM GL platform is unavailable');
      }
      if (_disposed) {
        await _cleanupPending();
        return false;
      }
      _handle = handle;
      _pendingHandle = null;
      _width = created.width;
      _height = created.height;
      if (_width <= 0 || _height <= 0) {
        await _cleanupPending();
        return false;
      }
      _applyActive();
      DebugTrace.instance.log('projectm', 'bridge.initialized');
      return true;
    } catch (e, st) {
      DebugTrace.instance.log('projectm', 'bridge.initialize_failed: $e');
      swallow(e, st);
      await _cleanupPending();
      _library = null;
      return false;
    }
  }

  Future<void> _cleanupPending() async {
    final handle = _pendingHandle ?? _handle;
    if (handle == nullptr) return;
    try {
      await _cleanupNativeHandle(handle);
    } catch (e, st) {
      swallow(e, st);
      return;
    }
    if (identical(_pendingHandle, handle)) _pendingHandle = null;
    if (identical(_handle, handle)) _handle = nullptr;
  }

  Future<void> _cleanupNativeHandle(Pointer<Void> handle) {
    final existing = _cleanupInFlight;
    if (existing != null && identical(_cleanupHandle, handle)) return existing;
    final future = _destroyProjectMOffUi(handle.address);
    _cleanupHandle = handle;
    _cleanupInFlight = future;
    return future.whenComplete(() {
      if (identical(_cleanupInFlight, future)) {
        _cleanupInFlight = null;
        _cleanupHandle = null;
      }
    });
  }

  void _applyActive() {
    if (!isAvailable) return;
    _setActive(_handle, _desiredActive ? 1 : 0);
  }

  @override
  void resize(int width, int height) {
    if (!isAvailable || width <= 0 || height <= 0) return;
    if (_resize(_handle, width, height) != 0) return;
    _width = width;
    _height = height;
  }

  @override
  void setActive(bool active) {
    _desiredActive = active;
    _applyActive();
  }

  @override
  bool loadPreset(MilkdropPreset preset) {
    if (!isAvailable ||
        preset.filePath.isEmpty ||
        preset.filePath.startsWith('builtin:')) {
      return false;
    }
    final path = preset.filePath.toNativeUtf8();
    try {
      final result = _load(_handle, path);
      if (result == 0) {
        _preset = preset;
        DebugTrace.instance.log(
          'projectm',
          'preset.loaded: ${preset.filePath}',
        );
      } else {
        DebugTrace.instance.log(
          'projectm',
          'preset.load_failed: rc=$result path=${preset.filePath}',
        );
      }
      return result == 0;
    } finally {
      malloc.free(path);
    }
  }

  @override
  Future<PresetSelection> requestPresetLoad(
    MilkdropPreset preset, {
    required int generation,
  }) async {
    PresetSelection finish(
      PresetSelectionStatus status,
      String? currentPath,
      String? error,
    ) {
      return PresetSelection(
        requestedPath: preset.filePath,
        generation: generation,
        status: status,
        currentPath: currentPath,
        error: error,
      );
    }

    if (!isAvailable ||
        preset.filePath.isEmpty ||
        preset.filePath.startsWith('builtin:')) {
      DebugTrace.instance.log(
        'projectm',
        'preset.request_rejected: ${preset.filePath}',
      );
      return finish(
        PresetSelectionStatus.failed,
        _preset?.filePath,
        'Native preset path is unavailable',
      );
    }
    final path = preset.filePath.toNativeUtf8();
    final int requestId;
    try {
      requestId = _requestLoad(_handle, path);
    } finally {
      malloc.free(path);
    }
    if (requestId == 0) {
      return finish(
        PresetSelectionStatus.failed,
        _preset?.filePath,
        'Native preset request was rejected',
      );
    }
    _latestLoadRequestId = requestId;

    const bufferSize = 32768;
    final current = calloc<Uint8>(bufferSize);
    final stopwatch = Stopwatch()..start();
    try {
      while (isAvailable && !_disposed) {
        current[0] = 0;
        final result = _readLoad(
          _handle,
          requestId,
          current.cast<Utf8>(),
          bufferSize,
        );
        final currentPath = current[0] == 0
            ? null
            : current.cast<Utf8>().toDartString();
        if (result == 0) {
          if (currentPath != preset.filePath) {
            return finish(
              PresetSelectionStatus.failed,
              currentPath,
              'Native current preset did not match the request',
            );
          }
          // VIZ-10：只有仍是最新请求的成功才回写 _preset；被取代
          // 请求的迟到成功照实返回 ready（原生事实），但不回退
          // currentPreset。
          if (requestId == _latestLoadRequestId) {
            _preset = preset;
            DebugTrace.instance.log(
              'projectm',
              'preset.loaded_async: ${preset.filePath}',
            );
          }
          return finish(PresetSelectionStatus.ready, currentPath, null);
        }
        if (result != 1) {
          final message = result == -4
              ? 'Native preset request was superseded'
              : 'Native preset load failed ($result)';
          return finish(
            PresetSelectionStatus.failed,
            currentPath ?? _preset?.filePath,
            message,
          );
        }
        if (stopwatch.elapsed >= const Duration(seconds: 5)) {
          return finish(
            PresetSelectionStatus.timedOut,
            _preset?.filePath,
            'Preset load timed out',
          );
        }
        // Only this cheap readback runs on the Flutter UI thread. Parse/load
        // executes on the native render queue after request_preset_load.
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      return finish(
        PresetSelectionStatus.failed,
        _preset?.filePath,
        'Native bridge was disposed during preset load',
      );
    } finally {
      calloc.free(current);
      stopwatch.stop();
    }
  }

  @override
  void feedPcm(List<double> pcmFrames, {int channels = 2}) {
    if (!isAvailable || !isValidProjectMPcm(pcmFrames, channels: channels)) {
      return;
    }
    final frames = pcmFrames.length ~/ channels;
    /* Reusable PCM staging buffer (2026-12-08): this runs at the 30 Hz
     * visualizer tick, and the bridge copies the samples into its own queue
     * before returning, so one buffer per geometry is enough. */
    var pcm = _pcmBuffer;
    if (pcm == null || _pcmBufferLength != pcmFrames.length) {
      final previous = _pcmBuffer;
      pcm = calloc<Float>(pcmFrames.length);
      _pcmBuffer = pcm;
      _pcmBufferLength = pcmFrames.length;
      if (previous != null) calloc.free(previous);
    }
    for (var i = 0; i < pcmFrames.length; i++) {
      pcm[i] = pcmFrames[i];
    }
    final result = _feed(_handle, pcm, frames, channels);
    if (result != 0 && !_feedFailureLogged) {
      _feedFailureLogged = true;
      DebugTrace.instance.log(
        'projectm',
        'pcm.feed_failed: rc=$result frames=$frames channels=$channels',
      );
    }
  }

  @override
  int renderFrame() {
    if (!isAvailable || _width <= 0 || _height <= 0) {
      return -2;
    }
    final bytes = _width * _height * 4;
    /* Reusable native pixel buffer (see _pixelBuffer): only rebuilt when
     * the frame geometry changes. */
    var pixels = _pixelBuffer;
    if (pixels == null || _pixelBufferBytes != bytes) {
      final previous = _pixelBuffer;
      pixels = calloc<Uint8>(bytes);
      _pixelBuffer = pixels;
      _pixelBufferBytes = bytes;
      if (previous != null) calloc.free(previous);
    }
    final result = _render(_handle, pixels);
    if (result != 0 && !_renderFailureLogged) {
      _renderFailureLogged = true;
      DebugTrace.instance.log('projectm', 'frame.render_failed: rc=$result');
      return result;
    }
    if (result != 0) return result;
    final frameWidth = _width;
    final frameHeight = _height;
    /* The extra `Uint8List.fromList` copy is gone: the FFI buffer is
     * already a typed view, and decodeImageFromPixels copies the data
     * internally before returning, so pointing it straight at the native
     * buffer is safe. */
    ui.decodeImageFromPixels(
      pixels.asTypedList(bytes),
      frameWidth,
      frameHeight,
      ui.PixelFormat.rgba8888,
      (image) {
        if (_disposed) {
          image.dispose();
          return;
        }
        final previous = _frame.value;
        _frame.value = image;
        previous?.dispose();
        if (!_firstFrameLogged) {
          _firstFrameLogged = true;
          DebugTrace.instance.log(
            'projectm',
            'frame.first: ${frameWidth}x$frameHeight',
          );
        }
      },
      rowBytes: frameWidth * 4,
    );
    return 0;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _desiredActive = false;
    final handle = _pendingHandle ?? _handle;
    if (handle != nullptr) {
      unawaited(
        _cleanupNativeHandle(handle).then(
          (_) {
            if (identical(_pendingHandle, handle)) _pendingHandle = null;
            if (identical(_handle, handle)) _handle = nullptr;
          },
          onError: (Object error, StackTrace stack) {
            swallow(error, stack);
          },
        ),
      );
    }
    _preset = null;
    final image = _frame.value;
    _frame.value = null;
    image?.dispose();
    _frame.dispose();
    // Release the reused pixel buffer (see _pixelBuffer).
    final buffer = _pixelBuffer;
    _pixelBuffer = null;
    _pixelBufferBytes = 0;
    if (buffer != null) calloc.free(buffer);
    // Release the reused PCM staging buffer (see _pcmBuffer).
    final pcmBuffer = _pcmBuffer;
    _pcmBuffer = null;
    _pcmBufferLength = 0;
    if (pcmBuffer != null) calloc.free(pcmBuffer);
    _library = null;
  }
}

/// Central factory for discovering and creating ProjectMBridge instances.
///
/// Probes the platform library candidates once: when a native bridge
/// library exists, the result is the (still uninitialized)
/// [ProjectMNativeBridge] — it opens the library itself inside
/// `initialize` and creates its context-owning native instance.
/// When no library can be opened, the result is the procedural
/// [MockProjectMBridge]. `isNative` therefore means
/// "native library present"; only `isAvailable` (post-initialize)
/// means the native engine is actually rendering.
abstract final class ProjectMBridgeFactory {
  static ProjectMBridge? _instance;

  static ProjectMBridge get instance {
    final current = _instance;
    if (current == null ||
        (current is MockProjectMBridge && current.reprobeOnAccess)) {
      // A missing DLL may appear after application update or first-run asset
      // installation. Never make the first failed probe a permanent fallback.
      // Explicitly injected mocks remain stable for tests and host wiring.
      _instance = create();
    }
    return _instance!;
  }

  @visibleForTesting
  static set instance(ProjectMBridge bridge) => _instance = bridge;

  static ProjectMBridge create() {
    final candidates = PlatformProfile.projectMBridgeLibraryCandidates;
    if (candidates.isEmpty) {
      return MockProjectMBridge(
        statusDescription: 'Platform does not support native plugins',
      );
    }
    try {
      NativeLibraryLoader.openFirst(
        candidates,
        what: 'auradsp_projectm_bridge',
      );
      return ProjectMNativeBridge();
    } catch (e, st) {
      swallow(e, st);
      return MockProjectMBridge(
        statusDescription: 'Native library not found (procedural simulation)',
        reprobeOnAccess: true,
      );
    }
  }
}
