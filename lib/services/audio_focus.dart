import 'package:synchronized/synchronized.dart';

/// Audio and video use one platform session. Invalidate ownership immediately,
/// but serialize calls to the platform, including a grant still in flight.
class AudioFocus {
  AudioFocus(this._setActive);
  final Future<bool> Function(bool) _setActive;
  final _lock = Lock();
  Object? _owner;
  int _revision = 0;
  bool _active = false;

  // A missing or failing native session must not abort media preparation
  // or surface as an unhandled error from an unawaited player callback.
  Future<bool> _activate(bool active) async {
    try {
      return await _setActive(active);
    } on Exception {
      return false;
    }
  }

  Future<bool> acquire(Object owner) {
    final revision = ++_revision;
    _owner = owner;
    return _lock.synchronized(() async {
      if (revision != _revision) return false;
      final granted = await _activate(true);
      if (granted) _active = true;
      return granted && revision == _revision;
    });
  }

  Future<void> release(Object owner) async {
    if (!identical(owner, _owner)) return;
    _owner = null;
    ++_revision;
    await _lock.synchronized(() async {
      if (_owner != null || !_active) return;
      if (await _activate(false)) _active = false;
    });
  }
}
