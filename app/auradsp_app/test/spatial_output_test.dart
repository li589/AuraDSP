// spatial_output_test.dart — 空间输出目标（spatial.output）契约
//
// BUG-S01/S12（2026-12-17 空间升级）：输出目标决定 binaural 是否生效。
// 本测试钉住三件事：
//  1. ParamSpec/默认值/范围与引擎参数表一致（0=auto、1=耳机、2=扬声器）；
//  2. 扬声器目标下 spatialBinauralActive 必须为 false（物理多声道不被折叠）；
//  3. 耳机目标 + 工作声道 ≥ 4 时才激活双耳；开关关闭或声道不足时 false。
import 'dart:io';

import 'package:auradsp_app/core/config.dart';
import 'package:auradsp_app/core/param_schema.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Directory? tempDir;
  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('spatial_output_');
    ConfigManager.baseDirOverride = tempDir!.path;
  });
  tearDown(() {
    ConfigManager.baseDirOverride = null;
    try {
      tempDir?.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('spatial.output ParamSpec 默认与范围', () {
    final spec = ParamRegistry.spatialOutput;
    expect(spec.id, 'spatial.output');
    expect(spec.section, 'spatial');
    expect(spec.defaultValue, 0);
    expect(spec.min, 0);
    expect(spec.max, 2);
  });

  test('输出目标/声道/开关共同决定 spatialBinauralActive', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setChannelsCountMode(1);
    model.setChannelsCount(6);
    model.setSpatialEnabled(true);
    model.setSpatialBinaural(true);

    // auto（0）：旧行为，允许双耳
    model.setSpatialOutput(0);
    expect(model.spatialBinauralActive, isTrue);

    // 音箱目标：即使 binaural 开关为开也不激活
    model.setSpatialOutput(2);
    expect(model.spatialBinauralActive, isFalse);

    // 耳机目标：6ch 激活
    model.setSpatialOutput(1);
    expect(model.spatialBinauralActive, isTrue);

    // 2ch：无多声道可虚拟化
    model.setChannelsCount(2);
    expect(model.spatialBinauralActive, isFalse);

    // 总开关关闭：不激活
    model.setChannelsCount(6);
    model.setSpatialEnabled(false);
    expect(model.spatialBinauralActive, isFalse);
  });

  test('setSpatialOutput 钳制 0..2', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setSpatialOutput(9);
    expect(model.spatialOutput, 2);
    model.setSpatialOutput(-9);
    expect(model.spatialOutput, 0);
  });

  test('未运行跟踪器时 recenterHeadTracking 清零三轴', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setSpatialHeadAzim(45.0);
    model.setSpatialHeadPitch(20.0);
    model.setSpatialHeadRoll(-15.0);
    model.recenterHeadTracking();
    expect(model.spatialHeadAzim, 0.0);
    expect(model.spatialHeadPitch, 0.0);
    expect(model.spatialHeadRoll, 0.0);
  });

  test('setChannelsLayout(1) 强制 8ch+离散；降宽自动回落 legacy', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setChannelsCountMode(1);
    model.setChannelsCount(8);
    model.setChannelsLayout(1);
    expect(model.channelsLayout, 1);
    expect(model.channelsCount, 8);
    expect(model.channelsMode, 1);
    model.setChannelsLayout(0);
    expect(model.channelsLayout, 0);
    model.setChannelsLayout(1);
    model.setManualChannelsCount(6);
    expect(model.channelsLayout, 0,
        reason: '5.1.2 只存在于 8ch，降到 6ch 时布局必须回落');
  });

  test('声像运动 0/2 清零头部；端口可修改并持久化配置', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setSpatialHeadAzim(45.0);
    model.setSpatialMotion(2);
    expect(model.spatialMotion, 2);
    expect(model.spatialHeadAzim, 0.0);
    model.setSpatialMotion(0);
    expect(model.spatialMotion, 0);
    expect(model.spatialHeadAzim, 0.0);
    model.setHeadTrackerPort(4321);
    expect(model.headTrackerPort, 4321);
    expect(model.config.headTrackerPort, 4321);
    model.setHeadTrackerPort(0);
    expect(model.headTrackerPort, 1, reason: '端口非法值钳到 1');
    model.setSpatialMotionSpeed(999);
    expect(model.spatialMotionSpeed, 180);
    model.setSpatialMotionSpeed(-1);
    expect(model.spatialMotionSpeed, 0);
  });

  test('5.1.2 下切矩阵走 setInt 也会先清 layout（引擎拒绝顺序）', () {
    final model = AppModel(testing: true);
    addTearDown(model.dispose);
    model.setChannelsCountMode(1);
    model.setChannelsCount(8);
    model.setChannelsLayout(1);
    expect(model.channelsLayout, 1);
    model.setInt('channels.mode', 0);
    expect(model.channelsLayout, 0);
    expect(model.channelsMode, 0);
  });
}
