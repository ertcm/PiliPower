import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:get/get.dart';

abstract class CommonDataController<R, T> extends CommonController<R, T> {
  @override
  Rx<LoadingState<T>> loadingState = LoadingState<T>.loading().obs;

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isClosed || isLoading) return;
    isLoading = true;
    try {
      final LoadingState<R> res = await customGetData();
      if (isClosed) return;
      if (res is Success<R>) {
        if (!customHandleResponse(isRefresh, res)) {
          loadingState.value = res as LoadingState<T>;
        }
      } else {
        if (isRefresh && !handleError(res is Error ? res.errMsg : null)) {
          loadingState.value = res is Error ? res : const Error('加载失败，请重试');
        }
      }
    } catch (_) {
      if (!isClosed && isRefresh && loadingState.value is Loading) {
        loadingState.value = const Error('加载失败，请重试');
      }
      rethrow;
    } finally {
      isLoading = false;
    }
  }

  @override
  Future<void> onReload() {
    loadingState.value = LoadingState<T>.loading();
    return super.onReload();
  }
}
