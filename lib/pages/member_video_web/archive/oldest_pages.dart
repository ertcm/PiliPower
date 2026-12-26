import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/member/search_archive/data.dart';
import 'package:PiliPlus/models_new/member/search_archive/list.dart';
import 'package:PiliPlus/models_new/member/search_archive/page.dart';
import 'package:PiliPlus/models_new/member/search_archive/vlist.dart';

typedef ArchiveFetch = Future<LoadingState<SearchArchiveData>> Function(
  int page,
);

/// The web endpoint only provides numbered newest-first pages. Use the total
/// for this filter to translate a logical page, including a short final page.
/// Retain just the metadata page and one overlap, never an entire UP archive.
class OldestArchivePages {
  OldestArchivePages(this.size) : assert(size > 0);

  final int size;
  SearchArchiveData? _first;
  int? _boundaryPage;
  SearchArchiveData? _boundary;

  void reset() {
    _first = null;
    _boundaryPage = null;
    _boundary = null;
  }

  Future<LoadingState<SearchArchiveData>> load(
    int page,
    ArchiveFetch fetch, {
    bool retry = true,
  }) async {
    if (page < 1) return const Error('投稿页码无效');
    if (_first == null) {
      final result = await fetch(1);
      if (result is Error) return result;
      _first = result.dataOrNull;
    }
    final count = _first?.page?.count;
    if (count == null || count < 0) {
      reset();
      return const Error('未获取到投稿数量，请刷新重试');
    }
    final end = count - (page - 1) * size;
    if (end <= 0 && page != 1) return const Error('投稿数量已变化，请刷新重试');
    final start = (end - size).clamp(0, count);
    final items = <VListItemModel>[];
    for (int i = end - 1; i >= start;) {
      final physical = i ~/ size + 1;
      SearchArchiveData? data = physical == 1
          ? _first
          : physical == _boundaryPage
          ? _boundary
          : null;
      if (data == null) {
        final result = await fetch(physical);
        if (result is Error) return result;
        data = result.dataOrNull;
      }
      final rows = data?.list?.vlist;
      if (data?.page?.count != count ||
          rows == null ||
          rows.length <= i % size) {
        // A new upload/deletion can shift the page boundary during the read.
        reset();
        if (retry) return load(page, fetch, retry: false);
        return const Error('投稿分页不完整，请刷新重试');
      }
      _boundaryPage = physical;
      _boundary = data;
      final base = (physical - 1) * size;
      while (i >= start && i >= base) {
        items.add(rows[i - base]);
        i--;
      }
    }
    // CommonListController appends in-place. Never expose the cached lists.
    return Success(
      SearchArchiveData(
        page: Page(count: count),
        list: SearchArchiveList.fromJson(const {})
          ..tags = _first?.list?.tags?.toList()
          ..vlist = items,
      ),
    );
  }
}
