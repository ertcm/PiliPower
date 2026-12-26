import 'dart:convert';

import 'package:PiliPlus/utils/storage_key.dart';
import 'package:hive_ce/hive.dart';

/// Replaces the two settings boxes as one operation. A malformed document
/// must be rejected before either box is changed. Existing keys are kept
/// until both replacement sets have been written.
abstract final class SettingsImport {
  static bool _busy = false;

  // A settings transfer never carries credentials for the server receiving
  // the backup. Nor should an older backup change the destination on restore.
  static const _localOnly = {
    SettingBoxKey.webdavUri,
    SettingBoxKey.webdavDirectory,
    SettingBoxKey.webdavUsername,
    SettingBoxKey.webdavPassword,
    SettingBoxKey.buvid,
  };

  static Map<String, dynamic> portable(Map values) =>
      _read(values)..removeWhere((key, _) => _localOnly.contains(key));

  static Future<void> restore({
    required Map<String, dynamic> data,
    required Box<dynamic> setting,
    required Box<dynamic> video,
  }) async {
    if (_busy) throw StateError('另一份设置正在导入');
    final portableSettings = _read(data[setting.name])
      ..removeWhere((key, _) => _localOnly.contains(key));
    final next = {
      setting: {
        ...portableSettings,
        for (final key in _localOnly)
          if (setting.containsKey(key)) key: setting.get(key),
      },
      video: _read(data[video.name]),
    };
    final previous = {for (final box in next.keys) box: box.toMap()};
    _busy = true;
    try {
      for (final entry in next.entries) {
        await entry.key.putAll(entry.value);
      }
      for (final entry in next.entries) {
        await _removeOtherKeys(entry.key, entry.value);
      }
    } catch (_) {
      var rollbackFailed = false;
      for (final entry in previous.entries) {
        try {
          await entry.key.putAll(entry.value);
          await _removeOtherKeys(entry.key, entry.value);
        } catch (_) {
          rollbackFailed = true;
        }
      }
      if (rollbackFailed) {
        throw StateError('无法完整恢复原设置，请检查存储空间后重新导入备份');
      }
      throw StateError('设置写入失败，已恢复原设置');
    } finally {
      _busy = false;
    }
  }

  static Map<String, dynamic> _read(Object? input) {
    if (input is! Map) throw const FormatException('缺少设置或视频配置');
    final values = <String, dynamic>{};
    for (final entry in input.entries) {
      final key = entry.key;
      if (key is! String || key.isEmpty || utf8.encode(key).length > 255) {
        throw const FormatException('数据包含无效的设置名称');
      }
      values[key] = entry.value;
    }
    return values;
  }

  static Future<void> _removeOtherKeys(Box<dynamic> box, Map data) async {
    final removed = box.keys.where((key) => !data.containsKey(key)).toList();
    if (removed.isNotEmpty) await box.deleteAll(removed);
  }
}
