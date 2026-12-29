import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/models/common/reply/promotion_rules.dart';
import 'package:PiliPlus/pages/blacklist/uid_list.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('multiline UID lists do not concatenate invalid tokens', () {
    final result = parseBlockedUids(
      '123,\r\n00123 456，789；0、-123 4a3 \n\n99999999999999999999999',
    );
    expect(result.ids, {123, 456, 789});
    expect(result.invalid, 4);
    expect(parseBlockedUids('\r\n').ids, isEmpty);
  });
  test('marketing needs a call to action and a second signal', () {
    ReplyInfo row(String text) => ReplyInfo(
      mid: Int64(55),
      content: Content(message: text),
    );
    String? check(String text) => PromotionRules.reason(row(text), self: 1);
    expect(check('加 微 信，免费领资料'), '站外引流');
    expect(check('点我头像，领福利'), '私信或主页引流');
    expect(check('京东领券再下单'), '营销推广');
    for (final message in [
      '省钱要记得领券',
      '淘宝价格是多少',
      '私信我，我们讨论一下',
      '别加微信领福利，警惕诈骗',
    ]) {
      expect(check(message), isNull);
    }
    final sample = row('私信我免费领资料');
    expect(PromotionRules.reason(sample, self: 55), isNull);
    expect(PromotionRules.reason(sample, self: 1, up: 55), isNull);
    sample.ensureReplyControl().following = true;
    expect(PromotionRules.reason(sample, self: 1), isNull);
    sample.ensureReplyControl()
      ..following = false
      ..isUpTop = true;
    expect(PromotionRules.reason(sample, self: 1), isNull);
  });
}
