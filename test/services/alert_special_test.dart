import 'package:PiliPlus/services/alerts/policy.dart';
import 'package:PiliPlus/services/alerts/poll.dart';
import 'package:flutter_test/flutter_test.dart';

const now = 1780000000;
const key = 'BV1Bd4y1j7aK';
const other = 'BV1Bd4y1j7b5';

JsonMap update(int? mid, {bool post = false}) => {
  'id_str': '1234567890123456',
  'type': post ? 'DYNAMIC_TYPE_WORD' : 'DYNAMIC_TYPE_AV',
  'modules': {
    'module_author': {
      'name': '同名',
      'mid': mid,
      'following': true,
      'pub_ts': now,
    },
    'module_dynamic': {
      'major': {
        'archive': {'bvid': key, 'title': '视频'},
      },
      'desc': {'text': '文字'},
    },
  },
};
JsonMap video(int mid) => {
  'goto': 'av',
  'owner': {'mid': mid, 'name': '同名'},
  'bvid': key,
  'cid': 45,
  'pubdate': now,
  'title': '投稿',
};

void main() {
  test('group membership is authoritative even when special is zero', () async {
    const groups = [
      {'tagid': 42, 'name': '特别关注'},
      {'tagid': -10, 'name': '特别关注', 'count': 21},
    ];
    final ids = await readSpecialGroup(groups, (tag, page, size) async {
      expect(tag, -10);
      expect(size, 20);
      return page == 1
          ? List.generate(size, (i) => {'mid': '${i + 1}', 'special': 0})
          : [
              {'mid': 21},
            ];
    });
    expect(ids.length, 21);
    expect(ids, contains(1));
    expect(
      await readSpecialGroup([
        {'tagid': -10, 'name': '特别关注', 'count': 0},
      ], (_, _, _) async => throw StateError('unexpected')),
      isEmpty,
    );
    await expectLater(
      readSpecialGroup(
        groups,
        (_, _, _) async => [
          {'mid': 0},
        ],
      ),
      throwsA(isA<Exception>()),
    );
    await expectLater(
      readSpecialGroup([groups.first], (_, _, _) async => []),
      throwsA(isA<Exception>()),
    );
  });
  test(
    'special scope applies to uploads and text posts by UID, never by name',
    () {
      for (final post in [true, false]) {
        for (final id in [null, 0, 99, 12]) {
          final card = FeedNotice.fromFollow(
            update(id, post: post),
            posts: true,
            onlyAuthors: {12},
          );
          if (id == 12) {
            expect(card?.mid, 12);
            expect(card?.special, isTrue);
          } else {
            expect(card, isNull);
          }
        }
        expect(
          FeedNotice.fromFollow(
            update(12, post: post),
            posts: true,
            onlyAuthors: {},
          ),
          isNull,
        );
      }
    },
  );
  test(
    'special source checks actual owner and retains playback and block filters',
    () {
      expect(
        FeedNotice.fromRecommendation(video(13), specialAuthor: 12),
        isNull,
      );
      expect(
        FeedNotice.fromRecommendation(
          video(12),
          specialAuthor: 12,
          rules: const RecommendationRules(played: {45}),
        ),
        isNull,
      );
      expect(
        FeedNotice.fromRecommendation(
          video(12),
          specialAuthor: 12,
          rules: const RecommendationRules(blocked: {12}),
        ),
        isNull,
      );
      expect(
        FeedNotice.fromRecommendation(video(12), specialAuthor: 12)?.special,
        isTrue,
      );
    },
  );
  test('restricted picks allow eligible followed UPs even with follow alerts but never send other authors', () async {
    final old = FeedNotice.fromFollow(
      update(12),
      posts: false,
      onlyAuthors: {12},
    )!;
    final rec = FeedNotice.fromRecommendation(video(12), specialAuthor: 12)!;
    final result = await AlertPoll.collect(
      {
        'follow': true,
        'recommend': true,
        'followScope': 1,
        'recScope': 1,
        'preview': true,
      },
      scope: 'a',
      now: now,
      updates: (_) async => [old],
      recommendations: () async => [
        const FeedNotice(other, 'UP', '其他', now, mid: 13),
        rec,
      ],
    );
    expect(result['notices'].single['key'], key);
    expect(result['notices'].single['follow'], isFalse);
    expect(result['diagnostic'], contains('非特别关注'));
  });
  test(
    'follow and recommendation scopes independent, no repeat after delivery',
    () async {
      final seed = AlertHistory.restore('', 'a', now)..follow([], now - 60);
      final hit = FeedNotice.fromFollow(
        update(12),
        posts: false,
        onlyAuthors: {12},
      )!;
      final row = FeedNotice.fromRecommendation(video(12), specialAuthor: 12)!;
      const ordinary = FeedNotice(
        other,
        'UP',
        '其他',
        now,
        mid: 13,
        followed: true,
      );
      final result = await AlertPoll.collect(
        {
          'follow': true,
          'recommend': true,
          'followScope': 1,
          'history': seed.encode(),
        },
        scope: 'a',
        now: now,
        updates: (_) async => [ordinary, hit],
        recommendations: () async => [row, ordinary],
      );
      expect(result['notices'].map((v) => v['key']), [key, other]);
      final h = AlertHistory.restore(result['followHistory'], 'a', now)
        ..configure({'recScope': 1});
      expect(h.recommend([row, ordinary], now, 12), isNull);
    },
  );
  test(
    'unavailable special group never consumes a window or falls back',
    () async {
      final res = await AlertPoll.collect(
        {'recScope': 1, 'preview': true, 'recommend': true},
        scope: 'a',
        now: now,
        updates: (_) async => [],
        recommendations: () async => throw Exception('secret'),
      );
      expect(res['notices'], isEmpty);
      expect(res['summary'], isNot(contains('secret')));
      expect(AlertHistory.restore(res['history'], 'a', now).lastSample, 0);
    },
  );
}
