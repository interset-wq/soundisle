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

/// Corner radii used across the app.
///
/// Every surface, control and sheet should pick a value from here instead of
/// inventing a one-off radius.
class AppRadius {
  static const double sm = 10;
  static const double md = 14;
  static const double lg = 18;
  static const double xl = 24;
  static const double sheet = 28;
  static const double pill = 999;
}

/// Spacing scale shared by layouts and components.
class AppSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
}

/// Motion durations and curves for interaction feedback.
class AppMotion {
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration normal = Duration(milliseconds: 200);
  static const Duration slow = Duration(milliseconds: 320);
  static const Curve curve = Curves.easeOutCubic;

  /// Collapses a duration to zero when the platform asks for reduced motion.
  static Duration resolve(BuildContext context, Duration duration) =>
      (MediaQuery.maybeOf(context)?.disableAnimations ?? false)
      ? Duration.zero
      : duration;
}

class AppColors {
  /// The product accent: a luminous periwinkle restored as the default accent.
  /// When "跟随封面着色" is on, [setAccent] replaces it at runtime with a colour
  /// pulled from the playing artwork. Everything reads [accent] / [accentAlt] /
  /// [onAccent] as getters so the swap needs no per-widget plumbing.
  static const defaultAccent = Color(0xFF5E6BFF);

  /// Secondary used in two-stop accent gradients and highlights.
  static const defaultAccentAlt = Color(0xFF32CFC0);

  /// Ink on top of [accent] fills.
  static const defaultOnAccent = Color(0xFFFFFFFF);

  static Color _accent = defaultAccent;
  static Color _accentAlt = defaultAccentAlt;
  static Color _onAccent = defaultOnAccent;

  static Color get accent => _accent;
  static Color get accentAlt => _accentAlt;
  static Color get onAccent => _onAccent;

  /// Replaces the accent with a cover-derived colour, or restores the brand
  /// periwinkle when `null`.
  ///
  /// A raw dominant pixel is unusable as a UI accent: album art is full of
  /// near-black and muddy greys. The colour is therefore pushed into a
  /// lightness and saturation band that keeps it legible as small label text
  /// and as a fill behind [onAccent].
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
    // a bug rather than as "the cover's colour", so keep the brand accent.
    if (hsl.saturation < 0.22) {
      _accent = defaultAccent;
      _accentAlt = defaultAccentAlt;
      _onAccent = defaultOnAccent;
      return;
    }
    final tuned = hsl
        .withSaturation(hsl.saturation.clamp(0.42, 0.86))
        .withLightness(
          dark
              ? hsl.lightness.clamp(0.60, 0.72)
              : hsl.lightness.clamp(0.34, 0.44),
        );
    _accent = tuned.toColor();
    _accentAlt = tuned
        .withHue((tuned.hue + 38) % 360)
        .withLightness(
          (tuned.lightness + (dark ? 0.04 : -0.03)).clamp(0.0, 1.0),
        )
        .toColor();
    _onAccent = _accent.computeLuminance() > 0.42
        ? const Color(0xFF061414)
        : const Color(0xFFFFFFFF);
  }

  /// Current accent, or [defaultAccent] when nothing has been derived yet.
  static bool get accentIsDerived => _accent != defaultAccent;

  /// Deep ink-navy dark palette.
  static const darkBackground = Color(0xFF070A12);
  static const darkSurface = Color(0xFF0E1422);
  static const darkRaised = Color(0xFF141C2E);
  static const darkRaised2 = Color(0xFF1B263C);
  static const darkCard = darkRaised;

  /// Airy porcelain light palette.
  static const lightBackground = Color(0xFFF4F6FC);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightAccent = Color(0xFF4F5AE8);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightBorder = Color(0x14000000);

  /// Signature accent gradient used by primary actions and brand moments.
  static const accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [defaultAccent, defaultAccentAlt],
  );
}

/// Theme-aware neutrals.
extension AppThemeColors on BuildContext {
  /// Theme-aware greys snapped to a legible ramp.
  ///
  /// Low alphas stay translucent because they are fills and hairlines; text
  /// alphas resolve to opaque steps so contrast never depends on what sits
  /// behind the text.
  Color neutral(double alpha) {
    final scheme = Theme.of(this).colorScheme;
    final dark = Theme.of(this).brightness == Brightness.dark;
    if (dark) {
      if (alpha <= 0.18) return scheme.onSurface.withValues(alpha: alpha);
      if (alpha >= 0.7) return const Color(0xFFF2F5FC);
      if (alpha >= 0.4) return const Color(0xFFB9C3D9);
      return const Color(0xFF8591AB);
    }
    if (alpha <= 0.18) return scheme.onSurface.withValues(alpha: alpha);
    if (alpha >= 0.7) return const Color(0xFF171B28);
    if (alpha >= 0.4) return const Color(0xFF566174);
    return const Color(0xFF8792A6);
  }

  /// Background for inverted pills (primary transport buttons, badges).
  Color get invertedFill => Theme.of(this).colorScheme.onSurface;

  /// Foreground used on top of [invertedFill].
  Color get invertedInk => Theme.of(this).colorScheme.surface;

  /// Subtle translucent fill for cards and chips.
  Color get subtleFill =>
      neutral(Theme.of(this).brightness == Brightness.dark ? 0.045 : 0.04);

  /// Hairline border between cards and the page background.
  Color get subtleBorder =>
      neutral(Theme.of(this).brightness == Brightness.dark ? 0.08 : 0.07);

  /// Floating Ink Glass panel shared by shell chrome (header, sidebar, queue,
  /// transport deck, mini player) and settings cards. Keeping the fill,
  /// border, radius and shadow in one helper stops the shell from mixing old
  /// borderless panes with newer bordered surfaces.
  BoxDecoration shellPanelDecoration({double radius = AppRadius.lg}) {
    final dark = Theme.of(this).brightness == Brightness.dark;
    return BoxDecoration(
      color: Theme.of(this).colorScheme.surfaceContainer,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: subtleBorder),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: dark ? 0.16 : 0.035),
          blurRadius: 20,
          offset: const Offset(0, 7),
        ),
      ],
    );
  }

  /// Accent gradient reflecting cover-derived accents when enabled.
  LinearGradient get accentGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [AppColors.accent, AppColors.accentAlt],
  );
}

class AppTheme {
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData light() => _build(Brightness.light);

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final seed = dark ? AppColors.defaultAccent : AppColors.lightAccent;
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness)
        .copyWith(
          primary: seed,
          onPrimary: Colors.white,
          secondary: AppColors.defaultAccentAlt,
          onSecondary: const Color(0xFF04211E),
          surface: dark ? AppColors.darkSurface : AppColors.lightSurface,
          onSurface: dark ? const Color(0xFFF2F5FC) : const Color(0xFF171B28),
          onSurfaceVariant: dark
              ? const Color(0xFFB9C3D9)
              : const Color(0xFF566174),
          outline: dark ? const Color(0xFF39445E) : const Color(0xFFC9D0E0),
          outlineVariant: dark
              ? const Color(0xFF252F46)
              : const Color(0xFFE2E7F2),
          surfaceContainerLowest: dark
              ? const Color(0xFF090D17)
              : const Color(0xFFEEF1F9),
          surfaceContainerLow: dark
              ? const Color(0xFF101727)
              : const Color(0xFFF8F9FE),
          surfaceContainer: dark
              ? const Color(0xFF141C2E)
              : const Color(0xFFFFFFFF),
          surfaceContainerHigh: dark
              ? const Color(0xFF1A2439)
              : const Color(0xFFFFFFFF),
          surfaceContainerHighest: dark
              ? const Color(0xFF22304A)
              : const Color(0xFFE8ECF6),
          error: const Color(0xFFFF6B81),
          onError: Colors.white,
          shadow: Colors.black,
          scrim: Colors.black,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark
          ? AppColors.darkBackground
          : AppColors.lightBackground,
      splashFactory: InkSparkle.splashFactory,
      fontFamilyFallback: bundledFontFallback,
    );

    final borderColor = scheme.outlineVariant.withValues(
      alpha: dark ? 0.7 : 0.9,
    );
    final text = _textTheme(base.textTheme, scheme);

    return base.copyWith(
      textTheme: text,
      primaryTextTheme: text,
      iconTheme: IconThemeData(size: 20, color: scheme.onSurfaceVariant),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: 56,
        titleTextStyle: text.titleLarge?.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
        iconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        systemOverlayStyle: _overlayStyle(brightness),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: borderColor),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: dark ? AppColors.darkSurface : Colors.white,
        surfaceTintColor: Colors.transparent,
        indicatorColor: seed.withValues(alpha: dark ? 0.16 : 0.1),
        height: 66,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? seed : scheme.onSurfaceVariant,
            fontFamilyFallback: bundledFontFallback,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 22,
            color: selected ? seed : scheme.onSurfaceVariant,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: Colors.transparent,
        indicatorColor: seed.withValues(alpha: 0.12),
        selectedIconTheme: IconThemeData(color: seed, size: 20),
        unselectedIconTheme: IconThemeData(
          color: scheme.onSurfaceVariant,
          size: 20,
        ),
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
        trackHeight: 4,
        activeTrackColor: seed,
        inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.14),
        thumbColor: seed,
        overlayColor: seed.withValues(alpha: 0.14),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
        ),
        titleTextStyle: text.titleLarge?.copyWith(fontSize: 18),
        contentTextStyle: text.bodyMedium,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        modalBackgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        showDragHandle: true,
        dragHandleColor: scheme.outlineVariant,
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark
            ? const Color(0xFFF0F3FA)
            : const Color(0xFF1A2232),
        elevation: 0,
        contentTextStyle: TextStyle(
          color: dark ? const Color(0xFF131A28) : Colors.white,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: bundledFontFallback,
        ),
        actionTextColor: dark
            ? AppColors.lightAccent
            : AppColors.defaultAccentAlt,
        closeIconColor: dark ? const Color(0xFF131A28) : Colors.white70,
        insetPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        hintStyle: TextStyle(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.72),
          fontSize: 13.5,
          fontFamilyFallback: bundledFontFallback,
        ),
        labelStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontFamilyFallback: bundledFontFallback,
        ),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: borderColor, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(
            color: seed.withValues(alpha: 0.9),
            width: 1.5,
          ),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: scheme.error, width: 1),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        titleTextStyle: text.titleSmall,
        subtitleTextStyle: text.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      chipTheme: _chipTheme(scheme),
      segmentedButtonTheme: _segmentedTheme(scheme),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: seed,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          minimumSize: const Size(0, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          textStyle: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            fontFamilyFallback: bundledFontFallback,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.onSurface,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          minimumSize: const Size(0, 40),
          side: BorderSide(color: borderColor),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          textStyle: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            fontFamilyFallback: bundledFontFallback,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: seed,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          textStyle: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            fontFamilyFallback: bundledFontFallback,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return scheme.onSurface.withValues(alpha: 0.28);
            }
            if (states.contains(WidgetState.selected)) return seed;
            return scheme.onSurfaceVariant;
          }),
          overlayColor: WidgetStatePropertyAll(seed.withValues(alpha: 0.1)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        textStyle: text.bodyMedium,
        labelTextStyle: WidgetStatePropertyAll(text.bodyMedium),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: dark ? const Color(0xFFF0F3FA) : const Color(0xFF1A2232),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        textStyle: TextStyle(
          color: dark ? const Color(0xFF131A28) : Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: bundledFontFallback,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        waitDuration: const Duration(milliseconds: 450),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: seed,
        linearTrackColor: scheme.onSurface.withValues(alpha: 0.1),
        circularTrackColor: Colors.transparent,
      ),
      dividerTheme: DividerThemeData(
        color: borderColor,
        thickness: 1,
        space: 1,
      ),
      pageTransitionsTheme: _pageTransitions,
      scrollbarTheme: _scrollbarTheme(dark ? Colors.white : Colors.black),
      focusColor: seed.withValues(alpha: 0.18),
      hoverColor: scheme.onSurface.withValues(alpha: dark ? 0.05 : 0.04),
      highlightColor: seed.withValues(alpha: 0.08),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: seed,
        selectionColor: seed.withValues(alpha: 0.28),
        selectionHandleColor: seed,
      ),
      visualDensity: VisualDensity.standard,
    );
  }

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

  static ScrollbarThemeData _scrollbarTheme(Color ink) {
    return ScrollbarThemeData(
      thickness: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.dragged)) return 6;
        if (states.contains(WidgetState.hovered)) return 5;
        return 3;
      }),
      radius: const Radius.circular(3),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.dragged))
          return ink.withValues(alpha: 0.34);
        if (states.contains(WidgetState.hovered))
          return ink.withValues(alpha: 0.24);
        return ink.withValues(alpha: 0.12);
      }),
      trackColor: const WidgetStatePropertyAll(Colors.transparent),
      trackBorderColor: const WidgetStatePropertyAll(Colors.transparent),
      crossAxisMargin: 2,
      mainAxisMargin: 2,
    );
  }

  static TextTheme _textTheme(
    TextTheme base,
    ColorScheme scheme,
  ) => base.copyWith(
    displayLarge: base.displayLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -2,
      color: scheme.onSurface,
    ),
    displayMedium: base.displayMedium?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -1.5,
      color: scheme.onSurface,
    ),
    displaySmall: base.displaySmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -1,
      color: scheme.onSurface,
    ),
    headlineLarge: base.headlineLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.8,
      color: scheme.onSurface,
    ),
    headlineMedium: base.headlineMedium?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
      color: scheme.onSurface,
    ),
    headlineSmall: base.headlineSmall?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.4,
      color: scheme.onSurface,
    ),
    titleLarge: base.titleLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.3,
      color: scheme.onSurface,
    ),
    titleMedium: base.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      color: scheme.onSurface,
    ),
    titleSmall: base.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      color: scheme.onSurface,
    ),
    bodyLarge: base.bodyLarge?.copyWith(height: 1.5, color: scheme.onSurface),
    bodyMedium: base.bodyMedium?.copyWith(height: 1.5, color: scheme.onSurface),
    bodySmall: base.bodySmall?.copyWith(
      height: 1.4,
      color: scheme.onSurfaceVariant,
    ),
    labelLarge: base.labelLarge?.copyWith(fontWeight: FontWeight.w700),
    labelMedium: base.labelMedium?.copyWith(fontWeight: FontWeight.w600),
    labelSmall: base.labelSmall?.copyWith(fontWeight: FontWeight.w600),
  );

  static ChipThemeData _chipTheme(ColorScheme scheme) => ChipThemeData(
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.pill),
    ),
    side: BorderSide.none,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    labelStyle: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      color: scheme.onSurface,
      fontFamilyFallback: bundledFontFallback,
    ),
    secondaryLabelStyle: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: scheme.onSurface,
      fontFamilyFallback: bundledFontFallback,
    ),
    backgroundColor: scheme.surfaceContainerHigh,
    selectedColor: scheme.primary.withValues(alpha: 0.16),
  );

  static SegmentedButtonThemeData _segmentedTheme(ColorScheme scheme) =>
      SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStateProperty.all(
            TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              fontFamilyFallback: bundledFontFallback,
            ),
          ),
          side: WidgetStateProperty.all(
            BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.8)),
          ),
          shape: WidgetStateProperty.all(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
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
      systemNavigationBarIconBrightness: dark
          ? Brightness.light
          : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
  }
}

/// Keeps status/navigation bar icons readable on pages that have no AppBar
/// (home, search, player) and follows theme switches immediately.
Widget themedSystemUi(BuildContext context, Widget? child) {
  return AnnotatedRegion<SystemUiOverlayStyle>(
    value: AppTheme._overlayStyle(Theme.of(context).brightness),
    // Paint the canvas behind every route, so a page that does not fill the
    // window (or leaves the system bar area transparent) shows the theme
    // background instead of the raw black window surface.
    child: ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: child ?? const SizedBox.shrink(),
    ),
  );
}

String formatCount(int value) {
  if (value >= 100000000) return '${(value / 100000000).toStringAsFixed(1)}亿';
  if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
  return '$value';
}

/// Fade with a small rise: enough direction to read as "a page arrived", short
/// enough that switching tabs still feels instant.
class _FadeThroughTransitionBuilder extends PageTransitionsBuilder {
  const _FadeThroughTransitionBuilder();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 180);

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
          begin: const Offset(0, 0.008),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
