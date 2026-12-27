import 'dart:async';

import 'package:PiliPlus/pages/setting/pages/reply_filter_edit.dart';
import 'package:PiliPlus/pages/setting/pages/persona_details.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/resources.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

enum _Page {
  home('AI 评论过滤'),
  rules('识别规则'),
  lists('词库与名单'),
  model('本地 AI 模型'),
  shared('共享名单'),
  stats('过滤统计'),
  memory('短期账号记忆');

  const _Page(this.title);
  final String title;
}

class ReplyFilterPage extends StatefulWidget {
  const ReplyFilterPage({super.key, required this.filters})
    : _page = _Page.home;
  const ReplyFilterPage._(this._page, this.filters);
  final ReplyFilters filters;
  final _Page _page;
  static Future<void> open(BuildContext context, {ReplyFilters? filters}) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              ReplyFilterPage(filters: filters ?? ReplyFilters.instance),
        ),
      );

  @override
  State<ReplyFilterPage> createState() => _ReplyFilterPageState();
}

class _ReplyFilterPageState extends State<ReplyFilterPage> {
  ReplyFilters get service => widget.filters;
  ReplyFilterOptions get o => service.options;
  late final changes = Listenable.merge([
    service,
    service.model,
    service.shared,
  ]);
  bool get mirror => o.has(.mirror);

  @override
  void initState() {
    super.initState();
    if (widget._page == .model || widget._page == .home) {
      unawaited(service.model.prepare());
    }
    if (widget._page == .shared || widget._page == .home) service.shared.load();
  }

  void _toast(String msg) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _save(ReplyFilterOptions value) async {
    try {
      await service.save(value);
    } catch (_) {
      _toast('保存失败，请重试');
    }
  }

  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  void _go(_Page page) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ReplyFilterPage._(page, service)),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget._page.title)),
    body: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: changes,
        builder: (_, _) => widget._page == .memory
            ? _memory()
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 36),
                children: switch (widget._page) {
                  .home => _home(),
                  .rules => _rules(),
                  .lists => _lists(),
                  .model => _model(),
                  .shared => _shared(),
                  .stats => _stats(),
                  .memory => const [],
                },
              ),
      ),
    ),
  );

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 18, 12, 6),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
  Widget _note(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        height: 1.55,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
  Widget _box(List<Widget> items) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: items,
    ),
  );
  Widget _nav(IconData icon, String title, String sub, VoidCallback action) =>
      ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(sub),
        trailing: const Icon(Icons.chevron_right),
        onTap: action,
      );
  Widget _toggle(
    ReplyFlag flag,
    String title, [
    String? sub,
    bool enabled = true,
  ]) => SwitchListTile(
    controlAffinity: ListTileControlAffinity.trailing,
    title: Text(title),
    subtitle: sub == null ? null : Text(sub),
    value: o.has(flag),
    onChanged: enabled ? (v) => _save(o.withFlag(flag, v)) : null,
  );
  Widget _wrap(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    ),
  );

  Widget _number(
    String title,
    int value,
    int min,
    int max,
    int step,
    ReplyFilterOptions Function(int) set, {
    String unit = '',
    String? subtitle,
  }) => ListTile(
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    trailing: Text(
      value == 0 && min == 0 && step > 1 ? '关闭' : '$value$unit',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    onTap: () async {
      var current = value;
      final result = await showDialog<int>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (_, update) => AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  current == 0 && min == 0 && step > 1 ? '关闭' : '$current$unit',
                  style: Theme.of(ctx).textTheme.headlineSmall,
                ),
                Slider(
                  min: min.toDouble(),
                  max: max.toDouble(),
                  value: current.toDouble(),
                  divisions: ((max - min) / step).round(),
                  label: '$current$unit',
                  onChanged: (v) => update(() => current = v.round()),
                ),
                if (subtitle != null) Text(subtitle),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, current),
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      );
      if (result != null && mounted) await _save(set(result));
    },
  );

  List<Widget> _home() {
    final local = service.model;
    final modeHint = switch (o.mode) {
      .rules => '使用规则、名单和已开启的平台标记，不加载模型。',
      .hybrid =>
        local.available
            ? '先检查规则，再用本机模型复核可疑评论。仅模型分高时只标记。'
            : '模型未就绪，当前使用本地规则。下载模型后会自动复核可疑评论。',
      .model =>
        local.available
            ? '仅用模型判断正文，保留名单、保护和明确指定的过滤项。'
            : '模型未就绪，正文暂不判定。请先下载、导入或测试模型。',
    };
    return [
      _box([
        SwitchListTile(
          controlAffinity: ListTileControlAffinity.trailing,
          title: const Text('启用 AI 评论过滤'),
          secondary: const Icon(Icons.auto_awesome_outlined),
          subtitle: Text(
            o.enabled
                ? '${o.mode.label} · ${o.action.label}${o.lookupAccounts ? "\n自动核对公开主页" : ""}'
                : o.autoProfiles
                ? '开启后按 UID 向 B 站查询公开主页，可在识别规则中关闭'
                : '关闭时保留配置，原有关键词屏蔽仍然生效',
          ),
          value: o.enabled,
          onChanged: (v) => _save(o.withFlag(.enabled, v)),
        ),
      ]),
      _title('识别方式'),
      _box([
        _wrap([
          for (final mode in DetectionMode.values)
            if (local.supported || mode == .rules)
              ChoiceChip(
                label: Text(mode.label),
                selected: o.mode == mode,
                onSelected: (_) => _save(o.copyWith(mode: mode)),
              ),
        ]),
        _note(local.supported ? modeHint : '此平台支持本地规则和名单，端侧模型仅适用于 Android。'),
        if (local.supported)
          _nav(
            Icons.memory_outlined,
            '本地 AI 模型',
            local.available
                ? '鱼八股 v4 · ${local.verified ? '推理正常' : '已安装'}'
                : local.busy
                ? '正在处理模型'
                : local.installed
                ? '模型不可用 · 可测试或卸载'
                : '可选下载或导入 · 7.2 MiB',
            () => _go(.model),
          ),
        _nav(
          Icons.tune_rounded,
          '识别规则',
          '规则阈值 ${o.threshold} 分 · 模型阈值 ${o.aiThreshold} 分',
          () => _go(.rules),
        ),
      ]),
      _title('命中后'),
      _box([
        _wrap([
          for (final action in FilterAction.values)
            ChoiceChip(
              label: Text(action.label),
              selected: o.action == action,
              onSelected: (_) => _save(o.copyWith(action: action)),
            ),
        ]),
        _note(switch (o.action) {
          .mark => '保留原评论，点标记可查看判定依据。',
          .dim => '降低正文和图片的颜色与亮度，仍可互动。',
          .fold => '显示命中原因和展开按钮，默认保留正常子回复。',
          .notice => '只留一行提示，可点击查看原文。',
          .hide => '不留提示。误判时可切换为折叠或关闭过滤。低分提示仍以标记显示。',
        }),
        _toggle(.children, '同时过滤楼中楼', '每一条回复独立判断'),
        _toggle(
          .wholeThread,
          '整楼处理',
          '主评论或已加载的预览回复命中时，一并处理整楼预览',
          o.has(.children),
        ),
      ]),
      _title('名单与记录'),
      _box([
        _nav(
          Icons.rule_outlined,
          '词库与名单',
          '手动 AI ${o.ai.length} · 真人 ${o.human.length} · 头像 ${o.avatars.length}',
          () => _go(.lists),
        ),
        _nav(
          Icons.group_outlined,
          '共享名单',
          o.has(.shared)
              ? '已启用 · ${service.shared.count} 个 UID'
              : '未启用 · 可选只读订阅',
          () => _go(.shared),
        ),
        _nav(
          Icons.query_stats_rounded,
          '过滤统计',
          '本次检测 ${service.stats.total} 条，命中 ${service.stats.hits} 条',
          () => _go(.stats),
        ),
        _nav(
          Icons.science_outlined,
          '试一条评论',
          '仅在本机预览，不会发表评论',
          () => ReplyFilterPreview.open(context, service),
        ),
      ]),
      _title('隐私与重置'),
      _note(
        '本机分析评论和 AI 人设。自动核对和指定 UID 查询只按 UID 向 B 站读取公开主页，不携带登录凭据，不上传评论。简介和重复句式的判断只在内存中保留。手动标记不会触发 B 站拉黑。设置备份包含自定义词库、手动名单和头像特征，不含模型文件和推断记录。',
      ),
      ListTile(
        leading: const Icon(Icons.restore_rounded),
        title: const Text('恢复默认规则'),
        subtitle: const Text('保留手动名单、词库、头像样本和本地模型'),
        onTap: () async {
          if (await _confirm('恢复默认规则？', '会关闭过滤、共享订阅和头像分析，恢复默认阈值。', '恢复')) {
            await _save(
              ReplyFilterOptions(
                names: o.names,
                words: o.words,
                ai: o.ai,
                human: o.human,
                avatars: o.avatars,
                ignored: o.ignored,
              ),
            );
          }
        },
      ),
    ];
  }

  List<Widget> _rules() => [
    _title('B 站官方提示'),
    _box([
      _toggle(.official, '官方 AI 总结与生成标签', '按单条评论识别，包括带标签的置顶总结'),
      _toggle(
        .officialAccount,
        'B 站疑似 AI 账号',
        '按官方提示处理评论。真人名单和保护项优先，个人签名不算依据',
      ),
    ]),
    _title('PiliPower 本地判断'),
    _box([
      _toggle(.persona, 'AI 人设账号识别', '结合简介自述、昵称和已启用的头像样本判断。仅凭自述最多标记，三种模式都适用'),
      if (o.has(.persona)) ...[
        _toggle(.personaHistory, '比较同一作者的评论', '只比较本次浏览中不同评论的重复长句和角色自称，不保存原文'),
        _toggle(.personaMarkOnly, '人设仅标记', '即使达到规则阈值也保留正文。其他过滤规则照常生效'),
      ],
    ]),
    if (o.has(.officialAccount) || o.has(.persona)) ...[
      _title('主页核对'),
      _box([
        _toggle(
          .checkProfiles,
          '自动核对主页提示',
          '停止滚动后，按 UID 向 B 站匿名查询可见作者。关闭后仍可使用已访问主页的信息',
        ),
        if (o.enabled)
          ListTile(
            leading: const Icon(Icons.person_search_outlined),
            title: const Text('核对指定 UID'),
            subtitle: const Text('查看依据并试算评论，不会更改名单'),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => _AccountLookup(service),
            ),
          ),
      ]),
    ],
    _title('强度与阈值'),
    _box([
      _wrap([
        for (final p in const [('保守', 85, 96), ('均衡', 70, 90), ('严格', 60, 82)])
          ChoiceChip(
            label: Text(p.$1),
            selected: o.threshold == p.$2 && o.aiThreshold == p.$3,
            onSelected: (_) =>
                _save(o.copyWith(threshold: p.$2, aiThreshold: p.$3)),
          ),
      ]),
      _number(
        '规则阈值',
        o.threshold,
        50,
        95,
        1,
        (v) => o.copyWith(threshold: v),
        unit: ' 分',
        subtitle: '从 50 分起标记，达到阈值才按所选方式处理',
      ),
      _number(
        '模型阈值',
        o.aiThreshold,
        60,
        99,
        1,
        (v) => o.copyWith(aiThreshold: v),
        unit: ' 分',
        subtitle: '越高越保守。分值不等同于作者是 AI 的概率',
      ),
    ]),
    _title('内容与账号'),
    if (o.mode == .model) _note('纯 AI 模式下，以下模板、鱼灾、词库和记忆规则暂停使用。'),
    _box([
      _toggle(.fish, '鱼灾专项识别', '识别鱼系自称、向主人汇报等特征'),
      _toggle(.templates, 'AI 模板句式', '组合判断句式、用语和排版，降低玩梗、技术讨论的分值'),
      _toggle(.lexicon, '正文特征词库', '作为评分依据，强制屏蔽请用原有关键词屏蔽'),
      _toggle(.names, '昵称特征', '只匹配评论作者。关闭后人设识别也不再按昵称加分'),
      _toggle(.level, '等级辅助判断', '低等级单独出现不会导致隐藏'),
      if (o.has(.level))
        _number(
          '低等级上限',
          o.levelLimit,
          0,
          4,
          1,
          (v) => o.copyWith(levelLimit: v),
          unit: ' 级',
        ),
      _toggle(.smartAt, '智能 @ 判断', '检查长评论开头或结尾的提及，忽略回复前缀'),
      if (o.has(.smartAt))
        _number(
          '长评论最少字数',
          o.longText,
          20,
          150,
          5,
          (v) => o.copyWith(longText: v),
          unit: ' 字',
        ),
      _toggle(.avatar, '头像辅助识别', '仅对有其他特征的账号读取 B 站头像小图，在本机比较颜色和样本'),
      _number(
        '鱼灾组合命中数',
        o.requiredSignals,
        2,
        4,
        1,
        (v) => o.copyWith(requiredSignals: v),
        unit: ' 项',
        subtitle: '等级、长文 @、昵称、头像。满足组合会提高分值，独立的强特征仍可命中',
      ),
      _toggle(.remember, '短期账号记忆', '仅记录强特征 UID。仅命中记忆时只标记'),
      if (o.has(.remember))
        _number(
          '记忆有效期',
          o.memoryDays,
          1,
          30,
          1,
          (v) => o.copyWith(memoryDays: v),
          unit: ' 天',
        ),
    ]),
    _title('直接处理'),
    _box([
      _toggle(
        .targetedAt,
        '过滤纯 @ 或命中特征词的提及',
        '处理只有 @ 的评论，以及提到昵称词库中对象的评论。忽略回复前缀、引号和邮箱',
        !o.has(.aggressiveAt),
      ),
      _toggle(.aggressiveAt, '严格 @ 过滤', '处理含 @ 提及的评论。忽略回复前缀、引号和邮箱'),
    ]),
    _title('保护正常评论'),
    _box([
      _toggle(.protectSelf, '保护自己的评论'),
      _toggle(.protectUp, '保护 UP 主'),
      _toggle(.protectFollowed, '保护已关注用户'),
      _toggle(.protectPinned, '保护置顶评论'),
      _number(
        '高赞评论降权',
        o.protectLikes,
        0,
        2000,
        50,
        (v) => o.copyWith(protectLikes: v),
        unit: ' 赞',
        subtitle: '达到赞数时降低规则分，设为 0 关闭',
      ),
    ]),
    _note('自己与真人名单优先保护。手动 AI 名单优先于 UP 主、已关注和置顶保护。已有的关键词、正则及黑名单独立生效。'),
  ];

  List<Widget> _lists() {
    void edit(ReplyListType type) =>
        ReplyFilterEditor.open(context, service, type);
    return [
      _title('按 UID 精确匹配'),
      _box([
        _nav(
          Icons.smart_toy_outlined,
          '手动 AI 名单',
          '${o.ai.length} 个账号',
          () => edit(.ai),
        ),
        _nav(
          Icons.person_outline,
          '真人白名单',
          '${o.human.length} 个账号',
          () => edit(.human),
        ),
        _nav(
          Icons.person_remove_outlined,
          '共享名单例外',
          '忽略 ${o.ignored.length} 个 UID 的共享记录',
          () => edit(.ignored),
        ),
      ]),
      _note('长按任意评论进入 AI 评论过滤，也可直接添加或撤销标记。真人白名单不影响原有关键词屏蔽。'),
      _title('本地特征'),
      _box([
        _nav(
          Icons.badge_outlined,
          '昵称特征词库',
          '${o.names.length} 项',
          () => edit(.names),
        ),
        _nav(
          Icons.short_text_rounded,
          '正文特征词库',
          '${o.words.length} 项',
          () => edit(.words),
        ),
        _nav(
          Icons.account_circle_outlined,
          '头像样本库',
          '${o.avatars.length} 项 · 只保存图像特征',
          () => edit(.avatars),
        ),
      ]),
      _note('特征词采用纯文本匹配。长按评论可采集头像特征，默认不会主动分析头像。'),
    ];
  }

  Future<void> _uninstallModel() async {
    final m = service.model;
    if (m.busy || !m.installed) return;
    if (!await _confirm(
      '卸载鱼八股 v4？',
      '仅移除应用内的模型文件，保留词库、名单、过滤设置和自己导入的原始 ZIP。'
          '\n\n智能混合将继续使用规则，纯 AI 将暂停正文识别。之后可以重新下载或导入。',
      '卸载',
    )) {
      return;
    }
    if (!mounted || m.busy || !m.installed) return;
    await m.remove();
    if (!m.installed && m.error == null) _toast('已卸载本地模型');
  }

  List<Widget> _model() {
    final m = service.model;
    return [
      _box([
        ListTile(
          leading: const Icon(Icons.memory_rounded),
          title: const Text('鱼八股 v4 · MiniRBT'),
          subtitle: Text(
            !m.supported
                ? '此设备不支持本地推理'
                : m.busy
                ? '处理模型中'
                : m.available
                ? m.verified
                      ? '已通过本机推理验证 · 7.2 MiB'
                      : '已安装 · 7.2 MiB，首次使用时校验'
                : m.installed
                ? '模型不可用'
                : '尚未安装 · 约 7.2 MiB',
          ),
        ),
        if (m.busy)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: m.progress),
                const SizedBox(height: 6),
                Text(
                  [
                    m.status ?? '处理中',
                    if (m.progress != null)
                      '${(m.progress! * 100).floor()}% · ${(m.progress! * ReplyResources.modelSize / 1048576).toStringAsFixed(1)} / 7.2 MiB',
                  ].join(' · '),
                ),
              ],
            ),
          ),
        if (m.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Text(
              m.error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (m.supported)
          _wrap([
            if (m.canCancel)
              OutlinedButton(onPressed: m.cancel, child: const Text('取消下载')),
            if (!m.busy) ...[
              FilledButton.icon(
                onPressed: () => m.download(
                  wifiOnly: o.has(.wifiOnly),
                  mirror: mirror,
                  fallback: o.has(.retryMirror),
                ),
                icon: const Icon(Icons.download_outlined),
                label: Text(m.installed ? '重新下载' : '下载模型'),
              ),
              OutlinedButton(onPressed: m.pick, child: const Text('导入 ZIP')),
              if (m.installed) ...[
                OutlinedButton(onPressed: m.check, child: const Text('测试模型')),
                OutlinedButton.icon(
                  onPressed: _uninstallModel,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('卸载模型'),
                ),
              ],
            ],
          ]),
        const SizedBox(height: 6),
      ]),
      if (m.supported) ...[
        _title('下载选项'),
        _box([
          _toggle(
            .wifiOnly,
            '仅 Wi-Fi 或有线网络下载',
            '也适用于共享名单更新',
            !m.busy && !service.shared.busy,
          ),
          _toggle(
            .retryMirror,
            '失败时自动换源',
            'GitHub 与 jsDelivr 之间只切换一次',
            !m.busy,
          ),
          _wrap([
            ChoiceChip(
              label: const Text('GitHub 直连'),
              selected: !mirror,
              onSelected: m.busy
                  ? null
                  : (_) => _save(o.withFlag(.mirror, false)),
            ),
            ChoiceChip(
              label: const Text('jsDelivr 镜像'),
              selected: mirror,
              onSelected: m.busy
                  ? null
                  : (_) => _save(o.withFlag(.mirror, true)),
            ),
          ]),
          ListTile(
            leading: const Icon(Icons.copy_all_outlined),
            title: const Text('复制模型下载地址'),
            subtitle: const Text('可在其他设备下载，再导入原始 ZIP 文件'),
            onTap: () async {
              await Clipboard.setData(
                ClipboardData(
                  text: mirror
                      ? ReplyResources.mirrorUrl
                      : ReplyResources.modelUrl,
                ),
              );
              _toast('已复制下载地址');
            },
          ),
        ]),
      ],
      _title('来源与校验'),
      _note('来源为屏蔽鱼八股的 v4 中文模型。仅安装通过 SHA-256 校验和本机样例验证的模型数据。推理组件随应用安装，断网仍可识别。'),
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        title: Text(
          '${ReplyResources.modelHash.substring(0, 32)}\n${ReplyResources.modelHash.substring(32)}',
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 12,
            height: 1.5,
          ),
        ),
        trailing: IconButton(
          tooltip: '复制 SHA-256',
          icon: const Icon(Icons.content_copy_rounded, size: 20),
          onPressed: () async {
            await Clipboard.setData(
              const ClipboardData(text: ReplyResources.modelHash),
            );
            _toast('已复制完整 SHA-256');
          },
        ),
      ),
    ];
  }

  List<Widget> _shared() {
    final list = service.shared;
    final when = list.updated?.toLocal().toString().split('.').first;
    return [
      _box([
        _toggle(.shared, '启用共享名单', '使用屏蔽鱼八股公开维护的 UID 列表。不会上传评论、名单或账号信息'),
        if (o.has(.shared)) ...[
          _toggle(.autoSync, '自动更新', '启用过滤并浏览评论时检查，每天最多成功更新一次'),
          _toggle(
            .wifiOnly,
            '仅 Wi-Fi 或有线网络下载',
            '也适用于本地模型下载',
            !list.busy && !service.model.busy,
          ),
        ],
      ]),
      _title('本地副本'),
      _box([
        ListTile(
          title: Text('${list.count} 个 UID'),
          subtitle: Text(when == null ? '尚未下载' : '上次更新 $when'),
        ),
        if (list.busy) const LinearProgressIndicator(),
        if (list.error != null) _note(list.error!),
        _wrap([
          if (list.busy)
            OutlinedButton(onPressed: list.cancel, child: const Text('取消更新'))
          else
            FilledButton(
              onPressed: o.has(.shared)
                  ? () => list.sync(wifiOnly: o.has(.wifiOnly))
                  : null,
              child: const Text('立即更新'),
            ),
          if (list.count > 0)
            TextButton(
              onPressed: list.busy
                  ? null
                  : () async {
                      if (await _confirm(
                        '清空本地名单？',
                        '将同时关闭名单订阅，不影响你的手动标记。',
                        '清空',
                      )) {
                        try {
                          await service.save(
                            o
                                .withFlag(.autoSync, false)
                                .withFlag(.shared, false),
                          );
                          await list.clear();
                        } catch (_) {
                          _toast('清空失败，请重试');
                        }
                      }
                    },
              child: const Text('清空本地名单'),
            ),
        ]),
        _nav(
          Icons.person_remove_outlined,
          '共享名单例外',
          '已有 ${o.ignored.length} 个 UID',
          () => ReplyFilterEditor.open(context, service, .ignored),
        ),
      ]),
      _title('名单来源'),
      _note(
        '只从 GitHub 读取公开纯文本。名单由第三方维护，可能误判。即使遇到下载错误，也会保留上次成功获取的名单。可长按评论添加例外或标为真人。',
      ),
      const Padding(
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: SelectableText(
          ReplyResources.listUrl,
          style: TextStyle(fontSize: 12),
        ),
      ),
    ];
  }

  Widget _memory() {
    final memory = service.memory
      ..expire(DateTime.now().millisecondsSinceEpoch, o.memoryDays);
    final entries = memory.recent;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      itemCount: entries.length + 1,
      itemBuilder: (_, index) {
        if (index == 0) {
          return _note(
            entries.isEmpty
                ? '暂无短期记忆。'
                : '仅保留最近 ${o.memoryDays} 天的强特征记录，单靠记忆只显示提示。移除后如有新的高分评论，仍可能再次记住。',
          );
        }
        final (uid, recordedAt) = entries[index - 1];
        final date = DateTime.fromMillisecondsSinceEpoch(recordedAt)
            .toString()
            .split('.')
            .first;
        return ListTile(
          key: ValueKey(uid),
          title: Text('UID $uid'),
          subtitle: Text(date),
          trailing: IconButton(
            tooltip: '移除这条记忆',
            icon: const Icon(Icons.remove_circle_outline_rounded),
            onPressed: () async {
              try {
                await service.forget(uid);
              } catch (_) {
                _toast('未能保存改动');
              }
            },
          ),
        );
      },
    );
  }

  List<Widget> _stats() {
    final s = service.stats;
    service.memory.expire(DateTime.now().millisecondsSinceEpoch, o.memoryDays);
    return [
      _box([
        ListTile(
          title: Text('已检测 ${s.total} 条'),
          subtitle: Text('命中 ${s.hits} 条 · 经过本地模型 ${s.reviews} 条'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: LinearProgressIndicator(
            value: s.total == 0 ? 0 : s.hits / s.total,
            borderRadius: BorderRadius.circular(12),
            minHeight: 6,
          ),
        ),
        ListTile(
          dense: true,
          title: const Text('来自 B 站疑似 AI 账号提示'),
          trailing: Text('${s.from(FilterSource.account)}'),
        ),
        ListTile(
          dense: true,
          title: const Text('来自 AI 人设账号识别'),
          trailing: Text('${s.from(FilterSource.persona)}'),
        ),
        for (final a in FilterAction.values)
          ListTile(
            dense: true,
            title: Text(a.label),
            trailing: Text('${s.count(a)}'),
          ),
      ]),
      _note('统计本次运行最近 4,096 条不同评论，滚动和重建不会重复计数。测试输入不计入统计。'),
      _title('本机记录'),
      _box([
        ListTile(
          leading: const Icon(Icons.restart_alt),
          title: const Text('重置统计'),
          onTap: () {
            setState(s.clear);
            _toast('已重置统计');
          },
        ),
        _nav(
          Icons.history_outlined,
          '短期账号记忆',
          '目前 ${service.memory.length} 个账号，可逐条移除',
          () => _go(.memory),
        ),
        ListTile(
          leading: const Icon(Icons.delete_sweep_outlined),
          title: const Text('清除短期账号记忆'),
          onTap: () async {
            if (await _confirm('清除短期账号记忆？', '手动标记、词库和其他设置将保留。', '清除')) {
              try {
                await service.clearMemory();
                _toast('已清除记忆');
              } catch (_) {
                _toast('清除失败');
              }
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.cleaning_services_outlined),
          title: const Text('释放推理、头像与主页缓存'),
          subtitle: const Text('清除主页判断和本次句式比较记录，保留模型与手动样本'),
          onTap: () {
            service.clearReviewCache();
            _toast('已请求释放缓存');
          },
        ),
      ]),
    ];
  }
}

class _AccountLookup extends StatefulWidget {
  const _AccountLookup(this.service);
  final ReplyFilters service;

  @override
  State<_AccountLookup> createState() => _AccountLookupState();
}

class _AccountLookupState extends State<_AccountLookup> {
  final _input = TextEditingController();
  String? _hint;
  AccountNotice? _checked;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_busy) return;
    final uid = _input.text.trim();
    if (!ReplyFilterOptions.validUid(uid)) {
      setState(() => _hint = '请输入有效的数字 UID');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _hint = null;
      _checked = null;
    });
    final service = widget.service;
    final value = await service.profiles.check(
      uid,
      () => mounted && service.options.useProfiles,
      manual: true,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _checked = value;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('核对指定 UID'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('核对公开主页，结果仅在本机暂存，不写入名单。'),
        const SizedBox(height: 12),
        TextField(
          controller: _input,
          enabled: !_busy,
          autofocus: true,
          maxLength: 19,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(labelText: 'UID'),
          onChanged: (_) {
            if (_hint != null || _checked != null) {
              setState(() {
                _hint = null;
                _checked = null;
              });
            }
          },
          onSubmitted: (_) => _check(),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_hint != null) Text(_hint!),
        if (_checked case final notice?)
          ProfileSummary(
            service: widget.service,
            uid: _input.text.trim(),
            notice: notice,
            includePreview: true,
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
      FilledButton(onPressed: _busy ? null : _check, child: const Text('核对')),
    ],
  );
}
