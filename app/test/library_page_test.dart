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
  testWidgets('wide library draws its own heading and no empty toolbar', (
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
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);

    // Segmented tabs live in the page.
    expect(find.textContaining('本地'), findsWidgets);

    // An empty library hides the grouping toolbar entirely: that row only
    // restates "0 首歌曲" and the empty state already owns the actions.
    expect(find.text('还没有本地音乐'), findsOneWidget);
    for (final label in ['歌曲', '歌手', '专辑', '文件夹']) {
      expect(find.text(label), findsNothing);
    }
    expect(find.text('在音乐库中搜索'), findsNothing);
    expect(find.text('重新扫描'), findsOneWidget);
  });

  testWidgets('phone library tab pill wraps the full active label', (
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

    final tabBar = tester.widget<TabBar>(find.byType(TabBar));
    expect(tabBar.indicatorSize, TabBarIndicatorSize.tab);
    final labelPadding = tabBar.labelPadding!.resolve(TextDirection.ltr);
    final indicatorPadding = tabBar.indicatorPadding.resolve(TextDirection.ltr);
    // The pill is the full tab slot deflated by the indicator inset, leaving
    // 28dp of horizontal room around the text instead of clipping its edges.
    expect(labelPadding.horizontal - indicatorPadding.horizontal, 28);

    final strip = tester.getRect(find.byType(TabBar));
    expect(strip.left, 18);
    expect(strip.right, 372);
    final label = tester.getRect(find.text('本地 0'));
    expect(label.left - strip.left, greaterThan(14));
    expect(strip.right - label.right, greaterThan(14));
  });
}
