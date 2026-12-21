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
  DesktopShortcut('- / =', '音量调低 / 调高'),
  DesktopShortcut('Ctrl + ← / →', '上一首 / 下一首'),
  DesktopShortcut('Ctrl + F 或 /', '搜索'),
  DesktopShortcut('Ctrl + P', '展开 / 收起播放队列'),
  DesktopShortcut('Ctrl + 1…5', '切换 榜单 / 我的 / 设置 / 歌单 / 工具'),
  DesktopShortcut('Alt + ←', '返回上一页'),
  DesktopShortcut('F11', '进入 / 退出全屏'),
  DesktopShortcut('? 或 F1', '打开这份快捷键列表'),
  DesktopShortcut('Esc', '结束输入 / 关闭详情页 / 退出全屏'),
  DesktopShortcut('媒体键', '播放暂停 / 上一首 / 下一首 / 停止'),
];

/// Desktop keyboard shortcuts.
///
/// The handler is installed on [HardwareKeyboard] rather than on a [Focus]
/// node: the now-playing page is pushed on the root navigator, above this
/// widget, so focus-based handling never saw those key presses. A global
/// handler covers every route while text fields keep priority through
/// [_isEditing].
class DesktopShortcuts extends StatefulWidget {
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
  State<DesktopShortcuts> createState() => _DesktopShortcutsState();
}

class _DesktopShortcutsState extends State<DesktopShortcuts> {
  late final PlayerController _player = context.read<PlayerController>();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;

  /// Returns true when the shortcut was consumed, which stops delivery to the
  /// focused widget.
  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final command = keyboard.isControlPressed || keyboard.isMetaPressed;
    final editing = _isEditing();

    if (key == LogicalKeyboardKey.escape) {
      if (editing) {
        FocusManager.instance.primaryFocus?.unfocus();
      } else if (_popupRouteFocused()) {
        // A dialog/sheet is on top: close it before touching fullscreen, so
        // one Esc is always one visible step.
        widget.onBack();
      } else if (fullscreenState.value) {
        // Leave fullscreen first; a second Esc then navigates back.
        unawaited(setFullscreen(false));
      } else {
        widget.onBack();
      }
      return true;
    }

    if (key == LogicalKeyboardKey.f11) {
      unawaited(toggleFullscreen());
      return true;
    }

    // Typing "?" (Shift+/) or F1 opens the shortcut list anywhere outside a
    // text field, so the list is discoverable without visiting settings.
    if (!editing &&
        (key == LogicalKeyboardKey.f1 ||
            (key == LogicalKeyboardKey.slash && keyboard.isShiftPressed))) {
      // Never stack a second help dialog on top of an open dialog or sheet.
      if (!_popupRouteFocused()) {
        unawaited(showDesktopShortcutHelp(context));
      }
      return true;
    }

    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay) {
      unawaited(_player.toggle());
      return true;
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      unawaited(_player.next());
      return true;
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      unawaited(_player.previous());
      return true;
    }
    if (key == LogicalKeyboardKey.mediaStop) {
      unawaited(_player.stop());
      return true;
    }

    // Volume keys follow MusicPlayer2: `-` quieter, `=` (Shift + `=`) louder.
    // They work wherever focus is, as long as no text field is typing.
    if (!editing &&
        (key == LogicalKeyboardKey.equal ||
            key == LogicalKeyboardKey.numpadAdd)) {
      _nudgeVolume(0.05);
      return true;
    }
    if (!editing &&
        (key == LogicalKeyboardKey.minus ||
            key == LogicalKeyboardKey.numpadSubtract)) {
      _nudgeVolume(-0.05);
      return true;
    }

    if (command && key == LogicalKeyboardKey.keyF && !editing) {
      widget.onSearch();
      return true;
    }
    if (command && key == LogicalKeyboardKey.keyP && !editing) {
      final toggle = widget.onToggleQueue;
      if (toggle != null) {
        toggle();
        return true;
      }
    }
    if (command && _tabIndex(key) != null) {
      widget.onSelectTab(_tabIndex(key)!);
      return true;
    }
    if (keyboard.isAltPressed && key == LogicalKeyboardKey.arrowLeft) {
      widget.onBack();
      return true;
    }

    // Everything below is a plain key and must not steal typing or shortcuts
    // owned by the focused widget (for example Space on a focused button).
    if (editing) return false;
    // Nothing focused means the root scope has focus, which is the normal
    // state after clicking around. A real control (dialog button, list) keeps
    // its own Space handling.
    final focused = FocusManager.instance.primaryFocus;
    final rootFocused =
        focused == null || focused == FocusManager.instance.rootScope;

    if (rootFocused && key == LogicalKeyboardKey.space) {
      unawaited(_player.toggle());
      return true;
    }
    if (rootFocused && key == LogicalKeyboardKey.slash && !command) {
      widget.onSearch();
      return true;
    }
    if (command && key == LogicalKeyboardKey.arrowRight) {
      unawaited(_player.next());
      return true;
    }
    if (command && key == LogicalKeyboardKey.arrowLeft) {
      unawaited(_player.previous());
      return true;
    }
    return false;
  }

  /// Steps the volume by [delta] (0…1) and keeps it inside the slider range.
  /// The engine call is fire-and-forget so a slow audio backend cannot block
  /// key handling.
  void _nudgeVolume(double delta) {
    unawaited(_player.setVolume((_player.volume + delta).clamp(0.0, 1.0)));
  }

  int? _tabIndex(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit1) return 0;
    if (key == LogicalKeyboardKey.digit2) return 1;
    if (key == LogicalKeyboardKey.digit3) return 2;
    if (key == LogicalKeyboardKey.digit4) return 3;
    if (key == LogicalKeyboardKey.digit5) return 4;
    return null;
  }

  /// True when a dialog or sheet sits above the content. Global keys must not
  /// stack another dialog or navigate underneath it.
  bool _popupRouteFocused() {
    if (_shortcutHelpOpen) return true;
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    return ModalRoute.of(context) is PopupRoute;
  }

  /// True while a text field owns the focus, so typing is never swallowed.
  bool _isEditing() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    if (context.widget is EditableText) return true;
    return context.findAncestorStateOfType<EditableTextState>() != null;
  }
}

/// Guard so the help can never stack on itself, whatever opened it (global
/// `?`/`F1`, the settings entry, or the sidebar entry).
bool _shortcutHelpOpen = false;

Future<void> showDesktopShortcutHelp(BuildContext context) async {
  if (_shortcutHelpOpen) return;
  _shortcutHelpOpen = true;
  try {
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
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
  } finally {
    _shortcutHelpOpen = false;
  }
}
