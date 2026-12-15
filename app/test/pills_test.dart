import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/ui/widgets/pills.dart';

void main() {
  testWidgets('pill wrap wraps long category lists without overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Align(
              alignment: Alignment.topLeft,
              child: PillWrap(
                items: [
                  for (var i = 0; i < 60; i++) PillItem('k$i', '华语类别$i'),
                ],
                selected: 'k0',
                onSelect: (_) {},
                trailing: const Text('更多 60 个'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    final chip = tester.getRect(find.text('华语类别0'));
    expect(chip.left, lessThan(1400));
  });
}