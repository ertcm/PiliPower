import 'package:PiliPlus/pages/danmaku/danmaku_model.dart';
import 'package:PiliPlus/utils/danmaku_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/widgets.dart';

/// The gradient is a separate server flag. It must never turn into a
/// transparent color, or be confused with the RGB value for black.
@immutable
class DanmakuSendFormat {
  static const gradient = -1;
  static const standard = DanmakuSendFormat();
  static const positions = {1: '滚动', 5: '顶部', 4: '底部'};
  static const sizes = {18: '小', 25: '标准'};
  static const colors = {
    0xffffff: '白色',
    0xfe0302: '红色',
    0xff7204: '橙色',
    0xffaa02: '橙黄',
    0xffd302: '金黄',
    0xffff00: '黄色',
    0xa0ee00: '嫩绿',
    0x00cd00: '绿色',
    0x019899: '青色',
    0x4266be: '蓝色',
    0x89d5ff: '天蓝',
    0xcc0273: '玫红',
    0x222222: '深灰',
    0x9b9b9b: '灰色',
    gradient: '会员渐变色',
  };

  final int mode;
  final int fontSize;
  final int rgb;
  const DanmakuSendFormat({
    this.mode = 1,
    this.fontSize = 25,
    this.rgb = 0xffffff,
  });
  bool get colorful => rgb == gradient;
  Color get color => Color(0xff000000 | (colorful ? 0xffffff : rgb));
  String get description =>
      '${positions[mode]} · ${sizes[fontSize]} · ${colorName(rgb)}';
  static String colorName(int rgb) =>
      colors[rgb] ?? '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';

  DanmakuSendFormat change({int? mode, int? fontSize, int? rgb}) =>
      DanmakuSendFormat(
        mode: mode ?? this.mode,
        fontSize: fontSize ?? this.fontSize,
        rgb: rgb ?? this.rgb,
      );

  DanmakuSendFormat forAccount(bool vip) =>
      colorful && !vip ? change(rgb: 0xffffff) : this;

  Map<String, int> toMap() => {'mode': mode, 'fontSize': fontSize, 'rgb': rgb};

  static DanmakuSendFormat? decode(Object? value) {
    if (value
        case {
          'mode': final int mode,
          'fontSize': final int size,
          'rgb': final int rgb,
        }
        when positions.containsKey(mode) &&
            sizes.containsKey(size) &&
            rgb >= gradient &&
            rgb <= 0xffffff) {
      return DanmakuSendFormat(mode: mode, fontSize: size, rgb: rgb);
    }
    return null;
  }

  static DanmakuSendFormat? get preset =>
      decode(GStorage.setting.get(SettingBoxKey.danmakuSendPreset));
  Future<void> save() =>
      GStorage.setting.put(SettingBoxKey.danmakuSendPreset, toMap());
}

/// One immutable snapshot for both the HTTP request and the local overlay.
class DanmakuSubmission {
  const DanmakuSubmission(this.text, this.format);
  final String text;
  final DanmakuSendFormat format;

  DanmakuContentItem<DanmakuExtra> confirmed({
    required int? id,
    required String midHash,
  }) => DanmakuContentItem(
    text,
    color: format.color,
    type: DmUtils.getPosition(format.mode),
    selfSend: true,
    isColorful: format.colorful,
    extra: id == null ? null : VideoDanmaku(id: id, mid: midHash),
  );
}

typedef SentDanmaku = ({DanmakuSubmission submission, int? id});

/// Retries local insertion only. A route transition / texture recreation can
/// leave the controller temporarily unavailable after the server has replied.
Future<bool> deliverSentDanmaku({
  required bool Function() current,
  required bool Function() insert,
  Future<void> Function()? wait,
}) async {
  for (var i = 0; i < 13; i++) {
    if (!current()) return false;
    if (insert()) return true;
    if (i < 12) {
      await (wait?.call() ??
          Future<void>.delayed(const Duration(milliseconds: 50)));
    }
  }
  return false;
}
