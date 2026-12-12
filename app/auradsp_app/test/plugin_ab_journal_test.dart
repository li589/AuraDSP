// APP1-09/11/33/34/35：A/B meta 落盘结构、journal 多条归因、
// group 合法域守卫、隔离重试透传 skipProbe。
import 'package:auradsp_app/core/plugins/plugin_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('APP1-09 ab meta 合并保留其它槽且 route 键正确', () {
    final existing = <String, dynamic>{
      'slots': {
        '1': {
          'rm1': {'active': 'B'}
        }
      }
    };
    final merged = mergeAbMetaSlots(existing, 0, {
      'rm1': {'active': 'A'},
      'r2': {'active': 'B'},
    });
    final slots = merged['slots'] as Map<String, dynamic>;
    expect((slots['1'] as Map)['rm1'], {'active': 'B'},
        reason: '同插件另一槽 meta 不得被覆盖');
    expect(((slots['0'] as Map)['r2'] as Map)['active'], 'B');
    expect(((slots['0'] as Map)['rm1'] as Map)['active'], 'A');
  });

  test('APP1-33 journal 追加不覆盖、清除只删本进程匹配条目', () {
    var entries = journalAppend(const [], {'path': 'a', 'id': '1', 'pid': 10});
    entries = journalAppend(entries, {'path': 'b', 'id': '2', 'pid': 10});
    entries = journalAppend(entries, {'path': 'c', 'id': '3', 'pid': 99});
    expect(entries.length, 3, reason: '多槽并发归因不得互相覆盖');
    // 同进程同 path+id 重写 = 更新而非重复。
    entries = journalAppend(entries, {'path': 'a', 'id': '1', 'pid': 10, 'beat': 5});
    expect(entries.length, 3);
    final after = journalRemoveOwn(entries, pid: 10, path: 'a');
    expect(after.map((e) => (e as Map)['path']), ['b', 'c'],
        reason: '只删本进程匹配条目，外国条目保留');
  });

  test('APP1-34 VB 未选路/group 越界时入口不下发', () {
    final sent = <Map<String, dynamic>>[];
    final m = PluginManager(commandSender: sent.add);
    m.setVbMultiBus(true);
    m.showEditor(slot: 0, group: -1);
    m.closeEditor(slot: 0, group: -2);
    m.selectAb(0, group: -1, ab: 'B');
    m.resetAb(0, group: 8, ab: 'A');
    expect(sent, isEmpty);
  });

  test('APP1-35 隔离强制重试透传 skipProbe', () {
    final sent = <Map<String, dynamic>>[];
    final m = PluginManager(commandSender: sent.add);
    final meta = PluginMetadata.fromJson({
      'id': 'x',
      'name': 'Slow',
      'path': '/tmp/slow.vst3',
      'format': 'VST3',
      'isCompatible': true,
    });
    m.onPluginProbeCrashed(meta.path, meta.id, 'host-crashed', 1);
    m.loadPlugin(meta, slot: 0, skipProbe: true); // 第一次被隔离拦
    expect(sent, isEmpty);
    m.loadPlugin(meta, slot: 0, skipProbe: true); // 第二次强制
    expect(sent.single['skipProbe'], isTrue,
        reason: '递归重试丢 skipProbe 会让隔离慢插件永远再走预检超时');
  });
}
