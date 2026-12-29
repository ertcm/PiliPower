import 'dart:typed_data';

import 'package:PiliPlus/services/bubble_read_service.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  setUpAll(() async {
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
    GStorage.localCache = await Hive.openBox('cache', bytes: Uint8List(0));
  });
  tearDownAll(Hive.close);
  test('session markers survive nested pages but not a full exit', () {
    Pref.bubbleReadEnable = false;
    BubbleReadService.markRead('1');
    Pref.bubbleReadEnable = true;
    expect(BubbleReadService.isRead('1'), isFalse);
    final list = BubbleReadService.enterPage();
    final nested = BubbleReadService.enterPage();
    BubbleReadService.markRead('2');
    BubbleReadService.leavePage(nested);
    expect(BubbleReadService.isRead('2'), isTrue);
    BubbleReadService.leavePage(list);
    expect(BubbleReadService.isRead('2'), isFalse);
  });
  test(
    'persistent records, including imported lists, can be cleared',
    () async {
      Pref.bubbleReadEnable = true;
      Pref.bubbleReadPersistent = true;
      await GStorage.localCache.put(LocalCacheKey.bubbleReadDynIds, ['1', '1']);
      final token = BubbleReadService.enterPage();
      BubbleReadService.markRead('2');
      BubbleReadService.leavePage(token);
      expect(BubbleReadService.isRead('1'), isTrue);
      expect(BubbleReadService.count, 2);
      BubbleReadService.clearAll();
      expect(BubbleReadService.count, 0);
    },
  );
}
