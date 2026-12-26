import 'dart:async';

import 'package:PiliPlus/http/scan_login.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class ScanLoginPage extends StatefulWidget {
  const ScanLoginPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const ScanLoginPage()),
      );

  @override
  State<ScanLoginPage> createState() => _ScanLoginPageState();
}

class _ScanLoginPageState extends State<ScanLoginPage> {
  static const _channel = MethodChannel('pilipower/scan');
  ScanTicket? _ticket;
  LoginAccount? _account;
  ScanLogin? _auth;
  Timer? _expiry;
  String? _message;
  bool _reading = false;
  bool _sending = false;
  bool _done = false;

  @override
  void dispose() {
    _expiry?.cancel();
    _auth?.dispose();
    super.dispose();
  }

  void _finish(String? message, {bool done = false}) {
    _expiry?.cancel();
    _auth?.dispose();
    _auth = null;
    _ticket = null;
    _account = null;
    if (mounted) {
      setState(() {
        _reading = _sending = false;
        _message = message;
        _done = done;
      });
    }
  }

  Future<void> _read(bool gallery) async {
    if (_reading || _sending) return;
    setState(() {
      _reading = true;
      _message = null;
      _done = false;
    });
    try {
      final result = await _channel.invokeMethod<String>(
        gallery ? 'image' : 'camera',
      );
      if (!mounted) return;
      if (result == null) return _finish(null);
      final ticket = ScanTicket.parse(result);
      if (ticket == null) {
        return _finish('请扫描哔哩哔哩网页、电视或平板登录页的二维码');
      }
      final account = Accounts.main;
      _expiry = Timer(
        const Duration(minutes: 2),
        () => _finish(ScanOutcome.expired.message),
      );
      setState(() {
        _reading = false;
        _ticket = ticket;
        if (account is LoginAccount && account.isLogin) {
          _account = account;
          _auth = ScanLogin(account);
        }
      });
    } on PlatformException catch (error) {
      _finish(switch (error.code) {
        'permission' => '需要相机权限才能扫码，也可以选择相册中的二维码。',
        'image' => '未能识别二维码，请选择清晰、完整的截图。',
        'busy' => '扫描正在进行中，请稍后重试。',
        _ => '相机暂不可用，请重试或从相册识别。',
      });
    } catch (_) {
      _finish('此设备暂时无法扫描，请重试。');
    }
  }

  Future<void> _confirm() async {
    final ticket = _ticket;
    final auth = _auth;
    if (ticket == null || auth == null || _sending) return;
    _expiry?.cancel();
    setState(() => _sending = true);
    final result = await auth.confirm(ticket);
    if (!mounted) return;
    _finish(result.message, done: result == ScanOutcome.done);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ticket = _ticket;
    final account = _account;
    final user = account == null ? null : Pref.userInfoCache;
    final nickname = user != null && user.mid == account?.mid
        ? user.uname
        : null;
    return PopScope(
      canPop: !_sending,
      child: Scaffold(
        appBar: AppBar(title: Text(ticket == null ? '扫一扫' : '确认登录')),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 26,
                ),
                children: [
                  Center(
                    child: CircleAvatar(
                      radius: 42,
                      backgroundColor: colors.primaryContainer,
                      foregroundColor: colors.onPrimaryContainer,
                      child: Icon(
                        _done
                            ? Icons.check_rounded
                            : ticket == null
                            ? Icons.qr_code_scanner_rounded
                            : ticket.target == ScanTarget.web
                            ? Icons.laptop_rounded
                            : Icons.tv_rounded,
                        size: 42,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  Text(
                    _done
                        ? '已确认登录'
                        : ticket == null
                        ? '辅助其他设备登录'
                        : '登录哔哩哔哩${ticket.target.label}',
                    style: theme.textTheme.titleLarge,
                    textAlign: .center,
                  ),
                  const SizedBox(height: 12),
                  if (ticket == null && !_done)
                    Text(
                      '扫描你自己设备上显示的登录二维码，或从相册选择截图。识别后还需你确认。',
                      style: theme.textTheme.bodyLarge,
                      textAlign: .center,
                    ),
                  if (_message case final text?)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        text,
                        textAlign: .center,
                        style: TextStyle(
                          color: _done ? colors.primary : colors.error,
                        ),
                      ),
                    ),
                  if (ticket != null)
                    Text(
                      account == null
                          ? '请先登录 PiliPower，登录后重新扫码。'
                          : '${nickname ?? '当前主账号'}  ·  UID ${account.mid}',
                      textAlign: .center,
                      style: theme.textTheme.titleMedium,
                    ),
                  if (!_done)
                    Container(
                      margin: const EdgeInsets.symmetric(vertical: 24),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        crossAxisAlignment: .start,
                        children: [
                          Icon(
                            Icons.shield_outlined,
                            size: 21,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              '确认后，对方设备将获得你的账号登录权限。不要扫描他人发送的登录码，无法确认来源时请取消。',
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (ticket == null && !_done) ...[
                    FilledButton.icon(
                      onPressed: _reading ? null : () => _read(false),
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('打开相机扫码'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: _reading ? null : () => _read(true),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('从相册识别'),
                    ),
                  ] else if (ticket != null) ...[
                    if (account == null)
                      FilledButton(
                        onPressed: () {
                          _finish(null);
                          Get.toNamed('/loginPage');
                        },
                        child: const Text('登录 PiliPower'),
                      )
                    else
                      FilledButton(
                        onPressed: _sending ? null : _confirm,
                        child: Text(_sending ? '正在确认…' : '确认登录这台设备'),
                      ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _sending ? null : () => _finish('已取消，未提交登录授权'),
                      child: const Text('取消登录'),
                    ),
                  ] else ...[
                    const SizedBox(height: 24),
                    FilledButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('完成'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
