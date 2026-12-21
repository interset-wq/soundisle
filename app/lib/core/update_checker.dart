import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'update_manifest.dart';
import 'update_mirrors.dart';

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
    this.macosUrl,
    this.iosUrl,
    this.assetName,
    this.assetSize,
    this.assetDigest,
    this.versionCode,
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

  /// Direct download for the universal macOS disk image, when present.
  final String? macosUrl;

  /// Direct download for the unsigned iOS IPA, when present.
  final String? iosUrl;

  /// File name of the asset picked for this platform, e.g.
  /// `soundisle-1.0.14-windows-x64.zip`.
  final String? assetName;

  /// Declared byte size of that asset, when GitHub reports one.
  final int? assetSize;

  /// `sha256:<hex>` from the release asset digest, when GitHub reports one.
  /// GitHub only fills this in on newer releases; a missing digest just means
  /// the download is checked by size alone.
  final String? assetDigest;

  /// 构建号，只在来自 `update.json` 清单时有值。它和 pubspec 的 `+N`
  /// 是同一个数，比版本名更可靠：`1.0.9` 与 `1.0.10` 靠字符串比容易出错。
  final int? versionCode;

  /// 纯十六进制的小写 SHA-256，清单与 API 两条来源都归一到这个形状。
  String? get assetSha256 {
    final digest = assetDigest?.trim().toLowerCase();
    if (digest == null || digest.isEmpty) return null;
    final hex = digest.startsWith('sha256:')
        ? digest.substring('sha256:'.length)
        : digest;
    return hex.length == 64 ? hex : null;
  }

  /// Asset matching the platform running the app, or null when the release
  /// does not ship that platform.
  String? get platformDownloadUrl {
    if (Platform.isAndroid) return apkUrl;
    if (Platform.isWindows) return windowsUrl;
    if (Platform.isLinux) return linuxUrl;
    if (Platform.isMacOS) return macosUrl;
    // iOS apps cannot install an IPA from inside the app; link to Releases.
    return null;
  }

  /// File name to save [platformDownloadUrl] under.
  ///
  /// Falls back to the last URL segment so a release published without an
  /// `assets[].name` still lands on a sensible name.
  String get platformAssetName {
    final declared = (assetName ?? '').trim();
    if (declared.isNotEmpty) return declared;
    final url = platformDownloadUrl;
    if (url == null)
      return 'soundisle-${version.isNotEmpty ? version : 'update'}';
    final segment = Uri.tryParse(url)?.pathSegments.lastOrNull ?? '';
    return segment.isEmpty ? 'soundisle-$version' : segment;
  }

  /// Button label for [platformDownloadUrl], e.g. `下载 APK`.
  String get platformDownloadLabel {
    if (Platform.isAndroid) return '下载 APK';
    if (Platform.isWindows) return '下载 Windows 包';
    if (Platform.isLinux) return '下载 Linux 包';
    if (Platform.isMacOS) return '下载 macOS 版';
    return '去下载';
  }

  /// One-line install hint shown under the release notes, empty when the
  /// release ships no asset for this platform.
  String get platformDownloadHint {
    if (platformDownloadUrl == null) return '';
    if (Platform.isAndroid) return '下载并校验后直接唤起系统安装器。';
    if (Platform.isWindows) return '下载完成后解压覆盖旧目录即可，数据目录不受影响。';
    if (Platform.isLinux) return '下载完成后解压覆盖旧目录即可，数据目录不受影响。';
    if (Platform.isMacOS) return '下载完成后打开 DMG，将 Soundisle 拖入「应用程序」替换旧版本。';
    return '';
  }

  factory AppRelease.fromJson(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String? ?? '').trim();
    final assets = json['assets'] as List<dynamic>? ?? const [];
    String? apkUrl;
    var apkRank = 0;
    String? windowsUrl;
    String? linuxUrl;
    String? macosUrl;
    String? iosUrl;
    String? pickedName;
    int? pickedSize;
    String? pickedDigest;
    void pick(String name, String url, Object? size, Object? digest) {
      pickedName = name;
      pickedSize = size is int ? size : int.tryParse('${size ?? ''}');
      pickedDigest = digest is String && digest.isNotEmpty ? digest : null;
    }

    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      final rawName = (asset['name'] as String? ?? '');
      final name = rawName.toLowerCase();
      final url = asset['browser_download_url'] as String?;
      if (url == null) continue;
      if (name.endsWith('.apk')) {
        // Prefer arm64 on arm64 devices and the universal APK elsewhere. Older
        // releases only shipped an unsuffixed APK, which works everywhere.
        final arm64Apk = name.contains('arm64');
        final universalApk = name.contains('universal');
        final int rank;
        if (isArm64) {
          rank = arm64Apk ? 3 : (universalApk ? 2 : 1);
        } else {
          rank = universalApk ? 3 : (arm64Apk ? 1 : 2);
        }
        if (rank > apkRank) {
          apkRank = rank;
          apkUrl = url;
          if (Platform.isAndroid) {
            pick(rawName, url, asset['size'], asset['digest']);
          }
        }
      } else if (windowsUrl == null && _isWindowsBundle(name)) {
        windowsUrl = url;
        if (Platform.isWindows) {
          pick(rawName, url, asset['size'], asset['digest']);
        }
      } else if (linuxUrl == null && _isLinuxBundle(name)) {
        linuxUrl = url;
        if (Platform.isLinux) {
          pick(rawName, url, asset['size'], asset['digest']);
        }
      } else if (macosUrl == null && _isMacosBundle(name)) {
        macosUrl = url;
        if (Platform.isMacOS) {
          pick(rawName, url, asset['size'], asset['digest']);
        }
      } else if (iosUrl == null && _isIosBundle(name)) {
        iosUrl = url;
      }
    }
    return AppRelease(
      tag: tag,
      version: normalizeVersion(tag),
      name: (json['name'] as String? ?? tag).trim(),
      notes: (json['body'] as String? ?? '').trim(),
      pageUrl:
          (json['html_url'] as String? ??
                  'https://github.com/interset-wq/soundisle/releases')
              .trim(),
      apkUrl: apkUrl,
      windowsUrl: windowsUrl,
      linuxUrl: linuxUrl,
      macosUrl: macosUrl,
      iosUrl: iosUrl,
      assetName: pickedName,
      assetSize: pickedSize,
      assetDigest: pickedDigest,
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

/// True for assets like `soundisle-macos.dmg`.
bool _isMacosBundle(String name) {
  return name.contains('macos') && name.endsWith('.dmg');
}

/// True for assets like `soundisle-ios.ipa`.
bool _isIosBundle(String name) {
  return name.contains('ios') && name.endsWith('.ipa');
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

/// True when [release] is strictly newer than what is installed.
///
/// 构建号优先：清单里的 `versionCode` 与 `PackageInfo.buildNumber` 是同一个
/// 数，比版本名可靠（`1.0.10` 与 `1.0.9` 这种十位数比较不会翻车）。任一侧
/// 缺失时才退回版本名逐段比较。
bool isNewerRelease({
  required String currentName,
  int? currentBuild,
  required AppRelease release,
}) {
  final next = release.versionCode;
  if (next != null && next > 0 && currentBuild != null && currentBuild > 0) {
    return next > currentBuild;
  }
  return isNewerVersion(currentName, release.version);
}

/// 把清单折成界面用的 [AppRelease]。
///
/// 清单只保证当前平台那一项，其余平台留空——界面本来也只展示当前平台的
/// 安装包大小与校验信息。
AppRelease? releaseFromManifest(UpdateManifest manifest) {
  if (manifest.versionName.isEmpty) return null;
  final asset = manifest.assetFor(
    android: Platform.isAndroid,
    windows: Platform.isWindows,
    linux: Platform.isLinux,
    arm64: isArm64,
    macos: Platform.isMacOS,
  );
  if (asset == null) return null;
  final tag = manifest.tag.isEmpty ? 'v${manifest.versionName}' : manifest.tag;
  final name = Uri.tryParse(asset.url)?.pathSegments.lastOrNull ?? '';
  return AppRelease(
    tag: tag,
    version: normalizeVersion(manifest.versionName),
    name: manifest.versionName,
    notes: manifest.notes.join('\n'),
    pageUrl: 'https://github.com/interset-wq/soundisle/releases/tag/$tag',
    apkUrl: Platform.isAndroid ? asset.url : null,
    windowsUrl: Platform.isWindows ? asset.url : null,
    linuxUrl: Platform.isLinux ? asset.url : null,
    macosUrl: Platform.isMacOS ? asset.url : null,
    assetName: name.isEmpty ? null : name,
    assetSize: asset.size,
    assetDigest: asset.sha256 == null ? null : 'sha256:${asset.sha256}',
    versionCode: manifest.versionCode > 0 ? manifest.versionCode : null,
  );
}

/// 拉取最新正式版本。
///
/// 来源有两条，顺序固定：
///
/// 1. `releases/latest/download/update.json`——CI 打包时算好的清单，带 size
///    与 sha256，也不占 API 配额。这是 myMusic 用的方式，最可靠。
/// 2. GitHub Release API——清单还没发布（旧版本）或清单损坏时兜底。
///
/// 两条路都按镜像列表逐条换线：`api.github.com` 与 `github.com` 在国内经常
/// 超时，单独一条直连会让大多数人根本查不到更新。
class UpdateChecker {
  UpdateChecker({http.Client? client}) : _client = client ?? http.Client();

  static const latestUrl =
      'https://api.github.com/repos/interset-wq/soundisle/releases/latest';

  /// 清单地址：`/releases/latest/download/<asset>` 永远指向最新正式版。
  ///
  /// 构建时可以用 `--dart-define=SOUNDISLE_UPDATE_MANIFEST=<url>` 指到别处，
  /// 验证「发现新版本」这条链路时不必真的发一个版本。
  static const manifestUrl = String.fromEnvironment(
    'SOUNDISLE_UPDATE_MANIFEST',
    defaultValue: 'https://github.com/interset-wq/soundisle/releases/latest/download/update.json',
  );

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
    final fromManifest = await _fromManifest();
    if (fromManifest != null) {
      _cached = fromManifest;
      _cachedAt = DateTime.now();
      return fromManifest;
    }
    return _fromApi();
  }

  /// 逐条线路抓清单，谁先回来用谁；全部失败返回 null，交给 API 兜底。
  ///
  /// 并发而不是串行：七条线路排队试一遍，慢的时候要一分多钟才有结果，启动
  /// 检查等不起。清单只有几 KB，同时发几个请求的成本远小于让用户干等。
  Future<AppRelease?> _fromManifest() async {
    final candidates = updateUrlCandidates(manifestUrl);
    final completer = Completer<AppRelease?>();
    var pending = candidates.length;
    for (final candidate in candidates) {
      _tryManifest(candidate)
          .then((release) {
            if (release != null && !completer.isCompleted) {
              completer.complete(release);
            }
          })
          .whenComplete(() {
            pending -= 1;
            if (pending == 0 && !completer.isCompleted)
              completer.complete(null);
          });
    }
    if (pending == 0 && !completer.isCompleted) completer.complete(null);
    return completer.future;
  }

  Future<AppRelease?> _tryManifest(String candidate) async {
    try {
      final response = await _client
          .get(Uri.parse(candidate), headers: const {'User-Agent': 'Soundisle'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final manifest = UpdateManifest.tryParse(response.body);
      if (manifest == null) return null;
      return releaseFromManifest(manifest);
    } catch (_) {
      // 这条线路不通就换下一条；错误留给最后的 API 兜底统一报。
      return null;
    }
  }

  Future<AppRelease?> _fromApi() async {
    final candidates = updateUrlCandidates(latestUrl, forApi: true);
    Object? lastError;
    for (final candidate in candidates) {
      try {
        final release = await _fetch(Uri.parse(candidate));
        if (release != null) {
          _cached = release;
          _cachedAt = DateTime.now();
        }
        return release;
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? const SocketException('所有线路均不可用');
  }

  Future<AppRelease?> _fetch(Uri uri) async {
    final response = await _client
        .get(
          uri,
          headers: const {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'Soundisle',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      throw http.ClientException(
        'GitHub API returned ${response.statusCode}',
        uri,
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
    return release;
  }
}
