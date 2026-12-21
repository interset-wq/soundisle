import 'dart:convert';
import 'dart:io';

/// 发布清单里的一个安装包。
class UpdateAsset {
  const UpdateAsset({required this.url, this.size, this.sha256});

  final String url;

  /// 发布时算好的字节数，用来校验下载是否完整。
  final int? size;

  /// 小写十六进制 SHA-256，没有就当只有大小可校验。
  final String? sha256;
}

/// `update.json`：跟着正式 Release 一起发布的更新清单。
///
/// 为什么不用 GitHub API：接口不带资产摘要，也常常限流，而且 `size` 只有拉完
/// 才知道对不对。清单由 CI 在打包时按文件算好 size 与 sha256，客户端拿到就能
/// 逐字节校验。这份格式与 myMusic 的 `update.json` 同一个思路，字段名不同。
///
/// ```json
/// {
///   "schema": "soundisle.update/v1",
///   "channel": "stable",
///   "versionCode": 14,
///   "versionName": "1.0.13",
///   "tag": "v1.0.13",
///   "publishedAt": "2026-12-15T12:00:00Z",
///   "assets": {
///     "android-arm64": {"url": "...", "size": 40274944, "sha256": "..."},
///     "windows-x64": {"url": "...", "size": 29183741, "sha256": "..."}
///   },
///   "notes": ["第一行", "第二行"]
/// }
/// ```
class UpdateManifest {
  const UpdateManifest({
    required this.versionCode,
    required this.versionName,
    required this.tag,
    required this.publishedAt,
    required this.assets,
    required this.notes,
    this.channel = 'stable',
  });

  static const schema = 'soundisle.update/v1';

  /// 构建号，和 pubspec 里的 `+14` 是同一个数，也是 Android 的 versionCode。
  final int versionCode;
  final String versionName;
  final String tag;
  final String publishedAt;
  final String channel;

  /// 平台键到安装包的映射，键形如 `android-arm64`、`windows-x64`。
  final Map<String, UpdateAsset> assets;

  /// 发布说明，一行一条。
  final List<String> notes;

  /// 解析失败一律返回 null，好让调用方继续试下一条线路。
  static UpdateManifest? tryParse(String body) {
    final decoded = _decode(body);
    if (decoded == null) return null;
    if (decoded['schema'] != schema) return null;
    final versionName = (decoded['versionName'] as String? ?? '').trim();
    if (versionName.isEmpty) return null;
    final versionCode = _asInt(decoded['versionCode']) ?? 0;
    final assets = <String, UpdateAsset>{};
    final rawAssets = decoded['assets'];
    if (rawAssets is Map) {
      for (final entry in rawAssets.entries) {
        final key = '${entry.key}'.trim().toLowerCase();
        final value = entry.value;
        if (key.isEmpty || value is! Map) continue;
        final url = (value['url'] as String? ?? '').trim();
        if (url.isEmpty) continue;
        assets[key] = UpdateAsset(
          url: url,
          size: _asInt(value['size']),
          sha256: _normalizeDigest(value['sha256']),
        );
      }
    }
    if (assets.isEmpty) return null;
    final notes = <String>[
      for (final line in (decoded['notes'] as List<dynamic>? ?? const []))
        if ('$line'.trim().isNotEmpty) '$line'.trim(),
    ];
    return UpdateManifest(
      versionCode: versionCode,
      versionName: versionName,
      tag: (decoded['tag'] as String? ?? '').trim(),
      publishedAt: (decoded['publishedAt'] as String? ?? '').trim(),
      channel: (decoded['channel'] as String? ?? 'stable').trim(),
      assets: assets,
      notes: notes,
    );
  }

  /// 当前平台该用的安装包，优先精确到架构，再退到通用包。
  UpdateAsset? assetFor({
    required bool android,
    required bool windows,
    required bool linux,
    required bool arm64,
    bool macos = false,
    bool ios = false,
  }) {
    final keys = android
        ? [if (arm64) 'android-arm64', 'android-universal', 'android']
        : windows
        ? ['windows-x64', 'windows']
        : linux
        ? ['linux-x64', 'linux']
        : macos
        ? ['macos', 'macos-universal']
        : ios
        ? ['ios']
        : const <String>[];
    for (final key in keys) {
      final asset = assets[key];
      if (asset != null) return asset;
    }
    return null;
  }

  static Map<String, dynamic>? _decode(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  /// `sha256:` 前缀或大写都收下，统一成小写十六进制；明显不像摘要的丢掉。
  static String? _normalizeDigest(Object? value) {
    if (value is! String) return null;
    var text = value.trim().toLowerCase();
    if (text.startsWith('sha256:')) text = text.substring('sha256:'.length);
    if (text.length != 64) return null;
    if (!text.codeUnits.every(_isHex)) return null;
    return text;
  }

  static bool _isHex(int unit) =>
      (unit >= 48 && unit <= 57) || (unit >= 97 && unit <= 102);
}

/// 平台键，给测试和日志用。
String platformAssetKey({
  required bool android,
  required bool windows,
  required bool linux,
  required bool arm64,
  bool macos = false,
  bool ios = false,
}) {
  if (android) return arm64 ? 'android-arm64' : 'android-universal';
  if (windows) return 'windows-x64';
  if (linux) return 'linux-x64';
  if (macos) return 'macos';
  if (ios) return 'ios';
  return 'unknown';
}

/// 当前是否 64 位 ARM，用来在安卓上挑 arm64 包。
bool get isArm64 =>
    Platform.version.contains('arm64') ||
    Platform.environment['PROCESSOR_ARCHITECTURE']?.toLowerCase() == 'arm64';
