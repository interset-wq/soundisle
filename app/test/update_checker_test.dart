import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/update_checker.dart';
import 'package:soundisle/core/update_manifest.dart';
import 'package:soundisle/core/update_mirrors.dart';

void main() {
  group('normalizeVersion', () {
    test('strips v prefix and build metadata', () {
      expect(normalizeVersion('v1.0.12'), '1.0.12');
      expect(normalizeVersion('1.0.12+13'), '1.0.12');
      expect(normalizeVersion(' V2.3.4-rc1 '), '2.3.4');
    });
  });

  group('isNewerVersion', () {
    test('compares numeric segments instead of strings', () {
      expect(isNewerVersion('1.0.11', '1.0.12'), isTrue);
      expect(isNewerVersion('1.0.12', '1.0.12'), isFalse);
      expect(isNewerVersion('1.0.12', '1.0.11'), isFalse);
      expect(isNewerVersion('1.0.9', 'v1.0.10'), isTrue);
    });

    test('treats missing segments as zero', () {
      expect(isNewerVersion('1.0', '1.0.1'), isTrue);
      expect(isNewerVersion('1.0.0', '1.0'), isFalse);
    });

    test('ignores build metadata on the installed version', () {
      expect(isNewerVersion('1.0.11+12', 'v1.0.12'), isTrue);
      expect(isNewerVersion('1.0.12+13', 'v1.0.12'), isFalse);
    });
  });

  group('AppRelease.fromJson', () {
    test('reads tag, notes and the APK asset', () {
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.12',
        'name': 'Soundisle 1.0.12',
        'body': 'Fix search and queue.',
        'html_url':
            'https://github.com/interset-wq/soundisle/releases/tag/v1.0.12',
        'assets': [
          {
            'name': 'apk-certs.txt',
            'browser_download_url': 'https://example.com/apk-certs.txt',
          },
          {
            'name': 'soundisle-android.apk',
            'browser_download_url': 'https://example.com/soundisle.apk',
          },
        ],
      });
      expect(release.tag, 'v1.0.12');
      expect(release.version, '1.0.12');
      expect(release.notes, 'Fix search and queue.');
      expect(release.apkUrl, 'https://example.com/soundisle.apk');
    });

    test('falls back to the release page when no APK is attached', () {
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.13',
        'html_url': 'https://example.com/release',
        'assets': const [],
      });
      expect(release.apkUrl, isNull);
      expect(release.pageUrl, 'https://example.com/release');
    });

    test('picks the Windows and Linux bundles from a mixed release', () {
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.13',
        'html_url': 'https://example.com/release',
        'assets': [
          {
            'name': 'soundisle-1.0.13-android-arm64.apk',
            'browser_download_url': 'https://example.com/app.apk',
          },
          {
            'name': 'soundisle-1.0.13-windows-x64.zip',
            'browser_download_url': 'https://example.com/app-windows.zip',
          },
          {
            'name': 'soundisle-1.0.13-linux-x64.tar.gz',
            'browser_download_url': 'https://example.com/app-linux.tar.gz',
          },
          {
            'name': 'soundisle-macos.dmg',
            'browser_download_url': 'https://example.com/app-macos.dmg',
          },
          {
            'name': 'soundisle-ios.ipa',
            'browser_download_url': 'https://example.com/app-ios.ipa',
          },
          {
            'name': 'apk-certs.txt',
            'browser_download_url': 'https://example.com/apk-certs.txt',
          },
        ],
      });
      expect(release.apkUrl, 'https://example.com/app.apk');
      expect(release.windowsUrl, 'https://example.com/app-windows.zip');
      expect(release.linuxUrl, 'https://example.com/app-linux.tar.gz');
      expect(release.macosUrl, 'https://example.com/app-macos.dmg');
      expect(release.iosUrl, 'https://example.com/app-ios.ipa');
    });

    test('prefers arm64 on arm64 and universal on other Android ABIs', () {
      const arm64Url = 'https://example.com/soundisle-android-arm64.apk';
      const universalUrl =
          'https://example.com/soundisle-android-universal.apk';
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.15',
        'assets': [
          {
            'name': 'soundisle-android-universal.apk',
            'browser_download_url': universalUrl,
          },
          {
            'name': 'soundisle-android-arm64.apk',
            'browser_download_url': arm64Url,
          },
        ],
      });
      expect(release.apkUrl, isArm64 ? arm64Url : universalUrl);
    });

    test('ignores desktop assets with the wrong extension', () {
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.13',
        'assets': [
          {
            'name': 'soundisle-windows-notes.md',
            'browser_download_url': 'https://example.com/notes.md',
          },
        ],
      });
      expect(release.windowsUrl, isNull);
    });

    test('keeps asset name, size and digest for the running platform', () {
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.14',
        'assets': [
          {
            'name': 'soundisle-1.0.14-android-arm64.apk',
            'browser_download_url': 'https://example.com/app.apk',
            'size': 40274944,
            'digest': 'sha256:abc123',
          },
          {
            'name': 'soundisle-1.0.14-windows-x64.zip',
            'browser_download_url': 'https://example.com/app-windows.zip',
            'size': 29183741,
          },
          {
            'name': 'soundisle-1.0.14-linux-x64.tar.gz',
            'browser_download_url': 'https://example.com/app-linux.tar.gz',
            'size': 30123456,
            'digest': 'sha256:def456',
          },
        ],
      });
      final String expectedName;
      final int expectedSize;
      final String? expectedDigest;
      if (Platform.isAndroid) {
        expectedName = 'soundisle-1.0.14-android-arm64.apk';
        expectedSize = 40274944;
        expectedDigest = 'sha256:abc123';
      } else if (Platform.isWindows) {
        expectedName = 'soundisle-1.0.14-windows-x64.zip';
        expectedSize = 29183741;
        expectedDigest = null;
      } else if (Platform.isLinux) {
        expectedName = 'soundisle-1.0.14-linux-x64.tar.gz';
        expectedSize = 30123456;
        expectedDigest = 'sha256:def456';
      } else {
        return;
      }
      expect(release.assetName, expectedName);
      expect(release.assetSize, expectedSize);
      expect(release.assetDigest, expectedDigest);
      expect(release.platformAssetName, expectedName);
    });

    test('derives a file name when the release omits one', () {
      final release = AppRelease.fromJson({
        'tag_name': 'v1.0.13',
        'assets': [
          {'browser_download_url': 'https://example.com/dl/soundisle.zip'},
        ],
      });
      if (release.windowsUrl != null) {
        expect(release.platformAssetName, 'soundisle.zip');
      }
    });
  });

  group('isNewerRelease', () {
    AppRelease release({int? code, required String version}) => AppRelease(
      tag: 'v$version',
      version: version,
      name: version,
      notes: '',
      pageUrl: '',
      versionCode: code,
    );

    test('prefers the build number over the version name', () {
      // 版本名没变、只提构建号，这仍然是一次真正的更新。
      expect(
        isNewerRelease(
          currentName: '1.0.13',
          currentBuild: 14,
          release: release(code: 15, version: '1.0.13'),
        ),
        isTrue,
      );
      expect(
        isNewerRelease(
          currentName: '1.0.13',
          currentBuild: 14,
          release: release(code: 14, version: '1.0.13'),
        ),
        isFalse,
      );
    });

    test('falls back to the version name without a build number', () {
      expect(
        isNewerRelease(
          currentName: '1.0.13',
          currentBuild: 14,
          release: release(version: '1.0.14'),
        ),
        isTrue,
      );
      expect(
        isNewerRelease(
          currentName: '1.0.13',
          release: release(version: '1.0.9'),
        ),
        isFalse,
      );
    });
  });

  group('updateUrlCandidates', () {
    test('walks mirrors first and keeps direct last', () {
      final candidates = updateUrlCandidates('https://github.com/a/b.zip');
      expect(candidates.length, greaterThan(1));
      expect(candidates.last, 'https://github.com/a/b.zip');
      expect(candidates.first, startsWith('https://'));
      expect(candidates.first, isNot('https://github.com/a/b.zip'));
    });

    test('API lookups only use lines that proxy api.github.com', () {
      final candidates = updateUrlCandidates(
        'https://api.github.com/repos/a/b/releases/latest',
        forApi: true,
      );
      expect(
        candidates,
        contains('https://api.github.com/repos/a/b/releases/latest'),
      );
      expect(candidates.length, lessThan(5));
      for (final url in candidates) {
        expect(url, contains('api.github.com'));
      }
    });
  });
}
