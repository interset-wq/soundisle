import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/home_page.dart';
import 'package:soundisle/ui/theme.dart';

Song song(String id, String name) => Song(
  id: id,
  name: name,
  artist: '测试歌手',
  album: '测试专辑',
  duration: 185,
  source: 'local',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('home shows the shelf of local music on a desktop window', (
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

    final local = [for (var i = 0; i < 6; i++) song('$i', '本地歌曲$i')];
    app.localSongs = local;
    app.recentSongs = local.take(2).toList();
    app.collections = [
      const Collection(id: 'favorites', name: '我喜欢的音乐', isFavorites: true),
      Collection(id: 'p1', name: '深夜循环', songs: local.take(3).toList()),
    ];
    player.queue = [local.first];
    player.index = 0;
    player.current = local.first;

    await tester.pumpWidget(
      MultiProvider(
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
      ),
    );
    await tester.pump();

    expect(find.text('最近添加'), findsOneWidget);
    expect(find.text('我的歌单'), findsOneWidget);
    expect(find.text('继续播放'), findsOneWidget);
    expect(find.text('本地歌曲0'), findsWidgets);
    expect(find.text('深夜循环'), findsOneWidget);
    // The favourites collection is not a user playlist, so it must not appear
    // in the "我的歌单" shelf.
    expect(find.text('我喜欢的音乐'), findsNothing);
    expect(tester.takeException(), isNull);

    // Let the initial network probe finish so no timer outlives the test.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('home keeps a single column on a phone window', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    app.localSongs = [for (var i = 0; i < 4; i++) song('$i', '本地歌曲$i')];
    // A playing track is the tightest case on a phone: cover, title, progress
    // and the action button all share one row.
    player.queue = [app.localSongs.first];
    player.index = 0;
    player.current = app.localSongs.first;

    await tester.pumpWidget(
      MultiProvider(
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
      ),
    );
    await tester.pump();

    expect(find.text('最近添加'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
  });
}