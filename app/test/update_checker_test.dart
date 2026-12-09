import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/update_checker.dart';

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
        'html_url': 'https://github.com/interset-wq/soundisle/releases/tag/v1.0.12',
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
            'name': 'apk-certs.txt',
            'browser_download_url': 'https://example.com/apk-certs.txt',
          },
        ],
      });
      expect(release.apkUrl, 'https://example.com/app.apk');
      expect(release.windowsUrl, 'https://example.com/app-windows.zip');
      expect(release.linuxUrl, 'https://example.com/app-linux.tar.gz');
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
  });
}
