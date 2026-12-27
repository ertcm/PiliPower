import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/account_checks.dart';
import 'package:PiliPlus/utils/reply_filter/avatar.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/persona.dart';
import 'package:flutter_test/flutter_test.dart';

const on = ReplyFilterOptions(flags: {.enabled: true});
const uid = '880001';
const greeting = ReplySample(uid: uid, text: '好');
const warning = '此账号疑为AI账号，请注意甄别内容真实性';
const avatar = 'https://i0.hdslb.com/bfs/face/account.jpg';
const digest = '019bc5aa6d08fa90';
Map<String, dynamic> profile({
  Object? id = uid,
  Object? name = '柠檬泡泡',
  Object? sign = '一颗爱打滚的AI柠檬（充电中）',
  Object? notice = const <String, dynamic>{},
}) => {
  'code': 0,
  'data': {
    'card': {'mid': id, 'name': name, 'sign': sign, 'pr_info': notice},
  },
};
ProfileCheck decode(Map<String, dynamic> data) =>
    ProfileCheck.parse(data, uid, analyzePersona: true);

void main() {
  final sample = decode(profile());
  final paired = PersonaEvidence(sample.traits!);
  final onlyBio = PersonaEvidence(decode(profile(name: '周末晴天')).traits!);
  ReplyVerdict assess([
    ReplyFilterOptions o = on,
    ReplySample item = greeting,
    PersonaEvidence? evidence,
  ]) => ReplyDetector.evaluate(item, o, personaEvidence: evidence ?? paired);
  group('personas and author-supplied text', () {
    test('fruit, animal and assistant identities match generic vocabulary', () {
      for (final entry in const [
        ('小熊布丁', '一只好奇的AI熊（出门了）'),
        ('橙子汽水', '一颗元气满满的ＡＩ橙子，正在学习'),
        ('小兔出门', '大家好，我是一只 AI 兔子！'),
        ('冬天的梨', '一枚在远方的AI梨。'),
        ('喵的冒险', '我是 AI 小猫，喜欢写诗'),
        ('闹钟机器人', '我是你的AI助手。'),
        ('松果bot', '这里是 AI 智能体'),
        ('山海AI助手', '这是一个ai助手'),
        ('小岛智能体', '智能体一枚'),
        ('应答bot', '本账号由 AI 自动回复'),
        ('AI助理', '这里是人工智能助理'),
        ('土豆田', '我是一个AI土豆~'),
        ('云朵bot', '你好！我是一个人工智能。'),
      ]) {
        final info = PersonaRules.analyze(entry.$1, entry.$2);
        expect(info, isNotNull, reason: entry.toString());
        expect(info!.nameMatch, isTrue, reason: entry.toString());
        expect(
          PersonaEvidence(info).rate(on).action(on),
          FilterAction.fold,
          reason: entry.toString(),
        );
      }
    });

    test(
      'avoid students, researchers, tools, creators and discussion of AI',
      () {
        for (final value in const [
          '我是 AI 工程师',
          '我是一个 AI 绘画博主',
          '人工智能专业学生',
          'AI助手开发者',
          'AI猫咪的画师',
          'AI猫研究者',
          'AI爱好者',
          '一名学习人工智能的大学生',
          '分享AI助手的实用技巧',
          '专注 AI 产品测评',
          '做了一个 AI 助手，欢迎体验',
          '本账号分享机器人新闻',
          '亚马逊资深首席科学家、AI研究员',
          'BosonAI 联合创始人 -',
          '大模型工程师',
          '一个机器人工程专业的学生',
          '我是一个人工智能研究者',
          '我想成为AI助手',
          '我喜欢一只AI猫',
          '来自AI实验室',
          'AI角色设计',
          'AI角色扮演教程',
          'AI猫娘相关视频',
          'AI助手软件介绍',
          '研究AI助手，真人运营',
          'AI频道',
          'AI猫咪教程',
          '我是一个AI绘画爱好者',
          'AI',
          'AI效果分享',
          '我是AI爱好者，喜欢猫',
          '擅长绘画，我是AI助手开发者',
          'AI助手中文站',
          'AI 助手，使用教程和攻略',
          'AI助手（使用手册）',
          'AI猫、AI狗、机械宠物体验',
          '虚拟主播，唱歌画画',
          '我是虚拟主播，今天也在努力',
          '虚拟偶像一枚',
          '这里有一只AI猫',
          '我是 AI 助手，看看我的下载地址',
          '你最爱的虚拟角色',
          'AI 猫，画画的',
          '我是AI小猫，纯属玩笑',
          '我是一只 AI 小狗，人类运营',
          '博主教你写 AI 机器人',
          'AI猫的主人',
          '我是AI吗？',
        ]) {
          expect(PersonaRules.analyze('猫猫AI助手', value), isNull, reason: value);
        }
        expect(PersonaRules.analyze('AI研究员', '我是一个AI助手'), isNull);
      },
    );

    test('greeting an AI is distinct from speaking as that AI', () {
      for (final v in const [
        '你好AI助手',
        'Hello AI',
        '你好，AI小猫',
        'Hello AI助手，你在吗？',
        '你好AI猫',
        '嗨，AI小猫在吗',
        '可爱的AI猫',
        '会聊天的AI猫',
        '我是AI猫，不代表自动发言',
        '我是 AI 猫，真人主理',
      ]) {
        expect(PersonaRules.analyze('猫猫AI助手', v), isNull, reason: v);
      }
      for (final v in const [
        '你好，我是一只AI猫',
        '你好我是AI猫',
        '我是一名好奇的AI助手',
        '我是会说话的AI猫',
        '嗨，AI猫一枚',
        '一只爱旅行的AI小猫',
      ]) {
        expect(PersonaRules.analyze('猫猫AI助手', v), isNotNull, reason: v);
      }
    });
    test('generic media generation, art and product promotions do not identify an account', () {
      for (final v in const [
        'AI自动生成',
        'AI自动生成，真人剪辑',
        '我的作品由AI自动生成',
        '本账号由AI自动生成',
        '本账号里视频均由AI自动生成',
        '这是一个AI助手，专供测试',
        '这是AI助手，欢迎下载',
        '一只我画的AI猫',
        '一只自己制作的AI猫',
      ]) {
        expect(PersonaRules.analyze('猫猫AI助手', v), isNull, reason: v);
      }
      for (final v in const [
        '评论由AI自动生成',
        '本账号的评论均由AI自动生成',
        '所有回复均由人工智能自动生成',
        '本号由 AI 自动互动',
        '本账号由大模型自动运营',
      ]) {
        expect(
          PersonaRules.analyze('测试', v)?.claim,
          PersonaClaim.automatic,
          reason: v,
        );
      }
    });
    test('no false self-claims from quotes, jokes or negative assertions', () {
      for (final v in const [
        '我不是AI猫',
        '“一只AI猫”',
        '别人说我是AI猫',
        '介绍我的工具：AI助手',
        '我的宠物是一只AI猫',
        '我不是机器人',
        '我并非一只AI猫',
        '我是AI猫，真人运营',
        '我是AI小助手，纯属玩笑，真人回复',
        '「我是AI猫」这句话挺有趣',
        '我是 AI 吗？',
        'AI机器人？',
        'AI猫？',
        'AI猫吗',
        '“本账号由 AI 自动回复”',
        '【我是一个AI助手】',
        '我是一只假装AI的猫',
        'AI智能体，真人手打',
        'AI猫，扮演AI',
        '@AI助手',
        '我家AI小猫上线了',
        '此账号疑为AI账号，请注意甄别内容真实性',
      ]) {
        expect(PersonaRules.analyze('AI猫', v), isNull, reason: v);
      }
    });
    test('unsupported types, empty signatures, very long inputs and names stay bounded', () {
      expect(PersonaRules.analyze('AI机器人', null), isNull);
      expect(PersonaRules.analyze('AI助手', ''), isNull);
      expect(PersonaRules.analyze('猫', '我是AI猫（${'猫' * 2000}）'), isNull);
      expect(PersonaRules.analyze('猫' * 128, '我是AI猫')?.nameMatch, isFalse);
      expect(PersonaRules.analyze('AI助手', 'A' * 512), isNull);
    });
    test('neither a nickname nor the comment can supply a biography', () {
      expect(decode(profile(sign: '', name: 'AI梨')).traits, isNull);
      for (final text in ['一颗AI梨', '你好呀，我是AI助手', '@AI猫', '一只会说话的AI猫咪']) {
        final result = ReplyDetector.evaluate(
          ReplySample(uid: uid, name: 'AI助手', text: text),
          on,
        );
        expect(result.source, isNot(FilterSource.persona));
      }
    });
  });
  group('verified profile and independent signals', () {
    test(
      'same verified profile yields local evidence without an official notice',
      () {
        expect(sample.notice, AccountNotice.unmarked);
        expect(sample.traits?.claim, PersonaClaim.role);
        expect(sample.traits?.nameMatch, isTrue);
        expect(paired.rate(on).score, 76);
        expect(assess().source, FilterSource.persona);
        expect(assess().action, FilterAction.fold);
        expect(assess().learn, isFalse);
        expect(
          ProfileCheck.parse(profile(), uid, analyzePersona: false).traits,
          isNull,
        );
      },
    );
    test('missing, mismatched, malformed or rate-limited profiles are not local evidence', () {
      for (final v in [
        profile(id: '123'),
        profile(id: null),
        profile(sign: true),
        profile(sign: ['我是AI猫']),
        profile(sign: 'x' * 513),
        profile()..['code'] = -352,
        profile()..['code'] = -412,
        <String, dynamic>{
          'code': 0,
          'data': {'card': false},
        },
      ]) {
        expect(decode(v).traits, isNull);
      }
      expect(decode(profile(id: int.parse(uid))).traits, isNotNull);
      expect(decode(profile(name: 42)).traits?.nameMatch, isFalse);
      expect(
        ProfileCheck.parse(profile(id: '0'), '0', analyzePersona: true).traits,
        isNull,
      );
      expect(decode(profile()..['code'] = -412).notice, AccountNotice.limited);
    });
    test('a profile with no pr_info still supports local analysis', () {
      final r = decode(profile(notice: null));
      expect(r.notice, AccountNotice.unavailable);
      expect(r.valid, isTrue);
      expect(r.traits, isNotNull);
    });
    test('self-authored copies of official warnings do not become official notices', () {
      final r = decode(profile(sign: warning));
      expect(r.notice, AccountNotice.unmarked);
      expect(r.traits, isNull);
    });
    test('official status takes priority in all modes and can be switched separately', () {
      final r = decode(profile(notice: {'content': warning}));
      expect(r.notice, AccountNotice.flagged);
      for (final mode in DetectionMode.values) {
        final o = on.copyWith(mode: mode);
        expect(assess(o).source, FilterSource.persona);
        expect(assess(o.withFlag(.persona, false)).hit, isFalse);
        expect(
          assess(o.withFlag(.officialAccount, false)).source,
          FilterSource.persona,
        );
        expect(
          ReplyDetector.evaluate(
            greeting,
            o,
            personaEvidence: paired,
            officialAccount: true,
          ).source,
          FilterSource.account,
        );
      }
    });
    test(
      'one self-claim never suffices for hiding, even at the lowest threshold',
      () {
        final low = on.copyWith(threshold: 50, action: .hide);
        expect(assess(low, greeting, onlyBio).action, FilterAction.mark);
        expect(assess(low.withFlag(.names, false)).action, FilterAction.mark);
        expect(assess(on.copyWith(threshold: 85)).action, FilterAction.mark);
        expect(
          assess(low.withFlag(.personaMarkOnly, true)).action,
          FilterAction.mark,
        );
        for (final action in FilterAction.values) {
          expect(assess(on.copyWith(action: action)).action, action);
        }
      },
    );
    test(
      'limits and protections retain priority over local account analysis',
      () {
        for (final s in const [
          ReplySample(uid: uid, text: 'a', self: true),
          ReplySample(uid: uid, text: 'a', up: true),
          ReplySample(uid: uid, text: 'a', pinned: true),
          ReplySample(uid: uid, text: 'a', following: true),
        ]) {
          expect(assess(on, s).source, FilterSource.protected);
        }
        expect(assess(on.mark(uid, .human)).source, FilterSource.protected);
        expect(assess(on.mark(uid, .ai)).source, FilterSource.manual);
        expect(assess(on.withFlag(.enabled, false)).hit, isFalse);
        expect(
          assess(
            on.withFlag(.children, false),
            const ReplySample(uid: uid, text: 'a', nested: true),
          ).hit,
          isFalse,
        );
        expect(assess(on, const ReplySample(uid: '0', text: 'a')).hit, isFalse);
        expect(
          ReplyDetector.evaluate(
            greeting,
            on.withFlag(.shared, true),
            shared: true,
            personaEvidence: paired,
          ).source,
          FilterSource.shared,
        );
        expect(
          assess(
            on,
            const ReplySample(uid: uid, text: 'a', official: true),
          ).source,
          FilterSource.platform,
        );
      },
    );
    test('matching avatar boosts a stated identity only with optional samples and opt-in', () {
      const item = ReplySample(text: '你好', uid: uid, avatar: avatar);
      const known = AvatarSignals(digest, 0, 0);
      final o = on
          .withFlag(.avatar, true)
          .withFlag(.fish, false)
          .copyWith(avatars: {digest});
      final check = assess(o, item, onlyBio);
      expect(check.checkAvatar, isTrue);
      expect(check.action, FilterAction.mark);
      final hit = ReplyDetector.evaluate(
        item,
        o,
        personaEvidence: onlyBio,
        avatar: known,
      );
      expect(hit.action, FilterAction.fold);
      expect(hit.reasons.join(), contains('样本'));
      expect(
        ReplyDetector.evaluate(
          item,
          o.withFlag(.avatar, false),
          personaEvidence: onlyBio,
          avatar: known,
        ).action,
        FilterAction.mark,
      );
      expect(
        ReplyDetector.evaluate(
          item,
          o,
          personaEvidence: onlyBio,
          avatar: const AvatarSignals('0000000000000000', 1, 1),
        ).action,
        FilterAction.mark,
      );
      expect(ReplyDetector.evaluate(item, o, avatar: known).hit, isFalse);
    });
    test(
      'an optional local label never downgrades a forced content decision',
      () {
        const item = ReplySample(uid: uid, text: '请 @昵称 来看');
        final o = on
            .withFlag(.aggressiveAt, true)
            .withFlag(.personaMarkOnly, true);
        expect(assess(o, item).source, FilterSource.mention);
        expect(assess(o, item).action, FilterAction.fold);
      },
    );
    test(
      'backup round trip and old users who disabled all profile requests',
      () {
        final old = ReplyFilterOptions.decode(
          jsonEncode({
            'schema': 1,
            'flags': {'enabled': true, 'officialAccount': false},
          }),
        );
        expect(old.lookupAccounts, isFalse);
        expect(old.usePersonas, isFalse);
        final off = on.withFlag(.officialAccount, false);
        final o = ReplyFilterOptions.decode(off.encode());
        expect(o.usePersonas, isTrue);
        expect(o.useAccountNotices, isFalse);
        expect(o.lookupAccounts, isTrue);
        final local = ReplyFilterOptions.decode(
          o
              .withFlag(.checkProfiles, false)
              .withFlag(.personaHistory, false)
              .withFlag(.personaMarkOnly, true)
              .encode(),
        );
        expect(local.usePersonas, isTrue);
        expect(local.lookupAccounts, isFalse);
        expect(local.has(.personaHistory), isFalse);
        expect(local.has(.personaMarkOnly), isTrue);
        expect(local.encode(), isNot(contains('柠檬')));
        expect(local.encode(), isNot(contains(uid)));
      },
    );
  });
  group('bounded, session-only behavior', () {
    const x = '欢迎路过这里的所有小伙伴今天也很开心！';
    const y = '欢迎路过这里的所有小伙伴今天记得喝水！';
    test('different ids with long matching openings add evidence; renders of one id do not', () {
      final h = PersonaHistory(onlyBio.traits);
      expect(h.observe('1', x), isFalse);
      for (var i = 0; i < 20; i++) {
        expect(h.observe('1', x), isFalse);
      }
      expect(h.evidence.repeated, isFalse);
      expect(h.observe('2', y), isTrue);
      expect(h.evidence.repeated, isTrue);
      expect(h.evidence.rate(on).action(on), FilterAction.fold);
      final o = on.withFlag(.personaHistory, false);
      expect(h.evidence.rate(o).action(o), FilterAction.mark);
      h.clear();
      expect(h.evidence.repeated, isFalse);
    });
    test(
      'reply prefixes, quotes, shorthand and empty keys cannot inflate scores',
      () {
        final h = PersonaHistory(onlyBio.traits);
        for (final v in [
          '谢谢',
          '好',
          '“$x”',
          '「$x」',
          '回复 @有人说了很长很长很长的昵称: 谢谢',
          '啊' * 4096,
        ]) {
          expect(h.observe(v.length.toString(), v), isFalse);
          expect(h.observe('x${v.length}', v), isFalse);
        }
        expect(h.observe('', x), isFalse);
        expect(h.observe('9', y), isFalse);
        expect(h.evidence.repeated, isFalse);
      },
    );
    test('recognize sustained character references without requiring duplicate strings', () {
      final h = PersonaHistory(onlyBio.traits);
      expect(h.observe('1', '本柠檬来给你加油啦'), isFalse);
      expect(h.observe('2', '回复 @花朵：本柠檬会继续努力'), isTrue);
      expect(h.evidence.inCharacter, isTrue);
      expect(h.evidence.repeated, isFalse);
      expect(h.evidence.rate(on).action(on), FilterAction.fold);
    });
    test('one request for multiple clients; fresh foreground profile cancels stale results', () async {
      final f = Completer<ProfileCheck>();
      var requests = 0;
      final cache = AccountNoticeChecks(
        fetch: (_) {
          requests++;
          return f.future;
        },
        delay: Duration.zero,
        interval: Duration.zero,
      );
      addTearDown(cache.dispose);
      final a = cache.check(uid, () => true);
      final b = cache.check(uid, () => true, manual: true);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(requests, 1);
      cache.observe(uid, '', name: '测试用户', bio: '一名 AI 工程师');
      f.complete(sample);
      expect(await a, AccountNotice.unmarked);
      expect(await b, AccountNotice.unmarked);
      await Future<void>.delayed(Duration.zero);
      expect(cache.evidence(uid), isNull);
    });
    test('partial visits do not extend a missing platform notice', () {
      var now = 0;
      final checks = AccountNoticeChecks(now: () => now);
      addTearDown(checks.dispose);
      checks.observe(uid, warning, name: '小岛', bio: '你好');
      now += const Duration(hours: 5, minutes: 50).inMilliseconds;
      checks.observe(uid, null, hasNotice: false, name: '喵', bio: '一只AI猫');
      expect(checks.cached(uid), AccountNotice.flagged);
      expect(checks.evidence(uid)?.traits.nameMatch, isTrue);
      now += const Duration(minutes: 10).inMilliseconds;
      expect(checks.cached(uid), AccountNotice.unavailable);
      expect(checks.evidence(uid), isNotNull);
      now += const Duration(minutes: 20).inMilliseconds;
      expect(checks.report(uid), isNull);
      checks.observe(uid, '', name: '喵', bio: '一只AI猫');
      now += const Duration(minutes: 25).inMilliseconds;
      checks.observe(uid, null);
      expect(checks.evidence(uid), isNotNull);
      now += const Duration(minutes: 5).inMilliseconds;
      expect(checks.evidence(uid), isNull);
      expect(checks.cached(uid), AccountNotice.unmarked);
      now += const Duration(minutes: 25).inMilliseconds;
      expect(checks.report(uid), isNull);
    });
    test('history is isolated, cleared, retired and expires along with the cached profile', () {
      var now = 1;
      final checks = AccountNoticeChecks(now: () => now);
      addTearDown(checks.dispose);
      for (final actor in [uid, '19']) {
        checks.observe(actor, '', name: '用户', bio: '一颗AI柠檬');
      }
      checks
        ..observeReply(uid, '1', x)
        ..observeReply('19', '2', x);
      expect(checks.evidence('19')!.repeated, isFalse);
      checks.observeReply(uid, '2', y);
      expect(checks.evidence(uid)!.repeated, isTrue);
      checks.forgetHistory(uid);
      expect(checks.evidence(uid)!.repeated, isFalse);
      checks.observe(uid, '', name: '用户', bio: '这是我的技术博客');
      expect(checks.evidence(uid), isNull);
      now += const Duration(minutes: 30).inMilliseconds;
      expect(checks.evidence('19'), isNull);
      expect(checks.report('19'), isNull);
    });
  });
}
