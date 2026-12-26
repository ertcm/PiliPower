import 'dart:convert';

import 'package:PiliPlus/common/constants.dart';
import 'package:dio/dio.dart';
import 'package:webdav_client/webdav_client.dart' as webdav;

enum BackupSource {
  power(Constants.appName),
  plus(Constants.upstreamName);

  const BackupSource(this.folder);
  final String folder;
}

class WebDav {
  WebDav({
    required String uri,
    required String username,
    required String password,
    required String directory,
    required this.platform,
  }) : _base = _directory(directory),
       _client = webdav.newClient(
         uri.trim(),
         user: username.trim(),
         password: password,
       ) {
    _client
      ..setHeaders({'accept-charset': 'utf-8'})
      ..setConnectTimeout(12000)
      ..setReceiveTimeout(12000)
      ..setSendTimeout(12000);
    // Keep the WebDAV client's Basic/Digest handshake. Prevent its manual
    // redirect retry from forwarding credentials to another destination.
    _client.c.options
      ..followRedirects = false
      ..validateStatus = (s) => s != null && (s < 300 || s >= 400);
  }

  final String _base;
  final String platform;
  final webdav.Client _client;

  static String _directory(String directory) {
    final parts = directory
        .trim()
        .split('/')
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.any((p) => p == '.' || p == '..')) {
      throw const FormatException('路径无效');
    }
    return parts.isEmpty ? '' : '/${parts.join('/')}';
  }

  String path(BackupSource source) =>
      '$_base/${source.folder}/${source.folder.toLowerCase()}_settings_$platform.json';

  // Never create a collection on connect or restore. Some accounts have
  // read-only access to the original PiliPlus directory.
  Future<void> check() async {
    await _client.c.wdPropfind(
      _client,
      '$_base/',
      false,
      '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>',
    );
  }

  Future<void> backup(String data) async {
    // Only the fork's folder is writable. The client's write creates parents.
    await _client.write(path(BackupSource.power), utf8.encode(data));
  }

  Future<Map<String, dynamic>> read(BackupSource source) async {
    // A GET is sufficient. webdav_client.read also requires OPTIONS=200
    // on the file, which fails with some read-only providers.
    final response = await _client.c.req<List<int>>(
      _client,
      'GET',
      path(source),
      optionsHandler: (options) => options.responseType = ResponseType.bytes,
    );
    if (response.statusCode != 200 || response.data == null) {
      throw DioException.badResponse(
        statusCode: response.statusCode ?? 0,
        requestOptions: response.requestOptions,
        response: response,
      );
    }
    final data = jsonDecode(utf8.decode(response.data!));
    if (data is! Map<String, dynamic> ||
        data['setting'] is! Map ||
        data['video'] is! Map) {
      throw const FormatException('缺少设置或视频配置');
    }
    return data;
  }

  void close() => _client.c.close(force: true);
}
