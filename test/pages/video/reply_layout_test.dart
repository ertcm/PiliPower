import 'package:PiliPlus/pages/video/reply/widgets/reply_header_layout.dart';
import 'package:PiliPlus/pages/video/reply/widgets/reply_layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget part(String id, [double height = 16]) =>
      SizedBox(key: ValueKey(id), width: double.infinity, height: height);
  Finder slot(String id) => find.byKey(ValueKey(id));
  Widget comment(
    double width, {
    bool pad = true,
    double actionsHeight = 32,
    VoidCallback? tap,
  }) => Directionality(
    textDirection: TextDirection.ltr,
    child: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: width,
        child: ReplyLayout(
          pad: pad,
          header: ReplyHeaderLayout(
            avatar: part('avatar'),
            uname: part('name'),
            ctime: part('time'),
            garb: null,
            fanNum: null,
            toUserPage: () {},
          ),
          vote: part('vote'),
          message: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: tap,
            child: part('message', 46),
          ),
          pictures: part('pictures', 85),
          actions: part('actions', actionsHeight),
          replies: part('replies', 44),
          divider: part('divider'),
        ),
      ),
    ),
  );

  testWidgets(
    'normal replies align with the name across phone and tablet widths',
    (tester) async {
      for (final width in [288.0, 320.0, 359.0, 360.0, 361.0, 412.0, 640.0]) {
        await tester.pumpWidget(comment(width));
        final name = tester.getTopLeft(slot('name')).dx;
        expect(name, 58);
        expect(tester.getTopLeft(slot('avatar')).dx, 12);
        for (final id in [
          'message',
          'pictures',
          'vote',
          'replies',
          'divider',
        ]) {
          final rect = tester.getRect(slot(id));
          expect(rect.left, name, reason: '$id at $width');
          expect(rect.right, width - 14);
        }
        expect(tester.getTopLeft(slot('actions')).dx, name - 8);
      }
    },
  );

  testWidgets('threaded replies and very narrow panes preserve content space', (
    tester,
  ) async {
    for (final widget in [
      comment(360, pad: false),
      comment(250),
      comment(287),
    ]) {
      await tester.pumpWidget(widget);
      expect(tester.getTopLeft(slot('message')).dx, 12);
      expect(tester.getTopLeft(slot('actions')).dx, 4);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(comment(360));
    expect(tester.getTopLeft(slot('message')).dx, 58);
  });

  testWidgets(
    'wrapped actions reserve height before the nested reply preview',
    (tester) async {
      await tester.pumpWidget(comment(320, actionsHeight: 64));
      final actions = tester.getRect(slot('actions'));
      expect(actions.height, 64);
      expect(tester.getTopLeft(slot('replies')).dy, actions.bottom + 5);
      await tester.pumpWidget(comment(320, actionsHeight: 18));
      expect(tester.getSize(slot('actions')).height, 32);
    },
  );

  testWidgets('message hit testing follows the painted column', (tester) async {
    var taps = 0;
    await tester.pumpWidget(comment(360, tap: () => taps++));
    final y = tester.getCenter(slot('message')).dy;
    await tester.tapAt(Offset(28, y));
    expect(taps, 0);
    await tester.tapAt(Offset(66, y));
    expect(taps, 1);
  });
}
