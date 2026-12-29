import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:window_manager/window_manager.dart';

import 'src/app.dart';
import 'src/args.dart';
import 'src/engine/models.dart';

Future<void> main(List<String> argv) async {
  WidgetsFlutterBinding.ensureInitialized();
  final args = SetupArgs.parse(argv);
  // 窗口（0.7 native API）：先隐藏，配置完成后首帧再显示——替代 0.5 的
  // waitUntilReadyToShow（无边框/固定尺寸就绪前不露白）。
  // 静默模式全程无窗口：既不配置/隐藏也不在首帧显示或抢焦点，
  // 避免静默安装/卸载出现等待遮罩或卡死的可见窗口。
  final window = args.silentLike ? null : WindowManager.instance.getCurrent();
  if (window != null) {
    window.hide();
    window.setSize(const Size(920, 600).toNative(), false);
    window.center();
    window.title = 'AuraDSP Setup';
    window.isWindowControlButtonsVisible = false;
    window.titleBarStyle = TitleBarStyle.hidden;
    window.setFrameless(true);
    window.isResizable = false;
  }
  // INS-60：提权校验失败关闭，但须给用户可见说明——此前抛错未捕获，
  // 进程以未处理异常退出、无从诊断（右键以管理员运行向导即命中）。
  try {
    args.validateProtectedSession();
    runApp(SetupApp(args: args, wizard: _loadWizardManifest()));
  } catch (e) {
    // INS-51：静默/自动续跑没有用户可关的错误页，直接带失败码退出。
    if (args.silentLike) exit(kExitFailure);
    runApp(_FatalApp(message: '$e'));
  }
  if (!args.silentLike) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      window?.show();
      window?.focus();
    });
  }
}

/// 读向导运行时根目录的 wizard_manifest.json（pack.py 写入 ZIP-W）。
/// 开发直跑（无清单）时用占位版本，保证 UI 可预览。
WizardManifest _loadWizardManifest() {
  try {
    final f = File(
      p.join(p.dirname(Platform.resolvedExecutable), 'wizard_manifest.json'),
    );
    if (f.existsSync()) {
      return WizardManifest.fromJson(
        jsonDecode(f.readAsStringSync()) as Map<String, dynamic>,
      );
    }
  } catch (_) {}
  return const WizardManifest(
    version: '0.1.0',
    fullVersion: '0.1.0.1',
    payloadSha256: '',
    payloadFiles: [],
  );
}

/// 提权入口校验失败时的最小错误页（失败关闭 + 可诊断）。
class _FatalApp extends StatelessWidget {
  const _FatalApp({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'AuraDSP Setup cannot start in this mode.',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Please run the installer normally (without '
                  '"Run as administrator"); it will request elevation '
                  'itself when needed.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                SelectableText(
                  message,
                  style: const TextStyle(fontFamily: 'Consolas', fontSize: 12),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () =>
                      WindowManager.instance.getCurrent()?.close(),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
