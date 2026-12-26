import 'package:PiliPlus/models/common/sponsor_block/action_type.dart';
import 'package:PiliPlus/models/common/sponsor_block/segment_model.dart';
import 'package:PiliPlus/models/common/sponsor_block/skip_type.dart';
import 'package:PiliPlus/pages/sponsor_block/segment_playback.dart';
import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/models/common/sponsor_block/post_segment_model.dart';
import 'package:PiliPlus/models_new/sponsor_block/segment_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an edit must be valid for the current episode before upload', () {
    final item = PostSegmentModel(
      segment: Pair(first: 1, second: 4),
      category: .sponsor,
      actionType: .skip,
    );
    final submitted = item.snapshot;
    expect(item.validFor(4), isTrue);
    expect(item.validFor(3), isFalse);
    item.segment.second = 1;
    expect(item.snapshot, isNot(submitted));
    expect(item.validFor(4), isFalse);
    item.actionType = .full;
    expect(item.validFor(4), isTrue);
    item.segment.first = double.nan;
    expect(item.validFor(4), isFalse);
  });

  test('bad rows and foreign episodes cannot displace a valid mark', () {
    const good = {
      'cid': 5,
      'UUID': 'example',
      'category': 'sponsor',
      'actionType': 'skip',
      'segment': [1.1, 2.2],
    };
    final items = SegmentItemModel.decodeList([
      null,
      {...good, 'cid': 6},
      {
        ...good,
        'segment': [3, 1],
      },
      good,
      good,
      {...good, 'category': 'unknown'},
    ], cid: 5);
    expect(items.single.segment, [1100, 2200]);
    expect(
      SegmentItemModel.fromCache([items.single.toJson()])!.single.segment,
      [1100, 2200],
    );
  });

  SegmentModel item(
    int a,
    int b, {
    SkipType mode = SkipType.alwaysSkip,
    ActionType action = ActionType.skip,
  }) => SegmentModel(
    uuid: '$a-$b',
    segmentType: .sponsor,
    segment: (a, b),
    skipType: mode,
    action: action,
  );
  test('non-skipping markers never shadow an active automatic jump', () {
    final items = [
      item(0, 1400, mode: .showOnly),
      item(300, 900, mode: .skipManually),
      item(330, 1100),
      item(350, 1450),
    ];
    expect(segmentPlayback(items, 250).jump, isNull);
    final step = segmentPlayback(items, 510);
    expect(step.jump, items.last);
    expect(step.prompt, isNull);
    expect(segmentPlayback(items, 515).jump, isNull);
    expect(segmentPlayback(items, 522).prompt, isNull);
    expect(segmentPlayback(items, 1500).jump, isNull);
    expect(segmentPlayback(items, 510).jump, items.last);
  });
  test('manual prompts expire on leaving and rearm on re-entry', () {
    final mark = item(800, 810, mode: .skipManually, action: .mute);
    expect(segmentPlayback([mark], 800).prompt, mark);
    expect(segmentPlayback([mark], 809).prompt, isNull);
    expect(segmentPlayback([mark], 810).prompt, isNull);
    expect(segmentPlayback([mark], 801).prompt, mark);
  });
  test('point, whole-video and out-of-range marks never consume a playback command', () {
    final items = [
      item(21, 40, action: .poi),
      item(20, 40, action: .full),
      item(0, 9000),
    ];
    final step = segmentPlayback(items, 24, duration: 2300);
    expect(step.jump, isNull);
    expect(step.mute, false);
  });
  test(
    'always-skip triggers only once while waiting for a position update',
    () {
      final span = item(1000, 10200);
      expect(segmentPlayback([span], 1000).jump, span);
      expect(segmentPlayback([span], 1150).jump, isNull);
      expect(segmentPlayback([span], 10200).jump, isNull);
      expect(segmentPlayback([span], 3456).jump, span);
    },
  );
}
