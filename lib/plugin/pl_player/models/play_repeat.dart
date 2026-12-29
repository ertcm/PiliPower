import 'package:PiliPlus/models/common/enum_with_label.dart';

enum PlayRepeat implements EnumWithLabel {
  pause('播完暂停'),
  listOrder('顺序播放'),
  singleCycle('单个循环'),
  listCycle('列表循环'),
  autoPlayRelated('自动连播'),
  ;

  @override
  final String label;
  const PlayRepeat(this.label);
}

/// A per-collection override. Never replace the global repeat mode.
enum SeasonPlayback implements EnumWithLabel {
  inherit('跟随播放顺序'),
  stop('播完本集停止'),
  advance('自动播放下一集');

  @override
  final String label;
  const SeasonPlayback(this.label);

  PlayRepeat resolve(
    PlayRepeat mode, {
    required bool inSeason,
    required bool queue,
    required bool moreParts,
  }) {
    if (!inSeason ||
        queue ||
        mode == PlayRepeat.singleCycle ||
        this == inherit) {
      return mode;
    }
    if (this == stop) return moreParts ? mode : PlayRepeat.pause;
    return mode == PlayRepeat.pause ? PlayRepeat.listOrder : mode;
  }
}
