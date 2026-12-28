import 'dart:io' show Platform;

import 'package:PiliPlus/build_config.dart';
import 'package:PiliPlus/common/constants.dart';
import 'package:PiliPlus/http/proxy.dart';
import 'package:PiliPlus/utils/github_release.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, kDebugMode;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

abstract final class Update {
  static final _checking = ValueNotifier(false);
  static ValueListenable<bool> get checking => _checking;
  static bool _manual = false;

  // 检查更新
  static Future<void> checkUpdate([bool isAuto = true]) async {
    if (!Constants.hasRepository) {
      if (!isAuto) SmartDialog.showToast('PiliPower 本地构建，尚未配置更新源');
      return;
    }
    if (kDebugMode && isAuto) return;
    if (!isAuto) _manual = true;
    if (_checking.value) return;
    _checking.value = true;
    try {
      final data = await GithubReleaseClient(
        Constants.repository,
        proxy: Pref.enableSystemProxy
            ? parseHttpProxy(Pref.systemProxyHost, Pref.systemProxyPort)
            : null,
      ).latest();
      final manual = _manual;
      if (!isNewerRelease(data.tag, BuildConfig.versionName)) {
        if (manual) {
          SmartDialog.showToast('已是最新版本');
        }
      } else {
        SmartDialog.show(
          animationType: SmartAnimationType.centerFade_otherSlide,
          builder: (context) {
            final colorScheme = ColorScheme.of(context);
            Widget downloadBtn(String text, {String? ext}) => TextButton(
              onPressed: () => onDownload(data, ext: ext),
              child: Text(text),
            );
            return AlertDialog(
              title: const Text('🎉 发现新版本 '),
              content: SizedBox(
                height: 280,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data.tag,
                        style: const TextStyle(fontSize: 20),
                      ),
                      const SizedBox(height: 8),
                      Text(data.notes),
                      if (data.assets.isNotEmpty)
                        TextButton(
                          onPressed: () =>
                              PageUtils.launchURL(data.page.toString()),
                          child: Text(
                            '查看完整更新说明',
                            style: TextStyle(color: colorScheme.primary),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                if (!manual)
                  TextButton(
                    onPressed: () {
                      SmartDialog.dismiss();
                      GStorage.setting.put(SettingBoxKey.autoUpdate, false);
                    },
                    child: Text(
                      '不再提醒',
                      style: TextStyle(color: colorScheme.outline),
                    ),
                  ),
                TextButton(
                  onPressed: SmartDialog.dismiss,
                  child: Text(
                    '取消',
                    style: TextStyle(color: colorScheme.outline),
                  ),
                ),
                if (data.assets.isEmpty)
                  downloadBtn('打开发布页')
                else if (Platform.isWindows) ...[
                  downloadBtn('zip', ext: 'zip'),
                  downloadBtn('exe', ext: 'exe'),
                ] else if (Platform.isLinux) ...[
                  downloadBtn('rpm', ext: 'rpm'),
                  downloadBtn('deb', ext: 'deb'),
                  downloadBtn('targz', ext: 'tar.gz'),
                ] else
                  downloadBtn('下载 APK'),
              ],
            );
          },
        );
      }
    } on ReleaseError catch (e) {
      if (_manual) SmartDialog.showToast(e.message);
    } catch (e) {
      if (_manual) SmartDialog.showToast('检查更新失败，请稍后重试');
      if (kDebugMode) debugPrint('failed to check update: ${e.runtimeType}');
    } finally {
      _manual = false;
      _checking.value = false;
    }
  }

  static bool isNewerRelease(String tag, String current) =>
      newerStableRelease(tag, current);

  // 下载适用于当前系统的安装包
  static Future<void> onDownload(GithubRelease data, {String? ext}) async {
    if (!Constants.hasRepository) return;
    SmartDialog.dismiss();
    try {
      if (data.assets.isNotEmpty) {
        var platform = Platform.operatingSystem;
        if (Platform.isAndroid) {
          final apk = data.androidApk();
          if (apk != null) {
            PageUtils.launchURL(apk);
            return;
          }
          platform = (await DeviceInfoPlugin().androidInfo).supportedAbis.first;
          ext = '.apk';
        }
        for (final item in data.assets.entries) {
          if (item.key.contains(platform) &&
              (ext == null || item.key.endsWith(ext))) {
            PageUtils.launchURL(item.value);
            return;
          }
        }
      }
    } catch (e) {
      if (kDebugMode) debugPrint('download error: ${e.runtimeType}');
    }
    PageUtils.launchURL(data.page.toString());
  }
}
