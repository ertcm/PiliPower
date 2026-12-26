import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/scaffold/simple_scaffold.dart';
import 'package:PiliPlus/common/widgets/view_insets_safe_area.dart';
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/pages/webdav/webdav.dart';
import 'package:PiliPlus/utils/device_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart' show DioException;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

class WebDavSettingPage extends StatefulWidget {
  const WebDavSettingPage({
    super.key,
    this.showAppBar = true,
  });

  final bool showAppBar;

  @override
  State<WebDavSettingPage> createState() => _WebDavSettingPageState();
}

class _WebDavSettingPageState extends State<WebDavSettingPage> {
  final _uriCtr = TextEditingController(text: Pref.webdavUri);
  final _usernameCtr = TextEditingController(text: Pref.webdavUsername);
  final _passwordCtr = TextEditingController(text: Pref.webdavPassword);
  final _directoryCtr = TextEditingController(text: Pref.webdavDirectory);
  bool _obscureText = true;
  bool _busy = false;

  Future<void> _run({BackupSource? source, bool save = false}) async {
    if (_busy) return;
    final address = _uriCtr.text.trim();
    final uri = Uri.tryParse(address);
    if (!(save && address.isEmpty) &&
        (uri == null ||
            !const {'http', 'https'}.contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            uri.hasFragment ||
            uri.hasQuery)) {
      SmartDialog.showToast('请填写有效的 WebDAV 地址');
      return;
    }
    final directory = _directoryCtr.text.trim();
    final username = _usernameCtr.text.trim();
    final password = _passwordCtr.text;
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    WebDav? dav;
    try {
      dav = WebDav(
        uri: address,
        username: username,
        password: password,
        directory: directory,
        platform: DeviceUtils.platformName,
      );
      if (save) {
        if (address.isNotEmpty) await dav.check();
        if (!mounted) return;
        await GStorage.setting.putAll({
          SettingBoxKey.webdavUri: address,
          SettingBoxKey.webdavUsername: username,
          SettingBoxKey.webdavPassword: password,
          SettingBoxKey.webdavDirectory: directory.isEmpty ? '/' : directory,
        });
        SmartDialog.showToast('WebDAV 配置已保存');
      } else if (source == null) {
        await dav.backup(GStorage.exportAllSettings());
        SmartDialog.showToast('已备份到 PiliPower 目录');
      } else {
        final path = dav.path(source);
        final data = await dav.read(source);
        if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
        final settings = (data['setting'] as Map).length;
        final videos = (data['video'] as Map).length;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('从 ${source.folder} 恢复设置？'),
            scrollable: true,
            content: Text(
              '$path\n\n备份包含 $settings 项设置和 $videos 项视频配置。'
              '\n\n将替换当前设置和视频配置，保留登录状态及本机 WebDAV 配置。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('恢复'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        await GStorage.importAllJsonSettings(data);
        SmartDialog.showToast('设置已恢复，请重启应用使全部设置生效');
      }
    } on DioException catch (e) {
      SmartDialog.showToast(switch (e.response?.statusCode) {
        401 || 403 => '请检查 WebDAV 用户名、应用密码及访问权限',
        404 when source != null && dav != null =>
          '未找到 ${dav.path(source)}，请检查路径和备份来源',
        404 => '未找到 WebDAV 目录，请检查地址和路径',
        429 => '请求过于频繁，请稍后再试',
        _ => '连接失败，请检查 WebDAV 地址和网络',
      });
    } on FormatException {
      SmartDialog.showToast('请检查目录路径和备份文件格式');
    } catch (_) {
      SmartDialog.showToast('操作失败，请检查备份文件和存储空间');
    } finally {
      dav?.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _uriCtr.dispose();
    _usernameCtr.dispose();
    _passwordCtr.dispose();
    _directoryCtr.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showAppBar = widget.showAppBar;
    return SimpleScaffold(
      appBar: showAppBar ? AppBar(title: const Text('WebDAV 设置')) : null,
      body: ViewInsetsSafeArea(
        child: CustomScrollView(
          slivers: [
            ViewSliverSafeArea.bottom(
              minTop: 20,
              minLeft: 20,
              minRight: 20,
              left: showAppBar,
              right: showAppBar,
              sliver: SliverList.list(
                children: [
                  TextField(
                    controller: _uriCtr,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: '地址',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _usernameCtr,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: '用户',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _passwordCtr,
                    enabled: !_busy,
                    autofillHints: const [AutofillHints.password],
                    decoration: InputDecoration(
                      labelText: '密码',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        onPressed: () =>
                            setState(() => _obscureText = !_obscureText),
                        icon: _obscureText
                            ? const Icon(Icons.visibility)
                            : const Icon(Icons.visibility_off),
                      ),
                    ),
                    obscureText: _obscureText,
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _directoryCtr,
                    enabled: !_busy,
                    decoration: const InputDecoration(
                      labelText: '路径',
                      helperText: '填写原版备份文件夹的上级路径，根目录填 /',
                      helperMaxLines: 2,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonal(
                          style: FilledButton.styleFrom(
                            shape: const RoundedRectangleBorder(
                              borderRadius: Style.mdRadius,
                            ),
                          ),
                          onPressed: _busy ? null : _run,
                          child: const Text('备份设置'),
                        ),
                      ),
                      const SizedBox(width: 20),
                      Expanded(
                        child: FilledButton.tonal(
                          style: FilledButton.styleFrom(
                            shape: const RoundedRectangleBorder(
                              borderRadius: Style.mdRadius,
                            ),
                          ),
                          onPressed: _busy
                              ? null
                              : () => _run(source: BackupSource.power),
                          child: const Text('恢复 PiliPower'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '支持从 PiliPlus 的坚果云备份路径恢复原版设置。'
                    '如果 PiliPlus 文件夹在根目录，路径填 /，无需再填 PiliPlus。'
                    '新备份只写入 PiliPower 文件夹。',
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.restore),
                    label: const Text('从 PiliPlus 恢复设置'),
                    onPressed: _busy
                        ? null
                        : () => _run(source: BackupSource.plus),
                  ),
                  if (_busy) const LinearProgressIndicator(),
                  const SizedBox(height: 96),
                ],
              ),
            ),
          ],
        ),
      ),
      fab: ViewSafeArea.bottom(
        right: showAppBar,
        minRight: kFloatingActionButtonMargin,
        minBottom: kFloatingActionButtonMargin,
        child: ViewInsetsSafeArea(
          child: FloatingActionButton(
            onPressed: _busy ? null : () => _run(save: true),
            child: const Icon(Icons.save),
          ),
        ),
      ),
    );
  }
}
