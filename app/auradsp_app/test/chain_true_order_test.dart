// chain_true_order_test.dart — 第七轮 S1（项 1）链序归真契约。
//
// 定罪背景：链页把旧 19 级呈现为可任意拖拽的线性序、全局信号流面板又
// 按硬编码分桶重排，两者与引擎 process_stereo_chain 的真实执行序都
// 不一致——跨桶拖动图上不动、拖自研级音频零变化。本组契约钉住：
// vendor 子序提取/真序拼合纯函数的不变量 + 面板/链卡的接线形态。
import 'package:auradsp_app/core/effect_registry.dart';
import 'package:flutter_test/flutter_test.dart';

import '_source_guard.dart';

/// 源码不变式读取：锚定包根 + 剥注释（TST2-16），注释里的字样
/// 不再能满足断言，cwd 不同也不会读到错误副本。
String _read(String relPath) => readRepoSource(relPath);

/// 源码契约按「去空白」匹配：`dart format` 会按行长自由折行，
/// 逐字面量匹配会把一次纯格式化误判成行为回归（2026-11-20 P3 实测踩到）。
/// 折行时格式化器还会补尾逗号（`f(a,)`），同样归一掉。
String _squash(String src) =>
    src.replaceAll(RegExp(r'\s+'), '').replaceAll(RegExp(r',\)'), ')');

void main() {
  group('vendor 子序与真序拼合', () {
    test('默认序的 vendor 子序 = 11 级既定相对序', () {
      expect(kDefaultVendorOrder, [
        'tube',
        'comp',
        'bass',
        'eq',
        'arbmag',
        'convolver',
        'ddc',
        'liveprog',
        'crossfeed',
        'stereo',
        'reverb',
      ]);
    });

    test('默认真序 = 钉死段归位 + vendor 默认子序（20 级，deesser 独立）', () {
      expect(kTrueChainDefaultOrder, [
        'filter',
        'deesser',
        'gate',
        'bassmono',
        'dyneq',
        'tube',
        'comp',
        'bass',
        'eq',
        'arbmag',
        'convolver',
        'ddc',
        'liveprog',
        'crossfeed',
        'stereo',
        'reverb',
        'haas',
        'spatial',
        'exciter',
        'loudness',
      ]);
      // 真序与默认 graphOrder 只是钉死级归位差异，成员集合恒等。
      expect(kTrueChainDefaultOrder.toSet(), kDefaultCoreOrder.toSet());
    });

    test('任意交错的存档串规范化后钉死级恒居其位、vendor 子序保真', () {
      // 模拟旧存档：reverb 被拖到最前、loudness 第二、eq 与 tube 互换。
      final legacy =
          'reverb,loudness,eq,gate,comp,tube,filter,bass,dyneq,'
          'arbmag,convolver,ddc,liveprog,crossfeed,stereo,bassmono,haas,'
          'spatial,exciter,output';
      final normalized = trueChainOrderFrom(legacy);
      expect(normalized.length, 20);
      expect(normalized.sublist(0, 5),
          ['filter', 'deesser', 'gate', 'bassmono', 'dyneq']);
      expect(normalized.last, 'loudness');
      expect(normalized.sublist(16), [
        'haas',
        'spatial',
        'exciter',
        'loudness',
      ]);
      // vendor 子序按存档中的相对序：reverb 第一、eq 在 tube 之前。
      expect(vendorSubsequenceOf(normalized), [
        'reverb',
        'eq',
        'comp',
        'tube',
        'bass',
        'arbmag',
        'convolver',
        'ddc',
        'liveprog',
        'crossfeed',
        'stereo',
      ]);
    });

    test('残缺串缺失的 vendor 级按默认相对序回插', () {
      final sub = vendorSubsequenceOf(['eq', 'tube']);
      expect(sub.length, 11);
      expect(sub.toSet(), kChainVendorStages.toSet());
      // 已有级的相对序保真（eq 在 tube 之前是存档原意）。
      expect(sub.indexOf('eq') < sub.indexOf('tube'), isTrue);
      // 缺失级按默认序回插到已有锚点之间：comp/bass 落在 eq 之前、
      // arbmag 起顺次其后（与链卡历史回插口径一致）。
      expect(sub.indexOf('comp') < sub.indexOf('eq'), isTrue);
      expect(sub.indexOf('eq') < sub.indexOf('arbmag'), isTrue);
    });

    test('离散 MC 使用固定真序并忽略 graph.order', () {
      expect(kTrueChainMcOrder, [
        'filter', 'deesser', 'gate', 'dyneq', 'tube', 'bassmono', 'comp', 'eq',
        'arbmag', 'bass', 'convolver', 'ddc', 'liveprog', 'crossfeed',
        'stereo', 'haas', 'spatial', 'exciter', 'reverb', 'loudness',
      ]);
      expect(
        trueChainOrderFrom('reverb,eq,tube,output', discreteMc: true),
        kTrueChainMcOrder,
      );
      for (final id in kTrueChainMcOrder) {
        expect(isChainPinnedStage(id, discreteMc: true), isTrue,
            reason: '$id 在离散 MC 下必须锁定');
      }
    });

    test('钉死/vendor 分类互斥且覆盖全部 20 级', () {
      for (final id in kDefaultCoreOrder) {
        expect(
          isChainVendorStage(id) != isChainPinnedStage(id),
          isTrue,
          reason: '$id 必须恰属一类',
        );
      }
    });
  });

  group('源码契约', () {
    test('信号流面板按真序拼合、无硬编码分桶残留', () {
      final panel = _read(
        'app/auradsp_app/lib/features/chain/chain_scifi_flow_panel.dart',
      );
      expect(panel.contains('vendorSubsequenceOf(widget.order)'), isTrue);
      expect(panel.contains('kChainPinnedHead'), isTrue);
      expect(panel.contains('kChainPinnedTail'), isTrue);
      // 旧分桶的判别式：主桶排除 reverb/loudness 的写法不得回归。
      expect(panel.contains("id != 'reverb'"), isFalse);
      expect(panel.contains("id != 'loudness'"), isFalse);
      expect(panel.contains('widget.model.channelsMode == 1'), isTrue);
    });

    test('链卡展示走真序规范化、钉死级锁定、外部改序重同步', () {
      final card = _squash(
        _read('app/auradsp_app/lib/features/chain/chain_order_card.dart'),
      );
      expect(card.contains('trueChainOrderFrom'), isTrue);
      expect(card.contains('isChainPinnedStage'), isTrue);
      expect(card.contains('discreteMc:_discreteMc'), isTrue);
      expect(card.contains('if(_discreteMc){return;}'), isTrue);
      expect(card.contains('lock_outline_rounded'), isTrue);
      expect(card.contains('addListener(_onModelChanged)'), isTrue);
      expect(
        card.contains('composeTrueChainOrder(vendorSubsequenceOf(_order))'),
        isTrue,
      );
    });

    test('RV22-APP-39：边缘自动滚动仅触屏、按拖拽 pointer 跟踪、dispose 取消', () {
      final card = _squash(
        _read('app/auradsp_app/lib/features/chain/chain_order_card.dart'),
      );
      expect(card.contains('if(!context.usesTouchInput)return;'), isTrue,
          reason: '桌面指针拖拽不得 jumpTo 页面');
      expect(card.contains('_dragPointerId'), isTrue);
      expect(card.contains('e.pointer!=_dragPointerId'), isTrue,
          reason: '第二根手指不得停掉/劫持第一根的边缘滚动');
      expect(card.contains('onPointerUp:_onPointerEnd'), isTrue);
      expect(card.contains('_edgeScrollTimer?.cancel();'), isTrue);
    });

    test('setGraphOrder 改序后广播 UI 通知', () {
      final chain = _read('app/auradsp_app/lib/core/state/state_chain.dart');
      // 字符串感知括号配对取真实函数体（TST2-16），不用定长窗口。
      final body = extractBodyAfter(chain, 'void setGraphOrder');
      expect(body.contains('scheduleAutoSave();'), isTrue);
      expect(body.contains('_notifyUi();'), isTrue);
    });
  });
}
