// windows_system.dart — Windows 系统工具端口（驱动 / APO / 端点探测）。
//
// 方案：docs/10-架构/APP-目录重组与平台适配层方案-2026-11-01.md §1/§4。
// 实现内部包含 powershell / python / apo_inspect.exe 的进程调用与脚本路径探测；
// 业务层（core/state）只消费语义化方法，不再拼命令、不再找脚本。
import 'dart:io';

import '../system/windows_system_tools.dart';

/// 无装配环境的调用方（音频隔离体等）取端口实现。UI 侧走
/// PlatformAdapters / AppModel 注入（含测试替身），不经此；
/// 实现本身无状态且各方法以 available 自守，非 Windows 上
/// 行为与 Null 实现等价（失败即 false / 空结果）。
WindowsSystemPort createWindowsSystemPort() => const WindowsSystemTools();

abstract interface class WindowsSystemPort {
  /// 当前平台是否具备这套 Windows 系统工具。
  bool get available;

  /// 在显式环境变量 AURADSP_REPO_ROOT 指向的仓库根内查找文件
  /// （相对候选路径）。APP3-05 后不再从 CWD 祖先隐式搜索：
  /// 未设变量或根无仓库标记恒返回 null。
  String? findRepoFile(List<String> relativeCandidates);

  /// 以可执行文件所在目录为基准查找随包文件（安装版扁平布局）。
  /// 候选为相对可执行文件目录的路径（如 `driver/install_vaio.ps1`）；
  /// 不依赖当前工作目录——安装版定位必须走这一路，源码树查找只作
  /// 开发期兜底（findRepoFile）。
  String? findInstalledFile(List<String> relativeCandidates);

  /// 运行 apo_inspect.exe 获取端点 JSON。
  Future<ProcessResult> inspectAudioDevices(String exePath);

  /// 安装/卸载 AuraVAIO 驱动脚本。
  /// [bundled] = 随包自包含脚本（install_vaio.ps1，无 -Config 参数）；
  /// false = 源码树开发脚本（install_driver.ps1，带 -Config Release）。
  Future<ProcessResult> vaioDriver(
    String scriptPath, {
    required bool install,
    required bool elevated,
    bool bundled = false,
  });

  /// 注册/反注册 Virtual ASIO 驱动脚本。
  /// [bundled] = 随包脚本（register_asio.ps1：无参注册 / -Unregister
  /// 反注册）；false = 源码树开发脚本（register_driver.ps1，-Action 口径）。
  Future<ApoRunResult> asioDriverScript(
    String scriptPath, {
    required bool register,
    required bool elevated,
    bool bundled = false,
  });

  /// apo_config.exe status（非提权；原生工具，2026-11-09 §2.3）。
  Future<ProcessResult> apoStatus(String exePath, double timeout);

  /// apo_config.exe install（可选 UAC 提权 / 复合插槽）。
  /// [propsMode]/[propsFill] 非空时同进程顺带写端点 FX 属性集
  /// （身份令牌 + 声道覆写，第四十一轮；值域同 apoEndpointProps）。
  Future<ApoRunResult> apoInstall(
    String exePath, {
    required String target,
    required bool composite,
    required bool elevated,
    String propsMode = '',
    String propsFill = '',
  });

  /// apo_config.exe uninstall（可选 UAC 提权）。
  Future<ApoRunResult> apoUninstall(
    String exePath, {
    required String target,
    required bool elevated,
  });

  /// apo_config.exe endpoint-props（可选 UAC 提权）：写端点 FX
  /// 属性集——身份令牌 + 声道覆写持久层（第四十一轮 APO 多端点
  /// v2）。[mode]/[fill] ∈ '0' | '1' | 'keep' | 'clear'；
  /// [clear] = true 时整组清除（分离端点前调用）。
  Future<ApoRunResult> apoEndpointProps(
    String exePath, {
    required String target,
    String mode = 'keep',
    String fill = 'keep',
    bool clear = false,
    required bool elevated,
  });

  /// 给目录授予 LocalService 读权限（icacls 按 SID 授予，语言
  /// 无关）：APO 文件中转根的 ACL 准备。同步执行；平台不支持
  /// 或失败返回 false（调用方 best-effort，不因之阻断主流程）。
  bool grantDirReadToLocalService(String dirPath);
}

/// apo_config.exe install/uninstall 的运行结果。
///
/// 提权运行时子进程 stdout 跨不过 UAC 边界（Start-Process
/// 无法重定向提权进程输出）：工具经 --result-file 把最终
/// JSON 裁定写回文件，[toolOk] / [toolError] / [toolMessage]
/// 即工具自报的成败与原因；非提权运行则解析其 stdout JSON。
/// 拿不到工具信息时 [toolOk] 为 null，调用方回退旧判定。
class ApoRunResult {
  const ApoRunResult({
    required this.exitCode,
    this.toolOk,
    this.toolError,
    this.toolMessage,
  });

  /// 工具进程退出码（提权时经 -PassThru 回传子进程码；
  /// 1223 = UAC 取消/拉起失败，APP3-03）。
  final int exitCode;

  /// 工具自报成败；null = 未取得工具裁定。
  final bool? toolOk;
  final String? toolError;
  final String? toolMessage;
}
