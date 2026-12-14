import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/player_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PlayerController build() {
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    return player;
  }

  testWidgets('restores the saved volume on startup', (tester) async {
    SharedPreferences.setMockInitialValues({'player.volume_v1': 0.25});
    final player = build();

    await player.restoreSnapshot();
    expect(player.volume, closeTo(0.25, 0.0001));
  });

  testWidgets('remembers the last audible volume, not the mute', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final player = build();
    final prefs = await SharedPreferences.getInstance();

    // The engine call is fire-and-forget in tests (no audio backend), so the
    // slider value lands synchronously and only the write is debounced.
    unawaited(player.setVolume(0.3));
    await tester.pump(const Duration(milliseconds: 600));
    expect(prefs.getDouble('player.volume_v1'), closeTo(0.3, 0.0001));

    // Muting keeps the stored level so the next launch is not silent.
    unawaited(player.setVolume(0));
    await tester.pump(const Duration(milliseconds: 600));
    expect(prefs.getDouble('player.volume_v1'), closeTo(0.3, 0.0001));
  });
}
