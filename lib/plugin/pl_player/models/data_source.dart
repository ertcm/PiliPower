import 'dart:convert' show utf8;

import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/plugin/pl_player/utils/play_url_deadline.dart';
import 'package:PiliPlus/plugin/pl_player/utils/track_routes.dart';
import 'package:PiliPlus/utils/path_utils.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:path/path.dart' as path;

typedef ProgressivePart = ({String url, int durationMs});

/// mpv reads the escaped field length in UTF-8 bytes, not Dart code units.
String progressivePlaylist(List<ProgressivePart> parts) {
  final buffer = StringBuffer('edl://!no_chapters;');
  for (final part in parts) {
    buffer.write('%${utf8.encode(part.url).length}%${part.url}');
    if (part.durationMs > 0) buffer.write(',length=${part.durationMs / 1000}');
    buffer.write(';');
  }
  return buffer.toString();
}

sealed class DataSource {
  final String videoSource;
  final String? audioSource;

  DataSource({
    required this.videoSource,
    required this.audioSource,
  });

  String mpvInput({
    required bool audioOnly,
    int attempt = 0,
    StreamPair? route,
  }) {
    var video = route?.video ?? videoSource;
    var audio = route?.audio ?? audioSource;
    if (this case final NetworkSource network
        when route == null && attempt > 0) {
      video =
          network.videoBackups.elementAtOrNull(attempt - 1) ??
          network.videoBackups.lastOrNull ??
          video;
      audio =
          network.audioBackups.elementAtOrNull(attempt - 1) ??
          network.audioBackups.lastOrNull ??
          audio;
    }
    if (audio == null || audio.isEmpty) return video;
    if (audioOnly) return audio;
    return 'edl://!no_chapters;'
        '%${utf8.encode(video).length}%$video;'
        '!new_stream;!no_chapters;'
        '%${utf8.encode(audio).length}%$audio';
  }
}

// Prepare the next stream without mutating the visible episode (#3745).
typedef RenewedSource = ({
  NetworkSource source,
  bool Function() current,
  bool Function() commit,
});

typedef SourceLoader = Future<RenewedSource?> Function(
  CancelToken token,
  bool Function() current,
);

class NetworkSource extends DataSource {
  final SourceLoader? refresh;
  final String? codec;
  final int? quality;
  final int? audioId;
  TrackRoutes routes() => TrackRoutes(
    initial: (
      video: videoSource,
      audio: audioSource?.isEmpty == true ? null : audioSource,
    ),
    videoBackups: videoBackups,
    audioBackups: audioBackups,
  );
  late final DateTime? deadline = PlayUrlDeadline.earliest([
    videoSource,
    audioSource,
  ]);
  bool expiredAt(DateTime now) => deadline?.isAfter(now) == false;

  final List<String> videoBackups;
  final List<String> audioBackups;

  NetworkSource({
    required super.videoSource,
    required super.audioSource,
    this.refresh,
    this.codec,
    this.quality,
    this.audioId,
    Iterable<String> videoCandidates = const [],
    Iterable<String> audioCandidates = const [],
  }) : videoBackups = _alternates(videoSource, videoCandidates),
       audioBackups = _alternates(audioSource, audioCandidates);

  // Only change the transport of signed UPOS video segments supplied by
  // the API. Re-encoding their query, or rewriting MCDN, can invalidate them.
  static final _port4483 = RegExp(
    r'^https://upos-[a-z0-9-]+\.bilivideo\.com:4483/upgcxcode/',
  );

  static String _standard(String source) => _port4483.hasMatch(source)
      ? source.replaceFirst(':4483/upgcxcode/', '/upgcxcode/')
      : source;

  static List<String> _alternates(
    String? selected,
    Iterable<String> candidates,
  ) {
    if (selected == null || selected.isEmpty) return const [];
    // Keep an API-supplied non-standard fallback if normalizing it would
    // otherwise collapse every alternative into the selected address.
    final raw = candidates.toList(growable: false);
    final mirrors = <String>{_standard(selected), ...raw.map(_standard), ...raw}
      ..remove(selected)
      ..remove('');
    return mirrors.take(2).toList(growable: false);
  }
}

class FileSource extends DataSource {
  final String dir;
  final bool isMp4;
  final List<ProgressivePart> parts;

  static FileSource fromEntry(BiliDownloadEntryInfo entry) {
    final dir = entry.entryDirPath;
    final typeTag = entry.typeTag!;
    final isMp4 = entry.mediaType == 1;
    final parts = <ProgressivePart>[
      if (isMp4 && entry.progressiveDurations.length > 1)
        for (final (i, duration) in entry.progressiveDurations.indexed)
          (
            url: Uri.file(path.join(dir, typeTag, '$i.mp4')).toString(),
            durationMs: duration,
          ),
    ];
    final videoSource = parts.isEmpty
        ? path.join(
            dir,
            typeTag,
            isMp4 ? PathUtils.videoNameType1 : PathUtils.videoNameType2,
          )
        : progressivePlaylist(parts);
    final audioSource = entry.audioOnly || isMp4 || !entry.hasDashAudio
        ? null
        : path.join(dir, typeTag, PathUtils.audioNameType2);
    return ._(
      dir: dir,
      isMp4: isMp4,
      parts: parts,
      videoSource: videoSource,
      audioSource: audioSource,
    );
  }

  FileSource._({
    required this.dir,
    required this.isMp4,
    required this.parts,
    required super.videoSource,
    required super.audioSource,
  });
}
