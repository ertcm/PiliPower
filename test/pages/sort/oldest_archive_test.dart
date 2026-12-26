import 'package:PiliPlus/common/widgets/sort_menu.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/member/archive_order_type_app.dart';
import 'package:PiliPlus/models/common/member/archive_order_type_web.dart';
import 'package:PiliPlus/models_new/member/search_archive/data.dart';
import 'package:PiliPlus/models_new/space/space_archive/data.dart';
import 'package:PiliPlus/pages/member_video_web/archive/oldest_pages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SearchArchiveData web(int total, int page, {int size = 30}) {
  return SearchArchiveData.fromJson({
    'page': {'count': total},
    'list': {
      'vlist': [
        for (int i = 0; i < size; i++)
          if (total - (page - 1) * size - i > 0)
            {
              'title': '测试视频',
              'mid': 2,
              'author': '作者',
              'pic': '',
              'created': 1234,
              'bvid': 'BV1dAUJzQEUs',
              'play': 1,
              'video_review': 1,
              'aid': total - (page - 1) * size - i,
            },
      ],
      'slist': [
        {'name': '分类', 'tid': 5},
      ],
    },
  });
}

void main() {
  test(
    'app request uses pubdate and aligns both initial and anchored flags',
    () {
      expect(ArchiveOrderTypeApp.oldest.apiOrder, 'pubdate');
      expect(ArchiveOrderTypeApp.click.apiOrder, 'click');
      for (final anchored in [false, true]) {
        final d = SpaceArchiveData.fromJson({
          'has_next': true,
          'has_prev': false,
          'item': [
            for (final n in [81, 35, 9])
              {
                'title': '测试视频',
                'cover': '',
                'bvid': 'BV1dAUJzQEUs',
                'author': '作者',
                'play': 1,
                'param': n.toString(),
              },
          ],
        })..alignOldestFirst(anchored: anchored);
        expect(d.item!.map((e) => e.param), ['9', '35', '81']);
        expect(d.hasNext, !anchored);
        expect(d.hasPrev, anchored);
      }
    },
  );

  test(
    'web oldest has no gaps or overlaps for complete and short last pages',
    () async {
      for (final count in [
        0,
        1,
        19,
        29,
        30,
        31,
        45,
        59,
        60,
        61,
        91,
        154,
        273,
        1220,
      ]) {
        final pager = OldestArchivePages(30);
        final seen = <int>[];
        final ids = <int?>[];
        final n = count == 0 ? 1 : (count / 30).ceil();
        for (int page = 1; page <= n; page++) {
          final result = await pager.load(page, (pn) async {
            seen.add(pn);
            return Success(web(count, pn));
          });
          final data = result.data;
          expect(data.page!.count, count);
          expect(data.list!.tags!.single.name, '分类');
          data.list!.tags!.clear();
          ids.addAll(data.list!.vlist!.map((e) => e.aid));
          data.list!.vlist!.clear();
        }
        expect(ids, List.generate(count, (i) => i + 1), reason: 'count=$count');
        expect(seen, [1, for (int pn = n; pn > 1; pn--) pn]);
      }
    },
  );

  test(
    'jump directly to a distant page with bounded reads, reset filters',
    () async {
      final pager = OldestArchivePages(30);
      final calls = <int>[];
      final page = await pager.load(123, (pn) async {
        calls.add(pn);
        return Success(web(5432, pn));
      });
      expect(calls.length, lessThanOrEqualTo(3));
      expect(page.data.list!.vlist!.first.aid, 3661);
      expect(page.data.list!.vlist!.last.aid, 3690);
      pager.reset();
      final small = await pager.load(1, (pn) async => Success(web(3, pn)));
      expect(small.data.list!.vlist!.last.aid, 3);
    },
  );

  test(
    'new upload while reading retries once and preserves oldest boundary',
    () async {
      final pager = OldestArchivePages(30);
      var calls = 0;
      final out = await pager.load(
        1,
        (pn) async => Success(web(++calls == 1 ? 70 : 71, pn)),
      );
      expect(out.data.page!.count, 71);
      expect(
        out.data.list!.vlist!.map((e) => e.aid),
        List.generate(30, (i) => i + 1),
      );
      expect(calls, lessThanOrEqualTo(5));
    },
  );

  test(
    'unavailable or inconsistent pages never masquerade as empty results',
    () async {
      final pager = OldestArchivePages(30);
      var calls = 0;
      expect(
        await pager.load(1, (pn) async {
          calls++;
          if (pn == 1) return Success(web(78, pn));
          return Success(web(78, pn)..list?.vlist?.clear());
        }),
        isA<Error>(),
      );
      expect(calls, 4);
      expect(
        await pager.load(1, (_) async => const Error('请求失败')),
        const Error('请求失败'),
      );
      expect(
        await pager.load(2, (pn) async => Success(web(20, pn))),
        isA<Error>(),
      );
    },
  );

  testWidgets(
    'app sort menu preserves most played and Web preserves favorites',
    (tester) async {
      expect(
        ArchiveOrderTypeWeb.values.map((i) => i.label),
        containsAll(['最新发布', '最多播放', '最多收藏', '最旧发布']),
      );
      ArchiveOrderTypeApp? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SortMenu<ArchiveOrderTypeApp>(
              value: .pubdate,
              items: ArchiveOrderTypeApp.values,
              onSelected: (v) => selected = v,
            ),
          ),
        ),
      );
      await tester.tap(find.text('最新发布'));
      await tester.pumpAndSettle();
      expect(find.text('最多播放'), findsOneWidget);
      await tester.tapAt(tester.getCenter(find.text('最旧发布')));
      await tester.pumpAndSettle();
      expect(selected, ArchiveOrderTypeApp.oldest);
    },
  );
}
