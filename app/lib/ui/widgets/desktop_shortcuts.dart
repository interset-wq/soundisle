import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/player_controller.dart';
import '../../core/window_actions.dart';
import '../theme.dart';

/// One row in the shortcut help dialog.
class DesktopShortcut {
  const DesktopShortcut(this.keys, this.action);

  final String keys;
  final String action;
}

const List<DesktopShortcut> desktopShortcuts = [
  DesktopShortcut('空格', '播放 / 暂停'),
  DesktopShortcut('Ctrl + ← / →', '上一首 / 下一首'),
  DesktopShortcut('Ctrl + F 或 /', '搜索'),
  DesktopShortcut('Ctrl + P', '展开 / 收起播放队列'),
  DesktopShortcut('Ctrl + 1…4', '切换 首页 / 搜索 / 音乐库 / 设置'),
  DesktopShortcut('Alt + ←', '返回上一页'),
  DesktopShortcut('F11', '进入 / 退出全屏'),
  DesktopShortcut('? 或 F1', '打开这份快捷键列表'),
  DesktopShortcut('Esc', '结束输入 / 关闭详情页 / 退出全屏'),
  DesktopShortcut('媒体键', '播放暂停 / 上一首 / 下一首 / 停止'),
];

/// Desktop-only keyboard shortcuts.
///
/// Purely additive: when the focus is inside a text field, typing keys are
/// ignored so spaces and arrows still edit the field normally.
class DesktopShortcuts extends StatelessWidget {
  const DesktopShortcuts({
    super.key,
    required this.child,
    required this.onSearch,
    required this.onBack,
    required this.onSelectTab,
    this.onToggleQueue,
  });

  final Widget child;
  final VoidCallback onSearch;
  final VoidCallback onBack;
  final void Function(int index) onSelectTab;
  final VoidCallback? onToggleQueue;

  @override
  Widget build(BuildContext context) {
    final player = context.read<PlayerController>();
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) => _handleKey(context, player, event),
      child: child,
    );
  }

  KeyEventResult _handleKey(
    BuildContext context,
    PlayerController player,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final command = keyboard.isControlPressed || keyboard.isMetaPressed;
    final editing = _isEditing();

    if (key == LogicalKeyboardKey.escape) {
      if (editing) {
        FocusManager.instance.primaryFocus?.unfocus();
      } else if (fullscreenState.value) {
        // Leave fullscreen first; a second Esc then navigates back.
        unawaited(setFullscreen(false));
      } else {
        onBack();
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.f11) {
      unawaited(toggleFullscreen());
      return KeyEventResult.handled;
    }

    // Typing "?" (Shift+/) or F1 opens the shortcut list anywhere outside a
    // text field, so the list is discoverable without visiting settings.
    if (!editing &&
        (key == LogicalKeyboardKey.f1 ||
            (key == LogicalKeyboardKey.slash && keyboard.isShiftPressed))) {
      unawaited(showDesktopShortcutHelp(context));
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay) {
      unawaited(player.toggle());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(player.next());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(player.previous());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaStop) {
      unawaited(player.stop());
      return KeyEventResult.handled;
    }

    if (command && key == LogicalKeyboardKey.keyF && !editing) {
      onSearch();
      return KeyEventResult.handled;
    }
    if (command && key == LogicalKeyboardKey.keyP && !editing) {
      final toggle = onToggleQueue;
      if (toggle != null) {
        toggle();
        return KeyEventResult.handled;
      }
    }
    if (command && _tabIndex(key) != null) {
      onSelectTab(_tabIndex(key)!);
      return KeyEventResult.handled;
    }
    if (keyboard.isAltPressed && key == LogicalKeyboardKey.arrowLeft) {
      onBack();
      return KeyEventResult.handled;
    }

    // Everything below is a plain key and must not steal typing or shortcuts
    // owned by the focused widget (for example Space on a focused button).
    if (editing) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.space) {
      unawaited(player.toggle());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.slash && !command) {
      onSearch();
      return KeyEventResult.handled;
    }
    if (command && key == LogicalKeyboardKey.arrowRight) {
      unawaited(player.next());
      return KeyEventResult.handled;
    }
    if (command && key == LogicalKeyboardKey.arrowLeft) {
      unawaited(player.previous());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  int? _tabIndex(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1) return 0;
    if (key == LogicalKeyboardKey.digit2) return 1;
    if (key == LogicalKeyboardKey.digit3) return 2;
    if (key == LogicalKeyboardKey.digit4) return 3;
    return null;
  }

  /// True while a text field owns the focus, so typing is never swallowed.
  bool _isEditing() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    if (context.widget is EditableText) return true;
    return context.findAncestorStateOfType<EditableTextState>() != null;
  }
}

Future<void> showDesktopShortcutHelp(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('键盘快捷键'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final shortcut in desktopShortcuts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        shortcut.action,
                        style: const TextStyle(fontSize: 13.5),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: dialogContext.neutral(0.06),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: dialogContext.subtleBorder,
                        ),
                      ),
                      child: Text(
                        shortcut.keys,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: dialogContext.neutral(0.72),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}
