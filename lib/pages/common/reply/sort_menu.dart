import 'package:PiliPlus/common/widgets/sort_menu.dart';
import 'package:PiliPlus/models/common/reply/reply_sort_type.dart';
import 'package:PiliPlus/pages/common/reply/reply_controller.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ReplySortMenu extends StatelessWidget {
  const ReplySortMenu(this.controller, {this.contextLabel, super.key});

  final ReplyController<dynamic> controller;
  final String? contextLabel;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final order = controller.sortType.value;
      return SortMenu<ReplySortType>(
        tooltip: '评论排序',
        items: ReplySortType.enabled,
        value: order,
        caption: contextLabel ?? order.descShort,
        onSelected: order == .select
            ? null
            : (next) {
                if (!context.mounted ||
                    controller.isClosed ||
                    controller.isLoading ||
                    (next == order && contextLabel == null)) {
                  return;
                }
                // The panel may be attached to an inherited nested controller.
                // Reset only the list containing this button, not the video.
                final position = Scrollable.maybeOf(context)?.position;
                if (position != null &&
                    position.hasContentDimensions &&
                    position.pixels > position.minScrollExtent) {
                  position.jumpTo(position.minScrollExtent);
                }
                controller.queryBySort(next);
              },
      );
    });
  }
}
