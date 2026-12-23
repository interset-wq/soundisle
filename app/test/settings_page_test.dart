import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/settings/settings_nav.dart';
import 'package:soundisle/ui/pages/settings/settings_shell.dart';
import 'package:soundisle/ui/theme.dart';

Widget _host(AppState app, PlayerController player, ThemeData theme) {
  return MultiProvider(
    providers: [
      Provider<ApiClient>.value(value: app.api),
      ChangeNotifierProvider<AppState>.value(value: app),
      ChangeNotifierProvider<PlayerController>.value(value: player),
    ],
    child: MaterialApp(
      theme: theme,
      home: const Scaffold(body: SettingsPage()),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(AppState, PlayerController)> setUpApp(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    return (app, player);
  }

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  test('search entries rank title matches before keyword matches', () {
    final quality = searchSettingsEntries('音质');
    expect(quality, isNotEmpty);
    expect(quality.first.id, 'download_quality');

    final theme = searchSettingsEntries('深色');
    expect(theme.first.id, 'theme');

    final desktopOnly = searchSettingsEntries('键盘快捷键');
    expect(desktopOnly.map((entry) => entry.id), contains('shortcuts'));

    // Windows-only entries stay hidden in search on other platforms.
    final desktopLyrics = searchSettingsEntries('桌面歌词');
    if (Platform.isWindows) {
      expect(
        desktopLyrics.map((entry) => entry.id),
        contains('desktop_lyrics'),
      );
    } else {
      expect(desktopLyrics, isEmpty);
    }
    expect(searchSettingsEntries('zzzz-no-such-setting'), isEmpty);
    expect(
      kSettingsSearchEntries.map((entry) => entry.id).toSet().length,
      kSettingsSearchEntries.length,
    );
  });

  testWidgets('settings shell renders in light and dark at phone and desktop', (
    tester,
  ) async {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      for (final size in const [Size(390, 844), Size(1280, 860)]) {
        final (app, player) = await setUpApp(tester);
        setSize(tester, size);
        // Drop the previous tree so the page state (open section) does not
        // leak between theme/size iterations.
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(_host(app, player, theme));
        await tester.pump();

        if (size.width < 900) {
          // Phones show the category catalog first; a section opens on tap.
          expect(find.text('通用'), findsOneWidget);
          expect(find.text('音乐库与下载'), findsOneWidget);
          expect(find.text('外观'), findsNothing);
          await tester.tap(find.text('通用'));
          await tester.pump();
          // The section title moves into the header on phones; the content
          // keeps only the section's controls (and its reset action).
          expect(find.text('通用'), findsOneWidget);
          expect(find.text('重置本页'), findsOneWidget);
        }
        expect(find.text('通用'), findsWidgets);
        expect(find.text('外观'), findsOneWidget);
        expect(find.text('交互'), findsOneWidget);
        expect(find.text('强调色跟随封面'), findsOneWidget);
        expect(find.text('点歌后进入播放页'), findsOneWidget);
        expect(find.text('跟随系统'), findsOneWidget);
        expect(find.text('浅色'), findsOneWidget);
        expect(find.text('深色'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('search jumps to a matching setting in another section', (
    tester,
  ) async {
    final (app, player) = await setUpApp(tester);
    setSize(tester, const Size(1280, 860));
    await tester.pumpWidget(_host(app, player, AppTheme.light()));
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, '音质');
    await tester.pump();
    expect(find.text('找到 1 项设置'), findsOneWidget);
    expect(find.text('下载音质'), findsOneWidget);

    await tester.tap(find.text('下载音质'));
    await tester.pump();
    await tester.pump(kSettingsJumpDelay);
    await tester.pumpAndSettle();

    expect(find.text('找到 1 项设置'), findsNothing);
    expect(find.text('音乐库与下载'), findsWidgets);
    expect(find.text('下载音质'), findsOneWidget);
    expect(find.text('本地音乐库'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search empty state clears back to the section', (tester) async {
    final (app, player) = await setUpApp(tester);
    setSize(tester, const Size(390, 844));
    await tester.pumpWidget(_host(app, player, AppTheme.dark()));
    await tester.pump();
    // Open a section first: clearing the search must return to it, not to the
    // catalog.
    await tester.tap(find.text('通用'));
    await tester.pump();

    await tester.enterText(find.byType(TextField).first, 'zzzz');
    await tester.pump();
    expect(find.text('没有找到匹配的设置'), findsOneWidget);
    expect(find.text('清除搜索'), findsWidgets);

    await tester.tap(find.widgetWithText(OutlinedButton, '清除搜索'));
    await tester.pump();
    expect(find.text('没有找到匹配的设置'), findsNothing);
    expect(find.text('外观'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('every settings section opens from the nav without overflow', (
    tester,
  ) async {
    final (app, player) = await setUpApp(tester);
    setSize(tester, const Size(1280, 900));
    await tester.pumpWidget(_host(app, player, AppTheme.light()));
    await tester.pump();

    for (final section in SettingsSection.values) {
      final item = find.text(section.label);
      if (item.evaluate().isNotEmpty) {
        await tester.tap(item.first);
        await tester.pump();
      }
      expect(find.text(section.label), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  });
}
