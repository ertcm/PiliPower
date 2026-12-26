import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/tcp/live_frame_decoder.dart';
import 'package:PiliPlus/services/logger.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class PackageHeader {
  final int protocolVer;
  final int operationCode;
  final int seq;

  @override
  String toString() {
    return 'PackageHeader{protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }

  const PackageHeader({
    required this.protocolVer,
    required this.operationCode,
    required this.seq,
  });

  Uint8List toBytes(int contentSize) {
    final bytes = ByteData(0x10)
      ..setInt32(0, 0x10 + contentSize, Endian.big)
      ..setInt16(4, 0x10, Endian.big)
      ..setInt16(6, protocolVer, Endian.big)
      ..setInt32(8, operationCode, Endian.big)
      ..setInt32(12, seq, Endian.big);
    return bytes.buffer.asUint8List();
  }
}

class PackageHeaderRes extends PackageHeader {
  PackageHeaderRes({
    required this.totalSize,
    required this.headerSize,
    required super.protocolVer,
    required super.operationCode,
    required super.seq,
  });
  final int totalSize;
  final int headerSize;

  static PackageHeaderRes? fromBytesData(Uint8List data) {
    if (data.length < LiveFrameDecoder.headerSize) {
      logger.w('数据不足以解析PackageHeader');
      return null;
    }
    final byteData = ByteData.sublistView(data);

    final totalSize = byteData.getUint32(0, Endian.big);
    final headerSize = byteData.getUint16(4, Endian.big);
    final protocolVer = byteData.getUint16(6, Endian.big);
    final operationCode = byteData.getUint32(8, Endian.big);
    final seq = byteData.getUint32(12, Endian.big);

    if (headerSize < LiveFrameDecoder.headerSize ||
        totalSize < headerSize ||
        totalSize > data.length) {
      return null;
    }
    return PackageHeaderRes(
      totalSize: totalSize,
      headerSize: headerSize,
      protocolVer: protocolVer,
      operationCode: operationCode,
      seq: seq,
    );
  }

  @override
  String toString() {
    return 'PackageHeaderRes{totalSize: $totalSize, headerSize: $headerSize, protocolVer: $protocolVer, operationCode: $operationCode, seq: $seq}';
  }
}

abstract class Message {
  String toJsonStr();
}

class AuthMessage implements Message {
  int roomid;
  int uid;
  int protover;
  String platform;
  int type;
  String key;

  AuthMessage({
    required this.roomid,
    required this.uid,
    required this.protover,
    required this.platform,
    required this.type,
    required this.key,
  });

  @override
  String toJsonStr() {
    final message = {
      'roomid': roomid,
      'uid': uid,
      'protover': protover,
      'platform': platform,
      'type': type,
      'key': key,
    };
    return jsonEncode(message);
  }
}

abstract class AbstractPackage<T> {
  PackageHeader header;
  T body;
  Uint8List marshal();
  AbstractPackage({required this.header, required this.body});
}

//认证包
class AuthPackage extends AbstractPackage<Message> {
  AuthPackage({required super.header, required super.body});

  @override
  Uint8List marshal() {
    final json = utf8.encode(body.toJsonStr());
    final buffer = BytesBuilder()
      ..add(header.toBytes(json.length))
      ..add(json);
    return buffer.toBytes();
  }
}

//心跳包
class HeartbeatPackage extends AbstractPackage<dynamic> {
  HeartbeatPackage({required super.header, super.body});

  @override
  Uint8List marshal() {
    return header.toBytes(0);
  }
}

class LiveMessageStream {
  String streamToken;
  int roomId, uid;
  List<String> servers;
  final List<void Function(dynamic obj)> _eventListeners = [];
  LiveMessageStream({
    required this.streamToken,
    required this.roomId,
    required this.uid,
    required this.servers,
  });

  LiveFrameDecoderWorker _decoder = LiveFrameDecoderWorker();

  bool _active = true;
  bool get active => _active;
  WebSocketChannel? _channel;
  StreamSubscription? _socketSubscription;
  Timer? _timer;
  static const String logTag = "LiveStreamService";

  Future<void> init() async {
    final authPackage = AuthPackage(
      header: const PackageHeader(
        protocolVer: 1,
        operationCode: 7,
        seq: 1,
      ),
      body: AuthMessage(
        roomid: roomId,
        uid: uid,
        protover: 3,
        platform: 'web',
        type: 2,
        key: streamToken,
      ),
    );

    // final marshaledData = authPackage.marshal();
    // logger.d(marshaledData);
    try {
      Future<WebSocketChannel> getSocket() async {
        for (final server in servers) {
          if (!_active) throw StateError('Live stream closed');
          WebSocketChannel? channel;
          try {
            channel = WebSocketChannel.connect(Uri.parse(server));
            await channel.ready.timeout(const Duration(seconds: 8));
            return channel;
          } catch (_) {
            unawaited(channel?.sink.close().catchError((_) {}));
          }
        }
        throw Exception("all servers connect failed");
      }

      _channel = await getSocket();
      if (!_active) {
        if (kDebugMode) logger.i("$logTag init inactive $hashCode");
        close();
        return;
      }
      // logger
      //   ..d('$logTag ===> TCP连接建立')
      //   ..d('$logTag ===> 发送认证包');
      _socketSubscription = _channel?.stream.listen(
        onData,
        onDone: close,
        onError: (_) => close(),
      );
      _channel?.sink.add(authPackage.marshal());
    } catch (_) {
      if (_active) SmartDialog.showToast('直播弹幕连接失败，请稍后重试');
      close();
    }
  }

  Future<void> _heartBeat() async {
    if (!_active) {
      if (kDebugMode) logger.i("$logTag init heartBeat inactive $hashCode");
      close();
      return;
    }
    if (kDebugMode) logger.i("$logTag 直播间信息流认证成功 $hashCode");
    int heartBeatCount = 1;
    _timer ??= Timer.periodic(const Duration(seconds: 30), (timer) {
      if (!_active) {
        if (kDebugMode) logger.i("$logTag heartBeat inactive $hashCode");
        timer.cancel();
        close();
        return;
      }
      if (kDebugMode) logger.i("$logTag heartBeat $hashCode");
      final package = HeartbeatPackage(
        header: PackageHeader(
          protocolVer: 1,
          operationCode: 2,
          seq: heartBeatCount,
        ),
      );
      try {
        _channel?.sink.add(package.marshal());
      } catch (_) {
        timer.cancel();
      }
      heartBeatCount++;
    });
  }

  void addEventListener(void Function(dynamic) func) {
    _eventListeners.add(func);
  }

  @pragma('vm:notify-debugger-on-exception')
  void onData(dynamic data) {
    if (!_active ||
        data is! List<int> ||
        data.length < LiveFrameDecoder.headerSize ||
        data.length > LiveFrameDecoder.maxFrameBytes) {
      return;
    }
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    // Keep at most one decode in flight. Resume only the socket we paused.
    final socket = _socketSubscription;
    socket?.pause();
    unawaited(
      _decodeFrame(bytes).whenComplete(() {
        if (_active && identical(socket, _socketSubscription)) socket?.resume();
      }),
    );
  }

  Future<void> _decodeFrame(Uint8List data) async {
    final decoder = _decoder;
    try {
      final result = await decoder
          .decode(data)
          .timeout(const Duration(seconds: 6));
      if (!_active || !identical(decoder, _decoder)) return;
      if (result.authenticated) unawaited(_heartBeat());
      if (_eventListeners.isEmpty) return;
      final listeners = List.of(_eventListeners, growable: false);
      final batch = Stopwatch()..start();
      for (final message in result.messages) {
        if (!_active) break;
        for (final listener in listeners) {
          if (!_active) return;
          try {
            listener(message);
          } catch (_) {
            if (kDebugMode) logger.w('Live message handler failed');
          }
        }
        // Let input and animation callbacks through during a large burst.
        if (batch.elapsedMicroseconds >= 2500) {
          await Future<void>.delayed(Duration.zero);
          batch.reset();
        }
      }
    } catch (error) {
      if (!_active) return;
      if ((error is TimeoutException || error is StateError) &&
          identical(decoder, _decoder)) {
        decoder.close();
        _decoder = LiveFrameDecoderWorker();
      }
      if (kDebugMode) logger.w('Live frame dropped: ${error.runtimeType}');
    }
  }

  void close() {
    _active = false;
    if (kDebugMode) logger.i("$logTag close $hashCode");
    _timer?.cancel();
    _timer = null;
    _decoder.close();
    _eventListeners.clear();
    _socketSubscription?.cancel().ignore();
    _socketSubscription = null;
    _channel?.sink.close().ignore();
    _channel = null;
  }
}
