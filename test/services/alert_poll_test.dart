import 'dart:io';

import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/services/alerts/poll.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  late Directory dir;
  late File file;
  late Box<LoginAccount> live;
  LoginAccount fixture(String id, AccountType type) => LoginAccount(
    cookieJar: BiliCookieJar.fromJson({
      'DedeUserID': id,
      'SESSDATA': 'mock',
      'bili_jct': 'test',
    }),
    type: {type},
    buvid: 'example',
  );
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('power_alert_test');
    Hive.init(dir.path);
    GStorage.regAdapter();
    file = File('${dir.path}/account.hive');
    live = await Hive.openBox<LoginAccount>('account');
  });
  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });
  test('headless job does not lock or mutate live login data', () async {
    await live.put('111', fixture('111', .main));
    await live.put('777', fixture('777', .recommend));
    await live.flush();
    final before = await file.readAsBytes();
    final snapshot = await AlertAccounts.read(file);
    expect(snapshot.main?.mid, 111);
    expect(snapshot.recommend?.mid, 777);
    expect(await snapshot.unchanged(), isTrue);
    expect(await file.readAsBytes(), before);
    expect(live.isOpen, isTrue);
    await live.delete('111');
    await live.flush();
    expect(await snapshot.unchanged(), isFalse);
    final next = await AlertAccounts.read(file);
    expect(next.main, isNull);
    expect(next.recommend?.mid, 777);
  });
  test(
    'selection uses local filter snapshots without locking open boxes',
    () async {
      final settings = await Hive.openBox('setting');
      final cache = await Hive.openBox('localCache');
      final progress = await Hive.openBox<int>('watchProgress');
      await settings.putAll({
        'minDurationForRcmd': 90,
        'banWordForRecommend': 'demo',
      });
      await cache.put('blackMids', <int>{123});
      await progress.putAll({'345': 1200, '456': 0});
      await Future.wait([settings.flush(), cache.flush(), progress.flush()]);
      final snapshot = await AlertAccounts.read(file);
      final rules = await snapshot.rules();
      expect(rules.blocked, {123});
      expect(rules.played, {345});
      expect(rules.blockedTitle?.hasMatch('Demo'), isTrue);
      expect(rules.minSeconds, 90);
      expect(settings.isOpen && cache.isOpen && progress.isOpen, isTrue);
      expect(await snapshot.unchanged(), isTrue);
    },
  );
  test('guest check quietly skips authenticated endpoints', () async {
    await live.clear();
    await live.flush();
    final result = await AlertPoll.check({
      'accountPath': file.path,
      'follow': true,
    });
    expect(result['notices'], isEmpty);
    expect(result['summary'], contains('登录'));
    expect(result['primed'], isFalse);
  });
  test('missing account data never falls back to a different path', () async {
    await expectLater(
      AlertAccounts.read(File('${dir.path}/missing')),
      throwsFormatException,
    );
  });

  test(
    'anonymous special picks cannot borrow a logged-in main identity',
    () async {
      await live.put('111', fixture('111', .main));
      await live.flush();
      final result = await AlertPoll.check({
        'accountPath': file.path,
        'role': 2,
        'recScope': 1,
        'preview': true,
        'recommend': true,
      });
      expect(result['notices'], isEmpty);
      expect(result['summary'], contains('特别关注需要登录推荐账号'));
    },
  );
}
