import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/utils/reply_filter/controller.dart';
import 'package:PiliPlus/utils/reply_filter/detector.dart';
import 'package:PiliPlus/utils/reply_filter/history.dart';
import 'package:PiliPlus/utils/reply_filter/local_model.dart';
import 'package:PiliPlus/utils/reply_filter/options.dart';
import 'package:PiliPlus/utils/reply_filter/resources.dart';
import 'package:PiliPlus/utils/reply_filter/work_queue.dart';
import 'package:PiliPlus/utils/settings_import.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('options round trip, normalization and backup size limits', () {
    const o = ReplyFilterOptions(
      mode: .rules,
      action: .hide,
      threshold: 80,
      names: ['小蓝鱼'],
      words: ['口头禅'],
      ai: {'123', '456'},
      human: {'456'},
      ignored: {'777'},
      avatars: {'0123456789abcdef'},
      flags: {.enabled: true, .protectUp: false},
    );
    final restored = ReplyFilterOptions.decode(o.encode());
    expect(restored.mode, DetectionMode.rules);
    expect(restored.enabled, isTrue);
    expect(restored.threshold, 80);
    expect(restored.markOf('456'), LocalMark.human);
    expect(restored.ai, {'123'});
    expect(restored.has(.protectUp), isFalse);
    expect(restored.names, ['小蓝鱼']);
    expect(restored.words, ['口头禅']);
    expect(restored.ignored, {'777'});
    expect(restored.avatars, {'0123456789abcdef'});
    for (final raw in [
      null,
      1,
      '[3]',
      '{',
      '{}',
      '{"schema":2}',
      'x' * 600000,
    ]) {
      expect(ReplyFilterOptions.decode(raw).enabled, isFalse);
    }
    final recovered = ReplyFilterOptions.decode(
      '{"schema":1,"threshold":999,"mode":"remote","flags":{"enabled":"yes"},"ai":["0","1e3","22",null]}',
    );
    expect(recovered.enabled, isFalse);
    expect(recovered.threshold, 95);
    expect(recovered.mode, DetectionMode.hybrid);
    expect(recovered.ai, {'22'});
    expect(ReplyFilterOptions.split('Alpha，alpha,abc\nabc\n  '), [
      'Alpha',
      'abc',
    ]);
  });

  test('published list is strict decimal text, rejects HTML and partial invalid data', () {
    expect(ReplyResources.parseList(utf8.encode('1\r\n22\n22\n')), {'1', '22'});
    for (final v in [
      '',
      '0',
      '010',
      '-3',
      '2\n\nnotanumber',
      '<html>',
      '9223372036854775808',
    ]) {
      expect(
        () => ReplyResources.parseList(utf8.encode(v)),
        throwsFormatException,
        reason: v,
      );
    }
    expect(() => ReplyResources.parseList([0xff]), throwsFormatException);
  });

  test(
    'bad model cannot replace a working file or invoke native installation',
    () async {
      final root = await Directory.systemTemp.createTemp('reply-model-test');
      addTearDown(() => root.delete(recursive: true));
      final dir = await Directory('${root.path}/reply_filter').create();
      final active = File('${dir.path}/v4.zip');
      await active.writeAsString('keep');
      final model = ReplyLocalModel(directory: root.path, supported: true);
      await model.installBytes(Uint8List(ReplyResources.modelSize));
      expect(await active.readAsString(), 'keep');
      expect(model.error, contains('校验失败'));
      expect(model.available, isFalse);
      expect(model.busy, isFalse);
      expect(await ReplyResources.verify(Uint8List(22)), isFalse);
    },
  );

  test('memory TTL does not extend on replay or weak observation', () {
    final m = ReplyMemory();
    const yesterday = 100000;
    const today = yesterday + 86400000;
    expect(m.learn('33', 'a', yesterday), isTrue);
    expect(m.learn('33', 'a', today), isFalse);
    final restored = ReplyMemory(m.encode());
    expect(restored.known('33', 'a', today, 2), isFalse);
    expect(restored.known('33', 'b', today, 1), isFalse);
    expect(restored.known('33', 'b', today, 2), isTrue);
    const opts = ReplyFilterOptions(flags: {.enabled: true});
    final hit = ReplyDetector.evaluate(
      const ReplySample(text: '普通留言', uid: '33'),
      opts,
      remembered: true,
    );
    expect(hit.action, FilterAction.mark);
    expect(hit.learn, isFalse);
    restored.expire(today, 1);
    expect(restored.length, 0);
    expect(ReplyMemory('{').length, 0);
    for (var i = 1; i <= 700; i++) {
      m.learn('$i', 'a', today);
    }
    expect(m.length, ReplyMemory.limit);
  });

  test('dedupe, batch, prune invisible and reset in-flight work', () async {
    final calls = <List<String>>[];
    final first = Completer<List<int>>();
    final queue = ReplyWorkQueue<String, int>(
      (keys) async {
        calls.add(keys);
        if (calls.length == 1) return first.future;
        return [for (final key in keys) key.length];
      },
      delay: Duration.zero,
      batch: 2,
    );
    var visible = true;
    final a = queue.request('a', () => visible);
    final again = queue.request('a', () => true);
    final b = queue.request('b', () => true);
    final expired = queue.request('discard', () => visible);
    visible = false;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(calls, [
      ['a', 'b'],
    ]);
    expect(await expired, isNull);
    first.complete([1, 2]);
    expect(await Future.wait([a, again, b]), [1, 1, 2]);
    expect(await queue.request('a', () => true), 1);
    expect(calls.length, 1);
    queue.reset();
    expect(queue.cached('a'), isNull);
    final pending = queue.request('another', () => true);
    queue.reset();
    expect(await pending, isNull);
  });

  test('late work cannot replace results for new settings', () async {
    final first = Completer<List<int>>();
    final started = Completer<void>();
    var calls = 0;
    final queue = ReplyWorkQueue<String, int>((keys) async {
      if (++calls == 1) {
        started.complete();
        return first.future;
      }
      return [2];
    }, delay: Duration.zero);
    final old = queue.request('xxx', () => true);
    await started.future;
    queue.reset();
    final next = queue.request('xxx', () => true);
    first.complete([1]);
    expect(await old, isNull);
    expect(await next, 2);
    expect(queue.cached('xxx'), 2);
  });

  test('queue failures fail open and processing recovers', () async {
    var count = 0;
    final q = ReplyWorkQueue<String, double>((keys) async {
      if (++count == 1) throw const FormatException();
      if (count == 2) return [];
      return [.92];
    }, delay: Duration.zero);
    expect(await q.request('a', () => true), isNull);
    expect(await q.request('a', () => true), isNull);
    expect(await q.request('a', () => true), .92);
    expect(await q.request('a', () => false), isNull);
  });

  test(
    'forgetting individual entries and clearing memory survive rebuilds',
    () {
      final m = ReplyMemory()
        ..learn('17', 'old', 1000)
        ..learn('32', 'second', 2000);
      expect(m.recent.first, ('32', 2000));
      m.forget('17');
      expect(m.learn('17', 'old', 3000), isFalse);
      expect(m.known('32', 'new', 3000, 1), isTrue);
      expect(m.learn('17', 'fresh', 3000), isTrue);
      m.clear();
      expect(m.learn('17', 'fresh', 4000), isFalse);
      expect(m.encode(), '[]');
    },
  );

  test('long replies use a worker and stale reviews are discarded', () async {
    final temp = await Directory.systemTemp.createTemp('reply-review');
    Hive.init(temp.path);
    final filters = ReplyFilters(
      await Hive.openBox('setting'),
      await Hive.openBox('cache'),
    );
    addTearDown(() async {
      filters.dispose();
      await Hive.close();
      await temp.delete(recursive: true);
    });
    final sample = ReplySample(
      text: '主人，本鲸向主人汇报。${'今天是晴天。' * 120}',
      name: '大肥鱼',
      uid: '18',
    );
    expect(filters.options.enabled, isFalse);
    expect((await filters.preview(sample)).action, FilterAction.fold);
    expect(filters.options.enabled, isFalse);
    expect(filters.memory.length, 0);
    expect(filters.stats.total, 0);
    await filters.save(
      filters.options.copyWith(mode: .rules).withFlag(.enabled, true),
    );
    final provisional = filters.immediate(sample, '1');
    expect(provisional.deferred, isTrue);
    final result = await filters.review(sample, '1', provisional, () => true);
    expect(result?.action, FilterAction.fold);
    expect(
      result?.score,
      ReplyDetector.evaluate(sample, filters.options).score,
    );
    expect(filters.memory.length, 1);
    await filters.forget('18');
    await filters.review(sample, '1', provisional, () => true);
    expect(filters.memory.length, 0);
    final old = filters.review(sample, '2', provisional, () => true);
    await filters.mark('18', .human);
    expect(await old, isNull);
    expect(filters.immediate(sample, '2').source, FilterSource.protected);
    expect(filters.immediate(sample, '2').deferred, isFalse);
    await filters.mark('18', .ai);
    expect(filters.immediate(sample, '2').source, FilterSource.manual);
  });

  test('settings backup restores user choices without list, model, history or cached text', () async {
    final temp = await Directory.systemTemp.createTemp('reply-hive');
    Hive.init(temp.path);
    final setting = await Hive.openBox('setting');
    final video = await Hive.openBox('video');
    final cache = await Hive.openBox('localcache');
    final filters = ReplyFilters(setting, cache);
    addTearDown(() async {
      filters.dispose();
      await Hive.close();
      await temp.delete(recursive: true);
    });
    expect(filters.options.enabled, isFalse);
    await filters.save(
      filters.options
          .copyWith(mode: .rules, action: .notice)
          .withFlag(.enabled, true),
    );
    await filters.mark('123', .human);
    final exported = SettingsImport.portable(setting.toMap());
    expect(exported.keys, [SettingBoxKey.replyAiFilter]);
    await filters.save(const ReplyFilterOptions());
    await SettingsImport.restore(
      data: {'setting': exported, 'video': {}},
      setting: setting,
      video: video,
    );
    await Future<void>.delayed(Duration.zero);
    expect(filters.options.markOf('123'), LocalMark.human);
    expect(filters.options.enabled, isTrue);
    const sample = ReplySample(text: '主人，本鲸给你汇报', name: '大肥鱼', uid: '98');
    final v = filters.immediate(sample, 'r1');
    expect(v.action, FilterAction.notice);
    await filters.review(sample, 'r1', v, () => true);
    await filters.review(sample, 'r1', v, () => true);
    expect(filters.stats.total, 1);
    expect(filters.stats.hits, 1);
    expect(filters.memory.length, 1);
    expect(await filters.review(sample, 'r2', v, () => false), isNull);
    await filters.mark('98', .human);
    expect(filters.memory.length, 0);
    expect(filters.immediate(sample, 'r1').hit, isFalse);
    expect(jsonEncode(exported), isNot(contains(sample.text)));
    await filters.clearMemory();
    filters.stats.clear();
    expect(filters.stats.total, 0);
  });
}
