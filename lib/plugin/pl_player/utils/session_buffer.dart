import 'dart:async' show Timer;

/// Absolute end of the current demuxer window, as shown to system controls.
/// Playback progress drives normal updates. A paused or stalled player can
/// still receive data, so coalesce cache events without polling the player.
final class SessionBuffer {
  Duration _end = Duration.zero;
  Timer? _pending;

  void update(Duration end, {void Function()? onIdle}) {
    _end = end;
    if (onIdle == null || _pending != null) return;
    _pending = Timer(const Duration(milliseconds: 500), () {
      _pending = null;
      onIdle();
    });
  }

  /// An unknown or older endpoint means zero *ahead* of the current frame.
  Duration at(Duration position, Duration duration) {
    if (_end <= position) return position;
    if (duration > Duration.zero && _end > duration) {
      return duration < position ? position : duration;
    }
    return _end;
  }

  /// Invalidate both backward and forward seeks, reopens and owner changes.
  void reset() {
    _pending?.cancel();
    _pending = null;
    _end = Duration.zero;
  }
}
