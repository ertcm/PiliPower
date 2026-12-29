import 'package:PiliPlus/common/widgets/button/icon_button.dart';
import 'package:PiliPlus/common/widgets/scroll_physics.dart'
    show platformClampingPhysics;
import 'package:PiliPlus/common/widgets/view_safe_area.dart';
import 'package:PiliPlus/common/widgets/view_sliver_safe_area.dart';
import 'package:PiliPlus/models_new/danmaku/post.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/publish_panel_type.dart';
import 'package:PiliPlus/pages/common/publish/common_text_pub_page.dart';
import 'package:PiliPlus/pages/video/send_danmaku/format_picker.dart';
import 'package:PiliPlus/pages/video/send_danmaku/send_format.dart';
import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class SendDanmakuPanel extends CommonTextPubPage {
  final DanmakuSendFormat initialFormat;
  final bool vip;
  final Future<LoadingState<DanmakuPost>> Function(DanmakuSubmission) post;
  final ValueChanged<DanmakuSendFormat> onSaveFormat;

  const SendDanmakuPanel({
    super.key,
    super.initialValue,
    super.onSave,
    required this.initialFormat,
    required this.vip,
    required this.post,
    required this.onSaveFormat,
  });

  @override
  State<SendDanmakuPanel> createState() => _SendDanmakuPanelState();
}

class _SendDanmakuPanelState extends CommonTextPubPageState<SendDanmakuPanel> {
  late DanmakuSendFormat _format = widget.initialFormat.forAccount(widget.vip);
  bool _sending = false;

  @override
  void dispose() {
    widget.onSaveFormat(_format);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope<SentDanmaku>(
    canPop: !_sending,
    child: ViewSafeArea.horizontal(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 450),
          child: Material(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
            color: theme.colorScheme.surface,
            clipBehavior: Clip.antiAlias,
            child: AbsorbPointer(
              absorbing: _sending,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_sending) const LinearProgressIndicator(minHeight: 2),
                  _buildInputView(),
                  buildPanelContainer(Colors.transparent),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget get customPanel => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: CustomScrollView(
      physics: platformClampingPhysics,
      slivers: [
        ViewSliverSafeArea.bottom(
          minTop: 6,
          minBottom: 8,
          sliver: SliverList.list(
            children: [
              DanmakuFormatPicker(
                value: _format,
                vip: widget.vip,
                onChanged: (format) => setState(() => _format = format),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _format.description,
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () => saveDanmakuPreset(_format),
                    child: const Text('设为默认'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildInputView() {
    return Padding(
      padding: const EdgeInsets.only(left: 8, top: 2, right: 8),
      child: Row(
        children: [
          Obx(
            () {
              final isEmoji = panelType.value == PanelType.emoji;
              return iconButton(
                tooltip: '弹幕样式 · ${_format.description}',
                iconSize: 24,
                onPressed: () => updatePanelType(isEmoji ? .keyboard : .emoji),
                icon: Icon(
                  Icons.text_format,
                  color: _format.colorful
                      ? const Color(0xffc187ee)
                      : _format.rgb == 0xffffff
                      ? null
                      : _format.color,
                ),
                iconColor: isEmoji
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              );
            },
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: editController,
              readOnly: _sending,
              autofocus: false,
              inputFormatters: [
                LengthLimitingTextInputFormatter(100),
              ],
              onChanged: onChanged,
              textInputAction: TextInputAction.send,
              onSubmitted: onSubmitted,
              focusNode: focusNode,
              decoration: InputDecoration(
                hintText:
                    _format.mode == 1 &&
                        _format.rgb == 0xffffff &&
                        _format.fontSize == 25
                    ? '输入弹幕内容'
                    : _format.description,
                border: InputBorder.none,
                hintStyle: TextStyle(
                  fontSize: 15,
                  color: theme.colorScheme.outline,
                ),
              ),
              style: theme.textTheme.bodyLarge,
            ),
          ),
          Obx(
            () => enablePublish.value
                ? iconButton(
                    iconSize: 22,
                    iconColor: theme.colorScheme.onSurfaceVariant,
                    onPressed: () {
                      editController.clear();
                      enablePublish.value = false;
                    },
                    icon: const Icon(Icons.clear),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(width: 12),
          Obx(
            () => iconButton(
              tooltip: '发送',
              iconSize: 22,
              iconColor: enablePublish.value
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outline,
              onPressed: enablePublish.value ? onPublishThrottle : null,
              icon: const Icon(Icons.send),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Future<void> onCustomPublish({List? pictures}) async {
    if (_sending || hasPub || editController.text.trim().isEmpty) return;
    final submission = DanmakuSubmission(editController.text, _format);
    setState(() => _sending = true);
    try {
      final res = await widget.post(submission);
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (res case Success(:final response)) {
        hasPub = true;
        Navigator.pop<SentDanmaku>(context, (
          submission: submission,
          id: response.dmid,
        ));
      } else {
        res.toast();
      }
    } catch (_) {
      if (mounted) SmartDialog.showToast('未能确认发送结果，请先检查网络和弹幕列表');
    } finally {
      if (mounted && !hasPub) setState(() => _sending = false);
    }
  }
}
