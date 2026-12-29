import 'package:canvas_danmaku/base_danmaku_painter.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:canvas_danmaku/models/danmaku_item.dart';
import 'package:canvas_danmaku/models/danmaku_viewport.dart';
import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter/rendering.dart' show Canvas, Size, CustomPainter;

final class StaticDanmakuPainter extends CustomPainter {
  final DanmakuViewport? viewport;
  final int count;
  final double opacity;
  late final _paint = BaseDanmakuPainter.imagePaint(opacity);
  final double trackHeight;
  final List<DanmakuItem?> danmakuItems;
  final Map<DanmakuItemType, DanmakuItem> selfOverflow;
  final double staticDurationInMilliseconds;
  final double fontSize;
  final int fontWeight;
  final double strokeWidth;
  final int tick;
  final int Function()? currentTick;

  StaticDanmakuPainter({
    this.viewport,
    this.opacity = 1,
    required this.count,
    required this.trackHeight,
    required this.danmakuItems,
    this.selfOverflow = const {},
    required this.staticDurationInMilliseconds,
    required this.fontSize,
    required this.fontWeight,
    required this.strokeWidth,
    required this.tick,
    this.currentTick,
    Listenable? changes,
  }) : super(repaint: changes);

  @override
  void paint(Canvas canvas, Size size) {
    final now = currentTick?.call() ?? tick;
    for (int i = 0; i < danmakuItems.length; i++) {
      final item = danmakuItems[i];
      if (item != null) {
        item
          ..drawTick ??= now
          ..drawParagraphIfNeeded(
            fontSize,
            fontWeight,
            strokeWidth,
          )
          ..xPosition = (size.width - item.width) / 2;

        BaseDanmakuPainter.paintImg(
          canvas,
          item,
          item.xPosition,
          trackHeight * i,
          viewport,
          _paint,
        );
      }
    }
    if (danmakuItems.isEmpty || selfOverflow.isEmpty) return;
    // Keep the normal row and its lifetime intact. Prefer blank space beside
    // the existing line. With no lateral space, paint the local echo last.
    for (final item in selfOverflow.values) {
      final top = item.content.type == DanmakuItemType.top;
      final row = top ? 0 : danmakuItems.length - 1;
      final occupied = danmakuItems[row];
      item
        ..drawTick ??= now
        ..drawParagraphIfNeeded(fontSize, fontWeight, strokeWidth);
      final gap = occupied == null ? 0.0 : occupied.xPosition;
      item.xPosition = gap >= item.width + 8
          ? top
                ? gap - item.width - 4
                : size.width - gap + 4
          : (size.width - item.width) / 2;
      BaseDanmakuPainter.paintImg(
        canvas,
        item,
        item.xPosition,
        trackHeight * row,
        viewport,
        _paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant StaticDanmakuPainter oldDelegate) =>
      oldDelegate.viewport != viewport ||
      oldDelegate.opacity != opacity ||
      oldDelegate.trackHeight != trackHeight ||
      oldDelegate.count != count ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.fontWeight != fontWeight ||
      oldDelegate.strokeWidth != strokeWidth;
}
