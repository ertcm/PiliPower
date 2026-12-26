import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show FoldCard;
import 'package:PiliPlus/pages/common/reply/fold/reply_fold_mixin.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:material_ui/material_ui.dart';

mixin ReplyFooterMixin<T extends StatefulWidget, R> on State<T> {
  ColorScheme get colorScheme;
  BaseReplyFoldMixin<R> get controller;

  Widget buildFooter() {
    final fold = controller.foldCard;
    if (fold != null) return _buildFoldItem(fold);

    if (controller.filteredPage && !controller.isEnd) return _continue();
    if (!controller.isEnd &&
        ReplyFilters.instance.pauseAutoLoad(
          controller.loadingState.value.dataOrNull,
        )) {
      return Center(
        child: TextButton(
          onPressed: controller.onLoadMore,
          child: const Text('最近的评论已被过滤，继续加载'),
        ),
      );
    }
    controller.onLoadMore();
    return _buildFooter(controller.isEnd);
  }

  Widget _buildFoldItem(FoldCard fold) {
    return ViewSafeArea.bottom(
      child: Container(
        height: 125,
        alignment: .topCenter,
        child: Material(
          type: .transparency,
          child: InkWell(
            onTap: controller.loadFoldList,
            child: SizedBox(
              width: .infinity,
              child: Padding(
                padding: const .symmetric(vertical: 12),
                child: Text(
                  fold.bottomText,
                  textAlign: .center,
                  style: TextStyle(fontSize: 12, color: colorScheme.outline),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget buildEndItem() {
    return _buildFooter(true);
  }

  Widget _buildFooter(bool isEnd) {
    return ViewSafeArea.bottom(
      child: SizedBox(
        height: 125,
        child: Center(
          child: Text(
            textAlign: .center,
            isEnd ? '没有更多了' : '加载中...',
            style: TextStyle(fontSize: 12, color: colorScheme.outline),
          ),
        ),
      ),
    );
  }

  Widget _continue() => Center(
    child: TextButton(
      onPressed: controller.onLoadMore,
      child: const Text('本页没有可显示的评论，继续加载'),
    ),
  );

  Widget emptyWidget() {
    if (controller.foldCard case final fold?) return _buildFoldItem(fold);
    if (controller.filteredPage && !controller.isEnd) return _continue();
    return HttpError(
      errMsg: controller.count.value > 0 ? '没有可显示的评论' : '还没有评论',
      onReload: controller.onReload,
    );
  }
}
