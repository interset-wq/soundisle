import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_state.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'backup_card.dart';
import 'settings_nav.dart';
import 'settings_widgets.dart';

/// 通用：主题、强调色与点击行为。
class GeneralSection extends StatelessWidget {
  const GeneralSection({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final mode = switch (app.settings.themeMode) {
      'light' => 'light',
      'dark' => 'dark',
      _ => 'system',
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsPaneHeader(
          icon: Icons.palette_outlined,
          title: '通用',
          subtitle: '外观与交互。改动立即生效，不需要保存。',
          action: TextButton.icon(
            onPressed: () async {
              await app.setThemeMode('system');
              await app.setTapSongOpensPlayer(true);
              await app.setAccentFromCover(false);
              if (context.mounted) {
                showAppSnack(context, '已恢复默认外观与交互');
              }
            },
            icon: const Icon(Icons.restart_alt_rounded, size: 15),
            label: const Text('重置本页'),
            style: TextButton.styleFrom(
              foregroundColor: context.neutral(0.48),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: const Size(0, 34),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        SettingsAnchor(
          id: 'theme',
          child: SettingsSectionCard(
            icon: Icons.contrast_rounded,
            title: '外观',
            subtitle: '主题预览展示列表页的实际配色，选中后立即生效',
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: _ThemePicker(
                  value: mode,
                  onChanged: (value) => app.setThemeMode(value),
                ),
              ),
              SettingsAnchor(
                id: 'accent_cover',
                child: SettingsSwitchRow(
                  title: '强调色跟随封面',
                  subtitle: '切歌时从专辑封面取色，播到没有封面的歌回到默认配色',
                  value: app.accentFromCover,
                  onChanged: app.setAccentFromCover,
                ),
              ),
            ],
          ),
        ),
        SettingsAnchor(
          id: 'tap_song_player',
          child: SettingsSectionCard(
            icon: Icons.touch_app_outlined,
            title: '交互',
            subtitle: '点击一首歌之后发生什么',
            children: [
              SettingsSwitchRow(
                title: '点歌后进入播放页',
                subtitle: '关闭后点歌只开始播放，停留在当前列表',
                value: app.tapSongOpensPlayer,
                onChanged: app.setTapSongOpensPlayer,
              ),
            ],
          ),
        ),
        SettingsAnchor(id: 'backup', child: const BackupCard()),
        const SizedBox(height: 24),
      ],
    );
  }
}

/// Three preview cards instead of a segmented button: the point is to show what
/// each mode actually looks like, not just name it.
class _ThemePicker extends StatelessWidget {
  const _ThemePicker({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // A phone is 320-380dp wide inside the card, so the previews stay side
        // by side and simply get shorter; the preview is a thumbnail, not a
        // screenshot.
        final narrow = constraints.maxWidth < 400;
        final cards = <Widget>[
          _ThemeCard(
            label: '跟随系统',
            icon: Icons.brightness_auto_rounded,
            compact: narrow,
            selected: value == 'system',
            onTap: () => onChanged('system'),
            preview: const Row(
              children: [
                Expanded(child: _MiniWindow.light()),
                SizedBox(width: 1),
                Expanded(child: _MiniWindow.dark()),
              ],
            ),
          ),
          _ThemeCard(
            label: '浅色',
            icon: Icons.light_mode_rounded,
            compact: narrow,
            selected: value == 'light',
            onTap: () => onChanged('light'),
            preview: const _MiniWindow.light(),
          ),
          _ThemeCard(
            label: '深色',
            icon: Icons.dark_mode_rounded,
            compact: narrow,
            selected: value == 'dark',
            onTap: () => onChanged('dark'),
            preview: const _MiniWindow.dark(),
          ),
        ];
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) SizedBox(width: narrow ? 8 : 12),
              Expanded(child: cards[i]),
            ],
          ],
        );
      },
    );
  }
}

class _ThemeCard extends StatelessWidget {
  const _ThemeCard({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    required this.preview,
    this.compact = false,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final Widget preview;

  /// Shorter thumbnail and label, for three-per-row phone widths.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final motion = AppMotion.resolve(context, AppMotion.normal);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: motion,
                  curve: AppMotion.curve,
                  height: compact ? 58 : 76,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(
                      color: selected ? accent : context.subtleBorder,
                      width: selected ? 2 : 1,
                    ),
                    boxShadow: selected
                        ? [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.2),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      preview,
                      if (selected)
                        Positioned(
                          top: 6,
                          right: 6,
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              gradient: context.accentGradient,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.35),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: Colors.white,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 14,
                        color: selected ? accent : context.neutral(0.46),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: selected ? accent : context.neutral(0.62),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tiny abstract list page: a sidebar strip, a top bar and a content card.
class _MiniWindow extends StatelessWidget {
  const _MiniWindow.dark()
    : _background = AppColors.darkBackground,
      _surface = AppColors.darkRaised,
      _card = AppColors.darkRaised2,
      _ink = const Color(0xFFFFFFFF);

  const _MiniWindow.light()
    : _background = AppColors.lightBackground,
      _surface = AppColors.lightSurface,
      _card = AppColors.lightSurface,
      _ink = const Color(0xFF171B28);

  final Color _background;
  final Color _surface;
  final Color _card;
  final Color _ink;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _background,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 12,
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 6),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          AppColors.defaultAccent,
                          AppColors.defaultAccentAlt,
                        ],
                      ),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Container(
                    width: 6,
                    height: 2,
                    decoration: BoxDecoration(
                      color: AppColors.defaultAccent,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Container(
                    width: 6,
                    height: 2,
                    decoration: BoxDecoration(
                      color: _ink.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 5),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 3,
                          decoration: BoxDecoration(
                            color: _ink.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        width: 12,
                        height: 5,
                        decoration: BoxDecoration(
                          color: _surface,
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(
                            color: _ink.withValues(alpha: 0.08),
                            width: 0.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(5, 5, 5, 4),
                      decoration: BoxDecoration(
                        color: _card,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: _ink.withValues(alpha: 0.07),
                          width: 0.5,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _bar(
                            widthFactor: 0.52,
                            color: AppColors.defaultAccent,
                            height: 3.5,
                          ),
                          const SizedBox(height: 4),
                          _bar(
                            widthFactor: 0.92,
                            color: _ink.withValues(alpha: 0.2),
                          ),
                          const SizedBox(height: 3.5),
                          _bar(
                            widthFactor: 0.72,
                            color: _ink.withValues(alpha: 0.2),
                          ),
                          const SizedBox(height: 3.5),
                          _bar(
                            widthFactor: 0.82,
                            color: _ink.withValues(alpha: 0.14),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bar({
    required double widthFactor,
    required Color color,
    double height = 2.5,
  }) {
    return FractionallySizedBox(
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(height / 2),
        ),
      ),
    );
  }
}
