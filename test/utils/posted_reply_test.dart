import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/models/user/info.dart';
import 'package:PiliPlus/utils/request_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final profile = UserInfoData(
    mid: 88,
    uname: '缓存昵称',
    face: 'https://example.org/cached.jpg',
    levelInfo: LevelInfo(currentLevel: 4),
  );
  const response = {
    'rpid': 12345,
    'root': 999,
    'parent': 1000,
    'mid': 88,
    'content': {
      'message': '收到[笑]',
      'members': [],
      'emote': {
        '[笑]': {
          'url': 'https://example.org/smile.png',
          'meta': {'size': 2},
        },
      },
    },
  };

  test(
    'fresh nested reply has the same author in preview, header and cache',
    () {
      final posted = RequestUtils.replyCast({
        ...response,
        'member': {
          'mid': '88',
          'uname': '新昵称',
          'avatar': 'https://example.org/new.jpg',
          'level_info': {'current_level': 6},
          'vip': {'vipType': 2, 'vipStatus': 1},
          'official_verify': {'type': -1},
          'is_senior_member': 1,
        },
      }, profile: profile);
      for (final row in [
        posted,
        ReplyInfo.fromBuffer(posted.writeToBuffer()),
      ]) {
        expect(row.id.toInt(), 12345);
        expect(row.parent.toInt(), 1000);
        expect(row.root.toInt(), 999);
        expect(row.member.name, '新昵称');
        final author = row.memberV2;
        expect(author.basic.name, row.member.name);
        expect(author.basic.mid.toInt(), 88);
        expect(author.basic.face, 'https://example.org/new.jpg');
        expect(author.basic.level.toInt(), 6);
        expect(author.vip.status.toInt(), 1);
        expect(author.vip.type.toInt(), 2);
        expect(author.official.verifyType.toInt(), -1);
        expect(author.senior.isSeniorMember, 1);
        expect(row.content.emotes['[笑]']?.size.toInt(), 2);
      }
    },
  );

  test('sparse posted replies may only use the matching local profile', () {
    final row = RequestUtils.replyCast(response, profile: profile);
    expect(row.memberV2.basic.name, profile.uname);
    expect(row.memberV2.basic.face, profile.face);
    expect(row.memberV2.basic.level.toInt(), 4);
    for (final other in [
      {...response, 'mid': 22},
      {...response, 'mid': null},
      {
        ...response,
        'member': {'mid': '22'},
      },
    ]) {
      final basic = RequestUtils.replyCast(
        other,
        profile: profile,
      ).memberV2.basic;
      expect(basic.face, isEmpty);
      expect(basic.name, isEmpty);
      expect(basic.hasLevel(), isFalse);
    }
  });

  test('preserve supplied modern data and a genuine zero level', () {
    final row = RequestUtils.replyCast({
      ...response,
      'root': 0,
      'parent': 0,
      'member': {
        'uname': '旧昵称',
        'level_info': {'current_level': 0},
      },
      'memberV2': {
        'basic': {'name': '新昵称'},
      },
    }, profile: profile);
    expect(row.memberV2.basic.name, '新昵称');
    expect(row.memberV2.basic.face, profile.face);
    expect(row.memberV2.basic.hasLevel(), isTrue);
    expect(row.memberV2.basic.level.toInt(), 0);
  });
}
