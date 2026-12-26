import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/resources.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

/// Optional one-way text subscription. No UID, comment, or device ID is sent.
class SharedReplyList extends ChangeNotifier {
  SharedReplyList(this.cache, {this.createTransfer = PublicTransfer.new});
  final PublicTransfer Function() createTransfer;

  static const _key = 'reply_filter.shared.v1';
  final Box<dynamic> cache;
  final revision = ValueNotifier<int>(0);
  bool _loaded = false;
  Set<String> _ids = const {};
  int get count => _ids.length;
  bool contains(String uid) => _ids.contains(uid);
  DateTime? updated;
  DateTime? _attempt;
  int _generation = 0;
  String? error;
  PublicTransfer? _active;
  bool get busy => _active != null;

  void load() {
    if (_loaded) return;
    _loaded = true;
    final data = cache.get(_key);
    if (data is! List || data.length != 2) return;
    try {
      if (data case [final int ts, final String raw]) {
        final parsed = ReplyResources.parseList(utf8.encode(raw));
        final date = DateTime.fromMillisecondsSinceEpoch(ts);
        if (date.isAfter(DateTime.now())) return;
        updated = date;
        _ids = parsed;
      }
    } catch (_) {
      // Corrupt cache cannot affect the reply list.
    }
  }

  void maybeSync(ReplyFilterOptions options) {
    if (!options.usesShared || !options.has(.autoSync) || busy) return;
    final now = DateTime.now();
    if (updated != null && now.difference(updated!) < const Duration(days: 1)) {
      return;
    }
    if (_attempt != null &&
        now.difference(_attempt!) < const Duration(hours: 1)) {
      return;
    }
    _attempt = now;
    // Settings can be turned off or the owner disposed in this same frame.
    final ticket = ++_generation;
    scheduleMicrotask(() {
      if (ticket == _generation) {
        unawaited(sync(wifiOnly: options.has(.wifiOnly)));
      }
    });
  }

  static Future<Set<String>> _parse(Uint8List bytes) =>
      Isolate.run(() => ReplyResources.parseList(bytes));

  Future<void> sync({required bool wifiOnly}) async {
    if (busy) return;
    _generation++;
    final transfer = _active = createTransfer();
    error = null;
    _attempt = DateTime.now();
    notifyListeners();
    try {
      if (wifiOnly && !await PublicTransfer.onWifi()) {
        throw const FormatException('等待 Wi-Fi 或有线网络');
      }
      if (transfer.cancelled) return;
      final data = await transfer.fetch(
        Uri.parse(ReplyResources.listUrl),
        limit: ReplyResources.maxListSize,
        wifiOnly: wifiOnly,
      );
      final next = await _parse(data);
      if (transfer.cancelled) return;
      // Do not replace a full list with a truncated but syntactically valid download.
      if (next.length < 100 || next.length * 2 < _ids.length) {
        throw const FormatException('新名单异常短，已保留旧名单');
      }
      final now = DateTime.now();
      await cache.put(_key, [now.millisecondsSinceEpoch, next.join('\n')]);
      if (transfer.cancelled) return;
      updated = now;
      _ids = next;
      _loaded = true;
      revision.value++;
    } on FormatException catch (e) {
      error = e.message;
    } catch (_) {
      error = '更新失败，已保留原名单';
    } finally {
      if (transfer.cancelled) {
        error = transfer.wifiLost ? '等待 Wi-Fi 或有线网络' : null;
      }
      _active = null;
      notifyListeners();
    }
  }

  void cancel() {
    _generation++;
    _active?.cancel();
  }

  Future<void> clear() async {
    cancel();
    await cache.delete(_key);
    _ids = {};
    updated = null;
    error = null;
    _attempt = DateTime.now();
    revision.value++;
    notifyListeners();
  }
}
