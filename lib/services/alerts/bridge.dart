import 'dart:io' show Platform;

import 'package:flutter/services.dart';

abstract final class AlertBridge {
  static const _channel = MethodChannel('pilipower/alerts');

  static Future<Map<String, dynamic>> status([
    String method = 'state',
    Map<String, dynamic>? settings,
  ]) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      method,
      settings,
    );
    if (map == null) throw StateError('系统通知不可用');
    return map;
  }

  static Future<bool> test(bool recommend) async =>
      await _channel.invokeMethod<bool>(
        'test',
        recommend ? 'recommend' : 'follow',
      ) ??
      false;

  static Future<void> openSettings([String? channel]) =>
      _channel.invokeMethod<void>('settings', channel);

  static Future<void> identityChanged() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('invalidate');
    } catch (_) {
      // Invalidating alerts must not prevent logout. A cold job also compares
      // its byte snapshot with the current account file before posting.
    }
  }
}
