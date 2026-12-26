import 'dart:convert';

typedef JsonMap = Map<String, dynamic>;

/// A route is derived only from a validated Bilibili identifier. API-supplied
/// links, redirect URLs and HTML never reach Android intents.
final class FeedNotice {
  const FeedNotice(this.key, this.author, this.title, this.published);
  final String key;
  final String author;
  final String title;
  final int published;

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

  static FeedNotice? fromFollow(Object? raw, {required bool posts}) {
    if (raw is! Map || raw['modules'] is! Map) return null;
    final modules = raw['modules'] as Map;
    if (modules['module_ad'] != null || raw['is_top'] == true) return null;
    final user = modules['module_author'];
    final body = modules['module_dynamic'];
    if (user is! Map || body is! Map || user['following'] == false) return null;
    final name = _text(user['name'], 36);
    final time = _number(user['pub_ts']);
    if (name.isEmpty || time <= 0) return null;
    final major = body['major'];
    final video = major is Map ? major['archive'] : null;
    if (video is Map && raw['type'] == 'DYNAMIC_TYPE_AV') {
      final key = video['bvid'];
      final title = _text(video['title'], 110);
      if (key is! String || !_bv.hasMatch(key) || title.isEmpty) return null;
      return FeedNotice(key, name, title, time);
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
    return FeedNotice(id, name, title.isEmpty ? '发布了新动态' : title, time);
  }

  static FeedNotice? fromRecommendation(Object? raw) {
    if (raw is! Map ||
        raw['goto'] != 'av' ||
        raw['ad_info'] != null ||
        raw['is_ad'] == true ||
        raw['is_ad'] == 1) {
      return null;
    }
    final key = raw['bvid'];
    final title = _text(raw['title'], 110);
    if (key is! String || !_bv.hasMatch(key) || title.isEmpty) return null;
    final author = raw['owner'];
    final name = author is Map ? _text(author['name'], 36) : '';
    return FeedNotice(key, name, title, 0);
  }

  JsonMap payload({required bool follow}) => {
    'key': key,
    'follow': follow,
    'title': follow
        ? '$author 更新了${key.startsWith('BV') ? '视频' : '动态'}'
        : author.isEmpty
        ? '推荐视频'
        : '推荐视频 · $author',
    'text': title,
  };
}

/// Compact device-local cursor. Never persist article text, session cookies or
/// personal API responses in the Android job state.
final class AlertHistory {
  AlertHistory._(this.scope, this.since, this.lastRecommendation, this.seen);

  final String scope;
  int since;
  int lastRecommendation;
  final Set<String> seen;

  static AlertHistory restore(String raw, String scope, int now) {
    if (raw.isNotEmpty && raw.length < 16000) {
      try {
        final data = jsonDecode(raw);
        if (data is Map &&
            data['scope'] == scope &&
            data['seen'] is List &&
            data['since'] is int &&
            data['last'] is int) {
          return AlertHistory._(
            scope,
            (data['since'] as int).clamp(0, now),
            (data['last'] as int) > now ? 0 : data['last'] as int,
            (data['seen'] as List).whereType<String>().take(240).toSet(),
          );
        }
      } on FormatException {
        // A damaged cursor or account switch starts with a fresh baseline.
      }
    }
    return AlertHistory._(scope, 0, 0, {});
  }

  bool recommendationDue(int now, int hours) =>
      lastRecommendation == 0 || now - lastRecommendation >= hours * 3600;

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
      if (seen.contains(item.key)) continue;
      if (initial || item.published < floor) {
        seen.add(item.key);
      } else if (fresh.length < 3) {
        fresh.add(item);
        seen.add(item.key);
      }
    }
    if (initial || fresh.length < 3) since = now;
    _trim();
    return fresh;
  }

  FeedNotice? recommend(Iterable<FeedNotice> items, int now, int hours) {
    if (!recommendationDue(now, hours)) return null;
    for (final video in items) {
      if (seen.add(video.key)) {
        lastRecommendation = now;
        _trim();
        return video;
      }
    }
    return null;
  }

  void _trim() {
    while (seen.length > 240) {
      seen.remove(seen.first);
    }
  }

  String encode() => jsonEncode({
    'scope': scope,
    'seen': seen.toList(),
    'since': since,
    'last': lastRecommendation,
  });
}
