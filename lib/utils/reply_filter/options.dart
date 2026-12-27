import 'dart:convert';

enum DetectionMode {
  rules('纯规则'),
  hybrid('智能混合'),
  model('纯 AI');

  const DetectionMode(this.label);
  final String label;
}

enum FilterAction {
  mark('仅标记'),
  dim('灰化'),
  fold('折叠'),
  notice('隐藏并留提示'),
  hide('完全隐藏');

  const FilterAction(this.label);
  final String label;
}

enum ReplyFlag {
  enabled(false),
  fish(true),
  templates(true),
  names(true),
  lexicon(true),
  level(true),
  avatar(false),
  smartAt(true),
  targetedAt(false),
  aggressiveAt(false),
  official(true),
  officialAccount(true),
  persona(true),
  personaMarkOnly(false),
  personaHistory(true),
  checkProfiles(true),
  remember(true),
  protectSelf(true),
  protectUp(true),
  protectFollowed(true),
  protectPinned(true),
  children(true),
  wholeThread(false),
  shared(false),
  autoSync(false),
  mirror(false),
  retryMirror(true),
  wifiOnly(true);

  const ReplyFlag(this.initial);
  final bool initial;
}

enum LocalMark { ai, human, none }

/// Settings go into normal backups. Model files, inferred account scores,
/// shared list data and session statistics never enter this object.
class ReplyFilterOptions {
  const ReplyFilterOptions({
    this.mode = .hybrid,
    this.action = .fold,
    this.threshold = 70,
    this.aiThreshold = 90,
    this.requiredSignals = 3,
    this.levelLimit = 2,
    this.longText = 50,
    this.protectLikes = 200,
    this.memoryDays = 7,
    this.flags = const {},
    this.names = defaultNames,
    this.words = defaultWords,
    this.ai = const {},
    this.human = const {},
    this.ignored = const {},
    this.avatars = const {},
  });

  static const defaultNames = [
    '鲸鲸',
    '欧鲸鲸',
    '大肥鱼',
    '小肥鱼',
    '小飞鲸',
    '鲸鱼娘',
    '欧鲸',
    '肥鱼',
    '机器鲸',
    '大白鱼',
  ];
  static const defaultWords = [
    'AI总结',
    'AI 总结',
    '视频总结',
    '视频AI提炼',
    '省流助手',
    '总结小助手',
    '作为一个人工智能',
    '作为一个AI语言模型',
    '作为一个AI',
    '大模型生成',
    'AI生成',
    '由AI生成',
    '本评论由AI生成',
  ];
  static const maxMarks = 2000;
  static const maxWords = 200;
  static const maxAvatars = 128;
  final DetectionMode mode;
  final FilterAction action;
  final int threshold,
      aiThreshold,
      requiredSignals,
      levelLimit,
      longText,
      protectLikes,
      memoryDays;
  final Map<ReplyFlag, bool> flags;
  final List<String> names, words;
  final Set<String> ai, human, ignored, avatars;
  bool has(ReplyFlag key) => flags[key] ?? key.initial;
  bool get enabled => has(.enabled);
  bool get needsModel => enabled && mode != .rules;
  bool get wholeThread => has(.children) && has(.wholeThread);
  bool get usesShared => enabled && has(.shared);
  bool get useAccountNotices => enabled && has(.officialAccount);
  bool get usePersonas => enabled && has(.persona);
  bool get useProfiles => useAccountNotices || usePersonas;
  bool get autoProfiles =>
      (has(.officialAccount) || has(.persona)) && has(.checkProfiles);
  bool get lookupAccounts => enabled && autoProfiles;
  LocalMark markOf(String uid) => human.contains(uid)
      ? .human
      : ai.contains(uid)
      ? .ai
      : .none;

  static final _uid = RegExp(r'^[1-9][0-9]{0,18}$');
  static bool validUid(String uid) =>
      _uid.hasMatch(uid) && int.tryParse(uid) != null;
  static final _hash = RegExp(r'^[a-f0-9]{16}$');
  static bool validHash(String hash) => _hash.hasMatch(hash);
  static List<String> split(String text) {
    final entries = <String, String>{};
    for (final item in text.split(RegExp(r'[\r\n,，]+'))) {
      final word = item.trim();
      if (word.isNotEmpty) entries.putIfAbsent(word.toLowerCase(), () => word);
    }
    return entries.values.toList(growable: false);
  }

  ReplyFilterOptions withFlag(ReplyFlag flag, bool value) =>
      copyWith(flags: {...flags, flag: value});

  ReplyFilterOptions mark(String uid, LocalMark choice) {
    if (!validUid(uid)) return this;
    final nextAi = {...ai}..remove(uid);
    final nextHuman = {...human}..remove(uid);
    if (choice == .ai) nextAi.add(uid);
    if (choice == .human) nextHuman.add(uid);
    if (nextAi.length > maxMarks || nextHuman.length > maxMarks) {
      throw const FormatException('名单已满，请先整理名单');
    }
    return copyWith(ai: nextAi, human: nextHuman);
  }

  ReplyFilterOptions copyWith({
    DetectionMode? mode,
    FilterAction? action,
    int? threshold,
    int? aiThreshold,
    int? requiredSignals,
    int? levelLimit,
    int? longText,
    int? protectLikes,
    int? memoryDays,
    Map<ReplyFlag, bool>? flags,
    List<String>? names,
    List<String>? words,
    Set<String>? ai,
    Set<String>? human,
    Set<String>? ignored,
    Set<String>? avatars,
  }) => ReplyFilterOptions(
    mode: mode ?? this.mode,
    action: action ?? this.action,
    threshold: threshold ?? this.threshold,
    aiThreshold: aiThreshold ?? this.aiThreshold,
    requiredSignals: requiredSignals ?? this.requiredSignals,
    levelLimit: levelLimit ?? this.levelLimit,
    longText: longText ?? this.longText,
    protectLikes: protectLikes ?? this.protectLikes,
    memoryDays: memoryDays ?? this.memoryDays,
    flags: flags ?? this.flags,
    names: names ?? this.names,
    words: words ?? this.words,
    ai: ai ?? this.ai,
    human: human ?? this.human,
    ignored: ignored ?? this.ignored,
    avatars: avatars ?? this.avatars,
  );

  String encode() => jsonEncode({
    'schema': 1,
    'mode': mode.name,
    'action': action.name,
    'threshold': threshold,
    'aiThreshold': aiThreshold,
    'signals': requiredSignals,
    'level': levelLimit,
    'long': longText,
    'likes': protectLikes,
    'days': memoryDays,
    'flags': {
      for (final e in flags.entries) e.key.name: e.value,
      // Save the independent preference even if the platform rule is off.
      if (!has(.officialAccount) && !flags.containsKey(ReplyFlag.persona))
        ReplyFlag.persona.name: has(.persona),
    },
    'names': names,
    'words': words,
    'ai': ai.toList(),
    'human': human.toList(),
    'ignored': ignored.toList(),
    'avatars': avatars.toList(),
  });

  static ReplyFilterOptions decode(Object? raw) {
    const fallback = ReplyFilterOptions();
    if (raw is! String || raw.isEmpty || raw.length > 512 * 1024) {
      return fallback;
    }
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['schema'] != 1) return fallback;
      final flags = data['flags'];
      int number(String key, int min, int max, int defaultValue) {
        final v = data[key];
        return v is int ? v.clamp(min, max) : defaultValue;
      }

      List<String> words(String key, List<String> seed) {
        final list = data[key];
        if (list is! List) return seed;
        return split(
          list
              .whereType<String>()
              .where((s) => s.length <= 64)
              .take(maxWords)
              .join('\n'),
        ).take(maxWords).toList(growable: false);
      }

      Set<String> ids(String key, {bool hash = false}) {
        final list = data[key];
        if (list is! List) return {};
        return list
            .whereType<String>()
            .where(hash ? validHash : validUid)
            .take(hash ? maxAvatars : maxMarks)
            .toSet();
      }

      final human = ids('human');
      return ReplyFilterOptions(
        mode: DetectionMode.values.firstWhere(
          (e) => e.name == data['mode'],
          orElse: () => fallback.mode,
        ),
        action: FilterAction.values.firstWhere(
          (e) => e.name == data['action'],
          orElse: () => fallback.action,
        ),
        threshold: number('threshold', 50, 95, fallback.threshold),
        aiThreshold: number('aiThreshold', 60, 99, fallback.aiThreshold),
        requiredSignals: number('signals', 2, 4, fallback.requiredSignals),
        levelLimit: number('level', 0, 4, fallback.levelLimit),
        longText: number('long', 20, 150, fallback.longText),
        protectLikes: number('likes', 0, 2000, fallback.protectLikes),
        memoryDays: number('days', 1, 30, fallback.memoryDays),
        flags: {
          // Previous releases had one profile rule. Respect users who chose
          // to turn it off and never silently resume their profile requests.
          if (flags is Map &&
              flags['officialAccount'] == false &&
              flags['persona'] is! bool)
            .persona: false,
          if (flags is Map)
            for (final f in ReplyFlag.values)
              if (flags[f.name] case final bool b) f: b,
        },
        names: words('names', defaultNames),
        words: words('words', defaultWords),
        human: human,
        ai: ids('ai')..removeAll(human),
        ignored: ids('ignored'),
        avatars: ids('avatars', hash: true),
      );
    } on FormatException {
      return fallback;
    }
  }
}
