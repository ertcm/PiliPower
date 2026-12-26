import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:PiliPlus/utils/path_utils.dart';
import 'package:PiliPlus/utils/reply_filter/resources.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

/// No network is used on startup or when entering a comment section.
class ReplyLocalModel extends ChangeNotifier {
  ReplyLocalModel({
    this.directory,
    bool? supported,
    this.createTransfer = PublicTransfer.new,
  }) : supported = supported ?? Platform.isAndroid;

  static const channel = MethodChannel('pilipower/reply_filter');
  final PublicTransfer Function() createTransfer;
  final String? directory;
  final bool supported;
  late final _folder = Directory(
    path.join(directory ?? appSupportDirPath, 'reply_filter'),
  );
  late final _pending = File(path.join(_folder.path, 'v4.pending'));
  late final _active = File(path.join(_folder.path, 'v4.zip'));
  final revision = ValueNotifier<int>(0);

  PublicTransfer? _transfer;
  Future<void>? _startup;
  bool _available = false;
  bool get available => supported && _available;
  bool busy = false;
  bool get canCancel => _transfer != null;
  double? progress;
  String? status, error;
  bool installed = false;
  bool verified = false;

  Future<void> prepare() => _startup ??= _prepare();

  Future<void> _prepare() async {
    if (!supported) return;
    try {
      if (_pending.existsSync()) await _pending.delete();
      installed = _active.existsSync();
      _available =
          installed && await _active.length() == ReplyResources.modelSize;
      if (installed && !available) error = '模型文件不完整，请重新下载';
    } catch (_) {
      error = '无法读取模型文件';
    }
    notifyListeners();
    if (available) revision.value++;
  }

  Future<void> _operate(Future<void> Function() task) async {
    if (!supported || busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await prepare();
      await task();
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = _transfer?.cancelled == true ? '下载已取消' : '操作失败，请检查网络、文件或可用空间后重试';
    } finally {
      _transfer = null;
      try {
        if (_pending.existsSync()) await _pending.delete();
      } catch (_) {
        // Startup removes any incomplete download.
      }
      status = null;
      progress = null;
      busy = false;
      notifyListeners();
    }
  }

  void cancel() => _transfer?.cancel();

  Future<void> download({
    required bool wifiOnly,
    bool mirror = false,
    bool fallback = true,
  }) => _operate(() async {
    final transfer = _transfer = createTransfer();
    status = '正在检查网络';
    notifyListeners();
    final failures = <String>[];
    for (final useMirror in [mirror, if (fallback) !mirror]) {
      if (transfer.cancelled) break;
      if (wifiOnly && failures.isNotEmpty) {
        status = '正在复查 Wi-Fi 或有线网络';
        progress = null;
        notifyListeners();
        if (!await transfer.confirmWifi(afterFailure: true)) break;
      }
      final source = useMirror ? 'jsDelivr' : 'GitHub';
      progress = 0;
      status = failures.isEmpty ? '正在从 $source 下载' : '正在换到 $source 重试';
      notifyListeners();
      Uint8List bytes;
      try {
        bytes = await transfer.fetch(
          Uri.parse(
            useMirror ? ReplyResources.mirrorUrl : ReplyResources.modelUrl,
          ),
          limit: ReplyResources.modelSize,
          wifiOnly: wifiOnly,
          // Slow links can still make steady progress. Separate connect,
          // first response and inactivity timeouts protect against hangs.
          timeout: const Duration(minutes: 30),
          progress: (done) {
            final value = done / ReplyResources.modelSize;
            if (value - (progress ?? 0) >= .005 || value == 1) {
              progress = value;
              notifyListeners();
            }
          },
        );
        if (transfer.cancelled) break;
        if (!await ReplyResources.verify(bytes)) {
          throw const FormatException('模型文件校验失败');
        }
      } catch (e) {
        if (transfer.cancelled) break;
        failures.add('$source · ${PublicTransfer.failure(e)}');
        continue;
      }
      if (transfer.cancelled) break;
      _transfer = null;
      await _install(bytes, verifiedBytes: true);
      return;
    }
    if (transfer.wifiLost) {
      throw const FormatException('已停止下载，请连接 Wi-Fi 或有线网络后重试');
    }
    if (transfer.cancelled) throw const FormatException('下载已取消');
    throw FormatException('${failures.join('，')}。可重试或导入本地 v4 压缩包');
  });

  Future<void> pick() => _operate(() async {
    final files = await FilePicker.pickFiles(
      type: .custom,
      allowedExtensions: const ['zip'],
    );
    if (files.isEmpty) return;
    final file = files.first;
    final size = await file.length();
    if (size != null && size != ReplyResources.modelSize) {
      throw const FormatException('请选择原始 v4 模型 ZIP 文件');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final data in file.readAsByteStream()) {
      if (bytes.length + data.length > ReplyResources.modelSize) {
        throw const FormatException('文件过大');
      }
      bytes.add(data);
    }
    await _install(bytes.takeBytes());
  });

  @visibleForTesting
  Future<void> installBytes(Uint8List data) => _operate(() => _install(data));

  Future<void> _install(Uint8List data, {bool verifiedBytes = false}) async {
    progress = null;
    status = '校验 SHA-256 和本机推理结果';
    notifyListeners();
    if (!verifiedBytes && !await ReplyResources.verify(data)) {
      throw const FormatException('模型校验失败，已保留原有文件');
    }
    await _folder.create(recursive: true);
    await _pending.writeAsBytes(data, flush: true);
    try {
      // Android validates the ZIP again, then atomically renames it after a probe.
      if (await channel.invokeMethod<bool>('install') != true) {
        throw StateError('install');
      }
    } catch (_) {
      throw const FormatException('本机推理测试未通过，已保留原有文件');
    }
    error = null;
    installed = _available = verified = true;
    revision.value++;
  }

  Future<void> check() => _operate(() async {
    status = '正在测试本机推理';
    notifyListeners();
    try {
      if (await channel.invokeMethod<bool>('check') != true) {
        throw StateError('check');
      }
      error = null;
      installed = _available = verified = true;
    } catch (_) {
      _available = verified = false;
      throw const FormatException('本机推理测试失败，请重新下载模型或选择纯规则');
    } finally {
      revision.value++;
    }
  });

  Future<void> remove() => _operate(() async {
    final wasAvailable = _available;
    final wasVerified = verified;
    status = '正在卸载本地模型';
    // Stop new requests and invalidate queued scores before the native worker
    // waits for an in-progress inference, closes its session and deletes v4.zip.
    verified = _available = false;
    revision.value++;
    notifyListeners();
    try {
      final removed = await channel.invokeMethod<bool>('remove');
      if (removed != true || _active.existsSync()) {
        throw StateError('remove');
      }
      installed = false;
      error = null;
    } catch (_) {
      installed = _active.existsSync();
      _available = installed && wasAvailable;
      verified = _available && wasVerified;
      revision.value++;
      throw const FormatException('本地模型卸载失败，请重试');
    }
  });

  Future<void> release() async {
    if (!supported || !installed) return;
    try {
      await channel.invokeMethod<bool>('release');
    } catch (_) {
      // A detached engine also closes the session.
    }
  }

  Future<List<double>?> predict(List<String> inputs) async {
    if (!available || inputs.isEmpty || inputs.length > 12) return null;
    final before = revision.value;
    try {
      final result = await channel
          .invokeListMethod<double>('score', inputs)
          .timeout(const Duration(seconds: 12));
      if (revision.value != before) return null;
      if (result == null ||
          result.length != inputs.length ||
          result.any((s) => !s.isFinite || s < 0 || s > 1)) {
        throw StateError('output');
      }
      if (!verified) {
        verified = true;
        notifyListeners();
      }
      return result;
    } catch (_) {
      if (revision.value == before) {
        _available = verified = false;
        error = '推理不可用，可重新测试模型。混合模式会继续用规则判断';
        revision.value++;
        notifyListeners();
      }
      return null;
    }
  }
}
