import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/history_models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/history_page.dart';
import 'package:soundisle/ui/theme.dart';

String _dateKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

Map<String, dynamic> _statsPayload({double scale = 1}) {
  final now = DateTime.now();
  final daily = List.generate(14, (i) {
    final day = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: 13 - i));
    return {
      'date': _dateKey(day),
      'plays': i % 4,
      'listenedSeconds': (i % 4) * 180.0 * scale,
    };
  });
  final song = {
    'id': 'a1',
    'name': '晴天',
    'artist': '周杰伦',
    'album': '叶惠美',
    'source': 'qq',
    'duration': 269,
  };
  return {
    'totalPlays': 160,
    'uniqueSongs': 72,
    'totalListenedSeconds': 24600.0 * scale,
    'todayListenedSeconds': 900.0 * scale,
    'weekListenedSeconds': 7200.0 * scale,
    'todayPlays': 4,
    'weekPlays': 28,
    'activeDays': 23,
    'completedPlays': 20,
    'skippedPlays': 8,
    'completionRate': 0.714,
    'top': [
      {
        'name': '晴天',
        'artist': '周杰伦',
        'album': '叶惠美',
        'source': 'qq',
        'playCount': 18,
        'listenedSeconds': 4800.0,
        'completedPlays': 12,
        'skippedPlays': 2,
        'lastPlayedAt': now.toUtc().toIso8601String(),
        'song': song,
      },
      {
        'name': 'Lemon',
        'artist': '米津玄师',
        'source': 'kugou',
        'playCount': 9,
        'listenedSeconds': 1900.0,
        'lastPlayedAt': now.toUtc().toIso8601String(),
        'song': {
          'id': 'b2',
          'name': 'Lemon',
          'artist': '米津玄师',
          'source': 'kugou',
        },
      },
    ],
    'topArtists': [
      {
        'name': '周杰伦',
        'playCount': 42,
        'uniqueSongs': 12,
        'listenedSeconds': 7200.0,
      },
      {
        'name': '米津玄师',
        'playCount': 18,
        'uniqueSongs': 5,
        'listenedSeconds': 3100.0,
      },
    ],
    'topAlbums': [
      {
        'name': '叶惠美',
        'artist': '周杰伦',
        'playCount': 18,
        'listenedSeconds': 4800.0,
      },
    ],
    'topSources': [
      {
        'source': 'qq',
        'playCount': 90,
        'uniqueSongs': 34,
        'listenedSeconds': 14000.0,
      },
      {
        'source': 'netease',
        'playCount': 40,
        'uniqueSongs': 20,
        'listenedSeconds': 6000.0,
      },
    ],
    'daily': daily,
    'hourly': List.generate(24, (hour) {
      return {
        'hour': hour,
        'plays': hour == 21 ? 24 : hour % 5,
        'listenedSeconds': hour == 21 ? 4000.0 : (hour % 5) * 200.0,
      };
    }),
  };
}

Map<String, dynamic> _historyPayload() {
  final now = DateTime.now().toUtc();
  return {
    'history': [
      {
        'id': 2,
        'playedAt': now.toIso8601String(),
        'listenedSeconds': 181.2,
        'durationSeconds': 200.0,
        'completed': true,
        'song': {
          'id': 'a1',
          'name': '晴天',
          'artist': '周杰伦',
          'album': '叶惠美',
          'source': 'qq',
          'duration': 200,
        },
      },
      {
        'id': 1,
        'playedAt': now.subtract(const Duration(minutes: 20)).toIso8601String(),
        'listenedSeconds': 15.0,
        'durationSeconds': 240.0,
        'skipped': true,
        'song': {
          'id': 'b2',
          'name': 'Lemon',
          'artist': '米津玄师',
          'source': 'kugou',
          'duration': 240,
        },
      },
    ],
  };
}

Future<ApiClient> _mockApi(List<Uri> requests, {double scale = 1}) async {
  final client = MockClient((request) async {
    requests.add(request.url);
    if (request.url.path == '/api/v1/history') {
      return http.Response(
        jsonEncode(_historyPayload()),
        200,
        headers: {'content-type': 'application/json'},
      );
    }
    if (request.url.path == '/api/v1/stats') {
      final days = int.tryParse(request.url.queryParameters['days'] ?? '') ?? 0;
      return http.Response(
        jsonEncode(_statsPayload(scale: days == 7 ? scale * 0.25 : scale)),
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

Future<void> _pumpPage(
  WidgetTester tester,
  ApiClient api, {
  required ThemeData theme,
  required Size size,
  int initialTab = 0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = AppState(api);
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
        home: HistoryPage(initialTab: initialTab),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'PlaybackStats parses listening breakdowns and preserves raw fields',
    () {
      final payload = _statsPayload();
      payload['provider_future'] = {'kept': true};
      final stats = PlaybackStats.fromJson(payload);
      expect(stats.totalPlays, 160);
      expect(stats.totalListenedSeconds, 24600);
      expect(stats.todayListenedSeconds, 900);
      expect(stats.weekPlays, 28);
      expect(stats.activeDays, 23);
      expect(stats.completedPlays, 20);
      expect(stats.skippedPlays, 8);
      expect(stats.completionRate, closeTo(0.714, 0.0001));
      expect(stats.top.first.album, '叶惠美');
      expect(stats.top.first.listenedSeconds, 4800);
      expect(stats.top.first.completedPlays, 12);
      expect(stats.top.first.skippedPlays, 2);
      expect(stats.topArtists.first.uniqueSongs, 12);
      expect(stats.topAlbums.first.name, '叶惠美');
      expect(stats.topSources.first.source, 'qq');
      expect(stats.daily, hasLength(14));
      expect(stats.hourly, hasLength(24));
      expect(stats.hourly[21].plays, 24);
      expect(stats.raw['provider_future'], {'kept': true});

      // Old core payloads still parse with zero defaults.
      final legacy = PlaybackStats.fromJson({
        'totalPlays': 2,
        'uniqueSongs': 1,
      });
      expect(legacy.totalListenedSeconds, 0);
      expect(legacy.top, isEmpty);
      expect(legacy.hourly, isEmpty);
    },
  );

  test('PlayHistoryEntry keeps listening metadata and raw JSON', () {
    final entry = PlayHistoryEntry.fromJson({
      'id': 9,
      'playedAt': '2026-12-23T10:00:00Z',
      'listenedSeconds': 42.5,
      'durationSeconds': 180.0,
      'completed': true,
      'future_field': 'kept',
      'song': {'id': 'a1', 'name': '晴天', 'artist': '周杰伦', 'source': 'qq'},
    });
    expect(entry.id, 9);
    expect(entry.listenedSeconds, 42.5);
    expect(entry.durationSeconds, 180.0);
    expect(entry.completed, isTrue);
    expect(entry.skipped, isFalse);
    expect(entry.hasListeningData, isTrue);
    expect(entry.raw['future_field'], 'kept');
  });

  for (final theme in [AppTheme.light(), AppTheme.dark()]) {
    testWidgets(
      'listening statistics render on phone (${theme.brightness.name})',
      (tester) async {
        final requests = <Uri>[];
        final api = await _mockApi(requests);
        await _pumpPage(tester, api, theme: theme, size: const Size(390, 844));

        expect(find.text('本地'), findsNothing);
        expect(find.text('听歌统计'), findsOneWidget);
        await tester.tap(find.text('听歌统计'));
        await tester.pumpAndSettle();

        expect(find.text('累计收听'), findsOneWidget);
        expect(find.text('6 小时 50 分钟'), findsOneWidget);
        expect(find.text('71%'), findsOneWidget);
        expect(find.text('常听歌手'), findsOneWidget);
        expect(find.text('周杰伦'), findsWidgets);
        expect(find.text('常听专辑'), findsOneWidget);
        expect(find.text('音源分布'), findsOneWidget);
        expect(find.text('最常播放'), findsOneWidget);
        expect(find.text('21 点最常听'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('近 7 天'));
        await tester.pumpAndSettle();
        expect(find.text('近 7 天收听'), findsOneWidget);
        expect(
          requests.any(
            (uri) =>
                uri.path == '/api/v1/stats' &&
                uri.queryParameters['days'] == '7' &&
                uri.queryParameters['tzOffset'] != null,
          ),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('stats tab opens directly and timeline shows listening detail', (
    tester,
  ) async {
    final requests = <Uri>[];
    final api = await _mockApi(requests);
    await _pumpPage(
      tester,
      api,
      theme: AppTheme.light(),
      size: const Size(1200, 900),
      initialTab: 1,
    );
    expect(find.text('累计收听'), findsOneWidget);
    expect(find.text('6 小时 50 分钟'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('最近播放'));
    await tester.pumpAndSettle();
    expect(find.textContaining('听完 3:01'), findsOneWidget);
    expect(find.textContaining('听 0:15'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
