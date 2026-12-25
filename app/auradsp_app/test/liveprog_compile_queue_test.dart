// liveprog_compile_queue_test.dart — APP1-20 修法二 1A 队列单测。
import 'dart:async';

import 'package:auradsp_app/engine/auradsp_ffi.dart' show Status;
import 'package:auradsp_app/engine/isolate/liveprog_compile_queue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveprogCompileQueue (1A)', () {
    test('in-flight 期间只保留最新 pending，被顶掉的请求回 superseded', () async {
      final started = <String>[];
      final completers = <String, Completer<Map<String, dynamic>>>{};
      final results = <String, Map<String, dynamic>>{};
      final queue = LiveprogCompileQueue(
        run: (req) {
          started.add(req.text);
          final c = Completer<Map<String, dynamic>>();
          completers[req.text] = c;
          return c.future;
        },
        onResult: (req, result) {
          results[req.text] = result;
        },
      );

      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'first',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(started, ['first']);

      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'second',
      ));
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'third',
      ));
      expect(results['second']?['superseded'], isTrue);
      expect(results['second']?['msg'], 'superseded');
      expect(results['second']?['rc'], Status.eState);
      expect(results.containsKey('third'), isFalse);
      expect(started, ['first']);
      expect(queue.pendingCount, 1);
      expect(queue.inFlightCount, 1);

      completers['first']!.complete({'rc': Status.ok, 'tookMs': 3});
      await Future<void>.delayed(Duration.zero);
      expect(started, ['first', 'third']);
      expect(results['first']?['rc'], Status.ok);

      completers['third']!.complete({'rc': Status.ok, 'tookMs': 4});
      await Future<void>.delayed(Duration.zero);
      expect(results['third']?['rc'], Status.ok);
      expect(queue.isIdle, isTrue);
    });

    test('in-flight 完成后复用队列，不重复派发已完成的请求', () async {
      final started = <String>[];
      final completers = <String, Completer<Map<String, dynamic>>>{};
      final queue = LiveprogCompileQueue(
        run: (req) {
          started.add(req.text);
          final c = Completer<Map<String, dynamic>>();
          completers[req.text] = c;
          return c.future;
        },
        onResult: (_, _) {},
      );

      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'a',
      ));
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'b',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(started, ['a']);
      completers['a']!.complete({'rc': Status.ok});
      await Future<void>.delayed(Duration.zero);
      expect(started, ['a', 'b']);
      completers['b']!.complete({'rc': Status.ok});
      await Future<void>.delayed(Duration.zero);
      expect(started, ['a', 'b']);
      expect(queue.isIdle, isTrue);
    });

    test('空串照常进入队列并回传结果', () async {
      final seen = <String>[];
      final results = <Map<String, dynamic>>[];
      final queue = LiveprogCompileQueue(
        run: (req) async {
          seen.add(req.text);
          return {'rc': Status.ok, 'tookMs': 1};
        },
        onResult: (_, result) => results.add(result),
      );
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: '',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(seen, ['']);
      expect(results.single['rc'], Status.ok);
    });

    test('close 取消未派发 pending，在途结果仍回传', () async {
      final started = <String>[];
      final completers = <String, Completer<Map<String, dynamic>>>{};
      final results = <String, Map<String, dynamic>>{};
      final queue = LiveprogCompileQueue(
        run: (req) {
          started.add(req.text);
          final c = Completer<Map<String, dynamic>>();
          completers[req.text] = c;
          return c.future;
        },
        onResult: (req, result) => results[req.text] = result,
      );

      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'inflight',
      ));
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'pending',
      ));
      await Future<void>.delayed(Duration.zero);
      queue.close();
      expect(results['pending']?['msg'], 'shutting down');
      expect(results['pending']?['rc'], Status.eState);
      expect(started, ['inflight']);

      completers['inflight']!.complete({'rc': Status.ok});
      await Future<void>.delayed(Duration.zero);
      expect(results['inflight']?['rc'], Status.ok);
      expect(started, ['inflight']);
      expect(queue.isClosed, isTrue);
    });

    test('run 抛异常时转为结构化错误结果，不中断后续请求', () async {
      final results = <String, Map<String, dynamic>>{};
      final queue = LiveprogCompileQueue(
        run: (req) async {
          if (req.text == 'bad') throw StateError('boom');
          return {'rc': Status.ok};
        },
        onResult: (req, result) => results[req.text] = result,
      );
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'bad',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(results['bad']?['rc'], Status.eState);
      expect(results['bad']?['msg'], contains('worker-error'));
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'good',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(results['good']?['rc'], Status.ok);
    });

    test('不同 id 各自独立排队', () async {
      final started = <String>[];
      final completers = <String, Completer<Map<String, dynamic>>>{};
      final queue = LiveprogCompileQueue(
        run: (req) {
          started.add(req.id);
          final c = Completer<Map<String, dynamic>>();
          completers[req.id] = c;
          return c.future;
        },
        onResult: (_, _) {},
      );
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprog.code',
        text: 'stereo',
      ));
      queue.submit(const LiveprogCompileRequest(
        id: 'liveprogmc.code',
        text: 'mc',
      ));
      await Future<void>.delayed(Duration.zero);
      expect(started, ['liveprog.code', 'liveprogmc.code']);
      completers['liveprog.code']!.complete({'rc': Status.ok});
      completers['liveprogmc.code']!.complete({'rc': Status.ok});
      await Future<void>.delayed(Duration.zero);
      expect(queue.isIdle, isTrue);
    });
  });
}
