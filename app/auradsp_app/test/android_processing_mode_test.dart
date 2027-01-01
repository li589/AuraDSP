/// Android 四模式语义契约（B3，先测后写）。
library;

import 'package:auradsp_app/core/android_processing_mode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AndroidProcessingMode 基础', () {
    test('id 与枚举往返', () {
      expect(AndroidProcessingMode.fromId('rootless'),
          AndroidProcessingMode.rootlessExclusive);
      expect(AndroidProcessingMode.fromId('rootless_attach'),
          AndroidProcessingMode.rootlessAttach);
      expect(AndroidProcessingMode.fromId('rootless_shizuku'),
          AndroidProcessingMode.rootlessShizuku);
      expect(AndroidProcessingMode.fromId('root'),
          AndroidProcessingMode.rootClassic);
      expect(AndroidProcessingMode.fromId('root_enhanced'),
          AndroidProcessingMode.rootEnhanced);
      expect(AndroidProcessingMode.fromId('vaio'), isNull);
      expect(AndroidProcessingMode.fromId(null), isNull);
    });

    test('依赖面：Root 两模式要 root+模块，Shizuku 模式要 Shizuku', () {
      expect(AndroidProcessingMode.rootlessExclusive.requiresRoot, isFalse);
      expect(AndroidProcessingMode.rootlessExclusive.requiresShizuku, isFalse);
      expect(AndroidProcessingMode.rootlessExclusive.mutesSessions, isFalse);
      expect(AndroidProcessingMode.rootlessAttach.requiresRoot, isFalse);
      expect(AndroidProcessingMode.rootlessAttach.requiresShizuku, isFalse);
      expect(AndroidProcessingMode.rootlessAttach.mutesSessions, isTrue);
      expect(AndroidProcessingMode.rootlessShizuku.requiresShizuku, isTrue);
      expect(AndroidProcessingMode.rootlessShizuku.mutesSessions, isTrue);
      expect(AndroidProcessingMode.rootClassic.requiresRoot, isTrue);
      expect(AndroidProcessingMode.rootClassic.requiresShizuku, isFalse);
      expect(AndroidProcessingMode.rootEnhanced.requiresRoot, isTrue);
    });

    test('powerOn 判据按模式分流：Rootless 看捕获，Root 看 attach', () {
      const captureOn = true;
      const effectAttached = false;
      expect(
          AndroidProcessingMode.rootlessExclusive.processingActive(
              captureOn: captureOn, effectAttached: effectAttached),
          isTrue);
      expect(
          AndroidProcessingMode.rootlessAttach.processingActive(
              captureOn: captureOn, effectAttached: effectAttached),
          isTrue);
      expect(
          AndroidProcessingMode.rootlessShizuku.processingActive(
              captureOn: captureOn, effectAttached: effectAttached),
          isTrue);
      expect(
          AndroidProcessingMode.rootClassic.processingActive(
              captureOn: captureOn, effectAttached: effectAttached),
          isFalse);
      expect(
          AndroidProcessingMode.rootEnhanced.processingActive(
              captureOn: false, effectAttached: effectAttached),
          isFalse);
    });
  });

  group('可用性判定', () {
    const none = ModeProbeResult();
    const shizukuReady = ModeProbeResult(
        shizukuInstalled: true,
        shizukuRunning: true,
        shizukuGranted: true);
    const rooted = ModeProbeResult(rootAvailable: true, moduleInstalled: true);
    const rootNoModule = ModeProbeResult(rootAvailable: true);

    test('独占模式恒可用（无额外依赖）', () {
      final r = AndroidModeResolver(probe: none);
      expect(
          r.availability(AndroidProcessingMode.rootlessExclusive).available,
          isTrue);
      expect(
          r.availability(AndroidProcessingMode.rootlessAttach).available,
          isTrue,
          reason: '附加模式不强制依赖 Shizuku/DUMP，缺权限时由设置页提示');
    });

    test('Shizuku 模式：已安装即可选（运行/授权由模式页引导补齐）', () {
      // 未安装 → 不可选（提示需安装）。
      expect(
          const AndroidModeResolver(probe: none)
              .availability(AndroidProcessingMode.rootlessShizuku)
              .reason,
          ModeUnavailableReason.shizukuMissing);
      expect(
          const AndroidModeResolver(
                  probe: ModeProbeResult(
                      shizukuRunning: true, shizukuGranted: true))
              .availability(AndroidProcessingMode.rootlessShizuku)
              .reason,
          ModeUnavailableReason.shizukuMissing,
          reason: '未安装时运行/授权状态残留也不能选');
      // 已安装但未运行/未授权 → 仍可选，避免无法进入引导界面的死循环。
      expect(
          const AndroidModeResolver(
                  probe: ModeProbeResult(shizukuInstalled: true))
              .availability(AndroidProcessingMode.rootlessShizuku)
              .available,
          isTrue);
      expect(
          const AndroidModeResolver(
                  probe: ModeProbeResult(
                      shizukuInstalled: true, shizukuRunning: true))
              .availability(AndroidProcessingMode.rootlessShizuku)
              .available,
          isTrue);
      expect(
          const AndroidModeResolver(probe: shizukuReady)
              .availability(AndroidProcessingMode.rootlessShizuku)
              .available,
          isTrue);
      // 运行前真实就绪条件（shizukuReady）保持不变。
      expect(
          const ModeProbeResult(shizukuInstalled: true).shizukuReady, isFalse);
      expect(
          const ModeProbeResult(
                  shizukuInstalled: true,
                  shizukuRunning: true,
                  shizukuGranted: false)
              .shizukuReady,
          isFalse);
      expect(shizukuReady.shizukuReady, isTrue);
    });

    test('Root 两模式：先查 root 再查模块', () {
      expect(
          const AndroidModeResolver(probe: none)
              .availability(AndroidProcessingMode.rootClassic)
              .reason,
          ModeUnavailableReason.rootMissing);
      expect(
          const AndroidModeResolver(probe: rootNoModule)
              .availability(AndroidProcessingMode.rootClassic)
              .reason,
          ModeUnavailableReason.moduleMissing);
      expect(
          const AndroidModeResolver(probe: rooted)
              .availability(AndroidProcessingMode.rootEnhanced)
              .available,
          isTrue);
    });
  });

  group('有效模式解析（存量值 → 生效模式）', () {
    test('存量可用：原样生效，无回退标记', () {
      final r = AndroidModeResolver(probe: const ModeProbeResult(
          shizukuInstalled: true,
          shizukuRunning: true,
          shizukuGranted: true));
      final out = r.resolve('rootless_shizuku');
      expect(out.mode, AndroidProcessingMode.rootlessShizuku);
      expect(out.fallbackFrom, isNull);
    });

    test('存量 Shizuku：已安装未运行/未授权不回退（由模式页引导）', () {
      final r = const AndroidModeResolver(
          probe: ModeProbeResult(shizukuInstalled: true));
      final out = r.resolve('rootless_shizuku');
      expect(out.mode, AndroidProcessingMode.rootlessShizuku);
      expect(out.fallbackFrom, isNull);
    });

    test('存量 Shizuku：未安装仍回退独占并带出原值', () {
      final r = const AndroidModeResolver(probe: ModeProbeResult());
      final out = r.resolve('rootless_shizuku');
      expect(out.mode, AndroidProcessingMode.rootlessExclusive);
      expect(out.fallbackFrom, AndroidProcessingMode.rootlessShizuku);
    });

    test('存量不可用：回退独占并带出被回退的原值', () {
      final r = const AndroidModeResolver(probe: ModeProbeResult());
      final out = r.resolve('root_enhanced');
      expect(out.mode, AndroidProcessingMode.rootlessExclusive);
      expect(out.fallbackFrom, AndroidProcessingMode.rootEnhanced);
    });

    test('未知/null：直接默认独占，不算回退', () {
      final r = const AndroidModeResolver(probe: ModeProbeResult());
      expect(r.resolve(null).mode, AndroidProcessingMode.rootlessExclusive);
      expect(r.resolve('vaio').mode, AndroidProcessingMode.rootlessExclusive);
      expect(r.resolve('vaio').fallbackFrom, isNull);
    });
  });

  group('一级分组（设置页两层选择）', () {
    test('family：Rootless 两模式归 rootless，Root 两模式归 root', () {
      expect(AndroidProcessingMode.rootlessExclusive.family,
          AndroidProcessingMode.familyRootless);
      expect(AndroidProcessingMode.rootlessAttach.family,
          AndroidProcessingMode.familyRootless);
      expect(AndroidProcessingMode.rootlessShizuku.family,
          AndroidProcessingMode.familyRootless);
      expect(AndroidProcessingMode.rootClassic.family,
          AndroidProcessingMode.familyRoot);
      expect(AndroidProcessingMode.rootEnhanced.family,
          AndroidProcessingMode.familyRoot);
    });

    test('modesOf：分组内模式且顺序稳定（UI 磁贴顺序）', () {
      expect(AndroidProcessingMode.modesOf(AndroidProcessingMode.familyRootless),
          [
            AndroidProcessingMode.rootlessExclusive,
            AndroidProcessingMode.rootlessAttach,
            AndroidProcessingMode.rootlessShizuku,
            AndroidProcessingMode.systemFx,
          ]);
      expect(AndroidProcessingMode.modesOf(AndroidProcessingMode.familyRoot),
          [AndroidProcessingMode.rootClassic, AndroidProcessingMode.rootEnhanced]);
    });
  });
}
