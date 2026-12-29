import 'package:PiliPlus/models_new/video/video_detail/episode.dart';
import 'package:PiliPlus/models_new/video/video_detail/ugc_season.dart';

/// The panel, manual skip and autoplay must agree on playable neighbors.
/// Match the actual part first. At a collection/queue boundary the currently
/// playing part may differ from the representative CID for that upload.
class EpisodeOrder<T extends BaseEpisodeItem> {
  EpisodeOrder(Iterable<T> source, {int? cid, String? bvid, int? aid})
    : items = source.where((e) => (e.cid ?? 0) > 0).toList(growable: false) {
    var i = cid == null ? -1 : items.indexWhere((e) => e.cid == cid);
    if (i < 0 && bvid != null && bvid.isNotEmpty) {
      i = items.indexWhere((e) => e.bvid == bvid);
    }
    if (i < 0 && aid != null && aid > 0) {
      i = items.indexWhere((e) => e.aid == aid);
    }
    index = i;
  }

  final List<T> items;
  late final int index;

  T? adjacent({required bool forward, bool wrap = false}) {
    if (index < 0) return null;
    final step = forward ? 1 : -1;
    for (var distance = 1; distance < items.length; distance++) {
      final i = index + step * distance;
      if (!wrap && (i < 0 || i >= items.length)) break;
      final entry = items[i % items.length];
      if (entry.cid != items[index].cid) return entry;
    }
    return null;
  }
}

Iterable<EpisodeItem> seasonEntries(UgcSeason season) =>
    season.sections?.expand((s) => s.episodes ?? const <EpisodeItem>[]) ??
    const <EpisodeItem>[];

typedef SeasonNeighbors = ({EpisodeItem? previous, EpisodeItem? next});

SeasonNeighbors seasonNeighbors(UgcSeason season, {int? cid, String? bvid}) {
  final order = EpisodeOrder(seasonEntries(season), cid: cid, bvid: bvid);
  return (
    previous: order.adjacent(forward: false),
    next: order.adjacent(forward: true),
  );
}
