import 'dart:ui' show Color;

import 'package:PiliPlus/grpc/bilibili/community/service/dm/v1.pb.dart';
import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/pages/danmaku/sent_echoes.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:fixnum/fixnum.dart' show Int64;
import 'package:flutter_test/flutter_test.dart';

const _dmid = 1234567890123456789;

void main() {
  late SentEchoes echoes;
  setUp(() => echoes = SentEchoes());

  DanmakuContentItem<DanmakuExtra> post({
    int? id = _dmid,
    bool self = true,
    bool colorful = false,
    DanmakuItemType type = DanmakuItemType.top,
  }) {
    final item = DanmakuContentItem<DanmakuExtra>(
      'test',
      color: const Color(0xff012345),
      type: type,
      isColorful: colorful,
      selfSend: self,
      extra: id == null ? null : VideoDanmaku(id: id, mid: 'self'),
    );
    echoes.record(cid: 8, owner: 3, progress: 1399, revision: 9, item: item);
    return item;
  }

  List<DanmakuElem> read({
    int cid = 8,
    int owner = 3,
    int revision = 10,
    int progress = 1300,
    List<DanmakuElem>? remote,
  }) => echoes.at(
    cid: cid,
    owner: owner,
    revision: revision,
    progress: progress,
    remote: remote,
  );

  test('only self posts with a confirmed positive dmid enter the replay', () {
    post(id: null);
    post(id: 0);
    post(id: -1);
    post(self: false);
    expect(read(), isEmpty);
  });

  test('seek fills a missing bucket once and preserves posted style', () {
    post().color = const Color(0xffffffff);
    expect(read(revision: 9), isEmpty);
    expect(read(progress: 1200), isEmpty);
    final replay = read().single;
    expect(replay.id.toInt(), _dmid);
    expect(replay.content, 'test');
    expect(replay.isSelf, isTrue);
    expect(replay.mode, 5);
    expect(replay.color, 0x012345);
    expect(replay.progress, 1399);
    expect(read(), isEmpty);
    expect(read(revision: 11), hasLength(1));
  });

  test('equal text from different posts remains distinct', () {
    post();
    post(id: 14, type: DanmakuItemType.bottom, colorful: true);
    final rows = read(remote: []);
    expect(rows, hasLength(2));
    expect(rows.last.mode, 4);
    expect(rows.last.colorful, DmColorfulType.VipGradualColor);
  });

  test('prefer server attributes, deduplicate by ID, leave cache intact', () {
    post();
    final server = DanmakuElem(
      idStr: _dmid.toString(),
      progress: 1301,
      content: 'server',
      color: 0xff0000,
    );
    final other = DanmakuElem(id: Int64(17), content: 'test');
    final remote = [other, server, server, other];
    expect(read(revision: 9, remote: remote), [other, other]);
    final rows = read(remote: remote);
    expect(rows, hasLength(3));
    expect(rows[1].id.toInt(), _dmid);
    expect(rows[1].isSelf, isTrue);
    expect(rows[1].color, 0xff0000);
    expect(rows[1].content, 'server');
    expect(server.isSelf, isFalse);
    expect(server.hasId(), isFalse);
    expect(remote, hasLength(4));
    expect(read(remote: remote), [other, other]);
  });

  test(
    'late server copy does not duplicate a local echo in another bucket',
    () {
      post();
      expect(read(), hasLength(1));
      final shifted = DanmakuElem(
        id: Int64(_dmid),
        progress: 1490,
        content: 'shifted',
        isSelf: true,
      );
      expect(read(progress: 1400, remote: [shifted]), isEmpty);
      expect(read(revision: 11), isEmpty);
      expect(read(revision: 11, progress: 1400).single.content, 'shifted');
    },
  );

  test('recall suppresses stale segments and duplicate confirmations', () {
    post();
    echoes.recall(cid: 8, owner: 3, id: _dmid);
    post();
    expect(read(), isEmpty);
    final cached = DanmakuElem(id: Int64(_dmid), content: 'test');
    expect(read(remote: [cached]), isEmpty);
    // A server row from a previous session has no local echo.
    echoes.recall(cid: 8, owner: 3, id: 17);
    expect(read(remote: [DanmakuElem(id: Int64(17))]), isEmpty);
  });

  test('account, video and player transitions drop local state', () {
    post();
    expect(read(owner: 4), isEmpty);
    expect(read(), isEmpty);
    post();
    expect(read(cid: 9), isEmpty);
    expect(read(), isEmpty);
    post();
    echoes.clear();
    expect(read(), isEmpty);
  });

  test('the session keeps only the newest confirmed posts', () {
    for (var i = 1; i <= SentEchoes.capacity + 1; i++) {
      post(id: i);
    }
    final rows = read();
    expect(rows, hasLength(SentEchoes.capacity));
    expect(rows.first.id.toInt(), 2);
  });
}
