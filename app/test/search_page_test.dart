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
import 'package:soundisle/ui/pages/search_page.dart';
import 'package:soundisle/ui/theme.dart';

Map<String, dynamic> _song(
  String id,
  String name, {
  String artist = '周杰伦',
  String source = 'netease',
  Map<String, String>? extra,
  bool isInvalid = false,
  bool isPreview = false,
}) => {
  'id': id,
  'name': name,
  'artist': artist,
  'album': '',
  'album_id': '',
  'duration': 200,
  'size': 1000,
  'bitrate': 320,
  'source': source,
  'url': '',
  'ext': 'mp3',
  'cover': '',
  'link': '',
  'extra': {...?extra, if (isPreview) 'preview_only': 'true'},
  if (isInvalid) 'is_invalid': true,
};

Map<String, dynamic> _searchResponse() => {
  'query': '晴天',
  'type': 'song',
  'groups': [
    {
      'source': 'netease',
      'name': '网易云音乐',
      'tookMs': 31,
      'songs': [_song('n1', '晴天'), _song('n2', '稻香', isInvalid: true)],
    },
    {
      'source': 'bilibili',
      'name': '哔哩哔哩',
      'tookMs': 55,
      'songs': [
        _song(
          'BV1|1',
          '<em class="keyword">七里香</em>',
          artist: '某个UP主',
          source: 'bilibili',
          extra: {
            'needs_metadata': 'true',
            'display_name': '七里香',
            'display_artist': '某个UP主',
            'raw_title': '七里香',
          },
        ),
      ],
    },
    {
      'source': 'kugou',
      'name': '酷狗音乐',
      'tookMs': 88,
      'error': 'timeout',
      'songs': [],
    },
  ],
  'results': [
    _song('n1', '晴天', extra: {'preview': 'false'}),
    _song('n2', '稻香', isInvalid: true, extra: {'preview': 'false'}),
  ],
  'total': 3,
  'tookMs': 90,
};

Widget _host(AppState app, PlayerController player, {ThemeData? theme}) {
  return MultiProvider(
    providers: [
      Provider<ApiClient>.value(value: app.api),
      ChangeNotifierProvider.value(value: app),
      ChangeNotifierProvider.value(value: player),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: const Scaffold(body: SearchPage(initialQuery: '晴天')),
    ),
  );
}

Future<void> _pumpLoaded(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'search page shows raw counts, partial source errors and both ranking views',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1400, 950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/hot') {
          return http.Response(
            jsonEncode({'songs': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/search') {
          return http.Response(
            jsonEncode(_searchResponse()),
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

      await tester.pumpWidget(_host(app, player, theme: AppTheme.light()));
      await _pumpLoaded(tester);

      expect(find.text('搜索音乐'), findsOneWidget);
      expect(
        find.textContaining('共 3 首原始结果 · 命中 2 个平台 · 1 个源失败'),
        findsOneWidget,
      );
      expect(find.textContaining('部分音源未返回完整结果：酷狗音乐：timeout'), findsOneWidget);
      expect(find.text('2 首'), findsOneWidget);
      expect(find.text('1 首'), findsOneWidget);
      expect(find.text('0 首'), findsOneWidget);
      // Aggregate view uses the additive cleaned Bilibili display name.
      expect(find.text('七里香'), findsOneWidget);
      expect(find.textContaining('<em'), findsNothing);

      await tester.tap(find.text('按来源'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('2 首原始结果'), findsOneWidget);
      expect(find.text('1 首原始结果'), findsOneWidget);
      expect(find.textContaining('酷狗音乐：timeout'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('search page renders in light and dark at phone and desktop', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/hot') {
        return http.Response(
          jsonEncode({
            'songs': [_song('hot1', '热歌一首')],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/api/v1/search') {
        return http.Response(
          jsonEncode(_searchResponse()),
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
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      for (final size in [const Size(400, 860), const Size(1400, 900)]) {
        tester.view.physicalSize = size;
        final app = AppState(api);
        final player = PlayerController(api);
        await tester.pumpWidget(_host(app, player, theme: theme));
        await _pumpLoaded(tester);
        expect(find.textContaining('共 3 首原始结果'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: '$theme $size');
        player.dispose();
      }
    }
  });

  testWidgets('search page shows loading, empty and error states', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var searchCalls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/hot') {
        return http.Response(
          jsonEncode({'songs': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/api/v1/search') {
        searchCalls++;
        if (searchCalls == 1) {
          return http.Response(
            jsonEncode({
              'query': '晴天',
              'type': 'song',
              'groups': [
                {'source': 'netease', 'name': '网易云音乐', 'songs': []},
              ],
              'total': 0,
              'tookMs': 10,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({'error': 'core offline'}),
          502,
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
    await tester.pumpWidget(_host(app, player));
    await _pumpLoaded(tester);
    expect(find.textContaining('没有找到「晴天」'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '稻香');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpLoaded(tester);
    expect(find.text('搜索失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
