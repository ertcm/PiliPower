import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/utils/reply_filter/local_model.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/resources.dart';
import 'package:PiliPlus/utils/reply_filter/shared_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class _Transport extends PublicTransfer {
  _Transport({super.wifiProbe = _connected});
  static Future<bool> _connected() => Future.value(true);
  final calls = <Uri>[];
  final policies = <bool>[];
  final deadlines = <Duration>[];
  late Future<Uint8List> Function() fetchNext;
  @override
  Future<Uint8List> fetch(
    Uri url, {
    required int limit,
    bool wifiOnly = false,
    void Function(int loaded)? progress,
    Duration timeout = const Duration(seconds: 20),
  }) {
    calls.add(url);
    policies.add(wifiOnly);
    deadlines.add(timeout);
    return fetchNext();
  }
}

void main() {
  late Directory root;
  late _Transport transport;
  late ReplyLocalModel model;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('reply-download');
    transport = _Transport();
    model = ReplyLocalModel(
      directory: root.path,
      supported: true,
      createTransfer: () => transport,
    );
  });
  tearDown(() async {
    await Hive.close();
    await root.delete(recursive: true);
  });

  test('exactly one mirror fallback, errors do not reveal URLs or exception payloads', () async {
    transport.fetchNext = () async =>
        throw const SocketException('secret canary');
    await model.download(wifiOnly: true);
    expect(transport.calls.map((u) => u.toString()), [
      ReplyResources.modelUrl,
      ReplyResources.mirrorUrl,
    ]);
    expect(transport.policies, [true, true]);
    expect(transport.deadlines.first, greaterThan(const Duration(minutes: 2)));
    expect(model.error, contains('GitHub'));
    expect(model.error, contains('jsDelivr'));
    expect(model.error, isNot(contains('secret')));
    expect(model.error, isNot(contains('https')));
    expect(model.busy, isFalse);
    expect(model.progress, isNull);
  });
  test(
    'mirror can be chosen explicitly without automatic third-party fallback',
    () async {
      transport.fetchNext = () async => Uint8List.fromList([0, 1, 2, 3]);
      await model.download(wifiOnly: false, mirror: true, fallback: false);
      expect(transport.calls.single.toString(), ReplyResources.mirrorUrl);
      expect(transport.policies, [false]);
      expect(model.error, contains('校验失败'));
      expect(model.installed, isFalse);
    },
  );
  test(
    'delayed mobility notification blocks the mirror after a socket failure',
    () async {
      final elapsed = Stopwatch()..start();
      transport = _Transport(
        wifiProbe: () => Future.value(elapsed.elapsedMilliseconds < 300),
      )..fetchNext = () => Future.error(const SocketException('lost route'));
      await model.download(wifiOnly: true);
      expect(transport.calls, hasLength(1));
      expect(transport.wifiLost, isTrue);
      expect(model.error, contains('Wi-Fi'));
    },
  );

  test(
    'cancel before checking the mirror stays a manual cancellation',
    () async {
      final waiting = Completer<void>();
      model.addListener(() {
        if (!waiting.isCompleted && model.status?.contains('复查') == true) {
          waiting.complete();
        }
      });
      transport.fetchNext = () =>
          Future.error(const SocketException('lost route'));
      final request = model.download(wifiOnly: true);
      await waiting.future;
      model.cancel();
      await request;
      expect(transport.calls, hasLength(1));
      expect(model.error, contains('已取消'));
      expect(transport.wifiLost, isFalse);
    },
  );

  test('user cancellation stops all further download attempts', () async {
    final c = Completer<Uint8List>();
    final started = Completer<void>();
    transport.fetchNext = () {
      started.complete();
      return c.future;
    };
    final result = model.download(wifiOnly: false);
    await started.future;
    expect(model.canCancel, isTrue);
    model.cancel();
    c.completeError(TimeoutException('cancelled'));
    await result;
    expect(model.error, contains('已取消'));
    expect(transport.calls, hasLength(1));
    expect(model.canCancel, isFalse);
  });
  test('wifi loss does not retry over a metered connection', () async {
    transport.fetchNext = () {
      transport
        ..wifiLost = true
        ..cancel();
      return Future.error(const SocketException('disconnected'));
    };
    await model.download(wifiOnly: true);
    expect(transport.calls, hasLength(1));
    expect(model.error, contains('Wi-Fi'));
  });
  test(
    'turning off shared lists in the same frame cancels a scheduled update',
    () async {
      Hive.init(root.path);
      final cache = await Hive.openBox('cache');
      final list = SharedReplyList(cache, createTransfer: () => transport);
      const on = ReplyFilterOptions(
        flags: {
          .enabled: true,
          .shared: true,
          .autoSync: true,
          .wifiOnly: false,
        },
      );
      list
        ..maybeSync(on)
        ..cancel();
      await Future<void>.delayed(Duration.zero);
      expect(transport.calls, isEmpty);
      expect(list.busy, isFalse);
    },
  );

  test('a valid list is retained after errors and parse failures', () async {
    Hive.init(root.path);
    final cache = await Hive.openBox('cache');
    final list = SharedReplyList(cache, createTransfer: () => transport);
    const off = ReplyFilterOptions(flags: {.enabled: true, .shared: true});
    list.maybeSync(off);
    await Future<void>.delayed(Duration.zero);
    expect(transport.calls, isEmpty);
    transport.fetchNext = () async =>
        utf8.encode(List.generate(320, (i) => '${1000 + i}').join('\n'));
    await list.sync(wifiOnly: false);
    expect(list.count, 320);
    expect(list.contains('1000'), isTrue);
    final before = list.updated;
    expect(transport.calls.single.toString(), ReplyResources.listUrl);
    for (final text in [
      '',
      '0',
      '<html>404</html>',
      '1001\n1234',
      '22\nnot-a-uid',
    ]) {
      transport.fetchNext = () async => utf8.encode(text);
      await list.sync(wifiOnly: false);
      expect(list.count, 320);
      expect(list.updated, before);
      expect(list.error, isNotNull);
    }
    final restored = SharedReplyList(cache)..load();
    expect(restored.count, 320);
    expect(restored.contains('1000'), isTrue);
    await list.clear();
    expect(list.count, 0);
    expect((SharedReplyList(cache)..load()).count, 0);
  });
}
