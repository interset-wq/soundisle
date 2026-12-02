import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/platform_actions.dart';

void main() {
  test('openDirectory rejects an empty path', () async {
    expect(await openDirectory(''), isFalse);
    expect(await openDirectory('   '), isFalse);
  });

  test('desktop platforms can open directories', () {
    expect(canOpenDirectories, isTrue);
  });
}
