import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/pages/webdav/webdav.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late HttpServer server;
  late List<String> requests;
  late WebDav client;
  late String payload;
  late int status;
  WebDav create(String base, String platform) => WebDav(
    uri: 'http://127.0.0.1:${server.port}/dav/',
    username: 'fixture',
    password: 'pass',
    directory: base,
    platform: platform,
  );

  setUp(() async {
    status = 200;
    payload = '{"setting":{"theme":2},"video":{}}';
    requests = [];
    server = (await HttpServer.bind(InternetAddress.loopbackIPv4, 0))
      ..listen((req) async {
        await req.drain<void>();
        final res = req.response;
        if (req.headers.value(HttpHeaders.authorizationHeader) !=
            'Basic ${base64Encode(utf8.encode("fixture:pass"))}') {
          res.statusCode = 401;
          res.headers.set('WWW-Authenticate', 'Basic realm="test"');
        } else {
          requests.add('${req.method} ${req.uri.path}');
          switch (req.method) {
            case 'GET':
              res
                ..statusCode = status
                ..add(utf8.encode(payload));
            case 'PROPFIND':
              res.statusCode = 207;
            case 'MKCOL':
            case 'PUT':
              res.statusCode = 201;
            case 'OPTIONS':
              res.statusCode = 200;
            default:
              res.statusCode = 405;
          }
        }
        await res.close();
      });
    client = create('/', 'phone');
  });

  tearDown(() async {
    client.close();
    await server.close(force: true);
  });

  test('root account check and legacy restore do not create folders', () async {
    await client.check();
    final data = await client.read(BackupSource.plus);
    expect(data['setting'], {'theme': 2});
    expect(data['video'], isEmpty);
    expect(requests, [
      'PROPFIND /dav/',
      'GET /dav/PiliPlus/piliplus_settings_phone.json',
    ]);
  });

  test('fork restore keeps its own name', () async {
    await client.read(BackupSource.power);
    expect(requests.single, 'GET /dav/PiliPower/pilipower_settings_phone.json');
  });

  test('subfolders and device classes are preserved', () {
    for (final type in ['pad', 'desktop']) {
      final other = create(' //custom//sub/ ', type);
      addTearDown(other.close);
      expect(
        other.path(BackupSource.plus),
        '/custom/sub/PiliPlus/piliplus_settings_$type.json',
      );
      expect(
        other.path(BackupSource.power),
        '/custom/sub/PiliPower/pilipower_settings_$type.json',
      );
    }
  });

  test('upload cannot overwrite a legacy backup', () async {
    await client.backup(payload);
    expect(requests.last, 'PUT /dav/PiliPower/pilipower_settings_phone.json');
    expect(
      requests.any((r) => r.contains('PiliPlus') || r.startsWith('DELETE')),
      isFalse,
    );
  });

  test('malformed or incomplete data is rejected before import', () async {
    for (final invalid in ['<html>', '{}', '{"setting":{},"video":[]}', '[]']) {
      payload = invalid;
      await expectLater(client.read(BackupSource.plus), throwsFormatException);
    }
  });

  test(
    'missing backup does not trigger writes or silently use another source',
    () async {
      status = 404;
      await expectLater(
        client.read(BackupSource.plus),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'status',
            404,
          ),
        ),
      );
      expect(requests, ['GET /dav/PiliPlus/piliplus_settings_phone.json']);
    },
  );
}
