import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/legacy.dart';

import 'theme.dart';

/// The floating desktop-lyrics bar, running in its own Flutter engine. The
/// main window pushes the current line over the window method channel; the
/// frame here is a dumb renderer that can be dragged anywhere on screen.
class DesktopLyricsOverlay extends StatefulWidget {
  const DesktopLyricsOverlay({super.key, required this.controller});

  final WindowController controller;

  @override
  State<DesktopLyricsOverlay> createState() => _DesktopLyricsOverlayState();
}

class _DesktopLyricsOverlayState extends State<DesktopLyricsOverlay> {
  String _text = '';
  String _song = '';

  @override
  void initState() {
    super.initState();
    widget.controller.setWindowMethodHandler(_handle);
  }

  Future<dynamic> _handle(MethodCall call) async {
    switch (call.method) {
      case 'updateLyric':
        if (!mounted) return null;
        setState(() {
          _text = call.arguments['text'] as String? ?? '';
          _song = call.arguments['song'] as String? ?? '';
        });
      case 'close':
        // The main window closed the overlay; exit this engine.
        await windowManager.destroy();
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final label = _text.isEmpty
        ? (_song.isEmpty ? '声屿 · 桌面歌词' : '♪ $_song')
        : _text;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: DragToMoveArea(
            child: _HoverBar(label: label, onClose: _close),
          ),
        ),
      ),
    );
  }

  /// The close button destroys this engine's window; the main window detects
  /// the dead channel on its next lyric push and flips the settings toggle.
  Future<void> _close() => windowManager.destroy();
}

/// Lyrics bar whose close button only appears while the mouse hovers it.
class _HoverBar extends StatefulWidget {
  const _HoverBar({required this.label, required this.onClose});

  final String label;
  final VoidCallback onClose;

  @override
  State<_HoverBar> createState() => _HoverBarState();
}

class _HoverBarState extends State<_HoverBar> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        constraints: const BoxConstraints(maxWidth: 720),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: _hovering ? 0.9 : 0.78),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
            // Fixed-width slot keeps the text centered whether or not the
            // button is showing.
            SizedBox(
              width: 26,
              child: _hovering
                  ? _CloseButton(onTap: widget.onClose)
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: '关闭桌面歌词',
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
      onPressed: onTap,
    );
  }
}

/// Style + top-most state for the overlay window. Called from the overlay's
/// main entry before [DesktopLyricsOverlay] runs.
Future<void> configureDesktopLyricsWindow() async {
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      size: Size(720, 64),
      titleBarStyle: TitleBarStyle.hidden,
      skipTaskbar: true,
      backgroundColor: Colors.transparent,
    ),
    () async {
      await windowManager.setAlwaysOnTop(true);
      await windowManager.setAlignment(Alignment.bottomCenter);
    },
  );
}
