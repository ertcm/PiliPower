import 'package:PiliPlus/pages/setting/pages/reply_filter_edit.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:material_ui/material_ui.dart';

/// The two sources stay separate even if both fields refer to the same author.
class ProfileSummary extends StatelessWidget {
  const ProfileSummary({
    super.key,
    required this.service,
    required this.uid,
    required this.notice,
    this.includePreview = false,
  });
  final ReplyFilters service;
  final String uid;
  final AccountNotice notice;
  final bool includePreview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final o = service.options;
    final profile = service.profiles.report(uid);
    if (!o.useProfiles) return const SizedBox.shrink();
    if (profile == null || !profile.valid) return Text(notice.message);
    final account = service.personaFor(uid);
    final marked = o.markOf(uid);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (o.useAccountNotices)
          Text(
            profile.notice == .unavailable
                ? '未获得官方提示字段。'
                : profile.notice.message,
          ),
        if (o.usePersonas) ...[
          const SizedBox(height: 10),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: colors.surfaceContainerHigh,
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'PiliPower 本地判断',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (account == null)
                    Text(profile.hasBio ? '未发现明确的 AI 人设自述。' : '未取得可用的个人简介。')
                  else ...[
                    Text(
                      '疑似 AI 人设 · ${account.score} 分',
                      style: theme.textTheme.titleMedium,
                    ),
                    for (final reason in account.reasons)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('· $reason'),
                      ),
                    const SizedBox(height: 8),
                    Text(switch (marked) {
                      .human => '已标为真人，优先保留评论。',
                      .ai => '已手动标为 AI，按名单规则处理。',
                      .none =>
                        o.useAccountNotices && profile.notice == .flagged
                            ? '评论优先使用 B 站的账号提示。'
                            : account.reasons.length == 1
                            ? '只有简介自述，最多标记。'
                            : o.has(.personaMarkOnly)
                            ? '已开启「人设仅标记」，其他过滤规则仍然生效。'
                            : account.score < o.threshold
                            ? '未达到规则阈值 ${o.threshold} 分，仅作标记。'
                            : '普通评论按人设规则${account.action(o).label}，保护项优先。',
                    }),
                    const SizedBox(height: 6),
                    Text(
                      '分数表示特征匹配程度，无法证明发言由程序生成。',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (includePreview)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.science_outlined),
              label: const Text('用此账号试算评论'),
              onPressed: () =>
                  ReplyFilterPreview.open(context, service, profileUid: uid),
            ),
          ),
      ],
    );
  }
}

/// Display local evidence separately from the platform's own pr_info banner.
/// No extra lookup is initiated by this widget.
class PersonaBadge extends StatelessWidget {
  const PersonaBadge({
    super.key,
    required this.uid,
    required this.following,
    this.filters,
  });
  final String uid;
  final bool following;
  final ReplyFilters? filters;

  @override
  Widget build(BuildContext context) {
    final service = filters ?? ReplyFilters.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final o = service.options;
        if (!o.usePersonas ||
            o.human.contains(uid) ||
            following && o.has(.protectFollowed)) {
          return const SizedBox.shrink();
        }
        return StreamBuilder<String>(
          stream: service.profiles.changes.where((e) => e == uid),
          builder: (context, _) {
            final verdict = service.personaFor(uid);
            final notice = service.profiles.cached(uid);
            if (verdict == null ||
                notice == null ||
                o.useAccountNotices && notice == .flagged) {
              return const SizedBox.shrink();
            }
            final theme = Theme.of(context);
            final colors = theme.colorScheme;
            return Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 2),
              child: Material(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (dialog) => AlertDialog(
                      scrollable: true,
                      title: const Text('账号识别依据'),
                      content: ProfileSummary(
                        service: service,
                        uid: uid,
                        notice: notice,
                        includePreview: true,
                      ),
                      actions: [
                        TextButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.maybeOf(dialog);
                            try {
                              await service.mark(uid, .human);
                            } catch (_) {
                              if (dialog.mounted &&
                                  messenger?.mounted == true) {
                                messenger!.showSnackBar(
                                  const SnackBar(
                                    content: Text('未能保存，请检查本地名单容量'),
                                  ),
                                );
                              }
                              return;
                            }
                            if (dialog.mounted) Navigator.pop(dialog);
                            if (messenger?.mounted == true) {
                              messenger!.showSnackBar(
                                const SnackBar(
                                  content: Text('已标为真人，可在词库与名单中取消'),
                                ),
                              );
                            }
                          },
                          child: const Text('标为真人'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('关闭'),
                        ),
                      ],
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.manage_search_rounded,
                          color: colors.onSecondaryContainer,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '本地判断 · 疑似 AI 人设 · ${verdict.score} 分',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: colors.onSecondaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: colors.onSecondaryContainer,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
