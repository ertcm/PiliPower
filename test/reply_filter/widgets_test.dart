import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/pages/setting/pages/reply_filter.dart';
import 'package:PiliPlus/pages/setting/pages/reply_filter_edit.dart';
import 'package:PiliPlus/pages/video/reply/widgets/filtered_reply.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/local_model.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  late ReplyFilters filters;
  late ReplyInfo root;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('reply-widgets');
    Hive.init(dir.path);
    filters = ReplyFilters(
      await Hive.openBox('setting'),
      await Hive.openBox('cache'),
      local: ReplyLocalModel(directory: dir.path, supported: true),
    );
    await filters.model.prepare();
    await filters.save(
      const ReplyFilterOptions(
        mode: .rules,
        ai: {'42'},
        flags: {.enabled: true},
      ),
    );
    root = ReplyInfo(
      mid: Int64(42),
      oid: Int64(3),
      id: Int64(88),
      content: Content(message: '示例正文'),
      member: Member(name: '示例作者'),
      replies: [
        ReplyInfo(
          id: Int64(89),
          mid: Int64(17),
          content: Content(message: '小回复'),
        ),
      ],
    );
  });
  tearDown(() async {
    filters.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  });
  Widget app(Widget child, {double scale = 1}) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: child,
  );
  Widget branch({bool preview = true, int? up}) => app(
    Scaffold(
      body: ListView(
        children: [
          FilteredReply(
            item: root,
            viewer: 0,
            up: up,
            filters: filters,
            builder: (_) => Column(
              children: [const Text('原评论'), if (preview) const Text('正常子回复')],
            ),
            preview: preview ? (_) => const Text('正常子回复') : null,
          ),
          const Text('下一条'),
        ],
      ),
    ),
  );

  Future<void> change(WidgetTester t, ReplyFilterOptions value) async {
    await t.runAsync(() => filters.save(value));
    await t.pumpAndSettle();
  }

  testWidgets(
    'fold preserves preview, reveal is temporary and does not mutate protobuf',
    (t) async {
      await t.pumpWidget(branch());
      await t.pumpAndSettle();
      expect(find.text('原评论'), findsNothing);
      expect(find.text('正常子回复'), findsOneWidget);
      await t.tap(find.text('展开'));
      await t.pumpAndSettle();
      expect(find.text('原评论'), findsOneWidget);
      expect(find.text('正常子回复'), findsOneWidget);
      await t.tap(find.text('收起'));
      await t.pumpAndSettle();
      expect(root.replies.single.content.message, '小回复');
      await change(t, filters.options.copyWith(action: .hide));
      expect(find.text('原评论'), findsNothing);
      expect(find.text('正常子回复'), findsOneWidget);
      await change(t, filters.options.withFlag(.wholeThread, true));
      expect(find.text('正常子回复'), findsNothing);
      expect(t.getTopLeft(find.text('下一条')).dy, 0);
      await change(t, filters.options.withFlag(.enabled, false));
      expect(find.text('原评论'), findsOneWidget);
      expect(find.text('正常子回复'), findsOneWidget);
    },
  );

  testWidgets(
    'all actions update mounted cells and protect a normal root by default',
    (t) async {
      await t.pumpWidget(branch(preview: false));
      await t.pumpAndSettle();
      await change(t, filters.options.copyWith(action: .dim));
      expect(find.byType(ColorFiltered), findsOneWidget);
      await change(t, filters.options.copyWith(action: .mark));
      expect(find.text('手动标记'), findsOneWidget);
      expect(find.text('原评论'), findsOneWidget);
      await change(t, filters.options.copyWith(action: .notice));
      expect(find.text('已隐藏 1 条评论'), findsOneWidget);
      expect(find.text('查看'), findsOneWidget);
      await change(t, filters.options.copyWith(action: .hide));
      expect(t.getTopLeft(find.text('下一条')).dy, 0);
      await t.pumpWidget(branch());
      await change(t, filters.options.copyWith(ai: {'17'}, action: .fold));
      expect(find.text('原评论'), findsOneWidget);
      await change(t, filters.options.withFlag(.wholeThread, true));
      expect(find.text('原评论'), findsNothing);
      expect(root.replies.length, 1);
      await t.pumpWidget(branch(up: 42));
      await t.pumpAndSettle();
      expect(find.text('原评论'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('thread reason identifies and corrects only the matching child', (
    t,
  ) async {
    await t.pumpWidget(branch());
    await change(
      t,
      filters.options.copyWith(ai: {'17'}).withFlag(.wholeThread, true),
    );
    expect(find.text('子回复 · 手动标记'), findsOneWidget);
    await t.tap(find.byTooltip('查看判定依据'));
    await t.pumpAndSettle();
    expect(find.textContaining('UID 17'), findsOneWidget);
    expect(find.textContaining('UID 42'), findsNothing);
    expect(find.text('小回复'), findsOneWidget);
    await t.runAsync(() async {
      await t.tap(find.text('标为真人'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await t.pumpAndSettle();
    expect(filters.options.human, {'17'});
    expect(filters.options.ai, isEmpty);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(find.text('原评论'), findsOneWidget);
    expect(find.text('正常子回复'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'disabling nested filtering disables prior whole-thread treatment',
    (t) async {
      await t.pumpWidget(branch());
      await change(t, filters.options.withFlag(.wholeThread, true));
      expect(find.text('正常子回复'), findsNothing);
      await change(t, filters.options.withFlag(.children, false));
      expect(find.text('原评论'), findsNothing);
      expect(find.text('正常子回复'), findsOneWidget);
    },
  );

  testWidgets(
    'reason sheet can mark as human and undo without changing Bilibili',
    (t) async {
      await t.pumpWidget(branch());
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('查看判定依据'));
      await t.pumpAndSettle();
      expect(find.textContaining('手动标记该 UID'), findsOneWidget);
      await t.runAsync(() async {
        await t.tap(find.text('标为真人'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      expect(filters.options.human, contains('42'));
      expect(find.text('撤销'), findsOneWidget);
      await t.runAsync(() async {
        await t.tap(find.text('撤销'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      expect(filters.options.ai, contains('42'));
      await t.tap(find.text('完成'));
      await t.pumpAndSettle();
      expect(find.text('原评论'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'temporary folding applies to one comment only, with children intact',
    (t) async {
      await t.pumpWidget(branch());
      await change(t, filters.options.withFlag(.wholeThread, true));
      await t.tap(find.byTooltip('查看判定依据'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('仅本次折叠这条评论'));
      await t.tap(find.text('仅本次折叠这条评论'));
      await t.pumpAndSettle();
      expect(find.text('本次折叠'), findsOneWidget);
      expect(find.text('正常子回复'), findsOneWidget);
      expect(filters.options.ai, {'42'});
      expect(filters.folded('0/3/88'), isTrue);
      expect(filters.folded('0/3/89'), isFalse);
      await t.tap(find.byTooltip('查看判定依据'));
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('取消本次折叠'));
      await t.tap(find.text('取消本次折叠'));
      await t.pumpAndSettle();
      expect(find.text('手动标记'), findsOneWidget);
      expect(filters.folded('0/3/88'), isFalse);
      filters.foldOnly('0/3/88', true);
      await change(t, filters.options.withFlag(.enabled, false));
      expect(filters.folded('0/3/88'), isFalse);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('preview can be used before opt-in', (t) async {
    await t.runAsync(
      () => filters.save(filters.options.withFlag(.enabled, false)),
    );
    await t.pumpWidget(app(ReplyFilterPreview(service: filters)));
    await t.tap(find.text('鱼灾样例'));
    await t.pumpAndSettle();
    await t.tap(find.text('仅试算，不启用过滤'));
    await t.pumpAndSettle();
    expect(find.textContaining('疑似鱼灾'), findsOneWidget);
    expect(filters.options.enabled, isFalse);
    expect(filters.stats.total, 0);
    expect(t.takeException(), isNull);
  });

  testWidgets('uninstall is adjacent to model actions and preserves settings', (
    t,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var calls = 0;
    messenger.setMockMethodCallHandler(ReplyLocalModel.channel, (call) async {
      expect(call.method, 'remove');
      calls++;
      return true;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(ReplyLocalModel.channel, null),
    );
    filters.model.installed = true; // Even an unusable model can be removed.
    final before = filters.options.encode();
    await t.pumpWidget(app(ReplyFilterPage(filters: filters)));
    await t.ensureVisible(find.text('本地 AI 模型'));
    await t.tap(find.text('本地 AI 模型'));
    await t.pumpAndSettle();
    expect(find.text('测试模型'), findsOneWidget);
    await t.tap(find.text('卸载模型'));
    await t.pumpAndSettle();
    expect(find.textContaining('保留词库'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(calls, 0);
    expect(filters.model.installed, isTrue);
    await t.tap(find.text('卸载模型'));
    await t.pumpAndSettle();
    await t.tap(find.text('卸载'));
    await t.pump();
    // prepare() was completed during async setUp, outside the widget fake clock.
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(filters.options.encode(), before);
    expect(filters.options.ai, {'42'});
    expect(find.text('卸载模型'), findsNothing);
    expect(find.text('下载模型'), findsOneWidget);
    expect(find.text('导入 ZIP'), findsOneWidget);
    expect(find.text('已卸载本地模型'), findsOneWidget);
  });

  testWidgets('compact settings & editor allow oversized system fonts', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(app(ReplyFilterPage(filters: filters), scale: 1.45));
    await t.pumpAndSettle();
    expect(find.text('启用 AI 评论过滤'), findsOneWidget);
    for (final label in [
      '本地 AI 模型',
      '识别规则',
      '词库与名单',
      '共享名单',
      '过滤统计',
      '试一条评论',
    ]) {
      await t.scrollUntilVisible(
        find.text(label),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(t.takeException(), isNull, reason: label);
      await t.pageBack();
      await t.pumpAndSettle();
    }
    await t.pumpWidget(
      app(
        ReplyFilterEditor(filters: filters, type: ReplyListType.ai),
        scale: 1.45,
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'not a number');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.textContaining('正整数'), findsOneWidget);
    expect(filters.options.ai, {'42'});
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'preview leaves history untouched and shows the two sample outcomes',
    (t) async {
      await t.pumpWidget(app(ReplyFilterPreview(service: filters)));
      await t.pumpAndSettle();
      await t.tap(find.text('鱼灾样例'));
      await t.pumpAndSettle();
      await t.tap(find.text('开始识别'));
      await t.pumpAndSettle();
      expect(find.textContaining('疑似鱼灾'), findsOneWidget);
      await t.tap(find.text('普通样例'));
      await t.pumpAndSettle();
      await t.tap(find.text('开始识别'));
      await t.pumpAndSettle();
      expect(find.textContaining('未命中'), findsOneWidget);
      expect(filters.stats.total, 0);
      expect(filters.memory.length, 0);
    },
  );
  testWidgets(
    'fully hidden rows pause automatic pagination, but visible rows and new settings resume it',
    (t) async {
      await t.pumpWidget(branch(preview: false));
      await change(t, filters.options.copyWith(action: .hide));
      expect(filters.pauseAutoLoad([root]), isTrue);
      expect(filters.pauseAutoLoad([root, ReplyInfo()]), isFalse);
      expect(
        filters.pauseAutoLoad([
          ...List.generate(40, (_) => ReplyInfo()),
          ...List.filled(8, root),
        ]),
        isTrue,
      );
      expect(filters.pauseAutoLoad([]), isFalse);
      await change(t, filters.options.copyWith(action: .fold));
      expect(filters.pauseAutoLoad([root]), isFalse);
    },
  );
}
