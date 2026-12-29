import 'package:PiliPlus/models_new/video/video_detail/data.dart';
import 'package:PiliPlus/models_new/video/video_detail/episode.dart';
import 'package:PiliPlus/models_new/video/video_detail/section.dart';
import 'package:PiliPlus/models_new/video/video_detail/ugc_season.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/season_navigation.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/widgets/season.dart';
import 'package:PiliPlus/plugin/pl_player/models/play_repeat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' show Rx;
import 'package:material_ui/material_ui.dart';

class _Intro extends Fake implements UgcIntroController {
  @override
  final videoDetail = Rx(VideoDetailData());
  @override
  final indexNotifier = ValueNotifier(null);
  @override
  int get sectionIndex => 0;
  @override
  int get seasonIndex => 1;

  @override
  String get bvid => 'b';
  @override
  int? get seasonCid => 2;
  int? selected;
  @override
  Future<bool> onChangeEpisode(
    BaseEpisodeItem episode, {
    bool isStein = false,
  }) async {
    selected = episode.cid;
    return true;
  }
}

void main() {
  final a = EpisodeItem(bvid: 'a', cid: 1),
      b = EpisodeItem(bvid: 'b', cid: 2),
      c = EpisodeItem(bvid: 'c', cid: 3);
  UgcSeason season() => UgcSeason(
    title: '很长的合集标题' * 8,
    sections: [
      SectionItem(episodes: [a, b]),
      SectionItem(),
      SectionItem(episodes: [EpisodeItem(), c]),
    ],
  );
  test('neighbor follows the displayed order across sections and stops at the edges', () {
    final s = season();
    expect(seasonNeighbors(s, cid: 2), (previous: a, next: c));
    expect(seasonNeighbors(s, bvid: 'b'), (previous: a, next: c));
    expect(seasonNeighbors(s, cid: 1).previous, isNull);
    expect(seasonNeighbors(s, cid: 3).next, isNull);
    expect(seasonNeighbors(s, cid: 999), (previous: null, next: null));
    s.sections!.first.episodes = [b, a];
    expect(seasonNeighbors(s, cid: 1), (previous: b, next: c));
  });
  test('skips unavailable and duplicate entries before wrapping a list', () {
    final order = EpisodeOrder(
      [a, EpisodeItem(cid: 0), b, b, EpisodeItem()],
      cid: 2,
    );
    expect(order.adjacent(forward: true), isNull);
    expect(order.adjacent(forward: true, wrap: true), a);
    expect(order.adjacent(forward: false), a);
    final first = EpisodeOrder([a, b], cid: 1);
    expect(first.adjacent(forward: false), isNull);
    expect(first.adjacent(forward: false, wrap: true), b);
    expect(
      EpisodeOrder([a, a], cid: 1).adjacent(forward: true, wrap: true),
      isNull,
    );
  });

  test('locates a queue upload from a non-representative part CID', () {
    final entries = [a, EpisodeItem(cid: 20, aid: 33, bvid: 'b'), c];
    final byBvid = EpisodeOrder(entries, cid: 22, bvid: 'b');
    expect(byBvid.adjacent(forward: true), c);
    expect(EpisodeOrder(entries, cid: 22, aid: 33).adjacent(forward: false), a);
    final missing = EpisodeOrder(entries, cid: 22);
    expect(missing.adjacent(forward: true, wrap: true), isNull);
  });

  test('collection completion policy respects queue, loop and multipart boundaries', () {
    for (final mode in PlayRepeat.values) {
      expect(
        SeasonPlayback.inherit.resolve(
          mode,
          inSeason: true,
          queue: false,
          moreParts: false,
        ),
        mode,
      );
      expect(
        SeasonPlayback.stop.resolve(
          mode,
          inSeason: false,
          queue: false,
          moreParts: false,
        ),
        mode,
      );
      expect(
        SeasonPlayback.advance.resolve(
          mode,
          inSeason: true,
          queue: true,
          moreParts: false,
        ),
        mode,
      );
      expect(
        SeasonPlayback.stop.resolve(
          mode,
          inSeason: true,
          queue: false,
          moreParts: true,
        ),
        mode,
      );
    }
    expect(
      SeasonPlayback.advance.resolve(
        .pause,
        inSeason: true,
        queue: false,
        moreParts: false,
      ),
      PlayRepeat.listOrder,
    );
    expect(
      SeasonPlayback.stop.resolve(
        .listOrder,
        inSeason: true,
        queue: false,
        moreParts: false,
      ),
      PlayRepeat.pause,
    );
    expect(
      SeasonPlayback.advance.resolve(
        .singleCycle,
        inSeason: true,
        queue: false,
        moreParts: false,
      ),
      PlayRepeat.singleCycle,
    );
  });
  testWidgets(
    'both episode buttons and selection remain accessible in a narrow panel',
    (tester) async {
      final intro = _Intro();
      intro.videoDetail.value.ugcSeason = season();
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 228,
              child: SeasonPanel(
                ugcIntroController: intro,
                showEpisodes: ({required type, episodeType}) => opened = true,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('合集上一集'));
      expect(intro.selected, 1);
      await tester.tap(find.byTooltip('合集下一集'));
      expect(intro.selected, 3);
      expect(opened, isFalse);
      await tester.tap(find.textContaining('合集：'));
      expect(opened, isTrue);
    },
  );
}
