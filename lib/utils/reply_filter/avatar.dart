// Adapted from QingMu's B站鱼灾抑制器 1.0.0 (MIT).
// See assets/licenses/reply_filter.txt. Only a 64-bit difference hash is saved.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:PiliPlus/utils/reply_filter/options.dart';

class AvatarSignals {
  const AvatarSignals(this.hash, this.blue, this.vivid);
  final String hash;
  final double blue, vivid;
  bool get blueDominant => blue >= .50 && vivid >= .10;

  // Flat-colour placeholders all have a zero hash, independent of their hue.
  bool get useful => hash != '0000000000000000' && hash != 'ffffffffffffffff';
  bool resembles(Iterable<String> samples) =>
      useful && samples.any((s) => distance(hash, s) <= 6);

  static int distance(String a, String b) {
    if (!ReplyFilterOptions.validHash(a) || !ReplyFilterOptions.validHash(b)) {
      return 65;
    }
    const bits = [0, 1, 1, 2, 1, 2, 2, 3, 1, 2, 2, 3, 2, 3, 3, 4];
    var count = 0;
    for (var i = 0; i < 16; i++) {
      count += bits[int.parse(a[i], radix: 16) ^ int.parse(b[i], radix: 16)];
    }
    return count;
  }

  static Uri? thumbnail(String src) {
    final url = Uri.tryParse(src.startsWith('//') ? 'https:$src' : src);
    if (url == null ||
        !['http', 'https'].contains(url.scheme) ||
        url.hasPort ||
        url.userInfo.isNotEmpty ||
        !url.host.endsWith('.hdslb.com') ||
        !RegExp(
          r'^/bfs/face/[a-zA-Z0-9_/-]+\.(?:jpg|jpeg|png|webp|gif)(?:@[^/]*)?$',
          caseSensitive: false,
        ).hasMatch(url.path)) {
      return null;
    }
    return Uri.https(url.host, '${url.path.split('@').first}@64w_64h_1c.webp');
  }

  static AvatarSignals scan(Uint8List rgba, int width, int height) {
    if (width < 9 ||
        height < 8 ||
        width > 128 ||
        height > 128 ||
        rgba.length != width * height * 4) {
      throw const FormatException('头像尺寸无效');
    }
    var total = 0, colour = 0, blue = 0, vivid = 0;
    final cells = List<int>.filled(72, 0);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final i = (y * width + x) * 4;
        final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
        var gray = 255;
        if (rgba[i + 3] >= 128) {
          total++;
          gray = (.299 * r + .587 * g + .114 * b).round();
          final hi = math.max(r, math.max(g, b));
          final lo = math.min(r, math.min(g, b));
          final v = hi / 255;
          final s = hi == 0 ? 0.0 : (hi - lo) / hi;
          final delta = hi - lo;
          final hue = delta == 0
              ? 0.0
              : (60 *
                        (hi == r
                            ? (g - b) / delta
                            : hi == g
                            ? 2 + (b - r) / delta
                            : 4 + (r - g) / delta)) %
                    360;
          final isBlue = hue >= 185 && hue <= 275;
          if (v > .10 && !(v >= .9 && s <= .12)) {
            colour++;
            if (isBlue) blue++;
          }
          if (isBlue && s >= .35 && v >= .25) vivid++;
        }
        // Area-weighted 9x8 grid with integer weights for deterministic dHash.
        final y0 = 8 * y, y1 = y0 + 8, x0 = 9 * x, x1 = x0 + 9;
        for (var row = y0 ~/ height; row <= (y1 - 1) ~/ height; row++) {
          final dy =
              math.min(y1, (row + 1) * height) - math.max(y0, row * height);
          for (var col = x0 ~/ width; col <= (x1 - 1) ~/ width; col++) {
            final dx =
                math.min(x1, (col + 1) * width) - math.max(x0, col * width);
            cells[row * 9 + col] += (gray * dx * dy).toInt();
          }
        }
      }
    }
    final hash = StringBuffer();
    var value = 0;
    for (var i = 0; i < 64; i++) {
      final pos = i + i ~/ 8;
      value = 2 * value + (cells[pos] > cells[pos + 1] ? 1 : 0);
      if (i % 4 == 3) {
        hash.write(value.toRadixString(16));
        value = 0;
      }
    }
    return AvatarSignals(
      hash.toString(),
      colour == 0 ? 0 : blue / colour,
      total == 0 ? 0 : vivid / total,
    );
  }
}
