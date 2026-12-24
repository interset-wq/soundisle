import 'dart:io';

import 'package:flutter/services.dart';

/// Keeps Android alive while the embedded Go core is running downloads or
/// exports in the background. No-op on other platforms.
class BackgroundWorkService {
  BackgroundWorkService._();

  static const MethodChannel _channel = MethodChannel(
    'app.soundisle/background',
  );
  static bool _active = false;
  static String _title = '';
  static String _text = '';
  static bool _downloadsActive = false;
  static bool _exportsActive = false;

  static Future<void> setDownloadsActive(int count, {String? detail}) async {
    _downloadsActive = count > 0;
    await _sync(detail: detail);
  }

  static Future<void> setExportsActive(int count, {String? detail}) async {
    _exportsActive = count > 0;
    await _sync(detail: detail);
  }

  static Future<void> _sync({String? detail}) async {
    final active = _downloadsActive || _exportsActive;
    final parts = <String>[];
    if (_downloadsActive) parts.add('下载进行中');
    if (_exportsActive) parts.add('导出进行中');
    final text =
        detail ??
        (parts.isEmpty ? '下载或导出进行中，离开应用后会继续' : '${parts.join('，')}，可返回应用查看进度');
    await setActive(active: active, title: '声屿正在后台处理任务', text: text);
  }

  static Future<void> setActive({
    required bool active,
    String title = '声屿正在处理任务',
    String text = '下载或导出进行中，离开应用后会继续',
  }) async {
    if (!Platform.isAndroid) return;
    if (_active == active && _title == title && _text == text) return;
    _active = active;
    _title = title;
    _text = text;
    try {
      await _channel.invokeMethod<bool>('setActive', {
        'active': active,
        'title': title,
        'text': text,
      });
    } on MissingPluginException {
      // Tests and unsupported platforms.
    } on PlatformException {
      // Keep the task running in-process even if notification setup fails.
    }
  }
}
