import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/utils/track_routes.dart';
import 'package:PiliPlus/plugin/pl_player/utils/vod_diagnostics.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const good = TrackProbe(.range, status: 206, firstByteMs: 115);
  const bad = TrackProbe(.timeout);
  const baseVideo =
      'https://sample.mcdn.bilivideo.com:4483/v1/resource/demo?token=unlogged';
  const mirrorVideo =
      'https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/video?sign=unlogged';
  const otherVideo =
      'https://upos-sz-mirrorali.bilivideo.com/upgcxcode/video?sign=unlogged';
  const baseAudio = 'https://audio.mcdn.bilivideo.com:4483/v1/resource/audio';
  const mirrorAudio = 'https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/audio';
  const otherAudio = 'https://upos-sz-mirrorali.bilivideo.com/upgcxcode/audio';
  NetworkSource source() => NetworkSource(
    videoSource: baseVideo,
    audioSource: baseAudio,
    videoCandidates: const [baseVideo, mirrorVideo, otherVideo],
    audioCandidates: const [baseAudio, mirrorAudio, otherAudio],
  );

  test('only accept first-byte partial content for a matching range', () {
    expect(
      TrackProbe.classify(206, 'bytes 0-1023/9827315', true),
      ProbeState.range,
    );
    expect(
      TrackProbe.classify(206, 'bytes 100-200/9827315', true),
      ProbeState.invalidRange,
    );
    expect(TrackProbe.classify(206, null, true), ProbeState.invalidRange);
    expect(
      TrackProbe.classify(206, 'bytes 0-1023/12400', false),
      ProbeState.empty,
    );
    expect(TrackProbe.classify(200, null, true), ProbeState.whole);
    expect(TrackProbe.classify(403, null, true), ProbeState.http);
    expect(TrackProbe.classify(302, null, true), ProbeState.redirect);
  });
  test('validation reads only apply to expected media hosts', () async {
    expect(TrackProbe.canCheck(Uri.parse(baseVideo)), isTrue);
    expect(TrackProbe.canCheck(Uri.parse(mirrorVideo)), isTrue);
    for (final item in [
      'file:///storage/video',
      'edl://!no_chapters;',
      'http://127.0.0.1/v',
      'https://bad.bilivideo.com.evil.invalid/',
      'https://user@a.bilivideo.com/v',
    ]) {
      expect(TrackProbe.canCheck(Uri.parse(item)), isFalse);
    }
    final closed = MediaProbe()..close();
    expect((await closed(baseVideo)).state, ProbeState.skipped);
  });
  test('known mirror is preferred when the raw backups are MCDN peers', () {
    final raw = VideoUtils.recoveryUrls([
      baseVideo,
      baseVideo.replaceFirst('sample', 'peer'),
      mirrorVideo,
    ]);
    expect(raw.first, mirrorVideo);
    final onlyPeer = VideoUtils.recoveryUrls([baseVideo]);
    expect(Uri.parse(onlyPeer.first).host, 'proxy-tf-all-ws.bilivideo.com');
    expect(Uri.parse(onlyPeer.first).queryParameters['url'], baseVideo);
    const international =
        'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/file?hdnts=s%2Bt';
    expect(VideoUtils.recoveryUrls([international]).first, international);
  });
  test('audio-only failure does not discard a healthy video', () async {
    final routes = source().routes()
      ..prepare((u) async => u == baseAudio ? bad : good, audioOnly: false);
    final r = await routes.next(1, audioOnly: false);
    expect(r, (video: baseVideo, audio: mirrorAudio));
  });
  test('video-only failure keeps audio and skips timed-out backup', () async {
    final original = source();
    final routes = original.routes()
      ..prepare(
        (u) async => u == baseVideo || u == mirrorVideo ? bad : good,
        audioOnly: false,
      );
    final r = await routes.next(1, audioOnly: false);
    expect(r, (video: otherVideo, audio: baseAudio));
    final edl = original.mpvInput(audioOnly: false, route: r);
    expect(edl, contains(otherVideo));
    expect(edl, contains(baseAudio));
    expect(edl, isNot(contains(baseVideo)));
  });
  test(
    'two failing streams find a working cross-pair without changing codecs',
    () async {
      final routes = source().routes()
        ..prepare(
          (u) async => u == mirrorVideo || u == otherAudio ? good : bad,
          audioOnly: false,
        );
      expect(await routes.next(1, audioOnly: false), (
        video: mirrorVideo,
        audio: otherAudio,
      ));
    },
  );
  test(
    'mpv failure wins over ambiguous validation; one batch per attempt',
    () async {
      final routes = source().routes()..reject(baseAudio);
      final urls = <String>[];
      for (int i = 0; i < 4; i++) {
        routes.prepare((url) async {
          urls.add(url);
          return good;
        }, audioOnly: false);
      }
      final selected = await routes.next(1, audioOnly: false);
      expect(urls, hasLength(5));
      expect(urls, isNot(contains(baseAudio)));
      expect(selected.video, baseVideo);
      expect(selected.audio, mirrorAudio);
    },
  );
  test(
    'no extra video checks for audio mode and no signed URL in labels',
    () async {
      final routes = source().routes();
      final urls = <String>[];
      routes.prepare((u) async {
        urls.add(u);
        return bad;
      }, audioOnly: true);
      final result = await routes.next(1, audioOnly: true);
      expect(result.video, baseVideo);
      expect(urls, containsAll([baseAudio, mirrorAudio, otherAudio]));
      expect(urls.length, 3);
      expect(VodLabels.provider(baseVideo), 'mcdn');
      expect(VodLabels.provider(mirrorVideo), 'mirror');
      expect(VodLabels.provider('https://bad.invalid/?s=unlogged'), 'other');
      expect(VodLabels.problem('Failed to open $baseVideo'), 'open');
      expect(VodLabels.problem('HTTP error 403 Forbidden $baseVideo'), 'http');
      expect(VodLabels.status('HTTP error 403 Forbidden $baseVideo'), 403);
      expect(
        VodLabels.problem('ffmpeg: Connection timed out $baseVideo'),
        'timeout',
      );
      expect(VodLabels.codec('av01.0.08M.08.0.110.01.01.01.0'), 'av1');
      expect(VodLabels.decoder('mediacodec-copy'), 'mediacodec_copy');
      expect(VodLabels.decoder('no'), 'software');
    },
  );
  test(
    'no probe result leaves distinct retry candidates and no late mutation',
    () async {
      final routes = source().routes();
      expect(await routes.next(1, audioOnly: false), (
        video: mirrorVideo,
        audio: mirrorAudio,
      ));
      expect(await routes.next(2, audioOnly: false), (
        video: otherVideo,
        audio: otherAudio,
      ));
      final held = Completer<TrackProbe>();
      routes.prepare((_) => held.future, audioOnly: false);
      final pending = routes.next(1, audioOnly: false);
      routes.close();
      held.complete(good);
      expect(await pending, routes.initial);
      expect(routes.current, (video: otherVideo, audio: otherAudio));
    },
  );
  test(
    'unknown audio after first-track failure prefers a verified mirror',
    () async {
      final routes = source().routes()
        ..reject(baseVideo)
        ..prepare((url) async {
          if (url == mirrorVideo || url == mirrorAudio) return good;
          return const TrackProbe(.skipped);
        }, audioOnly: false);
      expect(await routes.next(1, audioOnly: false), (
        video: mirrorVideo,
        audio: mirrorAudio,
      ));
    },
  );
  test(
    'one failed and one unprobed track keeps its only non-failing route',
    () async {
      final routes = source().routes()
        ..reject(baseAudio)
        ..prepare(
          (url) async => url == baseVideo
              ? const TrackProbe(.skipped)
              : url == mirrorAudio
              ? good
              : bad,
          audioOnly: false,
        );
      expect(await routes.next(1, audioOnly: false), (
        video: baseVideo,
        audio: mirrorAudio,
      ));
    },
  );
  test(
    'validate only approved edge paths, reject incorrect content ranges',
    () {
      const url = 'https://a.edge.mountaintoys.cn:4483/clip';
      expect(TrackProbe.canCheck(Uri.parse(url)), isTrue);
      expect(VodLabels.provider(url), 'mountaintoys');
      for (final other in [
        'https://a.edge.mountaintoys.cn:443/clip',
        'https://a.mountaintoys.cn:4483/clip',
        'https://a.edge.mountaintoys.cn.invalid:4483/clip',
      ]) {
        expect(TrackProbe.canCheck(Uri.parse(other)), isFalse);
      }
      for (final range in [
        'bytes 0-33/33',
        'bytes 0-2443/4555',
        'bytes 1-8/1024',
      ]) {
        expect(TrackProbe.classify(206, range, true), ProbeState.invalidRange);
      }
      expect(
        TrackProbe.classify(206, 'bytes 0-1023/*', true),
        ProbeState.range,
      );
    },
  );
  test(
    'classify actual errors without leaking URL query text or guessing a track',
    () {
      final pair = source().routes().current;
      expect(
        TrackRoutes.failedTrack('Failed to open $baseVideo', pair),
        'video',
      );
      expect(
        TrackRoutes.failedTrack('Failed to open $baseAudio', pair),
        'audio',
      );
      expect(
        TrackRoutes.failedTrack('Failed to open $baseVideo $baseAudio', pair),
        isNull,
      );
      expect(
        VodLabels.problem('Failed to open $baseVideo&timeout=8&ssl=true'),
        'open',
      );
      expect(VodLabels.problem('HTTP/1.1 206 Partial Content'), 'other');
      expect(
        VodLabels.unrelated(
          'Failed to open https://x.test/captions.vtt?key=1',
          pair,
        ),
        isTrue,
      );
      expect(VodLabels.unrelated('Failed to open $baseAudio', pair), isFalse);
      expect(
        VodLabels.unrelated('Failed to open edl://$baseAudio', pair),
        isFalse,
      );
      expect(VodLabels.policy('auto-safe'), 'auto_safe');
      expect(VodLabels.policy('mediacodec,auto-safe'), 'mc_auto_safe');
      expect(VodLabels.policy('not-a-credential'), 'custom');
    },
  );
  test('a reachable redirect outranks an unverified 4483 peer', () async {
    final routes = source().routes()
      ..reject(baseVideo)
      ..prepare((url) async {
        if (url == mirrorVideo) return const TrackProbe(.redirect, status: 302);
        if (url == mirrorAudio) return good;
        return const TrackProbe(.skipped);
      }, audioOnly: false);
    expect(await routes.next(1, audioOnly: false), (
      video: mirrorVideo,
      audio: mirrorAudio,
    ));
  });
  test('only approved HTTPS redirects can initiate another range request', () {
    final u = Uri.parse(mirrorVideo);
    expect(TrackProbe.redirectTarget(u, 302, '/new', 0), u.resolve('/new'));
    expect(
      TrackProbe.redirectTarget(u, 307, otherVideo, 1),
      Uri.parse(otherVideo),
    );
    for (final location in [
      'https://127.0.0.1/test',
      'https://unrelated.invalid/video',
      'http://a.bilivideo.com/clip',
      'https://a.bilivideo.com:9999/clip',
      'https://user@a.bilivideo.com/clip',
      mirrorVideo,
    ]) {
      expect(TrackProbe.redirectTarget(u, 302, location, 0), isNull);
    }
    expect(TrackProbe.redirectTarget(u, 302, otherVideo, 2), isNull);
    expect(TrackProbe.redirectTarget(u, 404, otherVideo, 0), isNull);
  });
  test('manual redirect reissues Range, does not forward cookies and stays bounded', () async {
    final http = _FakeClient([
      _Reply(302, {'location': otherVideo, 'set-cookie': 'secret'}),
      _Reply(206, {'content-range': 'bytes 0-951/952'}),
    ]);
    final result = await HttpOverrides.runZoned(
      () => MediaProbe()(mirrorVideo),
      createHttpClient: (_) => http,
    );
    expect(result.state, ProbeState.range);
    expect(result.lastByte, 951);
    expect(result.redirectStatus, 302);
    expect(result.redirects, 1);
    expect(result.status, 206);
    expect(result.firstByteMs, greaterThanOrEqualTo(result.headersMs));
    expect(http.targets, [mirrorVideo, otherVideo]);
    expect(http.closed, isTrue);
    for (final request in http.requests) {
      expect(request.headers.value('range'), 'bytes=0-1023');
      expect(request.headers.value('cookie'), isNull);
      expect(request.followRedirects, isFalse);
    }
  });
  test('redirect loops are not followed, and failed validation does not consume the body', () async {
    final http = _FakeClient([
      _Reply(301, {'location': otherVideo}),
      _Reply(302, {'location': mirrorVideo}),
    ]);
    final result = await HttpOverrides.runZoned(
      () => MediaProbe()(mirrorVideo),
      createHttpClient: (_) => http,
    );
    expect(result.state, ProbeState.redirect);
    expect(http.requests, hasLength(2));
    expect(http.closed, isTrue);
  });

  testWidgets(
    'a ready alternate pair releases the wait without waiting for a dead peer',
    (tester) async {
      final hanging = Completer<TrackProbe>();
      final routes = source().routes()
        ..reject(baseAudio)
        ..prepare(
          (url) => url == baseVideo || url == mirrorAudio
              ? Future.value(good)
              : hanging.future,
          audioOnly: false,
        );
      StreamPair? result;
      unawaited(
        routes.next(1, audioOnly: false).then((value) => result = value),
      );
      await tester.pump();
      expect(result, (video: baseVideo, audio: mirrorAudio));
      hanging.complete(bad);
      await tester.pump();
      expect(routes.current, result);
      routes.close();
    },
  );
  testWidgets(
    'a 302 alone cannot release the wait, a measured redirect target can',
    (tester) async {
      final peer = Completer<TrackProbe>();
      final routes = source().routes()
        ..reject(baseVideo)
        ..prepare(
          (url) => url == baseAudio
              ? Future.value(good)
              : url == mirrorVideo
              ? Future.value(const TrackProbe(.redirect, status: 302))
              : peer.future,
          audioOnly: false,
        );
      StreamPair? result;
      unawaited(
        routes.next(1, audioOnly: false).then((value) => result = value),
      );
      await tester.pump();
      expect(result, isNull);
      peer.complete(good);
      await tester.pump();
      expect(result, (video: otherVideo, audio: baseAudio));
      routes.close();
    },
  );
  test(
    'recovered stream cancels validation and allows a fresh batch',
    () async {
      final held = Completer<TrackProbe>();
      final routes = source().routes()
        ..reject(baseAudio)
        ..prepare((_) => held.future, audioOnly: false);
      final old = routes.next(1, audioOnly: false);
      routes.recovered();
      expect(await old, routes.initial);
      held.complete(bad);
      routes.prepare(
        (url) async => url == baseVideo ? bad : good,
        audioOnly: false,
      );
      expect(await routes.next(1, audioOnly: false), (
        video: mirrorVideo,
        audio: baseAudio,
      ));
      routes.close();
    },
  );
  test('single-track and progressive inputs stay playable', () async {
    final item = NetworkSource(
      videoSource: baseVideo,
      audioSource: null,
      videoCandidates: [otherVideo],
    );
    final route = await item.routes().next(1, audioOnly: false);
    expect(item.mpvInput(audioOnly: false, route: route), otherVideo);
    expect(item.mpvInput(audioOnly: true, route: route), otherVideo);
    final edl = progressivePlaylist([
      (url: baseVideo, durationMs: 100),
      (url: mirrorVideo, durationMs: 200),
    ]);
    expect(
      await MediaProbe()(edl),
      isA<TrackProbe>().having((r) => r.ready, 'ready', false),
    );
  });
  test(
    'UPOS failure retries only that track on 443 without altering the query',
    () async {
      const v =
          'https://upos-v.bilivideo.com:4483/upgcxcode/one?token=A%2Bb+C%3d';
      const a = 'https://upos-a.bilivideo.com:4483/upgcxcode/two?token=X';
      const alt = 'https://upos-b.bilivideo.com:4483/upgcxcode/one?token=Y';
      final stream = NetworkSource(
        videoSource: v,
        audioSource: a,
        videoCandidates: [v, alt, alt],
      );
      expect(stream.videoBackups, [
        'https://upos-v.bilivideo.com/upgcxcode/one?token=A%2Bb+C%3d',
        'https://upos-b.bilivideo.com/upgcxcode/one?token=Y',
      ]);
      final routes = stream.routes();
      expect(
        TrackRoutes.failedTrack(
          'tcp://upos-v.bilivideo.com:4483?timeout=0',
          routes.current,
        ),
        'video',
      );
      expect(
        TrackRoutes.failedTrack(
          'tcp://upos-a.bilivideo.com:4483',
          routes.current,
        ),
        'audio',
      );
      expect(
        TrackRoutes.failedTrack('tcp://upos-v.bilivideo.com:4483', (
          video: v,
          audio: v,
        )),
        isNull,
      );
      routes
        ..reject(v)
        ..prepare((url) async => good, audioOnly: false);
      final pair = await routes.next(1, audioOnly: false);
      expect(pair.audio, a);
      expect(pair.video, stream.videoBackups.first);
      routes.close();
      for (final url in [
        baseVideo,
        'https://upos-a.bilivideo.com.invalid:4483/upgcxcode/one',
        'https://upos-a.bilivideo.com:4483/other/one',
      ]) {
        expect(
          NetworkSource(videoSource: url, audioSource: null).videoBackups,
          isEmpty,
        );
      }
    },
  );
}

class _Headers implements HttpHeaders {
  _Headers([Map<String, String>? fields]) : data = fields ?? {};
  final Map<String, String> data;
  @override
  ContentType? contentType;
  @override
  String? value(String name) => data[name.toLowerCase()];
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    data[name.toLowerCase()] = value.toString();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Reply extends Stream<List<int>> implements HttpClientResponse {
  _Reply(this.statusCode, Map<String, String> values)
    : headers = _Headers(values);
  @override
  final int statusCode;
  @override
  final HttpHeaders headers;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value([1, 2]).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.result);
  final HttpClientResponse result;
  @override
  final HttpHeaders headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  bool persistentConnection = true;
  @override
  Future<HttpClientResponse> close() async => result;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeClient implements HttpClient {
  _FakeClient(this.responses);
  final List<_Reply> responses;
  final targets = <String>[];
  final requests = <_Request>[];
  bool closed = false;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    targets.add(url.toString());
    final request = _Request(responses.removeAt(0));
    requests.add(request);
    return request;
  }

  @override
  void close({bool force = false}) => closed = true;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
