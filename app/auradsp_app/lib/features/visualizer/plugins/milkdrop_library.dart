// MilkDrop 库：显示名与目录扫描的唯一裁决点。
//
// 背景（2026-11-29 方案 §3.3）：下拉与底栏各自派生名字——下拉取声明名、
// 底栏直接取文件名——同一个预设会显示成两个名字。这里把"叫什么"收敛成
// 一个静态函数，UI 两侧都只能读它。

/// MilkDrop 预设库的纯函数集合（无 IO，便于单测）。
abstract final class MilkdropLibrary {
  /// 可识别的脚本扩展名（小写，含点）。
  static const List<String> extensions = <String>['.milk', '.milkdrop'];

  /// 预设显示名，唯一裁决点。
  ///
  /// 优先级：文件内声明名 → 文件名（去扩展名）→ "未命名"。
  /// 声明名会 trim，纯空白视为未声明——否则 UI 会出现一行看不见的空标签。
  static String displayName(String filePath, {String? declared}) {
    final trimmed = declared?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;

    final name = filePath.split(RegExp(r'[\\/]')).last.trim();
    for (final ext in extensions) {
      if (name.toLowerCase().endsWith(ext)) {
        final stem = name.substring(0, name.length - ext.length).trim();
        if (stem.isNotEmpty) return stem;
      }
    }
    return name.isNotEmpty ? name : '未命名';
  }
}
