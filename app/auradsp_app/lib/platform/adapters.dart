// adapters.dart — 平台适配器组合根（按 PlatformProfile.os 装配端口实现）。
//
// 方案：docs/10-架构/APP-目录重组与平台适配层方案-2026-11-01.md §4。
// 允许的依赖方向：
//   UI/features → adapters（拿端口）
//   core → platform/port + platform_profile（只依赖契约，不依赖本文件）
// 门禁 F11 会拦截 core/ import 本文件。
import '../core/ports/null_ports.dart';
import '../core/selection/resource_picker.dart';
import 'android/app_icon_port_impl.dart';
import 'android/root_effect_port_impl.dart';
import 'android/shizuku_port_impl.dart';
import 'autostart/autostart_linux.dart';
import 'autostart/autostart_windows.dart';
import 'capture/android_audio_capture.dart';
import 'dialogs/android_saf_dialog.dart';
import 'dialogs/file_selector_dialog.dart';
import 'media/media_session_android.dart';
import 'media/media_session_linux.dart';
import 'media/media_session_windows.dart';
import 'platform_profile.dart';
import 'plugins/plugin_dirs_desktop.dart';
import 'plugins/plugin_dirs_mobile.dart';
import 'plugins/plugin_dirs_windows.dart';
import 'plugins/plugin_host_linux.dart';
import 'plugins/plugin_host_windows.dart';
import 'port/app_icon.dart';
import 'port/app_storage.dart';
import 'port/audio_capture.dart';
import 'port/audio_devices.dart';
import 'port/autostart.dart';
import 'port/foreground_service.dart';
import 'port/linux_audio.dart';
import 'port/media_session.dart';
import 'port/plugin_dirs.dart';
import 'port/plugin_host.dart';
import 'port/registry.dart';
import 'port/root_effect.dart';
import 'port/system_fx.dart';
import 'systemfx/android_system_fx.dart';
import 'port/shizuku.dart';
import 'port/system_monitor.dart';
import 'port/shell_open.dart';
import 'port/test_source.dart';
import 'port/window.dart';
import 'port/windows_system.dart';
import 'registry/registry_windows.dart';
import 'service/foreground_service_android.dart';
import 'shell/shell_open_desktop.dart';
import 'storage/app_storage_android.dart';
import 'system/linux_audio_devices.dart';
import 'system/linux_virtual_sink_cleanup.dart';
import 'system/system_monitor_factory.dart';
import 'system/windows_system_tools.dart';
import 'test_source/android_test_source.dart';
import 'tray/tray_service.dart';

final class PlatformAdapters {
  PlatformAdapters({
    required this.shell,
    required this.registry,
    required this.autoStart,
    required this.pluginDirs,
    required this.pluginHost,
    required this.mediaSession,
    required this.windowsSystem,
    required this.window,
    required this.picker,
    this.storage = const NullAppStorage(),
    this.foregroundService = const NullForegroundService(),
    this.audioCapture = const NullAudioCapture(),
    this.audioDevices = const NullAudioDeviceEnum(),
    this.shizuku = const NullShizukuPort(),
    this.rootEffect = const NullRootEffectPort(),
    this.appIcon = const NullAppIconPort(),
    this.systemFx = const NullSystemFxPort(),
    this.testSource = const NullTestSource(),
    this.linuxAudio = const NullLinuxAudioPort(),
    this.systemMonitorFactory = const NullSystemMonitorFactory(),
  });

  final ShellOpenPort shell;
  final RegistryPort registry;
  final AutoStartPort autoStart;
  final PluginDirsPort pluginDirs;
  final PluginHostPort pluginHost;
  final MediaSessionPort mediaSession;
  final WindowsSystemPort windowsSystem;
  final WindowPort window;
  final AppStoragePort storage;

  /// 前台服务（离开前台后保活音频处理）；只有 Android 有真实实现。
  final ForegroundServicePort foregroundService;

  /// 无 Root 捕获（MediaProjection → AudioRecord → 引擎 → AudioTrack）；
  /// 只有 Android 有真实实现，其余平台 [NullAudioCapture]。
  final AudioCapturePort audioCapture;

  /// 系统全局效果（session 0 内置 DynamicsProcessing）；只有 Android 有真实实现。
  final SystemFxPort systemFx;

  /// 原生音频设备枚举（Linux ALSA PCM 名）；其余平台空实现。
  final AudioDeviceEnumPort audioDevices;

  /// Shizuku 适配（探测/授权/会话表）；只有 Android 有真实实现。
  final ShizukuPort shizuku;

  /// Root 经典模式的效果 attach 通道；只有 Android 有真实实现。
  final RootEffectPort rootEffect;

  /// 会话列表应用图标（A-05 第 9 轮）；只有 Android 有真实实现。
  final AppIconPort appIcon;

  /// 测试源直通播放（波形/文件）；只有 Android 有真实实现（本地引擎无输出）。
  final TestSourcePort testSource;

  /// Linux 退出清理端口（虚拟 sink 卸载）；其余平台空实现。
  final LinuxAudioPort linuxAudio;

  /// 系统监听实现工厂（Windows/Linux 监听器装配）。
  final SystemMonitorFactory systemMonitorFactory;

  /// 「选择/打开」统一入口（对话框端口 + 校验 + 路径记忆）。
  final ResourcePicker picker;

  static PlatformAdapters? _instance;

  static PlatformAdapters get instance => _instance ??= _create();

  /// 单元测试注入假端口（传 null 恢复默认装配）。
  static void overrideForTest(PlatformAdapters? adapters) {
    _instance = adapters;
  }

  static PlatformAdapters _create() {
    final os = PlatformProfile.os;
    final isWindows = os == 'windows';
    final isDesktop = os == 'windows' || os == 'macos' || os == 'linux';

    final registry =
        isWindows ? const WindowsRegistry() : const NullRegistry();
    // Android 必须走 SAF 桥：file_selector 在那侧回的是 content:// URI，
    // 而引擎与 ResourceGate 只认真实文件路径（见 AndroidSafDialog 头注释）。
    final dialog = os == 'android'
        ? AndroidSafDialog()
        : const FileSelectorDialog();
    final autoStart = isWindows
        ? WindowsAutoStart(registry)
        : os == 'linux'
            ? LinuxAutoStart()
            : const NullAutoStart();
    // 托盘单例同时是 WindowPort；自启端口注入，避免 tray ↔ adapters 循环。
    final window = TrayService.instance..bindAutoStart(autoStart);

    return PlatformAdapters(
      shell: isDesktop
          ? const DesktopShellOpen()
          : const NullShellOpen(),
      registry: registry,
      autoStart: autoStart,
      pluginDirs: switch (os) {
        'windows' => WindowsPluginDirs(registry),
        'macos' || 'linux' => const DesktopPluginDirs(),
        _ => const MobilePluginDirs(),
      },
      pluginHost: isWindows
          ? const WindowsPluginHost()
          : os == 'linux'
              ? const LinuxPluginHost()
              : const NullPluginHost(),
      mediaSession: isWindows
          ? const WindowsMediaSession()
          : os == 'linux'
              ? const LinuxMediaSession()
              : os == 'android'
                  ? const AndroidMediaSession()
                  : const NullMediaSession(),
      windowsSystem: isWindows
          ? const WindowsSystemTools()
          : const NullWindowsSystem(),
      window: window,
      picker: ResourcePicker(dialog: dialog),
      storage: os == 'android' ? AndroidAppStorage() : const NullAppStorage(),
      foregroundService: os == 'android'
          ? AndroidForegroundService()
          : const NullForegroundService(),
      audioCapture:
          os == 'android' ? AndroidAudioCapture() : const NullAudioCapture(),
      audioDevices: os == 'linux'
          ? const NativeAudioDeviceEnum()
          : const NullAudioDeviceEnum(),
      shizuku: os == 'android'
          ? AndroidShizukuPort()
          : const NullShizukuPort(),
      rootEffect:
          os == 'android' ? AndroidRootEffectPort() : const NullRootEffectPort(),
      appIcon: os == 'android' ? AndroidAppIconPort() : const NullAppIconPort(),
      systemFx:
          os == 'android' ? AndroidSystemFx() : const NullSystemFxPort(),
      testSource:
          os == 'android' ? AndroidTestSource() : const NullTestSource(),
      linuxAudio: os == 'linux'
          ? const LinuxVirtualSinkCleanup()
          : const NullLinuxAudioPort(),
      systemMonitorFactory: const PlatformSystemMonitorFactory(),
    );
  }
}
