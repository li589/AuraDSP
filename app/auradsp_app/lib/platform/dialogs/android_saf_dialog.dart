// android_saf_dialog.dart — Android 文件选择端口实现（SAF + 拷入私有缓存）。
//
// 为什么不直接用 `file_selector`：它在 Android 上回的是 `content://` URI，
// 而引擎与 `ResourceGate` 只认真实文件路径（`File(path).existsSync()`）。
// 这里把「选 → 原生拷进 cacheDir/imports → 回绝对路径」封装成一个端口实现，
// 业务侧（`ResourcePicker` → 各页导入入口）无需知道平台差异。
//
// 目录选择：SAF 的目录树（`ACTION_OPEN_DOCUMENT_TREE`）拿不到可用的真实路径
// （`DocumentFile` 不能当 `File` 用），Android 侧明确返回 null，由 UI 走
// "手输/内置资源库"分支——不静默假装成功。
import 'package:flutter/services.dart';

import '../../core/error_sink.dart';
import '../port/file_dialog.dart';

final class AndroidSafDialog implements FileDialogPort {
  AndroidSafDialog({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.auradsp/saf';

  /// 与 Kotlin 侧 `SafBridge.MAX_BYTES` 同值：原生已挡一次，这里二次防御。
  static const int maxImportBytes = 64 * 1024 * 1024;

  final MethodChannel _channel;

  @override
  Future<String?> openFile({
    String? title,
    List<String> extensions = const [],
    String? initialDirectory,
  }) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'openFile',
        // title/initialDirectory 在 SAF 里由系统 DocumentsUI 接管，不透传
        <String, dynamic>{'extensions': extensions},
      );
      if (result == null) return null; // 用户取消
      final path = (result['path'] as String?)?.trim() ?? '';
      if (path.isEmpty) return null;
      final size = result['size'];
      if (size is int && size > maxImportBytes) {
        // 原生理应已拦；走到这里说明桥被绕过，按失败处理并留痕
        swallow(
          StateError('saf import over limit'),
          StackTrace.current,
        );
        return null;
      }
      return path;
    } on PlatformException catch (e, st) {
      // cancel=null / busy / no_picker / copy_failed 一律按"没选到"处理，
      // 业务侧已有"未选择"分支；错误细节进调试日志。
      swallow(e, st);
      return null;
    } catch (e, st) {
      swallow(e, st);
      return null;
    }
  }

  @override
  Future<String?> selectDirectory({
    String? title,
    String? initialDirectory,
    String? confirmLabel,
  }) async {
    // 见文件头：SAF 目录树没有真实路径，Android 不支持目录型选择。
    return null;
  }
}
