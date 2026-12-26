import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/url_info.dart';

class CodecItem {
  final int bitrate;
  String? codecName;
  LiveQuality currentQn;
  List<LiveQuality> acceptQn;
  String baseUrl;
  List<UrlInfo> urlInfo;

  CodecItem({
    this.bitrate = 0,
    this.codecName,
    required this.currentQn,
    required this.acceptQn,
    required this.baseUrl,
    required this.urlInfo,
  });

  static LiveQuality? _readQuality(Object? value, List<LiveQuality>? choices) {
    final code = int.tryParse(value.toString());
    return code != null && code > 0
        ? LiveQuality.fromFormat(code, choices)
        : null;
  }

  String address(int index, {String? overrideHost}) {
    final info = urlInfo[index >= 0 && index < urlInfo.length ? index : 0];
    final url = (UrlInfo.normalizeHost(overrideHost) ?? info.host) + baseUrl;
    // The separator may be at the end of base_url or the start of extra.
    // Preserve the exact query bytes and ordering of the signed parameters.
    final raw = info.extra;
    final query = raw.startsWith('?') || raw.startsWith('&')
        ? raw.substring(1)
        : raw;
    if (query.isEmpty) return url;
    if (baseUrl.endsWith('?') || baseUrl.endsWith('&')) return url + query;
    return url + (baseUrl.contains('?') ? '&' : '?') + query;
  }

  factory CodecItem.fromJson(
    Map<String, dynamic> json,
    List<LiveQuality>? liveQn,
  ) {
    final baseUrl = json['base_url'];
    final current = _readQuality(json['current_qn'], liveQn);
    if (baseUrl is! String ||
        !baseUrl.startsWith('/') ||
        baseUrl.length < 2 ||
        baseUrl.startsWith('//') ||
        current == null) {
      throw const FormatException('无效的直播流');
    }
    final urls = <UrlInfo>[];
    final seen = <(String, String)>{};
    if (json['url_info'] case final List rows) {
      for (final row in rows.whereType<Map<String, dynamic>>()) {
        try {
          final url = UrlInfo.fromJson(row);
          if (seen.add((url.host, url.extra))) urls.add(url);
        } on FormatException {
          continue;
        }
      }
    }
    if (urls.isEmpty) throw const FormatException('直播线路为空');
    final choices = <int, LiveQuality>{};
    if (json['accept_qn'] case final List values) {
      for (final value in values) {
        final quality = _readQuality(value, liveQn);
        if (quality != null) choices[quality.code] = quality;
      }
    }
    choices.putIfAbsent(current.code, () => current);
    return CodecItem(
      bitrate: int.tryParse('${json['bitrate'] ?? json['bandwidth']}') ?? 0,
      codecName: json['codec_name']?.toString(),
      currentQn: current,
      acceptQn: choices.values.toList(),
      baseUrl: baseUrl,
      urlInfo: urls,
    );
  }
}
