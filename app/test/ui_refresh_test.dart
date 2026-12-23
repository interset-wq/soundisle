import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/home_page.dart';
import 'package:soundisle/ui/pages/player_page.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/app_sidebar.dart';
import 'package:soundisle/ui/widgets/desktop_player_bar.dart';
import 'package:soundisle/ui/widgets/mini_player.dart';
import 'package:soundisle/ui/widgets/play_queue_panel.dart';
import 'package:soundisle/ui/widgets/shell_panel.dart';
import 'package:soundisle/ui/widgets/shell_top_bar.dart';

Song _song(String id, String name) => Song(
  id: id,
  name: name,
  artist: '测试歌手',
  album: '测试专辑',
  duration: 185,
  cover: 'https://example.com/$id.jpg',
  source: 'netease',
);

Widget _host(
  AppState app,
  PlayerController player,
  Widget child, {
  required ThemeData theme,
}) {
  return MultiProvider(
    providers: [
      Provider<ApiClient>.value(value: app.api),
      ChangeNotifierProvider.value(value: app),
      ChangeNotifierProvider.value(value: player),
    ],
    child: MaterialApp(
      theme: theme,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('light and dark themes expose distinct, readable surface roles', () {
    final light = AppTheme.light();
    final dark = AppTheme.dark();

    expect(light.scaffoldBackgroundColor, AppColors.lightBackground);
    expect(dark.scaffoldBackgroundColor, AppColors.darkBackground);
    expect(light.colorScheme.onSurface.computeLuminance(), lessThan(0.1));
    expect(dark.colorScheme.onSurface.computeLuminance(), greaterThan(0.8));
    expect(
      light.colorScheme.surfaceContainerLow,
      isNot(dark.colorScheme.surfaceContainerLow),
    );
    expect(light.inputDecorationTheme.filled, isTrue);
    expect(light.filledButtonTheme.style?.shape?.resolve({}), isNotNull);
  });

  testWidgets(
    'motion durations collapse when the platform disables animations',
    (tester) async {
      Future<Duration> resolve(bool disabled) async {
        late Duration result;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(disableAnimations: disabled),
            child: Builder(
              builder: (context) {
                result = AppMotion.resolve(context, AppMotion.normal);
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        return result;
      }

      expect(await resolve(false), AppMotion.normal);
      expect(await resolve(true), Duration.zero);
    },
  );

  testWidgets('desktop player bar follows the light theme', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final song = _song('1', '晴天');
    player.queue = [song];
    player.index = 0;
    player.current = song;

    await tester.pumpWidget(
      _host(
        app,
        player,
        DesktopPlayerBar(queueOpen: true, onToggleQueue: () {}),
        theme: AppTheme.light(),
      ),
    );
    await tester.pump();

    expect(find.text('晴天'), findsOneWidget);
    final surface = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byType(DesktopPlayerBar),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final decoration = surface.decoration as BoxDecoration;
    expect(decoration.color, AppTheme.light().colorScheme.surfaceContainer);
    expect(decoration.border, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shell chrome shares one bordered Ink Glass panel surface', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final song = _song('1', '晴天');
    player.queue = [song];
    player.index = 0;
    player.current = song;

    BoxDecoration panelOf(WidgetTester tester, Finder root) {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.descendant(of: root, matching: find.byType(ShellPanel)),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return box.decoration as BoxDecoration;
    }

    final chrome = <String, Widget>{
      'header': ShellTopBar(
        title: '榜单',
        sidebarCollapsed: false,
        onToggleSidebar: () {},
        onSearch: () {},
        onShortcuts: () {},
        themeMode: 'dark',
        accentFromCover: false,
        onThemeMode: (_) {},
        onToggleAccentFromCover: () {},
      ),
      'sidebar': AppSidebar(
        index: 0,
        collapsed: false,
        onSelect: (_) {},
        onOpenAgent: () {},
      ),
      'queue': PlayQueuePanel(onClose: () {}),
      'deck': DesktopPlayerBar(queueOpen: true, onToggleQueue: () {}),
      'miniplayer': const MiniPlayer(),
    };

    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      for (final entry in chrome.entries) {
        await tester.pumpWidget(_host(app, player, entry.value, theme: theme));
        await tester.pump();
        // Let MaterialApp's 200ms theme transition finish without waiting for
        // continuously animating progress indicators.
        await tester.pump(const Duration(milliseconds: 300));
        final decoration = panelOf(
          tester,
          find.byType(entry.value.runtimeType),
        );
        expect(
          decoration.color,
          theme.colorScheme.surfaceContainer,
          reason: '${entry.key} panel fill',
        );
        expect(decoration.border, isNotNull, reason: '${entry.key} border');
        expect(
          decoration.borderRadius,
          isNotNull,
          reason: '${entry.key} radius',
        );
        expect(decoration.boxShadow, isNotEmpty, reason: '${entry.key} shadow');
        expect(tester.takeException(), isNull, reason: entry.key);
      }
    }
  });

  testWidgets('queue panel renders cleanly in light theme with search', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final songs = [_song('1', '第一首'), _song('2', '第二首')];
    player.queue = List<Song>.of(songs);
    player.index = 0;
    player.current = songs[0];

    await tester.pumpWidget(
      _host(
        app,
        player,
        PlayQueuePanel(onClose: () {}, width: 390),
        theme: AppTheme.light(),
      ),
    );
    await tester.pump();

    expect(find.text('播放队列'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '第二');
    await tester.pump();
    expect(find.text('第二首'), findsOneWidget);
    expect(find.text('第一首'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home renders in light theme on phone and desktop widths', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    app.localSongs = [for (var i = 0; i < 4; i++) _song('$i', '本地歌曲$i')];
    player.queue = [app.localSongs.first];
    player.index = 0;
    player.current = app.localSongs.first;

    for (final size in const [Size(390, 844), Size(1440, 900)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        _host(
          app,
          player,
          HomePage(onOpenSearch: () {}, onOpenLibrary: () {}),
          theme: AppTheme.light(),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('player page renders in both themes with shell and standalone', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final songs = [_song('1', '晴天'), _song('2', '七里香')];
    player.queue = List<Song>.of(songs);
    player.index = 0;
    player.current = songs[0];

    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        _host(app, player, const PlayerPage(), theme: theme),
      );
      await tester.pump();
      expect(find.text('晴天'), findsWidgets);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(1400, 900);
      await tester.pumpWidget(
        _host(app, player, const PlayerPage(inShell: true), theme: theme),
      );
      await tester.pump();
      expect(find.text('播放列表'), findsOneWidget);
      expect(find.text('歌词'), findsWidgets);
      expect(tester.takeException(), isNull);
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('long fallback label stays clear of player header buttons', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    )..sources = const [SourceInfo(id: 'migu', name: '咪咕音乐')];
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final song = Song(
      id: '1',
      name: 'Sins Of The Father (Live Version)',
      artist: 'Original Artist',
      album: 'Son Of Spergy',
      duration: 323,
      source: 'netease',
    );
    player.queue = [song];
    player.index = 0;
    player.current = song;
    player.playInfo = const PlayInfo(
      url: 'http://127.0.0.1:1/stream',
      ext: 'mp3',
      fallbackSource: 'migu',
      fallbackName: 'Sins Of The Father',
      fallbackArtist: 'Daniel Caesar / Bon Iver',
    );

    for (final width in const [360.0, 320.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        _host(app, player, const PlayerPage(), theme: AppTheme.light()),
      );
      await tester.pump();

      final label = find.text('已自动切换到 咪咕音乐 · 版本不同');
      expect(label, findsOneWidget);
      expect(
        find.byTooltip(
          '已自动切换到 咪咕音乐：Daniel Caesar / Bon Iver - Sins Of The Father',
        ),
        findsOneWidget,
      );
      final back = tester.getRect(
        find.ancestor(
          of: find.byIcon(Icons.keyboard_arrow_down_rounded),
          matching: find.byType(IconButton),
        ),
      );
      final more = tester.getRect(
        find.ancestor(
          of: find.byIcon(Icons.more_horiz_rounded),
          matching: find.byType(IconButton),
        ),
      );
      final text = tester.getRect(label);
      expect(text.left, greaterThanOrEqualTo(back.right));
      expect(text.right, lessThanOrEqualTo(more.left));
      expect(tester.takeException(), isNull, reason: 'width $width');
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
