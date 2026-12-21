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

Widget host(AppState app, PlayerController player) => MultiProvider(
  providers: [
    Provider<ApiClient>.value(value: app.api),
    ChangeNotifierProvider.value(value: app),
    ChangeNotifierProvider.value(value: player),
  ],
  child: MaterialApp(
    theme: AppTheme.dark(),
    home: Scaffold(body: HomePage(onOpenSearch: () {}, onOpenLibrary: () {})),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

    testWidgets('home shows sonic shore hero and charts', (tester) async {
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
    // Old shortcut shelves stay gone.
    expect(find.text('每日推荐'), findsNothing);
    expect(find.text('最近记录'), findsNothing);
    expect(find.textContaining('上传歌曲'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('home is a chart page on a phone window', (tester) async {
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
    player.queue = [app.localSongs.first];
    player.index = 0;
    player.current = app.localSongs.first;

    await tester.pumpWidget(host(app, player));
    await tester.pump();

    // Phone keeps the page header, and the hero brings the Soundisle identity.
    expect(find.text('今天，想听点什么？'), findsOneWidget);
    expect(find.text('随便听听'), findsOneWidget);
    expect(find.text('每日推荐'), findsNothing);
    expect(find.text('最近记录'), findsNothing);
    expect(find.textContaining('歌单合并'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
  });
}
