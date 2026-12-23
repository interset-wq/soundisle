import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/core/word_lyric.dart';
import 'package:soundisle/ui/pages/lyrics_page.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/island_artwork.dart';
import 'package:soundisle/ui/widgets/lyric_word_text.dart';
import 'package:soundisle/ui/widgets/player_lyric_preview.dart';

void main() {
  test('island contour stays inside its frame and changes when paused', () {
    final blob = islandArtworkPath(
      const Size.square(300),
      angle: 0.8,
      morph: 1,
      seed: 'soundisle',
    );
    final tile = islandArtworkPath(
      const Size.square(300),
      angle: 0.8,
      morph: 0,
      seed: 'soundisle',
    );
    final blobBounds = blob.getBounds();
    final tileBounds = tile.getBounds();
    expect(blobBounds.left, greaterThanOrEqualTo(0));
    expect(blobBounds.top, greaterThanOrEqualTo(0));
    expect(blobBounds.right, lessThanOrEqualTo(300));
    expect(blobBounds.bottom, lessThanOrEqualTo(300));
    expect(blobBounds.width, greaterThan(tileBounds.width));
  });

  testWidgets('island artwork respects reduced motion while playing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(
            body: Center(
              child: IslandArtwork(
                url: '',
                size: 180,
                seed: 'song-key',
                playing: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(
            body: Center(
              child: IslandArtwork(
                url: '',
                size: 180,
                seed: 'song-key',
                playing: false,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);
  });

  testWidgets('lyric preview shows current and next line and opens lyrics', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final player = PlayerController(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    addTearDown(player.dispose);
    player.lyrics = const [
      LyricLine(Duration.zero, '第一句歌词'),
      LyricLine(Duration(seconds: 4), '下一句歌词'),
    ];
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: PlayerLyricPreview(player: player, onTap: () => opened++),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('第一句歌词'), findsOneWidget);
    expect(find.text('下一句歌词'), findsOneWidget);
    await tester.tap(find.text('第一句歌词'));
    await tester.pump();
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('word lyric text fills progressively instead of jumping', (
    tester,
  ) async {
    const dim = Color(0xFF888888);
    const active = Color(0xFF2255FF);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LyricWordText(
            line: WordLyricLine(
              time: Duration(seconds: 1),
              text: 'AB',
              words: [
                WordToken('A', Duration(seconds: 1)),
                WordToken('B', Duration(milliseconds: 1200)),
              ],
            ),
            position: Duration(milliseconds: 1600),
            style: TextStyle(fontSize: 20),
            dimColor: dim,
            activeColor: active,
          ),
        ),
      ),
    );
    final rich = tester.widget<RichText>(find.byType(RichText));
    final root = (rich.text as TextSpan).children!.cast<TextSpan>();
    final spans = root.first.children == null
        ? root
        : root.first.children!.cast<TextSpan>();
    expect(spans[0].style!.color, active);
    final middle = spans[1].style!.color!;
    expect(middle, isNot(dim));
    expect(middle, isNot(active));
    expect(tester.takeException(), isNull);
  });

  testWidgets('lyrics page shows cover identity, lyrics and glass transport', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final player = PlayerController(app.api);
    addTearDown(player.dispose);
    const song = Song(
      id: '1',
      name: '测试歌曲',
      artist: '歌手',
      source: 'netease',
      duration: 200,
    );
    player.current = song;
    player.queue = [song];
    player.index = 0;
    player.lyrics = const [
      LyricLine(Duration.zero, '第一句歌词'),
      LyricLine(Duration(seconds: 4), '第二句歌词'),
    ];
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<ApiClient>.value(value: app.api),
            ChangeNotifierProvider<AppState>.value(value: app),
            ChangeNotifierProvider<PlayerController>.value(value: player),
          ],
          child: MaterialApp(theme: theme, home: const LyricsPage()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(find.text('测试歌曲'), findsOneWidget);
      expect(find.text('第一句歌词'), findsOneWidget);
      expect(find.text('第二句歌词'), findsOneWidget);
      expect(find.byIcon(Icons.skip_previous_rounded), findsOneWidget);
      expect(find.byIcon(Icons.skip_next_rounded), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
