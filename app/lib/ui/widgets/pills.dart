import 'package:flutter/material.dart';

import '../theme.dart';
import 'common.dart';

/// One selectable label in a [PillRow].
class PillItem {
  const PillItem(this.id, this.label);

  final String id;
  final String label;
}

/// A single horizontally scrolling row of 30px pills, used for "which source"
/// and "which category" filters. The selected pill is tinted with the accent,
/// which is the whole affordance: tapping only changes where content is read
/// from, never how it plays.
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
          final active = item.id == selected;
          return ClickCursor(
            child: GestureDetector(
              onTap: () => onSelect(item.id),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active
                      ? AppColors.accent.withValues(alpha: 0.14)
                      : context.subtleFill,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: active
                        ? AppColors.accent.withValues(alpha: 0.45)
                        : context.subtleBorder,
                  ),
                ),
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    color: active ? AppColors.accent : context.neutral(0.62),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}