import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/player_controller.dart';

void main() {
  // just_audio touches a method channel in its constructor.
  TestWidgetsFlutterBinding.ensureInitialized();

  // The engine is idle in a test host, so every position is 0 — which is enough
  // to pin the rules: B needs A, B must be later than A, clearing resets both.
  late PlayerController player;

  setUp(() {
    player = PlayerController(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
  });

  tearDown(() {
    player.dispose();
  });

  test('marking A alone does not start looping', () {
    expect(player.abStart, isNull);
    player.markAbStart();
    expect(player.abStart, isNotNull);
    expect(player.abEnd, isNull);
    expect(player.abActive, isFalse);
  });

  test('B is rejected until A exists', () {
    player.markAbEnd();
    expect(player.abEnd, isNull);
  });

  test('B at the same position as A is ignored', () {
    player.markAbStart();
    player.markAbEnd();
    expect(player.abEnd, isNull);
    expect(player.abActive, isFalse);
  });

  test('clearAbRepeat resets both marks', () {
    player.markAbStart();
    player.clearAbRepeat();
    expect(player.abStart, isNull);
    expect(player.abEnd, isNull);
    expect(player.abActive, isFalse);
  });
}