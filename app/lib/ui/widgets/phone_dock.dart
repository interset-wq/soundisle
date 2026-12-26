import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'mini_player.dart';
import 'shell_panel.dart';

/// One destination of the phone dock.
class PhoneDockDestination {
  const PhoneDockDestination({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// The full phone bottom chrome: mini player (when a song is loaded) directly
/// above the destination dock inside one anchored frosted surface.
///
/// Keeping both pieces on the same glass strip stops the mini player and the
/// tab dock from reading as two unrelated floating cards stacked over the page.
class PhoneBottomChrome extends StatelessWidget {
  const PhoneBottomChrome({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.destinations,
  });

  final int selected;
  final ValueChanged<int> onSelected;
  final List<PhoneDockDestination> destinations;

  @override
  Widget build(BuildContext context) {
    return GlassBar(
      border: Border(top: BorderSide(color: context.subtleBorder)),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const AnimatedSize(
              duration: Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: MiniPlayer(embedded: true),
            ),
            PhoneDock(
              selected: selected,
              onSelected: onSelected,
              destinations: destinations,
              embedded: true,
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-bleed frosted navigation dock for phones and narrow windows.
///
/// Replaces the flat Material [NavigationBar] with a translucent strip anchored
/// to the bottom edge, an animated accent pill behind the selected destination,
/// and a light haptic tick on every switch.
class PhoneDock extends StatelessWidget {
  const PhoneDock({
    super.key,
    required this.selected,
    required this.onSelected,
    required this.destinations,
    this.embedded = false,
  });

  final int selected;
  final ValueChanged<int> onSelected;
  final List<PhoneDockDestination> destinations;

  /// When true the parent already paints the shared [GlassBar] and safe area.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Row(
        children: [
          for (var i = 0; i < destinations.length; i++)
            Expanded(
              child: _DockItem(
                destination: destinations[i],
                selected: selected == i,
                onTap: () => onSelected(i),
              ),
            ),
        ],
      ),
    );
    if (embedded) return row;
    return GlassBar(
      border: Border(top: BorderSide(color: context.subtleBorder)),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 6),
        child: row,
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final PhoneDockDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final duration = AppMotion.resolve(context, AppMotion.normal);
    final color = selected ? accent : context.neutral(0.5);
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: duration,
          curve: AppMotion.curve,
          height: 48,
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(alpha: 0.18),
                      AppColors.accentAlt.withValues(alpha: 0.10),
                    ],
                  )
                : null,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.18)
                  : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedScale(
                scale: selected ? 1.06 : 1,
                duration: duration,
                curve: AppMotion.curve,
                child: Icon(
                  selected ? destination.selectedIcon : destination.icon,
                  size: 21,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              AnimatedDefaultTextStyle(
                duration: duration,
                curve: AppMotion.curve,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
                child: Text(destination.label),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
