import 'package:PiliPlus/pages/setting/slide_color_picker.dart';
import 'package:PiliPlus/pages/video/send_danmaku/send_format.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart';

const _gradient = LinearGradient(
  colors: [
    Color(0xffff8dd1),
    Color(0xffa48bfa),
    Color(0xff5ddaff),
  ],
);

class DanmakuFormatPicker extends StatelessWidget {
  const DanmakuFormatPicker({
    super.key,
    required this.value,
    required this.vip,
    required this.onChanged,
  });
  final DanmakuSendFormat value;
  final bool vip;
  final ValueChanged<DanmakuSendFormat> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.of(context);
    Widget options(
      String label,
      Map<int, String> choices,
      int selected,
      ValueChanged<int> select,
    ) {
      return Row(
        children: [
          Text(label),
          const SizedBox(width: 12),
          for (final option in choices.entries)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Semantics(
                  selected: selected == option.key,
                  button: true,
                  child: Material(
                    borderRadius: const BorderRadius.all(Radius.circular(10)),
                    clipBehavior: Clip.antiAlias,
                    color: selected == option.key
                        ? scheme.secondaryContainer
                        : scheme.surfaceContainerHigh,
                    child: InkWell(
                      onTap: () => select(option.key),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          option.value,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: selected == option.key
                                ? scheme.onSecondaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    Widget swatch(int rgb) {
      final selected = value.rgb == rgb;
      final gradient = rgb == DanmakuSendFormat.gradient;
      final color = Color(0xff000000 | rgb);
      final label = DanmakuSendFormat.colorName(rgb);
      return Semantics(
        button: true,
        selected: selected,
        label: label,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(value.change(rgb: rgb)),
            child: Container(
              width: 36,
              height: 36,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? scheme.primary : Colors.transparent,
                  width: 2,
                ),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: gradient ? _gradient : null,
                  color: gradient ? null : color,
                  border: Border.all(
                    color: scheme.outlineVariant.withValues(alpha: .5),
                  ),
                ),
                child: selected || gradient
                    ? Icon(
                        selected ? Icons.check_rounded : Icons.auto_awesome,
                        size: 18,
                        color: gradient || color.computeLuminance() < .35
                            ? Colors.white
                            : Colors.black,
                      )
                    : null,
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        options(
          '位置',
          DanmakuSendFormat.positions,
          value.mode,
          (mode) => onChanged(value.change(mode: mode)),
        ),
        const SizedBox(height: 8),
        options(
          '字号',
          DanmakuSendFormat.sizes,
          value.fontSize,
          (size) => onChanged(value.change(fontSize: size)),
        ),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(padding: EdgeInsets.only(top: 7), child: Text('颜色')),
            const SizedBox(width: 12),
            Expanded(
              child: Wrap(
                spacing: 2,
                runSpacing: 2,
                children: [
                  for (final rgb in DanmakuSendFormat.colors.keys)
                    if (rgb != DanmakuSendFormat.gradient || vip) swatch(rgb),
                  if (!DanmakuSendFormat.colors.containsKey(value.rgb))
                    swatch(value.rgb),
                  IconButton(
                    constraints: const BoxConstraints.tightFor(
                      width: 36,
                      height: 36,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 20,
                    tooltip: '自定义颜色',
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => AlertDialog(
                        clipBehavior: Clip.hardEdge,
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 16,
                        ),
                        title: const Text('自定义弹幕颜色'),
                        content: SlideColorPicker(
                          color: value.color,
                          onChanged: (Color? color) {
                            if (context.mounted && color != null) {
                              onChanged(
                                value.change(rgb: color.toARGB32() & 0xffffff),
                              );
                            }
                          },
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.colorize_outlined),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Future<bool> saveDanmakuPreset(DanmakuSendFormat format) async {
  try {
    await format.save();
    SmartDialog.showToast('已设为默认 · ${format.description}');
    return true;
  } catch (_) {
    SmartDialog.showToast('保存失败，请检查存储空间');
    return false;
  }
}

class DanmakuPresetDialog extends StatefulWidget {
  const DanmakuPresetDialog({
    super.key,
    required this.initial,
    required this.vip,
  });
  final DanmakuSendFormat initial;
  final bool vip;

  @override
  State<DanmakuPresetDialog> createState() => _DanmakuPresetDialogState();
}

class _DanmakuPresetDialogState extends State<DanmakuPresetDialog> {
  late DanmakuSendFormat value = widget.initial.forAccount(widget.vip);

  @override
  Widget build(BuildContext context) {
    final text = Text(
      '弹幕预览',
      style: TextStyle(
        color: value.color,
        fontSize: value.fontSize == 25 ? 18 : 14,
        fontWeight: FontWeight.w600,
        shadows: const [
          Shadow(blurRadius: 3, color: Colors.white54),
          Shadow(blurRadius: 1, color: Colors.black),
        ],
      ),
    );
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      title: const Text('弹幕发送预设'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              height: 84,
              padding: const EdgeInsets.all(8),
              decoration: const BoxDecoration(
                color: Color(0xff232630),
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
              alignment: switch (value.mode) {
                5 => Alignment.topCenter,
                4 => Alignment.bottomCenter,
                _ => Alignment.centerRight,
              },
              child: value.colorful
                  ? ShaderMask(
                      shaderCallback: _gradient.createShader,
                      child: text,
                    )
                  : text,
            ),
            const SizedBox(height: 14),
            DanmakuFormatPicker(
              value: value,
              vip: widget.vip,
              onChanged: (next) => setState(() => value = next),
            ),
            const SizedBox(height: 10),
            Text(
              value.description,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            if (widget.initial.colorful && !widget.vip)
              const Text('当前账号无法发送会员渐变色，暂用白色。'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => setState(() => value = DanmakuSendFormat.standard),
          child: const Text('重置'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, value),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
