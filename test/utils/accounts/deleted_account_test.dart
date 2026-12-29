import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

LoginAccount _account() => LoginAccount(
  cookieJar: BiliCookieJar.fromJson({
    'DedeUserID': '123',
    'bili_jct': 'csrf',
  }),
  accessKey: 'example',
  refresh: 'fixture',
  buvid: 'test-device-id',
);

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('piliplus-account-test-');
    Hive.init(tempDir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    await GStorage.setting.put(SettingBoxKey.buvid, 'test-device-id');
    Accounts.account = await Hive.openBox<LoginAccount>('account');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  setUp(() => Accounts.account.clear());

  tearDownAll(() async {
    await Hive.close();
    await tempDir.delete(recursive: true);
  });

  test(
    'a delayed response cannot resurrect accounts after a local reset',
    () async {
      final old = _account();
      await old.saveLogin();
      final clearing = Accounts.clearSaved();
      expect(old.retired, isTrue);
      await old.onChange();
      await clearing;
      expect(Accounts.account.isEmpty, isTrue);
    },
  );

  test(
    'switch profiles stay private to saved accounts and disappear on reset',
    () async {
      final account = _account();
      await account.saveLogin();
      await Accounts.cacheAccountProfile(123, face: 'faceA', uname: 'nameA');
      await Accounts.cacheAccountProfile(456, face: 'faceB');
      expect(Accounts.getAccountProfile(123).face, 'faceA');
      expect(Accounts.getAccountProfile(123).uname, 'nameA');
      expect(Accounts.getAccountProfile(456).face, isNull);
      await Accounts.clearSaved();
      expect(Accounts.getAccountProfile(123).face, isNull);
      await Accounts.cacheAccountProfile(123, face: 'late');
      expect(Accounts.getAccountProfile(123).face, isNull);
    },
  );

  test('same UID renewal survives stale saves and late logout', () async {
    final old = _account();
    await old.saveLogin();
    final renewed = _account();
    final pending = renewed.saveLogin();
    await old.onChange();
    await pending;
    await old.delete();
    expect(old.retired, isTrue);
    expect(Accounts.account.get('123'), same(renewed));
    expect(renewed.isLogin, isTrue);
  });

  test('import transfers selected account roles only and retires the replaced session', () async {
    final original = _account()
      ..type.addAll([AccountType.main, AccountType.video]);
    await original.saveLogin();
    final json = {
      'cookies': {'DedeUserID': '456', 'bili_jct': 'example'},
      'type': [AccountType.video.index],
      'buvid': 'test-device',
    };
    await Accounts.mergeSaved(Accounts.parseBackup({'456': json}));
    expect(Accounts.account.get('123')!.type, {AccountType.main});
    final old = Accounts.account.get('456')!;
    expect(old.type, {AccountType.video});
    await Accounts.mergeSaved(Accounts.parseBackup({'456': json}));
    expect(old.retired, isTrue);
    await old.delete();
    expect(Accounts.account.get('456')!.isLogin, isTrue);
  });

  test(
    'invalid role, conflicting owner and UID mismatch reject the entire backup',
    () async {
      final original = _account();
      await original.saveLogin();
      Map<String, dynamic> fixture(int id, int role) => {
        'cookies': {'DedeUserID': id.toString(), 'bili_jct': 'test-cookie'},
        'type': [role],
      };
      for (final json in [
        {'123': fixture(111, 0)},
        {'123': fixture(123, 10)},
        {'123': fixture(123, 0), '456': fixture(456, 0)},
        {
          '123': {
            'cookies': {'DedeUserID': '123', 'bili_jct': 'test-cookie\n'},
          },
        },
      ]) {
        await expectLater(
          Accounts.importJsonAccount(json),
          throwsA(
            isA<FormatException>().having(
              (e) => e.toString(),
              'redacted',
              isNot(contains('test-cookie')),
            ),
          ),
        );
        expect(Accounts.account.get('123'), same(original));
        expect(original.retired, isFalse);
      }
    },
  );

  test('cookie input trims fields and retains embedded equals signs', () {
    final values = BiliCookieJar.parseHeader(
      ' DedeUserID=123 ; SESSDATA=a=b=c; ; bili_jct=t; ',
    );
    expect(values, {'DedeUserID': '123', 'SESSDATA': 'a=b=c', 'bili_jct': 't'});
  });

  test(
    'CSRF changes take effect immediately and expire with the session',
    () async {
      final account = _account();
      expect(account.csrf, 'csrf');
      await account.cookieJar.saveFromResponse(
        Uri.parse('https://www.bilibili.com'),
        [Cookie('bili_jct', 'replacement')..setBiliDomain()],
      );
      expect(account.csrf, 'replacement');
      account.retire();
      expect(account.csrf, isEmpty);
      expect(account.isLogin, isFalse);
      expect(account.onChange(), isNull);
    },
  );

  test(
    'a cookie-only login skips token renewal and keeps the session',
    () async {
      final account = LoginAccount(cookieJar: _account().cookieJar);
      await account.refreshTokenIfNeeded();
      expect(account.isLogin, isTrue);
      expect(account.revision, 0);
      expect(account.accessKey, isNull);
    },
  );

  test('late account changes cannot recreate a deleted account', () async {
    final account = _account();
    await account.onChange();
    expect(Accounts.account.containsKey('123'), isTrue);

    final lateResponse = Completer<void>();
    final persistLateResponse = lateResponse.future.then((_) {
      account.cookieJar.saveFromResponse(
        Uri.parse('https://www.bilibili.com'),
        [Cookie('SESSDATA', 'late-cookie')..setBiliDomain()],
      );
      return account.onChange();
    });

    await account.delete();
    lateResponse.complete();
    await persistLateResponse;

    expect(Accounts.account.containsKey('123'), isFalse);
  });

  test(
    'delete tombstone is active before asynchronous deletion completes',
    () async {
      final account = _account();
      await account.onChange();

      final deletion = account.delete();
      await account.onChange();
      await deletion;

      expect(Accounts.account.containsKey('123'), isFalse);
    },
  );
}
