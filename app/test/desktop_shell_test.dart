import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/player_page.dart';
import 'package:soundisle/ui/shell_navigation.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/desktop_player_bar.dart';
import 'package:soundisle/ui/widgets/mini_player.dart';
import 'package:soundisle/ui/widgets/player_route.dart';
import 'package:soundisle/ui/widgets/play_queue_panel.dart';
import 'package:soundisle/ui/widgets/swipe_to_skip.dart';

Song queueSong(String id, String name) => Song(
  id: id,
  name: name,
  artist: '测试歌手',
  album: '测试专辑',
  duration: 125,
  source: 'netease',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget wrap({
    required Widget child,
    required AppState app,
    required PlayerController player,
  }) {
    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: app.api),
        ChangeNotifierProvider.value(value: app),
        ChangeNotifierProvider.value(value: player),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(body: child),
      ),
    );
  }

  test('refreshQueueMetadata rewrites stale local entries only', () {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);

    Song local(String id, String name, String artist) =>
        Song(id: id, name: name, artist: artist, source: 'local');
    final broken = local('5', 'Â¡íÇÅ²ÐÑ©', 'Vae DíÁÓ');
    final remote = queueSong('9', '晴天');
    player.queue = [broken, remote, queueSong('10', '七里香')];
    player.index = 0;
    player.current = broken;

    player.refreshQueueMetadata([
      local('5', '断桥残雪', '许嵩'),
      local('6', '其他歌', '别人'),
    ]);

    expect(player.queue[0].name, '断桥残雪');
    expect(player.queue[0].artist, '许嵩');
    expect(player.current?.name, '断桥残雪');
    // Non-local entries and local entries missing from the library stay as-is.
    expect(player.queue[1].name, '晴天');
    expect(player.queue[2].name, '七里香');
  });

  testWidgets('queue panel lists the queue and highlights the current song', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final songs = [queueSong('1', '第一首'), queueSong('2', '第二首')];
    player.queue = List<Song>.of(songs);
    player.index = 1;
    player.current = songs[1];

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: PlayQueuePanel(onClose: () {}),
      ),
    );
    await tester.pump();

    expect(find.text('播放队列'), findsOneWidget);
    expect(find.text('第一首'), findsOneWidget);
    expect(find.text('第二首'), findsOneWidget);
    expect(find.text('2 首 · 4 分钟'), findsOneWidget);
    // The playing row is flagged by the accent title plus a 2px accent bar,
    // instead of the equaliser glyph the older row carried.
    final activeTitle = tester.widget<Text>(find.text('第二首'));
    expect(activeTitle.style?.color, AppColors.accent);
    final idleTitle = tester.widget<Text>(find.text('第一首'));
    expect(idleTitle.style?.color, isNull);
  });

  testWidgets('clearing the queue keeps the current track', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final songs = [
      queueSong('1', '第一首'),
      queueSong('2', '第二首'),
      queueSong('3', '第三首'),
    ];
    player.queue = List<Song>.of(songs);
    player.index = 1;
    player.current = songs[1];

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: PlayQueuePanel(onClose: () {}),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('清空队列'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '清空'));
    await tester.pumpAndSettle();

    expect(player.queue.map((e) => e.name), ['第二首']);
    expect(player.index, 0);
    expect(player.current?.name, '第二首');
    // Let the 800ms snapshot debounce fire before the test zone closes;
    // otherwise the fake timer stays pending and the binding fails the test.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('transport bar shows the idle state and toggles the queue', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    // The 82px bar keeps its 280px side blocks only at desktop widths.
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    var toggled = 0;

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: DesktopPlayerBar(
          queueOpen: false,
          onToggleQueue: () => toggled++,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('未在播放'), findsOneWidget);
    await tester.tap(find.byTooltip('展开播放队列 (Ctrl+P)'));
    expect(toggled, 1);
  });

  testWidgets('transport bar shows the current track and duration', (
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
    player.queue = [queueSong('1', '正在播放的歌')];
    player.index = 0;
    player.current = player.queue.first;

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: DesktopPlayerBar(queueOpen: true, onToggleQueue: () {}),
      ),
    );
    await tester.pump();

    expect(find.text('正在播放的歌'), findsOneWidget);
    expect(find.text('测试歌手'), findsOneWidget);
    expect(find.text('2:05'), findsOneWidget);
    // The queue length moved from a badge on the icon into the tooltip.
    expect(find.byTooltip('收起播放队列 · 1 首 (Ctrl+P)'), findsOneWidget);
  });

  testWidgets('hovering the seek bar previews the target time', (tester) async {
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
    player.queue = [queueSong('1', '正在播放的歌')];
    player.index = 0;
    player.current = player.queue.first;

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: DesktopPlayerBar(queueOpen: true, onToggleQueue: () {}),
      ),
    );
    await tester.pump();

    // Idle: the left timestamp is the live position.
    expect(find.text('0:00'), findsOneWidget);

    // Hovering the middle of the hairline previews half of the 2:05 song.
    final seek = find.byKey(const ValueKey('transportProgress'));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(tester.getCenter(seek)));
    await tester.pump();
    expect(find.text('1:02'), findsOneWidget);
    expect(find.text('0:00'), findsNothing);

    await tester.sendEventToBinding(pointer.removePointer());
    await tester.pump();
    expect(find.text('0:00'), findsOneWidget);
  });

  testWidgets('player page toggles the shell playlist dock', (tester) async {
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
    final songs = [queueSong('1', '第一首'), queueSong('2', '第二首')];
    player.queue = List<Song>.of(songs);
    player.index = 0;
    player.current = songs[0];

    await tester.pumpWidget(
      wrap(app: app, player: player, child: const PlayerPage(inShell: true)),
    );
    await tester.pump();

    // The playlist is the shell's dock, not a second panel inside the page.
    expect(find.byType(PlayQueuePanel), findsNothing);
    expect(app.playQueueOpen, isTrue);

    await tester.tap(find.text('播放列表'));
    await tester.pump();
    expect(app.playQueueOpen, isFalse);

    await tester.tap(find.text('播放列表'));
    await tester.pump();
    expect(app.playQueueOpen, isTrue);
  });

  testWidgets('openPlayerPage uses the shell on wide windows', (tester) async {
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
    player.queue = [queueSong('1', '第一首')];
    player.index = 0;
    player.current = player.queue.first;

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => openPlayerPage(context),
            child: const Text('打开播放页'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开播放页'));
    await tester.pump();

    // Wide windows keep the shell, so no full-screen route is pushed.
    expect(app.nowPlayingOpen, isTrue);
    expect(find.byType(PlayerPage), findsNothing);
  });

  testWidgets('page mini player defers to the desktop shell', (tester) async {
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
    player.queue = [queueSong('1', '第一首')];
    player.index = 0;
    player.current = player.queue.first;

    await tester.pumpWidget(
      wrap(app: app, player: player, child: const PageMiniPlayer()),
    );
    await tester.pump();

    // The wide shell already renders DesktopPlayerBar, so the page-level copy
    // must not add a second bottom bar.
    expect(find.byType(MiniPlayer), findsNothing);

    tester.view.physicalSize = const Size(800, 900);
    await tester.pumpAndSettle();
    expect(find.byType(MiniPlayer), findsOneWidget);
  });

  testWidgets('mini player keeps tap, swipe-to-skip and swipe-up gestures', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    player.queue = [queueSong('1', '第一首')];
    player.index = 0;
    player.current = player.queue.first;

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: const Scaffold(
          bottomNavigationBar: SafeArea(top: false, child: MiniPlayer()),
        ),
      ),
    );
    await tester.pump();

    final swipe = tester.widget<SwipeInkWell>(find.byType(SwipeInkWell));
    expect(swipe.onTap, isNotNull);
    expect(swipe.onNext, isNotNull);
    expect(swipe.onPrevious, isNotNull);
    expect(swipe.onSwipeUp, isNotNull);
  });

  testWidgets('follow-up pages from the docked player stay in the shell', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    app.setNowPlayingOpen(true);
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: ShellNavigation(
            navigatorKey: navigatorKey,
            child: Stack(
              children: [
                Navigator(
                  key: navigatorKey,
                  onGenerateRoute: (_) =>
                      MaterialPageRoute(builder: (_) => const Text('内容页')),
                ),
                Center(
                  child: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => openContentFromPlayer(
                        context,
                        inShell: true,
                        replace: true,
                        builder: (_) => const Text('目标页'),
                      ),
                      child: const Text('打开'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    // The overlay closes and the new page is pushed onto the content
    // navigator, so the shell chrome around it survives.
    expect(app.nowPlayingOpen, isFalse);
    expect(find.text('目标页'), findsOneWidget);
    expect(navigatorKey.currentState!.canPop(), isTrue);

    navigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('内容页'), findsOneWidget);
    expect(find.text('目标页'), findsNothing);
  });

  testWidgets('openPlayerPage pushes a route on narrow windows', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    player.queue = [queueSong('1', '第一首')];
    player.index = 0;
    player.current = player.queue.first;

    await tester.pumpWidget(
      wrap(
        app: app,
        player: player,
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () => openPlayerPage(context),
            child: const Text('打开播放页'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开播放页'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(app.nowPlayingOpen, isFalse);
    expect(find.byType(PlayerPage), findsOneWidget);

    await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PlayerPage), findsNothing);
  });
}
