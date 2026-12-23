import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/home_page.dart';
import 'package:soundisle/ui/theme.dart';

Song song(String id, String name, {String source = 'local'}) => Song(
  id: id,
  name: name,
  artist: '测试歌手',
  album: '测试专辑',
  duration: 185,
  source: source,
);

class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'http://127.0.0.1:1', token: 'test');

  @override
  Future<PlayInfo> play(Song song) async =>
      const PlayInfo(url: 'http://127.0.0.1:1/stream', ext: 'mp3');

  @override
  Future<String> lyric(Song song) async => '';

  @override
  String coverUrl(String? raw, {String source = ''}) => '';

  @override
  Future<({List<DownloadTask> tasks, Set<String> downloaded})>
  downloads() async =>
      (tasks: const <DownloadTask>[], downloaded: const <String>{});

  @override
  Future<List<TopListGroup>> topLists({
    List<String> sources = const [],
  }) async => const [
    TopListGroup(
      source: 'netease',
      name: '网易云音乐',
      lists: [TopList(id: 'chart-1', name: '飙升榜', source: 'netease')],
    ),
  ];

  @override
  Future<List<Song>> toplistSongs(String source, String id) async => [
    song('chart-a', '榜单歌曲 A', source: 'netease'),
    song('chart-b', '榜单歌曲 B', source: 'netease'),
  ];

  @override
  Future<List<Song>> hotSongs(String source, {int limit = 20}) async => [
    song('hot-a', '热门歌曲 A', source: 'netease'),
  ];
}

class _StubAudioPlayer extends AudioPlayer {
  @override
  Future<Duration?> setAudioSource(
    AudioSource audioSource, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async => const Duration(minutes: 3);

  @override
  Future<void> play() async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> seek(Duration? position, {int? index}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> dispose() async {}
}

Widget host(AppState app, PlayerController player) => MultiProvider(
  providers: [
    Provider<ApiClient>.value(value: app.api),
    ChangeNotifierProvider.value(value: app),
    ChangeNotifierProvider.value(value: player),
  ],
  child: MaterialApp(
    theme: AppTheme.dark(),
    home: Scaffold(
      body: HomePage(onOpenSearch: () {}, onOpenLibrary: () {}),
    ),
  ),
);

void _desktopView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _phoneView(WidgetTester tester) {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('home shows sonic shore hero, daily mix and charts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _desktopView(tester);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);

    final local = [for (var i = 0; i < 6; i++) song('$i', '本地歌曲$i')];
    app.localSongs = local;
    app.recentSongs = local.take(2).toList();
    player.queue = [local.first];
    player.index = 0;
    player.current = local.first;

    await tester.pumpWidget(host(app, player));
    await tester.pump();

    // The Soundisle hero is the new home signature.
    expect(find.text('SOUND ISLE  ·  声屿'), findsOneWidget);
    expect(find.text('今天，想听点什么？'), findsOneWidget);
    expect(find.text('随便听听'), findsOneWidget);
    expect(find.text('去搜索'), findsOneWidget);
    // Now-playing card reflects the current track.
    expect(find.text('正在漂流'), findsOneWidget);
    expect(find.text('本地歌曲0'), findsWidgets);
    // Daily mix sits under the hero and draws from recent local plays.
    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('2 首'), findsOneWidget);
    expect(find.textContaining('根据收藏与最近播放生成'), findsOneWidget);
    expect(find.byTooltip('播放每日推荐'), findsOneWidget);
    // Old shortcut shelves stay gone.
    expect(find.text('最近记录'), findsNothing);
    expect(find.textContaining('上传歌曲'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('home is a chart page on a phone window and hides an empty mix', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _phoneView(tester);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    app.localSongs = [for (var i = 0; i < 4; i++) song('$i', '本地歌曲$i')];
    player.queue = [app.localSongs.first];
    player.index = 0;
    player.current = app.localSongs.first;

    await tester.pumpWidget(host(app, player));
    await tester.pump();

    // Phone keeps the page header, and the hero brings the Soundisle identity.
    expect(find.text('今天，想听点什么？'), findsOneWidget);
    expect(find.text('随便听听'), findsOneWidget);
    // No favorites/recent/chart candidates yet: the card stays hidden.
    expect(find.text('每日推荐'), findsNothing);
    expect(find.text('最近记录'), findsNothing);
    expect(find.textContaining('歌单合并'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('daily mix play button queues the mix', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _desktopView(tester);
    final api = _FakeApi();
    final app = AppState(api)..tapSongOpensPlayer = false;
    final player = PlayerController(api, engine: _StubAudioPlayer());
    addTearDown(player.dispose);
    final local = [for (var i = 0; i < 5; i++) song('$i', '本地歌曲$i')];
    app.localSongs = local;
    app.collections = [
      Collection(
        id: 'favorites',
        name: '我喜欢的音乐',
        isFavorites: true,
        songs: local.take(3).toList(),
      ),
    ];
    app.recentSongs = [local[1], local[3]];

    await tester.pumpWidget(host(app, player));
    await tester.pump();
    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('4 首'), findsOneWidget);

    await tester.tap(find.byTooltip('播放每日推荐'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(player.queue, hasLength(4));
    expect(player.queue.map((e) => e.id).toSet(), {'0', '1', '2', '3'});
    expect(player.current?.key, player.queue.first.key);
    expect(tester.takeException(), isNull);
  });

  testWidgets('daily mix adapts its copy when filled from charts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _desktopView(tester);
    final api = _FakeApi();
    final app = AppState(api)..tapSongOpensPlayer = false;
    app.sources = const [
      SourceInfo(
        id: 'netease',
        name: '网易云音乐',
        detailed: SourceCapabilities(
          topLists: true,
          topListSongs: true,
          hotSongs: true,
        ),
      ),
    ];
    final player = PlayerController(api, engine: _StubAudioPlayer());
    addTearDown(player.dispose);

    await tester.pumpWidget(host(app, player));
    await tester.pumpAndSettle();

    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('3 首'), findsOneWidget);
    expect(find.textContaining('由今日榜单与热门填充'), findsOneWidget);
    expect(find.textContaining('根据收藏与最近播放生成'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
