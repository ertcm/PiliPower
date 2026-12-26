import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/stream.dart';

class Playurl {
  late List<Stream> stream;

  Playurl({
    required this.stream,
  });

  Playurl.fromJson(Map<String, dynamic> json) {
    final liveQn = <LiveQuality>[];
    if (json['g_qn_desc'] case final List rows) {
      for (final item in rows.whereType<Map<String, dynamic>>()) {
        final qn = int.tryParse(item['qn'].toString());
        if (qn != null && qn > 0) {
          liveQn.add(
            LiveQuality(
              qn,
              item['desc']?.toString() ?? LiveQuality.fromCode(qn).desc,
            ),
          );
        }
      }
    }
    final rows = json['stream'];
    stream = rows is List
        ? rows
              .whereType<Map<String, dynamic>>()
              .map((item) => Stream.fromJson(item, liveQn))
              .where((stream) => stream.format.isNotEmpty)
              .toList()
        : [];
  }

  /// Keep the closest existing match without carrying indices across rooms.
  (int, int, int)? preferred(List? saved) {
    if (stream.isEmpty) return null;
    var best = (0, 0, 0);
    if (saved == null || saved.length < 3) return best;
    var score = 0;
    for (final (i, candidate) in stream.indexed) {
      if (candidate.protocolName != saved[0]) continue;
      if (score == 0) {
        best = (i, 0, 0);
        score = 1;
      }
      for (final (j, format) in candidate.format.indexed) {
        if (format.formatName != saved[1]) continue;
        if (score < 2) {
          best = (i, j, 0);
          score = 2;
        }
        for (final (k, codec) in format.codec.indexed) {
          if (codec.codecName == saved[2]) return (i, j, k);
        }
      }
    }
    return best;
  }
}
