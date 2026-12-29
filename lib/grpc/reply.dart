import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/grpc/bilibili/pagination.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/reply_order.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/reply/keyword_rules.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:fixnum/fixnum.dart';

abstract final class ReplyGrpc {
  static bool antiGoodsReply = Pref.antiGoodsReply;
  static bool antiVoteReply = Pref.antiVoteReply;
  static var blockAtOnlyReply = Pref.blockAtOnlyReply;
  static var blockReplyAtCount = Pref.blockReplyAtCount;
  static RegExp replyRegExp = _legacyPattern();
  static RegExp _legacyPattern() {
    try {
      return RegExp(Pref.banWordForReply, caseSensitive: false);
    } on FormatException {
      return RegExp('');
    }
  }

  static bool enableFilter = replyRegExp.pattern.isNotEmpty;

  // static Future replyInfo({required int rpid}) {
  //   return _request(
  //     GrpcUrl.replyInfo,
  //     ReplyInfoReq(rpid: Int64(rpid)),
  //     ReplyInfoReply.fromBuffer,
  //     onSuccess: (response) => response.reply,
  //   );
  // }

  static bool _hasGoods(Url url) =>
      url.hasExtra() &&
      (url.extra.goodsCmControl == Int64.ONE ||
          url.extra.hasGoodsItemId() ||
          url.extra.hasGoodsPrefetchedCache());

  // ref BiliRoamingX
  @pragma('vm:prefer-inline')
  static bool _needRemoveGoodGrpc(ReplyInfo reply) {
    return (reply.content.urls.isNotEmpty &&
            reply.content.urls.values.any(_hasGoods)) ||
        reply.content.message.contains(Constants.goodsUrlPrefix);
  }

  static final _voteRegExp = RegExp(r'\{vote:\d+\}');

  static bool containsVote(ReplyInfo reply) =>
      reply.replyControl.hasVoteOption() ||
      reply.content.hasVote() ||
      _voteRegExp.hasMatch(reply.content.message);

  static bool _blockAtOnlyReply(ReplyInfo reply) {
    if (!blockAtOnlyReply) return false;

    final content = reply.content;
    final atNameToMid = content.atNameToMid;
    if (atNameToMid.isEmpty) return false;
    if (content.emotes.isNotEmpty || content.pictures.isNotEmpty) return false;

    final message = content.message;
    final length = message.length;

    int i = 0;

    if (reply.root != reply.parent) {
      i = message.indexOf(':') + 1;
      if (i <= 0) return false;
    }

    var hasAt = false;
    while (i < length) {
      var c = message.codeUnitAt(i);

      if (c case 0x20 /* ` ` */ || 0x0A /* `\n` */ ) {
        i++;
        continue;
      }

      if (c != 0x40 /* `@` */ ) return false;

      i++;
      final nameStart = i;

      while (i < length) {
        c = message.codeUnitAt(i);
        if (c case 0x20 || 0x40 || 0x0A) {
          break;
        }
        i++;
      }

      if (i == nameStart) return false;
      final name = message.substring(nameStart, i);
      if (!atNameToMid.containsKey(name)) return false;

      hasAt = true;
    }

    return hasAt;
  }

  static bool _blockReplyAtCount(ReplyInfo reply) {
    return blockReplyAtCount != null &&
        reply.content.atNameToMid.length >= blockReplyAtCount!;
  }

  static bool needRemoveGrpc(ReplyInfo reply) {
    return GlobalData().blackMids.contains(reply.mid.toInt()) ||
        _blockReplyAtCount(reply) ||
        _blockAtOnlyReply(reply) ||
        (antiGoodsReply && _needRemoveGoodGrpc(reply)) ||
        (antiVoteReply && containsVote(reply)) ||
        (enableFilter && replyRegExp.hasMatch(reply.content.message)) ||
        ReplyKeywords.changes.value.match(reply) == KeywordAction.hide;
  }

  static Future<LoadingState<MainListReply>> mainList({
    required int type,
    required int oid,
    Int64? rpid,
    required Mode mode,
    required String? offset,
    bool oldest = false,
    ReplyPageWindow? window,
  }) async {
    final res = await GrpcReq.request(
      GrpcUrl.mainList,
      MainListReq(
        oid: Int64(oid),
        type: Int64(type),
        rpid: rpid,
        cursor: ReplyOrder.start(
          reverse: oldest,
          detail: false,
          offset: offset,
          locating: rpid != null && rpid != Int64.ZERO,
        ),
        mode: mode,
        pagination: offset == null ? null : FeedPagination(offset: offset),
      ),
      MainListReply.fromBuffer,
    );
    if (res case Success(:final response)) {
      if (oldest && response.mode != Mode.MAIN_LIST_HOT) {
        response.clearUpTop();
        ReplyOrder.reversePage(
          items: response.replies,
          cursor: response.ensureCursor(),
          pagination: response.ensurePaginationReply(),
        );
      }
      // keyword filter
      if (response.hasUpTop()) {
        final topReply = response.upTop;
        if (needRemoveGrpc(topReply)) {
          response.clearUpTop();
        } else {
          topReply.replies.removeWhere(needRemoveGrpc);
        }
      }

      if (response.replies.isNotEmpty) {
        response.replies.removeWhere((item) {
          final hasMatch = needRemoveGrpc(item);
          if (!hasMatch && item.replies.isNotEmpty) {
            item.replies.removeWhere(needRemoveGrpc);
          }
          return hasMatch;
        });
      }

      if (response.replies.isEmpty && !response.hasUpTop()) {
        final pages = window ?? ReplyPageWindow(offset);
        final next = response.paginationReply.nextOffset;
        if (pages.canAdvance(next, end: response.cursor.isEnd)) {
          return mainList(
            type: type,
            oid: oid,
            rpid: rpid,
            mode: mode,
            offset: next,
            oldest: oldest,
            window: pages,
          );
        }
      }
    }
    return res;
  }

  static Future<LoadingState<DetailListReply>> detailList({
    required int type,
    required int oid,
    required int root,
    required int rpid,
    required Mode mode,
    required String? offset,
    bool newest = false,
    Map<Int64, ReplyInfo>? removed,
    ReplyPageWindow? window,
  }) async {
    // An anchor requests a window around a *child*. Passing the root itself
    // would override the newest cursor and silently return the oldest page.
    final anchor = offset == null && rpid != root ? rpid : 0;
    final res = await GrpcReq.request(
      GrpcUrl.detailList,
      DetailListReq(
        oid: Int64(oid),
        type: Int64(type),
        root: Int64(root),
        rpid: Int64(anchor),
        scene: DetailListScene.REPLY,
        cursor: ReplyOrder.start(
          reverse: newest,
          detail: true,
          offset: offset,
          locating: anchor != 0,
        ),
        mode: mode,
        pagination: offset == null ? null : FeedPagination(offset: offset),
      ),
      DetailListReply.fromBuffer,
    );
    if (res case Success(:final response) when response.hasRoot()) {
      final replies = response.root.replies;
      final timeOrder =
          mode == Mode.MAIN_LIST_TIME && response.mode != Mode.MAIN_LIST_HOT;
      if (newest && timeOrder) {
        ReplyOrder.reversePage(
          items: replies,
          cursor: response.ensureCursor(),
          pagination: response.ensurePaginationReply(),
        );
      }
      replies.removeWhere((item) {
        if (!needRemoveGrpc(item)) return false;
        removed?[item.id] = item;
        return true;
      });
      if (timeOrder) ReplyOrder.normalizeTime(replies, newest: newest);

      // A hidden or missing target must not leave a truncated list masquerading
      // as a full sort. Re-enter at the requested boundary exactly once.
      final missing = anchor != 0 && !replies.any((e) => e.id == Int64(anchor));
      if (missing || replies.isEmpty) {
        final pages = window ?? ReplyPageWindow(offset);
        final next = response.paginationReply.nextOffset;
        if (missing || pages.canAdvance(next, end: response.cursor.isEnd)) {
          return detailList(
            type: type,
            oid: oid,
            root: root,
            rpid: 0,
            mode: mode,
            offset: missing ? null : next,
            newest: newest,
            removed: removed,
            window: pages,
          );
        }
      }
    }
    return res;
  }

  static Future<LoadingState<FoldListResp>> foldList({
    required int type,
    required int oid,
    required FeedPagination pagination,
  }) async {
    final res = await GrpcReq.request(
      GrpcUrl.foldList,
      FoldListReq(
        oid: Int64(oid),
        type: Int64(type),
        pagination: pagination,
      ),
      FoldListResp.fromBuffer,
    );
    return res..dataOrNull?.replies.removeWhere(needRemoveGrpc);
  }

  static Future<LoadingState<DialogListReply>> dialogList({
    required int type,
    required int oid,
    required int root,
    required int dialog,
    required String? offset,
  }) async {
    final res = await GrpcReq.request(
      GrpcUrl.dialogList,
      DialogListReq(
        oid: Int64(oid),
        type: Int64(type),
        root: Int64(root),
        dialog: Int64(dialog),
        pagination: offset == null ? null : FeedPagination(offset: offset),
      ),
      DialogListReply.fromBuffer,
    );
    return res..dataOrNull?.replies.removeWhere(needRemoveGrpc);
  }

  static Future<LoadingState<SearchItemReply>> searchItem({
    required int page,
    required SearchItemType itemType,
    required int oid,
    required int type,
    String? keyword,
  }) {
    return GrpcReq.request(
      GrpcUrl.searchItem,
      SearchItemReq(
        cursor: SearchItemCursorReq(
          next: Int64(page),
          itemType: itemType,
        ),
        oid: Int64(oid),
        type: Int64(type),
        keyword: keyword,
      ),
      SearchItemReply.fromBuffer,
    );
  }

  static Future<LoadingState<TranslateReplyResp>> translateReply({
    required Int64 type,
    required Int64 oid,
    required Int64 rpid,
  }) {
    return GrpcReq.request(
      GrpcUrl.translateReply,
      TranslateReplyReq(
        type: type,
        oid: oid,
        rpids: [rpid],
      ),
      TranslateReplyResp.fromBuffer,
    );
  }
}
