import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/utils/settings_import.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/stored_values.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

enum _Choice { first, second, third }

/// A real Hive box with one simulated write failure or a blocked write. All
/// reads, snapshots, writes and rollback operations still go through Hive.
class _ControlledBox implements Box<dynamic> {
  _ControlledBox(this.inner);
  final Box<dynamic> inner;
  bool failNext = false;
  Completer<void>? gate;

  @override
  String get name => inner.name;
  @override
  Iterable<dynamic> get keys => inner.keys;
  @override
  Map<dynamic, dynamic> toMap() => inner.toMap();
  @override
  Future<void> deleteAll(Iterable<dynamic> keys) => inner.deleteAll(keys);
  @override
  Future<void> putAll(Map<dynamic, dynamic> entries) async {
    if (failNext) {
      failNext = false;
      throw const FileSystemException('disk full');
    }
    if (gate != null) await gate!.future;
    await inner.putAll(entries);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('settings backup', () {
    late Directory dir;
    late Box<dynamic> settings;
    late _ControlledBox video;
    const data = {
      'setting': {'theme': 2, 'new': true},
      'video': {'speed': 1.5},
    };

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('power_settings_');
      settings = await Hive.openBox('setting', path: dir.path);
      video = _ControlledBox(await Hive.openBox('video', path: dir.path));
      await settings.putAll({'theme': 0, 'keep': true});
      await video.inner.putAll({'speed': 1.25, 'onlyOld': true});
    });

    tearDown(() async {
      await settings.close();
      await video.inner.close();
      await dir.delete(recursive: true);
    });

    void original() {
      expect(settings.toMap(), {'theme': 0, 'keep': true});
      expect(video.toMap(), {'speed': 1.25, 'onlyOld': true});
    }

    test('invalid or missing second box leaves the first untouched', () async {
      for (final invalid in [
        null,
        7,
        [],
        {'x' * 256: 1},
      ]) {
        await expectLater(
          SettingsImport.restore(
            data: {
              'setting': {'ok': true},
              'video': invalid,
            },
            setting: settings,
            video: video,
          ),
          throwsFormatException,
        );
        original();
      }
    });

    test(
      'rollback includes overwritten, removed and newly added keys',
      () async {
        video.failNext = true;
        await expectLater(
          SettingsImport.restore(data: data, setting: settings, video: video),
          throwsStateError,
        );
        original();
        await SettingsImport.restore(
          data: data,
          setting: settings,
          video: video,
        );
        expect(settings.toMap(), data['setting']);
        expect(video.toMap(), data['video']);
      },
    );

    test(
      'WebDAV settings and device identity never travel with backups',
      () async {
        const local = {
          SettingBoxKey.webdavUri: 'https://example.invalid',
          SettingBoxKey.webdavUsername: 'fixture',
          SettingBoxKey.webdavPassword: 'private',
          SettingBoxKey.webdavDirectory: '/local',
          SettingBoxKey.buvid: 'this-device',
        };
        await settings.putAll(local);
        expect(SettingsImport.portable(settings.toMap()), {
          'theme': 0,
          'keep': true,
        });
        await SettingsImport.restore(
          data: {
            ...data,
            'setting': {
              for (final key in local.keys) key: 'other-device',
              'theme': 1,
            },
          },
          setting: settings,
          video: video,
        );
        expect(settings.toMap(), {...local, 'theme': 1});
      },
    );

    test('repeated taps cannot interleave writes', () async {
      video.gate = Completer<void>();
      final pending = SettingsImport.restore(
        data: data,
        setting: settings,
        video: video,
      );
      await expectLater(
        SettingsImport.restore(data: data, setting: settings, video: video),
        throwsStateError,
      );
      video.gate!.complete();
      await pending;
      expect(settings.toMap(), data['setting']);
      expect(video.toMap(), data['video']);
    });

    test(
      'typed values tolerate old backups without modifying the box',
      () async {
        final values = PreferenceBox(settings);
        await settings.putAll({'int': true, 'double': 1, 'str': [], 'bool': 0});
        expect(values.get('int', defaultValue: 7), 7);
        expect(values.get('double', defaultValue: 0.5), isA<double>());
        expect(values.get('str', defaultValue: 'backup'), 'backup');
        expect(values.get('bool', defaultValue: true), isTrue);
        expect(values.read<int>('str'), isNull);
        expect(settings.get('int'), isTrue);
      },
    );
  });

  test('ignore removed, negative and duplicate tabs without losing order', () {
    const values = _Choice.values;
    expect(StoredValues.order(values, [2, -1, 2, 4, '0', 0]), [
      _Choice.third,
      _Choice.first,
    ]);
    expect(StoredValues.order(values, []), values);
    expect(StoredValues.order(values, [], allowEmpty: true), isEmpty);
    expect(StoredValues.order(values, '0'), values);
    expect(StoredValues.at(values, 10, _Choice.second), _Choice.second);
    expect(StoredValues.at(values, 0, _Choice.second), _Choice.first);
    expect(
      StoredValues.names(values, ['third', 'removed', null, 'third', 'first']),
      [_Choice.third, _Choice.first],
    );
    expect(StoredValues.names(values, ['removed']), isNull);
  });

  test('malformed playback speeds and spring data fall back safely', () {
    expect(StoredValues.speeds([1, 2.5, 0, 1, double.nan, '3', -1]), [
      1.0,
      2.5,
    ]);
    expect(StoredValues.speeds([]), contains(1.0));
    expect(StoredValues.spring([1, 100, 20]), [1.0, 100.0, 20.0]);
    expect(StoredValues.spring([0, 1, 2]), StoredValues.spring(null));
    expect(StoredValues.spring([1]), StoredValues.spring(null));
  });
}
