import 'dart:convert';

import 'package:crypto/crypto.dart';

typedef JsonMap = Map<String, dynamic>;

/// A route is derived only from a validated Bilibili identifier. API-supplied
/// links, redirect URLs and HTML never reach Android intents.
final class FeedNotice {
  const FeedNotice(
    this.key,
    this.author,
    this.title,
    this.published, {
    this.mid = 0,
    this.followed = false,
    this.special = false,
    this.views = 0,
    this.likes = 0,
    this.reason = '',
    this.cover = '',
    this.seconds = 0,
  });
  final String key;
  final String author;
  final String title;
  final int published;
  final int mid;
  final bool followed;
  final bool special;
  final int views;
  final int likes;
  final String reason, cover;
  final int seconds;
  String get fingerprint => title.isEmpty || mid <= 0
      ? ''
      : sha256
            .convert(
              utf8.encode(
                '$mid/$seconds/${title.toLowerCase().replaceAll(
                  RegExp(r'[\s，。！？、,.!?]+'),
                  '',
                )}',
              ),
            )
            .toString()
            .substring(0, 20);

  static final _bv = RegExp(r'^BV[a-zA-Z0-9]{10}$');
  static final _dynamic = RegExp(r'^[1-9][0-9]{5,20}$');

  static String _text(Object? raw, int limit) {
    if (raw is! String) return '';
    final text = raw
        .replaceAll(RegExp(r'[\s\x00-\x1F\u202A-\u202E\u2066-\u2069]+'), ' ')
        .trim();
    return String.fromCharCodes(text.runes.take(limit));
  }

  static int _number(Object? value) => int.tryParse('$value') ?? 0;

  static FeedNotice? fromFollow(
    Object? raw, {
    required bool posts,
    Set<int>? onlyAuthors,
  }) {
    if (raw is! Map || raw['modules'] is! Map) return null;
    final modules = raw['modules'] as Map;
    if (modules['module_ad'] != null || raw['is_top'] == true) return null;
    final user = modules['module_author'];
    final body = modules['module_dynamic'];
    if (user is! Map || body is! Map || user['following'] == false) return null;
    final mid = _number(user['mid']);
    if (onlyAuthors != null && (mid <= 0 || !onlyAuthors.contains(mid))) {
      return null;
    }
    final name = _text(user['name'], 36);
    final time = _number(user['pub_ts']);
    if (name.isEmpty || time <= 0) return null;
    final major = body['major'];
    final video = major is Map ? major['archive'] : null;
    if (video is Map && raw['type'] == 'DYNAMIC_TYPE_AV') {
      final key = video['bvid'];
      final title = _text(video['title'], 110);
      if (key is! String || !_bv.hasMatch(key) || title.isEmpty) return null;
      return FeedNotice(
        key,
        name,
        title,
        time,
        mid: mid,
        special: onlyAuthors != null,
      );
    }
    const kinds = {
      'DYNAMIC_TYPE_DRAW',
      'DYNAMIC_TYPE_WORD',
      'DYNAMIC_TYPE_ARTICLE',
      'DYNAMIC_TYPE_FORWARD',
    };
    final id = raw['id_str'];
    if (!posts ||
        !kinds.contains(raw['type']) ||
        id is! String ||
        !_dynamic.hasMatch(id)) {
      return null;
    }
    final desc = body['desc'];
    final article = major is Map ? major['article'] : null;
    final opus = major is Map ? major['opus'] : null;
    final summary = opus is Map ? opus['summary'] : null;
    final title = _text(
      (desc is Map ? desc['text'] : null) ??
          (article is Map ? article['title'] : null) ??
          (opus is Map ? opus['title'] : null) ??
          (summary is Map ? summary['text'] : null),
      110,
    );
    return FeedNotice(
      id,
      name,
      title.isEmpty ? '发布了新动态' : title,
      time,
      mid: mid,
      special: onlyAuthors != null,
    );
  }

  static FeedNotice? fromRecommendation(
    Object? raw, {
    RecommendationRules rules = const RecommendationRules(),
    int? specialAuthor,
  }) {
    if (raw is! Map ||
        raw['goto'] != 'av' ||
        raw['ad_info'] != null ||
        raw['is_ad'] == true ||
        raw['is_ad'] == 1 ||
        raw['is_ad'] == '1' ||
        raw['is_viewed'] == true ||
        raw['is_viewed'] == 1 ||
        _number(raw['progress']) > 0) {
      return null;
    }
    final key = raw['bvid'];
    final title = _text(raw['title'], 110);
    if (key is! String || !_bv.hasMatch(key) || title.isEmpty) return null;
    final author = raw['owner'];
    final name = author is Map ? _text(author['name'], 36) : '';
    final mid = author is Map ? _number(author['mid']) : 0;
    if (specialAuthor != null && (mid <= 0 || mid != specialAuthor)) {
      return null;
    }
    final stat = raw['stat'];
    final views = stat is Map ? _number(stat['view']) : 0;
    final likes = stat is Map ? _number(stat['like']) : 0;
    final reason = raw['rcmd_reason'];
    final label = reason is Map
        ? (reason['content'] ?? reason['text'])
        : reason;
    if (const {'已看过', '已观看', '看过', '继续观看'}.contains(label)) return null;
    final followed =
        specialAuthor != null ||
        raw['is_followed'] == 1 ||
        raw['is_followed'] == true ||
        label == '已关注' ||
        label == '新关注';
    if (rules.blocked.contains(mid) ||
        rules.played.contains(_number(raw['cid']))) {
      return null;
    }
    if (!followed || !rules.exemptFollowed) {
      final duration = _number(raw['duration']);
      if ((duration > 0 && duration < rules.minSeconds) ||
          (views >= 0 && views < rules.minViews) ||
          (likes >= 0 && likes * 100 < rules.minLikePercent * views) ||
          (rules.blockedTitle?.hasMatch(title) ?? false)) {
        return null;
      }
    }
    return FeedNotice(
      key,
      name,
      title,
      _number(raw['pubdate']),
      mid: mid,
      followed: followed,
      special: specialAuthor != null,
      views: views,
      likes: likes,
      seconds: _number(raw['duration']),
      reason: _text(label, 28),
      cover: _text(raw['pic'], 512),
    );
  }

  JsonMap payload({required bool follow}) => {
    'key': key,
    'follow': follow,
    'author': author,
    'mid': mid,
    'cover': cover,
    'published': published,

    'title': follow
        ? '$author 更新了${key.startsWith('BV') ? '视频' : '动态'}'
        : reason.isNotEmpty
        ? reason
        : author.isEmpty
        ? '推荐视频'
        : '推荐视频 · $author',
    'text': title,
  };
}

/// A read-only subset of home filters. Never copied to the job's preferences.
final class RecommendationRules {
  const RecommendationRules({
    this.blocked = const {},
    this.played = const {},
    this.blockedTitle,
    this.minSeconds = 0,
    this.minViews = 0,
    this.minLikePercent = 0,
    this.exemptFollowed = true,
    this.appSource = true,
    this.desktop = false,
  });
  final Set<int> blocked;
  final Set<int> played;
  final RegExp? blockedTitle;
  final int minSeconds;
  final int minViews;
  final int minLikePercent;
  final bool exemptFollowed, appSource, desktop;
}

/// Compact device-local cursor. Never persist article text, session cookies or
/// personal API responses in the Android job state.
final class AlertHistory {
  AlertHistory._(this.scope, this.since, this.lastRecommendation, this.seen);

  final String scope;
  int since;
  int lastRecommendation;
  int lastFollow = 0;
  int lastSample = 0;
  int lastAuthor = 0;
  final Set<String> seen;
  // Priming the follow cursor is not a delivery. Explicit special picks may
  // include older posts, but must never repeat a delivered follow alert.
  final posted = <String>{};
  bool specialPicks = false, specialUpdates = false;
  final recent = <String, int>{};
  final creators = <String, int>{};
  final prints = <String, int>{};
  int noonStart = 11, eveningStart = 18, ageDays = 7;
  Set<String> muted = {}, disliked = {};
  String diagnostic = '';
  void configure(JsonMap args) {
    specialPicks = args['recScope'] == 1;
    specialUpdates = args['followScope'] == 1;
    noonStart = (args['noon'] as int? ?? 11).clamp(8, 12);
    eveningStart = (args['evening'] as int? ?? 18).clamp(16, 20);
    ageDays = (args['ageDays'] as int? ?? 7).clamp(1, 30);
    muted = (args['muted'] as List? ?? []).whereType<String>().toSet();
    disliked = (args['disliked'] as List? ?? []).whereType<String>().toSet();
  }

  static AlertHistory restore(String raw, String scope, int now) {
    if (raw.isNotEmpty && raw.length <= 65536) {
      try {
        final data = jsonDecode(raw);
        if (data is Map &&
            data['scope'] == scope &&
            data['seen'] is List &&
            data['since'] is int &&
            data['last'] is int) {
          int stamp(String key) {
            final value = data[key];
            return value is int && value > 0 && value <= now ? value : 0;
          }

          final result =
              AlertHistory._(
                  scope,
                  (data['since'] as int).clamp(0, now),
                  (data['last'] as int) > now ? 0 : data['last'] as int,
                  (data['seen'] as List).whereType<String>().take(240).toSet(),
                )
                ..lastFollow = stamp('followAt')
                ..lastSample = stamp('sampleAt')
                ..lastAuthor = data['author'] is int
                    ? data['author'] as int
                    : 0;
          void load(String field, Map<String, int> out, int days) {
            final map = data[field];
            if (map is Map) {
              for (final e in map.entries) {
                final time = e.value;
                if (e.key is String &&
                    time is int &&
                    time <= now &&
                    now - time < days * 86400) {
                  out[e.key] = time;
                }
              }
            }
          }

          final delivered = data['posted'];
          if (delivered is List) {
            result.posted.addAll(delivered.whereType<String>().take(240));
          } else {
            // Old versions cannot distinguish a baseline from a delivered alert.
            result.posted.addAll(result.seen);
          }
          load('recent', result.recent, 30);
          load('authors', result.creators, 2);
          load('prints', result.prints, 14);
          if (result.lastAuthor > 0 &&
              now - result.lastRecommendation < 172800) {
            result.creators['${result.lastAuthor}'] = result.lastRecommendation;
          }
          return result;
        }
      } on FormatException {
        // A damaged cursor or account switch starts with a fresh baseline.
      }
    }
    return AlertHistory._(scope, 0, 0, {});
  }

  // Use the device's local civil date, not UTC days or a rolling 24h timer.
  static DateTime _local(int stamp) =>
      DateTime.fromMillisecondsSinceEpoch(stamp * 1000);

  String? deferReason(int now, int hours, int daily) {
    if (daily == 0) {
      return lastRecommendation != 0 && now - lastRecommendation < hours * 3600
          ? '推荐未到提醒时间'
          : null;
    }
    final current = _local(now);
    final noon = current.hour >= noonStart && current.hour < noonStart + 3;
    final evening =
        current.hour >= eveningStart && current.hour < eveningStart + 4;
    if (!evening && !(daily == 2 && noon)) return '不在精选时段';
    bool today(DateTime t) =>
        t.year == current.year &&
        t.month == current.month &&
        t.day == current.day;
    bool sameSlot(int stamp) {
      final t = _local(stamp);
      return today(t) &&
          (noon
              ? t.hour >= noonStart && t.hour < noonStart + 3
              : t.hour >= eveningStart && t.hour < eveningStart + 4);
    }

    if (daily == 1 && today(_local(lastRecommendation))) return '今天已推荐';
    if (sameSlot(lastRecommendation) || sameSlot(lastSample)) return '本时段已筛选';
    if (lastRecommendation > 0 && now - lastRecommendation < 4 * 3600) {
      return '推荐未到提醒时间';
    }
    if (lastFollow > 0 && now - lastFollow < 1800) return '关注更新优先，推荐稍后再查';
    return null;
  }

  /// Prime the cursor without sending old uploads. Allow a small overlap for
  /// eventually consistent feeds, while bounding notifications per run.
  List<FeedNotice> follow(Iterable<FeedNotice> items, int now) {
    final sorted =
        items
            .where((item) => item.published > 0 && item.published <= now + 120)
            .toList()
          ..sort((a, b) => b.published.compareTo(a.published));
    final fresh = <FeedNotice>[];
    final initial = since == 0;
    final floor = (since - 180).clamp(now - 86400, now);
    for (final item in sorted) {
      if (specialUpdates && !item.special) continue;
      if (seen.contains(item.key) || recent.containsKey(item.key)) continue;
      if (initial || item.published < floor) {
        seen.add(item.key);
      } else if (fresh.length < 3) {
        fresh.add(item);
        posted.add(item.key);
        seen.add(item.key);
      }
    }
    if (initial || fresh.length < 3) since = now;
    if (fresh.isNotEmpty) lastFollow = now;
    _trim();
    return fresh;
  }

  FeedNotice? recommend(
    Iterable<FeedNotice> items,
    int now,
    int hours, {
    int daily = 0,
    bool followsEnabled = false,
    bool preview = false,
  }) {
    if (!preview && deferReason(now, hours, daily) != null) return null;
    if (daily > 0) lastSample = now;
    FeedNotice? pick;
    final counts = <String, int>{};
    for (final video in items) {
      final age = now - video.published;
      final reason = switch (true) {
        _ when specialPicks && !video.special => '非特别关注',
        _
            when (specialPicks ? posted : seen).contains(video.key) ||
                recent.containsKey(video.key) ||
                disliked.contains(video.key) =>
          '已提醒或不感兴趣',
        _ when muted.contains(video.mid.toString()) => '已屏蔽作者',
        _ when !specialPicks && followsEnabled && video.followed => '已关注',
        _
            when video.published <= 0 && (daily > 0 || preview) ||
                age < -120 ||
                video.published > 0 && age > ageDays * 86400 =>
          '时效',
        _
            when video.mid > 0 &&
                now - (creators[video.mid.toString()] ?? -172800) < 172800 =>
          '作者冷却',
        _ when prints.containsKey(video.fingerprint) => '相似内容',
        _ => '',
      };
      if (reason.isEmpty) {
        pick = video;
        break;
      }
      counts[reason] = (counts[reason] ?? 0) + 1;
    }
    diagnostic = [
      '候选 ${items.length}',
      for (final e in counts.entries) '${e.key} ${e.value}',
    ].join(' · ');
    if (pick != null) {
      void remember(Map<String, int> map, String key) {
        map.remove(key);
        map[key] = now;
        while (map.length > 256) {
          map.remove(map.keys.first);
        }
      }

      remember(recent, pick.key);
      if (pick.mid > 0) remember(creators, pick.mid.toString());
      if (pick.fingerprint.isNotEmpty) remember(prints, pick.fingerprint);
      lastRecommendation = now;
      lastAuthor = pick.mid;
      _trim();
    }
    return pick;
  }

  void _trim() {
    while (posted.length > 240) {
      posted.remove(posted.first);
    }
    while (seen.length > 240) {
      seen.remove(seen.first);
    }
  }

  String encode() => jsonEncode({
    'scope': scope,
    'recent': recent,
    'authors': creators,
    'prints': prints,
    'seen': seen.toList(),
    'posted': posted.toList(),
    'since': since,
    'last': lastRecommendation,
    'author': lastAuthor,
    'followAt': lastFollow,
    'sampleAt': lastSample,
  });
}
