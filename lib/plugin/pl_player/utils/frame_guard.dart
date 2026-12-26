import 'dart:async';

import 'package:flutter/services.dart';

/// Android samples only the video texture, not the Flutter scene or danmaku.
/// Unknown telemetry is never evidence of a broken decoder.
class FrameGuard {
  static const _channel = MethodChannel('com.alexmercerind/media_kit_video');
  static Future<int?> read(int handle) async {
    try {
      return await _channel
          .invokeMethod<int>('VideoOutput.FrameTimestamp', {
            'handle': handle.toString(),
          })
          .timeout(const Duration(milliseconds: 450));
    } on Exception {
      return null;
    }
  }

  int _confirmed = 0, _lastTime = 0, _still = 0, _healthy = 0;
  int? _lastStamp;
  int get confirmed => _confirmed;
  bool get hold => _lastStamp != null && (_healthy == 0 || _still >= 1500);
  bool get stable => _healthy >= 10000;
  void reset(int position) {
    _lastTime = _still = _healthy = 0;
    _lastStamp = null;
    _confirmed = position;
  }

  /// Return true once for each expired deadline. Ignore long sampling gaps
  /// (suspend/resume) and starvation after an established first frame.
  bool sample({
    required int now,
    required int? stamp,
    required int position,
    required int ahead,
    required bool buffering,
  }) {
    if (stamp == null) {
      reset(position);
      return false;
    }
    final previous = _lastStamp;
    final dt = now - _lastTime;
    _lastTime = now;
    _lastStamp = stamp;
    if (previous == null || dt <= 0 || dt > 2500) {
      _still = 0;
      return false;
    }
    if (stamp != previous && stamp != 0) {
      _confirmed = position;
      _still = 0;
      _healthy += dt;
      return false;
    }
    if (ahead < 3000 && (buffering || position <= _confirmed + 500)) {
      _still = 0;
      return false;
    }
    _still += dt;
    if (_still < (_healthy == 0 ? 10000 : 8000)) return false;
    _still = 0;
    return true;
  }
}

class FrameRecoveryBudget {
  int _used = 0;
  bool take() {
    if (_used >= 2) return false;
    _used++;
    return true;
  }
}
