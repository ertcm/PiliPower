import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/http/danmaku.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/danmaku/post.dart';
import 'package:PiliPlus/pages/common/publish/publish_route.dart';
import 'package:PiliPlus/pages/video/send_danmaku/format_picker.dart';
import 'package:PiliPlus/pages/video/send_danmaku/send_format.dart';
import 'package:PiliPlus/pages/video/send_danmaku/view.dart';
import 'package:PiliPlus/utils/settings_import.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('power-dm-send-');
    Hive.init(dir.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.video = await Hive.openBox('video');
    GStorage.localCache = await Hive.openBox('localCache');
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  const top = DanmakuSendFormat(mode: 5, rgb: 0x89d5ff, fontSize: 18);
  const gradient = DanmakuSendFormat(mode: 5, rgb: DanmakuSendFormat.gradient);
  test('style persists as part of settings backup and restore', () async {
    expect(DanmakuSendFormat.preset, isNull);
    await top.save();
    expect(DanmakuSendFormat.preset!.description, '顶部 · 小 · 天蓝');
    final portable = SettingsImport.portable(GStorage.setting.toMap());
    final restored = jsonDecode(jsonEncode(portable));
    expect(
      DanmakuSendFormat.decode(restored[SettingBoxKey.danmakuSendPreset])!
          .toMap(),
      top.toMap(),
    );
    for (final bad in [
      null,
      {},
      1,
      {...top.toMap(), 'rgb': -2},
      {...top.toMap(), 'mode': 7},
      {...top.toMap(), 'fontSize': '18'},
      {...top.toMap(), 'rgb': 0xff123456},
    ]) {
      expect(DanmakuSendFormat.decode(bad), isNull);
    }
    expect(top.change(rgb: 0).color, const Color(0xff000000));
    expect(top.change(rgb: 0x80).description, endsWith('#000080'));
  });

  test('gradient is never transparent or silently sent as a VIP from a different account', () {
    expect(gradient.forAccount(false).rgb, 0xffffff);
    expect(gradient.forAccount(false).mode, 5);
    expect(gradient.forAccount(true).colorful, isTrue);
    final item = const DanmakuSubmission(
      'hello',
      gradient,
    ).confirmed(id: 65, midHash: 'm');
    expect(item.type, DanmakuItemType.top);
    expect(item.isColorful, isTrue);
    expect(item.color, const Color(0xffffffff));
    expect(item.extra?.id, 65);
    expect(item.selfSend, isTrue);
  });

  test('confirmed IDs accept either response field and preserve errors', () {
    for (final data in [
      {'dmid': 23},
      {'dmid': '23'},
      {'dmid_str': '23'},
      {'dmid': 0, 'dmid_str': '23'},
    ]) {
      expect(DanmakuHttp.parsePost({'code': 0, 'data': data}).data.dmid, 23);
    }
    expect(
      DanmakuHttp.parsePost({'code': -1, 'message': '发送过于频繁'}),
      const Error('发送过于频繁', code: -1),
    );
    for (final bad in [
      null,
      '<html>',
      {},
      {'code': 0, 'data': null},
      {'code': -403},
    ]) {
      expect(DanmakuHttp.parsePost(bad).isSuccess, isFalse);
    }
  });

  test(
    'local insertion retries stop when accepted, stale or out of time',
    () async {
      int tries = 0;
      expect(
        await deliverSentDanmaku(
          current: () => true,
          insert: () => ++tries == 4,
          wait: () async {},
        ),
        isTrue,
      );
      expect(tries, 4);
      tries = 0;
      expect(
        await deliverSentDanmaku(
          current: () => tries < 1,
          insert: () => ++tries == 4,
          wait: () async {},
        ),
        isFalse,
      );
      expect(tries, 1);
      tries = 0;
      expect(
        await deliverSentDanmaku(
          current: () => true,
          insert: () => ++tries == 100,
          wait: () async {},
        ),
        isFalse,
      );
      expect(tries, 13);
    },
  );

  for (final size in [const Size(360, 780), const Size(780, 360)]) {
    testWidgets('select top color, preview and reset in $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DanmakuPresetDialog(
              initial: DanmakuSendFormat.standard,
              vip: true,
            ),
          ),
        ),
      );
      for (final target in [
        find.text('顶部'),
        find.text('小'),
        find.byWidgetPredicate((w) => w is Tooltip && w.message == '天蓝'),
      ]) {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }
      expect(find.text(top.description), findsOneWidget);
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(find.text(DanmakuSendFormat.standard.description), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'panel returns one confirmed top color post after closing in $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final key = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: key,
            home: const Scaffold(body: Text('video')),
          ),
        );
        final reply = Completer<LoadingState<DanmakuPost>>();
        final posts = <DanmakuSubmission>[];
        final route = PublishRoute<SentDanmaku>(
          pageBuilder: (_, _, _) => SendDanmakuPanel(
            initialFormat: top,
            vip: false,
            onSaveFormat: (_) {},
            post: (submission) {
              posts.add(submission);
              return reply.future;
            },
          ),
        );
        final result = key.currentState!.push(route);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '弹幕测试');
        await tester.pump();
        await tester.tap(
          find.byWidgetPredicate((w) => w is IconButton && w.tooltip == '发送'),
        );
        await tester.pump();
        expect(posts, hasLength(1));
        expect(posts.single.format.toMap(), top.toMap());
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(await key.currentState!.maybePop(), isTrue);
        await tester.pump();
        expect(route.isCurrent, isTrue);
        reply.complete(Success(DanmakuPost(dmid: 42)));
        await tester.pumpAndSettle();
        expect(route.isActive, isFalse);
        final sent = (await result)!;
        final item = sent.submission.confirmed(id: sent.id, midHash: 'm');
        expect(item.type, DanmakuItemType.top);
        expect(item.text, '弹幕测试');
        expect(item.color, const Color(0xff89d5ff));
        expect(posts, hasLength(1));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
