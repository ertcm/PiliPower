import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/pages/mine/controller.dart';
import 'package:PiliPlus/services/alerts/bridge.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/login_utils.dart';
import 'package:PiliPlus/utils/request_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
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
    await account.clear();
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
}
