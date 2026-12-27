import 'dart:async';
import 'dart:isolate';

import 'package:PiliPlus/http/proxy.dart';
import 'package:PiliPlus/utils/reply_filter/account_checks.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/avatar.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/history.dart';
import 'package:PiliPlus/utils/reply_filter/local_model.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/persona.dart';
import 'package:PiliPlus/utils/reply_filter/resources.dart';
import 'package:PiliPlus/utils/reply_filter/shared_list.dart';
import 'package:PiliPlus/utils/reply_filter/work_queue.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_ce/hive.dart';

typedef _RuleInput = ({
  ReplySample sample,
  ReplyFilterOptions options,
  bool shared,
  bool officialAccount,
  PersonaEvidence? persona,
  bool remembered,
  AvatarSignals? avatar,
  double? score,
});

// No UI state, Hive box, platform channel or callback crosses this boundary.
// Group long replies arriving together to amortize worker startup.
Future<List<ReplyVerdict>> _runRules(List<_RuleInput> inputs) => Isolate.run(
  () => [
    for (final job in inputs)
      ReplyDetector.evaluate(
        job.sample,
        job.options,
        shared: job.shared,
        officialAccount: job.officialAccount,
        personaEvidence: job.persona,
        remembered: job.remembered,
        avatar: job.avatar,
        probability: job.score,
      ),
  ],
);

/// Notifies comment cells only on changes affecting decisions. Network progress
/// and statistics have separate lifetimes and never rebuild the comment list.
class ReplyFilters extends ChangeNotifier {
  ReplyFilters(
    this.settings,
    this.cache, {
    ReplyLocalModel? local,
    AccountNoticeChecks? checks,
  }) : model = local ?? ReplyLocalModel(),
       profiles = checks ?? AccountNoticeChecks(),
       shared = SharedReplyList(cache),
       options = ReplyFilterOptions.decode(
         settings.get(SettingBoxKey.replyAiFilter),
       ) {
    model.revision.addListener(_modelChanged);
    shared.revision.addListener(_sharedChanged);
    _watch = settings.watch(key: SettingBoxKey.replyAiFilter).listen((event) {
      if (event.value != options.encode()) {
        _replace(ReplyFilterOptions.decode(event.value));
      }
    });
    _activate();
  }

  static final instance = _create();
  static ReplyFilters _create() {
    final reader = PublicSpaceReader(
      proxy: () => Pref.enableSystemProxy
          ? parseHttpProxy(Pref.systemProxyHost, Pref.systemProxyPort)
          : null,
    );
    late final ReplyFilters filters;
    filters = ReplyFilters(
      GStorage.setting,
      GStorage.localCache,
      checks: AccountNoticeChecks(
        fetch: (uid) =>
            reader.lookup(uid, analyzePersona: filters.options.usePersonas),
        cancel: reader.close,
      ),
    );
    return filters;
  }

  final AccountNoticeChecks profiles;

  bool _flagged(String uid) =>
      options.useAccountNotices &&
      profiles.cached(uid) == AccountNotice.flagged;

  /// A space is already being loaded by the user. Its verified owner and
  /// system notice supersede an older anonymous response for that owner.
  void observeProfile(
    int requested,
    String? owner,
    String? content, {
    String? name,
    String? bio,
    bool hasNotice = true,
  }) {
    if (_disposed || !options.useProfiles || owner != requested.toString()) {
      return;
    }
    profiles.observe(
      requested.toString(),
      content,
      name: options.usePersonas ? name : null,
      bio: options.usePersonas ? bio : null,
      hasNotice: hasNotice,
    );
  }

  PersonaEvidence? _persona(String uid) =>
      options.usePersonas ? profiles.evidence(uid) : null;

  PersonaResult? personaFor(String uid) => _persona(uid)?.rate(options);
  bool get _history => options.usePersonas && options.has(.personaHistory);
  bool get canCheckProfiles =>
      (options.lookupAccounts && profiles.fetch != null) || _history;

  bool needsVisibleCheck(String uid) {
    final report = profiles.report(uid);
    if (report == null) return options.lookupAccounts && profiles.fetch != null;
    return _history &&
        report.traits != null &&
        !(options.useAccountNotices && report.notice == .flagged);
  }

  void checkVisible(ReplySample item, String key, bool Function() visible) {
    if (_disposed ||
        !canCheckProfiles ||
        key.isEmpty ||
        folded(key) ||
        !ReplyFilterOptions.validUid(item.uid) ||
        !needsVisibleCheck(item.uid) ||
        !visible()) {
      return;
    }
    // Check even short, ordinary replies. Skip protected or already decided
    // authors before doing any networking or scoring their text.
    final check = ReplyDetector.evaluate(
      item,
      options,
      deferText: true,
      shared: options.usesShared && shared.contains(item.uid),
    );
    if (!check.deferred) return;
    if (profiles.cached(item.uid) != null) {
      if (_history) profiles.observeReply(item.uid, key, item.text);
      return;
    }
    if (!options.lookupAccounts) return;
    final generation = _epoch;
    unawaited(
      profiles.check(
        item.uid,
        () =>
            !_disposed && generation == _epoch && canCheckProfiles && visible(),
      ),
    );
  }

  final Box<dynamic> settings, cache;
  final ReplyLocalModel model;
  final SharedReplyList shared;
  ReplyFilterOptions options;
  late final StreamSubscription<BoxEvent> _watch;
  final stats = ReplyFilterStats();
  static const _memoryKey = 'reply_filter.hints.v1';
  late final memory = ReplyMemory(cache.get(_memoryKey));
  int get _now => DateTime.now().millisecondsSinceEpoch;
  Timer? _flush;
  bool _disposed = false;
  int _epoch = 0;
  // Explicit, local single-comment folds do not affect other comments by the
  // same author and never enter shared lists, account hints or backups.
  final _folded = <String>{};
  bool folded(String id) => id.isNotEmpty && _folded.contains(id);

  void foldOnly(String id, bool fold) {
    if (id.isEmpty) return;
    if (fold) {
      _folded.add(id);
      if (_folded.length > 512) _folded.remove(_folded.first);
    } else {
      _folded.remove(id);
    }
    _refresh();
  }

  final _hidden = Expando<int>('hidden replies');

  /// The sliver asks for another page whenever the footer is visible.
  /// Weak keys keep this tied to loaded replies and never retain their text.
  void rendered(Object reply, {required bool hidden}) {
    if (options.enabled && options.action == .hide) {
      _hidden[reply] = hidden ? _epoch : null;
    }
  }

  bool pauseAutoLoad(List<Object>? replies) {
    if (!options.enabled ||
        options.action != .hide ||
        replies == null ||
        replies.isEmpty) {
      return false;
    }
    // Bound the work for long lists. Also handles an API page of fewer than
    // eight results without eagerly scoring the whole response.
    return replies.reversed.take(8).every((item) => _hidden[item] == _epoch);
  }

  static const _inlineLimit = 256;
  late final _longRules = ReplyWorkQueue<_RuleInput, ReplyVerdict>(
    _runRules,
    cacheSize: 0,
    batch: 6,
    delay: const Duration(milliseconds: 5),
  );
  late final _models = ReplyWorkQueue<String, double>(
    model.predict,
    cacheSize: 384,
  );
  late final _avatars = ReplyWorkQueue<Uri, AvatarSignals>(
    _fetchAvatar,
    batch: 1,
    parallel: 2,
    cacheSize: 300,
    capacity: 36,
    delay: const Duration(milliseconds: 85),
  );
  final _transfers = <PublicTransfer>{};

  void _activate() {
    if (!options.enabled) return;
    if (options.needsModel) unawaited(model.prepare());
    if (options.usesShared) shared.load();
    if (options.has(.remember)) memory.expire(_now, options.memoryDays);
  }

  void _modelChanged() {
    _models.reset();
    if (options.needsModel) _refresh();
  }

  void _sharedChanged() {
    if (options.usesShared) _refresh();
  }

  void _refresh() {
    if (_disposed) return;
    _epoch++;
    _longRules.reset();
    notifyListeners();
  }

  void _replace(ReplyFilterOptions next) {
    final previous = options;
    options = next;
    if (!next.enabled) _folded.clear();
    if (!next.useProfiles ||
        previous.useAccountNotices != next.useAccountNotices ||
        previous.usePersonas != next.usePersonas) {
      profiles.reset(clear: true);
    } else if (!next.lookupAccounts && previous.lookupAccounts) {
      profiles.reset();
    }
    if (!next.has(.personaHistory) && previous.has(.personaHistory)) {
      profiles.forgetHistory();
    }
    if (!next.usesShared || !next.has(.autoSync) && previous.has(.autoSync)) {
      shared.cancel();
    }
    if (!next.needsModel && previous.needsModel) {
      _models.reset();
      unawaited(model.release());
    }
    if (!next.enabled || !next.has(.avatar)) _stopAvatars();
    _activate();
    _refresh();
  }

  Future<void> save(ReplyFilterOptions next) async {
    final old = options;
    _replace(next);
    try {
      await settings.put(SettingBoxKey.replyAiFilter, next.encode());
    } catch (_) {
      if (identical(options, next)) _replace(old);
      rethrow;
    }
  }

  Future<void> mark(String uid, LocalMark next) async {
    if (!ReplyFilterOptions.validUid(uid)) {
      throw const FormatException('此评论缺少有效 UID');
    }
    final value = options.mark(uid, next);
    if (next != .none) {
      profiles.forgetHistory(uid);
      memory.forget(uid);
      _scheduleFlush();
    }
    await save(value);
  }

  void _scheduleFlush() {
    _flush ??= Timer(const Duration(seconds: 2), () async {
      _flush = null;
      if (!cache.isOpen || _disposed) return;
      try {
        await cache.put(_memoryKey, memory.encode());
      } catch (_) {
        // Failure to persist optional soft hints does not affect comments.
      }
    });
  }

  Future<void> forget(String uid) async {
    profiles.forgetHistory(uid);
    memory.forget(uid);
    _refresh();
    await cache.put(_memoryKey, memory.encode());
  }

  Future<void> clearMemory() async {
    _flush?.cancel();
    _flush = null;
    memory.clear();
    profiles.forgetHistory();
    await cache.delete(_memoryKey);
    _refresh();
  }

  void _stopAvatars() {
    for (final transfer in _transfers) {
      transfer.cancel();
    }
    _avatars.reset();
  }

  void clearReviewCache() {
    if (!_disposed) profiles.reset(clear: true);
    _stopAvatars();
    _longRules.reset();
    _models.reset();
    unawaited(model.release());
  }

  Future<List<AvatarSignals?>> _fetchAvatar(List<Uri> keys) async {
    final transfer = PublicTransfer();
    _transfers.add(transfer);
    try {
      final bytes = await transfer.fetch(
        keys.single,
        limit: 128 * 1024,
        timeout: const Duration(seconds: 6),
      );
      if (transfer.cancelled) return [null];
      return [await ReplyResources.avatar(bytes)];
    } finally {
      _transfers.remove(transfer);
    }
  }

  Future<AvatarSignals?> loadAvatar(String avatar, bool Function() live) async {
    final uri = AvatarSignals.thumbnail(avatar);
    if (uri == null || !live()) return null;
    return _avatars.request(uri, live);
  }

  /// Preview also works before opting in. It cannot contact public lists,
  /// fetch avatars or write even a soft account hint.
  Future<ReplyVerdict> preview(
    ReplySample sample, {
    bool withProfile = false,
  }) async {
    if (withProfile &&
        (!options.useProfiles || profiles.report(sample.uid)?.valid != true)) {
      return const ReplyVerdict(reasons: ['主页核对结果已过期，请重新核对']);
    }
    final config = options.withFlag(.enabled, true);
    final account = withProfile && _flagged(sample.uid);
    final persona = withProfile ? _persona(sample.uid) : null;
    Future<ReplyVerdict> evaluate([double? score]) async {
      if (sample.text.length <= _inlineLimit) {
        return ReplyDetector.evaluate(
          sample,
          config,
          probability: score,
          officialAccount: account,
          personaEvidence: persona,
        );
      }
      return (await _runRules([
        (
          sample: sample,
          options: config,
          remembered: false,
          shared: false,
          officialAccount: account,
          persona: persona,
          avatar: null,
          score: score,
        ),
      ])).single;
    }

    final first = await evaluate();
    final text = first.reviewText;
    if (text == null || !config.needsModel) return first;
    await model.prepare();
    final probability = (await model.predict([text]))?.firstOrNull;
    if (!options.needsModel) unawaited(model.release());
    if (probability == null) return first;
    return evaluate(probability);
  }

  AvatarSignals? _cachedAvatar(ReplySample sample) {
    if (!options.has(.avatar)) return null;
    final uri = AvatarSignals.thumbnail(sample.avatar);
    return uri == null ? null : _avatars.cached(uri);
  }

  ReplyVerdict immediate(ReplySample sample, String id) {
    if (!options.enabled) return const ReplyVerdict();
    if (folded(id)) {
      return const ReplyVerdict(
        source: .temporary,
        action: .fold,
        reasons: ['手动折叠了这一条，未标记作者。关闭过滤或重新启动后恢复'],
      );
    }
    if (options.usesShared && id.isNotEmpty) shared.maybeSync(options);
    final avatar = _cachedAvatar(sample);
    final result = _evaluate(
      sample,
      id,
      avatar,
      deferText: sample.text.length > _inlineLimit,
    );
    final query = result.reviewText;
    final value = query == null ? null : _models.cached(query);
    if (value == null) return result;
    return _evaluate(sample, id, avatar, score: value);
  }

  ReplyVerdict _evaluate(
    ReplySample sample,
    String id,
    AvatarSignals? avatar, {
    double? score,
    bool deferText = false,
  }) => ReplyDetector.evaluate(
    sample,
    options,
    deferText: deferText,
    shared: options.usesShared && shared.contains(sample.uid),
    officialAccount: _flagged(sample.uid),
    personaEvidence: _persona(sample.uid),
    remembered:
        options.has(.remember) &&
        memory.known(sample.uid, id, _now, options.memoryDays),
    avatar: avatar,
    probability: score,
  );

  Future<ReplyVerdict?> review(
    ReplySample sample,
    String id,
    ReplyVerdict initial,
    bool Function() live, {
    bool record = true,
  }) async {
    final epoch = _epoch;
    bool active() => !_disposed && epoch == _epoch && live();
    if (!active() || !options.enabled) return null;
    var result = initial;
    // Keep the same local sample through the isolate and any model re-score.
    var avatar = initial.deferred || initial.reviewText != null
        ? _cachedAvatar(sample)
        : null;
    Future<ReplyVerdict?> evaluate([double? score]) {
      if (sample.text.length <= _inlineLimit) {
        return Future.value(_evaluate(sample, id, avatar, score: score));
      }
      return _longRules.request((
        sample: sample,
        options: options,
        shared: options.usesShared && shared.contains(sample.uid),
        officialAccount: _flagged(sample.uid),
        persona: _persona(sample.uid),
        remembered:
            options.has(.remember) &&
            memory.known(sample.uid, id, _now, options.memoryDays),
        avatar: avatar,
        score: score,
      ), active);
    }

    if (initial.deferred) {
      result = await evaluate() ?? const ReplyVerdict();
      if (!active()) return null;
    }
    if (result.checkAvatar) {
      avatar = await loadAvatar(sample.avatar, active);
      if (!active()) return null;
      result = await evaluate() ?? result;
      if (!active()) return null;
    }
    final query = result.reviewText;
    if (query != null && result.modelScore == null && options.needsModel) {
      await model.prepare();
      if (!active()) return null;
      if (model.available) {
        final value = await _models.request(query, active);
        if (!active()) return null;
        if (value != null) result = await evaluate(value) ?? result;
      }
    }
    if (active() && record) {
      stats.record(id, result);
      if (result.learn && memory.learn(sample.uid, id, _now)) _scheduleFlush();
    }
    return active() ? result : null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_watch.cancel());
    _flush?.cancel();
    shared.cancel();
    model.cancel();
    model.revision.removeListener(_modelChanged);
    shared.revision.removeListener(_sharedChanged);
    clearReviewCache();
    profiles.dispose();
    super.dispose();
  }
}
