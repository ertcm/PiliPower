import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart';
import 'package:PiliPlus/grpc/bilibili/pagination.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/reply.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/models/common/reply/keyword_rules.dart';
import 'package:PiliPlus/models/common/reply/reply_sort_type.dart';
import 'package:PiliPlus/pages/common/reply/reply_controller.dart';
import 'package:PiliPlus/pages/common/reply/sort_menu.dart';
import 'package:PiliPlus/pages/video/reply_reply/controller.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

ReplyInfo row(int id, [String message = '内容']) => ReplyInfo(
  id: Int64(id),
  mid: Int64(888),
  content: Content(message: message),
  ctime: Int64(id ~/ 2),
);

class _Replies extends ReplyController<MainListReply> {
  @override
  int get oid => 999;
  @override
  int get replyType => 1;
  @override
  int get sourceId => 999;
  @override
  ReplySortType get prefSortType => .hot;
  int reloads = 0;

  @override
  Future<LoadingState<MainListReply>> customGetData() async {
    reloads++;
    return Success(
      MainListReply(
        replies: [row(1), row(2)],
        subjectControl: SubjectControl(),
      ),
    );
  }

  @override
  List<ReplyInfo> getDataList(MainListReply data) => data.replies;
}

class _Detail extends VideoReplyReplyController {
  _Detail(this.order)
    : super(
        hasRoot: true,
        id: 6,
        oid: 1,
        rpid: 100,
        dialog: null,
        replyType: 1,
      );
  final ReplySortType order;
  @override
  ReplySortType get prefSortType => order;
  @override
  void jumpToItem(int index) {}
}

void main() {
  const time = Mode.MAIN_LIST_TIME;
  final mains = <MainListReq>[];
  final details = <DetailListReq>[];
  final apps = <Map<String, dynamic>>[];
  late MainListReply Function(MainListReq req) mainPage;
  late DetailListReply Function(DetailListReq req) detailPage;
  setUpAll(() async {
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
    GStorage.video = await Hive.openBox('video', bytes: Uint8List(0));
    GStorage.localCache = await Hive.openBox('local', bytes: Uint8List(0));
    enableFeedback = false;
    Request();
    Request.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (r, h) {
          if (r.uri.path == '/x/frontend/finger/spi') {
            h.resolve(
              Response<dynamic>(
                requestOptions: r,
                statusCode: 200,
                data: const {
                  'code': 0,
                  'data': {'b_3': 'demo-3', 'b_4': 'demo-4'},
                },
              ),
            );
            return;
          }
          if (r.uri.path == '/x/v2/space/archive/cursor') {
            apps.add(r.queryParameters);
            h.resolve(
              Response<dynamic>(
                requestOptions: r,
                statusCode: 200,
                data: const {
                  'code': 0,
                  'data': {
                    'item': [
                      {
                        'title': '测试视频',
                        'cover': '',
                        'bvid': 'BV1dAUJzQEUs',
                        'author': '作者',
                        'play': 1,
                        'param': '20',
                      },
                      {
                        'title': '测试视频',
                        'cover': '',
                        'bvid': 'BV1dAUJzQEUs',
                        'author': '作者',
                        'play': 1,
                        'param': '15',
                      },
                    ],
                    'has_next': true,
                    'has_prev': false,
                  },
                },
              ),
            );
            return;
          }
          final decoded = GrpcReq.decompressProtobuf(r.data as Uint8List);
          Uint8List data;
          if (r.uri.path == GrpcUrl.mainList) {
            final req = MainListReq.fromBuffer(decoded);
            mains.add(req);
            data = mainPage(req).writeToBuffer();
          } else {
            // The interceptor can run inside tester.pumpAndSettle. Calling
            // Flutter's guarded expect there would fail the mock HTTP request.
            if (r.uri.path != GrpcUrl.detailList) {
              throw StateError('Unexpected test path: ${r.uri.path}');
            }
            final req = DetailListReq.fromBuffer(decoded);
            details.add(req);
            data = detailPage(req).writeToBuffer();
          }
          h.resolve(
            Response<Uint8List>(
              requestOptions: r,
              statusCode: 200,
              headers: Headers.fromMap({
                'Grpc-Status': ['0'],
              }),
              data: GrpcReq.compressProtobuf(data),
            ),
          );
        },
      ),
    );
  });
  tearDownAll(() async {
    Request.dio.close(force: true);
    await Hive.close();
  });
  setUp(() {
    mains.clear();
    apps.clear();
    details.clear();
    ReplyKeywords.changes.value = ReplyKeywords();
    mainPage = (req) => MainListReply(
      mode: req.mode,
      replies: [row(3), row(2), row(1)],
      upTop: row(950),
      cursor: CursorReply(prev: Int64(70), next: Int64(7), isEnd: true),
      paginationReply: FeedPaginationReply(
        prevOffset: 'towards-new',
        nextOffset: 'towards-old',
      ),
    );
    detailPage = (req) => DetailListReply(
      mode: req.mode,
      root: ReplyInfo(count: Int64(45), replies: [row(5), row(6), row(7)]),
      cursor: CursorReply(isBegin: true),
      paginationReply: FeedPaginationReply(nextOffset: 'towards-new'),
    );
  });
  test('mobile archives request pubdate/asc and advance with the newest visible aid', () async {
    final result = await MemberHttp.spaceArchive(
      type: .video,
      mid: 2,
      order: .oldest,
    );
    expect(apps.single['order'], 'pubdate');
    expect(apps.single['sort'], 'asc');
    expect(result.data.item!.map((i) => i.param), ['15', '20']);
    final end = await MemberHttp.spaceArchive(
      type: .video,
      mid: 2,
      order: .oldest,
      aid: '20',
    );
    expect(apps.last['aid'], '20');
    expect(apps.last['sort'], 'asc');
    expect(end.data.hasNext, isFalse);
    await MemberHttp.spaceArchive(
      type: .video,
      mid: 2,
      order: .oldest,
      aid: '20',
      sort: .asc,
    );
    expect(apps.last['sort'], 'desc');
    await MemberHttp.spaceArchive(type: .video, mid: 2, order: .click);
    expect(apps.last['order'], 'click');
    expect(apps.last['sort'], isNull);
  });
  test('oldest starts at floor one and follows opaque previous offsets; no pinned jump', () async {
    final a = (await ReplyGrpc.mainList(
      type: 1,
      oid: 1,
      mode: time,
      offset: null,
      oldest: true,
    )).data;
    expect(mains.single.cursor.prev, Int64.ONE);
    expect(mains.single.mode, time);
    expect(a.hasUpTop(), isFalse);
    expect(a.replies.map((e) => e.id.toInt()), [1, 2, 3]);
    expect(a.cursor.isEnd, isFalse);
    expect(a.cursor.next, Int64(70));
    expect(a.paginationReply.nextOffset, 'towards-new');
    await ReplyGrpc.mainList(
      type: 1,
      oid: 1,
      mode: time,
      offset: a.paginationReply.nextOffset,
      oldest: true,
    );
    expect(mains.last.hasCursor(), isFalse);
    expect(mains.last.pagination.offset, 'towards-new');
  });
  test(
    'main latest and hot preserve pin, direction and locating behavior',
    () async {
      for (final mode in [time, Mode.MAIN_LIST_HOT]) {
        final a = (await ReplyGrpc.mainList(
          type: 1,
          oid: 1,
          mode: mode,
          offset: null,
        )).data;
        expect(a.hasUpTop(), isTrue);
        expect(mains.last.hasCursor(), isFalse);
        expect(a.replies.first.id, Int64(3));
        expect(a.paginationReply.nextOffset, 'towards-old');
      }
      await ReplyGrpc.mainList(
        type: 1,
        oid: 1,
        mode: time,
        offset: null,
        oldest: true,
        rpid: Int64(55),
      );
      expect(mains.last.hasCursor(), isFalse);
      expect(mains.last.rpid, Int64(55));
    },
  );
  test(
    'oldest can skip a fully blocked page in the correct direction',
    () async {
      ReplyKeywords.changes.value = ReplyKeywords(content: '跳过');
      mainPage = (req) => MainListReply(
        mode: time,
        replies: [req.hasCursor() ? row(1, '跳过') : row(2)],
        cursor: CursorReply(isBegin: !req.hasCursor()),
        paginationReply: FeedPaginationReply(
          prevOffset: req.hasCursor() ? 'advance' : '',
          nextOffset: 'wrong',
        ),
      );
      final a = (await ReplyGrpc.mainList(
        type: 1,
        oid: 1,
        mode: time,
        offset: null,
        oldest: true,
      )).data;
      expect(mains.length, 2);
      expect(mains.last.pagination.offset, 'advance');
      expect(a.replies.single.id, Int64(2));
      expect(a.cursor.isEnd, isTrue);
      expect(a.paginationReply.nextOffset, isEmpty);
    },
  );
  test(
    'detail native time is oldest-first; latest walks the other direction',
    () async {
      for (final newest in [true, false]) {
        final a = (await ReplyGrpc.detailList(
          type: 1,
          oid: 1,
          root: 100,
          rpid: 0,
          mode: time,
          offset: null,
          newest: newest,
        )).data;
        expect(details.last.hasCursor(), newest);
        expect(
          a.root.replies.map((e) => e.id.toInt()),
          newest ? [7, 6, 5] : [5, 6, 7],
        );
        expect(a.cursor.isEnd, newest);
        expect(a.paginationReply.nextOffset, newest ? '' : 'towards-new');
      }
      await ReplyGrpc.detailList(
        type: 1,
        oid: 1,
        root: 100,
        rpid: 6,
        mode: time,
        offset: null,
        newest: true,
      );
      expect(details.last.hasCursor(), isFalse);
      expect(details.last.rpid, Int64(6));
    },
  );
  test('detail root anchor never overrides the latest edge', () async {
    await ReplyGrpc.detailList(
      type: 1,
      oid: 1,
      root: 100,
      rpid: 100,
      mode: time,
      offset: null,
      newest: true,
    );
    expect(details.single.rpid, Int64.ZERO);
    expect(details.single.cursor.prev, Int64(0x7fffffff));
  });

  test('detail hidden anchor restarts at the boundary, skips hidden page with previous token', () async {
    ReplyKeywords.changes.value = ReplyKeywords(content: '隐藏');
    detailPage = (req) => DetailListReply(
      mode: time,
      root: ReplyInfo(
        count: Int64(40),
        replies: [
          if (req.rpid != Int64.ZERO) ...[
            row(6, '隐藏'),
            row(7),
          ] else if (req.hasCursor())
            row(40, '隐藏')
          else
            row(20),
        ],
      ),
      cursor: CursorReply(isBegin: req.hasPagination()),
      paginationReply: FeedPaginationReply(
        prevOffset: 'towards-old',
        nextOffset: 'wrong',
      ),
    );
    final page = (await ReplyGrpc.detailList(
      type: 1,
      oid: 1,
      root: 100,
      rpid: 6,
      mode: time,
      offset: null,
      newest: true,
    )).data;
    expect(details.length, 3);
    expect(details[1].cursor.prev, Int64(0x7fffffff));
    expect(details.last.pagination.offset, 'towards-old');
    expect(page.root.replies.single.id, Int64(20));
  });

  testWidgets(
    'reselecting a detail order exits a location window and merges pages in time order',
    (tester) async {
      detailPage = (req) {
        final newest = req.hasCursor() || req.pagination.offset == 'older';
        final anchor = req.rpid != Int64.ZERO;
        final more = req.hasPagination();
        return DetailListReply(
          mode: time,
          root: ReplyInfo(
            count: Int64(30),
            replies: [
              if (anchor) ...[
                row(5),
                row(6),
                row(7),
              ] else if (newest) ...[
                if (more) ...[
                  row(14),
                  row(18),
                  row(16),
                ] else ...[
                  row(16),
                  row(20),
                ],
              ] else ...[
                if (more) ...[row(3), row(4), row(8)] else ...[row(4), row(1)],
              ],
            ],
          ),
          cursor: CursorReply(isBegin: newest && more, isEnd: !newest && more),
          paginationReply: FeedPaginationReply(
            prevOffset: 'older',
            nextOffset: 'newer',
          ),
        );
      };
      for (final order in [ReplySortType.time, ReplySortType.oldest]) {
        final ctr = _Detail(order)..onInit();
        await tester.pumpAndSettle();
        expect(ctr.located.value, isTrue);
        expect(ctr.index.value, 1);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: ReplySortMenu(ctr, contextLabel: '定位')),
          ),
        );
        await tester.tap(find.text('定位'));
        await tester.pumpAndSettle();
        await tester.tapAt(tester.getCenter(find.text(order.label)));
        await tester.pumpAndSettle();
        final newest = order == ReplySortType.time;
        expect(ctr.located.value, isFalse);
        expect(ctr.index.value, isNull);
        expect(details.last.rpid, Int64.ZERO);
        expect(details.last.hasPagination(), isFalse);
        expect(details.last.hasCursor(), newest);
        // Dio runs interceptors on the event queue. Advance the widget
        // test clock before awaiting the pending page.
        final more = ctr.onLoadMore();
        await tester.pumpAndSettle();
        await more;
        expect(details.last.pagination.offset, newest ? 'older' : 'newer');
        expect(ctr.isEnd, isTrue);
        expect(
          ctr.loadingState.value.data!.map((e) => e.id.toInt()),
          newest ? [20, 18, 16, 14] : [1, 3, 4, 8],
        );
        await tester.pumpWidget(const SizedBox());
        ctr.onClose();
      }
    },
  );

  test('storage indices and visibility check sort remain compatible', () {
    expect(ReplySortType.time.index, 0);
    expect(ReplySortType.hot.index, 1);
    expect(ReplySortType.select.index, 2);
    expect(ReplySortType.enabled, isNot(contains(ReplySortType.select)));
  });
  testWidgets(
    'switch from hot to oldest clears anchor, deduplicates and locks curated lists',
    (tester) async {
      final ctr = _Replies()..onInit();
      addTearDown(ctr.onClose);
      ctr
        ..rootRpId = Int64(200)
        ..nextOffset = 'stale';
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: ReplySortMenu(ctr))),
      );
      await tester.tap(find.text('最热'));
      await tester.pumpAndSettle();
      expect(find.text('最新优先'), findsOneWidget);
      await tester.tapAt(tester.getCenter(find.text('最旧优先')));
      await tester.pumpAndSettle();
      expect(ctr.reloads, 1);
      expect(ctr.mode, time);
      expect(ctr.rootRpId, isNull);
      expect(ctr.nextOffset, isNot('stale'));
      expect(find.text('最旧'), findsOneWidget);
      final extra = [row(2), row(3)];
      ctr.discardDuplicates(extra, false);
      expect(extra.single.id, Int64(3));
      ctr.sortType.value = .select;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PopupMenuButton<ReplySortType>>(
              find.byType(PopupMenuButton<ReplySortType>),
            )
            .enabled,
        isFalse,
      );
      await tester.pumpAndSettle();
      expect(find.text('最旧优先'), findsNothing);
      expect(ctr.reloads, 1);
    },
  );
}
