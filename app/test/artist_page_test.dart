import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/artist_page.dart';
import 'package:soundisle/ui/pages/history_page.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/song_tile.dart';

Map<String, dynamic> _song(
  String id,
  String name, {
  String artist = '周杰伦',
  String album = '叶惠美',
  String source = 'netease',
}) => {
  'id': id,
  'name': name,
  'artist': artist,
  'album': album,
  'album_id': '',
  'duration': 240,
  'source': source,
  'cover': '',
  'link': '',
};

Map<String, dynamic> _album(
  String id,
  String name, {
  String creator = '周杰伦',
  String source = 'netease',
}) => {
  'id': id,
  'name': name,
  'cover': '',
  'track_count': 10,
  'play_count': 1000,
  'creator': creator,
  'description': '',
  'source': source,
};

Map<String, dynamic> _searchPayload(String type, {bool includeData = true}) {
  if (type == 'song') {
    return {
      'query': '周杰伦',
      'type': 'song',
      'groups': [
        {
          'source': 'netease',
          'name': '网易云音乐',
          'songs': includeData
              ? [
                  _song('n1', '晴天'),
                  _song('n1', '晴天'),
                  _song('x1', '演员', artist: '薛之谦', album: '意外'),
                  _song('n2', '稻香'),
                ]
              : [],
        },
        {
          'source': 'qq',
          'name': 'QQ 音乐',
          'songs': includeData
              ? [
                  _song(
                    'q1',
                    '千里之外',
                    artist: '周杰伦 / 费玉清',
                    album: '依然范特西',
                    source: 'qq',
                  ),
                ]
              : [],
        },
      ],
      'total': 4,
      'tookMs': 12,
    };
  }
  return {
    'query': '周杰伦',
    'type': 'album',
    'groups': [
      {
        'source': 'netease',
        'name': '网易云音乐',
        'playlists': includeData
            ? [
                _album('a1', '叶惠美'),
                _album('a2', '七里香'),
                _album('a3', '别人的专辑', creator: '其他歌手'),
              ]
            : [],
      },
    ],
    'total': 3,
    'tookMs': 14,
  };
}

ApiClient _mockApi(
  List<http.Request> requests, {
  bool Function(String type)? fail,
  bool includeData = true,
  bool sourceError = false,
}) {
  final client = MockClient((request) async {
    requests.add(request);
    if (request.url.path == '/api/v1/search') {
      final type = request.url.queryParameters['type'] ?? 'song';
      if (fail?.call(type) == true) {
        return http.Response(
          jsonEncode({'error': '$type search unavailable'}),
          500,
          headers: {'content-type': 'application/json'},
        );
      }
      final body = _searchPayload(type, includeData: includeData);
      if (sourceError && type == 'song') {
        (body['groups'] as List).add({
          'source': 'kugou',
          'name': '酷狗音乐',
          'error': 'timeout',
          'songs': [],
        });
      }
      return http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (request.url.path == '/api/v1/history') {
      return http.Response(
        jsonEncode({
          'history': [
            {
              'id': 1,
              'playedAt': DateTime.now().toUtc().toIso8601String(),
              'song': _song('other', '夜曲', artist: '其他歌手'),
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (request.url.path == '/api/v1/stats') {
      return http.Response(
        jsonEncode({
          'totalPlays': 12,
          'uniqueSongs': 3,
          'totalListenedSeconds': 1200.0,
          'todayPlays': 1,
          'weekPlays': 4,
          'activeDays': 2,
          'completedPlays': 1,
          'skippedPlays': 0,
          'completionRate': 1.0,
          'top': [],
          'topArtists': [
            {
              'name': '周杰伦',
              'playCount': 8,
              'uniqueSongs': 3,
              'listenedSeconds': 900.0,
            },
          ],
          'topAlbums': [],
          'topSources': [],
          'daily': [],
          'hourly': [],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    return http.Response('{}', 404);
  });
  return ApiClient(
    baseUrl: 'http://127.0.0.1:1',
    token: 'test',
    client: client,
  );
}

AppState _configuredApp(ApiClient api) {
  final app = AppState(api);
  app.sources = const [
    SourceInfo(
      id: 'netease',
      name: '网易云音乐',
      detailed: SourceCapabilities(searchSong: true, searchAlbum: true),
    ),
    SourceInfo(
      id: 'qq',
      name: 'QQ 音乐',
      detailed: SourceCapabilities(searchSong: true, searchAlbum: true),
    ),
    SourceInfo(
      id: 'kugou',
      name: '酷狗音乐',
      detailed: SourceCapabilities(searchSong: true, searchAlbum: false),
    ),
  ];
  app.settings = const AppSettings(enabledSources: ['netease', 'kugou', 'qq']);
  return app;
}

Future<void> _pump(
  WidgetTester tester, {
  required ApiClient api,
  required ThemeData theme,
  Size size = const Size(390, 844),
  Widget? home,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = _configuredApp(api);
  final player = PlayerController(api);
  addTearDown(player.dispose);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<PlayerController>.value(value: player),
      ],
      child: MaterialApp(
        theme: theme,
        home: home ?? const ArtistPage(name: '周杰伦'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('artistSongsFrom filters by artist, keeps order and dedupes by key', () {
    final response = SearchResponse.fromJson(_searchPayload('song'));
    final songs = artistSongsFrom(response, '周杰伦');
    expect(songs.map((song) => song.name), ['晴天', '稻香', '千里之外']);
    expect(songs.map((song) => song.key), [
      'netease:n1',
      'netease:n2',
      'qq:q1',
    ]);
  });

  test('sparse artist fields fall back to the returned rows', () {
    final response = SearchResponse.fromJson({
      'query': '周杰伦',
      'type': 'song',
      'groups': [
        {
          'source': 'netease',
          'songs': [
            _song('a', '晴天', artist: ''),
            _song('a', '晴天', artist: ''),
            _song('b', '稻香', artist: ''),
          ],
        },
      ],
    });
    final songs = artistSongsFrom(response, '周杰伦');
    expect(songs.map((song) => song.id), ['a', 'b']);

    final albums = artistAlbumsFrom(
      SearchResponse.fromJson({
        'type': 'album',
        'groups': [
          {
            'source': 'netease',
            'playlists': [
              _album('a1', '叶惠美', creator: ''),
              _album('a2', '七里香', creator: ''),
            ],
          },
        ],
      }),
      '周杰伦',
    );
    expect(albums.map((album) => album.name), ['叶惠美', '七里香']);
  });

  test('album derivation matches creator and dedupes by playlist key', () {
    final albums = artistAlbumsFrom(
      SearchResponse.fromJson(_searchPayload('album')),
      '周杰伦',
    );
    expect(albums.map((album) => album.name), ['叶惠美', '七里香']);
    expect(artistFieldMatches('周杰伦 / 费玉清', '周杰伦'), isTrue);
  });

  for (final theme in [AppTheme.light(), AppTheme.dark()]) {
    testWidgets(
      'artist page shows top songs and albums on a phone (${theme.brightness.name})',
      (tester) async {
        final requests = <http.Request>[];
        final api = _mockApi(requests);
        await _pump(tester, api: api, theme: theme);

        final songRequest = requests.singleWhere(
          (r) =>
              r.url.path == '/api/v1/search' &&
              r.url.queryParameters['type'] == 'song',
        );
        final albumRequest = requests.singleWhere(
          (r) =>
              r.url.path == '/api/v1/search' &&
              r.url.queryParameters['type'] == 'album',
        );
        expect(songRequest.url.queryParameters['q'], '周杰伦');
        // Only enabled sources supporting the type are queried; kugou has no
        // album search in this registry.
        expect(songRequest.url.queryParameters['sources'], 'netease,kugou,qq');
        expect(albumRequest.url.queryParameters['sources'], 'netease,qq');

        expect(find.text('周杰伦'), findsWidgets);
        expect(find.text('播放全部'), findsOneWidget);
        expect(find.text('随机播放'), findsOneWidget);
        expect(find.text('热门歌曲'), findsOneWidget);
        expect(find.text('3 首'), findsOneWidget);
        expect(find.text('晴天'), findsOneWidget);
        expect(find.text('演员'), findsNothing);
        expect(tester.takeException(), isNull);

        await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
        await tester.pumpAndSettle();
        expect(find.text('专辑'), findsOneWidget);
        expect(find.text('2 张'), findsOneWidget);
        expect(find.text('叶惠美'), findsOneWidget);
        expect(find.text('别人的专辑'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('artist page uses a desktop layout and album opens detail', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _mockApi(requests);
    await _pump(
      tester,
      api: api,
      theme: AppTheme.light(),
      size: const Size(1400, 950),
    );
    expect(find.text('歌手'), findsOneWidget);
    expect(find.text('热门歌曲'), findsOneWidget);
    expect(find.text('专辑'), findsOneWidget);
    expect(find.text('七里香'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('七里香'));
    await tester.pumpAndSettle();
    expect(requests.any((r) => r.url.path == '/api/v1/album'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty artist search shows the empty state and reloads', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _mockApi(requests, includeData: false);
    await _pump(tester, api: api, theme: AppTheme.dark());
    expect(find.text('没有找到相关歌曲'), findsOneWidget);
    expect(find.textContaining('当前启用的音源没有返回「周杰伦」'), findsOneWidget);
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(requests.where((r) => r.url.path == '/api/v1/search').length, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial failures keep working data and retry fills the rest', (
    tester,
  ) async {
    final requests = <http.Request>[];
    var failAlbums = true;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/api/v1/search') {
        final type = request.url.queryParameters['type'] ?? 'song';
        if (type == 'album' && failAlbums) {
          return http.Response(
            jsonEncode({'error': 'album search unavailable'}),
            500,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode(_searchPayload(type)),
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
    await _pump(tester, api: api, theme: AppTheme.light());
    expect(find.text('晴天'), findsOneWidget);
    expect(find.textContaining('专辑加载失败'), findsOneWidget);
    expect(find.textContaining('album search unavailable'), findsOneWidget);

    failAlbums = false;
    await tester.tap(find.widgetWithText(TextButton, '重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('专辑加载失败'), findsNothing);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(find.text('叶惠美'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed sources are reported while other sources render', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _mockApi(requests, sourceError: true);
    await _pump(tester, api: api, theme: AppTheme.dark());
    expect(find.textContaining('部分音源暂时失败'), findsOneWidget);
    expect(find.textContaining('酷狗音乐'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('both failing requests show a retryable full error', (
    tester,
  ) async {
    final requests = <http.Request>[];
    var fail = true;
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.path == '/api/v1/search') {
        if (fail) {
          return http.Response(
            jsonEncode({'error': 'network down'}),
            503,
            headers: {'content-type': 'application/json'},
          );
        }
        final type = request.url.queryParameters['type'] ?? 'song';
        return http.Response(
          jsonEncode(_searchPayload(type)),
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
    await _pump(tester, api: api, theme: AppTheme.light());
    expect(find.text('加载歌手页失败'), findsOneWidget);
    expect(find.textContaining('network down'), findsOneWidget);

    fail = false;
    await tester.tap(find.widgetWithText(FilledButton, '重试'));
    await tester.pumpAndSettle();
    expect(find.text('加载歌手页失败'), findsNothing);
    expect(find.text('晴天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('song action sheet opens the artist page', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final requests = <http.Request>[];
    final api = _mockApi(requests);
    final song = Song.fromJson(_song('n1', '晴天'));
    await _pump(
      tester,
      api: api,
      theme: AppTheme.light(),
      size: const Size(500, 1100),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: FilledButton(
              onPressed: () => showSongActions(context, song),
              child: const Text('打开歌曲菜单'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开歌曲菜单'));
    await tester.pumpAndSettle();
    expect(find.text('查看歌手'), findsOneWidget);
    await tester.tap(find.text('查看歌手'));
    await tester.pumpAndSettle();
    expect(find.text('热门歌曲'), findsOneWidget);
    expect(
      requests.any(
        (r) =>
            r.url.path == '/api/v1/search' &&
            r.url.queryParameters['q'] == '周杰伦',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('stats top artist row opens the artist page', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final requests = <http.Request>[];
    final api = _mockApi(requests);
    await _pump(
      tester,
      api: api,
      theme: AppTheme.light(),
      size: const Size(1200, 1000),
      home: const HistoryPage(initialTab: 1),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('常听歌手'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    final artist = find.text('周杰伦').last;
    await tester.ensureVisible(artist);
    await tester.pumpAndSettle();
    await tester.tap(artist);
    await tester.pumpAndSettle();
    expect(find.text('热门歌曲'), findsOneWidget);
    expect(
      requests.any(
        (r) =>
            r.url.path == '/api/v1/search' &&
            r.url.queryParameters['q'] == '周杰伦',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
