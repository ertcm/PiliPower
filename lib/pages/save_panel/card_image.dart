import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show MethodChannel;

enum CardAction { share, save, saveAndShare }

abstract final class CardImage {
  static const _channel = MethodChannel('pilipower/cards');

  // Keep normal cards at 3x. A long reply chain can exceed the GPU's
  // maximum texture dimension at that resolution.
  static double pixelRatio(Size size) {
    if (size.isEmpty || !size.isFinite) {
      throw ArgumentError('Empty image');
    }
    return math.min(
      3.0,
      math.min(
        8192 / size.longestSide,
        math.sqrt(12000000 / (size.width * size.height)),
      ),
    );
  }

  static Future<Uint8List> capture(RenderRepaintBoundary boundary) async {
    final image = await boundary.toImage(pixelRatio: pixelRatio(boundary.size));
    try {
      final data = await image.toByteData(format: .png);
      if (data == null || data.lengthInBytes == 0) {
        throw StateError('Empty PNG');
      }
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  }

  static Future<void> sharePng(Uint8List bytes) async {
    if (bytes.isEmpty) throw ArgumentError('Empty PNG');
    await _channel.invokeMethod<void>('sharePng', bytes);
  }

  static Future<void> shareAlbum(String? value) async {
    final uri = value == null ? null : Uri.tryParse(value);
    if (uri == null || uri.scheme != 'content' || uri.authority != 'media') {
      throw ArgumentError('Missing album image');
    }
    await _channel.invokeMethod<void>('shareAlbum', value);
  }
}
