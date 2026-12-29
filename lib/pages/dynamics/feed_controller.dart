import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart'
    show SliverToBoxAdapter, TextButton, Text, Widget;

/// Both the following feed and user spaces can have whole pages removed by
/// local filters. A page without visible posts is not necessarily the end.
abstract class DynamicFeedController
    extends CommonListController<DynamicsDataModel, DynamicItemModel> {
  static const pageBudget = 5;
  final _cursors = <String>{};
  final _ids = <String>{};
  int _generation = 0;
  String? offset;
  final _prompt = RxnString();

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isClosed || (!isRefresh && (isLoading || isEnd))) return;
    if (isRefresh) {
      _generation++;
      _cursors.clear();
      _ids.clear();
      offset = null;
      isEnd = false;
    }
    final generation = _generation;
    bool current() => !isClosed && generation == _generation;
    isLoading = true;
    _prompt.value = null;
    try {
      for (var i = 0; i < pageBudget; i++) {
        final result = await customGetData();
        if (!current()) return;
        if (result is! Success<DynamicsDataModel>) {
          _fail(isRefresh, result is Error ? result : const Error('动态加载失败'));
          return;
        }
        final data = result.response;
        final next = data.offset;
        isEnd =
            data.hasMore == false ||
            next == null ||
            next.isEmpty ||
            next == '-1' ||
            !_cursors.add(next);
        offset = next;
        final fresh = <DynamicItemModel>[];
        for (final item in data.items ?? const <DynamicItemModel>[]) {
          final id = item.idStr?.toString();
          if (id == null || id.isEmpty || _ids.add(id)) fresh.add(item);
        }
        if (fresh.isEmpty && !isEnd && i + 1 < pageBudget) continue;
        if (fresh.isEmpty && !isEnd) {
          _prompt.value = '本批无可显示的动态，点击继续加载';
        }
        if (isRefresh) {
          loadingState.value = Success(fresh);
        } else if (fresh.isNotEmpty) {
          loadingState.value.dataOrNull?.addAll(fresh);
          loadingState.refresh();
        }
        return;
      }
    } catch (_) {
      if (current()) _fail(isRefresh, const Error('动态加载失败，请重试'));
    } finally {
      if (current()) isLoading = false;
    }
  }

  void _fail(bool isRefresh, Error error) {
    if (isRefresh) {
      loadingState.value = error;
    } else {
      _prompt.value = '加载失败，点击重试';
    }
  }

  // An item builder can run more than once. Never let it bypass the budget
  // or auto-retry a failing request.
  void loadMoreIfNeeded() {
    if (_prompt.value == null) onLoadMore();
  }

  Widget get continuation => Obx(() {
    final label = _prompt.value;
    return SliverToBoxAdapter(
      child: label == null
          ? null
          : TextButton(onPressed: onLoadMore, child: Text(label)),
    );
  });

  bool get canContinue => _prompt.value != null;
}
