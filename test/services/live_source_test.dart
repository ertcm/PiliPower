import 'package:PiliPlus/models_new/live/live_room_play_info/playurl.dart';
import 'package:PiliPlus/models_new/live/live_room_play_info/url_info.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _codec(String name) => {
  'codec_name': name,
  'current_qn': '400',
  'base_url': '/live/track.flv',
  'accept_qn': [null, 0, 'bogus', '400', 150, 400],
  'url_info': [
    null,
    {'host': 'file:///etc', 'extra': ''},
    {'host': 'https://bad.invalid', 'extra': '@other.invalid/f'},
    {'host': 'https://a.example.invalid/', 'extra': '?sig=A%2bB&x=1'},
    {'host': 'https://a.example.invalid', 'extra': '?sig=A%2bB&x=1'},
    {'host': '//b.example.invalid:8443', 'extra': '?sig=b'},
  ],
};

Map<String, dynamic> _stream(String protocol, String format, List items) => {
  'protocol_name': protocol,
  'format': [
    {},
    {'format_name': format, 'codec': items},
  ],
};

void main() {
  test('a malformed stream or codec cannot hide a working live room', () {
    final data = Playurl.fromJson({
      'g_qn_desc': [
        null,
        {'qn': '400', 'desc': '蓝光 HD'},
      ],
      'stream': [
        null,
        _stream('bad', 'none', [
          null,
          {},
          {'url_info': []},
        ]),
        _stream('http_stream', 'flv', [
          'corrupt',
          {..._codec('bad'), 'base_url': ''},
          {..._codec('bad'), 'url_info': []},
          _codec('avc'),
        ]),
      ],
    });
    final codec = data.stream.single.format.single.codec.single;
    expect(codec.urlInfo.length, 2);
    expect(codec.currentQn.desc, '蓝光 HD');
    expect(codec.acceptQn.map((e) => e.code), [400, 150]);
    expect(
      codec.address(0),
      'https://a.example.invalid/live/track.flv?sig=A%2bB&x=1',
    );
    expect(
      codec.address(1),
      'https://b.example.invalid:8443/live/track.flv?sig=b',
    );
    expect(codec.address(3), codec.address(0));
    expect(
      codec.address(-1, overrideHost: 'https://mirror.invalid/'),
      'https://mirror.invalid/live/track.flv?sig=A%2bB&x=1',
    );
    expect(codec.address(0, overrideHost: 'not a host'), codec.address(0));
  });

  test(
    'live preferences keep exact protocol, format, and codec when offered',
    () {
      final data = Playurl.fromJson({
        'stream': [
          _stream('http_stream', 'flv', [_codec('avc')]),
          _stream('http_hls', 'fmp4', [_codec('avc'), _codec('hevc')]),
        ],
      });
      expect(data.preferred(['http_hls', 'fmp4', 'hevc']), (1, 0, 1));
      expect(data.preferred(['http_hls', 'fmp4', 'av1']), (1, 0, 0));
      expect(data.preferred(['rtmp', 'test', 'hevc']), (0, 0, 0));
      expect(data.preferred([]), (0, 0, 0));
      expect(
        Playurl.fromJson({
          'stream': [null, {}],
        }).preferred(null),
        isNull,
      );
    },
  );

  test(
    'web live preserves bare signed parameters and exactly one separator',
    () {
      const query = 'expires=123&sig=a%2Bb%3D&x=1&x=2';
      for (final (suffix, prefix, expected) in [
        ('?', '', '?'),
        ('', '?', '?'),
        ('', '', '?'),
        ('?', '?', '?'),
        ('?id=3', '&', '?id=3&'),
        ('?id=3&', '', '?id=3&'),
      ]) {
        final data = Playurl.fromJson({
          'stream': [
            _stream('http_stream', 'flv', [
              {
                ..._codec('avc'),
                'base_url': '/live/stream.flv$suffix',
                'url_info': [
                  {'host': 'https://room.invalid', 'extra': '$prefix$query'},
                  {'host': 'https://room.invalid', 'extra': 'bad=1\r\n'},
                ],
              },
            ]),
          ],
        });
        final codec = data.stream.single.format.single.codec.single;
        expect(codec.urlInfo, hasLength(1));
        expect(
          codec.address(0),
          'https://room.invalid/live/stream.flv$expected$query',
        );
      }
    },
  );

  test('live CDN host is restricted to an HTTP origin', () {
    for (final input in [
      'https://user@host.invalid',
      'https://host.invalid/path',
      'https://host.invalid?x',
      'file:///tmp/movie',
      '',
      null,
    ]) {
      expect(UrlInfo.normalizeHost(input), isNull, reason: input);
    }
  });
}
