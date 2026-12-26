import 'package:PiliPlus/plugin/pl_player/utils/session_buffer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const total = Duration(minutes: 5);
  Duration sec(int s) => Duration(seconds: s);

  test('a forward seek cannot leave the system buffer behind the frame', () {
    final buffer = SessionBuffer()..update(sec(67));
    expect(buffer.at(sec(49), total), sec(67));
    buffer.reset();
    expect(buffer.at(sec(95), total), sec(95));
    buffer.update(sec(68)); // A previous window can be in flight.
    expect(buffer.at(sec(95), total), sec(95));
    buffer.update(sec(118));
    expect(buffer.at(sec(95), total), sec(118));
  });

  test('a backward seek or new episode cannot inherit the old cache', () {
    final buffer = SessionBuffer()
      ..update(sec(118))
      ..reset();
    expect(buffer.at(sec(13), total), sec(13));
    buffer.update(sec(36));
    expect(buffer.at(sec(13), total), sec(36));
    buffer.reset();
    expect(buffer.at(Duration.zero, total), Duration.zero);
  });

  test('clips noisy end timestamps only for a known duration', () {
    final buffer = SessionBuffer()..update(sec(312));
    expect(buffer.at(sec(290), total), total);
    expect(buffer.at(sec(290), Duration.zero), sec(312));
    buffer.update(sec(-4));
    expect(buffer.at(sec(8), total), sec(8));
  });

  testWidgets('slow and bursty paused data reaches controls without progress', (
    tester,
  ) async {
    final buffer = SessionBuffer();
    final seen = <Duration>[];
    void publish() => seen.add(buffer.at(sec(95), total));
    buffer.update(sec(98), onIdle: publish);
    await tester.pump(const Duration(milliseconds: 400));
    buffer.update(sec(111), onIdle: publish);
    expect(seen, isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    expect(seen, [sec(111)]);
    buffer.update(sec(115), onIdle: publish);
    await tester.pump(sec(1));
    expect(seen, [sec(111), sec(115)]);
    buffer.update(sec(119)); // normal playback
    await tester.pump(sec(5));
    expect(seen, [sec(111), sec(115)]);
  });

  testWidgets('seek, replacement and disposal cancel stale callbacks', (
    tester,
  ) async {
    final buffer = SessionBuffer();
    var calls = 0;
    for (var i = 0; i < 3; i++) {
      buffer.update(sec(100), onIdle: () => calls++);
      await tester.pump(const Duration(milliseconds: 250));
      buffer.reset();
    }
    await tester.pump(sec(1));
    expect(calls, 0);
    buffer.update(sec(23), onIdle: () => calls++);
    await tester.pump(sec(1));
    expect(calls, 1);
  });
}
