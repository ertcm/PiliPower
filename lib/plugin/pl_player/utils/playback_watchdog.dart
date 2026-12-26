import 'dart:async';

/// One timer per playing media item. Repeated player notifications do not
/// restart the deadline unless the media clock actually moves forward.
class PlaybackWatchdog {
  PlaybackWatchdog({
    required this.onRetry,
    required this.onExhausted,
    this.busy,
    this.timeout = const Duration(seconds: 12),
    this.failureDelay = const Duration(seconds: 2),
    this.maxRetries = 2,
  });

  final void Function(int attempt) onRetry;
  final void Function() onExhausted;
  final bool Function()? busy;
  final Duration timeout;
  final Duration failureDelay;
  final int maxRetries;
  Timer? _timer;
  int _position = 0;
  int _advanced = 0;
  int _attempt = 0;
  int _revision = 0;
  bool _active = false;
  bool _live = false;
  bool _buffering = false;
  int _bufferStarts = 0;
  bool _early = false;

  bool get active => _active;
  int get revision => _revision;

  void start({required int position, required bool live}) {
    stop();
    _position = position;
    _live = live;
    _active = true;
    _arm();
  }

  void stop() {
    _revision++;
    _timer?.cancel();
    _timer = null;
    _active = false;
    _buffering = false;
    _bufferStarts = 0;
    _early = false;
    _advanced = 0;
    _attempt = 0;
  }

  void position(int milliseconds) {
    if (!_active || milliseconds <= _position) return;
    final delta = milliseconds - _position;
    _position = milliseconds;
    // A seek, or a brief burst on a broken stream, must not refill the
    // automatic retry budget. Only sustained playback counts.
    if (_attempt > 0 && delta <= 2000) {
      _advanced += delta;
      if (_advanced >= 10000) {
        _attempt = 0;
        _advanced = 0;
      }
    }
  }

  void buffering(bool value) {
    if (!_active || _buffering == value) return;
    _buffering = value;
    // For VOD the media clock is authoritative. Some decoders toggle
    // buffering on every packet while the picture stays frozen.
    if (_live && value && ++_bufferStarts == 1 && !_early) _arm();
  }

  void failed({bool opening = false}) {
    if (!_active || _early) return;
    _arm(early: true, quick: opening && !_live);
  }

  void _arm({bool early = false, bool quick = false}) {
    _timer?.cancel();
    final current = _revision;
    final before = _position;
    _early = early;
    // A terminal open error has already waited for the network timeout.
    // Give validation requests a head start, without another two-second wait.
    const quickDelay = Duration(milliseconds: 550);
    final delay = quick && quickDelay < failureDelay
        ? quickDelay
        : failureDelay;
    _timer = Timer(early ? delay : timeout, () {
      if (!_active || current != _revision) return;
      _early = false;
      // An in-flight open has its own timeout and consumes one retry. Do not
      // charge it for a second attempt while we wait for the new URL.
      if (busy?.call() ?? false) {
        _arm();
        return;
      }
      // Live feeds may have no usable media clock. Only a player error
      // or an explicit buffering event is evidence that they have stalled.
      final repeatedBuffering = _bufferStarts >= 3;
      _bufferStarts = 0;
      if (_live && !_buffering && !early && !repeatedBuffering) {
        _attempt = 0;
        _advanced = 0;
        _arm();
        return;
      }
      if (_position > before) {
        _arm();
        return;
      }
      if (_attempt >= maxRetries) {
        stop();
        onExhausted();
        return;
      }
      _advanced = 0;
      _arm();
      onRetry(++_attempt);
    });
  }
}
