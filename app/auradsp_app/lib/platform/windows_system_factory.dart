// windows_system_factory.dart — Windows 系统工具端口工厂（平台层）。
//
// port/windows_system.dart 只保留契约；无装配环境的调用方（音频隔离体等）
// 经本工厂取实现。UI 侧走 PlatformAdapters / AppModel 注入（含测试替身）。
import 'port/windows_system.dart';
import 'system/windows_system_tools.dart';

WindowsSystemPort createWindowsSystemPort() => const WindowsSystemTools();
