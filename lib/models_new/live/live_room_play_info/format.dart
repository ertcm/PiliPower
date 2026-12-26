import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/codec.dart';

class Format {
  String? formatName;
  List<CodecItem> codec;

  Format({
    this.formatName,
    required this.codec,
  });

  factory Format.fromJson(
    Map<String, dynamic> json,
    List<LiveQuality>? liveQn,
  ) {
    final codecs = <CodecItem>[];
    if (json['codec'] case final List rows) {
      for (final row in rows.whereType<Map<String, dynamic>>()) {
        try {
          codecs.add(CodecItem.fromJson(row, liveQn));
        } on FormatException {
          // Keep other representations when the CDN list of one is empty.
        }
      }
    }
    return Format(formatName: json['format_name']?.toString(), codec: codecs);
  }
}
