import 'dart:ui' show Offset;

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:canvas_danmaku/models/danmaku_item.dart';
import 'package:canvas_danmaku/models/danmaku_option.dart';
import 'package:flutter/foundation.dart'
    show ValueChanged, VoidCallback, ValueGetter;

class DanmakuController<T> {
  final bool Function(DanmakuContentItem<T>) addDanmaku;
  final ValueChanged<DanmakuOption> updateOption;
  final VoidCallback pause;
  final VoidCallback resume;
  final VoidCallback clear;
  final ValueGetter<DanmakuOption> getOption;
  final ValueGetter<bool> isRunning;
  final Iterable<(double, DanmakuItem<T>)> Function(Offset) findDanmaku;
  final (double, DanmakuItem<T>)? Function(Offset) findSingleDanmaku;
  final ValueGetter<int> getTrackCount;

  final List<List<DanmakuItem<T>>> scrollDanmaku;
  final List<DanmakuItem<T>?> staticDanmaku;
  final List<DanmakuItem<T>> specialDanmaku;
  final VoidCallback? onRejectedBeforePaint;

  /// Undo provisional placement only while the incoming item is still last.
  bool rejectBeforePaint(int lane, DanmakuItem<T> incoming) {
    final items = scrollDanmaku[lane];
    if (incoming.drawTick != null || !identical(items.lastOrNull, incoming)) {
      return false;
    }
    items.removeLast().dispose();
    onRejectedBeforePaint?.call();
    return true;
  }

  DanmakuOption get option => getOption();

  bool get running => isRunning();

  int get trackCount => getTrackCount();

  DanmakuController({
    this.onRejectedBeforePaint,
    required this.addDanmaku,
    required this.updateOption,
    required this.pause,
    required this.resume,
    required this.clear,
    required this.getOption,
    required this.isRunning,
    required this.findDanmaku,
    required this.findSingleDanmaku,
    required this.getTrackCount,
    required this.scrollDanmaku,
    required this.staticDanmaku,
    required this.specialDanmaku,
  });
}
