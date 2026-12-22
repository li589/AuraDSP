// B4 D4d：表现层三语标签与命名规则的固化回归。
//
// RV22-APP-51：chainStage* 5 键 lib 零引用（阶段标签已不由 UI 呈现）
// 已随死键清理删除，原 D5 阶段标签组一并移除；此处保留 D4d 命名组：
// 槽位卡标题键 plugMountedTitleNamed 带 {name} 占位，三语均可用——
// "槽位卡显示用户所选名"的机器可查形式；空 vendor 观感（不显示
// "未知厂商"）由 hero 卡渲染保证，此处断言占位键存在即可兜住键漂移。
import 'package:flutter_test/flutter_test.dart';
import 'package:auradsp_app/l10n/gen/app_localizations.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_zh.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_en.dart';
import 'package:auradsp_app/l10n/gen/app_localizations_ja.dart';

void main() {
  final locales = <String, AppLocalizations Function()>{
    'zh': AppLocalizationsZh.new,
    'en': AppLocalizationsEn.new,
    'ja': AppLocalizationsJa.new,
  };

  group('B4 D4d 槽位卡命名键', () {
    for (final entry in locales.entries) {
      test('${entry.key}：plugMountedTitleNamed 含插槽号与用户所选名', () {
        final l = entry.value();
        final text = l.plugMountedTitleNamed(2, 'Pro-Q 3');
        expect(text.contains('2'), isTrue);
        expect(text.contains('Pro-Q 3'), isTrue);
      });
    }
  });
}
