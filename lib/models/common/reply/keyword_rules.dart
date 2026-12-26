import 'dart:convert';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/foundation.dart';

enum KeywordAction { show, hide, dim }

/// Plain-text contains matching. It never interprets a nickname as a pattern.
final class ReplyKeywords {
  ReplyKeywords({
    String content = '',
    String author = '',
    this.enabled = true,
    this.dim = false,
  }) : content = terms(content),
       author = terms(author);

  final List<String> content;
  final List<String> author;
  final bool enabled;
  final bool dim;

  int get count => content.length + author.length;
  bool get active => enabled && count != 0;

  static List<String> terms(String raw) {
    final dedup = <String, String>{};
    for (final entry in raw.split(RegExp(r'[\r\n,，]+'))) {
      final word = entry.trim();
      if (word.isNotEmpty) dedup.putIfAbsent(word.toLowerCase(), () => word);
    }
    return List.unmodifiable(dedup.values);
  }

  late final _words = content
      .map((s) => s.toLowerCase())
      .toList(growable: false);
  late final _users = author
      .map((s) => s.toLowerCase())
      .toList(growable: false);

  static String displayName(ReplyInfo reply) {
    final name = reply.memberV2.basic.name;
    return name.isEmpty ? reply.member.name : name;
  }

  static String uid(ReplyInfo reply) {
    final mid = reply.mid.isZero ? reply.memberV2.basic.mid : reply.mid;
    final id = mid.isZero ? reply.member.mid : mid;
    return id.isZero ? '' : id.toString();
  }

  KeywordAction match(ReplyInfo reply) {
    if (!active) return .show;
    final hit = dim ? KeywordAction.dim : KeywordAction.hide;
    if (_words.isNotEmpty) {
      final msg = reply.content.message.toLowerCase();
      if (_words.any(msg.contains)) return hit;
    }
    if (_users.isNotEmpty) {
      final name = displayName(reply).toLowerCase();
      final id = uid(reply);
      if (_users.any((s) => name.contains(s) || id.contains(s))) return hit;
    }
    return .show;
  }

  String toStorage() => jsonEncode({
    'content': content.join('\n'),
    'author': author.join('\n'),
    'dim': dim,
    'enabled': enabled,
  });

  static ReplyKeywords decode(Object? raw) {
    if (raw is String && raw.isNotEmpty) {
      try {
        final data = jsonDecode(raw);
        if (data is Map &&
            data['content'] is String &&
            data['author'] is String) {
          return ReplyKeywords(
            content: data['content'] as String,
            author: data['author'] as String,
            dim: data['dim'] == true,
            enabled: data['enabled'] != false,
          );
        }
      } on FormatException {
        // Backups from a different format must not break the comment tree.
      }
    }
    return ReplyKeywords();
  }

  static ReplyKeywords read() =>
      decode(GStorage.setting.get(SettingBoxKey.replyKeywords));
  static final changes = ValueNotifier<ReplyKeywords>(read());

  Future<void> save() async {
    await GStorage.setting.put(SettingBoxKey.replyKeywords, toStorage());
    changes.value = this;
  }
}

/// Limit automatic requests when every result on a page is filtered out.
final class ReplyPageWindow {
  ReplyPageWindow(String? offset) {
    if (offset != null && offset.isNotEmpty) _seen.add(offset);
  }
  final Set<String> _seen = {};
  int _left = 2;
  bool canAdvance(String next, {required bool end}) {
    if (end || next.isEmpty || _left == 0 || !_seen.add(next)) return false;
    _left--;
    return true;
  }
}
