import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/services.dart';

typedef TvDmLayout = ({
  Size size,
  int rows,
  int directHeight,
  double dimTop,
  double dimBottom,
  double scale,
  double opacity,
  double row,
  DanmakuOption option,
});

/// One native texture per player route. No position callbacks or per-vsync
/// platform messages. Scripted items continue to use the Flutter overlay.
class TvNativeDanmaku {
  TvNativeDanmaku(this.onReady, this.onFailure) {
    if (_sessions.isEmpty) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'failed') _sessions[call.arguments]?._fail();
      });
    }
  }

  static const _channel = MethodChannel('pilipower/danmaku');
  static final _sessions = <int, TvNativeDanmaku>{};

  static const tracing = bool.fromEnvironment('power.trace');

  static void canvas(Map<String, int> counts, bool hud) {
    if (!tracing) return;
    _channel.invokeMethod<void>('canvas', {...counts, 'hud': hud}).ignore();
  }

  static void playback(int state, bool buffering, bool controls, [int? pts]) {
    if (!tracing) return;
    _channel.invokeMethod<void>('playback', {
      'state': state,
      'buffering': buffering,
      'controls': controls,
      'pts': pts,
    }).ignore();
  }

  static void reportFallback(int part) {
    if (!tracing) return;
    _channel.invokeMethod<void>('segment', {
      'part': part,
      'web': true,
    }).ignore();
  }

  static void reportWeb(
    int part,
    int status,
    int size,
    bool text,
    String encoding,
  ) {
    if (!tracing) return;
    _channel.invokeMethod<void>('segment', {
      'part': part,
      'status': status,
      'bytes': size,
      'text': text,
      'encoding': encoding.trim().toLowerCase(),
    }).ignore();
  }

  // A segment can finish before the renderer has a texture ID. Report it
  // independently of that lifecycle. Never send video IDs or message text.
  static void reportSegment(int index, int ms, int? rows, bool timedOut) {
    if (!tracing) return;
    _channel.invokeMethod<void>('segment', {
      'part': index + 1,
      'ms': ms,
      'rows': rows,
      'timeout': timedOut,
    }).ignore();
  }

  final VoidCallback onReady;
  final VoidCallback onFailure;
  bool _disposed = false;
  bool _paused = false;
  bool _suspended = false;
  int? _id;
  int? get textureId => _id;
  TvDmLayout? _layout;

  static Map<String, Object> _config(TvDmLayout layout) {
    final o = layout.option;
    final size = layout.size;
    return {
      'width': size.width,
      'height': size.height,
      'scale': layout.scale,
      'opacity': layout.opacity,
      'row': layout.row,
      'rows': layout.rows,
      'directHeight': layout.directHeight,
      'dimTop': layout.dimTop,
      'dimBottom': layout.dimBottom,
      'font': o.fontSize,
      'weight': o.fontWeight,
      'stroke': o.strokeWidth,
      'duration': o.durationInMilliseconds,
      'staticDuration': o.staticDurationInMilliseconds,
      'fixed': o.scrollFixedVelocity,
      'massive': o.massiveMode,
      'staticToScroll': o.static2Scroll,
      'hideScroll': o.hideScroll,
      'hideTop': o.hideTop,
      'hideBottom': o.hideBottom,
    };
  }

  void configure(TvDmLayout layout) {
    final last = _layout;
    if (_disposed || last == layout && !_suspended) return;
    _suspended = false;
    _layout = layout;
    if (last == null) {
      unawaited(_open(layout));
    } else if (_id != null) {
      unawaited(_send('configure', _config(layout)));
    }
  }

  void suspendOutput() {
    if (_disposed || _suspended) return;
    pause(true);
    final layout = _layout;
    if (layout == null || layout.directHeight == 0) return;
    _suspended = true;
    if (_id != null) unawaited(_send('configure', _suspendedConfig(layout)));
  }

  static Map<String, Object> _suspendedConfig(TvDmLayout layout) =>
      _config(layout)
        ..['directHeight'] = 0
        ..['dimTop'] = 0.0;

  Future<void> _open(TvDmLayout initial) async {
    try {
      final id = await _channel.invokeMethod<int>('create', _config(initial));
      if (id == null || id < 0) return _fail();
      _id = id;
      if (_disposed) {
        await _send('dispose');
        return;
      }
      _sessions[id] = this;
      if (_suspended) {
        unawaited(_send('configure', _suspendedConfig(_layout!)));
      } else if (_layout != initial) {
        unawaited(_send('configure', _config(_layout!)));
      }
      if (_paused) unawaited(_send('pause'));
      onReady();
    } on Exception {
      _fail();
    }
  }

  Future<void> _send(String method, [Map<String, Object>? data]) async {
    if (_id == null || _disposed && method != 'dispose') return;
    try {
      await _channel.invokeMethod<void>(method, {'id': _id, ...?data});
    } on Exception {
      _fail();
    }
  }

  void pause(bool value) {
    if (_paused == value) return;
    _paused = value;
    unawaited(_send(value ? 'pause' : 'resume'));
  }

  int _seq = 0;
  final _sent = <int, DanmakuContentItem<dynamic>>{};
  int _remember(DanmakuContentItem<dynamic> item) {
    if (_sent.length >= 1024) _sent.remove(_sent.keys.first);
    _sent[++_seq] = item;
    return _seq;
  }

  Future<DanmakuContentItem<dynamic>?> hit(Offset point) async {
    if (_disposed || _id == null || _sent.isEmpty) return null;
    try {
      final key = await _channel
          .invokeMethod<int>('hit', {
            'id': _id,
            'x': point.dx,
            'y': point.dy,
          })
          .timeout(const Duration(milliseconds: 100));
      return _disposed ? null : _sent[key];
    } on Exception {
      return null;
    }
  }

  void add(Iterable<DanmakuContentItem<dynamic>> pending) {
    unawaited(
      _send('add', {
        'items': [
          for (final item in pending)
            [
              item.text,
              item.color.toARGB32(),
              item.type.index,
              item.selfSend,
              item.isColorful,
              item.count ?? 0,
              _remember(item),
            ],
        ],
      }),
    );
  }

  void clear() {
    _sent.clear();
    unawaited(_send('clear'));
  }

  void _fail() {
    if (_disposed) return;
    dispose();
    onFailure();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _sent.clear();
    _sessions.remove(_id);
    unawaited(_send('dispose'));
  }
}
