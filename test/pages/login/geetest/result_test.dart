import 'package:PiliPlus/models/login/model.dart';
import 'package:PiliPlus/pages/login/geetest/geetest_webview_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only accept complete matching v3 and v4 callbacks', () {
    final proof = CaptchaDataModel();
    const v3 = {
      'geetest_validate': 'valid',
      'geetest_seccode': 'check',
      'geetest_challenge': 'second',
    };
    const v4 = {
      'lot_number': 'lot',
      'captcha_output': 'output',
      'pass_token': 'pass',
      'gen_time': 'time',
    };
    bool parse(Map<String, dynamic> data, bool modern) => proof.acceptGeetest(
      data,
      gt: 'test',
      challenge: 'original',
      token: 'token',
      isV4: modern,
    );
    expect(parse(v3, false), isTrue);
    expect(proof.geetest?.challenge, 'second');
    expect(parse(v4, true), isTrue);
    expect(proof.validate, isNull);
    expect(proof.geetest?.challenge, 'original');
    expect(proof.passToken, 'pass');
    expect(parse({...v4, 'gen_time': ''}, true), isFalse);
    expect(proof.token, isNull);
    expect(proof.passToken, isNull);
    expect(parse(v4, false), isFalse);
    expect(parse(v3, true), isFalse);
    expect(parse(v3, false), isTrue);
    expect(proof.lotNumber, isNull);
    expect(const GeetestWebviewDialog('gt', 'challenge').isV4, isFalse);
  });
}
