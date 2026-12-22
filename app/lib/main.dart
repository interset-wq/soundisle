import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'core/api_client.dart';
import 'core/app_state.dart';
import 'core/audio_handler.dart';
import 'core/backend.dart';
import 'core/desktop_lyrics.dart';
import 'core/desktop_tray_service.dart';
import 'core/export_service.dart';
import 'core/media_session.dart';
import 'core/mpris_service.dart';
import 'core/permissions.dart';
import 'core/player_bridge.dart';
import 'core/player_controller.dart';
import 'core/tools_service.dart';
import 'core/smtc_service.dart';
import 'ui/theme.dart';
import 'ui/desktop_lyrics_overlay.dart';
import 'ui/widgets/brand_mark.dart';

/// Registers the CJK fallback bundled with the Linux desktop build.
///
/// Without it Flutter resolves every missing CJK glyph through fontconfig,
/// which repeatedly opens the system's ~19 MB Noto CJK `.ttc` collections and
/// makes tab switches and scrolling crawl on slower machines. The font ships
/// next to the binary in `data/fonts` rather than as a Flutter asset so the
/// Android APK does not grow by 4 MB. If the file is missing, text still
/// renders through the system fallback; only speed is affected.
Future<void> _loadBundledCjkFont() async {
  if (!Platform.isLinux) return;
  try {
    final executable = File(Platform.resolvedExecutable);
    final font = File(
      '${executable.parent.path}/data/fonts/DroidSansFallbackFull.ttf',
    );
    if (!await font.exists()) return;
    final bytes = await font.readAsBytes();
    final loader = FontLoader(bundledCjkFontFamily)
      ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  } catch (_) {
    // The system fallback still covers CJK, just less efficiently.
  }
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  // The desktop-lyrics overlay runs in its own engine, spawned by
  // desktop_multi_window from this same entrypoint. Detect that engine by its
  // window arguments; every other engine (including the main window) boots the
  // full app below.
  try {
    final engine = await WindowController.fromCurrentEngine();
    if (engine.arguments == 'desktop_lyrics') {
      await configureDesktopLyricsWindow();
      runApp(DesktopLyricsOverlay(controller: engine));
      return;
    }
  } catch (_) {
    // The main window is not managed by desktop_multi_window; fall through.
  }

  await _loadBundledCjkFont();

  SoundisleAudioHandler? audioHandler;
  if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
    audioHandler = await AudioService.init(
      builder: SoundisleAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.soundisle.channel.audio',
        androidNotificationChannelName: '音乐播放',
        androidNotificationChannelDescription: '播放控制与当前歌曲信息',
        // Adaptive launcher icons are invalid as notification small icons on
        // some Android builds; use the dedicated monochrome drawable instead.
        androidNotificationIcon: 'drawable/ic_stat_soundisle',
        // Stay in the shade while a track is loaded, including when paused.
        // The foreground service keeps the notification ongoing; the stop
        // action removes it when the user really wants it gone.
        androidStopForegroundOnPause: false,
      ),
    );
  }
  if (Platform.isLinux || Platform.isWindows) {
    JustAudioMediaKit.ensureInitialized(linux: true, windows: true);
  }
  // Tray icon + close-to-tray residency on Windows; a no-op elsewhere.
  unawaited(DesktopTrayService.instance.init());

  runApp(BootstrapApp(audioHandler: audioHandler));
}

class BootstrapApp extends StatefulWidget {
  const BootstrapApp({super.key, this.audioHandler});

  /// Present on mobile/desktop platforms that support a media notification.
  final SoundisleAudioHandler? audioHandler;

  @override
  State<BootstrapApp> createState() => _BootstrapAppState();
}

class _BootstrapAppState extends State<BootstrapApp>
    with WidgetsBindingObserver {
  ApiClient? _api;
  AppState? _appState;
  PlayerController? _player;
  PlayerBridge? _bridge;
  MprisService? _mpris;
  SmtcService? _smtc;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.detached) return;
    // audio_service keeps its Flutter engine and the foreground service alive
    // after the task is removed, but the audio itself is streamed by the local
    // Go core. Stopping that server here would cut background playback and
    // remove the media notification, so keep it running while a track is loaded
    // (playing or paused). With no track loaded the process is free to go.
    final player = _player;
    if (player != null && player.hasSong) return;
    unawaited(BackendService.instance.stop());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bridge?.dispose();
    _mpris?.dispose();
    _smtc?.dispose();
    _player?.dispose();
    _appState?.dispose();
    _api?.close();
    // Windows closes the process without a Dart teardown in some paths; the
    // core also watches --parent-pid, so this is just the fast path.
    if (!Platform.isAndroid && !Platform.isIOS) {
      unawaited(BackendService.instance.stop());
    }
    super.dispose();
  }

  Future<void> _boot() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bootStopwatch = Stopwatch()..start();
      void bootCheckpoint(String label) {
        debugPrint('boot: $label at ${bootStopwatch.elapsedMilliseconds} ms');
      }

      bootCheckpoint('start');
      final handle = await BackendService.instance.start();
      bootCheckpoint('core ready');
      unawaited(AppPermissions.requestStartupPermissions());
      final api = ApiClient(baseUrl: handle.baseUrl, token: handle.token);
      final appState = AppState(api);
      await appState.initialize();
      bootCheckpoint('app state ready');
      final player = PlayerController(api, audioHandler: widget.audioHandler);
      player.onSongStarted = appState.recordPlayed;
      // Loudness normalisation lives in the shared backend settings so the CLI
      // and app agree; forward changes to the player without a restart.
      appState.onLoudnessChanged = player.applyLoudness;
      unawaited(
        player.applyLoudness(
          appState.settings.loudnessMode,
          appState.settings.loudnessTarget,
        ),
      );
      MediaSession.install();
      MediaSession.onStopped = player.handleExternalStop;
      // Bring back the last queue and track, paused where the user left off.
      await player.restoreSnapshot();
      // Equaliser chain and crossfade window need to exist before the first
      // track loads.
      unawaited(player.restoreEq());
      unawaited(player.restoreCrossfade());
      // The queue is persisted, so local entries may still carry metadata from
      // before a tag fix. Refresh them from the freshly scanned library.
      appState.onLocalSongsChanged = () {
        player.refreshQueueMetadata(appState.localSongs);
      };
      player.refreshQueueMetadata(appState.localSongs);
      final bridge = PlayerBridge(api, player);
      unawaited(bridge.start());
      bootCheckpoint('services started');
      // Desktop lyrics overlay (Windows): reopens when the user left it on.
      unawaited(DesktopLyricsController.instance.restore(player));
      // Tray hover tooltip follows the current track.
      DesktopTrayService.instance.attach(player);
      // Linux desktop shells look for the player over MPRIS. It is a no-op on
      // every other platform, so phones are unaffected.
      final mpris = MprisService(api, player);
      unawaited(mpris.start());
      // Windows taskbar flyout, lock screen and hardware media keys go through
      // SMTC; a no-op on every other platform.
      final smtc = SmtcService(api, player);
      unawaited(smtc.start());
      if (!mounted) {
        smtc.dispose();
        mpris.dispose();
        bridge.dispose();
        player.dispose();
        api.close();
        return;
      }
      bootCheckpoint('first frame ready');
      setState(() {
        _api = api;
        _appState = appState;
        _player = player;
        _bridge = bridge;
        _mpris = mpris;
        _smtc = smtc;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // The stored theme lives in the backend settings and is only available
    // after boot, so the splash follows the system brightness to avoid a
    // jarring flash for users who picked light mode.
    Widget splashApp(Widget home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      builder: themedSystemUi,
      home: home,
    );
    if (_loading) {
      return splashApp(const _SplashScreen());
    }
    if (_error != null) {
      return splashApp(_ErrorScreen(message: _error!, onRetry: _boot));
    }
    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: _api!),
        ChangeNotifierProvider<AppState>.value(value: _appState!),
        ChangeNotifierProvider<PlayerController>.value(value: _player!),
        ChangeNotifierProvider<ToolsService>(
          create: (context) => ToolsService(context.read<ApiClient>()),
        ),
        ChangeNotifierProvider<ExportService>(
          create: (context) => ExportService(context.read<ApiClient>()),
        ),
      ],
      child: const MusicApp(),
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(26),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.accent.withValues(alpha: 0.32),
                    blurRadius: 40,
                    offset: const Offset(0, 16),
                  ),
                ],
              ),
              child: const BrandMark(size: 84, radius: 26),
            ),
            const SizedBox(height: 26),
            const Text(
              '声屿',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '正在启动音乐核心…',
              style: TextStyle(fontSize: 12, color: context.neutral(0.42)),
            ),
            const SizedBox(height: 26),
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorScreen extends StatelessWidget {
  const _ErrorScreen({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.redAccent.withValues(alpha: 0.12),
                  ),
                  child: const Icon(
                    Icons.error_outline_rounded,
                    size: 34,
                    color: Colors.redAccent,
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  '音乐核心启动失败',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                SelectableText(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.6,
                    color: context.neutral(0.5),
                  ),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
