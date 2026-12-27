import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/pages/setting/pages/reply_filter.dart';
import 'package:PiliPlus/pages/video/reply/widgets/filtered_reply.dart';
import 'package:PiliPlus/utils/reply_filter/account_checks.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/local_model.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

const _reason = 'B 站标记 · 疑似 AI 账号';
const _label = '此账号疑为AI账号，请注意甄别内容真实性';
const _on = ReplyFilterOptions(flags: {.enabled: true}, mode: .rules);

void main() {
  late Directory dir;
  late ReplyFilters filters;
  late List<String> calls;
  late Future<AccountNotice> Function(String uid) fetch;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('official-widget');
    Hive.init(dir.path);
    calls = [];
    fetch = (uid) async =>
        uid == '42' ? AccountNotice.flagged : AccountNotice.unmarked;
    filters = ReplyFilters(
      await Hive.openBox('setting'),
      await Hive.openBox('cache'),
      local: ReplyLocalModel(directory: dir.path, supported: false),
      checks: AccountNoticeChecks(
        delay: const Duration(milliseconds: 90),
        interval: Duration.zero,
        fetch: (s) {
          calls.add(s);
          return fetch(s).then(ProfileCheck.new);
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
    List<ReplyInfo>? children,
    ReplyControl? control,
  }) => ReplyInfo(
    id: Int64(id),
    oid: Int64(8),
    mid: Int64(uid),
    content: Content(message: '赞'),
    replies: children,
    replyControl: control,
  );
  Widget row(
    ReplyInfo item, {
    bool inline = false,
    int? up,
    int viewer = 7,
    bool preview = false,
  }) => FilteredReply(
    item: item,
    filters: filters,
    inline: inline,
    up: up,
    viewer: viewer,
    builder: (_) => SizedBox(height: 58, child: Text('正文${item.id}')),
    preview: preview ? (_) => const Text('正常预览') : null,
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

  testWidgets(
    'unvisited author is checked once and both short replies refresh',
    (t) async {
      await t.pumpWidget(
        screen([
          row(reply(42, 1)),
          row(reply(42, 2), inline: true),
          row(reply(43, 3)),
        ]),
      );
      expect(calls, isEmpty);
      expect(find.text('正文1'), findsOneWidget);
      await step(t);
      await step(t);
      expect(calls, ['42', '43']);
      expect(find.text(_reason), findsNWidgets(2));
      expect(find.text('正文1'), findsNothing);
      expect(find.text('正文2'), findsNothing);
      expect(find.text('正文3'), findsOneWidget);
      expect(filters.stats.from(.account), 2);
      await t.tap(find.text('展开').first);
      await t.pumpAndSettle();
      expect(find.text('正文1'), findsOneWidget);
      filters.observeProfile(43, '43', _label);
      await t.pumpAndSettle();
      expect(find.text('正文1'), findsOneWidget);
      filters.observeProfile(42, '42', null);
      await t.pumpAndSettle();
      expect(find.text('正文2'), findsOneWidget);
      expect(filters.stats.from(.account), 1);
    },
  );

  testWidgets(
    'no network for disabled filter, protected, labelled or invalid users',
    (t) async {
      await save(
        t,
        _on.copyWith(human: {'5'}, ai: {'6'}).withFlag(.children, false),
      );
      await t.pumpWidget(
        screen([
          row(reply(1, 11), up: 1),
          row(reply(7, 12)),
          row(reply(3, 13, control: ReplyControl(following: true))),
          row(reply(4, 14, control: ReplyControl(isUpTop: true))),
          row(reply(5, 15)),
          row(reply(6, 16)),
          row(reply(0, 17)),
          row(reply(42, 18), inline: true),
          row(reply(42, 19, control: ReplyControl(labelText: '疑似 AI 账号'))),
        ]),
      );
      await step(t);
      expect(calls, isEmpty);
      expect(find.text('正文18'), findsOneWidget);
      expect(find.text(_reason), findsOneWidget);
      await save(t, const ReplyFilterOptions());
      await step(t);
      expect(calls, isEmpty);
      expect(find.text(_reason), findsNothing);
      expect(find.text('正文19'), findsOneWidget);
    },
  );

  testWidgets(
    'manual-only mode picks up visits and restores after a removed notice',
    (t) async {
      await save(t, _on.withFlag(.checkProfiles, false));
      await t.pumpWidget(screen([row(reply(42, 1))]));
      await step(t);
      expect(calls, isEmpty);
      filters.observeProfile(42, '43', _label);
      await t.pumpAndSettle();
      expect(find.text('正文1'), findsOneWidget);
      filters.observeProfile(42, '42', _label);
      await t.pumpAndSettle();
      expect(find.text(_reason), findsOneWidget);
      await save(t, filters.options.mark('42', .human));
      expect(find.text('正文1'), findsOneWidget);
      await save(t, filters.options.mark('42', .none));
      expect(find.text('正文1'), findsNothing);
      filters.observeProfile(42, '42', '其他系统公告');
      await t.pumpAndSettle();
      expect(find.text('正文1'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );

  testWidgets('only resume the pending visible lookup when the app returns', (
    t,
  ) async {
    await t.pumpWidget(screen([row(reply(42, 1))]));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    try {
      await step(t);
      expect(calls, isEmpty);
      expect(find.text('正文1'), findsOneWidget);
    } finally {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await t.pump();
    await step(t);
    expect(calls, ['42']);
    expect(find.text(_reason), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await step(t);
    expect(calls, ['42']);
  });

  testWidgets(
    'discard a stale result while inactive and retry only after resuming',
    (t) async {
      final first = Completer<AccountNotice>();
      fetch = (_) async =>
          calls.length == 1 ? first.future : AccountNotice.unmarked;
      await t.pumpWidget(screen([row(reply(42, 1))]));
      await step(t);
      expect(calls, ['42']);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      try {
        first.complete(AccountNotice.flagged);
        await step(t);
        expect(filters.profiles.cached('42'), isNull);
        expect(find.text('正文1'), findsOneWidget);
      } finally {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      expect(t.binding.hasScheduledFrame, isTrue);
      await t.pumpAndSettle();
      await step(t);
      expect(calls, ['42', '42']);
      expect(filters.profiles.cached('42'), AccountNotice.unmarked);
      expect(find.text('正文1'), findsOneWidget);
    },
  );

  testWidgets('fast scrolling skips cached rows outside the viewport', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 120,
            child: ListView(
              scrollCacheExtent: const ScrollCacheExtent.pixels(650),
              children: [
                row(reply(11, 1)),
                const SizedBox(height: 360),
                row(reply(42, 2)),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('正文2', skipOffstage: false), findsOneWidget);
    expect(find.text('正文2'), findsNothing);
    await t.drag(find.byType(ListView), const Offset(0, -450));
    await t.pumpAndSettle();
    await step(t);
    expect(calls, ['42']);
    expect(find.text(_reason), findsOneWidget);
  });

  testWidgets(
    'late results cannot affect a recycled cell or a disabled filter',
    (t) async {
      final done = Completer<AccountNotice>();
      fetch = (uid) => done.future;
      await t.pumpWidget(screen([row(reply(42, 1))]));
      await step(t);
      expect(calls, ['42']);
      await t.pumpWidget(screen([row(reply(45, 2))]));
      done.complete(AccountNotice.flagged);
      await t.pump();
      await t.pump();
      expect(find.text('正文2'), findsOneWidget);
      expect(filters.profiles.cached('42'), isNull);
      await save(t, _on.withFlag(.enabled, false));
      await step(t);
      expect(find.text(_reason), findsNothing);
      expect(filters.profiles.cached('45'), isNull);
    },
  );

  testWidgets(
    'whole-thread folding attributes a verified child to its own UID',
    (t) async {
      await save(t, _on.withFlag(.wholeThread, true));
      await t.pumpWidget(
        screen([
          row(reply(8, 1, children: [reply(42, 2)]), preview: true),
        ]),
      );
      await step(t);
      await step(t);
      expect(find.text('子回复 · $_reason'), findsOneWidget);
      expect(find.text('正文1'), findsNothing);
      await t.tap(find.byTooltip('查看判定依据'));
      await t.pumpAndSettle();
      expect(find.text('UID 42'), findsOneWidget);
      expect(find.textContaining('作者主页提示'), findsOneWidget);
      await t.runAsync(() async {
        await t.tap(find.text('标为真人'));
        await filters.settings.flush();
      });
      await t.pumpAndSettle();
      expect(filters.options.human, {'42'});
      expect(find.text('正文1'), findsOneWidget);
    },
  );

  testWidgets(
    'leaving a protected reply or toggling the profile option cannot leak late results',
    (t) async {
      final replyInfo = reply(42, 1);
      await t.pumpWidget(screen([row(replyInfo, up: 42)]));
      await step(t);
      expect(calls, isEmpty);
      final pending = Completer<AccountNotice>();
      fetch = (_) => pending.future;
      await save(t, _on.withFlag(.protectUp, false).withFlag(.persona, false));
      await step(t);
      expect(calls, ['42']);
      await save(t, filters.options.withFlag(.officialAccount, false));
      pending.complete(AccountNotice.flagged);
      await t.pumpAndSettle();
      expect(calls, ['42']);
      expect(filters.profiles.cached('42'), isNull);
      expect(find.text('正文1'), findsOneWidget);
      expect(find.text(_reason), findsNothing);
    },
  );

  testWidgets(
    'a profile notice on an already loaded space works without any lookup in all modes',
    (t) async {
      await save(t, _on.withFlag(.checkProfiles, false));
      filters.observeProfile(42, '42', _label);
      await t.pumpWidget(screen([row(reply(42, 1)), row(reply(43, 2))]));
      for (final action in FilterAction.values) {
        await save(t, filters.options.copyWith(action: action));
        expect(find.text('正文2'), findsOneWidget);
        expect(
          find.text('正文1'),
          action == FilterAction.mark || action == FilterAction.dim
              ? findsOneWidget
              : findsNothing,
        );
        if (action == FilterAction.hide) {
          expect(find.text(_reason), findsNothing);
        }
      }
      expect(calls, isEmpty);
      expect(filters.stats.total, 2);
    },
  );

  testWidgets(
    'clearing profile results restores mounted comments without undoing explicit labels',
    (t) async {
      await save(t, _on.withFlag(.checkProfiles, false));
      filters.observeProfile(42, '42', _label);
      await t.pumpWidget(
        screen([
          row(reply(42, 1)),
          row(reply(43, 2, control: ReplyControl(labelText: _label))),
        ]),
      );
      await step(t);
      expect(find.text(_reason), findsNWidgets(2));
      filters.clearReviewCache();
      await step(t);
      expect(find.text('正文1'), findsOneWidget);
      expect(find.text('正文2'), findsNothing);
      expect(find.text(_reason), findsOneWidget);
      expect(calls, isEmpty);
    },
  );

  testWidgets('temporary network failures leave the current rules intact', (
    t,
  ) async {
    fetch = (_) async => throw TimeoutException('offline');
    await t.pumpWidget(screen([row(reply(42, 1))]));
    await step(t);
    expect(find.text('正文1'), findsOneWidget);
    expect(find.text(_reason), findsNothing);
    expect(filters.profiles.cached('42'), AccountNotice.unavailable);
    expect(filters.options.ai, isEmpty);
  });

  testWidgets(
    'rule switches and explicit UID lookup are independent of comment labels',
    (t) async {
      await t.pumpWidget(MaterialApp(home: ReplyFilterPage(filters: filters)));
      await t.pumpAndSettle();
      await t.tap(find.text('识别规则'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('核对指定 UID'),
        320,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      await Scrollable.ensureVisible(
        t.element(find.text('自动核对主页提示')),
        alignment: .42,
      );
      await t.pumpAndSettle();
      await t.runAsync(() async {
        await t.tap(find.text('自动核对主页提示'));
        await filters.settings.flush();
      });
      await t.pumpAndSettle();
      expect(filters.options.lookupAccounts, isFalse);
      expect(filters.options.has(.official), isTrue);
      await Scrollable.ensureVisible(
        t.element(find.text('核对指定 UID')),
        alignment: .42,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('核对指定 UID'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'abc');
      await t.tap(find.text('核对'));
      await t.pumpAndSettle();
      expect(find.text('请输入有效的数字 UID'), findsOneWidget);
      expect(calls, isEmpty);
      await t.enterText(find.byType(TextField), '42');
      await t.tap(find.text('核对'));
      await step(t);
      expect(calls, ['42']);
      expect(find.text(AccountNotice.flagged.message), findsOneWidget);
      expect(filters.options.ai, isEmpty);
      expect(filters.stats.total, 0);
      await t.tap(find.text('关闭'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('B 站疑似 AI 账号'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(
        t.element(find.text('B 站疑似 AI 账号')),
        alignment: .42,
      );
      await t.pumpAndSettle();
      await t.runAsync(() async {
        await t.tap(find.text('B 站疑似 AI 账号'));
        await filters.settings.flush();
      });
      await t.pumpAndSettle();
      expect(filters.options.useAccountNotices, isFalse);
      expect(filters.options.usePersonas, isTrue);
      expect(filters.options.lookupAccounts, isFalse);
      expect(filters.options.has(.official), isTrue);
    },
  );
}
