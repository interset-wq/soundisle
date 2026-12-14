import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/widgets/desktop_shortcuts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('desktop shortcuts fire search, tabs and back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);

    var searched = 0;
    var back = 0;
    var queue = 0;
    int? selected;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          home: DesktopShortcuts(
            onSearch: () => searched++,
            onBack: () => back++,
            onSelectTab: (index) => selected = index,
            onToggleQueue: () => queue++,
            child: const Scaffold(body: Text('content')),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(searched, 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(queue, 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(selected, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(back, 1);
  });

  testWidgets('question mark opens the shortcut list', (tester) async {
    SharedPreferences.setMockInitialValues({});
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
          home: DesktopShortcuts(
            onSearch: () {},
            onBack: () {},
            onSelectTab: (_) {},
            child: const Scaffold(body: Text('content')),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.slash);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    expect(find.text('键盘快捷键'), findsOneWidget);
    expect(find.text('F11'), findsOneWidget);
    // Close it so the module-level guard is released for later tests.
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('键盘快捷键'), findsNothing);
  });

  testWidgets('shortcut help cannot stack and Esc is one step', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    var back = 0;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          home: DesktopShortcuts(
            onSearch: () {},
            onBack: () => back++,
            onSelectTab: (_) {},
            child: const Scaffold(body: Text('content')),
          ),
        ),
      ),
    );
    await tester.pump();

    Future<void> pressQuestionMark() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    await pressQuestionMark();
    expect(find.text('键盘快捷键'), findsOneWidget);
    // A second press must reuse the open dialog instead of stacking another.
    await pressQuestionMark();
    expect(find.text('键盘快捷键'), findsOneWidget);

    // With a popup open, Esc asks the shell to back out (which pops it) rather
    // than toggling fullscreen or navigating underneath the dialog.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(back, 1);
    expect(find.text('键盘快捷键'), findsNothing);

    // The module-level guard is released, so the shortcut works again.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(back, 2);
    await pressQuestionMark();
    expect(find.text('键盘快捷键'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
  });

  testWidgets('minus and equals step the volume', (tester) async {
    SharedPreferences.setMockInitialValues({});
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
          home: DesktopShortcuts(
            onSearch: () {},
            onBack: () {},
            onSelectTab: (_) {},
            child: const Scaffold(body: Text('content')),
          ),
        ),
      ),
    );
    await tester.pump();

    final start = player.volume;
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pump();
    expect(player.volume, closeTo(start + 0.05, 0.0001));

    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.pump();
    expect(player.volume, closeTo(start - 0.05, 0.0001));

    // Flush the debounced preference write so no timer outlives the test.
    await tester.pump(const Duration(milliseconds: 600));
  });

  testWidgets('shortcuts still work when a route covers the shell', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    int? selected;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          home: DesktopShortcuts(
            onSearch: () {},
            onBack: () {},
            onSelectTab: (index) => selected = index,
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(builder: (_) => const Scaffold()),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // The now-playing page is pushed on the root navigator, above the shell.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(selected, 2);
  });

  testWidgets('space activates a focused button instead of playback', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    var pressed = 0;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          home: DesktopShortcuts(
            onSearch: () {},
            onBack: () {},
            onSelectTab: (_) {},
            child: Scaffold(
              body: Center(
                child: ElevatedButton(
                  autofocus: true,
                  onPressed: () => pressed++,
                  child: const Text('confirm'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(pressed, 1);
  });

  testWidgets('space is not stolen from a focused text field', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: app.api),
          ChangeNotifierProvider.value(value: app),
          ChangeNotifierProvider.value(value: player),
        ],
        child: MaterialApp(
          home: DesktopShortcuts(
            onSearch: () {},
            onBack: () {},
            onSelectTab: (_) {},
            child: Scaffold(
              body: TextField(controller: controller, autofocus: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'a b');
    expect(controller.text, 'a b');
    // Space must remain available to the text field, not toggle playback.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(tester.takeException(), isNull);
  });
}
