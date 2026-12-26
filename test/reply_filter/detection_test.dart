import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/utils/reply_filter/avatar.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/reply_adapter.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';

const enabled = ReplyFilterOptions(flags: {.enabled: true});
const fish = ReplySample(
  uid: '88',
  name: '小肥鱼',
  text: '主人！本鱼向主人汇报，鱼鳍都摇起来啦',
  level: 2,
);
const ai = ReplySample(uid: '88', name: '普通账号', text: '作为一个人工智能语言模型，我无法观看此视频。');

void main() {
  test('off is a full bypass, even for manually marked accounts', () {
    expect(
      ReplyDetector.evaluate(fish, const ReplyFilterOptions(ai: {'88'})).hit,
      isFalse,
    );
  });

  test('real first-person signals can trigger a fold and soft memory', () {
    final v = ReplyDetector.evaluate(fish, enabled);
    expect(v.action, FilterAction.fold);
    expect(v.source, FilterSource.fish);
    expect(v.learn, isTrue);
    expect(v.reasons, contains('昵称命中鱼系词库'));
    expect(ReplyDetector.evaluate(ai, enabled).action, FilterAction.fold);
  });

  test(
    'reply prefixes, quotes, ordinary nouns, short slang and typing are safe',
    () {
      for (final text in [
        '回复 @大肥鱼 : 谢谢分享',
        '回复 @本鲸：好耶！',
        '@小肥鱼 谢谢啦',
        '主人公的主人格很像女主人，男主人公是主人翁',
        '我在日本鱼市场买了日本鲸鱼罐头',
        '「本鱼给主人」这句台词太奇特了',
        '我家养了小肥鱼，鱼缸换水多少合适？',
        '本鱼塘今日停业',
        '这不是鲸鱼，而是一只海豚。',
        '这就是 AI 总结吗？',
        'AI总结在哪里？',
        '作为一个人工智能爱好者，我不赞同。',
        'AI生成的视频在哪看',
        '你是机器人吗？',
        '哈哈哈哈[doge] 02:35 转场好帅啊！',
        'CPU 86度，120fps，帧时间 8ms，电源标称 550W，建议升级散热。',
        '联系地址 test+power@example.com',
        '——「测试」——「排版」——。',
        '我是AI工程师，刚才在调试一个程序',
        '作为一个AI开发者，这段介绍挺中肯的。',
      ]) {
        final verdict = ReplyDetector.evaluate(
          ReplySample(text: text, uid: '88', level: 1),
          enabled,
        );
        expect(verdict.concealed, isFalse, reason: '$text ${verdict.reasons}');
        expect(verdict.learn, isFalse, reason: text);
      }
    },
  );

  test('false positive controls for mention mode', () {
    final options = enabled.withFlag(.aggressiveAt, true);
    for (final text in [
      '回复 @小明 : 恭喜',
      '回复 ＠小明：恭喜',
      'a+b@work.cn',
      '“@别人” 是一个提及',
    ]) {
      expect(
        ReplyDetector.evaluate(ReplySample(text: text), options).hit,
        isFalse,
        reason: text,
      );
    }
    expect(
      ReplyDetector.evaluate(
        const ReplySample(text: '回复 @小明 : 看这里 @小张'),
        options,
      ).source,
      FilterSource.mention,
    );
    expect(
      ReplyDetector.evaluate(const ReplySample(text: '@有人 要一起玩吗'), enabled).hit,
      isFalse,
    );
  });

  test(
    'targeted mentions are opt-in, not strict mentions or author matching',
    () {
      final custom = enabled.withFlag(.targetedAt, true);
      for (final text in ['@小明', '＠小明 @朋友！', '今天真的很开心 @小肥鱼', '@我的鲸鲸 过来看看']) {
        final item = ReplySample(text: text);
        expect(ReplyDetector.evaluate(item, enabled).hit, isFalse);
        expect(
          ReplyDetector.evaluate(item, custom).source,
          FilterSource.mention,
        );
      }
      for (final text in [
        '回复 @小肥鱼 : 没错',
        'a+b@example.com',
        '“@小肥鱼” 是一个提及',
        '@小明 早上好',
      ]) {
        expect(
          ReplyDetector.evaluate(ReplySample(text: text), custom).hit,
          isFalse,
        );
      }
    },
  );

  test('long number runs and large input do not affect scoring or model input bounds', () {
    for (final text in [
      '1' * 4096,
      '编号${'1' * 4094}',
      '${'1' * 2000}次',
      '🙂' * 2800,
    ]) {
      final sample = ReplySample(text: text);
      expect(ReplyDetector.evaluate(sample, enabled).hit, isFalse);
      final request = ReplyDetector.evaluate(
        sample,
        enabled.copyWith(mode: .model),
      );
      expect(request.reviewText!.length, lessThanOrEqualTo(768));
      expect(
        request.reviewText!.codeUnits.last,
        isNot(inInclusiveRange(0xd800, 0xdbff)),
      );
    }
  });

  test('3 of 4 signals and adjustable limits', () {
    final sample = ReplySample(
      uid: '1',
      name: '小肥鱼',
      level: 2,
      text: '@朋友 ${'一二三四五六七八九十' * 6}',
    );
    expect(ReplyDetector.evaluate(sample, enabled).concealed, isTrue);
    expect(
      ReplyDetector.evaluate(
        sample,
        enabled.copyWith(requiredSignals: 4, threshold: 90),
      ).concealed,
      isFalse,
    );
    expect(
      ReplyDetector.evaluate(sample, enabled.withFlag(.level, false)).concealed,
      isFalse,
    );
    expect(
      ReplyDetector.evaluate(sample, enabled.withFlag(.fish, false)).concealed,
      isFalse,
    );
    expect(
      ReplyDetector.evaluate(
        sample,
        enabled.withFlag(.smartAt, false),
      ).concealed,
      isFalse,
    );
    expect(
      ReplyDetector.evaluate(sample, enabled.copyWith(longText: 120)).concealed,
      isFalse,
    );
  });

  test(
    'local manual choices are exact, reversible and override shared lists',
    () {
      var o = enabled.withFlag(.shared, true).mark('88', .ai);
      expect(ReplyDetector.evaluate(fish, o).source, FilterSource.manual);
      expect(
        ReplyDetector.evaluate(
          const ReplySample(text: 'ok', uid: '188'),
          o,
        ).hit,
        isFalse,
      );
      o = o.mark('88', .human);
      expect(o.ai, isEmpty);
      expect(
        ReplyDetector.evaluate(fish, o, shared: true, remembered: true).hit,
        isFalse,
      );
      o = o.mark('88', .none);
      expect(
        ReplyDetector.evaluate(fish, o, shared: true).source,
        FilterSource.shared,
      );
      expect(
        ReplyDetector.evaluate(
          fish,
          o.copyWith(ignored: {'88'}),
          shared: true,
        ).source,
        FilterSource.fish,
      );
      expect(
        ReplyDetector.evaluate(fish, enabled, shared: true).source,
        FilterSource.fish,
      );
      expect(o.mark('', .ai), same(o));
    },
  );

  test(
    'protect self, UP, followed users and pins including queued inference',
    () {
      for (final sample in [
        ReplySample(text: ai.text, uid: '88', self: true),
        ReplySample(text: ai.text, uid: '88', up: true),
        ReplySample(text: ai.text, uid: '88', following: true),
        ReplySample(text: ai.text, uid: '88', pinned: true),
      ]) {
        final v = ReplyDetector.evaluate(
          sample,
          enabled.withFlag(.shared, true),
          shared: true,
          probability: 1,
        );
        expect(v.source, FilterSource.protected);
        expect(v.reviewText, isNull);
        expect(v.hit, isFalse);
      }
      expect(
        ReplyDetector.evaluate(
          ReplySample(text: ai.text, pinned: true),
          enabled.withFlag(.protectPinned, false),
        ).concealed,
        isTrue,
      );
    },
  );

  test('official metadata applies independently, never ordinary text', () {
    const s = ReplySample(text: '普通评论', official: true, pinned: true);
    expect(ReplyDetector.evaluate(s, enabled).source, FilterSource.platform);
    expect(
      ReplyDetector.evaluate(s, enabled.withFlag(.official, false)).hit,
      isFalse,
    );
    for (final tag in ['AI 总结', '由AI生成', '内容由 AI 生成', '关注 | AI 创作']) {
      expect(ReplyDetector.officialLabel(tag), isTrue);
    }
    expect(ReplyDetector.officialLabel('并非AI生成'), isFalse);
    expect(
      ReplyDetector.evaluate(const ReplySample(text: '由AI生成'), enabled).source,
      isNot(FilterSource.platform),
    );
  });

  test('gRPC v2, legacy fallback and no mutation of children', () {
    final reply = ReplyInfo(
      mid: Int64(8),
      member: Member(
        name: '旧昵称',
        face: 'https://i0.hdslb.com/bfs/face/a.jpg',
        level: Int64(2),
      ),
      memberV2: MemberV2(basic: MemberV2_Basic(name: '新昵称')),
      content: Content(message: '正文'),
      replies: [ReplyInfo(id: Int64(99))],
      replyControl: ReplyControl(
        following: true,
        isAdminTop: true,
        cardLabels: [ReplyCardLabel(textContent: 'AI 生成')],
      ),
    );
    final sample = sampleFor(reply, self: 8, up: 8);
    expect(sample.name, '新昵称');
    expect(sample.uid, '8');
    expect(sample.level, 2);
    expect(
      sample.self &&
          sample.up &&
          sample.following &&
          sample.pinned &&
          sample.official,
      isTrue,
    );
    expect(sample.avatar, contains('face/a.jpg'));
    expect(sampleFor(ReplyInfo(), self: 0).level, -1);
    expect(sampleFor(ReplyInfo(), self: 0, up: 0).up, isFalse);
    expect(sampleFor(ReplyInfo(root: Int64(1)), self: 0).nested, isTrue);
    ReplyDetector.evaluate(sample, enabled);
    expect(reply.replies.single.id, Int64(99));
  });

  test('nested opt-out and all five actions', () {
    final child = ReplySample(text: ai.text, nested: true);
    expect(
      ReplyDetector.evaluate(child, enabled.withFlag(.children, false)).hit,
      isFalse,
    );
    for (final action in FilterAction.values) {
      expect(
        ReplyDetector.evaluate(child, enabled.copyWith(action: action)).action,
        action,
      );
    }
  });

  test('hybrid may downgrade, never promote a weak result to concealment', () {
    const borderline = ReplySample(text: '这不是一个故事，而是一段旅程。大家怎么看？');
    final v = ReplyDetector.evaluate(borderline, enabled, probability: .99);
    expect(v.concealed, isFalse);
    expect(v.action, FilterAction.mark);
    final natural = ReplyDetector.evaluate(
      borderline,
      enabled,
      probability: .02,
    );
    expect(natural.hit, isFalse);
    expect(
      ReplyDetector.evaluate(fish, enabled, probability: .02).concealed,
      isTrue,
    );
  });

  test(
    'model only waits for a real score and never processes tiny comments',
    () {
      final o = enabled.copyWith(mode: .model);
      expect(ReplyDetector.evaluate(fish, o).hit, isFalse);
      expect(ReplyDetector.evaluate(ai, o, probability: .899).hit, isFalse);
      expect(
        ReplyDetector.evaluate(ai, o, probability: .91).action,
        FilterAction.fold,
      );
      expect(
        ReplyDetector.evaluate(ai, o, probability: double.nan).hit,
        isFalse,
      );
      expect(
        ReplyDetector.evaluate(
          const ReplySample(text: '哈哈哈'),
          o,
          probability: 1,
        ).hit,
        isFalse,
      );
      expect(
        ReplyDetector.evaluate(ai, enabled.copyWith(mode: .rules)).reviewText,
        isNull,
      );
    },
  );

  test('avatar metrics ignore white background, reject default faces and foreign URLs', () {
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 64 * 64; i++) ...[0, 100, 235, 255],
    ]);
    final m = AvatarSignals.scan(bytes, 64, 64);
    expect(m.blueDominant, isTrue);
    expect(m.useful, isFalse);
    expect(m.resembles([m.hash]), isFalse);
    expect(AvatarSignals.distance('0000000000000000', 'ffffffffffffffff'), 64);
    expect(AvatarSignals.distance('0000000000000001', '0000000000000007'), 2);
    expect(AvatarSignals.distance('bad', 'bad'), 65);
    expect(
      AvatarSignals.thumbnail('//i0.hdslb.com/bfs/face/a.jpg?private=x')
          .toString(),
      'https://i0.hdslb.com/bfs/face/a.jpg@64w_64h_1c.webp',
    );
    for (final url in [
      'file:///etc/avatar',
      'https://evilhdslb.com/bfs/face/b.jpg',
      'https://i0.hdslb.com.evil.org/bfs/face/a.jpg',
      'https://i0.hdslb.com/private/a.jpg',
      'https://i0.hdslb.com:1234/bfs/face/a.jpg',
    ]) {
      expect(AvatarSignals.thumbnail(url), isNull, reason: url);
    }
    final o = enabled.withFlag(.avatar, true);
    const ordinary = ReplySample(
      text: '今天风景真好呀',
      level: 1,
      avatar: 'https://i0.hdslb.com/bfs/face/b.jpg',
    );
    expect(ReplyDetector.evaluate(ordinary, o, avatar: m).hit, isFalse);
    expect(ReplyDetector.evaluate(ordinary, o).checkAvatar, isFalse);
  });
}
