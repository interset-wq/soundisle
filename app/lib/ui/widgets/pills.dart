import 'package:flutter/material.dart';

import '../theme.dart';

/// One selectable label in a [PillRow] or [PillWrap].
class PillItem {
  const PillItem(this.id, this.label);

  final String id;
  final String label;
}

/// A single 30px pill. The selected pill is tinted with the accent, which is
/// the whole affordance: tapping only changes where content is read from,
/// never how it plays.
///
/// Built on the built-in [ChoiceChip] so hover, press and focus states come
/// from Material instead of being hand-drawn per widget.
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
    final selected = this.selected;
    // 选中用 accent 实心底 + 深色墨字：亮度上和灰字拉开两档，一眼分清。
    return ChoiceChip(
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
          color: selected ? AppColors.onAccent : context.neutral(0.55),
        ),
      ),
      selected: selected,
      onSelected: (_) => onTap(),
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      labelPadding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      side: BorderSide(
        color: selected ? Colors.transparent : context.subtleBorder,
      ),
      labelStyle: TextStyle(
        color: selected ? AppColors.onAccent : context.neutral(0.55),
      ),
      selectedColor: AppColors.accent,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh.withValues(alpha: 0.72),
    );
  }
}

/// A single horizontally scrolling row of pills, used for "which source".
///
/// A phone window can only fit three or four pills, so the row scrolls. Without
/// a hint the half-visible fourth pill reads as a clipped layout bug, so the
/// right edge fades out whenever there is more to scroll to.
class PillRow extends StatefulWidget {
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
  State<PillRow> createState() => _PillRowState();
}

class _PillRowState extends State<PillRow> {
  final _controller = ScrollController();
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _sync() {
    if (!_controller.hasClients || !mounted) return;
    final position = _controller.position;
    final more = position.maxScrollExtent - position.pixels > 1;
    if (more != _more) setState(() => _more = more);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final background = Theme.of(context).scaffoldBackgroundColor;
    return SizedBox(
      height: 36,
      child: Stack(
        children: [
          ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            itemCount: widget.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final item = widget.items[index];
              return PillChip(
                label: item.label,
                selected: item.id == widget.selected,
                onTap: () => widget.onSelect(item.id),
              );
            },
          ),
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: 26,
            child: IgnorePointer(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 160),
                opacity: _more ? 1 : 0,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        background.withValues(alpha: 0),
                        background,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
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