import 'package:PiliPlus/utils/reply_filter/options.dart';

/// A local reading of the account's own public introduction, never a platform
/// warning. Keep a category and a vocabulary token, not the name or the bio.
enum PersonaClaim {
  role('简介以 AI 角色自称', 56),
  assistant('简介自称 AI 助手、智能体或机器人', 60),
  identity('简介明确自称人工智能', 54),
  automatic('简介说明由 AI 自动回复或运营', 64);

  const PersonaClaim(this.reason, this.points);
  final String reason;
  final int points;
}

typedef PersonaTraits = ({
  PersonaClaim claim,
  String role,
  bool nameMatch,
});

/// A single self-description can add a label, but never causes concealment.
/// The action is decided again at the point of use as preferences can change.
class PersonaResult {
  const PersonaResult(this.score, this.reasons);
  final int score;
  final List<String> reasons;
  FilterAction action(ReplyFilterOptions options) =>
      options.has(.personaMarkOnly) ||
          reasons.length < 2 ||
          score < options.threshold
      ? .mark
      : options.action;
}

abstract final class PersonaRules {
  // Restrict recognition to the start of a self-introduction. In particular
  // “做了一个 AI 助手”, research, quotes, negations and AI art are not claims.
  static final _space = RegExp(r'[\s\u200b-\u200f\ufeff]+');
  static final _break = RegExp(r'[\r\n，,。；;！!｜|]|(?:^|[，。])(?:大家好|你好)[~～]');
  static final _quoted = RegExp(
    r'“[^”\n]{0,300}”|「[^」\n]{0,300}」|『[^』\n]{0,300}』|'
    r'《[^》\n]{0,300}》|"[^"\n]{0,300}"|【[^】\n]{0,300}】',
  );
  static final _human = RegExp(
    r'(?:不(?:是|属于|属于一个)|并非|非|拒绝|假装|扮演|cos|冒充|模仿)(?:一[只个颗条名枚])?(?:ai|智能体|机器人|人工智能)|'
    r'(?:纯|均为|全是|由)?真人(?:运营|回复|发言|打字|在用|账号|博主|配音|出镜|手打|主理|管理|剪辑)|'
    r'(?:自己|人工|本人)(?:手动)?(?:回复|运营|发言|打字)|(?:我是|本人是|纯)真人|'
    r'(?:非|不|不代表|没有)自动(?:回复|发言|评论|运营)|人类(?:运营|手打|回复|扮演)|'
    r'(?:(?:我|本人)是|纯)人类|(?:开玩笑|开个玩笑|纯属玩笑|只是玩梗|只是人设)',
  );
  static final _professional = RegExp(
    r'(?:ai|人工智能|大模型|语言模型|智能体|机器人)(?:应用|算法|技术|内容|工具|产品|智能体|助手|相关)?'
    r'(?:工程师|开发|研究|教师|老师|教育|课程|讲师|教授|专业|从业|爱好|同学|博士|学生|学者|博主|up主|创业|创始人|设计|训练师|程序员|咨询|评测|测评|教程|科普|探索者|学习|教学|媒体|团队|工作室|公司|实验室|导师|作者|行业|绘画|画师|剪辑|摄影|创作|作品|建模|艺术家|画家|实习|求职|写作|小说|爱好者)|'
    r'(?:分享|讲解|研究|测评|教授|学习|开发|专注|专攻)(?:有关|各种|关于)?(?:ai|人工智能|机器人|大模型)(?:技术|应用|工具|知识|课程|绘画)?|'
    r'使用教程|教学视频|使用指南|工具推荐|软件下载|下载地址|体验地址|产品介绍|评测分享|'
    r'(?:欢迎|免费|点击|扫码)(?:下载|安装|试用)|下载(?:使用|链接)|专供测试|'
    r'(?:我|本人|自己|作者)(?:画|制作|设计|开发|生成|创作|养|做)(?:出来)?的(?:ai|人工智能|机器人)',
  );
  static final _lead = RegExp(
    r'^(?:(?:大家好|你好|嗨|hi|hello)[!！~～,，]*)?'
    r'(?<speaker>(?:我是|我叫|我就是|这里是|本号是|本账号是|本人是|作为|这是)(?:你的)?|你的)?'
    r'(?<unit>一[只颗棵枚条台位个名头朵团块杯粒匹串根](?:[\u4e00-\u9fff]{0,10}?的)?)?'
    r'(?:会聊天的|会说话的|会思考的|可爱的|有点笨的|专属的?|虚拟的?)?',
  );
  static final _auto = RegExp(
    r'^(?:本(?:账号|号|人|帐号)(?:的)?)?(?:(?:所有|全部)?(?<scope>评论|回复|发言|留言|互动))?'
    r'(?:均|全部|是)?(?:由|来自)?(?:ai|人工智能|大模型|语言模型|智能体)(?:全)?自动'
    r'(?<activity>回复|评论|运营|发言|互动|生成)(?:$|[（(])',
  );
  static final _assistant = RegExp(
    r'^(?:(?:ai|人工智能)(?:聊天|对话|陪伴|评论区|评论|语言|数字|桌面|私人|个人|专属|小|回复)?(?:助手|助理|机器人|智能体|伙伴|管家|客服|伴侣|数字人|虚拟人|虚拟偶像|虚拟角色|主播|偶像|角色|精灵|搭子|生命体|agent|bot)|'
    r'(?:聊天|智能|自动回复|自动评论|对话)?机器人|智能体|aiagent|数字生命|语言模型|大语言模型)',
  );
  static final _role = RegExp(
    r'^(?:ai|人工智能)(?:小|大|一只|一颗|一条|的|虚拟)?'
    r'(猫咪|猫娘|猫猫|小猫|狐狸|狐娘|兔子|兔兔|小狗|狗狗|仓鼠|熊猫|海豚|鲸鱼|松鼠|企鹅|水豚|'
    r'橘子|橙子|苹果|香蕉|西瓜|菠萝|葡萄|蜜桃|桃子|草莓|柠檬|樱桃|芒果|荔枝|蓝莓|'
    r'土豆|番茄|萝卜|馒头|团子|布丁|奶茶|咖啡|面包|蘑菇|章鱼|恐龙|精灵|少女|少年|女仆|'
    r'猫|喵|狐|兔|狗|犬|熊|鼠|狼|龙|鸟|鸭|鹅|鱼|鲸|鲨|虾|羊|马|牛|鹿|猴|虎|龟|'
    r'梨|桃|橘|橙|瓜|果|莓|茶|豆|蛋|糖|云|花|星)',
  );
  static final _identity = RegExp(r'^(?:ai|人工智能|大模型)$');
  static final _boundary = RegExp(
    r'^(?:$|[（(！!。~～…、·：:/\-ー—]|呀|喵|哟|哦|啦|呢|哒|捏|一枚|一只|一个|一颗|[^\u4e00-\u9fff\w？?])',
  );
  static final _byName = RegExp(
    r'(?:ai(?:小?助手|助理|智能体|机器人|bot|agent)|智能体|机器人|聊天助手|自动回复|小助手|'
    r'(?:^|[_·\-\s])(?:ai|bot|agent)$|(?:bot|机器人)$)',
  );
  // A job, product or series name at the start of a bio is not by itself
  // a self-introduction. Accept e.g. “智能体一枚” as well as “我是…”.
  static final _postfix = RegExp(r'^(?:一枚|一只|一个|一颗)(?:$|[（(！!。~～…])');
  static final _greeting = RegExp(
    r'^(?:大家好|你好|嗨|hi|hello|我是[\w\u4e00-\u9fff]{1,12}|这里是[\w\u4e00-\u9fff]{1,12})$',
  );
  static String _fold(String s) => s
      .toLowerCase()
      .replaceAll('ａ', 'a')
      .replaceAll('ｉ', 'i')
      .replaceAll(_space, '');
  static String _canonical(String v) => switch (v) {
    '猫咪' || '猫娘' || '猫猫' || '小猫' || '喵' => '猫',
    '兔子' || '兔兔' => '兔',
    '狗狗' || '小狗' || '犬' => '狗',
    '鲸鱼' => '鲸',
    '狐狸' || '狐娘' => '狐',
    _ => v,
  };

  static PersonaTraits? analyze(String? name, String? bio) {
    if (bio == null || bio.isEmpty || bio.length > 512) return null;
    final sign = _fold(
      bio.replaceAll(_quoted, '·').replaceAll('\n', '，').replaceAll('\r', '，'),
    );
    if (sign.isEmpty || _human.hasMatch(sign) || _professional.hasMatch(sign)) {
      return null;
    }
    final alias = name == null || name.length > 96 ? '' : _fold(name);
    if (_professional.hasMatch(alias) || _human.hasMatch(alias)) return null;
    final parts = sign
        .split(_break)
        .where((e) => e.isNotEmpty)
        .take(2)
        .toList();
    if (parts.isEmpty) return null;
    for (var i = 0; i < parts.length; i++) {
      if (i > 0 && !_greeting.hasMatch(parts.first)) break;
      final part = parts[i];
      // “AI 自动生成” can describe an image or a video. Require an
      // explicit reply scope for generation claims.
      final automatic = _auto.firstMatch(part);
      if (automatic != null &&
          (automatic.namedGroup('activity') != '生成' ||
              automatic.namedGroup('scope') != null)) {
        return (
          claim: PersonaClaim.automatic,
          role: '',
          nameMatch: _byName.hasMatch(alias),
        );
      }
      // A greeting or an adjective alone is not a self-reference.
      final lead = _lead.firstMatch(part)!;
      final identified =
          lead.namedGroup('speaker') != null || lead.namedGroup('unit') != null;
      final tail = part.substring(lead.end);
      if (identified && _identity.hasMatch(tail)) {
        return (
          claim: PersonaClaim.identity,
          role: '',
          nameMatch: _byName.hasMatch(alias),
        );
      }
      bool selfClaim(Match match) {
        final rest = tail.substring(match.end);
        return _boundary.hasMatch(rest) &&
            (identified || _postfix.hasMatch(rest));
      }

      final role = _role.firstMatch(tail);
      if (role != null && selfClaim(role)) {
        final key = _canonical(role[1]!);
        final paired = alias.contains(key) || key == '猫' && alias.contains('喵');
        return (
          claim: PersonaClaim.role,
          role: key,
          nameMatch: paired || _byName.hasMatch(alias),
        );
      }
      final job = _assistant.firstMatch(tail);
      if (job != null && selfClaim(job)) {
        return (
          claim: PersonaClaim.assistant,
          role: '',
          nameMatch: _byName.hasMatch(alias),
        );
      }
    }
    return null;
  }
}

/// Data passed to inline and isolated evaluations. The two behavioral signals
/// only describe different replies actually displayed in this session.
class PersonaEvidence {
  const PersonaEvidence(
    this.traits, {
    this.repeated = false,
    this.inCharacter = false,
  });
  final PersonaTraits traits;
  final bool repeated, inCharacter;

  PersonaResult rate(
    ReplyFilterOptions options, {
    bool familiarAvatar = false,
  }) {
    var score = traits.claim.points;
    final reasons = [traits.claim.reason];
    if (traits.nameMatch && options.has(.names)) {
      score += 20;
      reasons.add('昵称与简介中的角色相呼应');
    }
    if (familiarAvatar && options.has(.avatar)) {
      score += 15;
      reasons.add('头像接近你保存的本地样本');
    }
    if (options.has(.personaHistory)) {
      if (repeated) {
        score += 16;
        reasons.add('同一作者的多条回复出现相同的长开头或结尾');
      }
      if (inCharacter) {
        score += 18;
        reasons.add('多条回复持续用相同角色自称');
      }
    }
    return PersonaResult(score.clamp(0, 99), reasons);
  }
}

/// Bound history to one cached profile. The signatures are transient Dart
/// hashes. No reply bodies, avatar bytes, names or biographies are retained.
class PersonaHistory {
  PersonaHistory(this.traits);
  final PersonaTraits traits;
  static final _prefix = RegExp(r'^\s*回复\s*[@＠][^:：\n]{1,48}[:：]\s*');
  static final _mention = RegExp(r'[@＠][^\s:：，,。！？!?@＠]{1,40}');
  static final _noise = RegExp(r'[^\u4e00-\u9fffa-z0-9]+');
  static final _identity = RegExp(
    r'^(?:我(?:就)?是|作为|身为|这里是)(?:一个|一位|一名|一台)?(?:ai(?:助手|智能体|机器人|助理)|人工智能|聊天机器人|智能体|语言模型)',
  );
  final _seen = <String, (int?, int?, bool)>{};
  bool _repeated = false, _inCharacter = false;
  PersonaEvidence get evidence =>
      PersonaEvidence(traits, repeated: _repeated, inCharacter: _inCharacter);
  void clear() {
    _seen.clear();
    _repeated = false;
    _inCharacter = false;
  }

  bool observe(String id, String text) {
    if (id.isEmpty ||
        id.length > 96 ||
        text.isEmpty ||
        _seen.containsKey(id) ||
        _repeated && _inCharacter) {
      return false;
    }
    // Exclude long or quoted messages from partial comparison.
    if (text.length > 1024) return false;
    final clean = PersonaRules._fold(
      text
          .replaceFirst(_prefix, '')
          .replaceAll(PersonaRules._quoted, '')
          .replaceAll(_mention, ''),
    );
    if (clean.isEmpty ||
        PersonaRules._professional.hasMatch(clean) ||
        PersonaRules._human.hasMatch(clean)) {
      return false;
    }
    final raw = clean.replaceAll(_noise, '');
    if (raw.length < 5) return false;
    final role = traits.role;
    final inRole = role.isEmpty
        ? _identity.hasMatch(clean)
        : clean.startsWith('本$role') ||
              clean.startsWith('作为一只$role') ||
              clean.startsWith('作为一颗$role') ||
              clean.startsWith('我是ai$role') ||
              clean.startsWith('这里是ai$role');
    final start = raw.length >= 12 ? raw.substring(0, 12).hashCode : null;
    final end = raw.length >= 12
        ? raw.substring(raw.length - 12).hashCode
        : null;
    if (start == null && !inRole) return false;
    final oldRepeat = _repeated, oldRole = _inCharacter;
    for (final e in _seen.values) {
      if (start != null && (start == e.$1 || end == e.$2)) _repeated = true;
      if (inRole && e.$3) _inCharacter = true;
    }
    _seen[id] = (start, end, inRole);
    if (_seen.length > 16) _seen.remove(_seen.keys.first);
    return oldRepeat != _repeated || oldRole != _inCharacter;
  }
}
