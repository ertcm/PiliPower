import 'package:hive_ce/hive.dart';

/// Old backups may contain settings for options no longer shipped. Keep the
/// valid entries in the user's chosen order and ignore unknown enum indices.
abstract final class StoredValues {
  static T at<T>(List<T> values, Object? index, T fallback) =>
      index is int && index >= 0 && index < values.length
      ? values[index]
      : fallback;

  static List<T> order<T>(
    List<T> values,
    Object? raw, {
    List<T>? fallback,
    bool allowEmpty = false,
  }) {
    if (raw is List) {
      if (allowEmpty && raw.isEmpty) return <T>[];
      final selected = <T>{
        for (final i in raw)
          if (i is int && i >= 0 && i < values.length) values[i],
      };
      if (selected.isNotEmpty) return selected.toList();
    }
    return List.of(fallback ?? values);
  }

  static List<T>? names<T extends Enum>(List<T> options, Object? raw) {
    if (raw is! List) return null;
    final byName = options.asNameMap();
    final selected = <T>{for (final name in raw) ?byName[name]};
    return selected.isEmpty ? null : selected.toList();
  }

  static List<double> speeds(Object? raw) {
    if (raw is List) {
      final speeds = <double>{
        for (final value in raw)
          if (value is num && value.isFinite && value > 0) value.toDouble(),
      };
      if (speeds.isNotEmpty) return speeds.toList();
    }
    return [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 3.0];
  }

  static List<double> spring(Object? raw) {
    if (raw is List &&
        raw.length == 3 &&
        raw.every((value) => value is num && value.isFinite && value > 0)) {
      return raw.cast<num>().map((value) => value.toDouble()).toList();
    }
    return [1.0, 438.64908449286037, 41.88790204786391];
  }
}

/// The default supplied by the getter also describes the expected scalar
/// type. Reading an old value should not throw during the first frame.
extension type PreferenceBox(Box<dynamic> _box) {
  dynamic get(String key, {Object? defaultValue}) {
    final value = _box.get(key);
    if (value == null) return defaultValue;
    if (defaultValue is double) {
      return value is num && value.isFinite ? value.toDouble() : defaultValue;
    }
    if (defaultValue is int && value is! int ||
        defaultValue is bool && value is! bool ||
        defaultValue is String && value is! String ||
        defaultValue is List && value is! List) {
      return defaultValue;
    }
    return value;
  }

  T? read<T>(String key) {
    final value = _box.get(key);
    return value is T ? value : null;
  }

  T option<T>(String key, List<T> values, T fallback) =>
      StoredValues.at(values, _box.get(key), fallback);

  Future<void> put(String key, dynamic value) => _box.put(key, value);
  Future<void> delete(String key) => _box.delete(key);
}
