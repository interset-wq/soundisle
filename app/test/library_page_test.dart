import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/library_page.dart';
import 'package:soundisle/ui/theme.dart';

void main() {
  testWidgets('wide library draws its own heading and one toolbar', (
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

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: LibraryPage(onOpenSearch: () {}),
        ),
      ),
    );
    await tester.pump();

    // One heading, not an AppBar title stacked under the shell's own bar.
    expect(find.text('音乐库'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);

    // Segmented tabs plus the grouping switch both live in the page.
    expect(find.textContaining('本地'), findsWidgets);
    for (final label in ['歌曲', '歌手', '专辑', '文件夹']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('在音乐库中搜索'), findsOneWidget);
  });
}