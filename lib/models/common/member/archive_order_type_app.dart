import 'package:PiliPlus/models/common/enum_with_label.dart';

enum ArchiveOrderTypeApp with EnumWithLabel {
  pubdate('最新发布'),
  click('最多播放'),
  oldest('最旧发布'),
  ;

  @override
  final String label;
  const ArchiveOrderTypeApp(this.label);

  String get apiOrder => this == oldest ? pubdate.name : name;
}
