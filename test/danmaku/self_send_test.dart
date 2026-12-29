import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:canvas_danmaku/static_danmaku_painter.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DanmakuController<void> controller;
  Future<void> mount(
    WidgetTester tester,
    Size size, [
    DanmakuOption option = const DanmakuOption(),
  ]) => tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox.fromSize(
            size: size,
            child: DanmakuScreen<void>(
              option: option,
              createdController: (c) => controller = c,
            ),
          ),
        ),
      ),
    ),
  );

  Map<DanmakuItemType, DanmakuItem> overflow(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint))
      .map((w) => w.painter)
      .whereType<StaticDanmakuPainter>()
      .single
      .selfOverflow;

  const red = Color(0xffff2244);
  DanmakuContentItem<void> own(DanmakuItemType type, [String text = 'own']) =>
      DanmakuContentItem(text, type: type, color: red, selfSend: true);

  for (final size in [const Size(180, 360), const Size(360, 180)]) {
    testWidgets('paused local echoes paint despite type filters at $size', (
      tester,
    ) async {
      await mount(
        tester,
        size,
        const DanmakuOption(
          hideScroll: true,
          hideTop: true,
          hideBottom: true,
        ),
      );
      controller.pause();
      for (final type in [
        DanmakuItemType.top,
        DanmakuItemType.bottom,
        DanmakuItemType.scroll,
      ]) {
        expect(
          controller.addDanmaku(DanmakuContentItem('other', type: type)),
          isFalse,
        );
        expect(controller.addDanmaku(own(type)), isTrue);
      }
      await tester.pump();
      final scroll = controller.scrollDanmaku.expand((lane) => lane).single;
      final fixed = controller.staticDanmaku.nonNulls.toList();
      expect(fixed, hasLength(2));
      for (final item in [...fixed, scroll]) {
        expect(item.drawTick, isNotNull);
        expect(item.xPosition, inInclusiveRange(0, size.width - item.width));
        expect(item.content.color, red);
      }
      final x = scroll.xPosition;
      await tester.pump(const Duration(seconds: 30));
      expect(scroll.xPosition, x);
      expect(controller.running, isFalse);
      expect(fixed.every((item) => item.image != null), isTrue);
      controller.resume();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(scroll.xPosition, lessThan(x));
      controller.clear();
      await tester.pump();
      expect(fixed.every((item) => item.image == null), isTrue);
      expect(scroll.image, isNull);
    });
  }

  testWidgets('a send followed by pause in the same frame stays on screen', (
    tester,
  ) async {
    await mount(tester, const Size(360, 180));
    controller.addDanmaku(own(DanmakuItemType.scroll));
    controller.pause();
    await tester.pump();
    final moving = controller.scrollDanmaku.first.single;
    expect(moving.xPosition + moving.width, lessThan(360));
    expect(moving.expired, isFalse);
    controller.updateOption(controller.option.copyWith(hideScroll: true));
    await tester.pump();
    expect(controller.scrollDanmaku.first.single, same(moving));
    controller.clear();
  });

  testWidgets(
    'full rows retain ordinary items and bound fixed echoes to one per edge',
    (tester) async {
      await mount(tester, const Size(360, 180));
      for (var i = 0; i < controller.trackCount; i++) {
        controller.addDanmaku(
          DanmakuContentItem('A', type: DanmakuItemType.top),
        );
      }
      await tester.pump();
      controller.pause();
      final rows = controller.staticDanmaku.toList();
      expect(
        controller.addDanmaku(
          DanmakuContentItem('B', type: DanmakuItemType.bottom),
        ),
        isFalse,
      );
      final extras = overflow(tester);
      for (final type in [DanmakuItemType.top, DanmakuItemType.bottom]) {
        expect(controller.addDanmaku(own(type, 'old')), isTrue);
        final previous = extras[type]!;
        expect(controller.addDanmaku(own(type)), isTrue);
        expect(previous.image, isNull);
        await tester.pump();
        final item = extras[type]!;
        final row = type == DanmakuItemType.top ? 0 : rows.length - 1;
        final hit = Offset(
          item.xPosition + 1,
          row * DanmakuScreen.measureRowHeight(controller.option) + 5,
        );
        expect(controller.findSingleDanmaku(hit)?.$2, same(item));
        expect(controller.findDanmaku(hit).first.$2, same(item));
        expect(item.drawTick, isNotNull);
      }
      expect(extras, hasLength(2));
      expect(controller.staticDanmaku, orderedEquals(rows));
      expect(controller.scrollDanmaku.expand((lane) => lane), isEmpty);
      final echoes = extras.values.toList();
      controller.resume();
      await tester.pump();
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(extras, isEmpty);
      expect(echoes.every((item) => item.image == null), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a paused bottom echo survives rotation, clear releases it', (
    tester,
  ) async {
    await mount(tester, const Size(180, 360));
    final oldController = controller;
    controller.pause();
    controller.addDanmaku(own(DanmakuItemType.bottom));
    await tester.pump();
    final bottom = controller.staticDanmaku.last!;
    await mount(tester, const Size(360, 180));
    expect(controller, same(oldController));
    expect(overflow(tester)[DanmakuItemType.bottom], same(bottom));
    expect(bottom.image, isNotNull);
    expect(bottom.xPosition, closeTo((360 - bottom.width) / 2, .01));
    controller.clear();
    await tester.pump();
    expect(overflow(tester), isEmpty);
    expect(bottom.image, isNull);
  });
}
