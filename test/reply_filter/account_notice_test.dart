import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/utils/reply_filter/account_checks.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/reply_adapter.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

const _notice = '此账号疑为AI账号，请注意甄别内容真实性';
const _uid = '3000000000000001';
const opts = ReplyFilterOptions(flags: {.enabled: true}, mode: .rules);

Map<String, dynamic> _profile(Object? prInfo, {Object uid = _uid}) => {
  'code': 0,
  'data': {
    'card': {
      'mid': uid,
      'pr_info': prInfo,
      'name': _notice,
      'sign': _notice,
      'description': _notice,
      'official_verify': {'desc': _notice},
    },
    'archive': {
      'item': [
        {'title': _notice},
      ],
    },
  },
};

void main() {
  test(
    'only an explicit account notice is accepted, including wording variants',
    () {
      for (final s in [
        _notice,
        '此帐号疑似ai账号，请注意甄别内容真实性',
        '该账号疑似为 ＡＩ 账号。请注意甄别内容的真实性！',
        '该账号疑似 AI 账号',
        '此账号疑为A\u200bI账号, 请注意甄别内容真实性。',
      ]) {
        expect(OfficialAccountNotice.matches(s), isTrue, reason: s);
        expect(
          OfficialAccountNotice.parse(
            _profile({'notice_type': 1, 'content': s}, uid: int.parse(_uid)),
            _uid,
          ),
          AccountNotice.flagged,
        );
      }
      for (final s in [
        '',
        'AI 生成',
        '疑似AI账号',
        '该账号不是AI账号',
        '该账号疑为AI账号吗？',
        '用户讨论：$_notice',
        '该账号疑似发布 AI 内容',
        '此账号疑似违规，请注意甄别内容真实性',
        '请注意甄别内容真实性',
        '该账号疑似 AI 账号的受害人',
        '此账号为个人认证用户',
        '该账号疑似为仿冒账号',
        '这条评论由AI生成',
        '该用户为人工智能领域创作者',
        '此账号疑似AI账号，并非官方提示',
        '此账号疑似AI账号${' ' * 160}',
      ]) {
        expect(OfficialAccountNotice.matches(s), isFalse, reason: s);
        expect(
          OfficialAccountNotice.parse(
            _profile({'notice_type': 1, 'content': s}),
            _uid,
          ),
          AccountNotice.unmarked,
          reason: s,
        );
      }
      expect(
        OfficialAccountNotice.parse(_profile({}), _uid),
        AccountNotice.unmarked,
      );
    },
  );

  test('a response must be successful and belong to the requested space', () {
    for (final input in [
      null,
      '',
      <Object?>[],
      {},
      {'code': 0},
      _profile(null),
      _profile('bad'),
      _profile({'notice_type': 1}),
      _profile({
        'content': [_notice],
      }),
      _profile({'content': _notice}, uid: '1'),
      _profile({'content': _notice})..['code'] = -404,
    ]) {
      expect(
        OfficialAccountNotice.parse(input, _uid),
        AccountNotice.unavailable,
      );
    }
    for (final code in [-352, -412, -509, -799, 429]) {
      expect(
        OfficialAccountNotice.parse({'code': code}, _uid),
        AccountNotice.limited,
      );
    }
    expect(
      OfficialAccountNotice.parse(
        _profile({'content': _notice}, uid: '0'),
        '0',
      ),
      AccountNotice.unavailable,
    );
  });

  test('the public space reader sends only the validated author and app parameters', () {
    final uri = PublicSpaceReader.uriFor(_uid);
    expect(uri.scheme, 'https');
    expect(uri.host, 'app.bilibili.com');
    expect(uri.path, '/x/v2/space');
    expect(uri.queryParameters['vmid'], _uid);
    expect(uri.queryParameters.keys.toSet(), {
      'build',
      'version',
      'c_locale',
      's_locale',
      'channel',
      'mobi_app',
      'platform',
      'statistics',
      'vmid',
      'ts',
      'appkey',
      'sign',
    });
    expect(uri.userInfo, isEmpty);
    for (final s in ['', '0', '-1', '1&access_key=x', '0123', 'a', '9' * 20]) {
      expect(() => PublicSpaceReader.uriFor(s), throwsFormatException);
    }
  });

  test('comment author and labels are separate from names, text and generated content', () {
    final item = ReplyInfo(
      mid: Int64.parseInt(_uid),
      member: Member(name: _notice),
      content: Content(message: _notice),
      replyControl: ReplyControl(),
    );
    ReplyVerdict decide() =>
        ReplyDetector.evaluate(sampleFor(item, self: 0), opts);
    expect(decide().hit, isFalse);
    item.replyControl.labelText = 'AI 生成';
    expect(decide().source, FilterSource.platform);
    item.replyControl.labelText = '疑似 AI 账号';
    expect(decide().source, FilterSource.account);
    item.replyControl.labelText = '';
    item.replyControl.cardLabels.add(ReplyCardLabel(textContent: _notice));
    expect(decide().source, FilterSource.account);
    expect(sampleFor(item, self: 0).official, isFalse);
    expect(
      ReplyDetector.evaluate(
        sampleFor(item, self: 0),
        opts.withFlag(.officialAccount, false),
      ).hit,
      isFalse,
    );
    item.mid = Int64.ZERO;
    expect(decide().hit, isFalse);
  });

  test(
    'official accounts bypass inference for all actions, lengths and modes',
    () {
      for (final mode in DetectionMode.values) {
        for (final action in FilterAction.values) {
          for (final s in ['', '赞', '一般' * 1280]) {
            final v = ReplyDetector.evaluate(
              ReplySample(text: s, uid: _uid, likes: 1000, level: 6),
              opts
                  .copyWith(mode: mode, action: action)
                  .withFlag(.official, false),
              officialAccount: true,
              probability: 0,
              deferText: true,
            );
            expect(v.source, FilterSource.account);
            expect(v.reasons.single, contains('作者主页'));
            expect(v.action, action);
            expect(v.score, isNull);
            expect(v.modelScore, isNull);
            expect(v.reviewText, isNull);
            expect(v.learn || v.deferred || v.checkAvatar, isFalse);
          }
        }
      }
    },
  );

  test(
    'account-level evidence honors explicit exemptions and nested controls',
    () {
      ReplyVerdict decide(ReplySample s, [ReplyFilterOptions o = opts]) =>
          ReplyDetector.evaluate(s, o, officialAccount: true);
      const normal = ReplySample(text: '好', uid: _uid);
      const child = ReplySample(text: '好', uid: _uid, nested: true);
      expect(decide(normal, opts.withFlag(.enabled, false)).hit, isFalse);
      expect(
        decide(normal, opts.withFlag(.officialAccount, false)).hit,
        isFalse,
      );
      expect(
        decide(normal, opts.mark(_uid, .human)).source,
        FilterSource.protected,
      );
      expect(decide(normal, opts.mark(_uid, .ai)).source, FilterSource.manual);
      expect(decide(child, opts.withFlag(.children, false)).hit, isFalse);
      expect(decide(child).source, FilterSource.account);
      for (final s in const [
        ReplySample(text: 'x', uid: _uid, self: true),
        ReplySample(text: 'x', uid: _uid, up: true),
        ReplySample(text: 'x', uid: _uid, pinned: true),
        ReplySample(text: 'x', uid: _uid, following: true),
      ]) {
        expect(decide(s).source, FilterSource.protected);
      }
      expect(
        decide(
          const ReplySample(text: 'x', uid: _uid, pinned: true),
          opts.withFlag(.protectPinned, false),
        ).source,
        FilterSource.account,
      );
    },
  );

  test('older settings keep master off and independent choices round trip', () {
    expect(ReplyFilterOptions.decode('{"schema":1}').lookupAccounts, isFalse);
    expect(opts.lookupAccounts, isTrue);
    final o = ReplyFilterOptions.decode(
      opts.withFlag(.checkProfiles, false).withFlag(.official, false).encode(),
    );
    expect(o.useAccountNotices, isTrue);
    expect(o.lookupAccounts, isFalse);
    expect(o.has(.official), isFalse);
    expect(
      ReplyFilterOptions.decode(o.withFlag(.officialAccount, false).encode())
          .useAccountNotices,
      isFalse,
    );
  });

  group('profile checks', () {
    var time = 1;
    late AccountNoticeChecks checks;
    late List<String> log;
    late Future<AccountNotice> Function(String) resolve;
    bool active() => true;
    setUp(() {
      time = 1;
      log = [];
      resolve = (_) async => AccountNotice.flagged;
      checks = AccountNoticeChecks(
        fetch: (id) {
          log.add(id);
          return resolve(id).then(ProfileCheck.new);
        },
        now: () => time,
        delay: Duration.zero,
        interval: Duration.zero,
      );
    });
    tearDown(() => checks.dispose());
    test(
      'merges duplicate authors, caches only outcome and expires it',
      () async {
        final a = checks.check('6', active);
        final b = checks.check('6', active);
        expect(await a, AccountNotice.flagged);
        expect(await b, AccountNotice.flagged);
        expect(await checks.check('6', active), AccountNotice.flagged);
        expect(log, ['6']);
        time += const Duration(hours: 6).inMilliseconds;
        expect(checks.cached('6'), isNull);
        resolve = (_) async => AccountNotice.unmarked;
        expect(await checks.check('6', active), AccountNotice.unmarked);
        expect(log, ['6', '6']);
        time += const Duration(minutes: 30).inMilliseconds;
        expect(checks.cached('6'), isNull);
        checks.observe('6', _notice);
        time = 0;
        expect(checks.cached('6'), isNull);
      },
    );

    test(
      'coalesced jobs ignore inactive clients, offscreen and invalid UIDs',
      () async {
        var live = true;
        final first = checks.check('6', () => live);
        final second = checks.check('6', active);
        final removed = checks.check('7', () => live);
        live = false;
        expect(await first, AccountNotice.flagged);
        expect(await second, AccountNotice.flagged);
        expect(await removed, AccountNotice.unavailable);
        expect(
          await checks.check('not-a-uid', active),
          AccountNotice.unavailable,
        );
        expect(log, ['6']);
      },
    );

    test('explicit lookup goes before unstarted automatic checks', () async {
      await Future.wait([
        checks.check('1', active),
        checks.check('2', active),
        checks.check('3', active, manual: true),
      ]);
      expect(log, ['3', '1', '2']);
    });

    test('foreground profile wins over an old in-flight result', () async {
      final called = Completer<void>();
      final done = Completer<AccountNotice>();
      resolve = (_) {
        called.complete();
        return done.future;
      };
      final current = checks.check('1', active);
      await called.future;
      checks.observe('1', _notice);
      expect(await current, AccountNotice.flagged);
      done.complete(AccountNotice.unmarked);
      await Future<void>.delayed(Duration.zero);
      expect(checks.cached('1'), AccountNotice.flagged);
      checks.observe('1', '其他系统提示');
      expect(checks.cached('1'), AccountNotice.unmarked);
    });

    test(
      'limited service stops the remaining requests and cools down',
      () async {
        resolve = (_) async => AccountNotice.limited;
        final first = checks.check('1', active);
        final queued = checks.check('2', active);
        expect(await first, AccountNotice.limited);
        expect(await queued, AccountNotice.unavailable);
        expect(await checks.check('3', active), AccountNotice.limited);
        expect(log, ['1']);
        time += const Duration(minutes: 5).inMilliseconds;
        resolve = (_) async => AccountNotice.unmarked;
        expect(await checks.check('1', active), AccountNotice.unmarked);
        expect(log, ['1', '1']);
      },
    );

    test(
      'temporary failure, manual retry, and cancellation never add labels',
      () async {
        resolve = (_) async => throw TimeoutException('offline');
        expect(await checks.check('9', active), AccountNotice.unavailable);
        expect(await checks.check('9', active), AccountNotice.unavailable);
        expect(log, ['9']);
        final didStart = Completer<void>();
        final done = Completer<AccountNotice>();
        resolve = (_) {
          didStart.complete();
          return done.future;
        };
        final manual = checks.check('9', active, manual: true);
        await didStart.future;
        checks.reset(clear: true);
        done.complete(AccountNotice.flagged);
        expect(await manual, AccountNotice.unavailable);
        expect(checks.cached('9'), isNull);
        expect(log, ['9', '9']);
      },
    );

    test('three ordinary failures pause automatic lookups and resume after the cooldown', () async {
      resolve = (_) async => AccountNotice.unavailable;
      for (var i = 1; i <= 3; i++) {
        expect(await checks.check('$i', active), AccountNotice.unavailable);
      }
      expect(await checks.check('4', active), AccountNotice.limited);
      expect(log, ['1', '2', '3']);
      time += const Duration(minutes: 1).inMilliseconds;
      resolve = (_) async => AccountNotice.flagged;
      expect(await checks.check('4', active), AccountNotice.flagged);
      expect(log, ['1', '2', '3', '4']);
    });

    testWidgets('checks are serial and a 1.2s minimum interval is enforced', (
      t,
    ) async {
      final transport = Completer<AccountNotice>();
      final spaced = AccountNoticeChecks(
        now: () => t.binding.clock.now().millisecondsSinceEpoch,
        fetch: (uid) async {
          log.add(uid);
          return ProfileCheck(
            uid == '1' ? await transport.future : AccountNotice.unmarked,
          );
        },
      );
      try {
        final jobs = [
          for (final uid in ['1', '2', '3']) spaced.check(uid, active),
        ];
        await t.pump(const Duration(milliseconds: 349));
        expect(log, isEmpty);
        await t.pump(const Duration(milliseconds: 1));
        expect(log, ['1']);
        await t.pump(const Duration(seconds: 2));
        expect(log, ['1']);
        transport.complete(AccountNotice.unmarked);
        await t.pump();
        await t.pump(const Duration(milliseconds: 350));
        expect(log, ['1', '2']);
        await t.pump(const Duration(milliseconds: 1199));
        expect(log, ['1', '2']);
        await t.pump(const Duration(milliseconds: 1));
        expect(log, ['1', '2', '3']);
        expect(await Future.wait(jobs), everyElement(AccountNotice.unmarked));
      } finally {
        spaced.dispose();
      }
    });

    test('only the bounded most recent profile observations survive', () {
      for (int i = 1; i <= 1025; i++) {
        checks.observe('$i', _notice);
      }
      expect(checks.cached('1'), isNull);
      expect(checks.cached('1025'), AccountNotice.flagged);
    });
  });

  test(
    'profile checks do not mutate local, shared or inferred lists',
    () async {
      final root = await Directory.systemTemp.createTemp('profile-tests');
      Hive.init(root.path);
      final service = ReplyFilters(
        await Hive.openBox('prefs'),
        await Hive.openBox('cache'),
      );
      addTearDown(() async {
        service.dispose();
        await Hive.close();
        await root.delete(recursive: true);
      });
      const item = ReplySample(uid: _uid, text: '好');
      service.observeProfile(int.parse(_uid), _uid, _notice);
      expect(service.profiles.cached(_uid), isNull);
      await service.save(opts.withFlag(.checkProfiles, false));
      service.observeProfile(12, _uid, _notice);
      expect(service.immediate(item, 'key').hit, isFalse);
      service.observeProfile(int.parse(_uid), _uid, _notice);
      final r = service.immediate(item, 'key');
      expect(r.source, FilterSource.account);
      await service.review(item, 'key', r, () => true);
      expect(service.stats.from(.account), 1);
      expect(service.options.ai, isEmpty);
      expect(service.options.encode(), isNot(contains(_uid)));
      expect(service.memory.length, 0);
      expect(service.shared.contains(_uid), isFalse);
      expect((await service.preview(item)).hit, isFalse);
      await service.save(service.options.withFlag(.officialAccount, false));
      expect(service.profiles.cached(_uid), isNull);
      expect(service.immediate(item, 'key').hit, isFalse);
    },
  );
}
