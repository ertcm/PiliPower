import 'dart:async';

import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/persona.dart';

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

  final Future<ProfileCheck> Function(String uid)? fetch;
  final void Function()? cancel;
  final Duration delay, interval;
  final int Function() _now;
  static int _wallTime() => DateTime.now().millisecondsSinceEpoch;
  static const _maxEntries = 1024;
  static const _maxWaiting = 32;
  final _cache = <String, _CachedProfile>{};
  final _pending = <String, _ProfileJob>{};
  final _changes = StreamController<String>.broadcast();
  Stream<String> get changes => _changes.stream;
  Timer? _timer;
  _ProfileJob? _active;
  bool _closed = false;
  int _next = 0, _pausedUntil = 0, _failures = 0;

  AccountNotice? cached(String uid) => report(uid)?.notice;

  PersonaEvidence? evidence(String uid) {
    if (report(uid)?.traits == null) return null;
    return _cache[uid]?.history?.evidence;
  }

  // Called only after the same visibility and protection checks as a lookup.
  void observeReply(String uid, String id, String text) {
    if (!_closed &&
        report(uid)?.traits != null &&
        _cache[uid]?.history?.observe(id, text) == true) {
      _changes.add(uid);
    }
  }

  void forgetHistory([String? uid]) {
    if (uid == null) {
      for (final entry in _cache.values) {
        entry.history?.clear();
      }
    } else {
      _cache[uid]?.history?.clear();
    }
  }

  ProfileCheck? report(String uid) {
    final cached = _cache[uid];
    if (cached == null) return null;
    final result = cached.profile;
    final now = _now();
    bool fresh(int at, int minutes) =>
        now >= at && now - at < minutes * Duration.millisecondsPerMinute;
    if (!result.valid) {
      if (fresh(cached.noticeAt, 1)) return result;
      _evict(uid);
      return null;
    }

    // A visit may supply just the notice or just the bio. Neither is a
    // refresh of the other, so expire the two observations independently.
    final official = result.notice == .flagged || result.notice == .unmarked;
    final keepNotice =
        official &&
        fresh(cached.noticeAt, result.notice == .flagged ? 360 : 30);
    final keepBio = result.hasBio && fresh(cached.bioAt, 30);
    if (!keepNotice && !keepBio) {
      _evict(uid);
      return null;
    }
    if (official == keepNotice && result.hasBio == keepBio) return result;
    final remaining = ProfileCheck(
      keepNotice ? result.notice : .unavailable,
      traits: keepBio ? result.traits : null,
      hasBio: keepBio,
    );
    _save(uid, remaining, noticeAt: cached.noticeAt, bioAt: cached.bioAt);
    return remaining;
  }

  void _evict(String uid) {
    if (_cache.remove(uid)?.profile.affectsReplies == true && !_closed) {
      _changes.add(uid);
    }
  }

  void _save(String uid, ProfileCheck value, {int? noticeAt, int? bioAt}) {
    final previous = _cache.remove(uid);
    final old = previous?.profile;
    final traits = value.traits;
    final history = traits == null
        ? null
        : traits == old?.traits
        ? previous?.history
        : PersonaHistory(traits);
    final now = _now();
    _cache[uid] = (
      profile: value,
      noticeAt: noticeAt ?? now,
      bioAt: bioAt ?? now,
      history: history,
    );
    if (_cache.length > _maxEntries) _evict(_cache.keys.first);
    if (old?.traits != traits ||
        (old?.notice == AccountNotice.flagged) !=
            (value.notice == AccountNotice.flagged)) {
      _changes.add(uid);
    }
  }

  // A missing pr_info field is distinct from an explicit empty field.
  void observe(
    String uid,
    String? content, {
    String? name,
    String? bio,
    bool hasNotice = true,
  }) {
    if (_closed || !ReplyFilterOptions.validUid(uid)) return;
    if (!hasNotice && bio == null) return;
    final prior = report(uid);
    final cached = _cache[uid];
    final result = !hasNotice
        ? prior?.valid == true
              ? prior!.notice
              : AccountNotice.unavailable
        : OfficialAccountNotice.matches(content)
        ? AccountNotice.flagged
        : AccountNotice.unmarked;
    final value = ProfileCheck(
      result,
      traits: bio == null ? prior?.traits : PersonaRules.analyze(name, bio),
      hasBio: bio != null ? bio.length <= 512 : prior?.hasBio == true,
    );
    if (!value.valid) return;
    _pending.remove(uid)?.done.complete(result);
    _save(
      uid,
      value,
      noticeAt: hasNotice ? null : cached?.noticeAt,
      bioAt: bio == null ? cached?.bioAt : null,
    );
  }

  Future<AccountNotice> check(
    String uid,
    bool Function() live, {
    bool manual = false,
  }) {
    if (_closed || !ReplyFilterOptions.validUid(uid) || !live()) {
      return Future.value(AccountNotice.unavailable);
    }
    final existing = report(uid);
    if (existing != null && (!manual || existing.valid)) {
      return Future.value(existing.notice);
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
    ProfileCheck report;
    try {
      report = await fetch!(uid);
    } catch (_) {
      report = const ProfileCheck(.unavailable);
    }
    final result = report.notice;
    if (!identical(_active, job)) return;
    _active = null;
    // A foreground visit may already have supplied newer data for this UID.
    if (identical(_pending[uid], job)) {
      _pending.remove(uid);
      if (!report.valid) {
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
        _save(uid, report);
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
        for (final MapEntry(:key, :value) in _cache.entries) {
          if (value.profile.affectsReplies) _changes.add(key);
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

typedef _CachedProfile = ({
  ProfileCheck profile,
  int noticeAt,
  int bioAt,
  PersonaHistory? history,
});

class _ProfileJob {
  final done = Completer<AccountNotice>();
  final clients = <bool Function()>[];
  bool priority = false;
}
