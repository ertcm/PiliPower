import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/pages/setting/pages/persona_details.dart';
import 'package:PiliPlus/pages/setting/pages/reply_filter.dart';
import 'package:PiliPlus/pages/video/reply/widgets/filtered_reply.dart';
import 'package:PiliPlus/utils/reply_filter/account_checks.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/local_model.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/persona.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _reason = '疑似 AI 人设 · 76 分';
const _bio = '一只活泼的 AI 狐狸，今天想聊点什么？';
const _name = '小狐在旅途';
const _label = '此账号疑为AI账号，请注意甄别内容真实性';
const _on = ReplyFilterOptions(flags: {.enabled: true}, mode: .rules);

void main() {
  late Directory dir;
  late ReplyFilters filters;
  late List<String> calls;
  late Future<ProfileCheck> Function(String uid) fetch;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('persona-widget');
    Hive.init(dir.path);
    calls = [];
    fetch = (uid) async => uid == '42'
        ? ProfileCheck(
            .unmarked,
            traits: PersonaRules.analyze(_name, _bio),
            hasBio: true,
          )
        : const ProfileCheck(.unmarked, hasBio: true);
    filters = ReplyFilters(
      await Hive.openBox('setting'),
      await Hive.openBox('cache'),
      local: ReplyLocalModel(directory: dir.path, supported: false),
      checks: AccountNoticeChecks(
        delay: const Duration(milliseconds: 90),
        interval: Duration.zero,
        fetch: (s) {
          calls.add(s);
          return fetch(s);
        },
      ),
    );
    await filters.save(_on);
  });
  tearDown(() async {
    filters.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  ReplyInfo reply(
    int uid,
    int id, {
    String text = '赞',
    ReplyControl? control,
  }) => ReplyInfo(
    id: Int64(id),
    oid: Int64(8),
    mid: Int64(uid),
    content: Content(message: text),
    replyControl: control,
  );
  Widget row(
    ReplyInfo item, {
    bool inline = false,
    int? up,
    int viewer = 7,
  }) => FilteredReply(
    item: item,
    filters: filters,
    inline: inline,
    up: up,
    viewer: viewer,
    builder: (_) => SizedBox(height: 58, child: Text('正文${item.id}')),
  );
  Widget screen(List<Widget> items) => MaterialApp(
    home: Scaffold(body: ListView(children: items)),
  );
  Future<void> step(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 100));
    await t.pumpAndSettle();
  }

  Future<void> save(WidgetTester t, ReplyFilterOptions opts) async {
    await t.runAsync(() => filters.save(opts));
    await t.pumpAndSettle();
  }

  void observe({
    String name = _name,
    String bio = _bio,
    String? notice,
    bool hasNotice = true,
  }) {
    filters.observeProfile(
      42,
      '42',
      notice,
      name: name,
      bio: bio,
      hasNotice: hasNotice,
    );
  }

  Widget badge({bool following = false}) =>
      PersonaBadge(uid: '42', filters: filters, following: following);
  Future<void> click(WidgetTester t, String label) async {
    final target = find.text(label);
    await Scrollable.ensureVisible(t.element(target), alignment: .46);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets(
    'one lookup filters parent and inline short replies, never a control or protected user',
    (t) async {
      await t.pumpWidget(
        screen([
          row(reply(42, 1)),
          row(reply(42, 2), inline: true),
          row(reply(43, 3)),
          row(reply(42, 4), up: 42),
          row(reply(42, 5), viewer: 42),
          row(reply(42, 6, control: ReplyControl(following: true))),
        ]),
      );
      expect(calls, isEmpty);
      await step(t);
      await step(t);
      expect(calls, ['42', '43']);
      expect(find.text(_reason), findsNWidgets(2));
      expect(find.text('正文1'), findsNothing);
      expect(find.text('正文2'), findsNothing);
      for (final i in [3, 4, 5, 6]) {
        expect(find.text('正文$i'), findsOneWidget);
      }
      expect(filters.stats.from(.persona), 2);
      expect(filters.stats.from(.account), 0);
      await t.tap(find.text('展开').first);
      await t.pumpAndSettle();
      expect(find.text('正文1'), findsOneWidget);
      await save(t, _on.withFlag(.personaMarkOnly, true));
      expect(find.text(_reason), findsNWidgets(2));
      expect(find.text('正文2'), findsOneWidget);
      expect(calls, ['42', '43']);
      observe(bio: 'AI 工具教程，欢迎提问');
      await step(t);
      expect(find.text(_reason), findsNothing);
      expect(filters.stats.from(.persona), 0);
    },
  );
  testWidgets(
    'passive visits support missing pr_info and opt-out from all automatic lookups',
    (t) async {
      final manual = _on.withFlag(.checkProfiles, false);
      await save(t, manual);
      await t.pumpWidget(screen([badge(), row(reply(42, 11))]));
      await step(t);
      expect(find.text('正文11'), findsOneWidget);
      filters.observeProfile(42, '24', null, name: _name, bio: _bio);
      await step(t);
      expect(filters.personaFor('42'), isNull);
      observe(hasNotice: false);
      await step(t);
      expect(find.text('本地判断 · $_reason'), findsOneWidget);
      expect(find.text('正文11'), findsNothing);
      await save(t, manual.withFlag(.persona, false));
      expect(filters.personaFor('42'), isNull);
      expect(find.text('本地判断 · $_reason'), findsNothing);
      expect(find.text('正文11'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );
  testWidgets(
    'long repeated openings upgrade the author only once per distinct reply and can be reset',
    (t) async {
      await save(t, _on.withFlag(.checkProfiles, false));
      observe(name: '心事一二三');
      const start = '关于你刚才提到的这个话题我来仔细说说吧';
      final first = reply(42, 101, text: '$start正方');
      await t.pumpWidget(screen([row(first), row(first, inline: true)]));
      await step(t);
      expect(filters.personaFor('42')?.score, 56);
      expect(find.text('正文101'), findsNWidgets(2));
      await t.pumpWidget(
        screen([row(first), row(reply(42, 102, text: '$start反方'))]),
      );
      await step(t);
      await step(t);
      expect(filters.personaFor('42')?.score, 72);
      expect(find.text('疑似 AI 人设 · 72 分'), findsNWidgets(2));
      expect(find.text('正文101'), findsNothing);
      await save(t, filters.options.withFlag(.personaHistory, false));
      expect(filters.personaFor('42')?.score, 56);
      expect(find.text('正文102'), findsOneWidget);
      await t.pumpWidget(screen([]));
      await save(t, filters.options.withFlag(.personaHistory, true));
      expect(filters.personaFor('42')?.score, 56);
      expect(calls, isEmpty);
    },
  );
  testWidgets('late matching account cannot restore a label after opt-out', (
    t,
  ) async {
    final result = Completer<ProfileCheck>();
    fetch = (_) => result.future;
    await t.pumpWidget(screen([badge(), row(reply(42, 20))]));
    await step(t);
    expect(calls, ['42']);
    await save(
      t,
      _on.withFlag(.persona, false).withFlag(.officialAccount, false),
    );
    result.complete(
      ProfileCheck(
        .flagged,
        traits: PersonaRules.analyze(_name, _bio),
        hasBio: true,
      ),
    );
    await step(t);
    expect(filters.profiles.report('42'), isNull);
    expect(find.text('正文20'), findsOneWidget);
    expect(filters.stats.total, 1);
    expect(filters.stats.hits, 0);
  });
  testWidgets(
    'profile badge, preview and marking as human use separate actions',
    (t) async {
      observe();
      await t.pumpWidget(screen([badge(), badge(following: true)]));
      await step(t);
      expect(find.text('本地判断 · $_reason'), findsOneWidget);
      await click(t, '本地判断 · $_reason');
      expect(find.text('账号识别依据'), findsOneWidget);
      expect(find.text('PiliPower 本地判断'), findsOneWidget);
      expect(find.text('· 昵称与简介中的角色相呼应'), findsOneWidget);
      await click(t, '用此账号试算评论');
      await click(t, '短评样例');
      await click(t, '本地试算');
      expect(find.text('疑似 AI 人设 · 折叠'), findsOneWidget);
      expect(filters.stats.total, 0);
      expect(filters.options.human, isEmpty);
      expect(filters.options.ai, isEmpty);
      expect(calls, isEmpty);
      Navigator.of(t.element(find.text('短评样例'))).pop();
      await t.pumpAndSettle();
      await t.runAsync(() async {
        await t.tap(find.text('标为真人'));
        await filters.settings.flush();
      });
      await t.pumpAndSettle();
      expect(filters.options.human, contains('42'));
      expect(find.text('本地判断 · $_reason'), findsNothing);
      expect(find.text('已标为真人，可在词库与名单中取消'), findsOneWidget);
    },
  );
  testWidgets(
    'official banner and protected author do not duplicate the local badge',
    (t) async {
      observe(notice: _label);
      await t.pumpWidget(screen([badge(), row(reply(42, 40))]));
      await step(t);
      expect(find.text('本地判断 · $_reason'), findsNothing);
      expect(find.text('B 站标记 · 疑似 AI 账号'), findsOneWidget);
      expect(filters.stats.from(.persona), 0);
      await save(
        t,
        _on.withFlag(.officialAccount, false).withFlag(.checkProfiles, false),
      );
      observe(notice: _label);
      await step(t);
      expect(find.text('本地判断 · $_reason'), findsOneWidget);
      expect(find.text(_reason), findsOneWidget);
      expect(calls, isEmpty);
    },
  );
  testWidgets(
    'a profile explains why the user action is limited to a label',
    (t) async {
      observe();
      Widget summary() =>
          ProfileSummary(service: filters, uid: '42', notice: .unmarked);
      await save(t, _on.copyWith(threshold: 85));
      await t.pumpWidget(screen([summary()]));
      expect(find.text('未达到规则阈值 85 分，仅作标记。'), findsOneWidget);
      await save(t, _on.withFlag(.personaMarkOnly, true));
      await t.pumpWidget(screen([summary()]));
      expect(find.textContaining('已开启「人设仅标记」'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );
  testWidgets(
    'manual lookup reports local and official results separately on a narrow screen',
    (t) async {
      t.view.physicalSize = const Size(330, 660);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await save(t, _on.withFlag(.checkProfiles, false));
      await t.pumpWidget(MaterialApp(home: ReplyFilterPage(filters: filters)));
      await t.pumpAndSettle();
      await t.tap(find.text('识别规则'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('核对指定 UID'),
        230,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      await click(t, '核对指定 UID');
      await t.enterText(find.byType(TextField), '42');
      await t.tap(find.text('核对'));
      await step(t);
      expect(find.text(AccountNotice.unmarked.message), findsOneWidget);
      expect(find.text(_reason), findsOneWidget);
      expect(calls, ['42']);
      await click(t, '用此账号试算评论');
      await click(t, '短评样例');
      await click(t, '本地试算');
      expect(find.text('疑似 AI 人设 · 折叠'), findsOneWidget);
      expect(filters.stats.total, 0);
      expect(calls, ['42']);
      expect(t.takeException(), isNull);
    },
  );
  test('profile preview is opt-in, works in the long-text isolate and rejects expired evidence', () async {
    observe();
    final item = ReplySample(uid: '42', text: '周末一起出门散步吧。' * 40);
    final normal = await filters.preview(item);
    expect(normal.source, isNot(FilterSource.persona));
    final measured = await filters.preview(item, withProfile: true);
    expect(measured.source, FilterSource.persona);
    expect(measured.score, 76);
    expect(measured.action, FilterAction.fold);
    filters.profiles.reset(clear: true);
    final expired = await filters.preview(item, withProfile: true);
    expect(expired.action, isNull);
    expect(expired.reasons.single, contains('过期'));
    expect(filters.stats.total, 0);
    expect(calls, isEmpty);
  });
}
