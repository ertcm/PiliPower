import 'package:PiliPlus/http/user.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/app_scheme.dart';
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
          ((key == 'posts' || key == 'followScope') &&
              next['follow'] == true)) {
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

  Widget _choice(String title, String key, Map<int, String> labels) => ListTile(
    title: Text(title),
    trailing: DropdownButton<int>(
      value: _state?[key],
      items: [
        for (final e in labels.entries)
          DropdownMenuItem(value: e.key, child: Text(e.value)),
      ],
      onChanged: _busy ? null : (v) => _act(key, v),
    ),
  );

  void _open(String key) {
    if (key.isEmpty) return;
    PiliScheme.routePushFromUrl(
      key.startsWith('BV')
          ? 'https://www.bilibili.com/video/$key'
          : 'https://t.bilibili.com/$key',
    );
  }

  Widget _history(Map<String, dynamic> data) {
    final rows = (data['entries'] as List? ?? []).whereType<Map>().toList();
    final blocked = data['blocked'] as Map? ?? {};
    final clicked = data['clickCount'] ?? 0;
    final ignored = data['dismissCount'] ?? 0;
    return ExpansionTile(
      title: const Text('通知记录与反馈'),
      subtitle: Text('内容 ${rows.length} 条 · 通知点击 $clicked 次 · 划掉 $ignored 次'),
      children: [
        for (final e in blocked.entries)
          ListTile(
            title: Text('已屏蔽推荐 · ${e.value}'),
            trailing: TextButton(
              onPressed: _busy ? null : () => _act('unmute', e.key),
              child: const Text('恢复'),
            ),
          ),
        if ((data['ignored'] ?? 0) > 0)
          ListTile(
            title: Text('不感兴趣 · ${data["ignored"]} 条'),
            trailing: TextButton(
              onPressed: _busy ? null : () => _act('forget', true),
              child: const Text('清除反馈'),
            ),
          ),
        const ListTile(
          subtitle: Text('仅保存在本机，最多记录 50 条。反馈只影响本机推荐，不会取关或拉黑。清除反馈仍保留近期去重记录。'),
        ),
        for (final row in rows)
          ListTile(
            title: Text(row['text']),
            subtitle: Text(
              '${DateTime.fromMillisecondsSinceEpoch(int.parse(row["time"])).toString().substring(5, 16)} · ${row["type"]} · ${row["action"]}',
            ),
            onTap: () => _open(row['key']),
            trailing: row['key'].startsWith('BV')
                ? IconButton(
                    tooltip: '加入主账号稍后再看',
                    icon: const Icon(Icons.watch_later_outlined),
                    onPressed: () => UserHttp.toViewLater(bvid: row['key']),
                  )
                : null,
          ),
      ],
    );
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
    final special = data['recScope'] == 1;
    final allowed = data['allowed'] == true;
    final daily = data['daily'] as int? ?? 1;
    final checked = data['checkedAt'] as int? ?? 0;
    final last = checked == 0
        ? '尚未检查'
        : DateTime.fromMillisecondsSinceEpoch(checked)
              .toString()
              .substring(0, 16);
    final account = Accounts.get(AccountType.recommend);
    final role = data['role'];
    final who = role == 2
        ? '匿名'
        : role == 1
        ? (Accounts.main.isLogin ? '主账号' : '匿名')
        : !account.isLogin
        ? '匿名'
        : account == Accounts.main
        ? '主账号'
        : '其他账号';
    final noon = data['noon'] ?? 11, evening = data['evening'] ?? 18;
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
          _choice('关注提醒范围', 'followScope', const {0: '全部关注', 1: '只推特别关注'}),
        if (follow)
          SwitchListTile(
            title: const Text('同时提醒图文和转发'),
            subtitle: const Text('关闭时只提醒视频投稿'),
            value: data['posts'] == true,
            onChanged: _busy ? null : (v) => _act('posts', v),
          ),
        SwitchListTile(
          title: const Text('推荐视频'),
          subtitle: Text(
            special
                ? '从推荐账号特别关注的 UP 主近期投稿中选片。关注更新的范围请在上方单独设置。'
                : '从 B 站首页推荐里选片，沿用首页过滤设置，跳过有本机播放进度的视频',
          ),
          value: rec,
          onChanged: _busy ? null : (v) => _act('recommend', v),
        ),
        if (rec) ...[
          _choice('推荐身份 · $who', 'role', const {
            0: '跟随推荐账号',
            1: '主账号',
            2: '匿名',
          }),
          _choice('推荐范围', 'recScope', const {0: '首页推荐', 1: '只推特别关注'}),
          if (special && who == '匿名')
            const ListTile(subtitle: Text('匿名无法读取特别关注。请改用已登录的推荐身份，否则不会发送推荐。')),
          if (!special)
            _choice('推荐来源', 'source', const {0: '跟随首页', 1: 'App 优先', 2: 'Web'}),
          _choice('投稿时间', 'ageDays', const {
            1: '近 24 小时',
            3: '近 3 天',
            7: '近 7 天',
            14: '近 14 天',
          }),
          SwitchListTile(
            title: const Text('显示推荐封面'),
            subtitle: const Text('检查时额外下载缩略图'),
            value: data['cover'] == true,
            onChanged: _busy ? null : (v) => _act('cover', v),
          ),
          if (daily == 2)
            _options('午间开始（持续 3 小时）', 'noon', const [8, 9, 10, 11, 12], '点'),
          if (daily > 0)
            _options('晚间开始（持续 4 小时）', 'evening', const [
              16,
              17,
              18,
              19,
              20,
            ], '点'),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text('推荐频率', style: theme.textTheme.titleSmall),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final entry in const [
                      (1, '每天最多 1 条'),
                      (2, '每天最多 2 条'),
                      (0, '固定间隔'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: daily == entry.$1,
                        onSelected: _busy
                            ? null
                            : (selected) {
                                if (selected) _act('daily', entry.$1);
                              },
                      ),
                  ],
                ),
                Text(
                  switch (daily) {
                        1 => '仅在 $evening:00–${evening + 4}:00 精选一次。',
                        2 =>
                          '$noon:00–${noon + 3}:00、$evening:00–${evening + 4}:00 各精选一次。',
                        _ => '按上次推荐时间计算，夜间也可能收到提醒。',
                      } +
                      (daily == 0
                          ? ''
                          : '同一作者间隔 48 小时。刚收到关注提醒时推迟半小时，没有合适的就不发。'),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (daily == 0)
            _options('推荐最短间隔', 'hours', const [3, 6, 12, 24], '小时'),
        ],
        if (enabled)
          _options('后台检查间隔', 'minutes', const [15, 30, 60, 120, 360], '分钟'),
        const Divider(),
        if (enabled)
          ListTile(
            title: Text(data['scheduled'] == true ? '系统定时检查已安排' : '系统定时检查未安排'),
            subtitle: Text(
              [last, if (data['summary'] != '') data['summary']].join('\n'),
            ),
            trailing: TextButton(
              onPressed: _busy ? null : () => _act('check'),
              child: const Text('检查预览'),
            ),
          ),
        if (enabled)
          const ListTile(subtitle: Text('预览不限制时段，不发通知，不占每日额度。应用在前台时不弹出新提醒。')),
        if (rec && (data['detail'] ?? '') != '')
          ListTile(
            title: Text(data['detail']),
            subtitle: Text(
              (data['previewText'] ?? '') == ''
                  ? '最近一次选片统计'
                  : '预览 · ${data["previewText"]}',
            ),
            onTap: () => _open(data['previewKey'] ?? ''),
          ),
        _history(data),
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
            '直接从 B 站获取更新，无需安装官方客户端。由 Android 定期唤醒本机检查，不是厂商云推送。省电策略可能延迟提醒，错过的精选时段不补发。ColorOS 请允许后台活动和自启动。强行停止后需重新打开应用。',
            style: theme.textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
