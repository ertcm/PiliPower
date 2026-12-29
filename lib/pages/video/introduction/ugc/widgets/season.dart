import 'package:PiliPlus/models_new/video/video_detail/episode.dart';
import 'package:PiliPlus/models_new/video/video_detail/ugc_season.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/season_navigation.dart';
import 'package:material_ui/material_ui.dart';

class SeasonPanel extends StatefulWidget {
  const SeasonPanel({
    super.key,
    this.canTap = true,
    required this.showEpisodes,
    required this.ugcIntroController,
  });

  final bool canTap;
  final ShowEpisodes showEpisodes;
  final UgcIntroController ugcIntroController;

  @override
  State<SeasonPanel> createState() => _SeasonPanelState();
}

class _SeasonPanelState extends State<SeasonPanel> {
  late UgcSeason _ugcSeason;
  int get _sectionIndex => _ugcController.sectionIndex;
  int get _seasonIndex => _ugcController.seasonIndex;

  late ColorScheme colorScheme;
  late final _ugcController = widget.ugcIntroController;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    colorScheme = ColorScheme.of(context);
  }

  @override
  void dispose() {
    _ugcController.indexNotifier.removeListener(_listener);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _initIfNeeded();
    _ugcController.indexNotifier.addListener(_listener);
  }

  bool _initIfNeeded() {
    final ugcSeason = _ugcController.videoDetail.rawValue.ugcSeason;
    if (ugcSeason == null) return true;
    _ugcSeason = ugcSeason;
    return false;
  }

  void _listener() {
    final dispose = _initIfNeeded();
    if (dispose || !mounted) return;
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final neighbors = seasonNeighbors(
      _ugcSeason,
      cid: _ugcController.seasonCid,
      bvid: _ugcController.bvid,
    );
    final count =
        _ugcSeason.sections?.elementAtOrNull(_sectionIndex)?.episodes?.length ??
        0;
    return Padding(
      padding: const .only(top: 8, left: 2, right: 2),
      child: Material(
        color: colorScheme.onInverseSurface,
        borderRadius: const .all(.circular(6)),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                borderRadius: const .all(.circular(6)),
                onTap: widget.canTap
                    ? () => widget.showEpisodes(type: .season)
                    : null,
                child: Padding(
                  padding: const .fromLTRB(8, 10, 0, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '合集：${_ugcSeason.title ?? ""}',
                          style: const TextStyle(fontSize: 12),
                          maxLines: 1,
                          overflow: .ellipsis,
                        ),
                      ),
                      if (count > 0 && _seasonIndex < count)
                        Text(
                          '${_seasonIndex + 1}/$count',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.primary,
                          ),
                        ),
                      if (widget.canTap)
                        const Icon(
                          Icons.arrow_forward_ios_outlined,
                          size: 13,
                          semanticLabel: '查看选集',
                        ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: '合集上一集',
              onPressed: neighbors.previous == null
                  ? null
                  : () => _ugcController.onChangeEpisode(neighbors.previous!),
              icon: const Icon(Icons.skip_previous_rounded),
            ),
            IconButton(
              tooltip: '合集下一集',
              onPressed: neighbors.next == null
                  ? null
                  : () => _ugcController.onChangeEpisode(neighbors.next!),
              icon: const Icon(Icons.skip_next_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
