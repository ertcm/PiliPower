import 'dart:async';
import 'dart:convert';
import 'dart:io';

final _stable = RegExp(r'^v?(\d{1,9})\.(\d{1,9})\.(\d{1,9})$');

bool newerStableRelease(String tag, String current) {
  final next = _stable.firstMatch(tag);
  final installed = _stable.firstMatch(current);
  if (next == null || installed == null) return false;
  for (var i = 1; i <= 3; i++) {
    final diff = int.parse(next[i]!) - int.parse(installed[i]!);
    if (diff != 0) return diff > 0;
  }
  return false;
}

class GithubRelease {
  const GithubRelease(this.page, this.notes, this.assets);

  final Uri page;
  final String notes;
  final Map<String, String> assets;
  String get tag => page.pathSegments.last;

  String? androidApk() => assets['PiliPower-${tag.replaceFirst('v', '')}.apk'];
}

class ReleaseError implements Exception {
  const ReleaseError(this.message);
  final String message;
}

typedef ReleaseResponse = ({int status, String? location, String body});

/// The web redirect is independent of the anonymous GitHub REST quota.
class GithubReleaseClient {
  GithubReleaseClient(this.repository, {this.proxy});

  final String repository;
  final Uri? proxy;
  Uri get _latest => Uri.https('github.com', '/$repository/releases/latest');

  Future<GithubRelease> latest({
    Future<ReleaseResponse> Function(Uri)? request,
  }) async {
    final get = request ?? _get;
    final api = Uri.https(
      'api.github.com',
      '/repos/$repository/releases/latest',
    );
    final String apiError;
    try {
      final response = await get(api);
      if (response.status != 200) throw _status(response.status);
      return _parseApi(response.body);
    } on Exception catch (e) {
      apiError = _reason(e);
    }
    try {
      final response = await get(_latest);
      if (!const {301, 302, 303, 307, 308}.contains(response.status)) {
        throw _status(response.status);
      }
      final url = _latest.resolve(response.location ?? '');
      if (url.pathSegments.isEmpty ||
          !_stable.hasMatch(url.pathSegments.last) ||
          url != _page(url.pathSegments.last)) {
        throw const FormatException();
      }
      return GithubRelease(url, '可在 GitHub 发布页查看更新说明并下载安装包。', const {});
    } on Exception catch (e) {
      final webError = _reason(e);
      throw ReleaseError(
        apiError == webError
            ? '检查更新失败，GitHub $apiError'
            : '检查更新失败，GitHub 接口$apiError，发布页$webError',
      );
    }
  }

  Uri _page(String tag) =>
      Uri.https('github.com', '/$repository/releases/tag/$tag');

  GithubRelease _parseApi(String body) {
    final data = jsonDecode(body);
    if (data is! Map || data['draft'] == true || data['prerelease'] == true) {
      throw const FormatException();
    }
    final tag = data['tag_name'];
    if (tag is! String || !_stable.hasMatch(tag)) throw const FormatException();
    final assets = <String, String>{};
    if (data['assets'] case final List files) {
      for (final file in files) {
        if (file case {
          'name': final String name,
          'browser_download_url': final String url,
        }) {
          if (name.isEmpty ||
              name.contains('/') ||
              name.contains('\\') ||
              name == '.' ||
              name == '..') {
            continue;
          }
          final expected = Uri.https(
            'github.com',
            '/$repository/releases/download/$tag/$name',
          );
          if (Uri.tryParse(url) == expected) assets[name] = url;
        }
      }
    }
    final notes = data['body'];
    return GithubRelease(
      _page(tag),
      notes is String && notes.trim().isNotEmpty
          ? notes
          : '请在 GitHub 发布页查看更新说明。',
      assets,
    );
  }

  static ReleaseError _status(int status) => ReleaseError(switch (status) {
    403 => '访问受限（403）',
    429 => '请求过于频繁（429）',
    404 => '未找到正式版（404）',
    200 => '返回格式异常',
    _ => '返回 HTTP $status',
  });

  static String _reason(Exception e) => switch (e) {
    ReleaseError(:final message) => message,
    TimeoutException() => '连接超时',
    TlsException() => '安全连接失败',
    SocketException() => '网络连接失败',
    FormatException() => '返回格式异常',
    _ => '请求失败',
  };

  Future<ReleaseResponse> _get(Uri url) async {
    final client = HttpClient()
      ..badCertificateCallback = null
      ..userAgent = 'PiliPower-Update'
      ..connectionTimeout = const Duration(seconds: 4);
    final configured = proxy;
    if (configured != null) {
      client.findProxy = (_) => 'PROXY ${configured.authority}';
    }
    try {
      return await _read(client, url).timeout(const Duration(seconds: 5));
    } finally {
      client.close(force: true);
    }
  }

  static Future<ReleaseResponse> _read(HttpClient client, Uri url) async {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    final api = url.host == 'api.github.com';
    if (api) request.headers.set('Accept', 'application/vnd.github+json');
    final response = await request.close();
    var body = '';
    if (api && response.statusCode == 200) {
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 1024 * 1024) {
          throw const FormatException();
        }
        bytes.addAll(chunk);
      }
      body = utf8.decode(bytes);
    }
    return (
      status: response.statusCode,
      location: response.headers.value('location'),
      body: body,
    );
  }
}
