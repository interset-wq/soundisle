import 'dart:io';

import 'package:flutter/foundation.dart';
// 0.6.0 moved the setup()/enable()/disable() API behind legacy.dart; the new
// nativeapi `LaunchAtLogin` export has no Windows Run-key setup equivalent yet.
import 'package:launch_at_startup/legacy.dart';

/// Windows auto-start via the registry Run key, surfaced as a settings toggle.
/// A no-op on other platforms and inside flutter tests.
class AutoLaunch {
  AutoLaunch._();

  static const _appName = 'soundisle';
  static bool _configured = false;

  static bool get supported => Platform.isWindows && !kIsWeb;

  static void _ensureConfigured() {
    if (_configured || !supported) return;
    // The portable zip launches soundisle.exe directly, so the resolved
    // executable is the correct Run-key target; arguments are not needed.
    launchAtStartup.setup(appName: _appName, appPath: Platform.resolvedExecutable);
    _configured = true;
  }

  /// Whether the registry entry currently exists.
  static Future<bool> isEnabled() async {
    if (!supported) return false;
    _ensureConfigured();
    try {
      return await launchAtStartup.isEnabled();
    } catch (error) {
      debugPrint('autoLaunch: isEnabled failed: $error');
      return false;
    }
  }

  /// Adds or removes the registry entry. Returns whether the change took.
  static Future<bool> setEnabled(bool value) async {
    if (!supported) return false;
    _ensureConfigured();
    try {
      return value ? await launchAtStartup.enable() : await launchAtStartup.disable();
    } catch (error) {
      debugPrint('autoLaunch: setEnabled($value) failed: $error');
      return false;
    }
  }
}
