import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/phone_dock.dart';

const _destinations = [
  PhoneDockDestination(
    icon: Icons.leaderboard_outlined,
    selectedIcon: Icons.leaderboard_rounded,
    label: '榜单',
  ),
  PhoneDockDestination(
    icon: Icons.queue_music_outlined,
    selectedIcon: Icons.queue_music_rounded,
    label: '歌单',
  ),
  PhoneDockDestination(
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music_rounded,
    label: '我的',
  ),
  PhoneDockDestination(
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings_rounded,
    label: '设置',
  ),
  PhoneDockDestination(
    icon: Icons.build_circle_outlined,
    selectedIcon: Icons.build_circle_rounded,
    label: '工具',
  ),
];

void main() {
  testWidgets('phone dock renders every destination and reports taps', (
    tester,
  ) async {
    var selected = -1;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          bottomNavigationBar: PhoneDock(
            selected: 0,
            onSelected: (index) => selected = index,
            destinations: _destinations,
          ),
        ),
      ),
    );

    for (final destination in _destinations) {
      expect(find.text(destination.label), findsOneWidget);
    }
    // The selected destination shows its filled icon.
    expect(find.byIcon(Icons.leaderboard_rounded), findsOneWidget);
    expect(find.byIcon(Icons.leaderboard_outlined), findsNothing);

    await tester.tap(find.text('工具'));
    await tester.pumpAndSettle();
    expect(selected, 4);

    await tester.tap(find.text('歌单'));
    await tester.pumpAndSettle();
    expect(selected, 1);
  });

  testWidgets('phone dock renders in dark theme', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          bottomNavigationBar: PhoneDock(
            selected: 4,
            onSelected: (_) {},
            destinations: _destinations,
          ),
        ),
      ),
    );

    expect(find.text('工具'), findsOneWidget);
    expect(find.byIcon(Icons.build_circle_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
