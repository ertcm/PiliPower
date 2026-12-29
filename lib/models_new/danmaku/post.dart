class DanmakuPost {
  DanmakuPost({
    required this.dmid,
  });

  final int? dmid;

  factory DanmakuPost.fromJson(Map json) {
    for (final value in [json['dmid'], json['dmid_str']]) {
      final id = value is int
          ? value
          : value is String
          ? int.tryParse(value)
          : null;
      if (id != null && id > 0) return DanmakuPost(dmid: id);
    }
    return DanmakuPost(dmid: null);
  }
}
