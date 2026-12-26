import 'dart:convert';

import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/utils/playback_watchdog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late PlaybackWatchdog watchdog;
  late List<int> calls;
  late int exhausted;
  const deadline = Duration(seconds: 12);
  const errorDelay = Duration(seconds: 2);

  setUp(() {
    calls = [];
    exhausted = 0;
    watchdog = PlaybackWatchdog(
      onRetry: calls.add,
      onExhausted: () => exhausted++,
    );
  });
  tearDown(() => watchdog.stop());

  testWidgets('an in-flight address renewal does not spend the retry budget', (
    tester,
  ) async {
    var busy = true;
    watchdog =
        PlaybackWatchdog(
            busy: () => busy,
            onRetry: calls.add,
            onExhausted: () => exhausted++,
          )
          ..start(position: 400, live: false)
          ..failed();
    await tester.pump(deadline * 3);
    expect(calls, isEmpty);
    expect(exhausted, 0);
    busy = false;
    await tester.pump(deadline);
    expect(calls, [1]);
    watchdog.stop();
  });

  testWidgets(
    'terminal VOD opens retry sooner, still cancel on progress and pause',
    (tester) async {
      const delay = Duration(milliseconds: 550);
      watchdog
        ..start(position: 0, live: false)
        ..failed(opening: true);
      await tester.pump(const Duration(milliseconds: 400));
      expect(calls, isEmpty);
      watchdog.failed(opening: true);
      await tester.pump(const Duration(milliseconds: 150));
      expect(calls, [1]);
      watchdog
        ..failed(opening: true)
        ..position(333);
      await tester.pump(delay);
      expect(calls, [1]);
      watchdog
        ..failed(opening: true)
        ..stop();
      await tester.pump(errorDelay);
      expect(calls, [1]);
    },
  );
  testWidgets(
    'quicker startup errors keep the retry cap and leave live playback alone',
    (tester) async {
      const delay = Duration(milliseconds: 550);
      watchdog.start(position: 0, live: false);
      for (var i = 0; i < 3; i++) {
        watchdog.failed(opening: true);
        await tester.pump(delay);
      }
      expect(calls, [1, 2]);
      expect(exhausted, 1);
      calls.clear();
      watchdog
        ..start(position: 0, live: true)
        ..failed(opening: true);
      await tester.pump(delay);
      expect(calls, isEmpty);
      await tester.pump(errorDelay - delay);
      expect(calls, [1]);
      watchdog.stop();
    },
  );
  testWidgets('a frozen clock retries twice and then exposes manual retry', (
    tester,
  ) async {
    watchdog.start(position: 45201, live: false);
    for (var i = 0; i < 36; i++) {
      watchdog.position(45201);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(calls, [1, 2]);
    expect(exhausted, 1);
    expect(watchdog.active, isFalse);
    watchdog.failed();
    await tester.pump(deadline);
    expect(calls, [1, 2]);
  });

  testWidgets('error bursts coalesce and cancel when media is advancing', (
    tester,
  ) async {
    watchdog
      ..start(position: 0, live: false)
      ..failed();
    await tester.pump(const Duration(seconds: 1));
    watchdog
      ..failed()
      ..position(300);
    await tester.pump(const Duration(seconds: 1));
    expect(calls, isEmpty);
    watchdog
      ..failed()
      ..failed();
    await tester.pump(errorDelay);
    expect(calls, [1]);
    watchdog.stop();
  });

  testWidgets(
    'pause and opening another episode invalidate pending callbacks',
    (tester) async {
      watchdog.start(position: 1000, live: false);
      final revision = watchdog.revision;
      watchdog
        ..failed()
        ..stop();
      await tester.pump(deadline);
      expect(watchdog.revision, isNot(revision));
      expect(calls, isEmpty);
      watchdog
        ..start(position: 0, live: false)
        ..failed()
        ..start(position: 0, live: false);
      await tester.pump(errorDelay);
      expect(calls, isEmpty);
      watchdog.stop();
    },
  );

  testWidgets('live streams need buffering or an error, not a running clock', (
    tester,
  ) async {
    watchdog.start(position: 0, live: true);
    await tester.pump(deadline * 3);
    expect(calls, isEmpty);
    watchdog.buffering(true);
    await tester.pump(deadline);
    expect(calls, [1]);
    watchdog.buffering(false);
    await tester.pump(const Duration(seconds: 1));
    expect(calls, [1]);
    watchdog.failed();
    await tester.pump(errorDelay);
    expect(calls, [1, 2]);
    watchdog.stop();
  });

  testWidgets('buffering flaps cannot indefinitely postpone VOD recovery', (
    tester,
  ) async {
    watchdog.start(position: 300, live: false);
    for (var i = 0; i < deadline.inSeconds; i++) {
      watchdog.buffering(i.isEven);
      await tester.pump(const Duration(seconds: 1));
    }
    expect(calls, [1]);
    watchdog.stop();
  });

  testWidgets(
    'a live clock stuck in repeated buffering cannot postpone recovery',
    (tester) async {
      watchdog.start(position: 0, live: true);
      for (var i = 0; i < 120; i++) {
        watchdog.buffering(i.isEven);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(calls, [1]);
      watchdog.stop();
    },
  );

  testWidgets('a single short buffer is not a live stall', (tester) async {
    watchdog
      ..start(position: 0, live: true)
      ..buffering(true);
    await tester.pump(const Duration(seconds: 1));
    watchdog.buffering(false);
    await tester.pump(deadline);
    expect(calls, isEmpty);
    watchdog.stop();
  });

  testWidgets('a healthy live connection restores the retry budget', (
    tester,
  ) async {
    watchdog
      ..start(position: 0, live: true)
      ..failed();
    await tester.pump(errorDelay);
    await tester.pump(deadline);
    watchdog.failed();
    await tester.pump(errorDelay);
    expect(calls, [1, 1]);
    watchdog.stop();
  });

  testWidgets('sustained playback resets the budget, short jumps do not', (
    tester,
  ) async {
    watchdog
      ..start(position: 0, live: false)
      ..failed();
    await tester.pump(errorDelay);
    watchdog
      ..position(30000)
      ..failed();
    await tester.pump(errorDelay);
    expect(calls, [1, 2]);
    for (var i = 1; i <= 10; i++) {
      watchdog.position(30000 + 1000 * i);
      await tester.pump(const Duration(seconds: 1));
    }
    watchdog.failed();
    await tester.pump(errorDelay);
    expect(calls, [1, 2, 1]);
    watchdog.stop();
  });

  test(
    'DASH backup URLs preserve signatures, parallel audio and UTF-8 lengths',
    () {
      const video = 'https://host/video?name=片头&token=A%2BB';
      const fallback = 'https://alt/v?sign=%2b&C=1';
      const audio = 'https://host/a?label=音轨';
      final source = NetworkSource(
        videoSource: video,
        audioSource: audio,
        videoCandidates: const [video, '', fallback, fallback],
        audioCandidates: const [audio],
      );
      expect(source.videoBackups, [fallback]);
      expect(
        source.mpvInput(audioOnly: false),
        'edl://!no_chapters;%${utf8.encode(video).length}%$video;'
        '!new_stream;!no_chapters;%${utf8.encode(audio).length}%$audio',
      );
      expect(source.mpvInput(audioOnly: true, attempt: 1), audio);
      expect(source.mpvInput(audioOnly: false, attempt: 2), contains(fallback));
      expect(source.mpvInput(audioOnly: false, attempt: 2), endsWith(audio));
    },
  );

  test('single track does not manufacture an audio stream on fallback', () {
    final source = NetworkSource(
      videoSource: 'main',
      audioSource: null,
      videoCandidates: const ['main', 'next', 'last', 'other'],
      audioCandidates: const ['not-selected'],
    );
    expect(source.mpvInput(audioOnly: false), 'main');
    expect(source.mpvInput(audioOnly: true, attempt: 1), 'next');
    expect(source.mpvInput(audioOnly: false, attempt: 2), 'last');
  });
}
