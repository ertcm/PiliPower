import 'dart:convert';

import 'package:PiliPlus/services/alerts/policy.dart';
import 'package:PiliPlus/services/alerts/poll.dart';
import 'package:flutter_test/flutter_test.dart';

const key = 'BV1Bd4y1j7aK';
const another = 'BV1Bd4y1j7b5';
const now = 1780000000;
const old = FeedNotice(key, '老投稿', '旧标题', now - 200);
const upload = FeedNotice(another, '更新', '新投稿', now + 5);

JsonMap follow({String kind = 'DYNAMIC_TYPE_AV', String id = key}) => {
  'id_str': '1234567890123456',
  'type': kind,
  'modules': {
    'module_author': {'name': '示例 UP', 'pub_ts': now, 'following': true},
    'module_dynamic': {
      'major': {
        'archive': {'bvid': id, 'title': '一行\n\t测试'},
      },
      'desc': {'text': '图文更新'},
    },
  },
};

void main() {
  test(
    'notifications use validated BVs or dynamic IDs, never arbitrary URLs',
    () {
      final known = FeedNotice.fromFollow(follow(), posts: false)!;
      expect(known.key, key);
      expect(known.title, '一行 测试');
      expect(known.payload(follow: true)['title'], '示例 UP 更新了视频');
      expect(
        FeedNotice.fromFollow(follow(id: 'https://example.org'), posts: true),
        isNull,
      );
      final post = follow(kind: 'DYNAMIC_TYPE_DRAW');
      expect(FeedNotice.fromFollow(post, posts: false), isNull);
      expect(FeedNotice.fromFollow(post, posts: true)?.key, '1234567890123456');
      expect(
        FeedNotice.fromFollow(follow(kind: 'DYNAMIC_TYPE_LIVE'), posts: true),
        isNull,
      );
      post['modules']['module_author']['following'] = false;
      expect(FeedNotice.fromFollow(post, posts: true), isNull);
      expect(FeedNotice.fromFollow({}, posts: true), isNull);
      expect(FeedNotice.fromFollow(null, posts: false), isNull);
    },
  );

  test(
    'recommendation excludes ads, live streams, incomplete and offsite rows',
    () {
      final rec = {
        'goto': 'av',
        'bvid': key,
        'title': '标题',
        'owner': {'name': 'UP'},
        'uri': 'https://example.org',
      };
      final pick = FeedNotice.fromRecommendation(rec)!;
      expect(
        pick.payload(follow: false).toString(),
        isNot(contains('example.org')),
      );
      expect(pick.author, 'UP');
      for (final extra in [
        {'ad_info': {}},
        {'is_ad': 1},
        {'goto': 'live'},
        {'title': ''},
        {'bvid': '../..'},
      ]) {
        expect(FeedNotice.fromRecommendation({...rec, ...extra}), isNull);
      }
    },
  );

  test('initial baseline, repeated, late and out-of-order deliveries', () {
    final cursor = AlertHistory.restore('', 'a', now);
    expect(cursor.follow([old], now), isEmpty);
    expect(cursor.follow([old, upload, upload], now + 30), [upload]);
    expect(cursor.follow([old, upload], now + 40), isEmpty);
    const delayed = FeedNotice('BV1Bd4y1j7ac', 'a', 't', now + 1);
    expect(cursor.follow([delayed], now + 80), [delayed]);
    expect(cursor.recommend([old, upload], now + 90, 12), isNull);
    final json = cursor.encode();
    expect(json, isNot(contains('新投稿')));
    expect(
      AlertHistory.restore(json, 'a', now + 90).follow([upload], now + 100),
      isEmpty,
    );
    expect(AlertHistory.restore(json, 'b', now + 90).since, 0);
    expect(AlertHistory.restore('bad json', 'b', now).since, 0);
  });

  test('bounds a burst, drains remaining items, preserves interval across launches', () {
    final cursor = AlertHistory.restore('', 'a', now)..follow([], now);
    final items = List.generate(5, (i) => FeedNotice('$i', 'UP', '', now + i));
    expect(cursor.follow(items, now + 10).map((i) => i.key), ['4', '3', '2']);
    expect(cursor.follow(items, now + 25).map((i) => i.key), ['1', '0']);
    expect(cursor.recommend([old], now + 25, 12), old);
    final restored = AlertHistory.restore(cursor.encode(), 'a', now + 30);
    expect(restored.recommend([upload], now + 900, 12), isNull);
    expect(restored.recommend([upload], now + 43225, 12), upload);
    for (int i = 0; i < 300; i++) {
      restored.follow([FeedNotice('long$i', 'UP', 'sample', now + i)], now + i);
    }
    expect(
      (jsonDecode(restored.encode())['seen'] as List).length,
      lessThanOrEqualTo(240),
    );
  });

  test('follow has priority over the same recommendation, user settings are independent', () async {
    final c = AlertHistory.restore('', '2/7', now)..follow([], now);
    var tried = false;
    final result = await AlertPoll.collect(
      {
        'follow': true,
        'recommend': true,
        'posts': true,
        'history': c.encode(),
      },
      scope: '2/7',
      now: now + 40,
      updates: (posts) async {
        tried = posts;
        return [upload];
      },
      recommendations: () async => [upload, old],
    );
    expect(tried, isTrue);
    expect((result['notices'] as List).map((v) => v['key']), [another, key]);
    final later = await AlertPoll.collect(
      {
        'recommend': true,
        'history': result['history'],
      },
      scope: '2/7',
      now: now + 400,
      updates: (_) async => throw StateError('must skip'),
      recommendations: () async => throw StateError('must skip'),
    );
    expect(later['notices'], isEmpty);
    expect(later['summary'], contains('未到'));
  });

  test(
    'failed feeds keep independent state and never leak exception text',
    () async {
      final result = await AlertPoll.collect(
        {'follow': true, 'recommend': true},
        scope: 'guest',
        now: now,
        updates: (_) async => throw Exception('sensitive'),
        recommendations: () async => [upload],
      );
      expect(result.toString(), isNot(contains('sensitive')));
      expect(result['notices'], hasLength(1));
      expect(result['primed'], isFalse);
      final retry = await AlertPoll.collect(
        {
          'follow': true,
          'recommend': false,
          'history': result['history'],
        },
        scope: 'guest',
        now: now + 10,
        updates: (_) async => [upload],
        recommendations: () async => [],
      );
      expect(retry['notices'], isEmpty);
      expect(retry['primed'], isTrue);
    },
  );

  test(
    're-enabling follows sets a new baseline without resetting recommendations',
    () async {
      final c = AlertHistory.restore('', '2/7', now)
        ..follow([], now)
        ..recommend([old], now, 6);
      final result = await AlertPoll.collect(
        {
          'history': c.encode(),
          'resetFollow': true,
          'follow': true,
          'recommend': true,
        },
        scope: '2/7',
        now: now + 1200,
        updates: (_) async => [upload],
        recommendations: () async => [upload],
      );
      expect(result['notices'], isEmpty);
      expect(result['primed'], isTrue);
      expect(
        AlertHistory.restore(
          result['history'],
          '2/7',
          now + 1200,
        ).lastRecommendation,
        now,
      );
    },
  );
}
