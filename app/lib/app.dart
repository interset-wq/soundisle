import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'core/app_state.dart';
import 'core/cover_tint.dart';
import 'core/player_controller.dart';
import 'ui/app_shell.dart';
import 'ui/pages/onboarding_page.dart';
import 'ui/theme.dart';

class MusicApp extends StatefulWidget {
  const MusicApp({super.key});

  @override
  State<MusicApp> createState() => _MusicAppState();
}

class _MusicAppState extends State<MusicApp> {
  PlayerController? _player;

  /// Cover URL the current accent was derived from, so the same artwork is not
  /// decoded again on every player notification (progress ticks fire often).
  String? _appliedUrl;

  /// Last seen value of the preference, so toggling it in settings applies on
  /// the same frame instead of waiting for the next track.
  bool? _lastPref;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = context.read<PlayerController>();
    if (!identical(player, _player)) {
      _player?.removeListener(_syncAccent);
      _player = player..addListener(_syncAccent);
      _syncAccent();
    }
  }

  @override
  void dispose() {
    _player?.removeListener(_syncAccent);
    super.dispose();
  }

  /// Keeps [AppColors] in step with the playing artwork.
  ///
  /// Runs on every player notification, but only does work when the cover URL
  /// changes or the preference flips.
  void _syncAccent() {
    if (!mounted) return;
    final app = context.read<AppState>();
    if (!app.accentFromCover) {
      if (_appliedUrl == null) return;
      _appliedUrl = null;
      AppColors.setAccent(null);
      setState(() {});
      return;
    }
    final song = _player?.audibleSong;
    final url = song == null
        ? ''
        : app.api.coverUrl(song.cover, source: song.source);
    if (url == _appliedUrl) return;
    _appliedUrl = url.isEmpty ? null : url;
    if (url.isEmpty) {
      AppColors.setAccent(null);
      setState(() {});
      return;
    }
    final brightness = Theme.of(context).brightness;
    CoverTint.of(url).then((color) {
      // A slower decode must not overwrite the artwork the user skipped to.
      if (!mounted || _appliedUrl != url) return;
      AppColors.setAccent(color, brightness: brightness);
      setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    if (_lastPref != app.accentFromCover) {
      _lastPref = app.accentFromCover;
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncAccent());
    }
    final mode = switch (app.settings.themeMode) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    return MaterialApp(
      title: '声屿',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: mode,
      // Status/navigation bar icons follow the active theme, including on
      // pages without an AppBar.
      builder: themedSystemUi,
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const OnboardingGate(child: AppShell()),
    );
  }
}
