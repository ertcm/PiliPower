import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/grpc/bilibili/pagination.pb.dart';
import 'package:fixnum/fixnum.dart';

/// MainList returns newest-first, DetailList returns oldest-first in TIME.
/// Start at the opposite boundary just once. For every subsequent request
/// preserve the server's opaque previous-page token, including its session.
abstract final class ReplyOrder {
  static CursorReq? start({
    required bool reverse,
    required bool detail,
    required String? offset,
    required bool locating,
  }) {
    if (!reverse || offset != null || locating) return null;
    return CursorReq(
      mode: Mode.MAIN_LIST_TIME,
      prev: detail ? Int64(0x7fffffff) : Int64.ONE,
    );
  }

  static void reversePage({
    required List<ReplyInfo> items,
    required CursorReply cursor,
    required FeedPaginationReply pagination,
  }) {
    // Both protobuf lists and paging fields are mutable on decoded replies.
    // Do not sort ties by id; reverse the server's original tie order too.
    for (int l = 0, r = items.length - 1; l < r; l++, r--) {
      final first = items[l];
      items[l] = items[r];
      items[r] = first;
    }
    final wasBegin = cursor.isBegin;
    final previous = cursor.prev;
    final previousOffset = pagination.prevOffset;
    cursor
      ..isBegin = cursor.isEnd
      ..isEnd = wasBegin
      ..prev = cursor.next
      ..next = previous;
    pagination
      ..prevOffset = pagination.nextOffset
      ..nextOffset = previousOffset;
  }
}
