import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/artist_page.dart';
import 'package:soundisle/ui/theme.dart';

Map<String, dynamic> artistFixture() => {
  'source': 'netease',
  'profile': {
    'id': '6452',
    'name': '周杰伦',
    'source': 'netease',
    'avatar': '',
    'alias': 'Jay Chou',
    'description': '华语流行歌手。',
    'songCount': 591,
    'albumCount': 49,
    'mvCount': 9,
    'fans': 1234,
    'link': '',
  },
  'songs': [
    {
      'id': '100',
      'name': '晴天',
      'artist': '周杰伦',
      'album': '叶惠美',
      'album_id': '200',
      'duration': 269,
      'source': 'netease',
      'cover': '',
      'ext': 'mp3',
      'bitrate': 320,
    },
    {
      'id': '101',
      'name': '千里之外',
      'artist': '周杰伦 / 费玉清',
      'album': '依然范特西',
      'duration': 260,
      'source': 'netease',
      'cover': '',
    },
  ],
  'albums': [
    {
      'id': '200',
      'name': '叶惠美',
      'source': 'netease',
      'cover': '',
      'artist': '周杰伦',
      'publishTime': '2003-07-31',
      'trackCount': 11,
    },
  ],
  'hasMoreAlbums': false,
  'derivedAlbums': false,
};

/// Pumps the artist page with a mocked core response on a fixed window size.
Future<void> pumpArtistPage(WidgetTester tester, Size size) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final client = MockClient((request) async {
    if (request.url.path == '/api/artist') {
      return http.Response(
        jsonEncode(artistFixture()),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response('{}', 404);
  });
  final api = ApiClient(
    baseUrl: 'http://127.0.0.1:1',
    token: 'test',
    client: client,
  );
  final app = AppState(api);
  final player = PlayerController(api);
  addTearDown(player.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider.value(value: app),
        ChangeNotifierProvider.value(value: player),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: const ArtistPage(source: 'netease', name: '周杰伦'),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('artist page paints the hero, hot songs and album tab', (
    tester,
  ) async {
    await pumpArtistPage(tester, const Size(420, 900));

    expect(find.text('周杰伦'), findsWidgets);
    expect(find.text('播放热门'), findsOneWidget);
    expect(find.text('热门歌曲'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('千里之外'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    expect(find.text('共 49 张专辑'), findsOneWidget);
    expect(find.text('叶惠美'), findsWidgets);
    expect(find.textContaining('2003'), findsWidgets);

    await tester.tap(find.text('简介'));
    await tester.pumpAndSettle();
    expect(find.text('华语流行歌手。'), findsOneWidget);
    expect(find.text('别名：Jay Chou'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('artist page keeps its desktop layout without overflow', (
    tester,
  ) async {
    await pumpArtistPage(tester, const Size(1400, 900));

    expect(find.text('播放热门'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    expect(find.text('叶惠美'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('简介'));
    await tester.pumpAndSettle();
    expect(find.text('华语流行歌手。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
