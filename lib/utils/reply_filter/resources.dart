import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:PiliPlus/utils/reply_filter/avatar.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';

/// A cookie-free, bounded client for public assets only. No app request
/// interceptors, user token, installation identifier or unverified redirect.
class PublicTransfer {
  PublicTransfer({this.wifiProbe = onWifi});
  final Future<bool> Function() wifiProbe;
  HttpClient? _client;
  bool _cancelled = false;
  bool wifiLost = false;
  static bool _allowed(List<ConnectivityResult> links) =>
      links.contains(ConnectivityResult.wifi) ||
      links.contains(ConnectivityResult.ethernet);

  static String failure(Object error) => switch (error) {
    TimeoutException() => '等待数据超时',
    HandshakeException() => '安全连接失败',
    SocketException() => '网络连接失败',
    HttpException() => '连接中断',
    FormatException(:final message) => message,
    _ => '下载未完成',
  };

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  static Future<bool> onWifi() async {
    try {
      final links = await Connectivity().checkConnectivity();
      return _allowed(links);
    } catch (_) {
      return false;
    }
  }

  void _stopOnMobile() {
    if (cancelled) return;
    wifiLost = true;
    cancel();
  }

  /// Android may report the old Wi-Fi network for a few hundred milliseconds
  /// after its sockets break. Never open a mirror immediately on that signal.
  Future<bool> confirmWifi({bool afterFailure = false}) async {
    if (cancelled) return false;
    if (afterFailure) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (cancelled) return false;
    }
    if (!await wifiProbe()) _stopOnMobile();
    return !cancelled;
  }

  Future<Uint8List> fetch(
    Uri url, {
    required int limit,
    bool wifiOnly = false,
    void Function(int loaded)? progress,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (_cancelled ||
        url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        url.hasPort) {
      throw const FormatException('地址无效或下载已取消');
    }
    final client = _client = HttpClient()
      ..badCertificateCallback = null
      ..connectionTimeout = const Duration(seconds: 8)
      ..autoUncompress = true
      ..userAgent = 'PiliPower/2.3.0';
    final deadline = Timer(timeout, () => client.close(force: true));
    StreamSubscription<List<ConnectivityResult>>? network;
    try {
      if (wifiOnly) {
        network = Connectivity().onConnectivityChanged.listen(
          (links) {
            if (!_allowed(links)) _stopOnMobile();
          },
          onError: (Object _) => _stopOnMobile(),
        );
        if (!await confirmWifi()) throw const FormatException('已停止下载');
      }
      final request = await client.getUrl(url);
      // Recheck after DNS/TLS, before asking the server for the actual file.
      if (wifiOnly) {
        // An explicit cancellation can close this socket while waiting for the
        // platform connectivity result, before close() attaches its listener.
        request.done.ignore();
        if (!await confirmWifi()) {
          request.abort();
          throw const FormatException('已停止下载');
        }
      }
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 18),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw FormatException('服务器返回 HTTP ${response.statusCode}');
      }
      if (response.contentLength > limit) {
        throw const FormatException('文件过大');
      }
      final out = BytesBuilder(copy: false);
      await for (final bytes in response.timeout(const Duration(seconds: 25))) {
        if (_cancelled || out.length + bytes.length > limit) {
          throw const FormatException('下载已取消或文件过大');
        }
        out.add(bytes);
        progress?.call(out.length);
      }
      if (_cancelled || out.isEmpty) throw const FormatException('未获取到文件');
      return out.takeBytes();
    } finally {
      deadline.cancel();
      await network?.cancel();
      _client = null;
      client.close(force: true);
    }
  }
}

abstract final class ReplyResources {
  static const revision = 'db07bbbdcb2aa3d2c5d9028208ed3976ab760ac8';
  static const repo = 'Tomorisuki2333/BlockerBiliAI';
  static const modelPath = 'app/src/main/assets/builtin_yubagu_onnx_v4.zip';
  static const modelUrl =
      'https://raw.githubusercontent.com/$repo/$revision/$modelPath';
  static const mirrorUrl =
      'https://cdn.jsdelivr.net/gh/$repo@$revision/$modelPath';
  static const listUrl =
      'https://raw.githubusercontent.com/$repo/main/shared/uids.txt';
  static const modelSize = 7509956;
  static const modelHash =
      '7bd9478c2fc6b47226a3f1bca0eb0c0d66cc341968801aa30a5633d6655b6498';
  static const maxListSize = 2 * 1024 * 1024;

  static Future<bool> verify(Uint8List bytes) async {
    if (bytes.length != modelSize) return false;
    return Isolate.run(() => sha256.convert(bytes).toString() == modelHash);
  }

  static Set<String> parseList(List<int> bytes) {
    if (bytes.length > maxListSize) throw const FormatException('名单过大');
    final text = utf8.decode(bytes).trim();
    final ids = <String>{};
    for (final line in const LineSplitter().convert(text)) {
      final uid = line.trim();
      if (uid.isEmpty) continue;
      if (!ReplyFilterOptions.validUid(uid) || ids.length >= 50000) {
        throw const FormatException('名单格式错误');
      }
      ids.add(uid);
    }
    if (ids.isEmpty) throw const FormatException('名单为空');
    return ids;
  }

  static Future<AvatarSignals> avatar(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width > 512 || descriptor.height > 512) {
          throw const FormatException('头像尺寸超限');
        }
        final codec = await descriptor.instantiateCodec(
          targetWidth: 64,
          targetHeight: 64,
        );
        try {
          final image = (await codec.getNextFrame()).image;
          try {
            final data = await image.toByteData(
              format: ui.ImageByteFormat.rawStraightRgba,
            );
            if (data == null) throw const FormatException('头像不可读');
            final pixels = data.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
            return await _scan(pixels, image.width, image.height);
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  static Future<AvatarSignals> _scan(Uint8List bytes, int w, int h) =>
      Isolate.run(() => AvatarSignals.scan(bytes, w, h));
}
