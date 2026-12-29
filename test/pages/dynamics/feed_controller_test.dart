import 'dart:async';
import 'dart:typed_data';

import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart' as pb;
import 'package:PiliPlus/grpc/reply.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/dynamics/result.dart';
import 'package:PiliPlus/pages/dynamics/feed_controller.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class _Feed extends DynamicFeedController {
  _Feed(this.fetch);
  final Future<LoadingState<DynamicsDataModel>> Function(String?) fetch;
  final requests = <String?>[];

  @override
  Future<LoadingState<DynamicsDataModel>> customGetData() {
    requests.add(offset);
    return fetch(offset);
  }

  List<String> get ids => [
    for (final item in loadingState.value.data!) item.idStr.toString(),
  ];
}

Map<String, dynamic> _post(String id, {Map<String, dynamic>? body}) => {
  'id_str': id,
  'modules': <String, dynamic>{'module_dynamic': ?body},
};

Success<DynamicsDataModel> _page(
  String? next,
  List<String> ids, {
  bool more = true,
}) => Success(
  DynamicsDataModel.fromJson({
    'has_more': more,
    'offset': next,
    'items': [for (final id in ids) _post(id)],
  }),
);

void main() {
  setUpAll(() async {
    GStorage.setting = await Hive.openBox('setting', bytes: Uint8List(0));
  });
  tearDownAll(Hive.close);
  setUp(() {
    DynamicsDataModel.antiVoteDyn = false;
  });

  test(
    'empty, repeated and cyclic cursors stop without duplicating the last page',
    () async {
      for (final next in ['a', 'b', '', '-1', null]) {
        final feed = _Feed(
          (cursor) async => switch (cursor) {
            null => _page('a', ['1']),
            'a' => _page('b', ['1', '2']),
            _ => _page(next, ['2', '3']),
          },
        );
        addTearDown(feed.onClose);
        await feed.onRefresh();
        await feed.onLoadMore();
        await feed.onLoadMore();
        await feed.onLoadMore();
        expect(feed.requests, [null, 'a', 'b']);
        expect(feed.ids, ['1', '2', '3']);
        expect(feed.isEnd, isTrue);
      }
    },
  );

  test(
    'filtering a whole page advances to the next valid space or feed cursor',
    () async {
      DynamicsDataModel.antiVoteDyn = true;
      final feed = _Feed(
        (cursor) async => cursor == null
            ? Success(
                DynamicsDataModel.fromJson({
                  'has_more': 1,
                  'offset': 123,
                  'items': [
                    _post(
                      '1',
                      body: {
                        'additional': <String, dynamic>{
                          'type': 'ADDITIONAL_TYPE_VOTE',
                        },
                      },
                    ),
                  ],
                }),
              )
            : _page('x', ['2'], more: false),
      );
      addTearDown(feed.onClose);
      await feed.onRefresh();
      expect(feed.requests, [null, '123']);
      expect(feed.ids, ['2']);
      expect(feed.isEnd, isTrue);
    },
  );

  test(
    'an empty batch and a failed continuation allow explicit retries only',
    () async {
      var attempts = 0;
      final feed = _Feed((cursor) async {
        attempts++;
        if (attempts <= DynamicFeedController.pageBudget) {
          return _page('$attempts', []);
        }
        if (attempts == DynamicFeedController.pageBudget + 1) {
          throw const FormatException();
        }
        return _page('end', ['visible'], more: false);
      });
      addTearDown(feed.onClose);
      await feed.onRefresh();
      expect(feed.canContinue, isTrue);
      feed.loadMoreIfNeeded();
      expect(attempts, DynamicFeedController.pageBudget);
      await feed.onLoadMore();
      expect(feed.canContinue, isTrue);
      expect(feed.isLoading, isFalse);
      await feed.onLoadMore();
      expect(feed.requests.last, '${DynamicFeedController.pageBudget}');
      expect(feed.canContinue, isFalse);
      expect(feed.ids, ['visible']);
    },
  );

  test(
    'changing UP while loading discards the old response and cursor',
    () async {
      final pending = Completer<LoadingState<DynamicsDataModel>>();
      var first = true;
      final feed = _Feed((cursor) async {
        if (first) {
          first = false;
          return pending.future;
        }
        return _page(null, ['new']);
      });
      addTearDown(feed.onClose);
      final old = feed.onRefresh();
      await feed.onRefresh();
      pending.complete(_page('old-offset', ['old']));
      await old;
      expect(feed.ids, ['new']);
      expect(feed.offset, isNull);
    },
  );

  test(
    'vote filter detects forwarded and inline votes without hiding plain text',
    () {
      const vote = <String, dynamic>{
        'rich_text_nodes': [
          <String, dynamic>{'type': 'RICH_TEXT_NODE_TYPE_VOTE'},
        ],
      };
      final json = <String, dynamic>{
        'items': [
          _post('inline', body: {'desc': vote}),
          _post('forward')..['orig'] = _post('source', body: {'desc': vote}),
          _post(
            'plain',
            body: {
              'desc': <String, dynamic>{'text': '投票'},
            },
          ),
        ],
      };
      expect(DynamicsDataModel.fromJson(json).items, hasLength(3));
      DynamicsDataModel.antiVoteDyn = true;
      expect(DynamicsDataModel.fromJson(json).items!.single.idStr, 'plain');
      expect(
        ReplyGrpc.containsVote(
          pb.ReplyInfo(content: pb.Content(message: '投票')),
        ),
        isFalse,
      );
      expect(
        ReplyGrpc.containsVote(
          pb.ReplyInfo(content: pb.Content(message: '看这里{vote:42}')),
        ),
        isTrue,
      );
      expect(
        ReplyGrpc.containsVote(
          pb.ReplyInfo(content: pb.Content(vote: pb.Vote())),
        ),
        isTrue,
      );
      expect(
        ReplyGrpc.containsVote(
          pb.ReplyInfo(
            replyControl: pb.ReplyControl(
              voteOption: pb.ReplyControl_VoteOption(),
            ),
          ),
        ),
        isTrue,
      );
    },
  );

  test('topic row, vote presentation and content filters have independent settings', () async {
    expect(Pref.showDynTopic, isTrue);
    expect(Pref.antiVoteDyn, isFalse);
    expect(Pref.antiVoteReply, isFalse);
    expect(Pref.hideVote, isFalse);
    await GStorage.setting.putAll({
      SettingBoxKey.showDynTopic: false,
      SettingBoxKey.hideVote: true,
    });
    expect(Pref.showDynTopic, isFalse);
    expect(Pref.hideVote, isTrue);
    expect(Pref.antiVoteDyn, isFalse);
    expect(Pref.antiVoteReply, isFalse);
  });
}
