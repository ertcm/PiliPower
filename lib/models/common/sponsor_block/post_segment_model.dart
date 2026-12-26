import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_type.dart';

class PostSegmentModel {
  PostSegmentModel({
    required this.segment,
    required this.category,
    required this.actionType,
  });
  Pair<double, double> segment;
  SegmentType category;
  ActionType actionType;

  (double, double, SegmentType, ActionType) get snapshot =>
      (segment.first, segment.second, category, actionType);

  bool validFor(double duration) {
    final start = segment.first;
    final end = segment.second;
    if (!duration.isFinite ||
        duration <= 0 ||
        !start.isFinite ||
        !end.isFinite ||
        start < 0 ||
        end < start ||
        end > duration ||
        !category.toActionType.contains(actionType)) {
      return false;
    }
    return switch (actionType) {
      ActionType.poi || ActionType.full => start == end,
      ActionType.skip || ActionType.mute => end > start,
    };
  }
}
