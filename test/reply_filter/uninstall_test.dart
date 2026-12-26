import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/utils/reply_filter/local_model.dart';
import 'package:PiliPlus/utils/reply_filter/resources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late File zip;
  late ReplyLocalModel model;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('reply-uninstall');
    final folder = await Directory('${root.path}/reply_filter').create();
    zip = File('${folder.path}/v4.zip');
    final out = await zip.open(mode: FileMode.write);
    await out.truncate(ReplyResources.modelSize);
    await out.close();
    model = ReplyLocalModel(directory: root.path, supported: true);
    await model.prepare();
    expect(model.available, isTrue);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(ReplyLocalModel.channel, null);
    model.dispose();
    await root.delete(recursive: true);
  });

  test(
    'uninstall invalidates pending and new scores and survives a cold start',
    () async {
      final done = Completer<List<double>>();
      final nativeRemove = Completer<void>();
      final entered = Completer<void>();
      final calls = <String>[];
      final ownFile = File('${root.path}/my-archive.zip');
      await ownFile.writeAsString('user original');
      final sibling = File('${zip.parent.path}/other.data');
      await sibling.writeAsString('unrelated');
      messenger.setMockMethodCallHandler(ReplyLocalModel.channel, (call) async {
        calls.add(call.method);
        if (call.method == 'score') return done.future;
        if (call.method != 'remove') throw StateError('unexpected native call');
        entered.complete();
        await nativeRemove.future;
        await zip.delete();
        return true;
      });
      final pending = model.predict(['text']);
      final removing = model.remove();
      await entered.future;
      expect(model.busy, isTrue);
      expect(model.available, isFalse);
      expect(await model.predict(['later']), isNull);
      await model.remove();
      await model.check();
      done.complete([.97]);
      expect(await pending, isNull);
      nativeRemove.complete();
      await removing;
      expect(calls, ['score', 'remove']);
      expect(model.busy, isFalse);
      expect(model.error, isNull);
      expect(model.installed, isFalse);
      expect(model.verified, isFalse);
      expect(await ownFile.readAsString(), 'user original');
      expect(await sibling.readAsString(), 'unrelated');
      final fresh = ReplyLocalModel(directory: root.path, supported: true);
      await fresh.prepare();
      expect(fresh.installed, isFalse);
      expect(await fresh.predict(['text']), isNull);
      fresh.dispose();
    },
  );

  for (final error in ['native', 'file remains', 'channel']) {
    test('uninstall failure preserves an installed model ($error)', () async {
      messenger.setMockMethodCallHandler(ReplyLocalModel.channel, (call) async {
        if (call.method == 'score') return [.5];
        if (error == 'channel') throw PlatformException(code: 'failed');
        return error == 'file remains';
      });
      expect(await model.predict(['test']), [.5]);
      expect(model.verified, isTrue);
      await model.remove();
      expect(model.busy, isFalse);
      expect(model.error, contains('卸载失败'));
      expect(model.installed && model.verified && model.available, isTrue);
      expect(await model.predict(['test']), [.5]);
    });
  }

  test(
    'a corrupt pack can be removed without a successful inference',
    () async {
      await zip.writeAsString('incomplete');
      final fresh = ReplyLocalModel(directory: root.path, supported: true);
      await fresh.prepare();
      expect(fresh.installed, isTrue);
      expect(fresh.available, isFalse);
      messenger.setMockMethodCallHandler(ReplyLocalModel.channel, (call) async {
        expect(call.method, 'remove');
        await zip.delete();
        return true;
      });
      await fresh.remove();
      expect(fresh.error, isNull);
      expect(fresh.installed, isFalse);
      expect(zip.existsSync(), isFalse);
      fresh.dispose();
    },
  );
}
