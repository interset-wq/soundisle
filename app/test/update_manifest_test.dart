import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/update_manifest.dart';

const _sha = '9f2c1a4b7e6d8035c41a2b9e7d6f50831c2a4b7e6d8035c41a2b9e7d6f50831c';

void main() {
  group('UpdateManifest.tryParse', () {
    test('reads version, assets and notes', () {
      final manifest = UpdateManifest.tryParse('''
{
  "schema": "soundisle.update/v1",
  "channel": "stable",
  "versionCode": 15,
  "versionName": "1.0.14",
  "tag": "v1.0.14",
  "publishedAt": "2026-12-15T12:00:00Z",
  "assets": {
    "android-arm64": {"url": "https://example.com/a.apk", "size": 40274944, "sha256": "$_sha"},
    "windows-x64": {"url": "https://example.com/w.zip", "size": 29183741}
  },
  "notes": ["修好了一个崩溃", "  ", "新增镜像线路"]
}
''');
      expect(manifest, isNotNull);
      expect(manifest!.versionCode, 15);
      expect(manifest.versionName, '1.0.14');
      expect(
        manifest.assets.keys,
        containsAll(['android-arm64', 'windows-x64']),
      );
      expect(manifest.assets['android-arm64']!.size, 40274944);
      expect(manifest.assets['android-arm64']!.sha256, _sha);
      expect(manifest.assets['windows-x64']!.sha256, isNull);
      expect(manifest.notes, ['修好了一个崩溃', '新增镜像线路']);
    });

    test('rejects a foreign schema so a mirror error page is not trusted', () {
      expect(
        UpdateManifest.tryParse(
          '{"schema":"mymusic.update","versionName":"9.9.9"}',
        ),
        isNull,
      );
      expect(UpdateManifest.tryParse('<html>404</html>'), isNull);
      expect(UpdateManifest.tryParse(''), isNull);
    });

    test('drops a malformed digest but keeps the asset', () {
      final manifest = UpdateManifest.tryParse('''
{
  "schema": "soundisle.update/v1",
  "versionCode": 15,
  "versionName": "1.0.14",
  "assets": {"android-arm64": {"url": "https://example.com/a.apk", "sha256": "abc"}}
}
''');
      expect(manifest!.assets['android-arm64']!.sha256, isNull);
      expect(
        manifest.assets['android-arm64']!.url,
        'https://example.com/a.apk',
      );
    });

    test('normalizes a sha256: prefix and upper case', () {
      final manifest = UpdateManifest.tryParse('''
{
  "schema": "soundisle.update/v1",
  "versionName": "1.0.14",
  "assets": {"windows-x64": {"url": "https://example.com/w.zip", "sha256": "sha256:${_sha.toUpperCase()}"}}
}
''');
      expect(manifest!.assets['windows-x64']!.sha256, _sha);
    });

    test('needs at least one usable asset', () {
      expect(
        UpdateManifest.tryParse(
          '{"schema":"soundisle.update/v1","versionName":"1.0.14","assets":{}}',
        ),
        isNull,
      );
    });
  });

  group('UpdateManifest.assetFor', () {
    const manifest = UpdateManifest(
      versionCode: 15,
      versionName: '1.0.14',
      tag: 'v1.0.14',
      publishedAt: '',
      notes: [],
      assets: {
        'android-arm64': UpdateAsset(url: 'a'),
        'windows-x64': UpdateAsset(url: 'w'),
        'macos': UpdateAsset(url: 'm'),
        'ios': UpdateAsset(url: 'i'),
      },
    );

    test('picks the platform entry', () {
      expect(
        manifest
            .assetFor(android: true, windows: false, linux: false, arm64: true)!
            .url,
        'a',
      );
      expect(
        manifest
            .assetFor(
              android: false,
              windows: true,
              linux: false,
              arm64: false,
            )!
            .url,
        'w',
      );
      expect(
        manifest
            .assetFor(
              android: false,
              windows: false,
              linux: false,
              arm64: true,
              macos: true,
            )!
            .url,
        'm',
      );
      expect(
        manifest
            .assetFor(
              android: false,
              windows: false,
              linux: false,
              arm64: true,
              ios: true,
            )!
            .url,
        'i',
      );
      expect(
        platformAssetKey(
          android: false,
          windows: false,
          linux: false,
          arm64: true,
          macos: true,
        ),
        'macos',
      );
      expect(
        platformAssetKey(
          android: false,
          windows: false,
          linux: false,
          arm64: true,
          ios: true,
        ),
        'ios',
      );
    });

    test('falls back to the universal APK when arm64 is missing', () {
      const manifest = UpdateManifest(
        versionCode: 16,
        versionName: '1.0.15',
        tag: 'v1.0.15',
        publishedAt: '',
        notes: [],
        assets: {'android-universal': UpdateAsset(url: 'u')},
      );
      expect(
        manifest
            .assetFor(android: true, windows: false, linux: false, arm64: true)!
            .url,
        'u',
      );
      expect(
        manifest
            .assetFor(
              android: true,
              windows: false,
              linux: false,
              arm64: false,
            )!
            .url,
        'u',
      );
    });

    test('prefers arm64 on arm64 and universal on other Android ABIs', () {
      const both = UpdateManifest(
        versionCode: 16,
        versionName: '1.0.15',
        tag: 'v1.0.15',
        publishedAt: '',
        notes: [],
        assets: {
          'android-arm64': UpdateAsset(url: 'a'),
          'android-universal': UpdateAsset(url: 'u'),
        },
      );
      expect(
        both
            .assetFor(android: true, windows: false, linux: false, arm64: true)!
            .url,
        'a',
      );
      expect(
        both
            .assetFor(
              android: true,
              windows: false,
              linux: false,
              arm64: false,
            )!
            .url,
        'u',
      );
    });

    test('returns null when the platform is missing', () {
      expect(
        manifest.assetFor(
          android: false,
          windows: false,
          linux: true,
          arm64: false,
        ),
        isNull,
      );
    });
  });
}
