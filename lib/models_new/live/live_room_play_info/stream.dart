import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/format.dart';

class Stream {
  String? protocolName;
  List<Format> format;

  Stream({this.protocolName, required this.format});

  factory Stream.fromJson(
    Map<String, dynamic> json,
    List<LiveQuality>? liveQn,
  ) {
    final rows = json['format'];
    return Stream(
      protocolName: json['protocol_name']?.toString(),
      format: rows is List
          ? rows
                .whereType<Map<String, dynamic>>()
                .map((row) => Format.fromJson(row, liveQn))
                .where((format) => format.codec.isNotEmpty)
                .toList()
          : [],
    );
  }
}
