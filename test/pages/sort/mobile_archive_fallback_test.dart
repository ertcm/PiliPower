import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/member/archive_order_type_app.dart';
import 'package:PiliPlus/models/common/member/archive_order_type_web.dart';
import 'package:PiliPlus/models_new/space/space_archive/data.dart';
import 'package:PiliPlus/models_new/space/space_archive/item.dart';
import 'package:PiliPlus/pages/member_video_web/archive/mobile_fallback.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MobileArchiveFallback? fallback({
    int page = 1,
    ArchiveOrderTypeWeb order = .oldest,
    int tid = 0,
    String? type,
    int code = 412,
    Object mid = '13',
  }) => MobileArchiveFallback.forError(
    error: Error('fail', code: code),
    mid: mid,
    page: page,
    tid: tid,
    specialType: type,
    order: order,
  );
  SpaceArchiveItem row(String aid) => SpaceArchiveItem.fromJson({
    'param': aid,
    'bvid': 'BV$aid',
    'first_cid': 153,
    'title': aid,
    'author': 'UP',
    'play': 31,
    'danmaku': 3,
    'duration': 42,
    'publish_time_text': '2009-06-26',
    'badges': [
      {'text': '充电专属'},
    ],
  });
  test('Web errors retain the requested order on supported App views', () {
    expect(fallback()?.order, ArchiveOrderTypeApp.oldest);
    expect(
      fallback(code: -352, order: .pubdate)?.order,
      ArchiveOrderTypeApp.pubdate,
    );
    expect(
      fallback(code: 503, order: .click)?.order,
      ArchiveOrderTypeApp.click,
    );
    expect(fallback(code: -1)?.mid, 13);
  });
  test(
    'filters, deep pages, privacy and login errors do not switch source',
    () {
      expect(fallback(order: .stow), isNull);
      expect(fallback(page: 2), isNull);
      expect(fallback(tid: 2), isNull);
      expect(fallback(type: 'charging'), isNull);
      expect(fallback(mid: 'bad'), isNull);
      for (final code in [-101, -403, 403, 404, -404, 401]) {
        expect(fallback(code: code), isNull);
      }
    },
  );
  test(
    'mapping preserves card metadata, position, and inclusive cursor order',
    () {
      final batch = fallback()!;
      final head = batch
          .accept(
            Success(
              SpaceArchiveData(
                count: 3,
                hasNext: true,
                item: [row('1'), row('2')],
              ),
            ),
          )
          .data;
      final card = head.list!.vlist!.first;
      expect(head.page?.count, 3);
      expect(card.aid, 1);
      expect(card.cid, 153);
      expect(card.owner.mid, 13);
      expect(card.owner.name, 'UP');
      expect(card.duration, 42);
      expect(card.badge, '充电专属');
      expect(card.stat.view, 31);
      expect(card.publishTimeText, '2009-06-26');
      expect(batch.cursor, '2');
      expect(batch.finished, isFalse);
      expect(batch.accept(const Error('retry')), isA<Error>());
      expect(batch.cursor, '2');
      final tail = batch
          .accept(
            Success(
              SpaceArchiveData(
                hasNext: false,
                item: [row('2'), row('3')],
              ),
            ),
          )
          .data;
      expect(tail.list!.vlist!.single.aid, 3);
      expect(batch.finished, isTrue);
    },
  );
  test('a repeated endpoint cursor cannot poll indefinitely', () {
    final batch = fallback()!;
    final page = Success(SpaceArchiveData(item: [row('1')], hasNext: true));
    batch.accept(page);
    expect(batch.accept(page).data.list!.vlist, isEmpty);
    expect(batch.finished, isTrue);
  });
}
