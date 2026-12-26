import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:PiliPlus/plugin/pl_player/utils/track_routes.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;
import 'package:media_kit/media_kit.dart' show NativePlayer;

/// Only a closed set of labels and integer measurements may cross the logging
/// channel. Never propagate a native error message, playlist or request URI.
abstract final class VodLabels {
  static String provider(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return 'other';
    final edge = TrackProbe.edgeProvider(uri);
    if (edge != null) return edge;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return 'other';
    if (InternetAddress.tryParse(host) != null) return 'ip';
    if (host.endsWith('.akamaized.net')) return 'akamai';
    if (!host.endsWith('.bilivideo.com') &&
        !host.endsWith('.bilivideo.cn') &&
        !host.endsWith('.bilivideo.net')) {
      return 'other';
    }
    if (host.contains('.mcdn.')) return 'mcdn';
    if (host.contains('mirror')) return 'mirror';
    if (host.startsWith('upos-')) return 'upos';
    return 'bilivideo';
  }

  static String codec(String? value) {
    final v = value?.toLowerCase() ?? '';
    if (v.startsWith('av01') || v.startsWith('av1')) return 'av1';
    if (v.startsWith('avc') || v.startsWith('h264')) return 'avc';
    if (v.startsWith('hev') || v.startsWith('hvc') || v.startsWith('h265')) {
      return 'hevc';
    }
    if (v.startsWith('mp4a') || v.startsWith('aac')) return 'aac';
    if (v.startsWith('mp3')) return 'mp3';
    if (v.startsWith('flac')) return 'flac';
    if (v.startsWith('eac3')) return 'eac3';
    return v.isEmpty ? 'none' : 'other';
  }

  static String policy(String? hwdec) => switch (hwdec) {
    null || '' || 'no' => 'software',
    'mediacodec,auto-safe' => 'mc_auto_safe',
    'auto-safe' => 'auto_safe',
    'mediacodec' => 'mediacodec',
    'mediacodec-copy' => 'mediacodec_copy',
    'auto' => 'auto',
    'auto-copy' => 'auto_copy',
    _ => 'custom',
  };

  static String decoder(String v) {
    if (v.isEmpty) return 'unknown';
    if (v == 'no') return 'software';
    if (v.contains('mediacodec')) {
      return v.contains('copy') ? 'mediacodec_copy' : 'mediacodec';
    }
    return 'hardware';
  }

  static final _url = RegExp(r'(?:https?|edl)://\S+', caseSensitive: false);
  static bool unrelated(String message, StreamPair pair) {
    if (message.contains('edl://')) return false;
    if (message.toLowerCase().contains('subtitle')) return true;
    // Some FFmpeg errors omit the signed query, so compare only URI paths.
    if (!_url.hasMatch(message)) return false;
    for (final address in [pair.video, if (pair.audio != null) pair.audio!]) {
      final path = address.split('?').first;
      if (path.isNotEmpty && message.contains(path)) return false;
    }
    // Do not discard generic failures that only include a hostname.
    return RegExp(
      r'https?://[^/\s]+/[^\s?]+\.(?:vtt|srt|ass|ssa|json)\b',
      caseSensitive: false,
    ).hasMatch(message);
  }

  static final _http = RegExp(
    r'\b(?:HTTP(?:/\d(?:\.\d)?)?(?: error)?|Server returned)\s+([1-5]\d\d)\b',
    caseSensitive: false,
  );
  static int status(String message) =>
      int.tryParse(_http.firstMatch(message)?.group(1) ?? '') ?? 0;
  static final _videoDecoderError = RegExp(
    r"^Failed to initialize a decoder for codec '(av1|h264|hevc)'\.?$",
  );

  static bool videoDecoderFailed(String message, String? sourceCodec) {
    final failed = _videoDecoderError.firstMatch(message)?.group(1);
    if (failed == null) return false;
    final selected = codec(sourceCodec);
    return selected == 'none' || selected == codec(failed);
  }

  static String problem(String message) {
    // URLs can contain "timeout", "tls", etc. in CDN query parameters.
    final v = message.replaceAll(_url, ' ').toLowerCase();
    if (status(v) >= 400) return 'http';
    if (v.contains('timeout') || v.contains('timed out')) return 'timeout';
    if (v.contains('tls') ||
        v.contains('certificate') ||
        v.contains('ssl error')) {
      return 'tls';
    }
    if (v.contains('resolve') || v.contains('getaddrinfo')) return 'dns';
    if (v.contains('connection refused') ||
        v.contains('connection reset') ||
        v.contains('ffurl_read')) {
      return 'socket';
    }
    if (v.contains('could not open codec') ||
        v.contains('decoder failed') ||
        v.contains('failed to initialize decoder') ||
        v.contains('failed to initialize a decoder')) {
      return 'decoder';
    }
    if (v.contains('failed to open') ||
        v.contains('can not open external file') ||
        v.contains('error opening')) {
      return 'open';
    }
    if (v.contains('invalid data found')) return 'invalid';
    return 'other';
  }
}

class VodDiagnostics {
  static const enabled = bool.fromEnvironment('power.trace');
  static const _channel = MethodChannel('pilipower/danmaku');
  static int _next = 0;
  final _clock = Stopwatch();
  final _probe = MediaProbe();
  final _run = ++_next;
  int _step = 0;
  bool _closed = false;
  bool _firstFrame = false;
  int? _stamp;
  StreamPair? _pair;
  int get step => _step;
  bool _firstProgress = false;
  int _errors = 0;
  int _snapshots = 0;
  Timer? _timer;
  Pointer<mpv.mpv_handle> _client = nullptr;

  void _write(String event, [Map<String, Object> fields = const {}]) {
    if (!enabled || _closed) return;
    _channel.invokeMethod<void>('vod', {
      'run': _run,
      'step': _step,
      'ms': _clock.elapsedMilliseconds,
      'event': event,
      ...fields,
    }).ignore();
  }

  void open(
    NativePlayer player,
    NetworkSource source,
    StreamPair pair, {
    required bool audioOnly,
    required int attempt,
    required bool renewed,
    required String? hwdec,
  }) {
    if (!enabled || _closed || !Platform.isAndroid) return;
    _release();
    _step++;
    _clock
      ..reset()
      ..start();
    _errors = _snapshots = 0;
    _firstFrame = _firstProgress = false;
    _pair = pair;
    _stamp = null;
    _write('open', {
      'attempt': attempt,
      'renewed': renewed,
      'policy': VodLabels.policy(hwdec),
      'codec': VodLabels.codec(source.codec),
      'qn': source.quality ?? 0,
      'audioId': source.audioId ?? 0,
      'videoBackups': source.videoBackups.length,
      'audioBackups': source.audioBackups.length,
      'audioOnly': audioOnly,
    });
    _observe(player);
    if (!audioOnly || pair.audio == null) {
      unawaited(_measure(pair.video, false, source, _step));
    }
    if (pair.audio case final a?) unawaited(_measure(a, true, source, _step));
  }

  Future<void> _measure(
    String url,
    bool audio,
    NetworkSource source,
    int step,
  ) async {
    try {
      final result = await _probe(
        url,
        budget: const Duration(milliseconds: 5400),
      );
      if (_step == step) packet(url, audio, source, result, validation: false);
    } catch (_) {
      /* No diagnostics failure may interrupt playback. */
    }
  }

  void packet(
    String url,
    bool audio,
    NetworkSource source,
    TrackProbe probe, {
    required bool validation,
  }) {
    final backups = audio ? source.audioBackups : source.videoBackups;
    _write(validation ? 'candidate' : 'rangeProbe', {
      'track': audio ? 'audio' : 'video',
      'index': backups.indexOf(url) + 1,
      'server': VodLabels.provider(url),
      'port': Uri.tryParse(url)?.port ?? 0,
      'result': probe.state.name,
      'status': probe.status,
      'headersMs': probe.headersMs,
      'firstByteMs': probe.firstByteMs,
      if (probe.lastByte >= 0) 'rangeEnd': probe.lastByte,
      if (probe.redirectStatus > 0) ...{
        'redirectStatus': probe.redirectStatus,
        'redirects': probe.redirects,
      },
    });
  }

  void error(String event, {bool log = false}) {
    final problem = VodLabels.problem(event);
    if (log && problem == 'other') return;
    if (_errors++ < 12) {
      final pair = _pair;
      final track = pair == null ? null : TrackRoutes.failedTrack(event, pair);
      _write(log ? 'mpvLog' : 'error', {
        'reason': problem,
        'status': VodLabels.status(event),
        'track': ?track,
      });
    }
  }

  void tick(int posMs, int bufferMs, int? stamp, bool buffering) {
    // The same texture may keep a non-zero timestamp from the previous
    // episode. Require motion, including a change from an observed zero.
    final frame =
        !_firstFrame &&
        stamp != null &&
        stamp > 0 &&
        _stamp != null &&
        stamp != _stamp;
    if (stamp != null) _stamp = stamp;
    if (frame) _firstFrame = true;
    if (_snapshots++ < 20 || frame || _snapshots % 15 == 0) {
      _write(frame ? 'textureAdvanced' : 'clock', {
        'posMs': posMs,
        'bufferMs': bufferMs,
        'buffering': buffering,
      });
    }
  }

  void progress() {
    if (_firstProgress) return;
    _firstProgress = true;
    _write('progress');
  }

  void retry(int attempt, String reason) =>
      _write('retry', {'attempt': attempt, 'reason': reason});
  void exhausted() => _write('exhausted');
  void command(bool success) =>
      _write(success ? 'commandAccepted' : 'commandFailed');

  // media_kit does not expose END_FILE. Use an independent non-owning client
  // so we never consume events from its queue. Destroy before player.dispose.
  void _observe(NativePlayer player) {
    try {
      if (player.handle == 0) return;
      _client = NativePlayer.mpv.mpv_create_weak_client(player.ctx, nullptr);
      if (_client == nullptr) return;
      _timer = Timer.periodic(const Duration(milliseconds: 180), (_) {
        try {
          _drain(player);
        } catch (_) {
          _release();
        }
      });
    } catch (_) {
      _release();
    }
  }

  void _drain(NativePlayer player) {
    for (var n = 0; n < 24 && _client != nullptr; n++) {
      final e = NativePlayer.mpv.mpv_wait_event(_client, 0);
      if (e == nullptr) return;
      switch (e.ref.event_id) {
        case mpv.mpv_event_id.MPV_EVENT_NONE:
          return;
        case mpv.mpv_event_id.MPV_EVENT_SHUTDOWN:
          _release();
          return;
        case mpv.mpv_event_id.MPV_EVENT_START_FILE:
          _write('startFile');
        case mpv.mpv_event_id.MPV_EVENT_END_FILE:
          if (e.ref.data != nullptr) {
            final end = e.ref.data.cast<mpv.mpv_event_end_file>().ref;
            _write('endFile', {'endReason': end.reason, 'mpvError': end.error});
          }
        case mpv.mpv_event_id.MPV_EVENT_FILE_LOADED:
          _write('fileLoaded');
        case mpv.mpv_event_id.MPV_EVENT_VIDEO_RECONFIG:
        case mpv.mpv_event_id.MPV_EVENT_AUDIO_RECONFIG:
        case mpv.mpv_event_id.MPV_EVENT_PLAYBACK_RESTART:
          final event = e.ref.event_id;
          _write(
            event == mpv.mpv_event_id.MPV_EVENT_PLAYBACK_RESTART
                ? 'restart'
                : event == mpv.mpv_event_id.MPV_EVENT_VIDEO_RECONFIG
                ? 'videoConfig'
                : 'audioConfig',
            {
              'video': VodLabels.codec(player.getProperty('video-format')),
              'audio': VodLabels.codec(player.getProperty('audio-codec-name')),
              'hw': VodLabels.decoder(player.getProperty('hwdec-current')),
              'width': int.tryParse(player.getProperty('width')) ?? 0,
              'height': int.tryParse(player.getProperty('height')) ?? 0,
            },
          );
      }
    }
  }

  void _release() {
    _timer?.cancel();
    _timer = null;
    final client = _client;
    _client = nullptr;
    if (client != nullptr) {
      try {
        NativePlayer.mpv.mpv_destroy(client);
      } catch (_) {
        // A diagnostic listener may never interfere with player disposal.
      }
    }
  }

  void close() {
    _closed = true;
    _pair = null;
    _probe.close();
    _release();
  }
}
