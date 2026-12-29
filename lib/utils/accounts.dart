import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/pages/mine/controller.dart';
import 'package:PiliPlus/services/alerts/bridge.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/login_utils.dart';
import 'package:PiliPlus/utils/request_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart' show Options;
import 'package:hive_ce/hive.dart';

abstract final class Accounts {
  static late final Box<LoginAccount> account;
  static final List<Account> accountMode = List.filled(
    AccountType.values.length,
    AnonymousAccount(),
  );
  static bool get isMainVip =>
      main.isLogin &&
      Pref.userInfoCache?.mid == main.mid &&
      Pref.userInfoCache?.vipStatus == 1;
  static bool get isVideoVip => main == video ? isMainVip : true;
  static Account get main => accountMode[AccountType.main.index];
  static Account get video => accountMode[AccountType.video.index];
  static Account get heartbeat => accountMode[AccountType.heartbeat.index];
  static Account get history {
    final heartbeat = Accounts.heartbeat;
    if (heartbeat is AnonymousAccount) {
      return Accounts.main;
    }
    return heartbeat;
  }
  // static set main(Account account) => set(AccountType.main, account);

  static Future<void> init() async {
    account = await Hive.openBox(
      'account',
      compactionStrategy: (int entries, int deletedEntries) {
        return deletedEntries > 2;
      },
    );
  }

  static Future<void> refresh() {
    accountMode.fillRange(0, accountMode.length, AnonymousAccount());
    for (final a in account.values) {
      for (final t in a.type) {
        accountMode[t.index] = a;
      }
    }
    return Future.wait(
      (accountMode.toSet()..removeWhere((i) => i.activated)).map(
        Request.buvidActive,
      ),
    );
  }

  static Future<void> saveLogin(LoginAccount session) async {
    final previous = account.get(session.mid.toString());
    await session.saveLogin();
    if (session.retired || previous == null) return;
    for (final mode in AccountType.values) {
      if (identical(accountMode[mode.index], previous)) {
        accountMode[mode.index] = session;
      }
    }
  }

  static Future<void> clearSaved() async {
    for (final saved in account.values) {
      saved.retire();
    }
    final mids = account.values.map((v) => v.mid).toList();
    await account.clear();
    await _dropProfiles(mids);
    await AlertBridge.identityChanged();
  }

  static Future<void> clear() async {
    final clearing = clearSaved();
    for (int i = 0; i < AccountType.values.length; i++) {
      accountMode[i] = AnonymousAccount();
    }
    await clearing;
    await AnonymousAccount().delete();
    Request.buvidActive(AnonymousAccount());
  }

  static Future<void> deleteAll(Set<Account> accounts) async {
    final isLoginMain = Accounts.main.isLogin;
    for (int i = 0; i < AccountType.values.length; i++) {
      if (accounts.any((a) => identical(a, accountMode[i]))) {
        accountMode[i] = AnonymousAccount();
      }
    }
    await Future.wait(accounts.map((i) => i.delete()));
    await _dropProfiles(accounts.map((a) => a.mid));
    await AlertBridge.identityChanged();
    if (isLoginMain && !Accounts.main.isLogin) {
      await LoginUtils.onLogoutMain();
    }
  }

  static Future<void> set(AccountType key, Account account) async {
    if (account is LoginAccount && account.retired) throw StateError('登录状态已变更');
    final oldAccount = accountMode[key.index]..type.remove(key);
    accountMode[key.index] = account..type.add(key);
    await Future.wait([
      ?account.onChange(),
      if (!identical(oldAccount, account)) ?oldAccount.onChange(),
    ]);
    if (!identical(accountMode[key.index], account)) return;
    if (!identical(oldAccount, account) &&
        (key == AccountType.main || key == AccountType.recommend)) {
      await AlertBridge.identityChanged();
    }
    if (!account.activated) await Request.buvidActive(account);
    if (!identical(accountMode[key.index], account)) return;
    switch (key) {
      case AccountType.main:
        await (account.isLogin
            ? LoginUtils.onLoginMain()
            : LoginUtils.onLogoutMain());
        break;
      case AccountType.heartbeat:
        MineController.anonymity.value = !account.isLogin;
        await RequestUtils.syncHistoryStatus();
        break;
      default:
        break;
    }
  }

  @pragma("vm:prefer-inline")
  static Account get(AccountType key) {
    return accountMode[key.index];
  }

  static Map<String, LoginAccount> parseBackup(Map<String, dynamic> json) {
    final incoming = <String, LoginAccount>{};
    final assigned = <AccountType>{};
    try {
      for (final entry in json.entries) {
        final fresh = LoginAccount.fromJson(entry.value);
        if (fresh.mid <= 0 ||
            fresh.mid.toString() != entry.key ||
            fresh.csrf.isEmpty ||
            fresh.type.any(assigned.contains)) {
          throw const FormatException();
        }
        assigned.addAll(fresh.type);
        fresh.cookieJar.setBuvid3();
        incoming[entry.key] = fresh;
      }
    } catch (_) {
      // Cookie parsing errors can contain a copy of the offending value.
      throw const FormatException('账号备份数据不完整或账号用途冲突');
    }
    return incoming;
  }

  static Future<void> mergeSaved(Map<String, LoginAccount> incoming) async {
    final changes = Map.of(incoming);
    final claimed = incoming.values.expand((a) => a.type).toSet();
    final replaced = <LoginAccount>[];
    final previous = <LoginAccount, Set<AccountType>>{};
    for (final old in account.values) {
      final key = old.mid.toString();
      if (incoming.containsKey(key)) {
        replaced.add(old);
      } else if (old.type.any(claimed.contains)) {
        // Persist just the conflicting roles. Otherwise a later Hive entry
        // could silently take the imported account's role on the next boot.
        previous[old] = Set.of(old.type);
        old.type.removeAll(claimed);
        changes[key] = old;
      }
    }
    try {
      await account.putAll(changes);
    } catch (_) {
      previous.forEach((session, roles) => session.type.addAll(roles));
      rethrow;
    }
    for (final old in replaced) {
      old.retire();
    }
  }

  static Future<void> importJsonAccount(Map<String, dynamic> json) async {
    final incoming = parseBackup(json);
    if (incoming.isEmpty) return;
    final hadMain = main.isLogin;
    await mergeSaved(incoming);
    await AlertBridge.identityChanged();
    await refresh();
    MineController.anonymity.value = !heartbeat.isLogin;
    if (main.isLogin) {
      await LoginUtils.onLoginMain();
    } else if (hadMain) {
      await LoginUtils.onLogoutMain();
    }
  }

  static String _profileKey(int mid) => 'accountProfile/$mid';

  static Future<void> _dropProfiles(Iterable<int> ids) async {
    if (Hive.isBoxOpen('localCache')) {
      await GStorage.localCache.deleteAll(ids.map(_profileKey));
    }
  }

  static ({String? face, String? uname}) getAccountProfile(int mid) {
    if (mid <= 0 || !Hive.isBoxOpen('localCache')) {
      return (face: null, uname: null);
    }
    final item = GStorage.localCache.get(_profileKey(mid));
    if (item is Map) {
      return (face: item['face'] as String?, uname: item['uname'] as String?);
    }
    return (face: null, uname: null);
  }

  static Future<void> cacheAccountProfile(
    int mid, {
    String? face,
    String? uname,
  }) async {
    if (mid <= 0 ||
        !Hive.isBoxOpen('localCache') ||
        !Hive.isBoxOpen('account') ||
        account.get(mid.toString())?.isLogin != true) {
      return;
    }
    final old = getAccountProfile(mid);
    final avatar = face?.isNotEmpty == true ? face : old.face;
    final name = uname?.isNotEmpty == true ? uname : old.uname;
    if (old.face == avatar && old.uname == name) return;
    try {
      await GStorage.localCache.put(_profileKey(mid), {
        'face': avatar,
        'uname': name,
      });
    } catch (_) {
      // A disk cache failure must not prevent normal login.
    }
  }

  static Future<void> fetchAccountProfile(LoginAccount session) async {
    if (session.retired) return;
    try {
      final res = await Request().get(
        Api.userInfo,
        options: Options(extra: {'account': session}),
      );
      if (session.retired ||
          !identical(account.get(session.mid.toString()), session)) {
        return;
      }
      final info = res.data['data'];
      if (res.data['code'] == 0 &&
          info is Map &&
          info['isLogin'] == true &&
          info['mid'].toString() == session.mid.toString()) {
        await cacheAccountProfile(
          session.mid,
          face: info['face'] as String?,
          uname: info['uname'] as String?,
        );
      }
    } catch (_) {
      // Still allow switching by UID when offline.
    }
  }
}
