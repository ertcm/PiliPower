import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/models/common/reply/keyword_rules.dart';
import 'package:PiliPlus/utils/reply_filter/account_notice.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';

/// Only uses fields already present on the reply. Never fetches profiles.
ReplySample sampleFor(
  ReplyInfo item, {
  required int self,
  int? up,
  bool inline = false,
}) {
  final basic = item.memberV2.basic;
  final legacy = item.member;
  final uid = ReplyKeywords.uid(item);
  final control = item.replyControl;
  return ReplySample(
    uid: uid,
    name: ReplyKeywords.displayName(item),
    text: item.content.message,
    level: basic.hasLevel()
        ? basic.level.toInt()
        : legacy.hasLevel()
        ? legacy.level.toInt()
        : -1,
    likes: item.like.toInt(),
    avatar: basic.face.isEmpty ? legacy.face : basic.face,
    senior:
        item.memberV2.senior.isSeniorMember == 1 || legacy.isSeniorMember == 1,
    self: self > 0 && uid == self.toString(),
    up: up != null && up > 0 && uid == up.toString(),
    following: control.following,
    pinned: control.isUpTop || control.isAdminTop || control.isVoteTop,
    officialAccount:
        OfficialAccountNotice.matches(control.labelText, badge: true) ||
        control.cardLabels.any(
          (l) => OfficialAccountNotice.matches(l.textContent, badge: true),
        ),
    official:
        ReplyDetector.officialLabel(control.labelText) ||
        control.cardLabels.any(
          (l) => ReplyDetector.officialLabel(l.textContent),
        ),
    nested: inline || !item.root.isZero || !item.parent.isZero,
  );
}
