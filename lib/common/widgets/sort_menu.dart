import 'package:PiliPlus/models/common/enum_with_label.dart';
import 'package:material_ui/material_ui.dart';

/// Compact sorting control shared by member archives and comment headers.
class SortMenu<T extends EnumWithLabel> extends StatelessWidget {
  const SortMenu({
    super.key,
    required this.value,
    required this.items,
    required this.onSelected,
    this.caption,
    this.tooltip = '排序',
  });

  final T value;
  final List<T> items;
  final ValueChanged<T>? onSelected;
  final String? caption;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final color = ColorScheme.of(context).secondary;
    return PopupMenuButton<T>(
      tooltip: tooltip,
      enabled: onSelected != null,
      initialValue: value,
      onSelected: onSelected,
      position: PopupMenuPosition.under,
      itemBuilder: (_) => [
        for (final item in items)
          CheckedPopupMenuItem<T>(
            value: item,
            checked: value == item,
            child: Text(item.label),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40, minWidth: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.sort, size: 16, color: color),
              const SizedBox(width: 5),
              Text(
                caption ?? value.label,
                style: TextStyle(fontSize: 13, color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
