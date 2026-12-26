import 'dart:async';

import 'package:PiliPlus/models/common/video/video_decode_type.dart';
import 'package:PiliPlus/plugin/pl_player/utils/video_codecs.dart';
import 'package:PiliPlus/plugin/pl_player/utils/vod_diagnostics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pilipower/media');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  const av1 = VideoDecodeFormatType.AV1;
  const avc = VideoDecodeFormatType.AVC;
  const hevc = VideoDecodeFormatType.HEVC;
  const defaults = 'h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1';
  const hardware = {avc: true, hevc: true, av1: false};
  const allowed = 'h264,hevc,mpeg4,mpeg2video,vp8,vp9';

  test('software-only AV1 remains a valid requested video stream', () async {
    final device = TvVideoCodecs();
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {
        'AVC': true,
        'AVC.hw': true,
        'HEVC': true,
        'HEVC.hw': true,
        'AV1': true,
        'AV1.hw': false,
      },
    );
    final support = await device.probe();
    expect(support, {avc: true, hevc: true, av1: true});
    expect(tvCodecOrder([av1, avc], support).first, av1);
    expect(device.hardware, hardware);
    for (final policy in [
      'auto-safe',
      'auto',
      'auto-copy',
      'mediacodec,auto-safe',
    ]) {
      expect(androidHwdecCodecs(defaults, policy, device.hardware), allowed);
    }
    expect(androidHwdecCodecs(allowed, 'auto-safe', hardware), isNull);
  });

  testWidgets(
    'a late hardware result is safe and does not change codec ordering',
    (tester) async {
      final device = TvVideoCodecs();
      final completer = Completer<Map<String, bool>>();
      messenger.setMockMethodCallHandler(channel, (call) => completer.future);
      final waiting = device.probe();
      await tester.pump(const Duration(milliseconds: 355));
      expect(await waiting, isEmpty);
      expect(device.hardware, isEmpty);
      completer.complete({'AVC': true, 'AV1': true, 'AV1.hw': false});
      await tester.pump();
      expect(await device.probe(), {avc: true, av1: true});
      expect(device.hardware, {av1: false});
    },
  );

  test(
    'unknown or older platform answers do not disable any hardware',
    () async {
      final device = TvVideoCodecs();
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'AVC': false,
          'AV1.hw': true,
          'HEVC.hw': false,
        },
      );
      expect(await device.probe(), isEmpty);
      expect(device.hardware, isEmpty);
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => {
          'AVC': true,
          'HEVC': true,
          'AV1': true,
        },
      );
      expect((await device.probe())[av1], isTrue);
      expect(device.hardware, isEmpty);
      expect(
        androidHwdecCodecs(defaults, 'auto-safe', device.hardware),
        isNull,
      );
    },
  );

  test('manual decoders and disabled hardware keep the requested policy', () {
    for (final policy in [
      null,
      'no',
      'mediacodec',
      'mediacodec-copy',
      'other,auto',
    ]) {
      expect(androidHwdecCodecs(defaults, policy, hardware), isNull);
    }
    for (final custom in ['', 'all', 'av1,all', 'h264,,hevc,av1']) {
      expect(androidHwdecCodecs(custom, 'auto-safe', hardware), isNull);
    }
  });

  test('the filter never adds a codec and preserves hardware AV1', () {
    expect(
      androidHwdecCodecs(defaults, 'auto-safe', {
        av1: true,
        hevc: true,
        avc: true,
      }),
      isNull,
    );
    expect(
      androidHwdecCodecs('h264,av1', 'auto-safe', {av1: true, avc: false}),
      'av1',
    );
    expect(
      androidHwdecCodecs('hevc,av1,custom', 'auto-safe', {hevc: false}),
      'av1,custom',
    );
    expect(androidHwdecCodecs('av1', 'auto-safe', hardware), '');
    expect(
      androidHwdecCodecs(defaults, 'auto-safe', {
        VideoDecodeFormatType.DVH1: false,
      }),
      isNull,
    );
  });

  test('mpv candidate and previous-track errors are not terminal failures', () {
    for (final message in [
      'Could not open codec.',
      'av1_mediacodec: MediaCodec 0x0 failed to start',
      "Failed to initialize a decoder for codec 'aac'.",
      "Failed to initialize a decoder for codec 'h264'.",
      "https://invalid/?msg=Failed to initialize a decoder for codec 'av1'.",
    ]) {
      expect(VodLabels.videoDecoderFailed(message, 'av01.0.08m.08'), isFalse);
    }
    const error = "Failed to initialize a decoder for codec 'av1'.";
    expect(VodLabels.videoDecoderFailed(error, 'av01.0.08m.08'), isTrue);
    expect(VodLabels.videoDecoderFailed(error, 'hvc1.1.6.L150.90'), isFalse);
    expect(VodLabels.videoDecoderFailed(error, null), isTrue);
    expect(VodLabels.problem(error), 'decoder');
    expect(VodLabels.problem('Could not open codec.'), 'decoder');
    expect(
      VodLabels.videoDecoderFailed(
        "Failed to initialize a decoder for codec 'h264'.",
        'avc1.640033',
      ),
      isTrue,
    );
    expect(
      VodLabels.videoDecoderFailed(
        "Failed to initialize a decoder for codec 'hevc'.",
        'hvc1.1.6.L150.90',
      ),
      isTrue,
    );
  });

  test('the player info describes the actual decoder, including uninitialized state', () {
    expect(playbackDecoderLabel('av1', 'no'), 'AV1 · 软件解码');
    expect(playbackDecoderLabel('av1', ''), 'AV1 · 暂未就绪');
    expect(playbackDecoderLabel('', ''), '暂未就绪');
    expect(
      playbackDecoderLabel('h264', 'mediacodec-copy'),
      'AVC · 硬件解码（MediaCodec 拷贝）',
    );
    expect(
      playbackDecoderLabel('hevc', 'mediacodec'),
      'HEVC · 硬件解码（MediaCodec）',
    );
  });
}
