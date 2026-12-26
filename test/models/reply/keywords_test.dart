import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/models/common/reply/keyword_rules.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sample = ReplyInfo(
    mid: Int64(10057621),
    memberV2: MemberV2(basic: MemberV2_Basic(name: '小喵Tea')),
    content: Content(message: 'ABC[笑]消息。'),
  );
  test('plain keywords are normalized, literal and scoped', () {
    expect(ReplyKeywords.terms('  aa, AA， ，Bb\ncc\r\n'), ['aa', 'Bb', 'cc']);
    expect(ReplyKeywords(content: '.*').match(sample), KeywordAction.show);
    expect(
      ReplyKeywords(content: '小喵,00576').match(sample),
      KeywordAction.show,
    );
    expect(ReplyKeywords(author: '笑').match(sample), KeywordAction.show);
    expect(ReplyKeywords(content: 'c[笑').match(sample), KeywordAction.hide);
    expect(ReplyKeywords(author: 'Ea').match(sample), KeywordAction.hide);
    expect(
      ReplyKeywords(author: '00576', dim: true).match(sample),
      KeywordAction.dim,
    );
    expect(
      ReplyKeywords(author: 'Tea', enabled: false).match(sample),
      KeywordAction.show,
    );
  });
  test('member versions, partial UID, and unknown UID', () {
    final rules = ReplyKeywords(author: '42，名字');
    expect(
      rules.match(ReplyInfo(member: Member(name: '旧名字'))),
      KeywordAction.hide,
    );
    expect(
      rules.match(ReplyInfo(member: Member(mid: Int64(7428)))),
      KeywordAction.hide,
    );
    expect(
      rules.match(
        ReplyInfo(
          memberV2: MemberV2(basic: MemberV2_Basic(mid: Int64(42))),
        ),
      ),
      KeywordAction.hide,
    );
    expect(ReplyKeywords(author: '0').match(ReplyInfo()), KeywordAction.show);
  });
  test('backup round trip and invalid values fail open', () {
    final rules = ReplyKeywords(content: '[笑]\nabc', author: '喵', dim: true);
    final loaded = ReplyKeywords.decode(rules.toStorage());
    expect(loaded.count, 3);
    expect(loaded.match(sample), KeywordAction.dim);
    for (final bad in [null, false, '[', '{}', '{"content":1}']) {
      expect(ReplyKeywords.decode(bad).active, isFalse);
    }
  });
  test('empty-page refill is bounded even if a server repeats its cursor', () {
    final pages = ReplyPageWindow('start');
    expect(pages.canAdvance('next', end: false), isTrue);
    expect(pages.canAdvance('start', end: false), isFalse);
    expect(pages.canAdvance('last', end: false), isTrue);
    expect(pages.canAdvance('more', end: false), isFalse);
    expect(ReplyPageWindow(null).canAdvance('more', end: true), isFalse);
    expect(ReplyPageWindow(null).canAdvance('', end: false), isFalse);
  });
}
