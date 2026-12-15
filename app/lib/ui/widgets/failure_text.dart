import 'package:flutter/foundation.dart';

/// Turns a raw provider/transport error into one short line a listener can act
/// on. The core hands back Go error strings such as
/// `Post "https://music.163.com/weapi/…": dial tcp: lookup music.163.com: no
/// such host`, which is noise in a music app; the title above the note already
/// says what failed, so this only needs to say why.
///
/// Debug builds keep the raw text available through [rawFailureDetail] so a
/// report can still be filed with the exact message.
String friendlyFailure(Object? error) {
  if (error == null) return '音源暂时没有响应，稍后再试';
  final raw = error.toString();
  final lower = raw.toLowerCase();

  if (lower.contains('no such host') || lower.contains('lookup ')) {
    return '网络断开了，解析不到这个音源的服务器';
  }
  if (lower.contains('timeout') || lower.contains('deadline exceeded')) {
    return '音源响应太慢，超时了';
  }
  if (lower.contains('connection refused') ||
      lower.contains('connection reset') ||
      lower.contains('network is unreachable') ||
      lower.contains('connect: ')) {
    return '连不上这个音源的服务器';
  }
  if (lower.contains('certificate') || lower.contains('tls')) {
    return '和音源的安全连接失败了';
  }
  if (lower.contains('401') || lower.contains('403')) {
    return '需要登录才能看这个内容';
  }
  if (lower.contains('404')) return '这个内容在音源上已经没有了';
  if (lower.contains('429') || lower.contains('too many')) {
    return '请求太频繁，过一会儿再试';
  }
  if (lower.contains('500') ||
      lower.contains('502') ||
      lower.contains('503') ||
      lower.contains('504')) {
    return '音源服务器出故障了，稍后再试';
  }
  final firstLine = raw.split('\n').first.trim();
  // Never show a wall of text; one clipped line reads as a note, not a crash.
  return firstLine.length > 60 ? '${firstLine.substring(0, 60)}…' : firstLine;
}

/// Full error text for the debug-only detail row / copy action.
String rawFailureDetail(Object? error) => error?.toString() ?? '';

/// In debug builds the technical line is still printed, so `flutter run` shows
/// it without putting it on screen.
void debugLogFailure(String scope, Object? error) {
  if (kDebugMode && error != null) {
    debugPrint('[$scope] $error');
  }
}