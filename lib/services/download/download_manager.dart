import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;

import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models_new/download/bili_download_entry_info.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:dio/dio.dart';

typedef DownloadPart = ({String url, String path, int bytes});

/// One download, optionally made up of multiple independently playable parts.
/// Keep each file intact. Concatenating MP4 byte streams corrupts their indexes.
class DownloadManager {
  final String url;
  final String path;
  final int bytes;
  final List<DownloadPart> remaining;
  final String? representation;
  final Map<String, String> partRepresentations;
  final List<int> completedLengths = [];
  final Dio _client;
  final void Function(int, int)? onReceiveProgress;
  final void Function([Object? error]) onDone;

  DownloadStatus _status = DownloadStatus.downloading;
  DownloadStatus get status => _status;
  final _cancelToken = CancelToken();
  CancelToken? _requestToken;
  StreamIterator<List<int>>? _stream;
  Future<void>? _streamClosing;
  late final Future<void> task;

  DownloadManager({
    required this.url,
    required this.path,
    required this.onReceiveProgress,
    required this.onDone,
    this.bytes = 0,
    this.remaining = const [],
    this.representation,
    this.partRepresentations = const {},
    Dio? client,
  }) : _client = client ?? Request.http11Dio {
    task = _start();
  }

  Future<void> _start() async {
    Object? failure;
    try {
      final parts = [(url: url, path: path, bytes: bytes), ...remaining];
      var finished = 0;
      var estimated = parts.fold<int>(0, (sum, part) => sum + part.bytes);
      for (final part in parts) {
        _checkActive();
        final length = await _download(
          part,
          part.path == path ? representation : partRepresentations[part.path],
          (received, total) {
            final expected = total > 0 ? estimated - part.bytes + total : 0;
            onReceiveProgress?.call(finished + received, expected);
          },
        );
        completedLengths.add(length);
        estimated += length - part.bytes;
        finished += length;
      }
      _checkActive();
      onReceiveProgress?.call(finished, finished);
      _checkActive();
      _status = DownloadStatus.completed;
    } catch (e) {
      failure = e;
      if (_status == DownloadStatus.downloading) {
        _status = DownloadStatus.failDownload;
      }
    }
    _requestToken?.cancel();
    onDone(failure);
  }

  void _checkActive() {
    if (_cancelToken.isCancelled) throw _cancelToken.cancelError!;
  }

  static final _range = RegExp(
    r'^bytes (\d+)-(\d+)/(\d+)$',
    caseSensitive: false,
  );
  static final _complete = RegExp(r'^bytes \*/(\d+)$', caseSensitive: false);

  static final _strongTag = RegExp(r'^"[\x21\x23-\x7E\x80-\xFF]*"$');

  // Each part retains its own representation. CDN hosts and signatures may
  // change between retries, so neither belongs in the resume metadata.
  Future<int> _download(
    DownloadPart part,
    String? representation,
    void Function(int, int) report,
  ) async {
    final path = part.path;
    final file = File(path);
    if (FileSystemEntity.isLinkSync(path) ||
        FileSystemEntity.isLinkSync('$path.resume')) {
      throw const FileSystemException('缓存文件无效');
    }
    int received;
    try {
      received = await file.length();
    } on PathNotFoundException {
      await file.create(recursive: true);
      received = 0;
    }
    final original = received;
    final manifest = File('$path.resume');
    String? ifRange;
    int? previousTotal;
    bool resume = representation == null || received == 0;
    if (!resume) {
      try {
        final previous = jsonDecode(await manifest.readAsString());
        if (previous case {
          'track': final String track,
          'etag': final String? tag,
        }) {
          final size = previous['total'];
          resume =
              track == representation &&
              (tag == null || _strongTag.hasMatch(tag)) &&
              (size == null || (size is int && size >= received));
          if (resume) previousTotal = size as int?;
          if (resume) ifRange = tag;
        }
      } on FileSystemException {
        // No trustworthy track identity for a legacy partial: replace safely.
      } on FormatException {
        // A partial manifest must never authorize appending.
      }
    }
    if (part.bytes > 0) {
      if (previousTotal != null && previousTotal != part.bytes ||
          received > part.bytes) {
        resume = false;
        ifRange = null;
      }
      previousTotal = part.bytes;
    }
    var restarted = false;
    while (true) {
      _checkActive();
      final priorBytes = restarted && received == 0 ? original : received;
      final token = _requestToken = CancelToken();
      final response = await _client.get<ResponseBody>(
        part.url.http2https,
        options: Options(
          headers: {
            if (resume) 'range': 'bytes=$received-',
            'if-range': ?ifRange,
            'accept-encoding': 'identity',
            'referer': 'https://www.bilibili.com/',
          },
          responseType: ResponseType.stream,
          validateStatus: (s) => s == 200 || s == 206 || s == 416,
        ),
        cancelToken: token,
      );
      final data = response.data!;
      var consumed = false;
      try {
        _checkActive();
        final encoding = response.headers.value('content-encoding');
        final tag = response.headers.value('etag');
        final strongTag = tag != null && _strongTag.hasMatch(tag) ? tag : null;
        // RFC 9110 §13.1.5: a failed If-Range must ignore Range (full 200).
        // A 206 need not repeat representation headers. Reject explicit conflicts
        // and changes to known length even when the CDN omits the validator.
        if ((encoding != null && encoding.trim().toLowerCase() != 'identity') ||
            (response.statusCode != 200 &&
                (!resume ||
                    (ifRange != null && tag != null && tag != ifRange)))) {
          throw const FormatException('Unexpected download representation');
        }
        final contentRange =
            response.headers.value('content-range')?.trim() ?? '';
        if (response.statusCode == 416) {
          // A 416 response may itself have an HTML body, never write it.
          final size = int.tryParse(
            _complete.firstMatch(contentRange)?[1] ?? '',
          );
          if (await file.length() != received) {
            throw const FileSystemException('缓存文件已变更');
          }
          if (received > 0 &&
              size == received &&
              (previousTotal == null || previousTotal == size)) {
            report(received, received);
            return received;
          }
          if (received == 0 ||
              restarted ||
              size == null ||
              previousTotal != null) {
            throw const FormatException('无法恢复缓存进度');
          }
          restarted = true;
          received = 0;
          ifRange = null;
          continue;
        }
        final mime =
            response.headers.value('content-type')?.toLowerCase() ?? '';
        if (mime.startsWith('text/') ||
            mime.contains('json') ||
            mime.contains('xml')) {
          throw const FormatException('未收到媒体文件');
        }
        final length = data.contentLength;
        int total, expected;
        if (response.statusCode == 206) {
          final match = _range.firstMatch(contentRange);
          if (match == null) throw const FormatException('片段范围缺失');
          final first = int.parse(match[1]!);
          final last = int.parse(match[2]!);
          total = int.parse(match[3]!);
          if (first != received ||
              first > last ||
              last >= total ||
              length >= 0 && length != last - first + 1 ||
              (previousTotal != null && total != previousTotal)) {
            throw const FormatException('片段长度或位置不一致');
          }
          previousTotal = total;
          expected = last + 1;
        } else {
          // Servers that ignore Range send a complete file. Start at zero.
          received = 0;
          total = length >= 0 ? length : part.bytes;
          if (contentRange.isNotEmpty ||
              total <= 0 ||
              length == 0 ||
              part.bytes > 0 && length > 0 && length != part.bytes) {
            throw const FormatException('媒体长度不一致');
          }
          expected = total;
        }
        final replace = priorBytes > 0 && received == 0;
        if (replace && expected != total) {
          throw const FormatException('无法用不完整媒体替换原文件');
        }
        report(received, total);
        _checkActive();
        Future<void> saveIdentity() => manifest.writeAsString(
          jsonEncode({
            'track': representation,
            if (total >= 0) 'total': total,
            'etag': strongTag ?? (replace ? null : ifRange),
          }),
          flush: true,
        );
        File? staging;
        try {
          consumed = true;
          final stream = _stream = StreamIterator<List<int>>(data.stream);
          RandomAccessFile? output;
          int? last;
          try {
            while (await stream.moveNext()) {
              _checkActive();
              final chunk = stream.current;
              if (chunk.isEmpty) continue;
              if (received + chunk.length > expected) {
                throw const FormatException('Download exceeds content length');
              }
              if (output == null) {
                if (replace) {
                  final suffix = Random.secure().nextInt(1 << 32);
                  staging = await File('$path.$suffix.part')
                      .create(exclusive: true);
                }
                if (!replace && await file.length() != received) {
                  throw const FormatException(
                    'Partial file changed during request',
                  );
                }
                if (!replace && representation != null) await saveIdentity();
                output = await (staging ?? file).open(
                  mode: received == 0
                      ? FileMode.writeOnly
                      : FileMode.writeOnlyAppend,
                );
              }
              _checkActive();
              await output.writeFrom(chunk);
              received += chunk.length;
              _checkActive();
              final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
              if (last != now) {
                last = now;
                report(received, total);
              }
            }
            if (staging != null) await output!.flush();
          } finally {
            try {
              await output?.close();
            } finally {
              await (_streamClosing ??= _closeStream());
              _stream = null;
            }
          }
          if (received == 0 ||
              received != expected ||
              (staging == null && await file.length() != received)) {
            throw const FormatException('Incomplete download');
          }
          if (staging != null) {
            if (await staging.length() != total ||
                await file.length() != priorBytes) {
              throw const FormatException('Incomplete replacement file');
            }
            // Invalidate before changing the bytes. A crash between the two
            // commits forces a full request rather than trusting stale metadata.
            _checkActive();
            if (representation != null && manifest.existsSync()) {
              manifest.deleteSync();
            }
            // Commit in one turn, on the same filesystem. Never unlink the old file.
            _checkActive();
            staging.renameSync(path);
            staging = null;
            if (representation != null) await saveIdentity();
          }
        } finally {
          try {
            await staging?.delete();
          } on FileSystemException {
            // Do not hide the original write/rename error.
          }
        }
        if (received == total) return received;
        ifRange = strongTag ?? ifRange;
        // A CDN may cap each 206 response to one chunk.
      } finally {
        token.cancel();
        if (!consumed) await data.stream.listen(null).cancel();
        _streamClosing = null;
      }
    }
  }

  Future<void> _closeStream() async {
    await _stream?.cancel();
  }

  Future<void> cancel({required bool isDelete}) {
    if (_status == DownloadStatus.downloading) _status = DownloadStatus.pause;
    if (!_cancelToken.isCancelled) _cancelToken.cancel();
    _requestToken?.cancel();
    if (_stream != null) {
      // Wake a stalled moveNext even if the transport ignores Dio cancellation.
      (_streamClosing ??= _closeStream()).ignore();
    }
    return task;
  }
}
