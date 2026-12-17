import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:system_tray/system_tray.dart';
// window_manager 0.7 moved its 0.5.x API (windowManager singleton,
// WindowOptions, WindowListener) behind legacy.dart; the nativeapi-based new
// API has no close interception yet, so the tray residency uses the legacy one.
import 'package:window_manager/legacy.dart';

import 'player_controller.dart';

/// Windows tray integration: a notification-area icon with a small menu and
/// "close minimises to the tray" background residency, the behaviour users
/// expect from a desktop music player. Call [init] once at startup. A no-op
/// on other platforms.
class DesktopTrayService with WindowListener {
  DesktopTrayService._();

  static final DesktopTrayService instance = DesktopTrayService._();

  static const _trayIconAsset = 'assets/tray_icon.ico';

  final SystemTray _tray = SystemTray();
  bool _trayReady = false;

  /// Prepares the main window for tray residency (intercept close) and adds
  /// the notification-area icon. Safe to call on non-Windows platforms; it
  /// just returns without doing anything.
  Future<void> init() async {
    if (!Platform.isWindows) return;

    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        // The runner already sizes and remembers the window; only the close
        // interception is set here.
        titleBarStyle: TitleBarStyle.normal,
      ),
      () async {
        await windowManager.show();
        await windowManager.setPreventClose(true);
      },
    );
    windowManager.addListener(this);

    try {
      _trayReady = await _tray.initSystemTray(
        title: '声屿',
        iconPath: _trayIconAsset,
        toolTip: '声屿',
      );
      if (!_trayReady) return;
      await _tray.setContextMenu([
        MenuItem(label: '显示主窗口', onClicked: showMainWindow),
        MenuItem(label: '退出', onClicked: quitApp),
      ]);
      // Left click (and double click) brings the window back.
      _tray.registerSystemTrayEventHandler((eventName) {
        if (eventName == 'leftMouseUp' || eventName == 'doubleClick') {
          showMainWindow();
        }
      });
      debugPrint('tray: registered');
    } catch (error) {
      debugPrint('tray: unavailable: $error');
    }
  }

  /// Shows and focuses the main window from the tray.
  Future<void> showMainWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }

  /// Keeps the hover tooltip in sync with the current track ("声屿 · 歌名").
  /// Attaches a guarded listener: the player notifies on every position tick,
  /// but only track changes reach the platform channel.
  void attach(PlayerController player) {
    if (!Platform.isWindows) return;
    var last = '';
    player.addListener(() {
      final name = player.current?.name ?? '';
      if (name == last) return;
      last = name;
      if (_trayReady) {
        _tray.setToolTip(name.isEmpty ? '声屿' : '声屿 · $name');
      }
    });
  }

  /// Exits the app for real from the tray menu. Turning the prevent-close
  /// flag off lets the destroy take effect; the tray icon is removed by the
  /// OS when the process exits.
  Future<void> quitApp() async {
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  @override
  void onWindowClose() async {
    // Background residency: closing the window keeps the player (and the
    // local Go core) alive in the tray instead of quitting.
    await windowManager.hide();
  }

  Future<void> dispose() async {
    if (!_trayReady) return;
    _trayReady = false;
    windowManager.removeListener(this);
  }
}
