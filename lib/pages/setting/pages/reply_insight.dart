import 'dart:async';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/pages/setting/pages/reply_filter.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/pages/setting/pages/persona_details.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/reply_adapter.dart';
import 'package:material_ui/material_ui.dart';

Future<void> showReplyInsight(
  BuildContext context, {
  required ReplyInfo item,
  int? up,
  bool inline = false,
  bool fromChild = false,
  int? viewer,
  ReplyVerdict? decision,
  ReplyFilters? filters,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _Insight(
    service: filters ?? ReplyFilters.instance,
    sample: sampleFor(
      item,
      self: viewer ?? Accounts.main.mid,
      up: up,
      inline: inline,
    ),
    id: item.id.isZero ? '' : '${item.type}/${item.oid}/${item.id}',
    decision: decision,
    fromChild: fromChild,
  ),
);

class _Insight extends StatefulWidget {
  const _Insight({
    required this.service,
    required this.sample,
    required this.id,
    this.decision,
    required this.fromChild,
  });
  final ReplyFilters service;
  final ReplySample sample;
  final String id;
  final ReplyVerdict? decision;
  final bool fromChild;

  @override
  State<_Insight> createState() => _InsightState();
}

class _InsightState extends State<_Insight> {
  ReplyFilters get service => widget.service;
  ReplySample get item => widget.sample;
  late final original = service.options.markOf(item.uid);
  late ReplyVerdict result;
  int _generation = 0;
  bool _busy = false;
  String? _hint;
  AccountNotice? _checked;
  String? _collected;
  StreamSubscription<String>? _notice;

  @override
  void initState() {
    super.initState();
    service.addListener(_change);
    _notice = service.profiles.changes.listen((uid) {
      if (uid == item.uid && mounted) _change();
    });
    _evaluate(widget.decision);
  }

  void _change() {
    if (mounted) setState(_evaluate);
  }

  void _evaluate([ReplyVerdict? existing]) {
    final current = ++_generation;
    result = existing ?? service.immediate(item, widget.id);
    if (existing != null || !service.options.enabled) return;
    bool live() => mounted && current == _generation;
    unawaited(
      service.review(item, widget.id, result, live, record: false).then((r) {
        if (r != null && live()) setState(() => result = r);
      }),
    );
  }

  @override
  void dispose() {
    unawaited(_notice?.cancel());
    service.removeListener(_change);
    super.dispose();
  }

  Future<void> _run(Future<void> Function() task, String done) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _hint = null;
    });
    try {
      await task();
      if (mounted) setState(() => _hint = done);
    } on FormatException catch (e) {
      if (mounted) setState(() => _hint = e.message);
    } catch (_) {
      if (mounted) setState(() => _hint = '操作未完成，可重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _mark(LocalMark mark) => _run(
    () => service.mark(item.uid, mark),
    mark == .none ? '已取消手动标记' : '仅保存到本地名单，可随时撤销',
  );

  Future<void> _checkProfile() async {
    if (_busy || !service.options.useProfiles) return;
    setState(() {
      _busy = true;
      _hint = null;
      _checked = null;
    });
    final value = await service.profiles.check(
      item.uid,
      () => mounted && service.options.useProfiles,
      manual: true,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _checked = value;
    });
  }

  Future<void> _sample() => _run(() async {
    final avatar = await service.loadAvatar(item.avatar, () => mounted);
    if (!mounted) return;
    if (avatar == null) throw const FormatException('未能读取这张头像');
    if (!avatar.useful) throw const FormatException('头像特征过少，已跳过');
    final o = service.options;
    if (o.avatars.contains(avatar.hash)) {
      throw const FormatException('这张头像已经在样本库中');
    }
    if (o.avatars.length >= ReplyFilterOptions.maxAvatars) {
      throw const FormatException('样本库已满，请先整理');
    }
    await service.save(o.copyWith(avatars: {...o.avatars, avatar.hash}));
    _collected = avatar.hash;
  }, '已保存头像特征。开启头像识别后参与判断');

  Future<void> _undoSample() => _run(() async {
    final o = service.options;
    await service.save(o.copyWith(avatars: {...o.avatars}..remove(_collected)));
    _collected = null;
  }, '已撤销本次头像采集');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final o = service.options;
    final mark = o.markOf(item.uid);
    final canUndo = _collected != null && o.avatars.contains(_collected);
    final valid = ReplyFilterOptions.validUid(item.uid);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('AI 评论过滤', style: theme.textTheme.titleLarge),
            if (widget.fromChild) ...[
              const SizedBox(height: 8),
              const Text('整楼处理由下方子回复触发，操作仅针对这条回复的作者。'),
              Text(
                item.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              [
                if (item.name.isNotEmpty) item.name,
                if (valid) 'UID ${item.uid}',
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 14),
            if (!o.enabled)
              SwitchListTile.adaptive(
                controlAffinity: ListTileControlAffinity.trailing,
                contentPadding: EdgeInsets.zero,
                title: const Text('启用 AI 评论过滤'),
                subtitle: Text(
                  o.autoProfiles
                      ? '开启后按 UID 向 B 站查询公开主页，可在识别规则中关闭'
                      : '关闭时仍可编辑本地名单',
                ),
                value: false,
                onChanged: _busy
                    ? null
                    : (v) => _run(
                        () => service.save(o.withFlag(.enabled, v)),
                        '已启用',
                      ),
              )
            else ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        [
                          result.source.label,
                          if (result.source != .temporary)
                            ?result.action?.label,
                        ].join(' · '),
                        style: theme.textTheme.titleMedium,
                      ),
                      if (result.score != null || result.modelScore != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            [
                              if (result.score != null) '规则 ${result.score} 分',
                              if (result.modelScore != null)
                                '模型 ${result.modelScore} 分',
                            ].join('  /  '),
                          ),
                        ),
                      for (final note in result.reasons.take(9))
                        Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Text(
                            '· $note',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      if (result.reviewText != null && !service.model.available)
                        Text(
                          o.mode == .model ? '模型不可用，保留原评论' : '模型未就绪，本次使用规则',
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text('分值表示特征匹配程度，无法证明作者身份。', style: theme.textTheme.bodySmall),
            ],
            if (valid &&
                o.useProfiles &&
                (result.source != .account || o.usePersonas))
              TextButton.icon(
                onPressed: _busy ? null : _checkProfile,
                icon: const Icon(Icons.person_search_outlined),
                label: const Text('核对作者主页'),
              ),
            if (_checked case final notice?)
              ProfileSummary(service: service, uid: item.uid, notice: notice),
            if (o.enabled && widget.id.isNotEmpty)
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () {
                        service.foldOnly(widget.id, !service.folded(widget.id));
                        Navigator.pop(context);
                      },
                icon: Icon(
                  service.folded(widget.id)
                      ? Icons.unfold_more_rounded
                      : Icons.unfold_less_rounded,
                ),
                label: Text(service.folded(widget.id) ? '取消本次折叠' : '仅本次折叠这条评论'),
              ),
            if (valid) ...[
              const SizedBox(height: 14),
              Text(
                widget.fromChild ? '手动标记子回复作者' : '手动标记此作者',
                style: theme.textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    label: const Text('标为 AI'),
                    selected: mark == .ai,
                    onSelected: _busy ? null : (v) => _mark(v ? .ai : .none),
                  ),
                  ChoiceChip(
                    label: const Text('标为真人'),
                    selected: mark == .human,
                    onSelected: _busy ? null : (v) => _mark(v ? .human : .none),
                  ),
                  if (mark != original)
                    TextButton(
                      onPressed: _busy ? null : () => _mark(original),
                      child: const Text('撤销'),
                    )
                  else if (mark != .none)
                    TextButton(
                      onPressed: _busy ? null : () => _mark(.none),
                      child: const Text('取消标记'),
                    ),
                ],
              ),
              Text(
                '真人名单优先于自动规则。不会执行 B 站拉黑或上传标记。',
                style: theme.textTheme.bodySmall,
              ),
              if (o.usesShared && service.shared.contains(item.uid))
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.trailing,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('忽略此 UID 的共享名单记录'),
                  value: o.ignored.contains(item.uid),
                  onChanged: _busy
                      ? null
                      : (v) => _run(() async {
                          final ids = {...service.options.ignored};
                          if (v == true) {
                            if (ids.length >= ReplyFilterOptions.maxMarks) {
                              throw const FormatException('例外名单已满');
                            }
                            ids.add(item.uid);
                          } else {
                            ids.remove(item.uid);
                          }
                          await service.save(
                            service.options.copyWith(ignored: ids),
                          );
                        }, '已更新共享名单例外'),
                ),
            ],
            if (item.avatar.isNotEmpty)
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : canUndo
                    ? _undoSample
                    : _sample,
                icon: Icon(
                  canUndo
                      ? Icons.undo_rounded
                      : Icons.add_photo_alternate_outlined,
                ),
                label: Text(canUndo ? '撤销头像采集' : '采集头像特征'),
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_hint != null)
              Text(
                _hint!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 10,
                children: [
                  TextButton(
                    onPressed: () =>
                        ReplyFilterPage.open(context, filters: service),
                    child: const Text('过滤设置'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('完成'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
