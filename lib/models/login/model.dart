class CaptchaDataModel {
  CaptchaDataModel({
    this.type,
    this.token,
    this.geetest,
    this.tencent,
    this.validate,
    this.seccode,
    this.lotNumber,
    this.captchaOutput,
    this.passToken,
    this.genTime,
  });

  String? type;
  String? token;
  GeetestData? geetest;
  Tencent? tencent;

  /// 极验 v3
  String? validate;
  String? seccode;

  /// 极验 v4（B 站 2026-11 起 safecenter 返回 recaptcha_type=geetest4）
  String? lotNumber;
  String? captchaOutput;
  String? passToken;
  String? genTime;

  /// Only forward a complete human-verification result for this registration.
  bool acceptGeetest(
    Map<String, dynamic> result, {
    required String gt,
    required String challenge,
    required String? token,
    required bool isV4,
  }) {
    validate = seccode = lotNumber = captchaOutput = passToken = genTime = null;
    geetest = null;
    this.token = null;
    String? field(String key) {
      final value = result[key];
      return value is String && value.trim().isNotEmpty ? value : null;
    }

    if (isV4) {
      final lot = field('lot_number');
      final output = field('captcha_output');
      final pass = field('pass_token');
      final generated = field('gen_time');
      if (lot == null || output == null || pass == null || generated == null) {
        return false;
      }
      lotNumber = lot;
      captchaOutput = output;
      passToken = pass;
      genTime = generated;
    } else {
      final proof = field('geetest_validate');
      final code = field('geetest_seccode');
      if (proof == null || code == null) return false;
      validate = proof;
      seccode = code;
    }
    this.token = token;
    geetest = GeetestData(
      gt: gt,
      challenge: isV4 ? challenge : field('geetest_challenge') ?? challenge,
    );
    return true;
  }

  CaptchaDataModel.fromJson(Map<String, dynamic> json) {
    type = json["type"];
    token = json["token"];
    geetest = json["geetest"] != null
        ? GeetestData.fromJson(json["geetest"])
        : null;
    tencent = json["tencent"] != null
        ? Tencent.fromJson(json["tencent"])
        : null;
  }
}

class GeetestData {
  const GeetestData({
    required this.challenge,
    required this.gt,
  });

  final String challenge;
  final String gt;

  factory GeetestData.fromJson(Map<String, dynamic> json) =>
      GeetestData(challenge: json["challenge"], gt: json["gt"]);
}

class Tencent {
  Tencent({this.appid});
  String? appid;
  Tencent.fromJson(Map<String, dynamic> json) {
    appid = json["appid"];
  }
}
