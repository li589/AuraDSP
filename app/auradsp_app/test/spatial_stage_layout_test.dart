// spatial_stage_layout_test.dart — 声场图动态源表（2026-12-18 UI 复核）
import 'package:auradsp_app/core/spatial_stage_layout.dart';
import 'package:auradsp_app/core/channel_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('虚拟路径固定 5.0 源表', () {
    final p = buildSpatialStageLayout(
      binauralEffective: false,
      channelCount: 2,
      channelsLayout: 0,
      width: 1.0,
      headYaw: 0,
      headPitch: 0,
      elevation: 0,
    );
    expect(p.multichannel, isFalse);
    expect(p.layoutLabel, '5.0');
    expect(p.sources.map((s) => s.label).toList(),
        ['L', 'C', 'R', 'Ls', 'Rs']);
    expect(p.sources[0].azimuthDeg, -30);
    expect(p.sources[3].azimuthDeg, -110);
    expect(p.heightCount, 0);
  });

  test('多声道双耳 4/6/7/8 布局与 5.1.2 高度层', () {
    SpatialStageLayout build(int ch, int layout) => buildSpatialStageLayout(
          binauralEffective: true,
          channelCount: ch,
          channelsLayout: layout,
          width: 1.0,
          headYaw: 0,
          headPitch: 0,
          elevation: 0,
        );

    final quad = build(4, 0);
    expect(quad.layoutLabel, '4.0');
    expect(quad.sources.map((s) => s.label),
        ['FL', 'FR', 'BL', 'BR']);

    final fiveOne = build(6, 0);
    expect(fiveOne.layoutLabel, '5.1');
    expect(fiveOne.sources.map((s) => s.label),
        ['FL', 'FR', 'C', 'SL', 'SR']);

    final sixOne = build(7, 0);
    expect(sixOne.layoutLabel, '6.1');
    expect(sixOne.sources.last.label, 'BC');
    expect(sixOne.sources.last.azimuthDeg, 180);

    final sevenOne = build(8, 0);
    expect(sevenOne.layoutLabel, '7.1');
    expect(sevenOne.sources.length, 7);
    expect(sevenOne.heightCount, 0);

    final fiveOneTwo = build(8, 1);
    expect(fiveOneTwo.layoutLabel, '5.1.2');
    expect(fiveOneTwo.sources.map((s) => s.label),
        ['FL', 'FR', 'C', 'SL', 'SR', 'TFL', 'TFR']);
    expect(fiveOneTwo.heightCount, 2);
    final tfl = fiveOneTwo.sources.firstWhere((s) => s.label == 'TFL');
    expect(tfl.elevationDeg, 30);
    expect(tfl.isHeight, isTrue);
  });

  test('width/headYaw 旋转与 ±180 环绕', () {
    final p = buildSpatialStageLayout(
      binauralEffective: true,
      channelCount: 8,
      channelsLayout: 0,
      width: 1.5,
      headYaw: 90,
      headPitch: 0,
      elevation: 0,
    );
    final fl = p.sources.firstWhere((s) => s.label == 'FL');
    expect(fl.azimuthDeg, -135);
    final bl = p.sources.firstWhere((s) => s.label == 'BL');
    expect(bl.azimuthDeg, spatialStageWrapDeg(-150 * 1.5 - 90));
    expect(bl.azimuthDeg, lessThanOrEqualTo(180));
    expect(bl.azimuthDeg, greaterThanOrEqualTo(-180));

    // 跨正后方：-150*1.5-? 需走 ±180 内的连续值，不允许 360 以上。
    final p2 = buildSpatialStageLayout(
      binauralEffective: false,
      channelCount: 2,
      channelsLayout: 0,
      width: 1.5,
      headYaw: -179,
      headPitch: 0,
      elevation: 0,
    );
    final ls = p2.sources.firstWhere((s) => s.label == 'Ls');
    expect(ls.azimuthDeg, spatialStageWrapDeg(-110 * 1.5 + 179));
  });

  test('headPitch 进入普通/高度源仰角，高度层再叠加 30°', () {
    final p = buildSpatialStageLayout(
      binauralEffective: true,
      channelCount: 8,
      channelsLayout: 1,
      width: 1.0,
      headYaw: 0,
      headPitch: 10,
      elevation: 5,
    );
    final fl = p.sources.firstWhere((s) => s.label == 'FL');
    final tfl = p.sources.firstWhere((s) => s.label == 'TFL');
    expect(fl.elevationDeg, -5); // 5 - 10
    expect(tfl.elevationDeg, 25); // 30 + 5 - 10
  });

  test('非双耳/未知宽度回退虚拟 5.0，布局标签辅助', () {
    final p = buildSpatialStageLayout(
      binauralEffective: true,
      channelCount: 3,
      channelsLayout: 0,
      width: 1.0,
      headYaw: 0,
      headPitch: 0,
      elevation: 0,
    );
    expect(p.multichannel, isFalse);
    expect(p.sources.length, 5);

    expect(spatialLayoutLabel(8, 1), '5.1.2');
    expect(spatialLayoutLabel(8, 0), '7.1');
    expect(spatialLayoutLabel(6, 0), '5.1');
  });

  test('5.1.2 路由/频谱标签使用 TFL/TFR，legacy 保持 BL/BR', () {
    expect(channelLayoutFor(8, layout: 1).map((c) => c.code).toList(),
        ['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'TFL', 'TFR']);
    expect(channelFullMask(8, layout: 1), 0xFF);
    expect(channelLayoutFor(8, layout: 0).map((c) => c.code).toList(),
        ['FL', 'FR', 'C', 'LFE', 'SL', 'SR', 'BL', 'BR']);
  });
}
