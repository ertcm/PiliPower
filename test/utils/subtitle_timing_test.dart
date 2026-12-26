import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/utils/subtitle_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('BCC carries rounded milliseconds across minute and hour, skipping malformed rows', () {
    final items = [
      {
        'from': 59.9996,
        'to': '61.031',
        'content': ' a < b & c > d \r\n\r\n 第二行',
      },
      {'from': 2, 'to': 5, 'content': 42},
      {'from': -1, 'to': 2, 'content': '坏行'},
      {'from': 3, 'to': double.nan, 'content': '空'},
      {'from': 3599.9999, 'to': 3600.002, 'content': '节目'},
    ];
    final video = SubtitleUtils.json2Vtt(items);
    expect(video, contains('00:01:00.000 --> 00:01:01.031'));
    expect(video, contains('01:00:00.000 --> 01:00:00.002'));
    expect(
      SubtitleUtils.json2Srt(items),
      contains('2\n01:00:00,000 --> 01:00:00,002'),
    );
    expect(video, contains('a &lt; b &amp; c &gt; d\n第二行'));
    expect(video, isNot(contains('坏行')));
  });
  test('full-length BCC uses the same conversion as a short track', () async {
    final cues = [
      for (int i = 0; i < 2400; i++)
        {'from': i, 'to': i + 1, 'content': '第 $i 句 <原文>'},
    ];
    final raw = jsonEncode({'body': cues});
    final bytes = Uint8List.fromList(utf8.encode(raw));
    expect(await SubtitleUtils.decode(bytes), SubtitleUtils.json2Vtt(cues));
    expect(
      await SubtitleUtils.decode(bytes, format: .srt),
      SubtitleUtils.json2Srt(cues),
    );
    expect(await SubtitleUtils.decode(bytes, format: .json), raw);
    for (final value in ['<html/>', '{"body":null}', '{"body":[]}']) {
      await expectLater(
        SubtitleUtils.decode(Uint8List.fromList(utf8.encode(value))),
        throwsFormatException,
      );
    }
  });
  test('only usable JSON cues can replace a cached file', () {
    bool usable(String data) =>
        SubtitleUtils.hasCues(Uint8List.fromList(utf8.encode(data)));
    expect(usable('<html>Bad response</html>'), isFalse);
    expect(usable('{"body":[]}'), isFalse);
    expect(
      usable('{"body":[null,{"from":10,"to":9,"content":"过期"}]}'),
      isFalse,
    );
    expect(usable('{"body":[{"from":0,"to":1,"content":"可用"}]}'), isTrue);
    expect(() => SubtitleUtils.json2Vtt([]), throwsFormatException);
  });
  test('recognizes case insensitive BCC and JSON imports', () {
    expect(SubtitleUtils.isJson('Track.BCC'), isTrue);
    expect(SubtitleUtils.isJson('Track.Json'), isTrue);
    expect(SubtitleUtils.isJson('Track.json.vtt'), isFalse);
  });
}
