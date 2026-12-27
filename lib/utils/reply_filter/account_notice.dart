import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/utils/app_sign.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';

enum AccountNotice {
  flagged('B 站主页提示该账号疑似 AI 账号，请注意甄别内容真实性。'),
  unmarked('当前未见该主页的疑似 AI 账号提示，无法据此确定作者身份。'),
  unavailable('未能核对主页，暂时沿用其他规则。'),
  limited('查询过于频繁或网络异常，已暂停查询，请稍后再试。');

  const AccountNotice(this.message);
  final String message;
}

/// The notice belongs to the *owner of the space*. Never pass a bio, a
/// comment, a nickname, a video title or a user-authored announcement here.
abstract final class OfficialAccountNotice {
  // Observed on Android: 此账号疑为AI账号，请注意甄别内容真实性.
  // notice_type=1 is also used for unrelated notices.
  static final _space = RegExp(
    r'^(?:此|该|本)[账帐]号(?:疑为|疑似(?:为|是)?|可能(?:是|为))'
    r'(?:ai|人工智能)[账帐]号(?:[，,。；;：:]?请(?:注意)?甄别(?:其)?内容(?:的)?真实性)?[。！!.]?$',
  );
  static final _gaps = RegExp(r'[\s\u200b-\u200d\ufeff]+');

  static bool matches(String? notice, {bool badge = false}) {
    if (notice == null || notice.isEmpty || notice.length > 128) return false;
    final value = notice
        .toLowerCase()
        .replaceAll(_gaps, '')
        .replaceAll('ａｉ', 'ai');
    return _space.hasMatch(value) ||
        badge && (value == '疑似ai账号' || value == '疑似ai帐号');
  }

  static AccountNotice parse(Object? response, String uid) {
    if (!ReplyFilterOptions.validUid(uid) || response is! Map) {
      return .unavailable;
    }
    final code = response['code'];
    if (const {-352, -412, -509, -799, -1202, 429}.contains(code)) {
      return .limited;
    }
    if (code != 0) return .unavailable;
    final data = response['data'];
    final card = data is Map ? data['card'] : null;
    if (card is! Map || card['mid']?.toString() != uid) return .unavailable;
    final info = card['pr_info'];
    if (info is! Map) return .unavailable;
    if (info.isEmpty) return .unmarked;
    final text = info['content'];
    if (text is! String) return .unavailable;
    return matches(text) ? .flagged : .unmarked;
  }
}

/// Isolated, anonymous public profile reader. No login interceptor, cookies,
/// UID list, comment, redirect, installation identifier or retry.
class PublicSpaceReader {
  PublicSpaceReader({this.proxy});
  final Uri? Function()? proxy;
  HttpClient? _client;
  Uri? _lastProxy;

  HttpClient _connection() {
    final current = proxy?.call();
    if (_lastProxy != current) close();
    _lastProxy = current;
    return _client ??= HttpClient()
      ..badCertificateCallback = null
      ..userAgent = Constants.userAgentApp
      ..autoUncompress = true
      ..idleTimeout = const Duration(seconds: 12)
      ..connectionTimeout = const Duration(seconds: 6)
      ..maxConnectionsPerHost = 1
      ..findProxy = (_) =>
          current == null ? 'DIRECT' : 'PROXY ${current.authority}';
  }

  static Uri uriFor(String uid) {
    if (!ReplyFilterOptions.validUid(uid)) {
      throw const FormatException('UID 无效');
    }
    final params = <String, dynamic>{
      'build': 8430300,
      'version': '8.43.0',
      'c_locale': 'zh_CN',
      'channel': 'master',
      'mobi_app': 'android',
      'platform': 'android',
      's_locale': 'zh_CN',
      'statistics': Constants.statisticsApp,
      'vmid': int.parse(uid),
    };
    AppSign.appSign(params);
    return Uri.parse(Api.space).replace(
      queryParameters: params.map(
        (key, value) => MapEntry(key, value.toString()),
      ),
    );
  }

  Future<AccountNotice> lookup(String uid) async {
    if (!ReplyFilterOptions.validUid(uid)) return .unavailable;
    final client = _connection();
    try {
      return await _read(client, uid).timeout(const Duration(seconds: 9));
    } catch (_) {
      if (identical(_client, client)) close();
      return .unavailable;
    }
  }

  static const _maxBytes = 512 * 1024;
  Future<AccountNotice> _read(HttpClient client, String uid) async {
    final request = await client.getUrl(uriFor(uid));
    request.followRedirects = false;
    request.headers
      ..set('bili-http-engine', 'cronet')
      ..set(HttpHeaders.refererHeader, '${HttpString.baseUrl}/');
    final response = await request.close();
    final status = response.statusCode;
    if (status != HttpStatus.ok || response.contentLength > _maxBytes) {
      if (identical(_client, client)) close();
      return const {403, 412, 429}.contains(status) ? .limited : .unavailable;
    }
    final sink = BytesBuilder(copy: false);
    await for (final bytes in response) {
      if (sink.length + bytes.length > _maxBytes) {
        throw const FormatException('空间响应过大');
      }
      sink.add(bytes);
    }
    return _decode(sink.takeBytes(), uid);
  }

  static Future<AccountNotice> _decode(Uint8List bytes, String uid) async {
    AccountNotice decode() => OfficialAccountNotice.parse(
      jsonDecode(utf8.decode(bytes)),
      uid,
    );
    if (bytes.length > 32 * 1024) return Isolate.run(decode);
    return decode();
  }

  void close() {
    _client?.close(force: true);
    _client = null;
  }
}
