import 'dart:async';

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/services/alerts/policy.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/app_sign.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:hive_ce/hive.dart';

/// The job runs in a short-lived engine, without starting the audio service,
/// opening UI boxes, refreshing sessions or copying credentials to preferences.
final class AlertAccounts {
  AlertAccounts._(this._file, this._bytes, this.main, this.recommend);
  final File _file;
  final Uint8List _bytes;
  final LoginAccount? main;
  final LoginAccount? recommend;

  String get scope => '${main?.mid ?? 0}/${recommend?.mid ?? 0}';

  static Future<AlertAccounts> read(File file) async {
    if (!file.existsSync() || await file.length() > 8 * 1024 * 1024) {
      throw const FormatException('账号数据未就绪');
    }
    final bytes = await file.readAsBytes();
    // A byte-backed box cannot take the live box's write lock or repair it.
    final snapshot = await Hive.openBox<LoginAccount>(
      'alert_snapshot',
      bytes: bytes,
      crashRecovery: false,
    );
    try {
      LoginAccount? accountFor(AccountType type) {
        LoginAccount? active;
        for (final account in snapshot.values) {
          if (account.type.contains(type)) active = account;
        }
        return active;
      }

      return AlertAccounts._(
        file,
        bytes,
        accountFor(.main),
        accountFor(.recommend),
      );
    } finally {
      await snapshot.close();
    }
  }

  Future<bool> unchanged() async =>
      _file.existsSync() &&
      await _file.length() == _bytes.length &&
      listEquals(await _file.readAsBytes(), _bytes);

  // Open byte snapshots, never acquire a lock on the foreground app's boxes.
  // Read filters only when a recommendation is actually due.
  Future<RecommendationRules> rules() async {
    Future<T> readBox<T>(String name, T Function(Box<dynamic>?) read) async {
      final file = File.fromUri(_file.parent.uri.resolve('$name.hive'));
      if (!file.existsSync()) return read(null);
      if (await file.length() > 8 * 1024 * 1024) {
        throw const _FeedError('本地筛选数据过大，已跳过推荐');
      }
      final snapshot = await Hive.openBox<dynamic>(
        'alert_$name',
        bytes: await file.readAsBytes(),
        crashRecovery: false,
      );
      try {
        return read(snapshot);
      } finally {
        await snapshot.close();
      }
    }

    final blocked = await readBox('localcache', (box) {
      final ids = box?.get(LocalCacheKey.blackMids);
      return ids is Iterable ? ids.whereType<int>().toSet() : <int>{};
    });
    final played = await readBox(
      'watchprogress',
      (box) => <int>{
        if (box != null)
          for (final key in box.keys)
            if (box.get(key) case final int ms when ms > 0)
              ?int.tryParse('$key'),
      },
    );
    return readBox('setting', (box) {
      int limit(String key) => int.tryParse('${box?.get(key)}') ?? 0;
      final pattern = box?.get(SettingBoxKey.banWordForRecommend);
      return RecommendationRules(
        blocked: blocked,
        desktop: box?.get(SettingBoxKey.rcmdSource) == 2,
        appSource: switch (box?.get(SettingBoxKey.rcmdSource)) {
          0 => true,
          1 || 2 => false,
          _ => box?.get(SettingBoxKey.appRcmd) != false,
        },
        played: played,
        blockedTitle: pattern is String && pattern.isNotEmpty
            ? RegExp(pattern, caseSensitive: false)
            : null,
        minSeconds: limit(SettingBoxKey.minDurationForRcmd),
        minViews: limit(SettingBoxKey.minPlayForRcmd),
        minLikePercent: limit(SettingBoxKey.minLikeRatioForRecommend),
        exemptFollowed:
            box?.get(SettingBoxKey.exemptFilterForFollowed) != false,
      );
    });
  }
}

class _FeedError implements Exception {
  const _FeedError(this.reason);
  final String reason;
}

/// Match the server's built-in group, never a user-created namesake.
/// A row inside this group can have special=0 on the group-list endpoint.
Future<Set<int>> readSpecialGroup(
  Object? groups,
  Future<Object?> Function(int tag, int page, int size) fetch,
) async {
  if (groups is! List) throw const _FeedError('未取得关注分组');
  final group = groups.whereType<Map>().where((e) {
    final id = int.tryParse('${e["tagid"]}');
    return id != null && id < 0 && (e['name'] == '特别关注' || e['name'] == '特別關注');
  }).firstOrNull;
  if (group == null) throw const _FeedError('找不到特别关注分组');
  final tag = int.parse('${group["tagid"]}');
  final count = int.tryParse('${group["count"]}');
  const size = 20;
  final ids = <int>{};
  if (count == 0) return ids;
  for (var page = 1; page <= 10; page++) {
    final rows = await fetch(tag, page, size);
    if (rows == null || rows is List && rows.isEmpty) break;
    if (rows is! List) throw const _FeedError('特别关注列表格式异常');
    final before = ids.length;
    for (final row in rows.whereType<Map>()) {
      final id = int.tryParse(row['mid'].toString());
      if (id != null && id > 0) ids.add(id);
    }
    if (count != null && ids.length > count) {
      throw const _FeedError('名单有变化，请重新检查');
    }
    if (ids.length == count || ids.length == before || rows.length < size) {
      break;
    }
  }
  if (count != null && ids.length < count) throw const _FeedError('特别关注名单不完整');
  return ids;
}

final class AlertFeeds {
  AlertFeeds(this.accounts, this.args, this.scope);
  final JsonMap args;
  final String scope;
  String source = '', cache = '';
  int scanned = 0;
  LoginAccount? get selected => switch (args['role']) {
    1 => accounts.main,
    2 => null,
    _ => accounts.recommend,
  };
  final AlertAccounts accounts;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..userAgent = BrowserUa.pc;
  void close() => _client.close(force: true);

  final _groups = <int, Future<Set<int>>>{};
  Future<Set<int>> _special(LoginAccount account) async {
    final ids = await _groups.putIfAbsent(
      account.mid,
      () async => readSpecialGroup(
        await _data(Api.followUpTag, {}, account),
        (tag, page, size) => _data(Api.followUpGroup, {
          'tagid': tag,
          'mid': account.mid,
          'pn': page,
          'ps': size,
          'order_type': '',
        }, account),
      ),
    );
    if (ids.isEmpty) throw const _FeedError('暂无特别关注');
    return ids;
  }

  Future<JsonMap> _get(
    String path,
    Map<String, Object> params,
    LoginAccount? account,
  ) async {
    final data = await _data(path, params, account);
    if (data is! JsonMap) throw const _FeedError('返回数据异常');
    return data;
  }

  Future<Object?> _data(
    String path,
    Map<String, Object> params,
    LoginAccount? account,
  ) async {
    final app = path == Api.recommendListApp;
    final uri = app
        ? Uri.parse(path).replace(
            queryParameters: params.map((k, v) => MapEntry(k, v.toString())),
          )
        : Uri.parse(
            '${HttpString.apiBaseUrl}$path',
          ).replace(
            queryParameters: params.map((k, v) => MapEntry(k, v.toString())),
          );
    if (uri.scheme != 'https' ||
        uri.host != (app ? 'app.bilibili.com' : 'api.bilibili.com')) {
      throw const _FeedError('请求地址不可用');
    }
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    request.headers
      ..set('Accept', 'application/json')
      ..set('Referer', 'https://www.bilibili.com/')
      ..set('Origin', 'https://www.bilibili.com');
    if (app) {
      request.headers.set('User-Agent', Constants.userAgent);
      if (account != null) request.headers.set('buvid', account.buvid);
    } else if (account != null) {
      final cookies = await account.cookieJar.loadForRequest(uri);
      request.cookies.addAll(
        cookies.where(
          (cookie) =>
              const {
                'SESSDATA',
                'DedeUserID',
                'bili_jct',
                'DedeUserID__ckMd5',
                'buvid3',
                'buvid4',
              }.contains(cookie.name) &&
              !RegExp(r'[\r\n;]').hasMatch(cookie.value),
        ),
      );
    }
    final response = await request.close();
    if (response.statusCode != 200) {
      throw _FeedError('服务暂不可用（HTTP ${response.statusCode}）');
    }
    final builder = BytesBuilder(copy: false);
    await for (final part in response) {
      if (builder.length + part.length > 4 * 1024 * 1024) {
        throw const _FeedError('返回数据过大');
      }
      builder.add(part);
    }
    final raw = jsonDecode(utf8.decode(builder.takeBytes()));
    if (raw is! JsonMap) throw const _FeedError('返回数据异常');
    final data = raw['data'];
    if (path == Api.userInfo && data is JsonMap && data['wbi_img'] is Map) {
      return data;
    }
    if (raw['code'] == -101) throw const _FeedError('请重新登录');
    if (raw['code'] != 0) throw const _FeedError('服务暂不可用');
    return data;
  }

  Future<Uint8List?> thumbnail(String value) async {
    final url = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    if (url == null ||
        !const {'https', 'http'}.contains(url.scheme) ||
        !url.host.endsWith('.hdslb.com') ||
        url.userInfo.isNotEmpty ||
        url.hasPort) {
      return null;
    }
    final req = await _client.getUrl(
      Uri.https(url.host, '${url.path}@320w_180h_1c.webp'),
    );
    req.followRedirects = false;
    final res = await req.close();
    if (res.statusCode != 200 ||
        res.headers.contentType?.primaryType != 'image') {
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in res) {
      if (bytes.length + chunk.length > 120000) return null;
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  Future<List<FeedNotice>> updates(bool posts) async {
    if (accounts.main == null) throw const _FeedError('请先登录主账号');
    final cursor = AlertHistory.restore(
      args['history'] as String? ?? '',
      scope,
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    final main = accounts.main!;
    final group = args['followScope'] == 1 ? await _special(main) : null;
    return _dynamics(
      main,
      posts: posts,
      group: group,
      since: args['resetFollow'] == true ? 0 : cursor.since,
    );
  }

  // A poll may check follows and recommendations for the same account.
  // Reuse identical pages for that run only, never across accounts or jobs.
  final _pages = <(int, int?, bool, String), Future<JsonMap>>{};

  Future<List<FeedNotice>> _dynamics(
    LoginAccount account, {
    required bool posts,
    Set<int>? group,
    required int since,
  }) async {
    final out = <FeedNotice>[];
    final offsets = <String>{};
    final host = group?.length == 1 ? group!.single : null;
    var offset = '';
    for (var page = 0; page < 3; page++) {
      final data = await _pages.putIfAbsent(
        (account.mid, host, host == null && posts, offset),
        () => _get(Api.followDynamic, {
          if (host != null)
            'host_mid': host
          else
            'type': posts ? 'all' : 'video',
          'features': Constants.dynFeatures,
          if (offset.isNotEmpty) 'offset': offset,
        }, account),
      );
      final items = data['items'];
      if (items is! List) throw const _FeedError('未取得关注列表');
      for (final row in items) {
        final card = FeedNotice.fromFollow(
          row,
          posts: posts,
          onlyAuthors: group,
        );
        if (card != null) out.add(card);
      }
      offset = data['offset']?.toString() ?? '';
      if (since == 0 ||
          data['has_more'] != true ||
          offset.isEmpty ||
          !offsets.add(offset) ||
          out.any((e) => e.published < since - 180)) {
        break;
      }
    }
    return out;
  }

  Future<List<FeedNotice>> _specialPicks(RecommendationRules rules) async {
    final account = selected;
    if (account == null) throw const _FeedError('特别关注需要登录推荐账号');
    final group = await _special(account);
    final since =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 -
        (args['ageDays'] as int? ?? 3).clamp(1, 30) * 86400;
    final feed = await _dynamics(
      account,
      posts: false,
      group: group,
      since: since,
    );
    scanned = feed.length;
    final history = AlertHistory.restore(
      args['history'] as String? ?? '',
      scope,
      DateTime.now().millisecondsSinceEpoch ~/ 1000,
    )..configure(args);
    final ids = <String>{};
    final candidates = feed
        .where(
          (card) =>
              card.published >= since &&
              !rules.blocked.contains(card.mid) &&
              !history.recent.containsKey(card.key) &&
              !history.posted.contains(card.key) &&
              !history.muted.contains(card.mid.toString()) &&
              !history.disliked.contains(card.key) &&
              ids.add(card.key),
        )
        .take(4)
        .toList();
    if (candidates.isEmpty) return [];
    final mix = await mixin();
    // Verify the actual owner (collabs and reposts can have a different uploader)
    // and obtain the CID for the existing local playback filter.
    var resolved = 0;
    final results = await Future.wait(
      candidates.map((card) async {
        final JsonMap info;
        try {
          info = await _videoInfo(card.key, mix);
          resolved++;
        } on Exception {
          // A single removed or inaccessible post need not discard the batch.
          return null;
        }
        return FeedNotice.fromRecommendation(
          {
            ...info,
            'goto': 'av',
            'rcmd_reason': '特别关注 · ${card.author}',
          },
          rules: rules,
          specialAuthor: card.mid,
        );
      }),
    );
    if (resolved == 0) throw const _FeedError('特别关注投稿详情暂不可用');
    return results.whereType<FeedNotice>().toList();
  }

  Future<JsonMap> _videoInfo(String bv, String mix) async {
    final query = <String, Object>{'bvid': bv};
    WbiSign.encWbi(query, mix);
    final info = await _get(Api.videoIntro, query, selected);
    if (info['bvid'] != bv || info['pubdate'] is! int) {
      throw const FormatException();
    }
    return info;
  }

  Future<String> mixin() async {
    final saved = cache.isEmpty ? args['wbi'] as String? ?? '' : cache;
    final parts = saved.split(':');
    if (parts.length == 2 && RegExp(r'^[a-zA-Z0-9]{32}$').hasMatch(parts[1])) {
      final age =
          DateTime.now().millisecondsSinceEpoch -
          (int.tryParse(parts.first) ?? 0);
      if (age >= 0 && age < 1800000) return parts.last;
    }
    final nav = await _get(Api.userInfo, {}, selected);
    final urls = nav['wbi_img'];
    String key(String field) =>
        Uri.parse(urls[field] as String).pathSegments.last.split('.').first;
    final value = WbiSign.getMixinKey(key('img_url') + key('sub_url'));
    cache = '${DateTime.now().millisecondsSinceEpoch}:$value';
    return value;
  }

  Future<List<FeedNotice>> recommendations() async {
    final rules = await accounts.rules();
    if (args['recScope'] == 1) {
      source = '特别关注';
      return _specialPicks(rules);
    }
    source = 'Web';
    if (args['source'] == 1 || args['source'] != 2 && rules.appSource) {
      try {
        final cards = await appCards(rules).timeout(const Duration(seconds: 6));
        source = 'App';
        return cards;
      } catch (_) {
        source = 'App 不可用，改用 Web';
      }
    }
    return webCards(rules);
  }

  Future<List<FeedNotice>> appCards(RecommendationRules rules) async {
    final params = <String, Object>{
      'build': 8430300,
      'c_locale': 'zh_CN',
      'channel': 'master',
      'column': 2,
      'device': 'phone',
      'device_name': 'android',
      'device_type': 0,
      'disable_rcmd': 0,
      'flush': 8,
      'fnval': 976,
      'fnver': 0,
      'force_host': 2, //使用https
      'fourk': 1,
      'guidance': 1,
      'https_url_req': 1,
      'idx': 0,
      'mobi_app': 'android_i',
      'network': 'wifi',
      'platform': 'android',
      'player_net': 1,
      'pull': 'true',
      'qn': 32,
      'recsys_mode': 0,
      's_locale': 'zh_CN',
      'splash_id': '',
      'statistics': Constants.statisticsApp,
      'voice_balance': 0,
    };

    final access = selected?.accessKey;
    if (selected != null && (access == null || access.isEmpty)) {
      throw const _FeedError('无 App 登录态');
    }
    if (access != null) params['access_key'] = access;
    AppSign.appSign(params);
    final rows = (await _get(Api.recommendListApp, params, selected))['items'];
    if (rows is! List) throw const FormatException();
    final cards = <JsonMap>[];
    for (final row in rows.whereType<Map>()) {
      if (row['card_goto'] != 'av' ||
          row['ad_info'] != null ||
          row['is_ad'] == 1 ||
          row['is_ad'] == true) {
        continue;
      }
      final aid = int.tryParse(
        (row['player_args']?['aid'] ?? row['param']).toString(),
      );
      final bv =
          row['bvid'] ?? (aid != null && aid > 0 ? IdUtils.av2bv(aid) : null);
      if (bv is! String || !RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(bv)) {
        continue;
      }
      cards.add({
        'bvid': bv,
        'rcmd_reason': row['rcmd_reason'] ?? row['rcmd_reason_style'],
        'is_viewed': row['is_viewed'],
        'progress': row['progress'] ?? row['player_args']?['progress'],
        'is_followed': row['is_followed'] ?? row['is_follow'],
      });
      if (cards.length == 4) break;
    }
    if (cards.isEmpty) throw const FormatException();
    final mix = await mixin();
    final resolved = await Future.wait(
      cards.map((card) async {
        final info = await _videoInfo(card['bvid'] as String, mix);
        return FeedNotice.fromRecommendation({
          ...info,
          ...card,
          'goto': 'av',
        }, rules: rules);
      }),
    );
    scanned = cards.length;
    return resolved.whereType<FeedNotice>().toList();
  }

  Future<List<FeedNotice>> webCards(RecommendationRules rules) async {
    final desktop = rules.desktop && args['source'] == 0;
    if (desktop) source = '桌面端';
    final params = desktop
        ? <String, Object>{
            'plat': 1,
            'feed_version': 'V1',
            'ps': 30,
            'fresh_idx': 0,
            'fresh_type': 0,
            'x_num': 3,
            'y_num': 4,
            'pc_wx_install': 0,
            'pc_wx_gm_install': 0,
          }
        : <String, Object>{
            'version': 1,
            'feed_version': 'V8',
            'homepage_ver': 1,
            'ps': 24,
            'fresh_idx': 1,
            'brush': 1,
            'fresh_type': 4,
          };
    WbiSign.encWbi(params, await mixin());
    final data = await _get(Api.recommendListWeb, params, selected);
    final items = data['item'];
    if (items is! List) throw const _FeedError('未取得推荐');
    scanned = items.length;
    return [
      for (final row in items.take(24))
        ?FeedNotice.fromRecommendation(row, rules: rules),
    ];
  }
}

abstract final class AlertPoll {
  static const _channel = MethodChannel('pilipower/alerts/task');

  static Future<void> run() async {
    JsonMap result;
    try {
      final args = await _channel.invokeMapMethod<String, dynamic>('start');
      if (args == null) return;
      GStorage.regAdapter();
      result = await check(args).timeout(const Duration(seconds: 25));
    } catch (_) {
      result = {'summary': '检查未完成，将在下个周期重试'};
    }
    try {
      await _channel.invokeMethod<void>('finish', result);
    } catch (_) {
      // Android may have stopped the job while the network was in flight.
    }
  }

  static Future<JsonMap> check(JsonMap args) async {
    final accounts = await AlertAccounts.read(
      File(args['accountPath'] as String),
    );
    final scope = accounts.scope;
    final feeds = AlertFeeds(accounts, args, scope);
    try {
      final result = await collect(
        args,
        scope: scope,
        now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        updates: feeds.updates,
        recommendations: feeds.recommendations,
      );
      if (!await accounts.unchanged()) {
        return {'summary': '账号已变更，下次重新检查'};
      }
      result['sourceInfo'] = feeds.source.isEmpty
          ? ''
          : '来源 ${feeds.source} · 原始候选 ${feeds.scanned}';
      result['wbi'] = feeds.cache;
      if (args['preview'] != true &&
          args['cover'] == true &&
          result['notices'] is List) {
        for (final row in result['notices'] as List) {
          if (row['follow'] == true) continue;
          try {
            row['image'] = await feeds
                .thumbnail(row['cover'])
                .timeout(const Duration(seconds: 2));
          } catch (_) {}
        }
      }
      return result;
    } finally {
      feeds.close();
    }
  }

  static Future<JsonMap> collect(
    JsonMap args, {
    required String scope,
    required int now,
    required Future<List<FeedNotice>> Function(bool posts) updates,
    required Future<List<FeedNotice>> Function() recommendations,
  }) async {
    final cursor = AlertHistory.restore(
      args['history'] as String? ?? '',
      scope,
      now,
    )..configure(args);
    final hours = (args['hours'] as int? ?? 12).clamp(1, 72);
    final daily = (args['daily'] as int? ?? 0).clamp(0, 2);
    if (args['resetFollow'] == true) cursor.since = 0;
    final sent = <JsonMap>[];
    final status = <String>[];
    Future<List<FeedNotice>?> fetch(
      String label,
      Future<List<FeedNotice>> Function() get,
    ) async {
      try {
        return await get().timeout(const Duration(seconds: 11));
      } on _FeedError catch (e) {
        status.add('$label · ${e.reason}');
      } on TimeoutException {
        status.add('$label请求超时');
      } on SocketException {
        status.add('$label网络不可用');
      } catch (_) {
        status.add('$label检查失败');
      }
      return null;
    }

    // Check follows first. A new upload can defer the recommendation without
    // making a feed request or consuming a selection window.
    if (args['follow'] == true) {
      final items = await fetch('关注', () => updates(args['posts'] == true));
      if (items != null) {
        final initial = cursor.since == 0;
        final fresh = cursor.follow(items, now);
        status.add(
          initial
              ? '已记录关注进度'
              : fresh.isEmpty
              ? '关注暂无更新'
              : '关注更新 ${fresh.length} 条',
        );
        sent.addAll(fresh.map((e) => e.payload(follow: true)));
      }
    }
    final followHistory = cursor.encode();
    final preview = args['preview'] == true;
    final defer = preview ? null : cursor.deferReason(now, hours, daily);

    if (args['recommend'] == true && defer == null) {
      final items = await fetch('推荐', recommendations);
      if (items != null) {
        final pick = cursor.recommend(
          items,
          now,
          hours,
          daily: daily,
          preview: preview,
          followsEnabled: args['follow'] == true && args['followScope'] != 1,
        );
        if (pick != null) {
          sent.add(pick.payload(follow: false));
          status.add('推荐 1 条');
        } else {
          status.add(daily > 0 ? '本时段没有合适的视频' : '暂无新推荐');
        }
      }
    } else if (args['recommend'] == true) {
      status.add(defer!);
    }
    return {
      'summary': status.join('  ·  '),
      'history': preview ? followHistory : cursor.encode(),
      'followHistory': followHistory,
      'diagnostic': cursor.diagnostic,
      'notices': sent,
      'primed': cursor.since > 0,
    };
  }
}
