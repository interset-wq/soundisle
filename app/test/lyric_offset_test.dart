import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/player_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  PlayerController controller() => PlayerController(
    ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
  );

  test('lyric offset shifts positions and highlights earlier lines', () async {
    SharedPreferences.setMockInitialValues({});
    final player = controller();
    addTearDown(player.dispose);
    player.lyrics = const [
      LyricLine(Duration(seconds: 1), '第一句'),
      LyricLine(Duration(seconds: 3), '第二句'),
    ];

    await player.setLyricOffset(2);
    expect(
      player.applyLyricOffset(const Duration(seconds: 10)),
      const Duration(milliseconds: 12000),
    );
    expect(player.currentLyricIndex, 0);

    await player.setLyricOffset(-2);
    expect(player.currentLyricIndex, -1);
  });

  test('lyric offset is clamped and persisted', () async {
    SharedPreferences.setMockInitialValues({
      'lyrics.offset_ms': 1500,
    });
    final player = controller();
    addTearDown(player.dispose);

    await player.restoreSnapshot();
    expect(player.lyricOffset, 1.5);

    await player.setLyricOffset(20);
    expect(player.lyricOffset, 5.0);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('lyrics.offset_ms'), 5000);
  });
}
