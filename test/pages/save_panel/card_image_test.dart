import 'package:PiliPlus/pages/save_panel/card_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('single comments preserve the existing three-times scale', () {
    expect(CardImage.pixelRatio(const Size(336, 306)), 3);
  });

  test('long comment chains fit the texture and image pixel budgets', () {
    for (final size in [
      const Size(336, 5700),
      const Size(525, 25000),
      const Size(1800, 1600),
    ]) {
      final scale = CardImage.pixelRatio(size);
      expect(scale, greaterThan(0));
      expect(size.longestSide * scale, lessThanOrEqualTo(8192.001));
      expect(
        size.width * size.height * scale * scale,
        lessThanOrEqualTo(12000001),
      );
    }
  });

  test('unlaid out or nonfinite cards are not exported', () {
    expect(() => CardImage.pixelRatio(Size.zero), throwsArgumentError);
    expect(
      () => CardImage.pixelRatio(const Size(24, double.infinity)),
      throwsArgumentError,
    );
    expect(
      () => CardImage.pixelRatio(const Size(double.nan, 20)),
      throwsArgumentError,
    );
  });

  const channel = MethodChannel('pilipower/cards');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('direct share gives the Android bridge only the rendered PNG', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Center(
        child: RepaintBoundary(
          key: key,
          child: const SizedBox(
            width: 134,
            height: 79,
            child: ColoredBox(color: Color(0xffaa7036)),
          ),
        ),
      ),
    );
    final node =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final bytes = (await tester.runAsync(() => CardImage.capture(node)))!;
    expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final header = ByteData.sublistView(bytes);
    expect(header.getUint32(16), 402);
    expect(header.getUint32(20), 237);
    await CardImage.sharePng(bytes);
    expect(calls.single.method, 'sharePng');
    expect(calls.single.arguments, orderedEquals(bytes));
  });

  test(
    'album sharing uses the exact MediaStore URI from the save operation',
    () async {
      for (final uri in [
        'content://media/external_primary/images/media/4321',
        'content://media/external/images/media/1234',
      ]) {
        await CardImage.shareAlbum(uri);
        expect(calls.last.method, 'shareAlbum');
        expect(calls.last.arguments, uri);
      }
      expect(calls, hasLength(2));
    },
  );

  test('empty images, missing URIs, file paths and non-gallery providers never leave Dart', () async {
    await expectLater(CardImage.sharePng(Uint8List(0)), throwsArgumentError);
    for (final value in [
      null,
      '',
      'file:///sdcard/Pictures/sample.png',
      'https://sample.invalid/test.png',
      'content://other/123',
    ]) {
      await expectLater(CardImage.shareAlbum(value), throwsArgumentError);
    }
    expect(calls, isEmpty);
  });

  test(
    'a failed chooser is awaited and can be retried with the same album URI',
    () async {
      var launches = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (++launches == 1) throw PlatformException(code: 'chooser');
        return null;
      });
      const uri = 'content://media/external/images/media/1';
      await expectLater(
        CardImage.shareAlbum(uri),
        throwsA(isA<PlatformException>()),
      );
      await CardImage.shareAlbum(uri);
      expect(launches, 2);
    },
  );
}
