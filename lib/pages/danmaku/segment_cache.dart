import 'dart:collection';
import 'dart:io' show File;
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/models/user/danmaku_rule.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:protobuf/protobuf.dart' show CodedBufferReader;

/// Player ticks are irregular, especially at higher speeds. Fill a short gap
/// exactly once. An explicit seek starts a new timeline even for small jumps.
class DanmakuClock {
  int? _last;
  int? _revision;

  void reset() {
    _last = null;
    _revision = null;
  }

  ({int start, int end})? advance(int milliseconds, int revision) {
    if (milliseconds < 0) return null;
    final now = milliseconds ~/ 100 * 100;
    final last = revision == _revision ? _last : null;
    if (now == last) return null;
    _revision = revision;
    _last = now;
    final catchUp = last != null && now > last && now - last <= 900;
    return (start: catchUp ? last + 100 : now, end: now);
  }
}

/// Each request covers six minutes. Entries are indexed by playback time.
class DanmakuSegment {
  DanmakuSegment(
    Iterable<DanmakuElem> items, {
    required RuleFilter filters,
    required bool merge,
    bool countUsers = false,
    String? self,
  }) {
    // PiliPlus #2476 (Meteor-3). Keep list navigation independent of merging.
    final unique = merge ? <(int, String), DanmakuElem>{} : null;
    final authors = merge && countUsers ? <(int, String, String)>{} : null;
    for (final item in items) {
      if (item.progress < 0 || item.content.isEmpty) continue;
      item.isSelf = self != null && self.isNotEmpty && item.midHash == self;
      if (!item.isSelf && filters.count > 0 && filters.remove(item)) continue;
      rows.add(item);
      if (!item.isSelf && unique != null) {
        final window = item.progress ~/ 15000;
        final key = (window, item.content);
        final first = unique[key];
        // A missing sender hash must not conflate unrelated anonymous senders.
        final increment =
            authors == null ||
            item.midHash.isEmpty ||
            authors.add((window, item.content, item.midHash));
        if (first != null) {
          if (increment) first.count++;
          continue;
        }
        unique[key] = item..count = 1;
      }
      (buckets[item.progress ~/ 100] ??= []).add(item);
    }
  }

  final buckets = <int, List<DanmakuElem>>{};
  // Keep duplicate timestamps available for exact navigation even if the
  // overlay only draws one copy. Both use the same account's filters.
  final rows = <DanmakuElem>[];
}

typedef SegmentLoader = Future<DanmakuSegment?> Function(
  int index,
  CancelToken token,
);

class _SegmentRequest {
  _SegmentRequest(this.manual);
  final token = CancelToken();
  bool manual;
  late final Future<DanmakuSegment?> result;
}

/// Shared, bounded cache. Only the current segment and its neighbours
/// survive long seeks. Failed requests never spin at the player tick rate.
class DanmakuSegments {
  DanmakuSegments(
    this.cid,
    this.fetch, {
    int Function()? clock,
    this.loadTimeout,
    this.onLoad,
  }) : _clock = clock ?? _monotonic;

  static final _watch = Stopwatch()..start();
  static int _monotonic() => _watch.elapsedMilliseconds;

  final int cid;
  final SegmentLoader fetch;
  final Duration? loadTimeout;
  final void Function(int index, int ms, int? rows, bool timedOut)? onLoad;
  final int Function() _clock;
  final _loaded = HashMap<int, DanmakuSegment>();
  final _loading = <int, _SegmentRequest>{};
  final _retries = <int, ({int attempt, int after})>{};
  int? _current;
  int? _deferred;
  bool _closed = false;

  void _focus(int index) {
    if (_current == index) return;
    _current = index;
    _deferred = null;
    _loaded.removeWhere((key, _) => (key - index).abs() > 1);
    _retries.removeWhere((key, _) => (key - index).abs() > 1);
    // A long seek should not wait behind two stale network requests.
    // Keep a request explicitly opened by the danmaku list.
    _loading.forEach((key, pending) {
      if (!pending.manual &&
          (key - index).abs() > 1 &&
          !pending.token.isCancelled) {
        pending.token.cancel();
      }
    });
  }

  Future<DanmakuSegment?>? load(int index, {bool manual = false}) {
    if (_closed || index < 0) return null;
    if (_loaded[index] case final segment?) return Future.value(segment);
    if (_loading[index] case final pending? when !pending.token.isCancelled) {
      if (manual) pending.manual = true;
      return pending.result;
    }
    if (!manual) {
      if (!_canRequest(index)) return null;
      if (_loading.values.where((r) => !r.manual).length >= 2) {
        if (_current == index) _deferred = index;
        return null;
      }
    }
    if (_deferred == index) _deferred = null;
    final request = _loading[index] = _SegmentRequest(manual);
    return request.result = _request(index, request);
  }

  bool _canRequest(int index) => (_retries[index]?.after ?? 0) <= _clock();

  Future<DanmakuSegment?> _request(int index, _SegmentRequest request) async {
    final start = _clock();
    bool timedOut = false;
    DanmakuSegment? data;
    try {
      final pending = Future.any<DanmakuSegment?>([
        Future.sync(() => fetch(index, request.token)),
        request.token.whenCancel.then<DanmakuSegment?>((_) => null),
      ]);
      final limit = loadTimeout;
      data = limit == null
          ? await pending
          : await pending.timeout(
              limit,
              onTimeout: () {
                timedOut = true;
                request.token.cancel();
                return null;
              },
            );
    } catch (_) {
      // A bad segment must not stop subsequent segments or playback.
    } finally {
      if (identical(_loading[index], request)) _loading.remove(index);
      // Coalesce fast seeks. Refill the freed slot even when the player is
      // paused and there won't be another position tick.
      if (_deferred case final int next when !_closed) {
        _deferred = null;
        load(next);
      }
    }
    if (_closed || (request.token.isCancelled && !timedOut)) return null;
    onLoad?.call(index, _clock() - start, data?.rows.length, timedOut);
    if (_current != null && (index - _current!).abs() <= 1) {
      if (data != null) {
        _retries.remove(index);
        _loaded[index] = data;
      } else {
        final attempt = math.min(4, (_retries[index]?.attempt ?? -1) + 1);
        _retries[index] = (
          attempt: attempt,
          after: _clock() + (2000 << attempt),
        );
      }
    }
    return data;
  }

  void prime(int milliseconds) {
    if (_closed || milliseconds < 0) return;
    final index = DmUtils.calcSegment(milliseconds);
    _focus(index);
    load(index);
  }

  List<DanmakuElem>? at(int milliseconds, {required int duration}) {
    if (_closed || milliseconds < 0) return null;
    final index = DmUtils.calcSegment(milliseconds);
    _focus(index);
    final segment = _loaded[index];
    if (segment == null) {
      load(index);
      return null;
    }
    final next = (index + 1) * DmUtils.segLength;
    if (next < duration &&
        next - milliseconds <= 12000 &&
        !_loaded.containsKey(index + 1)) {
      load(index + 1);
    }
    return segment.buckets[milliseconds ~/ 100];
  }

  void dispose() {
    _closed = true;
    _loaded.clear();
    _retries.clear();
    for (final request in _loading.values) {
      if (!request.token.isCancelled) request.token.cancel();
    }
    _loading.clear();
  }
}

/// The downloader saves a single DmSegMobileReply for every episode. Index its
/// repeated elems field without keeping an entire film's protobuf objects alive.
/// The byte views share one file buffer. Decode only the requested six minutes.
class OfflineDanmaku {
  OfflineDanmaku.fromBytes(Uint8List bytes) {
    final input = CodedBufferReader(bytes);
    while (!input.isAtEnd()) {
      final tag = input.readTag();
      // DmSegMobileReply.elems is field 1 (length-delimited).
      if (tag != 0x0a) {
        if (!input.skipField(tag)) break;
        continue;
      }
      final data = input.readBytesAsView();
      final row = CodedBufferReader(data);
      int progress = 0;
      while (!row.isAtEnd()) {
        final field = row.readTag();
        // DanmakuElem.progress is field 2 (int32 milliseconds).
        if (field == 0x10) {
          progress = row.readInt32();
          break;
        }
        if (!row.skipField(field)) break;
      }
      if (progress < 0) continue;
      (_parts[DmUtils.calcSegment(progress)] ??= []).add(data);
    }
  }

  final _parts = <int, List<Uint8List>>{};

  static Future<OfflineDanmaku?> read(String path) => Isolate.run(() async {
    final file = File(path);
    if (!file.existsSync()) return null;
    final bytes = await file.readAsBytes();
    return bytes.isEmpty ? null : OfflineDanmaku.fromBytes(bytes);
  });

  Future<List<DanmakuElem>> rows(int index, {CancelToken? token}) async {
    final part = _parts[index];
    if (part == null) return const [];
    final rows = <DanmakuElem>[];
    for (var i = 0; i < part.length; i++) {
      if (i % 256 == 0) {
        if (i > 0) await Future<void>.delayed(Duration.zero);
        if (token != null && token.isCancelled) return const [];
      }
      rows.add(DanmakuElem.fromBuffer(part[i]));
    }
    return rows;
  }
}
