import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/ui/responsive.dart';

void main() {
  testWidgets('song row extent grows with the text scale', (tester) async {
    Future<double> extentAt(double scale) async {
      late double extent;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Builder(
              builder: (context) {
                extent = songRowExtent(context);
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      return extent;
    }

    expect(await extentAt(1.0), kSongRowExtent);
    final large = await extentAt(1.3);
    expect(large, greaterThan(kSongRowExtent));
    // The row never grows without bound; extreme accessibility scales clamp.
    expect(await extentAt(3.0), lessThanOrEqualTo(110));
  });
}
