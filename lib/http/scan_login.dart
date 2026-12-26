import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/app_sign.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

enum ScanTarget {
  web('网页端'),
  tv('电视或平板端');

  const ScanTarget(this.label);
  final String label;
}

/// A login ticket is a one-time secret. Never route arbitrary scanned URLs to a
/// browser or include their query strings in notifications, traces or errors.
final class ScanTicket {
  ScanTicket._(this.target, this._code);
  final ScanTarget target;
  final String _code;
  final Stopwatch _age = Stopwatch()..start();
  bool _spent = false;

  bool get expired => _age.elapsed >= const Duration(minutes: 2);

  static ScanTicket? parse(String raw) {
    if (raw.length > 1536 || raw.contains(RegExp(r'[\x00-\x20\\#]'))) {
      return null;
    }
    final pos = raw.indexOf('?');
    if (pos < 0) return null;
    final target = switch (raw.substring(0, pos)) {
      'https://account.bilibili.com/h5/account-h5/auth/scan-web' ||
      'https://passport.bilibili.com/h5-app/passport/login/scan' =>
        ScanTarget.web,
      'https://passport.bilibili.com/x/passport-tv-login/h5/qrcode/auth' =>
        ScanTarget.tv,
      _ => null,
    };
    if (target == null) return null;
    final key = target == ScanTarget.web ? 'qrcode_key' : 'auth_code';
    final args = <String, String>{};
    for (final pair in raw.substring(pos + 1).split('&')) {
      final fields = pair.split('=');
      if (fields.length != 2 ||
          args.containsKey(fields[0]) ||
          !{
            key,
            'navhide',
            'callback',
            'mobi_app',
            'platform',
            'from',
            'source',
          }.contains(fields[0]) ||
          !RegExp(r'^[a-zA-Z0-9._-]{0,96}$').hasMatch(fields[1])) {
        return null;
      }
      args[fields[0]] = fields[1];
    }
    final code = args[key];
    if (code == null || !RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(code)) {
      return null;
    }
    return ScanTicket._(target, code);
  }
}

enum ScanOutcome {
  done('已确认登录，请查看另一台设备'),
  expired('二维码已过期或使用过，请在另一台设备刷新后重扫'),
  account('当前账号已变更或登录已过期，请重新登录后扫码'),
  incomplete('当前登录方式缺少授权信息。请用扫码登录 PiliPower 后重试'),
  verify('哔哩哔哩要求额外验证，请用官方客户端扫码并完成验证'),
  rejected('哔哩哔哩未接受本次授权，请刷新二维码或使用官方客户端'),
  network('暂时无法连接哔哩哔哩，请稍后重新扫码'),
  uncertain('未收到确认结果，请先在另一台设备检查登录状态'),
  cancelled('本次操作已取消');

  const ScanOutcome(this.message);
  final String message;
}

/// Deliberately separate transport. No shared interceptors, URL logs, proxy
/// rewrites, redirects, retries or cookie persistence for authorization.
final class ScanLogin {
  ScanLogin(LoginAccount account)
    : this.forAccount(
        account,
        current: () => identical(Accounts.main, account),
        client: Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 7),
            receiveTimeout: const Duration(seconds: 8),
            sendTimeout: const Duration(seconds: 6),
            followRedirects: false,
          ),
        ),
      );

  @visibleForTesting
  ScanLogin.forAccount(
    this._account, {
    required this._current,
    required this._client,
  }) : _revision = _account.revision;

  final LoginAccount _account;
  final int _revision;
  final bool Function() _current;
  final Dio _client;
  final _cancel = CancelToken();
  bool _sending = false;
  bool _committing = false;

  void dispose() {
    _cancel.cancel();
    _client.close(force: true);
  }

  ScanOutcome? _invalid(ScanTicket ticket) {
    if (_cancel.isCancelled) return .cancelled;
    if (!_current() || !_account.isLogin || _account.revision != _revision) {
      return .account;
    }
    if (ticket.expired) return .expired;
    return null;
  }

  static ScanOutcome _status(Object? data) {
    if (data is! Map) return .rejected;
    return switch (data['code']) {
      0 => .done,
      -101 || -111 || -2 || -658 => .account,
      86038 || 86090 || 86039 || 86061 => .expired,
      -352 || -412 || 86095 || 86096 || 86097 => .verify,
      _ => .rejected,
    };
  }

  static bool _yes(Object? v) => v == true || v == 'true' || v == '1' || v == 1;

  /// Only called from the final, explicit confirmation action.
  Future<ScanOutcome> confirm(ScanTicket ticket) async {
    if (_sending || ticket._spent) return .expired;
    if (_invalid(ticket) case final reason?) return reason;
    _sending = true;
    ticket._spent = true;
    try {
      final cookies = _account.cookieJar.domainCookies['bilibili.com']?['/'];
      final session = cookies?['SESSDATA']?.cookie.value;
      final csrf = cookies?['bili_jct']?.cookie.value;
      final key = _account.accessKey;
      if (session == null ||
          session.isEmpty ||
          csrf == null ||
          csrf.isEmpty ||
          key == null ||
          key.isEmpty ||
          RegExp(r'[\r\n;]').hasMatch('$session$csrf')) {
        return .incomplete;
      }
      final headers = <String, String>{
        'user-agent': Constants.userAgentApp,
        'accept': 'application/json',
        'referer': 'https://passport.bilibili.com/',
        'cookie': 'SESSDATA=$session; bili_jct=$csrf',
        'app-key': 'android64',
        'env': 'prod',
      };
      final isWeb = ticket.target == ScanTarget.web;
      Map<String, dynamic> params() => {
        'access_key': key,
        'csrf': csrf,
        'build': '8430300',
        'mobi_app': 'android',
        'platform': 'android',
        'statistics': Constants.statisticsApp,
        'disable_rcmd': '0',
        if (isWeb) 'qrcode_key': ticket._code else 'auth_code': ticket._code,
      };
      final body = params();
      if (isWeb) {
        for (final path in [Api.qrWebCheck, Api.qrWebScene]) {
          if (_invalid(ticket) case final reason?) return reason;
          final query = params();
          AppSign.appSign(query);
          final response = await _client.get<dynamic>(
            path,
            queryParameters: query,
            options: Options(headers: headers, followRedirects: false),
            cancelToken: _cancel,
          );
          final status = _status(response.data);
          if (status != ScanOutcome.done) return status;
          final scene = response.data['data'];
          if (scene is Map) {
            if (_yes(scene['need_verify']) ||
                _yes(scene['need_verify_tel']) ||
                _yes(scene['need_sms']) ||
                _yes(scene['need_confirm_identity'])) {
              return .verify;
            }
            if (path == Api.qrWebScene) {
              body['transient'] = _yes(scene['transient']).toString();
            }
          }
        }
        body
          ..putIfAbsent('transient', () => 'false')
          ..addAll({
            'env_key': '',
            'verify_code': '',
            'verify_key': '',
            'verify_type': 'verify_tel',
          });
      }
      if (_invalid(ticket) case final reason?) return reason;
      AppSign.appSign(body);
      _committing = true;
      final result = await _client.post<dynamic>(
        isWeb ? Api.qrWebConfirm : Api.qrcodeConfirm,
        data: isWeb ? body : null,
        queryParameters: isWeb ? null : body,
        options: Options(
          headers: headers,
          followRedirects: false,
          contentType: Headers.formUrlEncodedContentType,
        ),
        cancelToken: _cancel,
      );
      if (result.data is! Map || result.data['code'] is! int) return .uncertain;
      final detail = result.data['data'];
      if (detail is Map &&
          (_yes(detail['need_verify']) || _yes(detail['need_sms']))) {
        return .verify;
      }
      return _status(result.data);
    } catch (_) {
      if (_committing) return .uncertain;
      return _cancel.isCancelled ? .cancelled : .network;
    } finally {
      _committing = false;
      _sending = false;
    }
  }
}
