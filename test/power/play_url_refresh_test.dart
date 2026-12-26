import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/utils/play_url_refresh.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final epoch = DateTime.fromMillisecondsSinceEpoch(1800000000000);
  NetworkSource item(int expiry, [SourceLoader? callback]) => NetworkSource(
    videoSource: 'https://video.example/v?deadline=$expiry',
    audioSource: 'https://audio.example/a?deadline=1800001000',
    refresh: callback,
  );
  RenewedSource fresh({int expiry = 1800000900}) =>
      (source: item(expiry), current: () => true, commit: () => true);

  test(
    'renew once per episode and reject stale and already expired responses',
    () async {
      final gate = PlayUrlRefresh(clock: () => epoch);
      addTearDown(gate.reset);
      final result = Completer<RenewedSource?>();
      var loads = 0;
      final source = item(1800000000, (token, current) {
        loads++;
        return result.future;
      });
      expect(gate.due(source), isTrue);
      var active = true;
      final first = gate.load(source, () => active);
      final second = gate.load(source, () => active);
      expect(loads, 1);
      expect(identical(first, second), isTrue);
      active = false;
      result.complete(fresh());
      expect(await first, isNull);
      final old = item(1799999999, (_, _) async => fresh(expiry: 1800000000));
      expect(await gate.load(old, () => true), isNull);
      expect(gate.due(item(1799999999)), isFalse);
    },
  );

  test(
    'cancellation releases a pending request and ignores a late response',
    () async {
      final gate = PlayUrlRefresh(clock: () => epoch);
      addTearDown(gate.reset);
      final slow = Completer<RenewedSource?>();
      late bool Function() cancelled;
      final source = item(1799999999, (token, current) {
        cancelled = () => token.isCancelled || !current();
        return slow.future;
      });
      final request = gate.load(source, () => true);
      gate.reset();
      expect(cancelled(), isTrue);
      expect(await request.timeout(const Duration(seconds: 1)), isNull);
      final next = item(1799999999, (_, _) async => fresh());
      expect(
        (await gate.load(next, () => true))?.source.videoSource,
        contains('1800000900'),
      );
      slow.complete(fresh(expiry: 1800000100));
      await Future<void>.delayed(Duration.zero);
      expect(gate.due(next), isFalse);
    },
  );

  test(
    'timeout and transport failure keep the old lease on cooldown',
    () async {
      var now = epoch;
      final gate = PlayUrlRefresh(
        clock: () => now,
        timeout: const Duration(milliseconds: 10),
      );
      addTearDown(gate.reset);
      final source = item(
        1799999999,
        (token, current) => Completer<RenewedSource?>().future,
      );
      expect(await gate.load(source, () => true), isNull);
      expect(gate.due(source, force: true), isFalse);
      now = now.add(const Duration(seconds: 21));
      expect(gate.due(source), isTrue);
      final other = item(
        1799999999,
        (_, _) async => throw StateError('offline'),
      );
      expect(await gate.load(other, () => true), isNull);
      expect(gate.due(other), isFalse);
    },
  );

  test(
    'manual reload may refresh a valid source, NEVER auto-commits',
    () async {
      var committed = false;
      final gate = PlayUrlRefresh(clock: () => epoch);
      addTearDown(gate.reset);
      final source = item(
        1800000500,
        (_, _) async => (
          source: item(1800000700),
          current: () => true,
          commit: () => committed = true,
        ),
      );
      expect(await gate.load(source, () => true), isNull);
      final prepared = await gate.load(source, () => true, force: true);
      expect(committed, isFalse);
      expect(prepared!.commit(), isTrue);
      expect(committed, isTrue);
    },
  );

  test(
    'refresh threshold is thirty seconds, not the next time playback fails',
    () {
      final gate = PlayUrlRefresh(clock: () => epoch);
      expect(gate.due(item(1800000031, (_, _) async => fresh())), isFalse);
      expect(gate.due(item(1800000030, (_, _) async => fresh())), isTrue);
      expect(gate.due(item(1800000015)), isFalse);
    },
  );

  test(
    'a newer backward seek during reopen supersedes the older one before play',
    () async {
      var revision = 6;
      var target = 79;
      final events = <String>[];
      final started = await ReopenIntent(5).settle(
        current: () => true,
        playRequested: () => true,
        seekRevision: () => revision,
        seekLatest: () async {
          events.add('seek $target');
          if (revision == 6) {
            target = 12;
            revision++;
          }
        },
        applied: (rev) => events.add('applied $rev'),
        play: () async => events.add('play'),
        pause: () async => events.add('pause'),
      );
      expect(started, isTrue);
      expect(events, ['seek 79', 'seek 12', 'applied 7', 'play']);
    },
  );

  test(
    'pause at either side of the native play boundary stays paused',
    () async {
      var wanted = false;
      final events = <String>[];
      Future<bool> run() => ReopenIntent(1).settle(
        current: () => true,
        playRequested: () => wanted,
        seekRevision: () => 1,
        seekLatest: () async => events.add('seek'),
        applied: (_) {},
        play: () async {
          events.add('play');
          wanted = false;
        },
        pause: () async => events.add('pause'),
      );
      expect(await run(), isFalse);
      expect(events, isEmpty);
      wanted = true;
      expect(await run(), isFalse);
      expect(events, ['play', 'pause']);
    },
  );

  test(
    'episode change during a pending reopen does not control the new player',
    () async {
      var current = true;
      final events = <String>[];
      expect(
        await ReopenIntent(1).settle(
          current: () => current,
          playRequested: () => true,
          seekRevision: () => 2,
          seekLatest: () async {
            current = false;
          },
          applied: (_) => events.add('applied'),
          play: () async => events.add('play'),
          pause: () async => events.add('pause'),
        ),
        isFalse,
      );
      expect(events, isEmpty);
    },
  );
}
