import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/member.dart';
import 'package:PiliPlus/models/common/member/archive_order_type_web.dart';
import 'package:PiliPlus/models_new/member/search_archive/data.dart';
import 'package:PiliPlus/models_new/member/search_archive/slist.dart';
import 'package:PiliPlus/models_new/member/search_archive/vlist.dart';
import 'package:PiliPlus/pages/member_video_web/archive/mobile_fallback.dart';
import 'package:PiliPlus/pages/member_video_web/archive/oldest_pages.dart';
import 'package:PiliPlus/pages/member_video_web/base/controller.dart';
import 'package:get/get.dart';

class MemberVideoWebCtr
    extends
        BaseVideoWebCtr<
          SearchArchiveData,
          VListItemModel,
          ArchiveOrderTypeWeb
        > {
  int? _totalCount;
  @override
  final Rx<ArchiveOrderTypeWeb> order = Rx(.pubdate);

  int tid = 0;
  String? specialType;
  List<ListTag>? tags;

  @override
  List<VListItemModel>? getDataList(SearchArchiveData response) {
    return response.list?.vlist;
  }

  @override
  bool customHandleResponse(
    bool isRefresh,
    Success<SearchArchiveData> response,
  ) {
    if (isRefresh) {
      final data = response.response;
      if (showingAppArchive) {
        count = data.page?.count;
        totalPage = null;
        this.tags = null;
        return false;
      }
      if (data.page?.count case final count?) {
        if (tid == 0 && specialType == null) {
          _totalCount = count;
        }
        this.count = count;
        totalPage = (count / ps).ceil();
      }
      final tags = data.list?.tags;
      if (tags?.isNotEmpty ?? false) {
        this.tags = tags!
          ..insert(0, ListTag(tid: 0, name: '全部类型', count: _totalCount));
      }
    }
    return false;
  }

  final _oldest = OldestArchivePages(ps);
  MobileArchiveFallback? _mobile;
  bool get showingAppArchive => _mobile != null;

  Future<LoadingState<SearchArchiveData>> _appPage(
    MobileArchiveFallback source,
  ) async {
    final result = await MemberHttp.spaceArchive(
      type: .video,
      mid: source.mid,
      order: source.order,
      aid: source.cursor,
    );
    final page = source.accept(result);
    if (page.isSuccess) {
      _mobile = source;
      isEnd = source.finished;
    }
    return page;
  }

  @override
  Future<void> onRefresh() {
    if (isLoading) return Future.value();
    _oldest.reset();
    _mobile = null;
    return super.onRefresh();
  }

  @override
  Future<LoadingState<SearchArchiveData>> customGetData() async {
    if (_mobile case final source?) return _appPage(source);
    final selected = order.value;
    Future<LoadingState<SearchArchiveData>> fetch(int pn) =>
        MemberHttp.searchArchive(
          mid: mid,
          ps: ps,
          pn: pn,
          order: selected == .oldest ? .pubdate : selected,
          tid: tid,
          specialType: specialType,
        );
    final web = await (selected == .oldest
        ? _oldest.load(page, fetch)
        : fetch(page));
    if (web is! Error || isClosed) return web;
    final source = MobileArchiveFallback.forError(
      error: web,
      mid: mid,
      page: page,
      tid: tid,
      specialType: specialType,
      order: selected,
    );
    if (source == null) return web;
    final fallback = await _appPage(source);
    return fallback.isSuccess ? fallback : web;
  }
}
