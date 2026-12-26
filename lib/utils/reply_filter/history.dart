import 'dart:convert';

import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';

/// Soft hints only. A repeated observation of the same comment cannot
/// prolong an entry, and there is no persisted text, name or avatar.
class ReplyMemory {
  final _entries = <String, (int, String)>{};
  static const limit = 512;
  // A reset refreshes mounted cells. Ignore their old observations in this
  // session so a freshly forgotten UID is not immediately written back.
  final _dismissed = <int>{};
  List<(String, int)> get recent => [
    for (final e in _entries.entries) (e.key, e.value.$1),
  ].reversed.toList(growable: false);
  int get length => _entries.length;

  ReplyMemory([Object? raw]) {
    if (raw is! String || raw.length > 128 * 1024) return;
    try {
      final items = jsonDecode(raw);
      if (items is List) {
        for (final value in items.take(limit)) {
          if (value case [final String uid, final int at, final String id]) {
            if (ReplyFilterOptions.validUid(uid) && at > 0 && id.length <= 80) {
              _entries[uid] = (at, id);
            }
          }
        }
      }
    } on FormatException {
      // Ignore stale cache data.
    }
  }

  String encode() => jsonEncode([
    for (final e in _entries.entries) [e.key, e.value.$1, e.value.$2],
  ]);

  void expire(int now, int days) {
    final cutoff = now - Duration(days: days).inMilliseconds;
    _entries.removeWhere((_, value) => value.$1 <= cutoff || value.$1 > now);
  }

  bool known(String uid, String id, int now, int days) {
    final seen = _entries[uid];
    if (seen == null || seen.$2 == id) return false;
    final age = now - seen.$1;
    return age >= 0 && age < Duration(days: days).inMilliseconds;
  }

  bool learn(String uid, String id, int now) {
    if (!ReplyFilterOptions.validUid(uid) ||
        id.isEmpty ||
        _dismissed.contains(id.hashCode) ||
        _entries[uid]?.$2 == id) {
      return false;
    }
    _entries.remove(uid);
    _entries[uid] = (now, id);
    if (_entries.length > limit) _entries.remove(_entries.keys.first);
    return true;
  }

  void forget(String uid) {
    final removed = _entries.remove(uid);
    if (removed == null) return;
    _dismissed.add(removed.$2.hashCode);
    if (_dismissed.length > limit) _dismissed.remove(_dismissed.first);
  }

  void clear() {
    for (final uid in _entries.keys.toList()) {
      forget(uid);
    }
  }
}

/// A bounded rolling window, counted once per comment even after rebuilds.
class ReplyFilterStats {
  static const capacity = 4096;
  final _items = <String, (FilterSource, FilterAction?, bool)>{};
  int get total => _items.length;
  int get hits => _items.values.where((e) => e.$2 != null).length;
  int get reviews => _items.values.where((e) => e.$3).length;
  int count(FilterAction action) =>
      _items.values.where((e) => e.$2 == action).length;
  int from(FilterSource source) =>
      _items.values.where((e) => e.$1 == source && e.$2 != null).length;

  void record(String id, ReplyVerdict result) {
    if (id.isEmpty) return;
    _items[id] = (result.source, result.action, result.modelScore != null);
    if (_items.length > capacity) _items.remove(_items.keys.first);
  }

  void clear() => _items.clear();
}
