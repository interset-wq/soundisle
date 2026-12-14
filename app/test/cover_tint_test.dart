import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/cover_tint.dart';
import 'package:soundisle/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CoverTint', () {
    test('finds the teal in the app icon', () async {
      final bytes = await File('assets/branding/app_icon_512.png').readAsBytes();
      final color = await CoverTint.decode(bytes);
      expect(color, isNotNull);
      final hue = HSLColor.fromColor(color!).hue;
      // The brand mark is teal: 150–200 degrees is the cyan/green quadrant.
      expect(hue, inInclusiveRange(140, 210));
    });

    test('returns null for bytes that are not an image', () async {
      expect(await CoverTint.decode(Uint8List.fromList([1, 2, 3])), isNull);
    });
  });

  group('AppColors.setAccent', () {
    tearDown(() => AppColors.setAccent(null));

    test('null restores the product teal', () {
      AppColors.setAccent(const Color(0xFFB26B00));
      expect(AppColors.accentIsDerived, isTrue);
      AppColors.setAccent(null);
      expect(AppColors.accent, AppColors.defaultAccent);
      expect(AppColors.accentIsDerived, isFalse);
    });

    test('a saturated but dark cover colour is lifted into the readable band', () {
      // Album art is mostly dark pixels; using one verbatim would make 12px
      // labels invisible.
      AppColors.setAccent(const Color(0xFF0B2030));
      final hsl = HSLColor.fromColor(AppColors.accent);
      expect(AppColors.accentIsDerived, isTrue);
      expect(hsl.lightness, greaterThanOrEqualTo(0.57));
      expect(hsl.saturation, greaterThanOrEqualTo(0.33));
    });

    test('grey artwork keeps the brand teal instead of turning olive', () {
      AppColors.setAccent(const Color(0xFF6E6E70));
      expect(AppColors.accent, AppColors.defaultAccent);
    });

    test('ink over the accent stays legible in both directions', () {
      AppColors.setAccent(const Color(0xFFF5E6C8));
      final light = AppColors.accent.computeLuminance();
      final ink = AppColors.onAccent.computeLuminance();
      expect((light - ink).abs(), greaterThan(0.25));
    });
  });
}