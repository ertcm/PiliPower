import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/utils/github_release.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const repo = 'ertcm/PiliPower';
  const base = 'https://github.com/$repo/releases';
  const page = '$base/tag/v2.3.0';
  const apk = 'PiliPower-2.3.0.apk';
  const download = '$base/download/v2.3.0/$apk';
  final client = GithubReleaseClient(repo);
  ReleaseResponse reply(int status, {String? location, String body = ''}) =>
      (status: status, location: location, body: body);

  test('latest REST release keeps notes and official Android asset', () async {
    final result = await client.latest(
      request: (url) async {
        expect('$url', 'https://api.github.com/repos/$repo/releases/latest');
        return reply(
          200,
          body: jsonEncode({
            'tag_name': 'v2.3.0',
            'body': '更新说明',
            'assets': [
              {'name': apk, 'browser_download_url': download},
              {'name': apk, 'browser_download_url': 'https://example.org/$apk'},
              {
                'name': 'other.apk',
                'browser_download_url': '$base/download/v1.0.0/other.apk',
              },
            ],
          }),
        );
      },
    );
    expect(result.androidApk(), download);
    expect(result.assets.length, 1);
    expect(result.notes, '更新说明');
    expect(result.page.toString(), page);
  });

  for (final failure in <Object>[
    reply(403),
    reply(429),
    reply(503),
    reply(200, body: '<html>'),
    reply(200, body: '{"message":"unexpected"}'),
    reply(200, body: '{"tag_name":"v9.0.0","prerelease":true}'),
    reply(200, body: '{"tag_name":"v2.4.0-beta"}'),
    TimeoutException('timeout'),
    const SocketException('unavailable'),
  ]) {
    test('recovers via latest stable redirect after $failure', () async {
      final calls = <Uri>[];
      final release = await client.latest(
        request: (url) async {
          calls.add(url);
          if (calls.length == 1) {
            if (failure is Exception) throw failure;
            return failure as ReleaseResponse;
          }
          expect('$url', '$base/latest');
          return reply(302, location: page);
        },
      );
      expect(calls, hasLength(2));
      expect(release.tag, 'v2.3.0');
      expect(newerStableRelease(release.tag, '2.2.7'), isTrue);
      expect(newerStableRelease(release.tag, '2.3.0'), isFalse);
      expect(release.assets, isEmpty);
      expect(release.page.toString(), page);
    });
  }

  test('fork can use its own relative tag redirect', () async {
    final result = await GithubReleaseClient('owner/fork').latest(
      request: (url) async => url.host == 'api.github.com'
          ? reply(403)
          : reply(302, location: '/owner/fork/releases/tag/2.3.1'),
    );
    expect(result.tag, '2.3.1');
  });

  test('only accepts matching HTTPS release tags', () async {
    for (final url in [
      null,
      'http://github.com/$repo/releases/tag/v2.3.0',
      'https://github.com/other/repo/releases/tag/v2.3.0',
      'https://github.com.example.org/$repo/releases/tag/v2.3.0',
      '$page?next=x',
      '$page-beta',
      '$base/latest',
      '$base/tag/develop',
    ]) {
      await expectLater(
        client.latest(
          request: (uri) async => uri.host == 'api.github.com'
              ? reply(403)
              : reply(302, location: url),
        ),
        throwsA(isA<ReleaseError>()),
      );
    }
  });

  test('reports both failures without echoing response data', () async {
    await expectLater(
      client.latest(
        request: (url) async {
          if (url.host == 'api.github.com') return reply(403, body: 'secret');
          throw TimeoutException('private');
        },
      ),
      throwsA(
        isA<ReleaseError>().having(
          (e) => e.message,
          'safe message',
          allOf(
            contains('403'),
            contains('超时'),
            isNot(contains('secret')),
            isNot(contains('private')),
          ),
        ),
      ),
    );
  });
}
