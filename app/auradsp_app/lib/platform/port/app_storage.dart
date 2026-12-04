// app_storage.dart — 应用私有存储根目录端口（Android 等受沙箱约束平台）。
//
// 方案：docs/10-架构/Android开发路线与目录重组及首批跨平台兼容方案-2026-12-02.md B1-T3。
// 规则：core 与业务代码只经 PlatformProfile.configDir / dataDir 读取路径；
// Android 在首帧创建 AppModel 前通过本端口获取 Context.filesDir/cacheDir
// 并注入 PlatformProfile，避免 HOME 缺失时退回可被系统清理的临时目录。
abstract interface class AppStoragePort {
  /// 初始化平台存储路径（幂等，无专属路径的平台为空操作）。
  Future<void> init();

  /// 应用配置文件根目录覆盖（如 `<filesDir>/auradsp`）。
  String? get configBaseDir;

  /// 应用用户数据根目录覆盖（如 `<filesDir>/auradsp`）。
  String? get dataBaseDir;

  /// 内置资产解包根目录覆盖（无独立可执行文件旁目录的平台使用）。
  String? get builtinResourcesDir;
}
