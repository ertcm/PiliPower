import 'dart:async';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/pages/danmaku/segment_cache.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart' show CancelToken;

const _length = DmUtils.segLength;

DanmakuElem _item(int ms, [String text = 'same', String sender = 'ok']) =>
    DanmakuElem(progress: ms, content: text, mode: 1, midHash: sender);
DanmakuSegment _segment(int index) => DanmakuSegment(
  [_item(_length * index + 33)],
  filters: RuleFilter.empty(),
  merge: false,
);

void main() {
  testWidgets(
    'a stalled segment releases its slot, backs off and ignores late data',
    (tester) async {
      int now = 0;
      final calls = <CancelToken>[];
      final events = <(int, int, int?, bool)>[];
      final lateReply = Completer<DanmakuSegment?>();
      final cache = DanmakuSegments(
        9,
        (i, token) {
          calls.add(token);
          return calls.length == 1
              ? lateReply.future
              : Future.value(_segment(i));
        },
        clock: () => now,
        loadTimeout: const Duration(seconds: 10),
        onLoad: (i, ms, rows, timeout) => events.add((i, ms, rows, timeout)),
      )..prime(0);
      final first = cache.load(0)!;
      await tester.pump(const Duration(milliseconds: 9999));
      expect(calls.single.isCancelled, isFalse);
      now = 10000;
      await tester.pump(const Duration(milliseconds: 1));
      expect(await first, isNull);
      expect(calls.single.isCancelled, isTrue);
      expect(events, [(0, 10000, null, true)]);
      now = 11999;
      cache.prime(0);
      expect(calls, hasLength(1));
      now++;
      final fresh = await cache.load(0);
      expect(fresh, isNotNull);
      lateReply.complete(_segment(0));
      await tester.pump();
      expect(await cache.load(0), same(fresh));
      expect(events, [(0, 10000, null, true), (0, 0, 1, false)]);
      expect(calls, hasLength(2));
      cache.dispose();
    },
  );

  testWidgets(
    'seeking and disposal cancel deadlines without reporting errors',
    (tester) async {
      final tokens = <CancelToken>[];
      final reports = <int>[];
      final never = Completer<DanmakuSegment?>();
      final cache =
          DanmakuSegments(
              42,
              (i, token) {
                tokens.add(token);
                return never.future;
              },
              loadTimeout: const Duration(seconds: 10),
              onLoad: (i, ms, rows, timeout) => reports.add(i),
            )
            ..prime(0)
            ..prime(_length * 15);
      await tester.pump();
      cache.prime(0);
      await tester.pump();
      expect(tokens, hasLength(3));
      cache.dispose();
      await tester.pump(const Duration(seconds: 11));
      expect(tokens.every((t) => t.isCancelled), isTrue);
      expect(reports, isEmpty);
      never.complete(null);
    },
  );
}
