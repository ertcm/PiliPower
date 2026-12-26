import 'dart:async';

import 'package:PiliPlus/plugin/pl_player/models/data_source.dart';
import 'package:dio/dio.dart' show CancelToken;

/// One bounded refresh per player. An episode change cancels even a loader
/// that is still waiting for a transport or account operation to complete.
final class PlayUrlRefresh {
  PlayUrlRefresh({
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 10),
    this.cooldown = const Duration(seconds: 20),
  }) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  final Duration timeout;
  final Duration cooldown;
  NetworkSource? _source;
  CancelToken? _token;
  Future<RenewedSource?>? _pending;
  DateTime? _retryAfter;

  bool due(DataSource source, {bool force = false}) =>
      source is NetworkSource &&
      source.refresh != null &&
      (force || source.expiredAt(_now().add(const Duration(seconds: 30)))) &&
      (!identical(source, _source) ||
          _pending != null ||
          _retryAfter == null ||
          !_now().isBefore(_retryAfter!));

  void reset() {
    _token?.cancel();
    _token = null;
    _source = null;
    _pending = null;
    _retryAfter = null;
  }

  Future<RenewedSource?> load(
    NetworkSource source,
    bool Function() current, {
    bool force = false,
  }) {
    if (!current() || !due(source, force: force)) return Future.value();
    if (identical(source, _source) && _pending != null) return _pending!;
    reset();
    _source = source;
    final token = _token = CancelToken();
    bool valid() => !token.isCancelled && identical(token, _token) && current();
    Future<RenewedSource?> request() async {
      try {
        final next = await Future.any<RenewedSource?>([
          Future.sync(() => source.refresh!(token, valid)),
          token.whenCancel.then<RenewedSource?>((_) => null),
        ]).timeout(timeout);
        if (!valid() ||
            next == null ||
            !next.current() ||
            next.source.expiredAt(_now())) {
          return null;
        }
        return next;
      } catch (_) {
        return null;
      } finally {
        if (identical(token, _token)) {
          _retryAfter = _now().add(cooldown);
          _pending = null;
          // Only the address lookup needs this token, not the subsequent open.
          token.cancel();
        }
      }
    }

    return _pending = request();
  }
}

/// Opening a replacement stream can take several seconds. The last explicit
/// seek wins. A pause during a late native play is honoured before returning.
final class ReopenIntent {
  ReopenIntent(this.openedSeek);
  final int openedSeek;

  Future<bool> settle({
    required bool Function() current,
    required bool Function() playRequested,
    required int Function() seekRevision,
    required Future<void> Function() seekLatest,
    required void Function(int) applied,
    required Future<void> Function() play,
    required Future<void> Function() pause,
  }) async {
    var seek = openedSeek;
    final wait = Stopwatch()..start();
    while (current() && seek != seekRevision()) {
      if (wait.elapsed > const Duration(seconds: 5)) {
        throw TimeoutException('Seek changed during media replacement');
      }
      seek = seekRevision();
      await seekLatest().timeout(const Duration(seconds: 4));
    }
    if (!current()) return false;
    applied(seek);
    if (!playRequested()) return false;
    await play().timeout(const Duration(seconds: 4));
    if (!current()) return false;
    if (!playRequested()) {
      await pause().timeout(const Duration(seconds: 4));
      return false;
    }
    return true;
  }
}
