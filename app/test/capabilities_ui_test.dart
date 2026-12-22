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
import 'package:soundisle/ui/pages/home_page.dart';
import 'package:soundisle/ui/pages/playlists_page.dart';
import 'package:soundisle/ui/pages/search_page.dart';
import 'package:soundisle/ui/pages/settings/accounts_section.dart';
import 'package:soundisle/ui/pages/settings/sources_section.dart';
import 'package:soundisle/ui/pages/toplists_page.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/song_tile.dart';

SourceInfo src(
  String id, {
  String? name,
  bool song = false,
  bool? playlistSearch,
  bool? albumSearch,
  bool playlist = false,
  bool album = false,
  bool parse = false,
  bool charts = false,
  bool hot = false,
  bool categories = false,
  bool recommend = false,
  bool userPlaylists = false,
  bool qr = false,
  List<String> qrTypes = const ['qr'],
  bool cookie = false,
  bool previewOnly = false,
  bool needsConfig = false,
  String hint = '',
  List<String> caveats = const [],
}) {
  final caps = SourceCapabilities(
    searchSong: song,
    searchPlaylist: playlistSearch ?? song,
    searchAlbum: albumSearch ?? song,
    playlist: playlist,
    album: album,
    parseLink: parse,
    topLists: charts,
    topListSongs: charts,
    hotSongs: hot,
    categories: categories,
    categoryPlaylists: categories,
    recommend: recommend,
    userPlaylists: userPlaylists,
    qrLogin: qr,
    lyrics: song,
    qualityTiers: song,
    login: qr || cookie || previewOnly,
  );
  return SourceInfo(
    id: id,
    name: name ?? id,
    search: song,
    playlist: playlist,
    album: album,
    topList: charts,
    category: categories,
    recommend: recommend,
    userPlaylist: userPlaylists,
    qrLogin: qr,
    detailed: caps,
    qrLoginTypes: qr ? qrTypes : const [],
    cookieLogin: cookie,
    previewOnly: previewOnly,
    needsConfig: needsConfig,
    credentialHint: hint,
    caveats: caveats,
    qualitySummary: previewOnly ? 'preview_only' : 'selectable_tiers',
  );
}

Widget host(
  AppState app,
  PlayerController player,
  Widget child, {
  ThemeData? theme,
}) {
  return MultiProvider(
    providers: [
      Provider<ApiClient>.value(value: app.api),
      ChangeNotifierProvider<AppState>.value(value: app),
      ChangeNotifierProvider<PlayerController>.value(value: player),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: Scaffold(body: child),
    ),
  );
}

http.Response _ok(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('SourceInfo exposes detailed capability predicates and skip fields', () {
    final info = SourceInfo.fromJson({
      'id': 'bilibili',
      'name': '哔哩哔哩',
      'search': true,
      'playlist': true,
      'album': false,
      'topList': false,
      'category': false,
      'recommend': false,
      'userPlaylist': false,
      'qrLogin': true,
      'searchSong': true,
      'searchPlaylist': true,
      'searchAlbum': false,
      'topLists': false,
      'topListSongs': false,
      'hotSongs': false,
      'categories': false,
      'categoryPlaylists': false,
      'parseLink': true,
      'lyrics': true,
      'qualityTiers': true,
      'cookieLogin': true,
      'qrLoginTypes': ['qr'],
      'caveats': ['meta requirement'],
      'qualitySummary': 'selectable_tiers',
    });
    expect(info.searchSong, isTrue);
    expect(info.searchPlaylist, isTrue);
    expect(info.searchAlbum, isFalse);
    expect(info.supports('parse_link'), isTrue);
    expect(info.supports('search_album'), isFalse);
    expect(info.supports('hot_songs'), isFalse);
    expect(info.loginSupported, isTrue);
    expect(info.qrLoginTypes, ['qr']);
    expect(info.caveats, ['meta requirement']);
    expect(info.capabilitySummary, contains('搜索'));

    final legacy = SourceInfo.fromJson({
      'id': 'legacy',
      'name': 'Legacy',
      'search': true,
      'topList': true,
    });
    expect(legacy.searchSong, isTrue);
    expect(legacy.topLists, isTrue);
    expect(legacy.topListSongs, isTrue);
    expect(legacy.hotSongs, isFalse);

    final result = SourceResult.fromJson({
      'source': '5sing',
      'name': '5sing',
      'skipped': true,
      'skipReason': '不支持专辑搜索',
    });
    expect(result.skipped, isTrue);
    expect(result.skipReason, '不支持专辑搜索');
  });

  testWidgets('home hides unsupported sources and issues no chart request', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(400, 860));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return _ok({'groups': <Object>[]});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src('qianqian', name: '千千音乐', song: true, categories: true),
      src('jamendo', name: 'Jamendo', song: true),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(
      host(app, player, HomePage(onOpenSearch: () {}, onOpenLibrary: () {})),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('当前没有支持榜单或热门的音源'), findsOneWidget);
    expect(find.text('千千音乐'), findsNothing);
    expect(find.text('Jamendo'), findsNothing);
    expect(
      requests.where(
        (u) => u.path == '/api/v1/toplists' || u.path == '/api/v1/hot',
      ),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('home source chips come only from chart/hot capable sources', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(1400, 900));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      if (request.url.path == '/api/v1/toplists') {
        return _ok({
          'groups': [
            {
              'source': 'netease',
              'name': '网易云音乐',
              'lists': [
                {'id': 'top1', 'name': '热歌榜', 'source': 'netease'},
              ],
            },
          ],
        });
      }
      if (request.url.path == '/api/v1/toplist') {
        return _ok({
          'songs': [
            {'id': 's1', 'name': '晴天', 'artist': '周杰伦', 'source': 'netease'},
          ],
        });
      }
      if (request.url.path == '/api/v1/hot') {
        return _ok({
          'songs': [
            {'id': 'h1', 'name': '稻香', 'artist': '周杰伦', 'source': 'netease'},
          ],
        });
      }
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src('netease', name: '网易云音乐', song: true, charts: true, hot: true),
      src('qianqian', name: '千千音乐', song: true, categories: true),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(
      host(app, player, HomePage(onOpenSearch: () {}, onOpenLibrary: () {})),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('网易云音乐'), findsOneWidget);
    expect(find.text('千千音乐'), findsNothing);
    final topRequests = requests.where((u) => u.path == '/api/v1/toplists');
    for (final uri in topRequests) {
      expect(uri.queryParameters['sources'], 'netease');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('toplists hides unsupported sources and skips request', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(1400, 900));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      if (request.url.path == '/api/v1/toplists') {
        return _ok({
          'groups': [
            {'source': 'qianqian', 'name': '千千音乐', 'lists': <Object>[]},
            {
              'source': 'netease',
              'name': '网易云音乐',
              'lists': [
                {'id': 'top1', 'name': '热歌榜', 'source': 'netease'},
              ],
            },
          ],
        });
      }
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src('qianqian', name: '千千音乐', song: true, categories: true),
      src('netease', name: '网易云音乐', song: true, charts: true),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(host(app, player, const TopListsPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('热歌榜'), findsOneWidget);
    expect(find.text('千千音乐'), findsNothing);
    for (final uri in requests.where((u) => u.path == '/api/v1/toplists')) {
      expect(uri.queryParameters['sources'], 'netease');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('toplists shows explained empty state with no chart sources', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(400, 860));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src('fivesing', name: '5sing', song: true),
      src('jamendo', name: 'Jamendo', song: true),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(host(app, player, const TopListsPage()));
    await tester.pump();
    await tester.pump();

    expect(find.text('当前没有支持榜单的音源'), findsOneWidget);
    expect(find.text('去音源设置'), findsOneWidget);
    expect(requests.where((u) => u.path == '/api/v1/toplists'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlists switches to category-only source and never calls '
      'unsupported features', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(1400, 900));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      if (request.url.path == '/api/v1/categories') {
        return _ok({
          'groups': [
            {
              'source': 'qianqian',
              'name': '千千音乐',
              'categories': [
                {'id': 'c1', 'name': '全部', 'source': 'qianqian'},
              ],
            },
          ],
        });
      }
      if (request.url.path == '/api/v1/category') {
        return _ok({'playlists': <Object>[]});
      }
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src(
        'qianqian',
        name: '千千音乐',
        song: true,
        categories: true,
        recommend: false,
      ),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(host(app, player, const PlaylistsPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('千千音乐'), findsWidgets);
    expect(find.byType(SegmentedButton<dynamic>), findsNothing);
    expect(requests.where((u) => u.path == '/api/v1/recommend'), isEmpty);
    expect(requests.where((u) => u.path == '/api/v1/user_playlists'), isEmpty);
    expect(requests.where((u) => u.path == '/api/v1/categories'), isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlists shows explained empty state when no online playlists '
      'are supported', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(400, 860));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [src('jamendo', name: 'Jamendo', song: true)];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(host(app, player, const PlaylistsPage()));
    await tester.pump();
    await tester.pump();

    expect(find.text('当前没有支持在线歌单的音源'), findsOneWidget);
    expect(find.text('去音源设置'), findsOneWidget);
    expect(requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlists per-mode chips only show capable sources', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(1400, 900));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      if (request.url.path == '/api/v1/recommend') {
        return _ok({
          'playlists': [
            {'id': 'pl_r', 'name': '推荐歌单', 'source': 'qq'},
          ],
        });
      }
      if (request.url.path == '/api/v1/categories') {
        return _ok({
          'groups': [
            {
              'source': 'kugou',
              'name': '酷狗音乐',
              'categories': [
                {'id': 'c1', 'name': '全部', 'source': 'kugou'},
              ],
            },
          ],
        });
      }
      if (request.url.path == '/api/v1/category') {
        return _ok({'playlists': <Object>[]});
      }
      if (request.url.path == '/api/v1/user_playlists') {
        return _ok({
          'playlists': [
            {'id': 'mine1', 'name': '我的收藏', 'source': 'qq'},
          ],
        });
      }
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src(
        'qq',
        name: 'QQ 音乐',
        song: true,
        recommend: true,
        userPlaylists: true,
      ),
      src('kugou', name: '酷狗音乐', song: true, categories: true),
      src('jamendo', name: 'Jamendo', song: true),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(host(app, player, const PlaylistsPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('QQ 音乐'), findsWidgets);
    expect(find.text('酷狗音乐'), findsNothing);
    expect(find.text('Jamendo'), findsNothing);
    expect(find.text('我的平台歌单'), findsOneWidget);
    expect(find.text('我的收藏'), findsOneWidget);

    await tester.tap(find.text('分类'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 900));

    expect(find.text('酷狗音乐'), findsWidgets);
    expect(find.text('QQ 音乐'), findsNothing);
    expect(find.text('Jamendo'), findsNothing);
    for (final uri in requests.where((u) => u.path == '/api/v1/categories')) {
      expect(uri.queryParameters['sources'], 'kugou');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('search typed filters exclude unsupported sources and show '
      'status panel', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(1400, 950));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      if (request.url.path == '/api/v1/sources/status') {
        return _ok({
          'sources': [
            {
              'source': 'apple',
              'name': 'Apple Music',
              'status': 'preview_only',
              'previewOnly': true,
              'needsConfig': true,
              'credentialHint': '需要 Apple Music 凭据/订阅；未配置时仅返回试听片段',
              'caveats': ['仅提供试听片段'],
              'capabilities': {'search_song': true, 'search_album': true},
            },
          ],
          'total': 1,
        });
      }
      if (request.url.path == '/api/v1/search') {
        return _ok({
          'query': '晴天',
          'type': request.url.queryParameters['type'] ?? 'song',
          'groups': [
            {'source': 'qq', 'name': 'QQ 音乐', 'songs': <Object>[]},
          ],
          'total': 0,
          'tookMs': 5,
        });
      }
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src('qq', name: 'QQ 音乐', song: true),
      src(
        'bilibili',
        name: '哔哩哔哩',
        song: true,
        playlistSearch: true,
        albumSearch: false,
        parse: true,
      ),
      src(
        'apple',
        name: 'Apple Music',
        song: true,
        albumSearch: true,
        previewOnly: true,
        needsConfig: true,
        cookie: true,
        hint: '需要 Apple Music 凭据/订阅；未配置时仅返回试听片段',
        caveats: ['仅提供试听片段'],
      ),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(host(app, player, const SearchPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('音源能力与状态'), findsOneWidget);
    expect(find.textContaining('仅试听'), findsWidgets);
    expect(find.textContaining('需要 Apple Music 凭据'), findsOneWidget);
    expect(
      requests.where((u) => u.path == '/api/v1/sources/status'),
      isNotEmpty,
    );
    expect(
      find.widgetWithText(ChoiceChip, '哔哩哔哩').hitTestable(),
      findsOneWidget,
    );

    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, '哔哩哔哩').hitTestable(), findsNothing);
    expect(
      find.widgetWithText(ChoiceChip, 'Apple Music').hitTestable(),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField), '晴天');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final search = requests.where((u) => u.path == '/api/v1/search').toList();
    expect(search, isNotEmpty);
    expect(search.last.queryParameters['type'], 'album');
    final sources = search.last.queryParameters['sources'] ?? '';
    expect(sources, contains('qq'));
    expect(sources, contains('apple'));
    expect(sources, isNot(contains('bilibili')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('search album tab with only song-only sources shows empty state '
      'and issues no search request', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(400, 860));
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src(
        'bilibili',
        name: '哔哩哔哩',
        song: true,
        playlistSearch: true,
        albumSearch: false,
      ),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(
      host(
        app,
        player,
        const SearchPage(initialQuery: '晴天', initialType: 'album'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('当前没有支持专辑搜索的音源'), findsOneWidget);
    expect(find.text('去音源设置'), findsOneWidget);
    expect(requests.where((u) => u.path == '/api/v1/search'), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings source and account sections expose capability truth', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(1400, 900));
    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/cookies') {
        return _ok({'cookies': <String, String>{}});
      }
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src(
        'qq',
        name: 'QQ 音乐',
        song: true,
        charts: true,
        qr: true,
        qrTypes: const ['qq', 'wx'],
        cookie: true,
      ),
      src(
        'bilibili',
        name: '哔哩哔哩',
        song: true,
        qr: true,
        cookie: true,
        caveats: const ['下载前必须确认元数据'],
      ),
      src('kuwo', name: '酷我音乐', song: true, charts: true, cookie: true),
      src('jamendo', name: 'Jamendo', song: true, caveats: const ['仅 CC 音乐']),
      src(
        'apple',
        name: 'Apple Music',
        song: true,
        previewOnly: true,
        needsConfig: true,
        cookie: true,
        hint: '需要 Apple Music 凭据/订阅；未配置时仅返回试听片段',
        caveats: const ['仅提供试听片段，不能作为完整下载来源'],
      ),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(
      host(
        app,
        player,
        const SingleChildScrollView(
          child: Column(children: [SourcesSection(), AccountsSection()]),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('仅试听'), findsWidgets);
    expect(find.textContaining('需要 Apple Music 凭据'), findsWidgets);
    expect(find.text('扫码登录'), findsOneWidget);
    expect(find.text('Cookie 登录'), findsOneWidget);
    expect(find.text('免登录音源'), findsOneWidget);
    expect(find.text('无需登录'), findsOneWidget);

    final jamendoTile = find.ancestor(
      of: find.text('Jamendo').last,
      matching: find.byType(Material),
    );
    expect(
      find.descendant(of: jamendoTile.first, matching: find.text('登录')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: jamendoTile.first,
        matching: find.byType(OutlinedButton),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('song actions hide download for preview-only and hide switch '
      'when no alternative source exists', (tester) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(400, 860));
    final api = ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test');
    final app = AppState(api);
    app.sources = [
      src(
        'apple',
        name: 'Apple Music',
        song: true,
        previewOnly: true,
        needsConfig: true,
        cookie: true,
        hint: '需要 Apple Music 凭据/订阅；未配置时仅返回试听片段',
      ),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);
    const song = Song(id: 's1', name: '晴天', artist: '周杰伦', source: 'apple');

    await tester.pumpWidget(
      host(
        app,
        player,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showSongActions(context, song),
              child: const Text('打开操作'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开操作'));
    await tester.pumpAndSettle();

    expect(find.text('仅提供试听片段'), findsOneWidget);
    expect(find.text('下载到本地'), findsNothing);
    expect(find.text('切换音源 / 音质'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    app.sources = [
      src('qq', name: 'QQ 音乐', song: true),
      src('netease', name: '网易云音乐', song: true),
    ];
    const normal = Song(id: 's2', name: '晴天', artist: '周杰伦', source: 'qq');
    await tester.pumpWidget(
      host(
        app,
        player,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showSongActions(context, normal),
              child: const Text('打开操作'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开操作'));
    await tester.pumpAndSettle();
    expect(find.text('下载到本地'), findsOneWidget);
    expect(find.text('切换音源 / 音质'), findsOneWidget);
  });

  testWidgets('empty capability states render in light/dark phone/desktop', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      for (final size in const [Size(390, 844), Size(1280, 860)]) {
        _setSize(tester, size);
        final api = ApiClient(
          baseUrl: 'http://127.0.0.1:1',
          token: 'test',
          client: MockClient((request) async => _ok({'groups': []})),
        );
        final app = AppState(api);
        app.sources = [
          src(
            'jamendo',
            name: 'Jamendo',
            song: true,
            categories: false,
            recommend: false,
            charts: false,
            hot: false,
          ),
        ];
        final player = PlayerController(api);
        addTearDown(player.dispose);

        for (final page in [
          HomePage(onOpenSearch: () {}, onOpenLibrary: () {}),
          const TopListsPage(),
          const PlaylistsPage(),
          const SearchPage(),
        ]) {
          await tester.pumpWidget(host(app, player, page, theme: theme));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 120));
          expect(tester.takeException(), isNull);
        }
      }
    }
  });

  testWidgets('search retries only the failed source and merges its rows', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    _setSize(tester, const Size(1400, 950));
    final requests = <Uri>[];
    var calls = 0;
    final client = MockClient((request) async {
      requests.add(request.url);
      if (request.url.path == '/api/v1/search') {
        calls++;
        if (calls == 1) {
          return _ok({
            'query': '晴天',
            'type': 'song',
            'groups': [
              {
                'source': 'netease',
                'name': '网易云音乐',
                'songs': [
                  {
                    'id': 'n1',
                    'name': '晴天',
                    'artist': '周杰伦',
                    'source': 'netease',
                  },
                ],
              },
              {
                'source': 'kugou',
                'name': '酷狗音乐',
                'error': 'timeout',
                'songs': <Object>[],
              },
            ],
            'results': [
              {'id': 'n1', 'name': '晴天', 'artist': '周杰伦', 'source': 'netease'},
            ],
            'total': 1,
            'tookMs': 20,
          });
        }
        return _ok({
          'query': '晴天',
          'type': 'song',
          'groups': [
            {
              'source': 'kugou',
              'name': '酷狗音乐',
              'songs': [
                {
                  'id': 'k1',
                  'name': '晴天 live',
                  'artist': '周杰伦',
                  'source': 'kugou',
                },
              ],
            },
          ],
          'results': [
            {'id': 'k1', 'name': '晴天 live', 'artist': '周杰伦', 'source': 'kugou'},
          ],
          'total': 1,
          'tookMs': 12,
        });
      }
      return _ok({});
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.sources = [
      src('netease', name: '网易云音乐', song: true),
      src('kugou', name: '酷狗音乐', song: true),
    ];
    final player = PlayerController(api);
    addTearDown(player.dispose);

    await tester.pumpWidget(
      host(app, player, const SearchPage(initialQuery: '晴天')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('重试失败音源'), findsOneWidget);

    await tester.tap(find.text('重试失败音源'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();

    final searches = requests.where((u) => u.path == '/api/v1/search').toList();
    expect(searches.length, 2);
    expect(searches.last.queryParameters['sources'], 'kugou');
    expect(find.text('重试失败音源'), findsNothing);
    expect(find.text('晴天 live'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
