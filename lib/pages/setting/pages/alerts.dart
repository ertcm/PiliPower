import 'package:PiliPlus/services/alerts/bridge.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/permission_handler.dart';
import 'package:material_ui/material_ui.dart';

class AlertSettingsPage extends StatefulWidget {
  const AlertSettingsPage({super.key});

  static Future<void> open(BuildContext context) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const AlertSettingsPage()),
      );

  @override
  State<AlertSettingsPage> createState() => _AlertSettingsPageState();
}

class _AlertSettingsPageState extends State<AlertSettingsPage>
    with WidgetsBindingObserver {
  Map<String, dynamic>? _state;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _load();
  }

  Future<void> _load() async {
    try {
      final result = await AlertBridge.status();
      if (mounted && !_busy) {
        setState(() {
          _state = result;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '未能读取系统通知设置');
    }
  }

  Future<bool> _permission() async {
    if (_state?['allowed'] == true) return true;
    await Permission.notification.request();
    final next = await AlertBridge.status();
    if (!mounted) return false;
    setState(() => _state = next);
    if (next['allowed'] == true) return true;
    _say('请在系统通知管理中允许 PiliPower 发送通知');
    return false;
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _act(String key, [Object? value]) async {
    if (_busy || _state == null) return;
    setState(() => _busy = true);
    try {
      final enabling = (key == 'follow' || key == 'recommend') && value == true;
      if ((enabling || key == 'test' || key == 'check') &&
          !await _permission()) {
        return;
      }
      if (!mounted) return;
      var next = _state!;
      if (key == 'test') {
        final sent = await AlertBridge.test(
          next['recommend'] == true && next['follow'] != true,
        );
        _say(sent ? '已发送，请下拉查看通知中心' : '该通知类别已被系统关闭');
        return;
      }
      if (key != 'check') {
        next = await AlertBridge.status('save', {...next, key: value});
        if (mounted) setState(() => _state = next);
      }
      if (key == 'check' ||
          enabling ||
          (key == 'posts' && next['follow'] == true)) {
        next = await AlertBridge.status('check');
      }
      if (mounted) setState(() => _state = next);
    } catch (_) {
      _say('操作未完成，请检查系统通知和后台运行权限');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        await _load();
      }
    }
  }

  Future<void> _system([String? channel]) async {
    try {
      await AlertBridge.openSettings(channel);
    } catch (_) {
      _say('请在系统设置中找到 PiliPower 的通知管理');
    }
  }

  Widget _options(String title, String field, List<int> values, String unit) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                for (final n in values)
                  ChoiceChip(
                    label: Text('$n $unit'),
                    selected: _state?[field] == n,
                    onSelected: _busy
                        ? null
                        : (chosen) {
                            if (chosen) _act(field, n);
                          },
                  ),
              ],
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final data = _state;
    return Scaffold(
      appBar: AppBar(title: const Text('视频与动态通知')),
      body: SafeArea(
        child: data == null
            ? Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : TextButton(onPressed: _load, child: Text('$_error，点击重试')),
              )
            : _content(data),
      ),
    );
  }

  Widget _content(Map<String, dynamic> data) {
    final follow = data['follow'] == true, rec = data['recommend'] == true;
    final enabled = follow || rec;
    final allowed = data['allowed'] == true;
    final checked = data['checkedAt'] as int? ?? 0;
    final last = checked == 0
        ? '尚未检查'
        : DateTime.fromMillisecondsSinceEpoch(checked)
              .toString()
              .substring(0, 16);
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        if (_busy)
          const LinearProgressIndicator(minHeight: 2)
        else
          const SizedBox(height: 2),
        if (!allowed)
          ListTile(
            leading: Icon(
              Icons.notifications_off_outlined,
              color: theme.colorScheme.error,
            ),
            title: const Text('系统通知尚未开启'),
            subtitle: const Text('开启提醒时将申请权限，也可以前往系统设置'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _system,
          ),
        SwitchListTile(
          title: const Text('关注 UP 更新'),
          subtitle: Text(
            Accounts.main.isLogin
                ? '提醒主账号关注的 UP 主投稿。首次检查只记录进度。'
                : '登录主账号后提醒新投稿，首次检查只记录进度。',
          ),
          value: follow,
          onChanged: _busy ? null : (v) => _act('follow', v),
        ),
        if (follow)
          SwitchListTile(
            title: const Text('同时提醒图文和转发'),
            subtitle: const Text('关闭时只提醒视频投稿'),
            value: data['posts'] == true,
            onChanged: _busy ? null : (v) => _act('posts', v),
          ),
        SwitchListTile(
          title: const Text('推荐视频'),
          subtitle: const Text('从首页推荐中挑选一条未提醒过的视频，点通知直接打开'),
          value: rec,
          onChanged: _busy ? null : (v) => _act('recommend', v),
        ),
        if (rec) _options('推荐间隔', 'hours', const [3, 6, 12, 24], '小时'),
        if (enabled)
          _options('后台检查间隔', 'minutes', const [15, 30, 60, 120, 360], '分钟'),
        const Divider(),
        if (enabled)
          ListTile(
            title: Text(data['scheduled'] == true ? '后台检查已安排' : '后台检查未安排'),
            subtitle: Text(
              [last, if (data['summary'] != '') data['summary']].join('\n'),
            ),
            trailing: TextButton(
              onPressed: _busy ? null : () => _act('check'),
              child: const Text('立即检查'),
            ),
          ),
        ListTile(
          title: const Text('发送测试通知'),
          subtitle: const Text('只测试本机通知中心，不会发布动态或联系其他人'),
          onTap: _busy ? null : () => _act('test'),
          trailing: const Icon(Icons.notifications_active_outlined),
        ),
        for (final item in const [
          ('follow', '关注 UP 更新'),
          ('recommend', '推荐视频'),
        ])
          ListTile(
            title: Text('${item.$2} · 系统设置'),
            subtitle: Text(
              !allowed || data['${item.$1}Open'] == false
                  ? '系统已关闭此类别'
                  : '提示音、横幅和锁屏显示',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _system(item.$1),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
          child: Text(
            '本机定期联网检查，错过检查会在下次打开应用时补查。若提醒延迟，请在 ColorOS 的应用电池管理中允许后台活动，检查自启动和 Thanox 等后台限制。强行停止后需重新打开应用。',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
