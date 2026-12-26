import 'package:PiliPlus/models_new/space/space_archive/episodic_button.dart';
import 'package:PiliPlus/models_new/space/space_archive/item.dart';

class SpaceArchiveData {
  EpisodicButton? episodicButton;
  int? count;
  List<SpaceArchiveItem>? item;
  bool? hasNext;
  bool? hasPrev;
  int? next;

  SpaceArchiveData({
    this.episodicButton,
    this.count,
    this.item,
    this.hasNext,
    this.hasPrev,
    this.next,
  });

  /// The cursor API always serializes a batch newest-first. An unanchored
  /// request reports next/previous relative to the initial direction. Once an
  /// aid is present the flags are relative to the default (newest) order.
  void alignOldestFirst({required bool anchored}) {
    if (item case final items?) {
      item = items.reversed.toList();
    }
    if (anchored) {
      final previous = hasPrev;
      hasPrev = hasNext;
      hasNext = previous;
    }
  }

  factory SpaceArchiveData.fromJson(Map<String, dynamic> json) =>
      SpaceArchiveData(
        episodicButton: json['episodic_button'] == null
            ? null
            : EpisodicButton.fromJson(
                json['episodic_button'] as Map<String, dynamic>,
              ),
        count: json['count'] as int?,
        item: (json['item'] as List<dynamic>?)
            ?.map((e) => SpaceArchiveItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        hasNext: json['has_next'] as bool?,
        hasPrev: json['has_prev'] as bool?,
        next: json['next'],
      );
}
