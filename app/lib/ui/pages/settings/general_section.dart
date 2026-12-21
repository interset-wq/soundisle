import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/app_state.dart';
import '../../../core/auto_launch.dart';
import '../../../core/desktop_lyrics.dart';
import '../../theme.dart';
import '../../widgets/desktop_shortcuts.dart';
import 'about_section.dart';
import 'settings_widgets.dart';

/// 通用：主题与点击行为。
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
          title: '通用',
          subtitle: '外观与交互。改动立即生效，不需要保存。',
          action: TextButton(
            onPressed: () async {
              await app.setThemeMode('system');
              await app.setTapSongOpensPlayer(true);
              await app.setAccentFromCover(false);
            },
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Text(
              '重置本页',
              style: TextStyle(fontSize: 11.5, color: context.neutral(0.45)),
            ),
          ),
        ),
        const SizedBox(height: 18),
        SettingsSectionCard(
          title: '外观',
          subtitle: '主题。预览里的小窗口就是列表页的实际配色',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 14),
              child: _ThemePicker(
                value: mode,
                onChanged: (value) => app.setThemeMode(value),
              ),
            ),
            SettingsSwitchRow(
              title: '强调色跟随封面',
              subtitle: '切歌时从专辑封面取色，播到没有封面的歌回到青色',
              value: app.accentFromCover,
              onChanged: app.setAccentFromCover,
            ),
          ],
        ),
        SettingsSectionCard(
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
        const SettingsNote(
          '列表密度、侧栏默认宽度还在设计，会随界面改版逐项加入，不加没有实际作用的开关。',
        ),
        if (Platform.isWindows) ...[
          const SizedBox(height: 24),
          SettingsSectionCard(
            title: '桌面',
            subtitle: 'Windows 桌面集成',
            children: [
              const _AutoLaunchSwitch(),
              const _DesktopLyricsSwitch(),
            ],
          ),
        ],
        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) ...[
          const SizedBox(height: 24),
          SettingsSectionCard(
            title: '键盘',
            subtitle: '任意页面都能用，不会打断正在播放的音乐',
            children: [
              SettingsRow(
                title: '键盘快捷键',
                subtitle: '按 ? 或 F1 查看全部，F11 全屏，Ctrl+F 搜索',
                trailing: const SettingsValue(text: '查看'),
                onTap: () => showDesktopShortcutHelp(context),
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        const AboutSection(),
        const SizedBox(height: 24),
      ],
    );
  }
}

/// 桌面歌词开关：监听控制器状态，悬浮窗自身被关闭时开关自动弹回。
class _DesktopLyricsSwitch extends StatelessWidget {
  const _DesktopLyricsSwitch();

  @override
  Widget build(BuildContext context) {
    final controller = DesktopLyricsController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return SettingsSwitchRow(
          title: '桌面歌词',
          subtitle: '屏幕底部悬浮显示当前歌词行，可拖动，置顶显示',
          value: controller.enabled,
          onChanged: (value) =>
              DesktopLyricsController.instance.setEnabled(value),
        );
      },
    );
  }
}

/// 开机自启开关：状态来自注册表 Run 键，启动时异步读取一次。
class _AutoLaunchSwitch extends StatefulWidget {
  const _AutoLaunchSwitch();

  @override
  State<_AutoLaunchSwitch> createState() => _AutoLaunchSwitchState();
}

class _AutoLaunchSwitchState extends State<_AutoLaunchSwitch> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    AutoLaunch.isEnabled().then((value) {
      if (mounted) setState(() => _enabled = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final value = _enabled;
    return SettingsSwitchRow(
      title: '开机自动启动',
      subtitle: '登录 Windows 后在后台自动运行，托盘里能看到播放状态',
      value: value ?? false,
      onChanged: value == null
          ? null
          : (enabled) async {
              final ok = await AutoLaunch.setEnabled(enabled);
              if (ok && mounted) setState(() => _enabled = enabled);
            },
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
        // A phone is 320-380dp wide inside the card, so stacking the three
        // previews used to fill a whole screen. They stay side by side and
        // simply get shorter; the preview is a thumbnail, not a screenshot.
        final narrow = constraints.maxWidth < 380;
        final cards = <Widget>[
          _ThemeCard(
            label: '跟随系统',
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
            compact: narrow,
            selected: value == 'light',
            onTap: () => onChanged('light'),
            preview: const _MiniWindow.light(),
          ),
          _ThemeCard(
            label: '深色',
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
              if (i > 0) SizedBox(width: narrow ? 8 : 10),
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
    required this.selected,
    required this.onTap,
    required this.preview,
    this.compact = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget preview;

  /// Shorter thumbnail and label, for three-per-row phone widths.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedContainer(
            duration: AppMotion.resolve(context, AppMotion.normal),
            curve: AppMotion.curve,
            height: compact ? 52 : 66,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: selected
                    ? AppColors.accent
                    : context.subtleBorder,
                width: selected ? 1.6 : 1,
              ),
            ),
            child: preview,
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? AppColors.accent : context.neutral(0.58),
                  ),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.check_circle_rounded,
                  size: 13,
                  color: AppColors.accent,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// Tiny abstract list page: a sidebar strip plus three rows, one accented.
class _MiniWindow extends StatelessWidget {
  const _MiniWindow.dark()
      : _background = AppColors.darkBackground,
        _surface = AppColors.darkRaised,
        _ink = const Color(0xFFFFFFFF);

  const _MiniWindow.light()
      : _background = AppColors.lightBackground,
        _surface = AppColors.lightSurface,
        _ink = const Color(0xFF171B28);

  final Color _background;
  final Color _surface;
  final Color _ink;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _background,
      child: Padding(
        padding: const EdgeInsets.all(7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 11,
              decoration: BoxDecoration(
                color: _surface,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Align(
                alignment: const Alignment(0, -0.6),
                child: Container(
                  width: 5,
                  height: 2,
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(1),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _bar(widthFactor: 0.52, color: AppColors.accent, height: 4),
                  const SizedBox(height: 6),
                  _bar(widthFactor: 0.9, color: _ink.withValues(alpha: 0.22)),
                  const SizedBox(height: 5),
                  _bar(widthFactor: 0.7, color: _ink.withValues(alpha: 0.22)),
                  const SizedBox(height: 5),
                  _bar(widthFactor: 0.82, color: _ink.withValues(alpha: 0.16)),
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
    double height = 3,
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