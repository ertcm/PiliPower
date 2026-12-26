class UrlInfo {
  String host;
  String extra;

  UrlInfo({required this.host, required this.extra});

  static String? normalizeHost(String? host) {
    if (host == null || host.trim().isEmpty) return null;
    var raw = host.trim();
    if (raw.startsWith('//')) raw = 'https:$raw';
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path != '' && uri.path != '/') ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.port <= 0 ||
        uri.port > 65535 ||
        uri.host.contains('%')) {
      return null;
    }
    return uri.origin;
  }

  static final _bareParameter = RegExp(r'^[a-zA-Z0-9_.~-]+=');
  static final _invalid = RegExp(r'[\x00-\x20\x7f#]');

  factory UrlInfo.fromJson(Map<String, dynamic> json) {
    final host = normalizeHost(
      json['host'] is String ? json['host'] as String : null,
    );
    final extra = json['extra'] ?? '';
    if (host == null ||
        extra is! String ||
        _invalid.hasMatch(extra) ||
        (extra.isNotEmpty &&
            !extra.startsWith('?') &&
            !extra.startsWith('&') &&
            !_bareParameter.hasMatch(extra))) {
      throw const FormatException('无效的直播线路');
    }
    return UrlInfo(host: host, extra: extra);
  }
}
