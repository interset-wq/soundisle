import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// A published GitHub release, reduced to the fields the app needs.
class AppRelease {
  const AppRelease({
    required this.tag,
    required this.version,
    required this.name,
    required this.notes,
    required this.pageUrl,
    this.apkUrl,
    this.windowsUrl,
    this.linuxUrl,
  });

  /// Release tag as published, for example `v1.0.12`.
  final String tag;

  /// Tag without the leading `v`, for example `1.0.12`.
  final String version;

  final String name;
  final String notes;

  /// GitHub release page, always available.
  final String pageUrl;

  /// Direct download for the Android APK, when the release ships one.
  final String? apkUrl;

  /// Direct download for the Windows zip bundle, when present.
  final String? windowsUrl;

  /// Direct download for the Linux tarball/zip, when present.
  final String? linuxUrl;

  /// Asset matching the platform running the app, or null when the release
  /// does not ship that platform.
  String? get platformDownloadUrl {
    if (Platform.isAndroid) return apkUrl;
    if (Platform.isWindows) return windowsUrl;
    if (Platform.isLinux) return linuxUrl;
    return null;
  }

  /// Button label for [platformDownloadUrl], e.g. `下载 APK`.
  String get platformDownloadLabel {
    if (Platform.isAndroid) return '下载 APK';
    if (Platform.isWindows) return '下载 Windows 包';
    if (Platform.isLinux) return '下载 Linux 包';
    return '去下载';
  }

  /// One-line install hint shown under the release notes, empty when the
  /// release ships no asset for this platform.
  String get platformDownloadHint {
    if (platformDownloadUrl == null) return '';
    if (Platform.isAndroid) return '下载后打开 APK 即可覆盖安装，签名与当前版本一致。';
    if (Platform.isWindows) return '下载后解压覆盖旧目录即可，数据目录不受影响。';
    if (Platform.isLinux) return '下载后解压覆盖旧目录即可，数据目录不受影响。';
    return '';
  }

  factory AppRelease.fromJson(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String? ?? '').trim();
    final assets = json['assets'] as List<dynamic>? ?? const [];
    String? apkUrl;
    String? windowsUrl;
    String? linuxUrl;
    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      final name = (asset['name'] as String? ?? '').toLowerCase();
      final url = asset['browser_download_url'] as String?;
      if (url == null) continue;
      if (apkUrl == null && name.endsWith('.apk')) {
        apkUrl = url;
      } else if (windowsUrl == null && _isWindowsBundle(name)) {
        windowsUrl = url;
      } else if (linuxUrl == null && _isLinuxBundle(name)) {
        linuxUrl = url;
      }
    }
    return AppRelease(
      tag: tag,
      version: normalizeVersion(tag),
      name: (json['name'] as String? ?? tag).trim(),
      notes: (json['body'] as String? ?? '').trim(),
      pageUrl: (json['html_url'] as String? ??
              'https://github.com/interset-wq/soundisle/releases')
          .trim(),
      apkUrl: apkUrl,
      windowsUrl: windowsUrl,
      linuxUrl: linuxUrl,
    );
  }
}

/// True for assets like `soundisle-1.0.13-windows-x64.zip`.
bool _isWindowsBundle(String name) {
  return name.contains('windows') &&
      (name.endsWith('.zip') || name.endsWith('.msix'));
}

/// True for assets like `soundisle-1.0.13-linux-x64.tar.gz`.
bool _isLinuxBundle(String name) {
  return name.contains('linux') &&
      (name.endsWith('.zip') ||
          name.endsWith('.tar.gz') ||
          name.endsWith('.tgz') ||
          name.endsWith('.appimage'));
}

/// Removes a leading `v` and any build metadata from a version string.
///
/// `v1.0.12` becomes `1.0.12`; `1.0.12+13` becomes `1.0.12`.
String normalizeVersion(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  final cut = value.indexOf(RegExp(r'[+-]'));
  if (cut >= 0) value = value.substring(0, cut);
  return value.trim();
}

/// True when [candidate] is a strictly newer release than [current].
///
/// Both values may carry a `v` prefix or build metadata. Comparison is numeric
/// per dot-separated segment, so `1.0.10` is older than `1.0.12` and missing
/// segments count as zero.
bool isNewerVersion(String current, String candidate) {
  final left = normalizeVersion(current).split('.');
  final right = normalizeVersion(candidate).split('.');
  if (right.isEmpty || right.first.isEmpty) return false;
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final a = i < left.length ? int.tryParse(left[i]) ?? 0 : 0;
    final b = i < right.length ? int.tryParse(right[i]) ?? 0 : 0;
    if (b != a) return b > a;
  }
  return false;
}

/// Fetches the latest stable release from GitHub.
///
/// Only called when the user taps "check for updates", never on startup. A
/// short-lived cache keeps repeated taps from spending the unauthenticated
/// GitHub API quota.
class UpdateChecker {
  UpdateChecker({http.Client? client}) : _client = client ?? http.Client();

  static const latestUrl =
      'https://api.github.com/repos/interset-wq/soundisle/releases/latest';
  static const _cacheTtl = Duration(minutes: 10);

  static AppRelease? _cached;
  static DateTime? _cachedAt;

  final http.Client _client;

  Future<AppRelease?> latest() async {
    final cachedAt = _cachedAt;
    if (_cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _cacheTtl) {
      return _cached;
    }
    final response = await _client.get(
      Uri.parse(latestUrl),
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Soundisle',
      },
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'GitHub API returned ${response.statusCode}',
        Uri.parse(latestUrl),
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Unexpected release payload');
    }
    if (decoded['draft'] == true || decoded['prerelease'] == true) {
      return null;
    }
    final release = AppRelease.fromJson(decoded);
    if (release.version.isEmpty) return null;
    _cached = release;
    _cachedAt = DateTime.now();
    return release;
  }
}
