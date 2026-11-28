import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/ui/widgets/swipe_to_skip.dart';

void main() {
  // Regression guard: wrapping the whole player page in SwipeToSkip once made
  // the horizontal drag recognizer win over taps, so the transport controls
  // stopped responding. Taps inside the gesture area must still go through.
  testWidgets('taps reach buttons inside SwipeToSkip', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SwipeToSkip(
          onNext: () {},
          onPrevious: () {},
          child: SingleChildScrollView(
            child: Column(
              children: [
                const SizedBox(height: 300),
                ElevatedButton(
                  onPressed: () => taps++,
                  child: const Text('tap me'),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('tap me'));
    await tester.pump();
    expect(taps, 1);
  });
}
