/*
 * preset_active_identity_test.dart — 活跃预设身份带阵营（APP2-24 残余，批 D3，
 * 2026-12-21）。
 *
 * 此前只有 activePresetName：存量/手工拷入用户目录的同名文件让出厂/用户
 * 两行同时高亮；删除同名用户预设还会连带清掉同名出厂预设的活跃身份；
 * 会话恢复内部的 apply 会把阵营改写成 __restored__ 的用户阵营。
 */
import 'package:auradsp_app/core/presets.dart';
import 'package:auradsp_app/core/session_memory.dart';
import 'package:auradsp_app/core/state.dart';
import 'package:flutter_test/flutter_test.dart';

AuraPreset _preset(String name, {bool isFactory = false}) => AuraPreset(
      name: name,
      createdAt: '',
      isFactory: isFactory,
      params: const {
        'bass': {'intensity': 0.4},
      },
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppModel m;

  setUp(() async {
    await PresetLibrary.preloadFactoryAssets();
    m = AppModel(testing: true);
  });

  tearDown(() => m.dispose());

  test('loadPreset 记录阵营：出厂 true、用户 false', () {
    expect(m.loadPreset(_preset('D3 Same', isFactory: true)), 0);
    expect(m.activePresetName, 'D3 Same');
    expect(m.activePresetIsFactory, isTrue);

    expect(m.loadPreset(_preset('D3 Same')), 0);
    expect(m.activePresetName, 'D3 Same');
    expect(m.activePresetIsFactory, isFalse);
  });

  test('saveAsUserPreset：阵营恒为用户', () {
    final resolved = m.saveAsUserPreset('D3 Saved');
    expect(resolved, isNotNull);
    try {
      expect(m.activePresetName, 'D3 Saved');
      expect(m.activePresetIsFactory, isFalse);
    } finally {
      PresetLibrary.deletePreset(_preset(resolved!));
    }
  });

  test('forgetActivePresetIf 按（名字+阵营）：删同名用户预设不动出厂的活跃身份', () {
    m.loadPreset(_preset('D3 Same', isFactory: true));
    m.forgetActivePresetIf('D3 Same');
    expect(m.activePresetName, 'D3 Same',
        reason: '活跃的是出厂预设，被删的是同名用户预设');
    expect(m.activePresetIsFactory, isTrue);

    m.loadPreset(_preset('D3 Same'));
    m.forgetActivePresetIf('D3 Same');
    expect(m.activePresetName, isNull);
    expect(m.activePresetIsFactory, isNull);
  });

  test('阵营未知（旧会话）维持原行为：按名字清除', () {
    m.activePresetName = 'D3 Legacy';
    m.activePresetIsFactory = null;
    m.forgetActivePresetIf('D3 Legacy');
    expect(m.activePresetName, isNull);
  });

  test('会话往返保留阵营（恢复内部的 apply 不得改写）', () {
    final source = AppModel(testing: true);
    addTearDown(source.dispose);
    source.loadPreset(_preset('D3 F', isFactory: true));
    expect(SessionMemory.save(source), isTrue);

    final session = SessionMemory.load()!;
    expect(session['activePresetIsFactory'], isTrue);

    final restored = AppModel(testing: true);
    addTearDown(restored.dispose);
    SessionMemory.restoreMemoryImage(restored, session);
    expect(restored.activePresetName, 'D3 F');
    expect(restored.activePresetIsFactory, isTrue,
        reason: 'restoreMemoryImage 里的 apply 会把身份改成 __restored__ 的用户阵营');
  });

  test('旧会话缺阵营字段 → 未知（面板退回只按名字高亮）', () {
    final source = AppModel(testing: true);
    addTearDown(source.dispose);
    source.loadPreset(_preset('D3 F', isFactory: true));
    expect(SessionMemory.save(source), isTrue);
    final session = SessionMemory.load()!..remove('activePresetIsFactory');

    final restored = AppModel(testing: true);
    addTearDown(restored.dispose);
    restored.activePresetIsFactory = true; // 恢复前的残留值不得被沿用
    SessionMemory.restoreMemoryImage(restored, session);
    expect(restored.activePresetName, 'D3 F');
    expect(restored.activePresetIsFactory, isNull);
  });

  test('resetConfig 连带清空阵营', () {
    m.loadPreset(_preset('D3 Same', isFactory: true));
    m.resetConfig();
    expect(m.activePresetName, isNull);
    expect(m.activePresetIsFactory, isNull);
  });
}
