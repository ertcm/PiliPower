import 'dart:async';

import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';

/// One public connection for visible authors. A foreground profile visit has
/// priority over any older queued or in-flight background observation.
class AccountNoticeChecks {
  AccountNoticeChecks({
    this.fetch,
    this.cancel,
    int Function()? now,
    this.delay = const Duration(milliseconds: 350),
    this.interval = const Duration(milliseconds: 1200),
  }) : _now = now ?? _wallTime;

  final Future<AccountNotice> Function(String uid)? fetch;
  final void Function()? cancel;
  final Duration delay, interval;
  final int Function() _now;
  static int _wallTime() => DateTime.now().millisecondsSinceEpoch;
  static const _maxEntries = 1024;
  static const _maxWaiting = 32;
  final _cache = <String, (AccountNotice, int)>{};
  final _pending = <String, _ProfileJob>{};
  final _changes = StreamController<String>.broadcast();
  Stream<String> get changes => _changes.stream;
  Timer? _timer;
  _ProfileJob? _active;
  bool _closed = false;
  int _next = 0, _pausedUntil = 0, _failures = 0;

  AccountNotice? cached(String uid) {
    final pair = _cache[uid];
    if (pair == null) return null;
    final (result, saved) = pair;
    final age = _now() - saved;
    final ttl = switch (result) {
      .flagged => const Duration(hours: 6),
      .unmarked => const Duration(minutes: 30),
      _ => const Duration(minutes: 1),
    };
    if (age >= 0 && age < ttl.inMilliseconds) return result;
    _evict(uid);
    return null;
  }

  void _evict(String uid) {
    if (_cache.remove(uid)?.$1 == AccountNotice.flagged && !_closed) {
      _changes.add(uid);
    }
  }

  void _save(String uid, AccountNotice value) {
    final old = _cache.remove(uid)?.$1;
    _cache[uid] = (value, _now());
    if (_cache.length > _maxEntries) _evict(_cache.keys.first);
    if (value != old && (value == .flagged || old == .flagged)) {
      _changes.add(uid);
    }
  }

  // This is called only for the trusted pr_info field of a loaded space.
  void observe(String uid, String? content) {
    if (_closed || !ReplyFilterOptions.validUid(uid)) return;
    final result = OfficialAccountNotice.matches(content)
        ? AccountNotice.flagged
        : AccountNotice.unmarked;
    _pending.remove(uid)?.done.complete(result);
    _save(uid, result);
  }

  Future<AccountNotice> check(
    String uid,
    bool Function() live, {
    bool manual = false,
  }) {
    if (_closed || !ReplyFilterOptions.validUid(uid) || !live()) {
      return Future.value(AccountNotice.unavailable);
    }
    final existing = cached(uid);
    if (existing != null &&
        (!manual || existing == .flagged || existing == .unmarked)) {
      return Future.value(existing);
    }
    if (fetch == null) return Future.value(AccountNotice.unavailable);
    if (_pausedUntil > _now()) return Future.value(AccountNotice.limited);
    var job = _pending[uid];
    if (job == null) {
      if (_pending.length >= _maxWaiting) _prune();
      if (_pending.length >= _maxWaiting) {
        return Future.value(AccountNotice.unavailable);
      }
      job = _pending[uid] = _ProfileJob();
    }
    if (job.clients.length >= 8) {
      job.clients.removeWhere((previous) => !previous());
    }
    job.clients.add(live);
    job.priority |= manual;
    _schedule();
    return job.done.future;
  }

  void _prune() {
    _pending.removeWhere((uid, job) {
      if (identical(_active, job)) return false;
      job.clients.removeWhere((live) => !live());
      if (job.clients.isNotEmpty) return false;
      job.done.complete(AccountNotice.unavailable);
      return true;
    });
  }

  void _schedule() {
    if (_closed || _timer != null || _active != null || _pending.isEmpty) {
      return;
    }
    final remaining = (_next - _now()).clamp(0, interval.inMilliseconds);
    _timer = Timer(
      remaining > delay.inMilliseconds
          ? Duration(milliseconds: remaining)
          : delay,
      _start,
    );
  }

  void _start() {
    _timer = null;
    _prune();
    if (_closed || _pending.isEmpty) return;
    final first =
        _pending.entries.where((e) => e.value.priority).firstOrNull ??
        _pending.entries.first;
    _active = first.value;
    _next = _now() + interval.inMilliseconds;
    unawaited(_run(first.key, first.value));
  }

  Future<void> _run(String uid, _ProfileJob job) async {
    AccountNotice result;
    try {
      result = await fetch!(uid);
    } catch (_) {
      result = .unavailable;
    }
    if (!identical(_active, job)) return;
    _active = null;
    // A foreground visit may already have supplied newer data for this UID.
    if (identical(_pending[uid], job)) {
      _pending.remove(uid);
      if (result == .unavailable || result == .limited) {
        _failures++;
        if (result == .limited || _failures >= 3) {
          _pausedUntil = _now() + (result == .limited ? 300000 : 60000);
          _dropQueue();
          _failures = 0;
        }
      } else {
        _failures = 0;
      }
      if (job.clients.any((live) => live())) {
        _save(uid, result);
        job.done.complete(result);
      } else {
        job.done.complete(AccountNotice.unavailable);
      }
    }
    _schedule();
  }

  void _dropQueue() {
    _timer?.cancel();
    _timer = null;
    for (final job in _pending.values) {
      job.done.complete(AccountNotice.unavailable);
    }
    _pending.clear();
  }

  void reset({bool clear = false}) {
    _active = null;
    _dropQueue();
    cancel?.call();
    if (clear) {
      // Mounted replies may be kept alive under the settings route. Retire
      // these decisions too, without evaluating every other visible reply.
      if (!_closed && _changes.hasListener) {
        for (final entry in _cache.entries) {
          if (entry.value.$1 == AccountNotice.flagged) _changes.add(entry.key);
        }
      }
      _cache.clear();
    }
  }

  void dispose() {
    _closed = true;
    reset(clear: true);
    unawaited(_changes.close());
  }
}

class _ProfileJob {
  final done = Completer<AccountNotice>();
  final clients = <bool Function()>[];
  bool priority = false;
}
