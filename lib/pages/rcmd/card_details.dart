import 'dart:async';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/wbi_sign.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';

typedef CardDetails = ({int? published, int? mid, String? name});

/// Keeping the feed alive also keeps its scroll position idle while hidden.
/// Recheck unresolved cards on tab entry without restarting the feed request.
class RecommendationTabSignal extends InheritedNotifier<ValueNotifier<Object>> {
  const RecommendationTabSignal({
    super.key,
    required super.notifier,
    required super.child,
  });
}

/// App recommendations can omit the date or the author. Don't delay the feed
/// or request details for prefetched rows that never enter the viewport.
class RecommendationDetails extends StatefulWidget {
  const RecommendationDetails({
    super.key,
    required this.item,
    required this.visibleTab,
    required this.builder,
  });

  final BaseRcmdVideoItemModel item;
  final Object? Function()? visibleTab;
  final Widget Function(BuildContext, CardDetails) builder;

  static CardDetails? parse(Object? data, String bvid) {
    if (data is! Map || data['bvid'] != bvid) return null;
    final owner = data['owner'];
    final mid = owner is Map ? int.tryParse('${owner['mid']}') : null;
    final name = owner is Map ? owner['name'] : null;
    final stamp = BaseRcmdVideoItemModel.publishedAt(data['pubdate']);
    if (stamp == null && (mid == null || mid <= 0)) return null;
    return (
      published: stamp,
      mid: mid,
      name: name is String ? name.trim() : null,
    );
  }

  @override
  State<RecommendationDetails> createState() => _RecommendationDetailsState();
}

class _RecommendationDetailsState extends State<RecommendationDetails> {
  // Public metadata only. Serialize visible requests and skip obsolete entries.
  static final _cache = <String, CardDetails>{};
  static Future<void> _pending = Future.value();
  static DateTime? _cooldown;
  Timer? _idle;
  ScrollPosition? _scroll;
  bool _queued = false;
  bool _active = false;
  bool _current = false;
  String? _attempted;

  bool get _missing {
    final item = widget.item;
    return item.goto == 'av' &&
        item.bvid?.isNotEmpty == true &&
        !_cache.containsKey(item.bvid) &&
        _attempted != item.bvid &&
        (item.pubdate == null ||
            (item.owner.mid ?? 0) <= 0 ||
            (item.owner.name ?? '').trim().isEmpty);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    context.dependOnInheritedWidgetOfExactType<RecommendationTabSignal>();
    _active = TickerMode.valuesOf(context).enabled;
    _current = ModalRoute.isCurrentOf(context) != false;
    _listen();
  }

  @override
  void didUpdateWidget(RecommendationDetails oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.item.bvid != oldWidget.item.bvid) _attempted = null;
    _listen();
  }

  void _listen() {
    _detach();
    if (!_active || !_current || !_missing) return;
    _scroll = Scrollable.maybeOf(context)?.position;
    _scroll?.isScrollingNotifier.addListener(_schedule);
    _schedule();
  }

  void _detach() {
    _scroll?.isScrollingNotifier.removeListener(_schedule);
    _scroll = null;
    _idle?.cancel();
  }

  bool _visible() {
    if (!_active ||
        !_current ||
        _scroll?.isScrollingNotifier.value == true ||
        (widget.visibleTab != null && widget.visibleTab!() == null) ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.paused) {
      return false;
    }
    final box = context.findRenderObject();
    final view = _scroll?.context.notificationContext?.findRenderObject();
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        view is! RenderBox ||
        !view.attached ||
        !view.hasSize) {
      return false;
    }
    final offset = box.localToGlobal(Offset.zero, ancestor: view);
    return (offset & box.size).overlaps(Offset.zero & view.size);
  }

  void _schedule() {
    _idle?.cancel();
    if (_queued || _scroll?.isScrollingNotifier.value == true) return;
    _idle = Timer(const Duration(milliseconds: 320), () {
      if (!mounted || !_visible()) return;
      _queued = true;
      final id = widget.item.bvid!;
      _pending = _pending.then((_) async {
        try {
          if (!mounted || widget.item.bvid != id || !_visible()) return;
          if (_cache.containsKey(id)) {
            setState(() {});
            return;
          }
          if (!_missing || _cooldown?.isAfter(DateTime.now()) == true) return;
          final account = Accounts.get(.recommend);
          final query = await WbiSign.makSign({'bvid': id});
          if (!mounted ||
              widget.item.bvid != id ||
              !_visible() ||
              !identical(account, Accounts.get(.recommend))) {
            return;
          }
          _attempted = id;
          final response = await Request().get(
            Api.videoIntro,
            queryParameters: query,
            options: Options(
              extra: {'account': account},
              receiveTimeout: const Duration(seconds: 4),
            ),
          );
          final body = response.data;
          if (body is Map && body['code'] == 0) {
            final info = RecommendationDetails.parse(body['data'], id);
            if (info != null) {
              if (_cache.length >= 256) _cache.remove(_cache.keys.first);
              _cache[id] = info;
              if (mounted && widget.item.bvid == id) setState(() {});
            }
          } else if (const {403, 412, 429}.contains(response.statusCode) ||
              (body is Map &&
                  const {-352, -412, -509}.contains(body['code']))) {
            _cooldown = DateTime.now().add(const Duration(minutes: 5));
          }
          await Future<void>.delayed(const Duration(milliseconds: 200));
        } catch (_) {
          // Metadata is optional. Keep the recommendation itself usable.
          _cooldown = DateTime.now().add(const Duration(seconds: 15));
        } finally {
          _queued = false;
          if (mounted && !_missing) _detach();
          if (mounted && widget.item.bvid != id && _missing) _schedule();
        }
      });
    });
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final info = item.goto == 'av' ? _cache[item.bvid] : null;
    final mid = item.owner.mid ?? 0;
    final name = item.owner.name?.trim();
    final sameAuthor = mid <= 0 || mid == info?.mid;
    return widget.builder(context, (
      published: item.pubdate ?? info?.published,
      mid: mid > 0 ? mid : info?.mid,
      name: name?.isNotEmpty == true
          ? name
          : sameAuthor
          ? info?.name
          : null,
    ));
  }
}
