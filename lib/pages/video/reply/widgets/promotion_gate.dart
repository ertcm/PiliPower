import 'package:PiliPlus/grpc/bilibili/main/community/reply/v1.pb.dart'
    show ReplyInfo;
import 'package:PiliPlus/models/common/reply/promotion_rules.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:material_ui/material_ui.dart';

/// Keep other filters inside the gate. Revealing a promotion never disables
/// independent keyword, author or AI decisions.
class PromotionGate extends StatefulWidget {
  const PromotionGate({
    super.key,
    required this.item,
    required this.child,
    this.up,
  });
  final ReplyInfo item;
  final int? up;
  final Widget child;

  static final enabled = ValueNotifier<bool>(Pref.foldPromotionalReplies);

  @override
  State<PromotionGate> createState() => _PromotionGateState();
}

class _PromotionGateState extends State<PromotionGate> {
  bool revealed = false;
  @override
  void didUpdateWidget(PromotionGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.item, widget.item)) revealed = false;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: PromotionGate.enabled,
    child: widget.child,
    builder: (context, enabled, child) {
      if (!enabled) return child!;
      final reason = PromotionRules.reason(
        widget.item,
        self: Accounts.main.mid,
        up: widget.up,
      );
      if (reason == null) return child!;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextButton(
            onPressed: () => setState(() => revealed = !revealed),
            child: Text(
              '疑似$reason · ${revealed ? "收起" : "展开查看"}',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          if (revealed) child!,
        ],
      );
    },
  );
}
