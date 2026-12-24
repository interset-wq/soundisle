import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/ui/pages/onboarding_page.dart';
import 'package:soundisle/ui/theme.dart';

Widget _host(Widget child, {ThemeData? theme}) =>
    MaterialApp(theme: theme ?? AppTheme.light(), home: child);

void main() {
  testWidgets('first launch shows the tour and skipping persists it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_host(const OnboardingGate(child: Text('HOME'))));
    await tester.pumpAndSettle();

    expect(find.text('音乐留在自己的设备里'), findsOneWidget);
    expect(find.text('跳过'), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();

    expect(find.text('HOME'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(onboardingSeenPref), isTrue);
  });

  testWidgets('returning users go straight to the app', (tester) async {
    SharedPreferences.setMockInitialValues({onboardingSeenPref: true});
    await tester.pumpWidget(_host(const OnboardingGate(child: Text('HOME'))));
    await tester.pumpAndSettle();

    expect(find.text('HOME'), findsOneWidget);
    expect(find.text('跳过'), findsNothing);
  });

  testWidgets('tour walks through all slides and finishes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var finished = false;

    await tester.pumpWidget(
      _host(OnboardingPage(onDone: () => finished = true)),
    );
    await tester.pumpAndSettle();

    expect(find.text('本地优先'), findsOneWidget);
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('聚合播放'), findsOneWidget);
    expect(find.text('上一步'), findsOneWidget);

    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('随手可用'), findsOneWidget);
    expect(find.text('开始使用'), findsOneWidget);

    await tester.tap(find.text('上一步'));
    await tester.pumpAndSettle();
    expect(find.text('聚合播放'), findsOneWidget);
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始使用'));
    await tester.pumpAndSettle();
    expect(finished, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tour deck fits desktop and dark theme', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _host(const OnboardingPage(onDone: _noop), theme: AppTheme.dark()),
    );
    await tester.pumpAndSettle();

    expect(find.text('音乐留在自己的设备里'), findsOneWidget);
    expect(find.text('本地曲库'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

void _noop() {}
