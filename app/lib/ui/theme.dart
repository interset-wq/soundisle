import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Family name of the bundled CJK fallback font loaded on Linux in `main()`.
const String bundledCjkFontFamily = 'SoundisleCJK';

/// Fallback families for the theme's text styles.
///
/// Linux ships a single-face CJK font because Flutter otherwise resolves
/// missing glyphs through fontconfig, which opens several ~19 MB Noto CJK
/// `.ttc` collections during layout. That dominated tab switches and scrolling
/// on slower machines, so the Linux build registers its own fallback instead.
/// Other platforms keep their (fast) system fallback.
List<String> get bundledFontFallback =>
    Platform.isLinux ? const [bundledCjkFontFamily] : const [];

class AppColors {
  /// The product accent: an indigo violet, restored from the v1.0.12 palette.
  /// It reads as a playhead rather than a "brand purple", and cover-derived
  /// washes sit next to it without fighting.
  ///
  /// When "跟随封面着色" is on, [setAccent] replaces it at runtime with a colour
  /// pulled from the playing artwork. Everything reads [accent] / [accentAlt] /
  /// [onAccent] as getters so the swap needs no per-widget plumbing.
  static const defaultAccent = Color(0xFF7B6CFF);

  /// Secondary used only in the two- or three-stop gradients (rank cards,
  /// empty states). Deliberately close to [accent] so cards stay monochrome.
  static const defaultAccentAlt = Color(0xFFFF6B9A);

  /// Ink on top of [accent] fills; the indigo is dark enough to need white.
  static const defaultOnAccent = Color(0xFFFFFFFF);

  static Color _accent = defaultAccent;
  static Color _accentAlt = defaultAccentAlt;
  static Color _onAccent = defaultOnAccent;

  static Color get accent => _accent;
  static Color get accentAlt => _accentAlt;
  static Color get onAccent => _onAccent;

  /// Replaces the accent with a cover-derived colour, or restores the indigo
  /// when `null`.
  ///
  /// A raw dominant pixel is unusable as a UI accent: album art is full of
  /// near-black and muddy greys. The colour is therefore pushed into a
  /// lightness and saturation band that keeps it legible as 12px label text and
  /// as a fill behind [onAccent].
  static void setAccent(
    Color? color, {
    Brightness brightness = Brightness.dark,
  }) {
    if (color == null) {
      _accent = defaultAccent;
      _accentAlt = defaultAccentAlt;
      _onAccent = defaultOnAccent;
      return;
    }
    final hsl = HSLColor.fromColor(color);
    final dark = brightness == Brightness.dark;
    // Grey artwork (black-and-white photos, muddy live shots) has no usable
    // hue. Forcing saturation on it turns the UI olive or brown, which reads as
    // a bug rather than as "the cover's colour", so keep the brand indigo.
    if (hsl.saturation < 0.22) {
      _accent = defaultAccent;
      _accentAlt = defaultAccentAlt;
      _onAccent = defaultOnAccent;
      return;
    }
    final tuned = hsl
        .withSaturation(hsl.saturation.clamp(0.35, 0.88))
        .withLightness(dark
            ? hsl.lightness.clamp(0.58, 0.72)
            : hsl.lightness.clamp(0.30, 0.42));
    _accent = tuned.toColor();
    _accentAlt = tuned
        .withHue((tuned.hue + 22) % 360)
        .withLightness((tuned.lightness + (dark ? 0.06 : -0.04)).clamp(0.0, 1.0))
        .toColor();
    _onAccent = _accent.computeLuminance() > 0.26
        ? const Color(0xFF06201C)
        : const Color(0xFFFFFFFF);
  }

  /// Current accent, or [defaultAccent] when nothing has been derived yet.
  static bool get accentIsDerived => _accent != defaultAccent;

  static const darkBackground = Color(0xFF0A0A11);
  static const darkSurface = Color(0xFF14141E);

  /// Cards and raised rows.
  static const darkRaised = Color(0xFF1B1B27);

  /// A second step up, for controls sitting on a raised surface.
  static const darkRaised2 = Color(0xFF22222F);

  /// Kept as an alias: pages that predate the token split still reference it.
  static const darkCard = darkRaised;

  static const lightBackground = Color(0xFFF6F7F9);
  static const lightSurface = Color(0xFFFFFFFF);

  /// Light theme needs a darker indigo: #7B6CFF on white is unreadable at 12px.
  static const lightAccent = Color(0xFF6B5CE6);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightBorder = Color(0x14000000);
}

/// Theme-aware neutrals.
///
/// The UI was originally written against a fixed dark background, so many
/// widgets used translucent white for secondary text, icons, borders and
/// subtle fills. These helpers keep the same contrast in the light theme
/// without sprinkling `Brightness` checks through every page.
extension AppThemeColors on BuildContext {
  /// Theme-aware greys, modelled on the solid grey steps used by 网易云音乐/
  /// QQ音乐 instead of translucent white.
  ///
  /// Translucent white was the original sin here: every dim alpha composites
  /// with whatever surface it lands on, so the result is grey soup that never
  /// quite clears WCAG. Music apps solve this with three fixed, opaque grey
  /// steps — main text near-white, secondary #CCCCCC, tertiary #999999 — so we
  /// snap to the same ramp. Dark mode: 0.15 and below stay translucent (those
  /// are fills and hairlines, not text); light mode mirrors with #333/#666/#999.
  Color neutral(double alpha) {
    final scheme = Theme.of(this).colorScheme;
    final dark = Theme.of(this).brightness == Brightness.dark;
    if (dark) {
      if (alpha <= 0.15) return scheme.onSurface.withValues(alpha: alpha);
      if (alpha >= 0.7) return const Color(0xFFF2F2F2);
      if (alpha >= 0.4) return const Color(0xFFCCCCCC);
      return const Color(0xFF999999);
    }
    if (alpha <= 0.15) return scheme.onSurface.withValues(alpha: alpha);
    if (alpha >= 0.7) return const Color(0xFF333333);
    if (alpha >= 0.4) return const Color(0xFF666666);
    return const Color(0xFF999999);
  }

  /// Background for inverted pills (play-all buttons, the main play button).
  Color get invertedFill => Theme.of(this).colorScheme.onSurface;

  /// Foreground used on top of [invertedFill].
  Color get invertedInk => Theme.of(this).colorScheme.surface;

  /// Subtle translucent fill for cards and chips.
  Color get subtleFill => neutral(
    Theme.of(this).brightness == Brightness.dark ? 0.045 : 0.05,
  );

  /// Hairline border between cards and the page background.
  Color get subtleBorder => neutral(
    Theme.of(this).brightness == Brightness.dark ? 0.08 : 0.08,
  );
}

class AppTheme {
  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.dark,
    ).copyWith(
      primary: AppColors.accent,
      onPrimary: AppColors.onAccent,
      secondary: AppColors.accentAlt,
      onSecondary: AppColors.onAccent,
      surface: AppColors.darkSurface,
      surfaceContainerHighest: AppColors.darkRaised2,
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.darkBackground,
      splashFactory: InkSparkle.splashFactory,
      fontFamilyFallback: bundledFontFallback,
    );
    return base.copyWith(
      textTheme: _textTheme(base.textTheme),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        systemOverlayStyle: _overlayStyle(Brightness.dark),
      ),
      cardTheme: CardThemeData(
        color: AppColors.darkRaised,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: EdgeInsets.zero,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.darkSurface,
        indicatorColor: AppColors.accent.withValues(alpha: 0.16),
        height: 64,
        labelTextStyle: WidgetStateProperty.all(TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: bundledFontFallback,
        )),
        elevation: 0,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: const Color(0xFF0C1014),
        indicatorColor: AppColors.accent.withValues(alpha: 0.16),
        // A label style without a colour inherits the ambient white text and
        // disappears on the light rail, so set both colours explicitly.
        selectedLabelTextStyle: TextStyle(
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
          fontFamilyFallback: bundledFontFallback,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant,
          fontFamilyFallback: bundledFontFallback,
        ),
        labelType: NavigationRailLabelType.all,
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: AppColors.accent,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.24),
        thumbColor: Colors.white,
        overlayColor: AppColors.accent.withValues(alpha: 0.14),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.darkRaised2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.darkRaised,
        modalBackgroundColor: AppColors.darkRaised,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
        showDragHandle: true,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.darkRaised2,
        contentTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontFamilyFallback: bundledFontFallback,
        ),
        actionTextColor: AppColors.accent,
        closeIconColor: Colors.white70,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.06),
        hintStyle: TextStyle(
          color: Colors.white.withValues(alpha: 0.62),
          fontFamilyFallback: bundledFontFallback,
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: AppColors.accent.withValues(alpha: 0.7)),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      chipTheme: _chipTheme(scheme),
      segmentedButtonTheme: _segmentedTheme(scheme),
      filledButtonTheme: _filledButtonTheme(),
      textButtonTheme: _textButtonTheme(),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
      dividerTheme: DividerThemeData(color: Colors.white.withValues(alpha: 0.10), thickness: 1),
      pageTransitionsTheme: _pageTransitions,
      scrollbarTheme: _scrollbarTheme(Colors.white),
      focusColor: AppColors.accent.withValues(alpha: 0.16),
      hoverColor: Colors.white.withValues(alpha: 0.035),
    );
  }

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.accent,
      brightness: Brightness.light,
    ).copyWith(
      primary: AppColors.lightAccent,
      secondary: AppColors.lightAccent,
      surface: AppColors.lightSurface,
      surfaceContainerHighest: const Color(0xFFF1F3F5),
    );
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.lightBackground,
      splashFactory: InkSparkle.splashFactory,
      fontFamilyFallback: bundledFontFallback,
    );
    return base.copyWith(
      textTheme: _textTheme(base.textTheme),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        systemOverlayStyle: _overlayStyle(Brightness.light),
      ),
      cardTheme: CardThemeData(
        color: AppColors.lightCard,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: EdgeInsets.zero,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        indicatorColor: AppColors.lightAccent.withValues(alpha: 0.14),
        height: 64,
        labelTextStyle: WidgetStateProperty.all(TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: bundledFontFallback,
        )),
        elevation: 0,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: Colors.white,
        indicatorColor: AppColors.lightAccent.withValues(alpha: 0.14),
        // Keep the selected label readable on the white rail; see dark().
        selectedLabelTextStyle: TextStyle(
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
          fontFamilyFallback: bundledFontFallback,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontWeight: FontWeight.w500,
          color: scheme.onSurfaceVariant,
          fontFamilyFallback: bundledFontFallback,
        ),
        labelType: NavigationRailLabelType.all,
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 3,
        activeTrackColor: AppColors.lightAccent,
        inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.14),
        thumbColor: AppColors.lightAccent,
        overlayColor: AppColors.lightAccent.withValues(alpha: 0.1),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        modalBackgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
        showDragHandle: true,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF23282E),
        contentTextStyle: TextStyle(
          color: Colors.white,
          fontSize: 13.5,
          fontFamilyFallback: bundledFontFallback,
        ),
        actionTextColor: AppColors.accent,
        closeIconColor: Colors.white70,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.black.withValues(alpha: 0.04),
        hintStyle: TextStyle(
          color: scheme.onSurface.withValues(alpha: 0.52),
          fontFamilyFallback: bundledFontFallback,
        ),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(9), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: AppColors.lightAccent.withValues(alpha: 0.7)),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      chipTheme: _chipTheme(scheme),
      segmentedButtonTheme: _segmentedTheme(scheme),
      filledButtonTheme: _filledButtonTheme(),
      textButtonTheme: _textButtonTheme(),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
      dividerTheme: DividerThemeData(color: scheme.onSurface.withValues(alpha: 0.08), thickness: 1),
      pageTransitionsTheme: _pageTransitions,
      scrollbarTheme: _scrollbarTheme(Colors.black),
      focusColor: AppColors.lightAccent.withValues(alpha: 0.18),
      hoverColor: Colors.black.withValues(alpha: 0.03),
    );
  }

  /// Desktop pages slide in from the right with a zoom on Windows by default,
  /// which makes a music player feel like a settings wizard. A short fade
  /// keeps the shell (sidebar, deck) visually anchored while the page swaps.
  static const PageTransitionsTheme _pageTransitions = PageTransitionsTheme(
    builders: {
      TargetPlatform.windows: _FadeThroughTransitionBuilder(),
      TargetPlatform.linux: _FadeThroughTransitionBuilder(),
      TargetPlatform.macOS: _FadeThroughTransitionBuilder(),
      TargetPlatform.android: _FadeThroughTransitionBuilder(),
      TargetPlatform.iOS: _FadeThroughTransitionBuilder(),
      TargetPlatform.fuchsia: _FadeThroughTransitionBuilder(),
    },
  );

  /// A hairline scrollbar: the default Material one is 8px wide with a hard
  /// grey thumb, which reads as a browser chrome next to 1px hairlines.
  ///
  /// [ink] is the base colour the thumb is drawn with (white on dark, black on
  /// light); alpha is per-state so hover and drag stay distinguishable.
  static ScrollbarThemeData _scrollbarTheme(Color ink) {
    return ScrollbarThemeData(
      thickness: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.dragged)) return 6;
        if (states.contains(WidgetState.hovered)) return 5;
        return 3;
      }),
      radius: const Radius.circular(3),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.dragged)) return ink.withValues(alpha: 0.34);
        if (states.contains(WidgetState.hovered)) return ink.withValues(alpha: 0.26);
        return ink.withValues(alpha: 0.14);
      }),
      trackColor: const WidgetStatePropertyAll(Colors.transparent),
      trackBorderColor: const WidgetStatePropertyAll(Colors.transparent),
      crossAxisMargin: 2,
      mainAxisMargin: 2,
    );
  }

  static TextTheme _textTheme(TextTheme base) => base.copyWith(
        displayLarge: base.displayLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1.5),
        displayMedium: base.displayMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1),
        headlineLarge: base.headlineLarge?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.8),
        headlineMedium: base.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.6),
        headlineSmall: base.headlineSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -0.4),
        titleLarge: base.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        titleMedium: base.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        bodyLarge: base.bodyLarge?.copyWith(height: 1.45),
        bodyMedium: base.bodyMedium?.copyWith(height: 1.45),
      );

  // A chip label style without a color overrides the Material defaults and
  // leaves the label colour to the ambient text style, which renders white on
  // the light theme's pale chip fills. Always supply an explicit colour.
  static ChipThemeData _chipTheme(ColorScheme scheme) => ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide.none,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          fontFamilyFallback: bundledFontFallback,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
          fontFamilyFallback: bundledFontFallback,
        ),
      );

  static SegmentedButtonThemeData _segmentedTheme(ColorScheme scheme) => SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStateProperty.all(TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            fontFamilyFallback: bundledFontFallback,
          )),
          side: WidgetStateProperty.all(BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6))),
          shape: WidgetStateProperty.all(RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
        ),
      );

  static FilledButtonThemeData _filledButtonTheme() => FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            fontFamilyFallback: bundledFontFallback,
          ),
        ),
      );

  static TextButtonThemeData _textButtonTheme() => TextButtonThemeData(
        style: TextButton.styleFrom(
          textStyle: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontFamilyFallback: bundledFontFallback,
          ),
        ),
      );

  static SystemUiOverlayStyle _overlayStyle(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
  }
}

/// Keeps status/navigation bar icons readable on pages that have no AppBar
/// (home, search, player) and follows theme switches immediately.
Widget themedSystemUi(BuildContext context, Widget? child) {
  return AnnotatedRegion<SystemUiOverlayStyle>(
    value: AppTheme._overlayStyle(Theme.of(context).brightness),
    child: child ?? const SizedBox.shrink(),
  );
}

String formatCount(int value) {
  if (value >= 100000000) return '${(value / 100000000).toStringAsFixed(1)}亿';
  if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
  return '$value';
}

/// Fade with a 10px rise: enough direction to read as "a page arrived", short
/// enough that switching tabs still feels instant.
class _FadeThroughTransitionBuilder extends PageTransitionsBuilder {
  const _FadeThroughTransitionBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 190);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (route.isFirst) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeIn,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.012),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
