import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:flutter/services.dart';

/// Share one MediaCodec query across concurrent player pages
/// and let a slow vendor codec service finish without blocking first playback.
class TvVideoCodecs {
  static const _channel = MethodChannel('pilipower/media');
  Future<Map<VideoDecodeFormatType, bool>>? _pending;
  Map<VideoDecodeFormatType, bool> _known = const {};
  Map<VideoDecodeFormatType, bool> _hardware = const {};
  Map<VideoDecodeFormatType, bool> get hardware => _hardware;

  Future<Map<VideoDecodeFormatType, bool>> _query() async {
    try {
      final answer = await _channel.invokeMapMethod<String, bool>(
        'codecSupport',
      );
      if (answer == null) return const {};
      final streams = {
        for (final codec in VideoDecodeFormatType.values)
          if (answer[codec.name] case final bool supported) codec: supported,
      };
      if (!streams.containsValue(true)) return const {};
      _hardware = Map.unmodifiable({
        for (final codec in streams.keys)
          if (answer['${codec.name}.hw'] case final bool hardware)
            codec: hardware,
      });
      return _known = streams;
    } on PlatformException {
      return const {};
    } on MissingPluginException {
      return const {};
    } finally {
      _pending = null;
    }
  }

  Future<Map<VideoDecodeFormatType, bool>> probe() {
    if (_known.isNotEmpty) return Future.value(_known);
    return (_pending ??= _query()).timeout(
      const Duration(milliseconds: 350),
      onTimeout: () => const {},
    );
  }
}

final tvVideoCodecs = TvVideoCodecs();

/// mpv accepts an explicit CSV list. Keep it intact for unknown hardware,
/// unrecognized configurations and user-forced decoders. Narrow only that
/// list, never the stream preference or the global hardware decoding switch.
String? androidHwdecCodecs(
  String original,
  String? policy,
  Map<VideoDecodeFormatType, bool> hardware,
) {
  if (hardware.isEmpty ||
      !const {
        'auto-safe',
        'auto',
        'auto-copy',
        'mediacodec,auto-safe',
      }.contains(policy)) {
    return null;
  }
  final names = original.split(',');
  if (names.any((name) => name.trim().isEmpty || name.trim() == 'all')) {
    return null;
  }
  final allowed = names.where((name) {
    final codec = switch (name.trim()) {
      'h264' => VideoDecodeFormatType.AVC,
      'hevc' => VideoDecodeFormatType.HEVC,
      'av1' => VideoDecodeFormatType.AV1,
      _ => null,
    };
    return codec == null || hardware[codec] != false;
  }).toList();
  return allowed.length == names.length ? null : allowed.join(',');
}

/// Report observed engine state. Empty hwdec-current means there is no
/// active decoder yet, while "no" is a positive software decoding result.
String playbackDecoderLabel(String format, String active) {
  final codec = switch (format) {
    'av1' || 'av01' => 'AV1',
    'h264' || 'avc1' => 'AVC',
    'hevc' || 'h265' || 'hvc1' || 'hev1' => 'HEVC',
    _ => format.toUpperCase(),
  };
  final decoder = switch (active) {
    '' => '暂未就绪',
    'no' => '软件解码',
    'mediacodec' => '硬件解码（MediaCodec）',
    'mediacodec-copy' => '硬件解码（MediaCodec 拷贝）',
    _ => '硬件解码（$active）',
  };
  return codec.isEmpty ? decoder : '$codec · $decoder';
}

/// Only reuse a fallback for the same item, quality, decoder mode and
/// original choice. Never store addresses or preferences on disk.
class TvCodecHints {
  TvCodecHints({int Function()? clock}) : _clock = clock ?? _monotonic;
  static final _watch = Stopwatch()..start();
  static int _monotonic() => _watch.elapsedMilliseconds;
  final int Function() _clock;
  final _hints =
      <
        int,
        ({
          int quality,
          int decoder,
          int time,
          VideoDecodeFormatType original,
          VideoDecodeFormatType working,
        })
      >{};

  void Function()? afterRecovery({
    required int cid,
    required int quality,
    required int decoder,
    required VideoDecodeFormatType original,
    required VideoDecodeFormatType working,
    required String reason,
  }) {
    if (cid <= 0 ||
        quality <= 0 ||
        original == working ||
        (reason != 'FRAME_STALL' && !reason.startsWith('ERROR_CODE_DECOD'))) {
      return null;
    }
    return () {
      _hints.remove(cid);
      if (_hints.length >= 16) _hints.remove(_hints.keys.first);
      _hints[cid] = (
        quality: quality,
        decoder: decoder,
        time: _clock(),
        original: original,
        working: working,
      );
    };
  }

  VideoDecodeFormatType? lookup({
    required int cid,
    required int quality,
    required int decoder,
    required VideoDecodeFormatType original,
  }) {
    final hint = _hints[cid];
    if (hint == null) return null;
    if (_clock() - hint.time >= const Duration(minutes: 30).inMilliseconds) {
      _hints.remove(cid);
      return null;
    }
    if (hint.quality != quality ||
        hint.decoder != decoder ||
        hint.original != original) {
      return null;
    }
    return hint.working;
  }
}

final tvCodecHints = TvCodecHints();

/// Preserve manual choices. With automatic switching, include a supported
/// alternative even if the saved preference list only names AVC and AV1.
List<VideoDecodeFormatType> tvCodecOrder(
  List<VideoDecodeFormatType> preferred,
  Map<VideoDecodeFormatType, bool> support, {
  VideoDecodeFormatType? current,
  bool switchCodec = false,
}) {
  final options = <VideoDecodeFormatType>{
    if (switchCodec && current != VideoDecodeFormatType.AVC)
      VideoDecodeFormatType.AVC,
    if (!switchCodec && current != null) current,
    ...preferred,
    for (final codec in const [
      VideoDecodeFormatType.AVC,
      VideoDecodeFormatType.HEVC,
      VideoDecodeFormatType.AV1,
    ])
      if (support[codec] == true) codec,
  };
  // An unknown answer is not a reason to suppress a user preference.
  return [
    for (final codec in options)
      if ((!switchCodec || codec != current) && support[codec] != false) codec,
    if (switchCodec && current != null && support[current] != false) current,
    for (final codec in {...options, ?current})
      if (support[codec] == false) codec,
  ];
}
