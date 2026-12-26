import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/member/archive_order_type_app.dart';
import 'package:PiliPlus/models/common/member/archive_order_type_web.dart';
import 'package:PiliPlus/models_new/member/search_archive/data.dart';
import 'package:PiliPlus/models_new/member/search_archive/list.dart';
import 'package:PiliPlus/models_new/member/search_archive/page.dart';
import 'package:PiliPlus/models_new/member/search_archive/vlist.dart';
import 'package:PiliPlus/models_new/space/space_archive/data.dart';
import 'package:PiliPlus/models_new/space/space_archive/item.dart';

/// The cursor endpoint has no page numbers, category filter or favorite order.
/// Never splice App batches onto an already visible Web page.
class MobileArchiveFallback {
  MobileArchiveFallback(this.mid, this.order);

  final int mid;
  final ArchiveOrderTypeApp order;
  final _seen = <String>{};
  String? cursor;
  bool finished = false;

  static MobileArchiveFallback? forError({
    required Error error,
    required Object mid,
    required int page,
    required int tid,
    required String? specialType,
    required ArchiveOrderTypeWeb order,
  }) {
    if (page != 1 || tid != 0 || specialType != null) return null;
    final code = error.code;
    if (code != -1 &&
        code != 412 &&
        code != -352 &&
        !(code != null && code >= 500 && code < 600)) {
      return null;
    }
    final id = int.tryParse(mid.toString());
    if (id == null || id <= 0) return null;
    final ArchiveOrderTypeApp? appOrder = switch (order) {
      .pubdate => .pubdate,
      .oldest => .oldest,
      .click => .click,
      .stow => null,
    };
    return appOrder == null ? null : MobileArchiveFallback(id, appOrder);
  }

  LoadingState<SearchArchiveData> accept(
    LoadingState<SpaceArchiveData> result,
  ) {
    if (result is Error) return result;
    final data = result.dataOrNull;
    if (data == null) return const Error('未获取到投稿列表');
    final rows = <VListItemModel>[];
    for (final item in data.item ?? const <SpaceArchiveItem>[]) {
      final key = item.param ?? item.bvid;
      if (key != null && !_seen.add(key)) continue;
      rows.add(VListItemModel.fromApp(item, mid));
    }
    final next = data.item?.lastOrNull?.param;
    finished =
        data.hasNext == false ||
        rows.isEmpty ||
        next == null ||
        next.isEmpty ||
        cursor == next;
    cursor = next;
    return Success(
      SearchArchiveData(
        page: Page(count: data.count),
        list: SearchArchiveList(vlist: rows),
      ),
    );
  }
}
