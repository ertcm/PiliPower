import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';

enum ProbeState {
  range,
  whole,
  redirect,
  http,
  invalidRange,
  empty,
  timeout,
  tls,
  socket,
  skipped,
  unavailable,
}

class TrackProbe {
  const TrackProbe(
    this.state, {
    this.status = 0,
    this.headersMs = -1,
    this.firstByteMs = -1,
    this.redirectStatus = 0,
    this.redirects = 0,
    this.lastByte = -1,
  });

  final ProbeState state;
  final int status;
  final int headersMs;
  final int firstByteMs;
  final int redirectStatus;
  final int redirects;
  final int lastByte;
  bool get ready => state == .range || state == .whole;

  static const redirectCodes = {301, 302, 303, 307, 308};

  static Uri? redirectTarget(
    Uri origin,
    int status,
    String? location,
    int hops,
  ) {
    if (!redirectCodes.contains(status) ||
        location == null ||
        location.isEmpty ||
        hops >= 2) {
      return null;
    }
    try {
      final target = origin.resolve(location);
      if (target == origin ||
          target.scheme != 'https' ||
          target.hasFragment ||
          !const {443, 8082, 4483}.contains(target.port) ||
          !canCheck(target)) {
        return null;
      }
      return target;
    } on FormatException {
      return null;
    }
  }

  static ProbeState classify(int status, String? range, bool hasBody) {
    if (redirectCodes.contains(status)) return .redirect;
    if (status != 200 && status != 206) return .http;
    if (!hasBody) return .empty;
    if (status == 200) return .whole;
    final match = RegExp(
      r'^bytes\s+0-(\d+)/([1-9]\d*|\*)$',
      caseSensitive: false,
    ).firstMatch(range?.trim() ?? '');
    if (match == null) return .invalidRange;
    final last = int.tryParse(match[1]!);
    final size = int.tryParse(match[2]!);
    if (last == null ||
        last > 1023 ||
        (match[2] != '*' && (size == null || last >= size))) {
      return .invalidRange;
    }
    return .range;
  }

  // Only measure the active media URLs and approved HTTPS redirect hosts.
  // Never turn an arbitrary query parameter into a probe target.
  static String? edgeProvider(Uri uri) {
    if (uri.port != 4483 || uri.scheme != 'https') return null;
    if (uri.host.endsWith('.edge.mountaintoys.cn')) return 'mountaintoys';
    if (uri.host.endsWith('.szbdyd.com')) return 'szbdyd';
    return null;
  }

  static bool canCheck(Uri uri) {
    if (uri.userInfo.isNotEmpty ||
        !uri.hasAuthority ||
        (uri.scheme != 'https' && uri.scheme != 'http')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return host.endsWith('.bilivideo.com') ||
        host.endsWith('.bilivideo.cn') ||
        host.endsWith('.bilivideo.net') ||
        host.endsWith('.akamaized.net') ||
        host.endsWith('.bilibili.com') ||
        host.endsWith('.biliapi.net') ||
        edgeProvider(uri) != null;
  }
}

/// The validation GET is separate from mpv. No Bilibili session headers, no
/// transparent redirects, no body retention. Cancel the socket after one chunk
/// even if the server ignores Range. This never gates a normal first open.
class MediaProbe {
  final _clients = <HttpClient>{};
  bool _closed = false;

  Future<TrackProbe> call(
    String address, {
    Duration budget = const Duration(milliseconds: 1750),
  }) async {
    final uri = Uri.tryParse(address);
    if (_closed || uri == null || !TrackProbe.canCheck(uri)) {
      return const TrackProbe(.skipped);
    }
    final http = HttpClient()
      ..userAgent = BrowserUa.pc
      ..connectionTimeout = budget
      ..autoUncompress = false;
    _clients.add(http);
    final clock = Stopwatch()..start();
    var headers = -1;
    var status = 0;
    var firstRedirect = 0;
    var hops = 0;
    var lastByte = -1;
    TrackProbe done(ProbeState state, {int first = -1}) => TrackProbe(
      state,
      status: status,
      headersMs: headers,
      firstByteMs: first,
      redirectStatus: firstRedirect,
      redirects: hops,
      lastByte: lastByte,
    );
    Future<TrackProbe> read() async {
      var target = uri;
      final visited = <Uri>{target};
      while (!_closed && clock.elapsed < budget) {
        final request = await http.getUrl(target);
        request
          ..followRedirects = false
          ..persistentConnection = false;
        request.headers
          ..set(HttpHeaders.rangeHeader, 'bytes=0-1023')
          ..set(HttpHeaders.refererHeader, HttpString.baseUrl)
          ..set(HttpHeaders.acceptEncodingHeader, 'identity');
        final response = await request.close();
        headers = clock.elapsedMilliseconds;
        status = response.statusCode;
        if (TrackProbe.redirectCodes.contains(status)) {
          // A mirror may redirect before serving the first bytes. mpv follows
          // it too. Bound the entire chain by the same per-probe time budget.
          if (hops == 0) firstRedirect = status;
          final next = TrackProbe.redirectTarget(
            target,
            status,
            response.headers.value(HttpHeaders.locationHeader),
            hops,
          );
          if (next == null || !visited.add(next)) return done(.redirect);
          await response.listen(null).cancel();
          target = next;
          hops++;
          status = 0;
          headers = -1;
          continue;
        }
        if (status != 200 && status != 206) return done(.http);
        final type = response.headers.contentType?.mimeType;
        if (type == 'text/html' || type == 'application/json') {
          return done(.invalidRange);
        }
        final range = response.headers.value(HttpHeaders.contentRangeHeader);
        await for (final chunk in response) {
          if (chunk.isEmpty) continue;
          final state = TrackProbe.classify(status, range, true);
          if (state == .range) {
            final end = range!.split('/').first.split('-').last;
            lastByte = int.tryParse(end) ?? -1;
          }
          return done(state, first: clock.elapsedMilliseconds);
        }
        return done(.empty);
      }
      return done(_closed ? .skipped : .timeout);
    }

    try {
      return await read().timeout(budget);
    } on TimeoutException {
      return done(.timeout);
    } on TlsException {
      return done(.tls);
    } on SocketException {
      return done(.socket);
    } catch (_) {
      return done(.unavailable);
    } finally {
      _clients.remove(http);
      http.close(force: true);
    }
  }

  void close() {
    _closed = true;
    for (final http in _clients) {
      http.close(force: true);
    }
    _clients.clear();
  }
}

typedef StreamPair = ({String video, String? audio});
typedef TrackCheck = Future<TrackProbe> Function(String url);

/// Choose the two tracks independently. A successful packet read does not
/// prove decoding works; when both succeed but mpv failed, rotate both.
class TrackRoutes {
  TrackRoutes({
    required this.initial,
    required this.videoBackups,
    required this.audioBackups,
  }) : current = initial;
  final StreamPair initial;
  final List<String> videoBackups;
  final List<String> audioBackups;
  StreamPair current;
  final _tried = <StreamPair>{};
  final _reports = <String, TrackProbe>{};
  final _rejected = <String>{};
  Completer<void>? _pending;
  bool _closed = false;
  int _epoch = 0;

  static String? failedTrack(String message, StreamPair current) {
    final audio = current.audio;
    final videoError =
        current.video.isNotEmpty && message.contains(current.video);
    final audioError =
        audio != null && audio.isNotEmpty && message.contains(audio);
    if (videoError || audioError) {
      if (videoError == audioError) return null;
      return videoError ? 'video' : 'audio';
    }
    // FFmpeg sometimes only supplies a tcp endpoint. Avoid guessing if
    // both streams use that endpoint, or multiple endpoints are reported.
    final endpoints = RegExp(r'tcp://([A-Za-z0-9.-]+:[0-9]+)(?=[/?\s]|$)')
        .allMatches(message)
        .map((m) => m[1]!.toLowerCase())
        .toSet();
    if (endpoints.length != 1) return null;
    bool matches(String? url) {
      final uri = url == null ? null : Uri.tryParse(url);
      return uri != null && endpoints.contains('${uri.host}:${uri.port}');
    }

    final videoMatches = matches(current.video);
    if (videoMatches == matches(audio)) return null;
    return videoMatches ? 'video' : 'audio';
  }

  void reject(String? url) {
    if (url != null && url.isNotEmpty) _rejected.add(url);
  }

  void _finishBatch() {
    _epoch++;
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.complete();
    _pending = null;
  }

  void recovered() {
    _finishBatch();
    _reports.clear();
    _rejected.remove(current.video);
    _rejected.remove(current.audio);
  }

  void close() {
    _closed = true;
    recovered();
    _rejected.clear();
    _tried.clear();
  }

  bool _canResume(bool audioOnly) {
    // Do not give up on a slow mirror unless at least one *different* pair
    // has produced media bytes. A 302 alone is not sufficient evidence.
    final audio = current.audio;
    bool ready(String url) =>
        !_rejected.contains(url) && _reports[url]?.ready == true;
    final Iterable<String> videos = audioOnly && audio != null
        ? [current.video]
        : <String>{current.video, ...videoBackups}.where(ready);
    final Iterable<String?> audios = audio == null
        ? <String?>[null]
        : <String>{audio, ...audioBackups}.where(ready);
    for (final v in videos) {
      for (final a in audios) {
        final pair = (video: v, audio: a);
        if (pair != current && !_tried.contains(pair)) return true;
      }
    }
    return false;
  }

  /// Overlap the short validation reads with the existing failure backoff.
  /// Only this source's candidates are eligible. A successful current track
  /// can be retained even when its matching backup is unreachable.
  void prepare(TrackCheck probe, {required bool audioOnly}) {
    if (_closed || _pending != null) return;
    final epoch = _epoch;
    final urls = <String>{
      if (!audioOnly || current.audio == null) ...[
        current.video,
        ...videoBackups,
      ],
      if (current.audio case final audio?) ...[audio, ...audioBackups],
    }..removeWhere((u) => u.isEmpty || _rejected.contains(u));
    final gate = _pending = Completer<void>();
    var remaining = urls.length;
    if (remaining == 0) gate.complete();
    Future<void> measure(String url) async {
      try {
        final result = await probe(url);
        if (epoch == _epoch && !_closed) _reports[url] = result;
      } catch (_) {
        // Keep the normal alternate order for unsupported transports.
      } finally {
        remaining--;
        if (!gate.isCompleted && (remaining == 0 || _canResume(audioOnly))) {
          gate.complete();
        }
      }
    }

    for (final url in urls) {
      unawaited(measure(url));
    }
  }

  Future<StreamPair> next(int attempt, {required bool audioOnly}) async {
    final epoch = _epoch;
    final pending = _pending;
    if (pending != null) {
      try {
        await pending.future.timeout(const Duration(milliseconds: 650));
      } on TimeoutException {
        // Give the player a chance even if validation itself has stalled.
      }
    }
    if (_closed) return initial;
    if (epoch != _epoch) return current;
    _finishBatch();
    if (attempt == 0) return initial;
    _tried.add(current);
    bool bad(String url) {
      if (_rejected.contains(url)) return true;
      final report = _reports[url];
      return report != null &&
          !report.ready &&
          report.state != .redirect &&
          report.state != .skipped &&
          report.state != .unavailable;
    }

    final audio = current.audio;
    final videoNeeded = !audioOnly || audio == null;
    final badVideo = videoNeeded && bad(current.video);
    final badAudio = audio != null && bad(audio);
    // A failure in the first EDL stream can prevent mpv from even opening
    // the other stream. Only preserve the latter if it actually yielded data,
    // or there isn't a single verified alternative for that track.
    bool usable(String url, List<String> backups) =>
        !bad(url) &&
        (_reports[url]?.ready == true ||
            !backups.any(
              (item) => !bad(item) && _reports[item]?.ready == true,
            ));
    final keepVideo =
        badAudio &&
        videoNeeded &&
        usable(current.video, [initial.video, ...videoBackups]);
    final keepAudio =
        badVideo &&
        audio != null &&
        usable(audio, [initial.audio!, ...audioBackups]);

    List<String> rank(
      String base,
      String selected,
      List<String> backups,
      bool keep,
    ) {
      final all = <String>{base, ...backups}.toList();
      final desired = backups.elementAtOrNull(attempt - 1);
      int score(String url) {
        if (_rejected.contains(url)) return 900;
        if (keep && url == selected && !bad(url)) return -100;
        return (bad(url)
                ? 200
                : _reports[url]?.ready == true
                ? 0
                : _reports[url]?.state == .redirect
                ? 15
                : Uri.tryParse(url)?.port == 443
                ? 30
                : 40) +
            (url == selected ? 60 : 0) +
            (url == desired ? 0 : 1);
      }

      all.sort((a, b) => score(a).compareTo(score(b)));
      return all;
    }

    final videos = videoNeeded
        ? rank(
            initial.video,
            current.video,
            videoBackups,
            keepVideo,
          )
        : [current.video];
    final audios = audio == null
        ? <String?>[null]
        : rank(initial.audio!, audio, audioBackups, keepAudio);
    final best = (video: videos.first, audio: audios.first);
    StreamPair chosen = best;
    if (_tried.contains(best)) {
      // Prefer a distinct working combination but never replace a good track
      // with one which just failed a range request.
      for (final v in videos) {
        if (v != best.video && (bad(v) || keepVideo)) continue;
        for (final a in audios) {
          if (a != best.audio && a != null && (bad(a) || keepAudio)) {
            continue;
          }
          final candidate = (video: v, audio: a);
          if (!_tried.contains(candidate)) {
            chosen = candidate;
            break;
          }
        }
        if (chosen != best) break;
      }
    }
    current = chosen;
    _reports.clear();
    return current;
  }
}
