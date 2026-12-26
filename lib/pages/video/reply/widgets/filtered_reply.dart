import 'dart:async';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/pages/setting/pages/reply_insight.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/reply_adapter.dart';
import 'package:material_ui/material_ui.dart';

/// The underlying protobuf and its reply count stay intact. Hidden comments
/// skip rich-text, image and video preview construction entirely.
class FilteredReply extends StatefulWidget {
  const FilteredReply({
    super.key,
    required this.item,
    required this.builder,
    this.up,
    this.preview,
    this.inline = false,
    this.filters,
    this.viewer,
  });
  final ReplyInfo item;
  final int? up, viewer;
  final bool inline;
  final WidgetBuilder builder;
  final WidgetBuilder? preview;
  final ReplyFilters? filters;

  @override
  State<FilteredReply> createState() => _FilteredReplyState();
}

class _FilteredReplyState extends State<FilteredReply> {
  ReplyFilters get filters => widget.filters ?? ReplyFilters.instance;
  int get viewer => widget.viewer ?? Accounts.main.mid;
  int _ticket = 0;
  int? _fingerprint;
  bool _shown = false;
  ReplyInfo? _matchedChild;
  ReplyVerdict _result = const ReplyVerdict();

  @override
  void initState() {
    super.initState();
    filters.addListener(_changed);
    _evaluate();
  }

  @override
  void didUpdateWidget(FilteredReply oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filters != widget.filters) {
      (oldWidget.filters ?? ReplyFilters.instance).removeListener(_changed);
      filters.addListener(_changed);
      _fingerprint = null;
    }
    if (_fingerprint != _identity()) _evaluate();
  }

  int? _identity() {
    if (!filters.options.enabled) return null;
    final r = widget.item;
    final c = r.replyControl;
    return Object.hash(
      r.type,
      r.oid,
      r.id,
      r.mid,
      r.content.message,
      r.like,
      c.following,
      c.isUpTop,
      c.isAdminTop,
      c.isVoteTop,
      c.labelText,
      widget.inline,
      widget.up,
      viewer,
      identityHashCode(r),
      filters.options.wholeThread
          ? Object.hashAll(
              r.replies.map(
                (e) => Object.hash(
                  e.id,
                  identityHashCode(e),
                  e.content.message,
                  e.replyControl.following,
                  e.like,
                ),
              ),
            )
          : 0,
    );
  }

  void _changed() {
    if (mounted) setState(_evaluate);
  }

  String _key(ReplyInfo reply) =>
      reply.id.isZero ? '' : '${reply.type}/${reply.oid}/${reply.id}';

  void _evaluate() {
    final ticket = ++_ticket;
    _shown = false;
    _matchedChild = null;
    _fingerprint = _identity();
    final opts = filters.options;
    if (!opts.enabled) {
      _result = const ReplyVerdict();
      return;
    }
    final account = viewer;
    bool live() => mounted && ticket == _ticket && account == viewer;
    final r = widget.item;
    final sample = sampleFor(
      r,
      self: account,
      up: widget.up,
      inline: widget.inline,
    );
    final key = _key(r);
    final initial = _result = filters.immediate(sample, key);
    unawaited(_finish(sample, key, initial, live));
  }

  Future<void> _finish(
    ReplySample sample,
    String id,
    ReplyVerdict initial,
    bool Function() live,
  ) async {
    final outcome = await filters.review(sample, id, initial, live);
    if (outcome == null || !live()) return;
    var result = outcome;
    final opts = filters.options;
    // Whole-thread handling is explicitly opt-in and applies to loaded inline
    // replies only. Do not infer hidden descendants or remove protected roots.
    if (!result.hit &&
        result.source != .protected &&
        widget.preview != null &&
        opts.wholeThread) {
      for (final r in widget.item.replies.toList(growable: false)) {
        final sub = sampleFor(r, self: viewer, up: widget.up, inline: true);
        final key = _key(r);
        final child = await filters.review(
          sub,
          key,
          filters.immediate(sub, key),
          live,
        );
        if (!live()) return;
        if (child != null &&
            child.hit &&
            child.source != .temporary &&
            child.action == opts.action) {
          _matchedChild = r;
          result = ReplyVerdict(
            source: child.source,
            action: child.action,
            score: child.score,
            modelScore: child.modelScore,
            reasons: child.reasons,
          );
          break;
        }
      }
    }
    if (!live() || identical(result, initial)) return;
    if (result.action != initial.action ||
        result.source != initial.source ||
        result.score != initial.score ||
        result.modelScore != initial.modelScore) {
      setState(() => _result = result);
    } else {
      _result = result;
    }
  }

  @override
  void dispose() {
    _ticket++;
    filters.removeListener(_changed);
    super.dispose();
  }

  void _details() => showReplyInsight(
    context,
    item: _matchedChild ?? widget.item,
    up: widget.up,
    inline: _matchedChild != null || widget.inline,
    fromChild: _matchedChild != null,
    filters: filters,
    viewer: viewer,
    decision: _result,
  );

  @override
  Widget build(BuildContext context) {
    final action = _result.action;
    if (!widget.inline) {
      filters.rendered(
        widget.item,
        hidden:
            action == .hide &&
            (widget.preview == null || filters.options.wholeThread),
      );
    }
    if (action == null) return widget.builder(context);
    final opts = filters.options;
    final rootPreview =
        (!opts.wholeThread || _result.source == .temporary) &&
        widget.preview != null;
    final tight = widget.inline;
    final colors = Theme.of(context).colorScheme;
    final hidden = _result.concealed && !_shown;
    if (action == .hide && hidden && !rootPreview) {
      return const SizedBox.shrink();
    }
    final title = action == .notice && hidden
        ? (_matchedChild != null ? '已隐藏整楼预览' : '已隐藏 1 条评论')
        : _matchedChild == null
        ? _result.source.label
        : '子回复 · ${_result.source.label}';
    final score = _result.score;
    final label = score == null || action == .notice
        ? title
        : '$title · $score 分';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (action != .hide)
          Padding(
            padding: EdgeInsets.fromLTRB(
              tight ? 8 : 14,
              tight ? 2 : 8,
              tight ? 8 : 14,
              hidden ? 6 : 0,
            ),
            child: Material(
              color: hidden ? colors.surfaceContainerHigh : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: hidden
                          ? () => setState(() => _shown = true)
                          : _details,
                      onLongPress: _details,
                      borderRadius: BorderRadius.circular(12),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 9,
                          horizontal: 8,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              hidden
                                  ? Icons.visibility_off_outlined
                                  : Icons.auto_awesome_outlined,
                              size: 15,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_result.concealed)
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => setState(() => _shown = !_shown),
                      child: Text(
                        _shown
                            ? '收起'
                            : action == .notice
                            ? '查看'
                            : '展开',
                      ),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '查看判定依据',
                    onPressed: _details,
                    icon: const Icon(Icons.info_outline_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ),
        if (!hidden)
          if (action == .dim)
            ColorFiltered(
              colorFilter: const ColorFilter.matrix([
                .2126,
                .7152,
                .0722,
                0,
                0,
                .2126,
                .7152,
                .0722,
                0,
                0,
                .2126,
                .7152,
                .0722,
                0,
                0,
                0,
                0,
                0,
                .60,
                0,
              ]),
              child: widget.builder(context),
            )
          else
            widget.builder(context)
        else if (rootPreview)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 3, 12, 10),
            child: widget.preview!(context),
          ),
      ],
    );
  }
}
