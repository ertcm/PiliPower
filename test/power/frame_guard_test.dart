import 'package:PiliPlus/plugin/pl_player/utils/frame_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final guard = FrameGuard();
  bool tick(int sec, int? stamp, {int ahead = 4000, bool buffering = false}) =>
      guard.sample(
        now: sec * 1000,
        stamp: stamp,
        position: 22000 + sec * 1000,
        ahead: ahead,
        buffering: buffering,
      );
  setUp(() => guard.reset(22000));
  test('missing first frame cannot advance verified resume position', () {
    for (int i = 0; i < 10; i++) {
      expect(tick(i, 0), isFalse);
    }
    expect(guard.hold, isTrue);
    expect(tick(10, 0), isTrue);
    expect(guard.confirmed, 22000);
  });
  test('advancing audio with a frozen, buffered picture triggers recovery', () {
    for (int i = 0; i <= 11; i++) {
      expect(tick(i, i), isFalse);
    }
    expect(guard.stable, isTrue);
    for (int i = 12; i < 19; i++) {
      expect(tick(i, 11), isFalse);
    }
    expect(guard.hold, isTrue);
    expect(tick(19, 11), isTrue);
    expect(guard.confirmed, 33000);
  });
  test(
    'network starvation, sleep and missing probes do not trigger a switch',
    () {
      for (int i = 0; i < 22; i++) {
        expect(tick(i, 0, ahead: 0, buffering: true), isFalse);
      }
      expect(tick(120, 0), isFalse);
      for (int i = 121; i < 145; i++) {
        expect(tick(i, null), isFalse);
      }
      expect(guard.hold, isFalse);
      guard.reset(31000);
      expect(guard.confirmed, 31000);
    },
  );
  test('decoder fallbacks stop even when positions keep advancing', () {
    final budget = FrameRecoveryBudget();
    expect(List.generate(6, (_) => budget.take()), [
      true,
      true,
      false,
      false,
      false,
      false,
    ]);
  });
}
