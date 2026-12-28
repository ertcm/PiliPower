import 'dart:async';

import 'package:PiliPlus/services/alerts/policy.dart';
import 'package:PiliPlus/services/alerts/poll.dart';
import 'package:flutter_test/flutter_test.dart';

int at(int hour, [int minute = 0, int day = 7]) =>
    DateTime(2026, 12, day, hour, minute).millisecondsSinceEpoch ~/ 1000;

final now = at(18);
FeedNotice sample(
  String id, {
  int mid = 1,
  int age = 300,
  bool followed = false,
}) => FeedNotice(id, '作者', '标题', now - age, mid: mid, followed: followed);

void main() {
  AlertHistory fresh() => AlertHistory.restore('', '1/2', now);
  test(
    'local selection times use exclusive ends and no overnight catch-up',
    () {
      final c = fresh();
      for (final hour in [0, 6, 10, 11, 13, 14, 17, 22, 23]) {
        expect(c.deferReason(at(hour), 12, 1), isNotNull);
      }
      for (final hour in [11, 13, 18, 21]) {
        expect(c.deferReason(at(hour, 59), 12, 2), isNull);
      }
      for (final hour in [10, 14, 17, 22]) {
        expect(c.deferReason(at(hour), 12, 2), isNotNull);
      }
      expect(c.deferReason(at(18), 12, 1), isNull);
      expect(c.deferReason(at(22), 12, 0), isNull);
    },
  );

  test(
    'empty successful selection consumes a slot, failed fetch does not',
    () async {
      var calls = 0;
      Future<JsonMap> check(String history) => AlertPoll.collect(
        {
          'daily': 1,
          'recommend': true,
          'history': history,
        },
        scope: '1/2',
        now: now,
        updates: (_) async => [],
        recommendations: () async {
          if (++calls == 1) throw TimeoutException('offline');
          return [sample('stale', age: 8 * 86400)];
        },
      );
      final first = await check('');
      expect(first['summary'], contains('超时'));
      final second = await check(first['history']);
      expect(second['summary'], contains('没有合适'));
      final third = await check(second['history']);
      expect(third['summary'], contains('已筛选'));
      expect(calls, 2);
    },
  );

  test(
    'keeps personalization, filters expired picks and skips repeats',
    () {
      final c = fresh();
      final pick = c.recommend(
        [
          sample('old', age: 8 * 86400),
          sample('new', mid: 99),
          sample('extra'),
        ],
        now,
        12,
        daily: 1,
      );
      expect(pick?.key, 'new');
      final next = at(18, 0, 8);
      final restored = AlertHistory.restore(c.encode(), '1/2', next);
      expect(
        restored
            .recommend(
              [
                sample('new'),
                sample('sameAuthor', mid: 99),
                sample('other'),
              ],
              next,
              12,
              daily: 1,
            )
            ?.key,
        'other',
      );
      expect(
        restored.recommend([sample('late')], next + 3600, 12, daily: 1),
        isNull,
      );
      expect(c.encode(), isNot(contains('作者')));
    },
  );

  test('one selection per slot survives relaunch and switching to daily', () {
    final noon = at(12);
    final c = fresh();
    expect(
      c.recommend([sample('a', age: 25000)], noon, 12, daily: 2),
      isNotNull,
    );
    final restored = AlertHistory.restore(c.encode(), '1/2', now);
    expect(restored.deferReason(at(13), 12, 2), isNotNull);
    expect(restored.deferReason(now, 12, 1), isNotNull);
    expect(restored.deferReason(now, 12, 2), isNull);
    expect(
      restored.recommend([sample('b', mid: 2)], now, 12, daily: 2),
      isNotNull,
    );
    expect(restored.deferReason(at(20), 12, 2), isNotNull);
  });

  test('follow alert defers the feed without spending a selection', () async {
    final c = fresh()..follow([], now - 600);
    var calls = 0;
    Future<JsonMap> check(String history, int time) => AlertPoll.collect(
      {
        'daily': 1,
        'recommend': true,
        'follow': true,
        'history': history,
      },
      scope: '1/2',
      now: time,
      updates: (_) async => [sample('follow')],
      recommendations: () async {
        calls++;
        return [
          sample('follow'),
          sample('anotherUpload', followed: true),
          sample('choice'),
        ];
      },
    );
    final first = await check(c.encode(), now);
    expect(first['notices'], hasLength(1));
    final late = await check(first['history'], now + 1799);
    expect(late['notices'], isEmpty);
    expect(calls, 0);
    final finalRun = await check(late['history'], now + 1800);
    expect(finalRun['notices'].single['key'], 'choice');
    expect(calls, 1);
  });

  test('local filters apply even when rows are valid feed cards', () {
    final rules = RecommendationRules(
      blocked: const {42},
      played: const {123},
      minViews: 200,
      minLikePercent: 3,
      minSeconds: 90,
      blockedTitle: RegExp('广告'),
    );
    FeedNotice? parse(JsonMap extra) => FeedNotice.fromRecommendation({
      'goto': 'av',
      'title': '视频',
      'bvid': 'BV1Bd4y1j7aK',
      'duration': 180,
      'stat': {'view': 1000, 'like': 56},
      'owner': {'mid': 5, 'name': 'UP'},
      ...extra,
    }, rules: rules);
    expect(parse({})?.mid, 5);
    for (final row in <JsonMap>[
      {'cid': 123},
      {
        'owner': {'mid': 42},
        'is_followed': 1,
      },
      {
        'stat': {'view': 1000, 'like': 10},
      },
      {'duration': 22},
      {
        'stat': {'view': 12, 'like': 5},
      },
      {'title': '广告'},
      {
        'rcmd_reason': {'content': '已看过'},
      },
      {'progress': 10},
    ]) {
      expect(parse(row), isNull);
    }
    expect(parse({'is_followed': 1, 'duration': 10}), isNotNull);
  });

  test(
    'server order and independent per-author cooldown survive cursor restore',
    () {
      final history = fresh();
      expect(
        history
            .recommend(
              [sample('first', age: 86400), sample('second', mid: 3)],
              now,
              3,
            )
            ?.key,
        'first',
      );
      expect(
        history.recommend([sample('b', mid: 2)], now + 14400, 3)?.key,
        'b',
      );
      for (var i = 0; i < 300; i++) {
        history.follow([sample('f$i')], now + 14401);
      }
      final restored = AlertHistory.restore(
        history.encode(),
        '1/2',
        now + 28800,
      );
      expect(restored.recent.containsKey('first'), isTrue);
      expect(
        restored.recommend(
          [FeedNotice('new', 'A', 'unrelated', now, mid: 1)],
          now + 28800,
          3,
        ),
        isNull,
      );
      expect(restored.diagnostic, contains('作者冷却'));
      expect(restored.recommend([sample('other')], now + 172801, 3), isNull);
      expect(restored.diagnostic, contains('相似内容'));
      expect(
        restored.recommend(
          [FeedNotice('new', 'A', 'unrelated', now, mid: 1)],
          now + 172801,
          3,
        ),
        isNotNull,
      );
    },
  );
  test('custom slots, age and local feedback', () {
    final h = fresh()
      ..configure({
        'noon': 9,
        'evening': 19,
        'ageDays': 1,
        'muted': ['1'],
        'disliked': ['skip'],
      });
    expect(h.deferReason(at(9), 12, 2), isNull);
    expect(h.deferReason(now, 12, 2), isNotNull);
    expect(
      h
          .recommend(
            [
              sample('a'),
              sample('skip', mid: 3),
              sample('old', mid: 4, age: 86401),
              sample('yes', mid: 5),
            ],
            at(19),
            12,
            daily: 2,
          )
          ?.key,
      'yes',
    );
  });
  test(
    'manual preview outside window leaves recommendation checkpoint intact',
    () async {
      final h = fresh()..recommend([sample('sent')], now, 3);
      final before = h.encode();
      final res = await AlertPoll.collect(
        {'history': before, 'daily': 1, 'preview': true, 'recommend': true},
        scope: '1/2',
        now: at(23),
        updates: (_) async => [],
        recommendations: () async => [sample('new', mid: 2)],
      );
      expect(res['history'], before);
      expect(res['notices'].single['key'], 'new');
    },
  );

  test('app reason text is sanitized and watched items excluded', () {
    final row = {
      'goto': 'av',
      'bvid': 'BV1234567890',
      'owner': {'mid': 123, 'name': '作者'},
      'title': '视频',
      'rcmd_reason': {'text': '关注\n推荐'},
    };
    final card = FeedNotice.fromRecommendation(row)!;
    expect(card.payload(follow: false)['title'], '关注 推荐');
    expect(FeedNotice.fromRecommendation({...row, 'progress': 20}), isNull);
    expect(
      FeedNotice.fromRecommendation({
        ...row,
        'rcmd_reason': {'text': '已看过'},
      }),
      isNull,
    );
  });
  test(
    'a manual preview must not consume pending follows or recommend duplicates',
    () async {
      final h = fresh()..follow([], now - 500);
      final data = await AlertPoll.collect(
        {
          'follow': true,
          'recommend': true,
          'daily': 1,
          'preview': true,
          'history': h.encode(),
        },
        scope: '1/2',
        now: now,
        updates: (_) async => [sample('posted')],
        recommendations: () async => [
          sample('posted'),
          sample('different', mid: 2),
        ],
      );
      expect(data['notices'].map((e) => e['key']), ['posted', 'different']);
      final after = AlertHistory.restore(data['followHistory'], '1/2', now);
      expect(after.lastRecommendation, 0);
      expect(after.lastSample, 0);
      expect(after.recent, isEmpty);
    },
  );
  test('delivered history stays bounded and expires without losing active cooldown', () {
    var h = fresh();
    for (var i = 0; i < 300; i++) {
      final time = now + i * 3600;
      h.recommend([FeedNotice('v$i', '作者', '视频$i', time, mid: i + 1)], time, 1);
    }
    expect(h.recent.length, 256);
    expect(h.encode().length, lessThan(65536));
    final later = AlertHistory.restore(
      h.encode(),
      '1/2',
      now + 300 * 3600 + 30 * 86400,
    );
    expect(later.recent, isEmpty);
    expect(later.creators, isEmpty);
    expect(later.prints, isEmpty);
  });
}
