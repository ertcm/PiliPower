import 'dart:async';

/// Coalesces identical work across visible replies. Requests belonging only to
/// disposed cells are skipped; reset() also invalidates in-flight results.
class ReplyWorkQueue<K extends Object, V extends Object> {
  ReplyWorkQueue(
    this.run, {
    this.batch = 8,
    this.parallel = 1,
    this.cacheSize = 256,
    this.capacity = 96,
    this.delay = const Duration(milliseconds: 12),
  });

  final Future<List<V?>?> Function(List<K> keys) run;
  final int batch, parallel, cacheSize, capacity;
  final Duration delay;
  final _jobs = <K, _Job<V>>{};
  final _cache = <K, V>{};
  Timer? _timer;
  int _running = 0;

  V? cached(K key) => _cache[key];

  Future<V?> request(K key, bool Function() live) {
    if (!live()) return Future.value();
    final value = _cache.remove(key);
    if (value != null) {
      _cache[key] = value;
      return Future.value(value);
    }
    final previous = _jobs[key];
    if (previous != null) {
      previous.clients.add(live);
      return previous.result.future;
    }
    if (_jobs.length >= capacity) {
      _prune();
      if (_jobs.length >= capacity) return Future.value();
    }
    final job = _Job<V>()..clients.add(live);
    _jobs[key] = job;
    if (_running < parallel) _timer ??= Timer(delay, _start);
    return job.result.future;
  }

  void _prune() {
    _jobs.removeWhere((_, job) {
      job.clients.removeWhere((f) => !f());
      if (job.clients.isNotEmpty) return false;
      job.result.complete();
      return true;
    });
  }

  void _start() {
    _timer?.cancel();
    _timer = null;
    _prune();
    while (_running < parallel) {
      final active = Map.fromEntries(
        _jobs.entries.where((e) => !e.value.running).take(batch),
      );
      if (active.isEmpty) return;
      for (final job in active.values) {
        job.running = true;
      }
      _running++;
      unawaited(_run(active));
    }
  }

  Future<void> _run(Map<K, _Job<V>> active) async {
    List<V?>? values;
    try {
      values = await run(active.keys.toList(growable: false));
    } catch (_) {
      // Inference and avatar lookups are optional and must fail open.
    } finally {
      var i = 0;
      active.forEach((key, job) {
        final value = values?.length == active.length ? values![i] : null;
        i++;
        if (!identical(_jobs[key], job)) return;
        _jobs.remove(key);
        if (value != null && job.clients.any((f) => f())) {
          _cache[key] = value;
          if (_cache.length > cacheSize) _cache.remove(_cache.keys.first);
          job.result.complete(value);
        } else {
          job.result.complete();
        }
      });
      _running--;
      _start();
    }
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    for (final job in _jobs.values) {
      job.result.complete();
    }
    _jobs.clear();
    _cache.clear();
  }
}

class _Job<T> {
  final result = Completer<T?>();
  final clients = <bool Function()>[];
  bool running = false;
}
