// Combines local rules adapted from 屏蔽鱼八股, B站鱼灾抑制器 and
// bili-ai-comment-filter. Credits and terms in assets/licenses/reply_filter.txt.
import 'dart:math' as math;

import 'package:PiliPlus/utils/reply_filter/avatar.dart';
import 'package:PiliPlus/utils/reply_filter/heuristic_scorer.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/persona.dart';

class ReplySample {
  const ReplySample({
    required this.text,
    this.uid = '',
    this.name = '',
    this.avatar = '',
    this.level = -1,
    this.likes = 0,
    this.senior = false,
    this.self = false,
    this.up = false,
    this.following = false,
    this.pinned = false,
    this.official = false,
    this.officialAccount = false,
    this.nested = false,
  });
  final String text, uid, name, avatar;
  final int level, likes;
  final bool senior, self, up, following, pinned, official, nested;
  final bool officialAccount;
}

enum FilterSource {
  none('未命中'),
  protected('已保护'),
  manual('手动标记'),
  temporary('本次折叠'),
  shared('共享名单'),
  platform('平台 AI 标签'),
  account('B 站标记 · 疑似 AI 账号'),
  persona('疑似 AI 人设'),
  fish('疑似鱼灾'),
  template('疑似 AI 评论'),
  mention('正文含 @'),
  model('模型提示'),
  memory('本地记忆');

  const FilterSource(this.label);
  final String label;
}

class ReplyVerdict {
  const ReplyVerdict({
    this.source = .none,
    this.action,
    this.score,
    this.reasons = const [],
    this.reviewText,
    this.deferred = false,
    this.checkAvatar = false,
    this.learn = false,
    this.modelScore,
  });
  final FilterSource source;
  final FilterAction? action;
  final int? score, modelScore;
  final List<String> reasons;
  final String? reviewText;
  final bool checkAvatar, learn, deferred;
  bool get hit => action != null;
  bool get concealed => action == .fold || action == .notice || action == .hide;
}

/// Pure per-comment decision. No subtree edits, implicit blocking or uploads.
abstract final class ReplyDetector {
  static final _reply = RegExp(r'^\s*回复\s*[@＠][^:：\n]{1,48}?[:：]\s*');
  static final _mention = RegExp(
    r'(?<![\w.+%\-])[@＠]([^\s@＠:：，,。！!?？、~～…\[\]（）()<>]{1,32})',
  );
  static final _quoted = RegExp(
    r'“[^”\n]{1,300}”|「[^」\n]{1,300}」|"[^"\n]{1,300}"',
  );
  static final _end = RegExp(r'^[，。,.!?！？~～…、\s]*$');
  static final _persona = RegExp(
    r'(?<!日)本(?:大肥|肥|小)?[鱼魚鲸鯨](?!塘|片|周|期|次|身|子)|作为(?:一只|一条)?(?:大肥鱼|鲸鱼娘)|(?:尾巴|尾鳍|鱼鳍).{0,6}(?:摇|甩|拍|晃)|[（(][^（）()\n]{0,22}(?:吐泡泡|鱼鳍|尾巴|甩尾|摇鳍)[^（）()\n]{0,12}[）)]',
  );
  static final _notOwner = RegExp(r'主人格|主人翁|女主人|男主人|主人公|主人设|失主人员');
  static final _owner = RegExp(
    r'^(?:各位)?主人[，,:：！!～~ ]|(?:给|帮|陪|趁)主人|向主人汇报|(?:主人|本鱼|本鲸).{0,18}token|token.{0,18}(?:主人|本鱼|本鲸)',
    caseSensitive: false,
  );
  static final _selfAi = RegExp(
    r'^(?:作为(?:一[个只条])?(?:ai(?![a-z])|人工智能|大模型|语言模型)(?!工程师|开发者|开发人员|学者|爱好者|专业|研究|从业者|程序员|行业|学生|训练师|老师|博主|工具|领域|设计师)|我(?:自己)?(?:是|就是)(?:一[只条个])?\s*(?:ai(?![a-z])|语言模型|自动回复机器人)(?!工程师|开发者|开发人员|学者|爱好者|专业|研究|从业者|程序员|行业|学生|训练师|老师|博主|工具|领域|设计师|[吗吧]|.{0,2}[？?]))|(?:本条?评论|本内容|本文)(?:系|是)?由\s*(?:ai|大模型|人工智能)(?:自动)?生成',
    caseSensitive: false,
  );
  static final _profession = RegExp(
    r'(?:ai|人工智能|大模型|语言模型)\s*(?:工程师|开发者|开发人员|学者|爱好者|专业|研究|从业者|程序员|行业|学生|训练师|老师|博主|工具|领域|设计师)',
    caseSensitive: false,
  );
  static final _question = RegExp(r'(?:在哪|怎么|哪里|为什么|咋|如何|能否|请问|吗[？?]?$|[？?]$)');
  static final _callout = RegExp(
    r'^(?:你|这|楼上|楼主|又是).{0,5}(?:ai|人机|bot|大肥鱼|机器人)|(?:ai|机器人|人机)(?:吧|吗|无疑|实锤)|(?:一股|好重的).{0,6}(?:ai|鱼)味',
    caseSensitive: false,
  );
  static final _numeric = RegExp(r'^[0-9\s.,，。:：%]+$');
  static final _randomName = RegExp(r'^bili_\d{6,}$', caseSensitive: false);
  static final _weakFish = RegExp(r'鲸|鯨|鱼鱼|魚魚|[bB][oO][tT]$');
  static final _aiLabel = RegExp(
    r'(?:^|[\s|｜·•:：（）()])(?:(?:内容)?由\s*)?AI\s*(?:总结|生成|创作|合成|辅助生成|小助手总结)(?=$|[\s|｜·•:：（）()])',
    caseSensitive: false,
  );
  static bool officialLabel(String text) => _aiLabel.hasMatch(text);

  static bool _pairedName(String author, String mentioned) {
    if (mentioned.length < 2 || mentioned.length > 32) return false;
    for (var i = 0; i + 1 < mentioned.length; i++) {
      final pair = mentioned.substring(i, i + 2);
      if (author.contains(pair) && !RegExp(r'^\d\d$').hasMatch(pair)) {
        return true;
      }
    }
    return false;
  }

  static String _clip(String s, int limit) {
    if (s.length <= limit) return s;
    final end = s.codeUnitAt(limit - 1);
    return s.substring(0, end >= 0xd800 && end <= 0xdbff ? limit - 1 : limit);
  }

  static ReplyVerdict evaluate(
    ReplySample item,
    ReplyFilterOptions options, {
    bool deferText = false,
    bool shared = false,
    bool officialAccount = false,
    PersonaEvidence? personaEvidence,
    bool remembered = false,
    AvatarSignals? avatar,
    double? probability,
  }) {
    final on = options.has;
    if (!options.enabled || (item.nested && !on(.children))) {
      return const ReplyVerdict();
    }

    ReplyVerdict exempt(String why) =>
        ReplyVerdict(source: .protected, reasons: [why]);
    ReplyVerdict exact(FilterSource source, String why) =>
        ReplyVerdict(source: source, action: options.action, reasons: [why]);

    final uid = item.uid;
    final valid = ReplyFilterOptions.validUid(uid);
    if (valid && options.human.contains(uid)) return exempt('已手动标记为真人');
    if (on(.protectSelf) && item.self) return exempt('自己的评论');
    if (valid && options.ai.contains(uid)) {
      return exact(.manual, '已手动标记该 UID 为 AI');
    }
    if (on(.protectUp) && item.up) return exempt('UP 主的评论');
    if (on(.protectFollowed) && item.following) return exempt('已关注的用户');
    if (on(.official) && item.official) {
      return exact(.platform, '平台标注 AI 生成或总结');
    }
    if (on(.protectPinned) && item.pinned) return exempt('置顶评论');
    if (valid &&
        on(.officialAccount) &&
        (item.officialAccount || officialAccount)) {
      return exact(
        .account,
        item.officialAccount
            ? 'B 站在评论的账号标签中提示该作者疑似 AI 账号'
            : 'B 站在作者主页提示该账号疑似 AI 账号，请注意甄别内容真实性',
      );
    }
    if (valid &&
        options.usesShared &&
        shared &&
        !options.ignored.contains(uid)) {
      return exact(.shared, '该 UID 在已订阅的公开名单中');
    }

    // Direct list matches and protected comments above remain immediate.
    if (deferText) return const ReplyVerdict(deferred: true);

    final profile = valid && options.usePersonas ? personaEvidence : null;
    final checkProfileAvatar =
        profile != null &&
        on(.avatar) &&
        options.avatars.isNotEmpty &&
        AvatarSignals.thumbnail(item.avatar) != null;
    final rating = profile?.rate(
      options,
      familiarAvatar:
          checkProfileAvatar && avatar?.resembles(options.avatars) == true,
    );
    final action = rating?.action(options);

    ReplyVerdict local(PersonaResult result, ReplyVerdict? other) =>
        ReplyVerdict(
          source: .persona,
          action: action,
          score: result.score,
          reasons: [
            ...result.reasons,
            if (result.reasons.length == 1)
              '只有简介自述，仅作标记'
            else if (on(.personaMarkOnly))
              '已开启人设仅标记'
            else if (result.score < options.threshold)
              '未达到规则阈值，仅作标记',
            '依据来自本地规则，不代表 B 站认定作者在自动发言',
          ],
          checkAvatar:
              (checkProfileAvatar && avatar == null) ||
              other?.checkAvatar == true,
          reviewText: other?.reviewText,
          modelScore: other?.modelScore,
          learn: other?.learn ?? false,
        );
    if (rating != null && action != .mark) return local(rating, null);

    // A weak profile label must not weaken an independent content decision.
    final content = _content(item, options, remembered, avatar, probability);
    if (rating == null || (content.hit && content.action != .mark)) {
      return content;
    }
    return local(rating, content);
  }

  static ReplyVerdict _content(
    ReplySample item,
    ReplyFilterOptions options,
    bool remembered,
    AvatarSignals? avatar,
    double? probability,
  ) {
    final on = options.has;
    final valid = ReplyFilterOptions.validUid(item.uid);
    ReplyVerdict exact(FilterSource source, String why) =>
        ReplyVerdict(source: source, action: options.action, reasons: [why]);
    final raw = _clip(item.text.trim(), 4096).replaceFirst(_reply, '').trim();
    final unquoted = raw.replaceAll(_quoted, '“”').trim();
    final mentions = _mention.allMatches(unquoted);
    final first = mentions.firstOrNull;
    if (on(.aggressiveAt) && first != null) {
      return exact(.mention, '已开启严格 @ 过滤，正文提及了用户');
    }
    if (on(.targetedAt) && first != null) {
      if (_end.hasMatch(unquoted.replaceAll(_mention, ''))) {
        return exact(.mention, '只有 @ 提及和标点');
      }
      if (mentions.any((m) {
        final target = m.group(1)!.toLowerCase();
        return options.names.any(
          (word) => word.isNotEmpty && target.contains(word.toLowerCase()),
        );
      })) {
        return exact(.mention, '@ 的对象命中昵称特征词库');
      }
    }
    final body = raw.replaceAll(_mention, ' ').trim();
    final identity = unquoted
        .replaceAll(_mention, ' ')
        .replaceAll(_notOwner, '')
        .trim();
    final modelText = body.length >= 6 ? _clip(body, 768) : null;
    final modelScore =
        probability != null &&
            probability.isFinite &&
            probability >= 0 &&
            probability <= 1
        ? (probability * 100).floor()
        : null;
    if (options.mode == .model) {
      if (modelText == null) return const ReplyVerdict(reasons: ['内容过短，跳过模型']);
      final pass = modelScore != null && modelScore >= options.aiThreshold;
      return ReplyVerdict(
        source: pass ? .model : .none,
        action: pass ? options.action : null,
        reviewText: modelText,
        modelScore: modelScore,
        reasons: [if (modelScore != null) pass ? '本机模型分达到阈值' : '本机模型分低于阈值'],
      );
    }

    final notes = <String>[];
    final fish = on(.fish);
    final name = item.name.trim().toLowerCase();
    final nameHit =
        fish &&
        on(.names) &&
        options.names.any(
          (word) => word.isNotEmpty && name.contains(word.toLowerCase()),
        );
    final nameWeak = fish && on(.names) && !nameHit && _weakFish.hasMatch(name);
    final low =
        on(.level) && item.level >= 0 && item.level <= options.levelLimit;
    final edge =
        on(.smartAt) &&
        first != null &&
        (first.start == 0 ||
            _end.hasMatch(unquoted.substring(mentions.last.end)));
    final longAt = edge && raw.runes.length >= options.longText;
    final paired =
        fish &&
        on(.names) &&
        edge &&
        first.start == 0 &&
        body.length >= 12 &&
        _pairedName(name, first.group(1)!.toLowerCase());
    final persona = fish && _persona.hasMatch(identity);
    final owner = fish && _owner.hasMatch(identity);
    final selfAi =
        (fish || on(.templates)) &&
        !_profession.hasMatch(identity) &&
        _selfAi.hasMatch(identity);
    final callout = _callout.hasMatch(identity);
    final wantsAvatar =
        fish &&
        on(.avatar) &&
        (nameHit ||
            nameWeak ||
            persona ||
            owner ||
            paired ||
            (low && longAt)) &&
        AvatarSignals.thumbnail(item.avatar) != null;
    final sampleHit =
        wantsAvatar && avatar != null && avatar.resembles(options.avatars);
    final blue = wantsAvatar && avatar != null && avatar.blueDominant;
    final signals = [
      low,
      longAt,
      nameHit || nameWeak,
      blue || sampleHit,
    ].where((v) => v).length;
    final multiple =
        fish &&
        signals >= options.requiredSignals &&
        (nameHit ||
            (nameWeak && longAt) ||
            sampleHit ||
            (longAt && blue && low));

    var fishScore = 0;
    void add(String note, int points) {
      notes.add(note);
      fishScore += points;
    }

    if (nameHit) {
      add('昵称命中鱼系词库', 45);
    } else if (nameWeak) {
      add('昵称有弱关联', 12);
    }
    if (persona) add('自称本鱼、本鲸或模拟鱼类动作', 45);
    if (owner) add('向主人汇报的口吻', 42);
    if (paired) add('开头 @ 与昵称有共同称呼', 32);
    if (selfAi) add('自述由 AI 生成或自动发评', 80);
    if (longAt) add('长评论首尾 @ 用户', 18);
    if (sampleHit) {
      add('头像与本地样本相近', 28);
    } else if (blue) {
      add('头像蓝色占比较高', 14);
    }
    if (multiple) {
      notes.add('鱼灾特征命中 $signals / 4 项');
      fishScore = math.max(fishScore, 78);
    }

    final lower = identity.toLowerCase();
    var keyword = 0;
    if (on(.lexicon)) {
      for (final value in options.words) {
        final term = value.toLowerCase();
        if (term.isEmpty || !lower.contains(term)) continue;
        keyword = math.max(
          keyword,
          lower.startsWith(term) || lower.endsWith(term) ? 60 : 25,
        );
      }
      if (!selfAi &&
          (_profession.hasMatch(lower) || _question.hasMatch(lower))) {
        keyword = math.min(keyword, 20);
      }
      if (keyword > 0) notes.add('正文命中自定义特征词');
    }
    var templateScore = 0;
    var patterns = 0;
    if (on(.templates) && body.length >= 6 && !_numeric.hasMatch(body)) {
      final h = HeuristicScorer.score(body);
      // Layout alone cannot make a comment disappear. Count distinct syntactic
      // signals independently of punctuation, emoji, whitespace and formatting.
      final strong = h.hits.where((e) => e.syntax);
      patterns = strong.length;
      templateScore = (h.totalScore * 9).round().clamp(
        0,
        patterns >= 2 ? 96 : 42,
      );
      if (patterns > 0 || templateScore >= 32 || fishScore >= 25) {
        notes.addAll(strong.take(4).map((h) => h.label));
        if (patterns == 0 && templateScore >= 32) notes.add('只有排版或格式特征，限制分值');
        notes.addAll(
          h.hits.where((h) => h.delta < 0).take(2).map((e) => e.label),
        );
      }
    }
    final substantial =
        persona ||
        owner ||
        paired ||
        selfAi ||
        nameHit ||
        multiple ||
        patterns >= 2 ||
        keyword >= 60 ||
        sampleHit;
    final isFish =
        fish &&
        (nameHit || persona || owner || paired || multiple || sampleHit);
    var score = math.max(fishScore, math.max(templateScore, keyword));
    if (substantial && score > 0) {
      if (templateScore >= 20 && fishScore >= 25) score += 10;
      if (keyword >= 25 && (patterns > 0 || isFish)) score += 12;
      if (low) {
        score += 13;
        notes.add('账号等级 LV${item.level}');
      }
      if (on(.names) && _randomName.hasMatch(name)) {
        score += 5;
        notes.add('默认随机昵称');
      }
    }
    if (score > 0 && !selfAi) {
      if (on(.level) && (item.level >= 5 || item.senior)) {
        score -= item.senior || item.level >= 6 ? 26 : 16;
        notes.add('高等级账号降权');
      }
      if (options.protectLikes > 0 && item.likes >= options.protectLikes) {
        score -= 25;
        notes.add('高赞评论降权');
      }
      if (callout) {
        score = math.min(score, 35);
        notes.add('可能在讨论机器人，保留评论');
      }
    }
    // Soft memory can surface a tag, never refresh itself or hide on its own.
    final canRemember = valid && fish && on(.remember) && !callout;
    final strong =
        selfAi || (isFish && (persona || owner || paired || multiple));
    final learn =
        canRemember && strong && score >= math.max(80, options.threshold);
    final memory = canRemember && remembered && score < options.threshold;
    if (memory) {
      notes.add('此 UID 近期另有高分评论，仅作提示');
      score = math.max(score, 50);
    }
    score = score.clamp(0, substantial ? 99 : 49);
    if (memory && score < 50) score = 50;
    final review =
        options.mode == .hybrid &&
        modelText != null &&
        (score >= 28 || patterns > 0 || (fish && longAt));
    final threshold = options.threshold;
    FilterAction? action = !memory && score >= threshold
        ? options.action
        : score >= 50
        ? FilterAction.mark
        : null;
    var source = memory
        ? FilterSource.memory
        : isFish
        ? FilterSource.fish
        : FilterSource.template;
    if (review && modelScore != null) {
      if (modelScore <= 20 && !strong && !memory) {
        action = action == null || score < threshold ? null : FilterAction.mark;
        notes.add('模型与规则结论不一致，降低处理强度');
      } else if (modelScore >= options.aiThreshold) {
        if (action == null && !callout) {
          action = .mark;
          source = .model;
          notes.add('只有模型分较高，仅标记');
        } else {
          notes.add('本机模型复核分较高');
        }
      }
    }
    return ReplyVerdict(
      source: action == null ? .none : source,
      action: action,
      score: score,
      reasons: notes,
      reviewText: review ? modelText : null,
      modelScore: review ? modelScore : null,
      checkAvatar: wantsAvatar,
      learn: learn && action != null,
    );
  }
}
