import 'dart:async';

import 'package:PiliPlus/services/download/download_batch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'the chip is set only after persistence and concurrent taps coalesce',
    () async {
      final queued = <int>{};
      final batch = DownloadBatch(queued);
      final disk = Completer<bool>();
      var attempts = 0;
      final task = (
        cid: 123,
        enqueue: () {
          attempts++;
          return disk.future;
        },
      );
      final pending = batch.submit([task]);
      expect(queued, isEmpty);
      expect((await batch.submit([task])).skipped, 1);
      expect(attempts, 1);
      disk.complete(true);
      expect((await pending).added, 1);
      expect(queued, {123});
      expect((await batch.submit([task])).skipped, 1);
      expect(attempts, 1);
    },
  );

  test('a missing part, a duplicate or a storage error does not cancel subsequent tasks', () async {
    final queued = <int>{};
    final batch = DownloadBatch(queued);
    final order = <int>[];
    final result = await batch.submit([
      (cid: null, enqueue: () async => throw StateError('invalid')),
      (cid: 0, enqueue: () async => true),
      (cid: 1, enqueue: () => throw const FormatException()),
      (
        cid: 2,
        enqueue: () {
          order.add(2);
          return Future<bool>.error(StateError('full'));
        },
      ),
      (cid: 3, enqueue: () async => false),
      (
        cid: 4,
        enqueue: () async {
          order.add(4);
          return true;
        },
      ),
      (cid: 4, enqueue: () async => true),
    ]);
    expect(result, (added: 1, failed: 4, skipped: 2));
    expect(order, [2, 4]);
    expect(queued, {4});
    final retry = await batch.submit([(cid: 2, enqueue: () async => true)]);
    expect(retry.added, 1);
    expect(queued, {2, 4});
  });
}
