import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/app_state.dart';

void main() {
  group('desktop focus rescan throttle', () {
    test('the first focus always scans', () {
      expect(AppState.scanDue(null, DateTime(2026, 1, 1)), isTrue);
    });

    test('a recent scan is skipped', () {
      final now = DateTime(2026, 1, 1, 12);
      expect(
        AppState.scanDue(now.subtract(const Duration(seconds: 10)), now),
        isFalse,
      );
    });

    test('an older scan runs again', () {
      final now = DateTime(2026, 1, 1, 12);
      expect(
        AppState.scanDue(
          now.subtract(AppState.autoRescanInterval),
          now,
        ),
        isTrue,
      );
    });
  });
}
