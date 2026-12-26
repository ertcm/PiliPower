import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/scan_login.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

const code = '1234567890abcdef1234567890abcdef';
const web =
    'https://account.bilibili.com/h5/account-h5/auth/scan-web?qrcode_key=$code&navhide=1&callback=false';
const oldWeb =
    'https://passport.bilibili.com/h5-app/passport/login/scan?qrcode_key=$code';
const tv =
    'https://passport.bilibili.com/x/passport-tv-login/h5/qrcode/auth?auth_code=$code&mobi_app=android_hd';

LoginAccount account({bool complete = true}) => LoginAccount(
  cookieJar: BiliCookieJar.fromJson({
    'DedeUserID': '200',
    'SESSDATA': 'mock-token',
    if (complete) 'bili_jct': 'mock-csrf',
  }),
  accessKey: 'mock-key',
);

void main() {
  test('recognizes current web, previous web and TV login codes', () {
    expect(ScanTicket.parse(web)?.target, ScanTarget.web);
    expect(ScanTicket.parse(oldWeb)?.target, ScanTarget.web);
    expect(ScanTicket.parse(tv)?.target, ScanTarget.tv);
    expect(ScanTicket.parse(web).toString(), isNot(contains(code)));
  });

  test('does not accept bare, forwarded, ambiguous or unrelated content', () {
    for (final value in [
      '',
      code,
      'https://www.bilibili.com/video/BV1234567890',
      web.replaceFirst('https:', 'http:'),
      web.replaceFirst('bilibili.com', 'bilibili.com.example.org'),
      web.replaceFirst('account.', 'name@account.'),
      web.replaceFirst('com/', 'com:443/'),
      web.replaceFirst('/auth/', '/foo/../auth/'),
      web.replaceFirst(code, 'a'),
      '$web#fragment',
      '$web&auth_code=$code',
      '$web&qrcode_key=$code',
      '$tv&url=https://malicious.invalid',
      '$web&callback=1',
      web.replaceFirst(code, '$code%0D%0A'),
      '$tv\n',
      'https://example.org/?redirect=$web',
    ]) {
      expect(ScanTicket.parse(value), isNull);
    }
  });

  late List<RequestOptions> requests;
  late LoginAccount user;
  late bool current;
  late Dio client;
  late ScanLogin flow;
  late Object Function(RequestOptions) answer;
  setUp(() {
    requests = [];
    current = true;
    user = account();
    answer = (_) => {'code': 0, 'data': <String, dynamic>{}};
    client = Dio();
    client.interceptors.add(
      InterceptorsWrapper(
        onRequest: (req, handler) {
          requests.add(req);
          handler.resolve(
            Response<dynamic>(
              requestOptions: req,
              statusCode: 200,
              data: answer(req),
            ),
          );
        },
      ),
    );
    flow = ScanLogin.forAccount(user, current: () => current, client: client);
  });
  tearDown(() => flow.dispose());

  test(
    'web checks server state then commits once without following redirects',
    () async {
      final ticket = ScanTicket.parse(web)!;
      expect(requests, isEmpty);
      final first = flow.confirm(ticket);
      expect(await flow.confirm(ticket), ScanOutcome.expired);
      expect(await first, ScanOutcome.done);
      expect(requests.map((e) => e.path), [
        Api.qrWebCheck,
        Api.qrWebScene,
        Api.qrWebConfirm,
      ]);
      expect(
        requests.every(
          (e) => e.uri.host == 'passport.bilibili.com' && !e.followRedirects,
        ),
        isTrue,
      );
      expect(requests.last.method, 'POST');
      expect(requests.last.queryParameters, isEmpty);
      expect(requests.last.data['qrcode_key'], code);
      expect(await flow.confirm(ticket), ScanOutcome.expired);
    },
  );

  test('TV does not request web authorization', () async {
    expect(await flow.confirm(ScanTicket.parse(tv)!), ScanOutcome.done);
    expect(requests.single.path, Api.qrcodeConfirm);
    expect(requests.single.queryParameters['auth_code'], code);
    expect(requests.single.method, 'POST');
  });
  test('a changed account blocks later requests', () async {
    answer = (_) {
      current = false;
      return {'code': 0};
    };
    expect(await flow.confirm(ScanTicket.parse(web)!), ScanOutcome.account);
    expect(requests, hasLength(1));
  });
  test('a retired or incomplete account cannot submit', () async {
    user.retire();
    expect(await flow.confirm(ScanTicket.parse(tv)!), ScanOutcome.account);
    final other = ScanLogin.forAccount(
      account(complete: false),
      current: () => true,
      client: client,
    );
    expect(await other.confirm(ScanTicket.parse(tv)!), ScanOutcome.incomplete);
    expect(requests, isEmpty);
  });
  test('verification or errors stop before the POST', () async {
    answer = (_) => {
      'code': 0,
      'data': {'need_verify': true},
    };
    expect(await flow.confirm(ScanTicket.parse(web)!), ScanOutcome.verify);
    answer = (_) => {'code': 86038, 'message': '$code mock-token'};
    final result = await flow.confirm(ScanTicket.parse(web)!);
    expect(result, ScanOutcome.expired);
    expect(result.message, isNot(contains(code)));
    expect(result.message, isNot(contains('mock-token')));
    expect(requests.every((e) => e.method == 'GET'), isTrue);
  });
  test('malformed responses are not authorization successes', () async {
    answer = (_) => '<html>';
    expect(await flow.confirm(ScanTicket.parse(web)!), ScanOutcome.rejected);
    expect(await flow.confirm(ScanTicket.parse(tv)!), ScanOutcome.uncertain);
  });
}
