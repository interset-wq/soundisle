import 'package:flutter/material.dart';

import '../theme.dart';
import 'common.dart';

/// One selectable label in a [PillRow] or [PillWrap].
class PillItem {
  const PillItem(this.id, this.label);

  final String id;
  final String label;
}

/// A single 30px pill. The selected pill is tinted with the accent, which is
/// the whole affordance: tapping only changes where content is read from,
/// never how it plays.
class PillChip extends StatelessWidget {
  const PillChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ClickCursor(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.accent.withValues(alpha: 0.14)
                : context.subtleFill,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: selected
                  ? AppColors.accent.withValues(alpha: 0.45)
                  : context.subtleBorder,
            ),
          ),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? AppColors.accent : context.neutral(0.62),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A single horizontally scrolling row of pills, used for "which source".
class PillRow extends StatelessWidget {
  const PillRow({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
  });

  final List<PillItem> items;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return SizedBox(
      height: 30,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = items[index];
          return PillChip(
            label: item.label,
            selected: item.id == selected,
            onTap: () => onSelect(item.id),
          );
        },
      ),
    );
  }
}

/// Wrapping pills. Category lists run to dozens of entries and the user needs
/// to see them all at once, so they wrap instead of scrolling sideways.
class PillWrap extends StatelessWidget {
  const PillWrap({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    this.trailing,
  });

  final List<PillItem> items;
  final String selected;
  final ValueChanged<String> onSelect;

  /// An extra control placed after the last pill, e.g. "更多 N 个".
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final item in items)
          PillChip(
            label: item.label,
            selected: item.id == selected,
            onTap: () => onSelect(item.id),
          ),
        if (trailing != null) trailing!,
      ],
    );
  }
}