import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/ui/widgets/swipe_to_skip.dart';

void main() {
  testWidgets('a left swipe skips to the next track', (tester) async {
    var next = 0;
    var previous = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SwipeToSkip(
          onNext: () => next++,
          onPrevious: () => previous++,
          child: const SizedBox(width: 300, height: 80),
        ),
      ),
    );

    await tester.drag(
      find.byType(SwipeToSkip),
      const Offset(-120, 0),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    expect(next, 1);
    expect(previous, 0);
  });

  testWidgets('a right swipe returns to the previous track', (tester) async {
    var next = 0;
    var previous = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SwipeToSkip(
          onNext: () => next++,
          onPrevious: () => previous++,
          child: const SizedBox(width: 300, height: 80),
        ),
      ),
    );

    await tester.drag(
      find.byType(SwipeToSkip),
      const Offset(120, 0),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    expect(next, 0);
    expect(previous, 1);
  });

  testWidgets('a small drag does not change the track', (tester) async {
    var next = 0;
    var previous = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SwipeToSkip(
          onNext: () => next++,
          onPrevious: () => previous++,
          child: const SizedBox(width: 300, height: 80),
        ),
      ),
    );

    await tester.drag(
      find.byType(SwipeToSkip),
      const Offset(-20, 0),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();

    expect(next, 0);
    expect(previous, 0);
  });
}
