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
import 'package:PiliPlus/utils/storage.dart';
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
}

class _FeedError implements Exception {
  const _FeedError(this.reason);
  final String reason;
}

final class AlertFeeds {
  AlertFeeds(this.accounts);
  final AlertAccounts accounts;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..userAgent = BrowserUa.pc;
  void close() => _client.close(force: true);

  Future<JsonMap> _get(
    String path,
    Map<String, Object> params,
    LoginAccount? account,
  ) async {
    final uri = Uri.parse(
      '${HttpString.apiBaseUrl}$path',
    ).replace(queryParameters: params.map((k, v) => MapEntry(k, v.toString())));
    if (uri.scheme != 'https' || uri.host != 'api.bilibili.com') {
      throw const _FeedError('请求地址不可用');
    }
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    request.headers
      ..set('Accept', 'application/json')
      ..set('Referer', 'https://www.bilibili.com/')
      ..set('Origin', 'https://www.bilibili.com');
    if (account != null) {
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
    if (raw['code'] != 0 || data is! JsonMap) throw const _FeedError('服务暂不可用');
    return data;
  }

  Future<List<FeedNotice>> updates(bool posts) async {
    if (accounts.main == null) throw const _FeedError('请先登录主账号');
    final data = await _get(Api.followDynamic, {
      'type': posts ? 'all' : 'video',
      'features': Constants.dynFeatures,
    }, accounts.main);
    final items = data['items'];
    if (items is! List) throw const _FeedError('未取得关注列表');
    return [for (final row in items) ?FeedNotice.fromFollow(row, posts: posts)];
  }

  Future<List<FeedNotice>> recommendations() async {
    final account = accounts.recommend;
    final nav = await _get(Api.userInfo, {}, account);
    final urls = nav['wbi_img'];
    String key(String field) =>
        Uri.parse(urls[field] as String).pathSegments.last.split('.').first;
    final params = <String, Object>{
      'version': 1,
      'feed_version': 'V8',
      'homepage_ver': 1,
      'ps': 12,
      'fresh_idx': 1,
      'brush': 1,
      'fresh_type': 4,
    };
    WbiSign.encWbi(
      params,
      WbiSign.getMixinKey(key('img_url') + key('sub_url')),
    );
    final data = await _get(Api.recommendListWeb, params, account);
    final items = data['item'];
    if (items is! List) throw const _FeedError('未取得推荐');
    return [for (final row in items) ?FeedNotice.fromRecommendation(row)];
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
    final feeds = AlertFeeds(accounts);
    try {
      final result = await collect(
        args,
        scope: accounts.scope,
        now: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        updates: feeds.updates,
        recommendations: feeds.recommendations,
      );
      if (!await accounts.unchanged()) {
        return {'summary': '账号已变更，下次重新检查'};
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
    );
    final hours = (args['hours'] as int? ?? 12).clamp(1, 72);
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
      } catch (_) {
        status.add('$label检查失败');
      }
      return null;
    }

    // Start requests together, but give an upload priority over a duplicate
    // recommendation regardless of which endpoint returns first.
    final requested =
        args['recommend'] == true && cursor.recommendationDue(now, hours);
    final rec = requested ? fetch('推荐', recommendations) : null;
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
    if (rec != null) {
      final items = await rec;
      if (items != null) {
        final pick = cursor.recommend(items, now, hours);
        if (pick != null) {
          sent.add(pick.payload(follow: false));
          status.add('推荐 1 条');
        } else {
          status.add('暂无新推荐');
        }
      }
    } else if (args['recommend'] == true) {
      status.add('推荐未到提醒时间');
    }
    return {
      'summary': status.join('  ·  '),
      'history': cursor.encode(),
      'notices': sent,
      'primed': cursor.since > 0,
    };
  }
}
