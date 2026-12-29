import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/models/common/reply/keyword_rules.dart';

/// Local opt-in rules. A topic word alone never triggers a fold.
abstract final class PromotionRules {
  static final _spacing = RegExp(r'[\s\u200b-\u200f\ufeff·•_\-，。!！:：]+');
  static final _warning = RegExp(r'别信|不要加|别加|骗子|骗局|诈骗|避雷|警惕|举报|防骗|别上当|小心|不要相信');
  static final _invite = RegExp(
    r'私信我|私我|私聊我|来私聊|点我头像|点击头像|看我主页|去我主页|进我主页|主页置顶|主页自取|评论区扣[1一]|回复[1一]领取',
  );
  static final _external = RegExp(
    r'加(?:我)?(?:微信|微芯|薇信|v信|vx|wx|v|qq|q群)|扫码进群|进群领|加群领|群号[0-9]{5,}|qq群[0-9]{5,}',
  );
  static final _offer = RegExp(
    r'返现|返利|优惠券|内部价|低价出|全网最低|券后|限时抢|下单|拼团|免费领|免费送|免费拿|领资料|送资料|领福利|送福利|领红包|领资源|领取资源|领取教程|免费资源|副业|兼职|日结|带你赚|日赚|月入|躺赚|刷单|代充|代购|代练|代理招募|招代理|带货',
  );
  static final _sale = RegExp(
    r'领券|抢购|点击购买|购买链接|立即购买|复制口令|优惠码|优惠口令|下单立减|拍下立减|领补贴',
  );
  static final _transaction = RegExp(
    r'淘宝|京东|拼多多|天猫|抖音商城|商品橱窗|小黄车|橱窗|购物车|优惠券|满[0-9]+减|券后|[0-9]+折|[0-9]+元|https?//|taobao\.com|jd\.com',
  );

  static String? reason(ReplyInfo item, {required int self, int? up}) {
    final ctl = item.replyControl;
    final id = ReplyKeywords.uid(item);
    if ((self > 0 && id == '$self') ||
        (up != null && up > 0 && id == '$up') ||
        ctl.following ||
        ctl.isUpTop ||
        ctl.isAdminTop ||
        ctl.isVoteTop) {
      return null;
    }
    final raw = item.content.message;
    if (raw.isEmpty) return null;
    final text = raw.toLowerCase().replaceAll(_spacing, '');
    if (_warning.hasMatch(text)) return null;
    if (_external.hasMatch(text) &&
        (_offer.hasMatch(text) || _sale.hasMatch(text))) {
      return '站外引流';
    }
    if (_invite.hasMatch(text) &&
        (_offer.hasMatch(text) || _sale.hasMatch(text))) {
      return '私信或主页引流';
    }
    if (_sale.hasMatch(text) && _transaction.hasMatch(text)) return '营销推广';
    return null;
  }
}
