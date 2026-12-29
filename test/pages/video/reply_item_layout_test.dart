import 'dart:typed_data';

import 'package:PiliPlus/common/widgets/pendant_avatar.dart';
import 'package:PiliPlus/common/widgets/svg/level_icon.dart';
import 'package:PiliPlus/common/widgets/text_more/text_more.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/reply/keyword_rules.dart';
import 'package:PiliPlus/pages/setting/pages/reply_keywords.dart';
import 'package:PiliPlus/pages/video/reply/widgets/promotion_gate.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_item_grpc.dart';
import 'package:PiliPlus/pages/video/reply/widgets/zan_grpc.dart';
import 'package:PiliPlus/utils/request_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(() async {
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
    GStorage.video = await Hive.openBox('video', bytes: Uint8List(0));
    GStorage.localCache = await Hive.openBox('local', bytes: Uint8List(0));
    // The vote buttons initialise the guest account even for a read-only row.
    Request();
    Request.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.path, '/x/frontend/finger/spi');
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: const {
                'code': 0,
                'data': {'b_3': 'test-3', 'b_4': 'test-4'},
              },
            ),
          );
        },
      ),
    );
  });
  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
  });

  setUp(() => ReplyKeywords.changes.value = ReplyKeywords());

  testWidgets(
    'immediate post renders author in the row before any list refresh',
    (tester) async {
      const face = 'https://example.org/posted-avatar.jpg';
      for (final depth in [1, 2]) {
        final item = RequestUtils.replyCast({
          'rpid': 120 + depth,
          'mid': 88,
          'root': depth == 1 ? 0 : 100,
          'parent': depth == 1 ? 0 : 108,
          'ctime': 1700000000,
          'content': {'message': '刚刚回复'},
          'member': {
            'mid': '88',
            'uname': '即时昵称',
            'avatar': face,
            'level_info': {'current_level': 5},
          },
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReplyItemGrpc(
                key: ValueKey(depth),
                replyItem: item,
                replyLevel: depth,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('即时昵称'), findsOneWidget);
        expect(
          tester.widget<PendantAvatar>(find.byType(PendantAvatar)).url,
          face,
        );
        expect(tester.widget<UserLevel>(find.byType(UserLevel)).level, 5);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'keyword filter applies immediately to the full row and reply previews',
    (tester) async {
      final reply = ReplyInfo(
        id: Int64(108),
        count: Int64.ONE,
        memberV2: MemberV2(basic: MemberV2_Basic(name: '楼主')),
        content: Content(message: '正文'),
        replies: [
          ReplyInfo(
            mid: Int64(33905),
            member: Member(name: '读者'),
            content: Content(message: '内容'),
          ),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReplyItemGrpc(replyItem: reply, replyLevel: 1)),
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('楼主'), findsOneWidget);
      ReplyKeywords.changes.value = ReplyKeywords(author: '390', dim: true);
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('已灰化的评论')), findsOneWidget);
      ReplyKeywords.changes.value = ReplyKeywords(author: '读');
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('已灰化的评论')), findsNothing);
      expect(find.text('楼主'), findsOneWidget);
      ReplyKeywords.changes.value = ReplyKeywords(content: '正文', dim: true);
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp('已灰化的评论')), findsOneWidget);
      ReplyKeywords.changes.value = ReplyKeywords(content: '正文');
      await tester.pump();
      expect(find.text('楼主'), findsNothing);
      expect(find.byType(ZanButtonGrpc), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('keyword editor saves both fields and the display mode', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => ReplyKeywordsPage.open(context, uid: '987654'),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '抽奖，抽奖');
    await tester.tap(find.text('灰化显示'));
    await tester.ensureVisible(find.text('添加 UID 987654'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加 UID 987654'));
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final stored = ReplyKeywords.read();
    expect(stored.author, ['987654']);
    expect(stored.content, ['抽奖']);
    expect(stored.dim, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toggle between translated and original comment text', (
    tester,
  ) async {
    final reply = ReplyInfo(
      id: Int64(106),
      content: Content(message: 'original'),
      translatedContent: Content(message: '译文'),
      replyControl: ReplyControl(
        translationSwitch: .TRANSLATION_SWITCH_SHOW_TRANSLATION,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ReplyItemGrpc(replyItem: reply, replyLevel: 1)),
      ),
    );
    await tester.pump();
    String? visible() =>
        tester.widget<TextMore>(find.byType(TextMore)).textSpan?.toPlainText();
    expect(visible(), 'original');
    await tester.tap(find.text('翻译'));
    await tester.pumpAndSettle();
    expect(visible(), '译文');
    await tester.tap(find.text('原文'));
    await tester.pumpAndSettle();
    expect(visible(), 'original');
  });

  testWidgets('promotion folding is opt-in, reversible and preserves content', (
    tester,
  ) async {
    final reply = ReplyInfo(
      id: Int64(107),
      mid: Int64(55),
      content: Content(message: '私信我免费领资料'),
    );
    addTearDown(() => PromotionGate.enabled.value = false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ReplyItemGrpc(replyItem: reply, replyLevel: 1)),
      ),
    );
    await tester.pump();
    expect(find.byType(TextMore), findsOneWidget);
    PromotionGate.enabled.value = true;
    await tester.pumpAndSettle();
    expect(find.byType(TextMore), findsNothing);
    await tester.tap(find.textContaining('疑似私信或主页引流'));
    await tester.pumpAndSettle();
    expect(find.byType(TextMore), findsOneWidget);
    expect(reply.content.message, '私信我免费领资料');
  });

  testWidgets('narrow reply still shows the name, actions and conversation', (
    tester,
  ) async {
    const author = '示例用户';
    const label = 'UP 主觉得很赞并回复了这条评论';
    final reply = ReplyInfo(
      id: Int64(101),
      dialog: Int64(100),
      like: Int64(1234567),
      memberV2: MemberV2(basic: MemberV2_Basic(name: author)),
      content: Content(message: '第一行\n第二行'),
      replyControl: ReplyControl(
        cardLabels: [ReplyCardLabel(textContent: label)],
      ),
    );
    var replies = 0;
    var conversations = 0;
    const widths = [240.0, 288.0, 320.0, 360.0, 412.0];
    for (final width in widths) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: width,
                  child: ReplyItemGrpc(
                    replyItem: reply,
                    replyLevel: 2,
                    onReply: (_) => replies++,
                    dialogueCallback: (_) => conversations++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      final name = tester.getTopLeft(find.text(author));
      final message = tester.getTopLeft(find.byType(TextMore));
      if (width >= 288) {
        expect(message.dx, name.dx);
        expect(message.dx, 58);
      }
      final votes = tester.getRect(find.byType(ZanButtonGrpc));
      expect(votes.right, lessThanOrEqualTo(width));
      for (final text in ['回复', label, '查看对话']) {
        final rect = tester.getRect(find.text(text));
        expect(rect.overlaps(votes), isFalse);
        expect(rect.right, lessThanOrEqualTo(width));
        expect(
          rect.bottom,
          lessThanOrEqualTo(tester.getTopLeft(find.byType(Divider)).dy),
        );
      }
      await tester.tap(find.text('回复'));
      await tester.tap(find.text('查看对话'));
      await tester.pumpAndSettle();
    }
    expect(replies, widths.length);
    expect(conversations, widths.length);
  });
}
