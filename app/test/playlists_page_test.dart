import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/playlists_page.dart';
import 'package:soundisle/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('playlists tab is the online shelves only', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final app = AppState(ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'));
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    app.collections = [
      const Collection(
        id: 'p1',
        name: '深夜循环',
        songs: [
          Song(id: '1', name: '第一首', artist: '歌手', source: 'local'),
        ],
      ),
    ];

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: PlaylistsPage()),
        ),
      ),
    );
    await tester.pump();

    // 我的歌单 moved to 音乐库: owning collections must not put a local section,
    // a create action or the collection name back on this page. 发现歌单 only
    // appears once the core reports a browsable source, which this test has no
    // backend for, so the assertion is that nothing local is left.
    expect(find.text('我的歌单'), findsNothing);
    expect(find.text('深夜循环'), findsNothing);
    expect(find.text('新建歌单'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
  });
}