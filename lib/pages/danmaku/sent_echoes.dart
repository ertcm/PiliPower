import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:fixnum/fixnum.dart' show Int64;

class _Sent {
  _Sent(this.row, this.lastRevision);
  DanmakuElem row;
  int lastRevision;
}

/// A segment fetched before a successful post does not contain that post.
/// Fill in only those missing rows on replay, without changing the segment
/// cache or posting anything back to the server.
class SentEchoes {
  static const capacity = 64;

  // Keep recalled IDs too: an already loaded segment may still contain them.
  final _entries = <int, _Sent?>{};
  int _cid = 0;
  int _owner = 0;

  void clear() {
    _entries.clear();
    _cid = _owner = 0;
  }

  void _bind(int cid, int owner) {
    if (_cid == cid && _owner == owner) return;
    _entries.clear();
    _cid = cid;
    _owner = owner;
  }

  void _store(int id, _Sent? entry) {
    _entries[id] = entry;
    if (_entries.length > capacity) _entries.remove(_entries.keys.first);
  }

  void record({
    required int cid,
    required int owner,
    required int progress,
    required int revision,
    required DanmakuContentItem<DanmakuExtra> item,
  }) {
    final extra = item.extra;
    if (cid <= 0 ||
        owner <= 0 ||
        progress < 0 ||
        !item.selfSend ||
        extra is! VideoDanmaku ||
        extra.id <= 0 ||
        item.type == DanmakuItemType.special ||
        item.text.trim().isEmpty) {
      return;
    }
    _bind(cid, owner);
    if (_entries.containsKey(extra.id)) return;
    // Snapshot the accepted style. The renderer can recolor its own item.
    final row = DanmakuElem(
      id: Int64(extra.id),
      progress: progress,
      midHash: extra.mid,
      content: item.text,
      mode: switch (item.type) {
        DanmakuItemType.top => 5,
        DanmakuItemType.bottom => 4,
        _ => 1,
      },
      color: item.color.toARGB32() & 0xffffff,
      colorful: item.isColorful ? DmColorfulType.VipGradualColor : null,
      isSelf: true,
    );
    // The sending panel owns the immediate display in this revision.
    _store(extra.id, _Sent(row, revision));
  }

  void recall({required int cid, required int owner, required int id}) {
    if (cid <= 0 || owner <= 0 || id <= 0) return;
    _bind(cid, owner);
    _entries.remove(id);
    _store(id, null);
  }

  /// Called for each 100 ms bucket of the playback clock. A repeated tick,
  /// relayout or delayed server copy must not show the same post twice.
  List<DanmakuElem> at({
    required int cid,
    required int owner,
    required int progress,
    required int revision,
    required List<DanmakuElem>? remote,
  }) {
    _bind(cid, owner);
    if (_entries.isEmpty) return remote ?? const [];

    List<DanmakuElem>? result;
    if (remote != null) {
      for (var i = 0; i < remote.length; i++) {
        final row = remote[i];
        final serverId = row.id.toInt();
        final id = serverId > 0 ? serverId : int.tryParse(row.idStr);
        if (id == null || !_entries.containsKey(id)) {
          result?.add(row);
          continue;
        }
        result ??= remote.sublist(0, i);
        final sent = _entries[id];
        if (sent == null) continue;
        // Prefer the authoritative content and timestamp from now on. Some
        // responses omit the sender hash or carry only the decimal idStr.
        sent.row = row.isSelf && serverId > 0
            ? row
            : (DanmakuElem()
                ..mergeFromMessage(row)
                ..id = Int64(id)
                ..isSelf = true);
        if (sent.lastRevision >= revision) continue;
        sent.lastRevision = revision;
        result.add(sent.row);
      }
    }
    for (final sent in _entries.values) {
      if (sent == null ||
          sent.lastRevision >= revision ||
          sent.row.progress ~/ 100 != progress ~/ 100) {
        continue;
      }
      sent.lastRevision = revision;
      (result ??= [...?remote]).add(sent.row);
    }
    return result ?? remote ?? const [];
  }
}
