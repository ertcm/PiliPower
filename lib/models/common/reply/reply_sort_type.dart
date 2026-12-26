import 'package:PiliPlus/models/common/enum_with_label.dart';

enum ReplySortType implements EnumWithLabel {
  time('最新评论', '最新', label: '最新优先'),
  hot('最热评论', '最热', label: '最热优先'),
  select('精选评论', '精选'),
  // Keep the persisted indices and the visibility check's sort=0 intact.
  oldest('最旧评论', '最旧', label: '最旧优先'),
  ;

  static const enabled = [hot, time, oldest];

  @override
  final String label;
  final String desc;
  final String descShort;
  const ReplySortType(this.desc, this.descShort, {this.label = ''});
}
