import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/download_version_sheet.dart';

ApiClient _qualityApi(Map<String, dynamic> body) {
  final client = MockClient((request) async {
    if (request.url.path == '/api/v1/qualities') {
      return http.Response(
        jsonEncode(body),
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

Map<String, dynamic> _report(
  String source,
  List<Map<String, dynamic>> tiers, {
  String status = 'available',
  bool supported = true,
  bool vip = false,
}) => {
  'sources': [
    {
      'source': source,
      'name': source,
      'status': status,
      'supported': supported,
      'vipGated': vip,
      'tiers': tiers,
    },
  ],
};

Widget _host(
  AppState app,
  Future<DownloadVersionChoice?> Function(BuildContext) open,
) {
  return MultiProvider(
    providers: [
      Provider<ApiClient>.value(value: app.api),
      ChangeNotifierProvider<AppState>.value(value: app),
    ],
    child: MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  test('source tiers estimate sizes and parse remembered tiers', () {
    expect(parseDownloadTier('ULTRA'), 'ultra');
    expect(parseDownloadTier('atmos_51'), 'atmos_51');
    expect(parseDownloadTier('auto'), '');
    expect(parseDownloadTier(''), '');
    expect(downloadTierLabel('ultra'), '超高品质');
    // 269 seconds at 640 kbps is about 21.5 MB.
    expect(estimateDownloadBytes(269, 640), 21520000);
    expect(estimateDownloadBytes(0, 640), isNull);
    expect(estimateDownloadBytes(269, 0), isNull);
    final settings = AppSettings.fromJson({
      'downloadTier': 'ogg',
      'downloadProfile': 'high',
      'preferredFormat': 'mp3',
    });
    expect(settings.downloadTier, '');
    final remembered = AppSettings.fromJson({
      'downloadTier': 'ultra',
      'downloadProfile': 'high',
      'preferredFormat': 'mp3',
    });
    expect(remembered.downloadTier, 'ultra');
    expect(remembered.raw['downloadTier'], 'ultra');
  });

  test(
    'downloads let the core apply a remembered tier and honor overrides',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/download') {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({'total': 0, 'skipped': 0, 'tasks': []}),
            202,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/downloads') {
          return http.Response(
            jsonEncode({'tasks': [], 'downloaded': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{}', 404);
      });
      final app = AppState(
        ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test', client: client),
      );
      app.settings = const AppSettings(
        downloadProfile: 'high',
        downloadTier: 'ultra',
        preferredFormat: 'mp3',
      );
      const song = Song(id: '1', name: '歌', artist: '歌手', source: 'qq');

      await app.downloadSongs([song]);
      expect(bodies.last.containsKey('profile'), isFalse);
      expect(bodies.last.containsKey('format'), isFalse);
      expect(bodies.last.containsKey('tier'), isFalse);

      await app.downloadSongs([song], tier: 'lossless');
      expect(bodies.last['tier'], 'lossless');
      expect(bodies.last.containsKey('profile'), isFalse);
      expect(bodies.last.containsKey('format'), isFalse);

      await app.downloadSongs([song], profile: 'compact', format: 'mp3');
      expect(bodies.last['profile'], 'compact');
      expect(bodies.last['format'], 'mp3');
      expect(bodies.last.containsKey('tier'), isFalse);
    },
  );

  testWidgets('version sheet lists actual QQ tiers with kbps and size', (
    tester,
  ) async {
    final app = AppState(
      _qualityApi(
        _report('qq', [
          {
            'value': 'lossless',
            'label': '无损音质',
            'format': 'flac',
            'vip': true,
            'available': true,
          },
          {
            'value': 'ultra',
            'label': '超高品质',
            'format': 'ogg',
            'bitrate': 640,
            'available': true,
          },
          {
            'value': 'high',
            'label': '高品质 320k',
            'format': 'mp3',
            'bitrate': 320,
            'available': true,
          },
          {
            'value': 'standard',
            'label': '标准音质 128k',
            'format': 'mp3',
            'bitrate': 128,
            'available': true,
          },
        ], vip: true),
      ),
    );
    app.settings = const AppSettings(
      downloadProfile: 'compact',
      downloadTier: '',
    );
    DownloadVersionChoice? result;
    const song = Song(
      id: '1',
      name: '测试歌曲',
      artist: '歌手',
      source: 'qq',
      duration: 269,
    );
    await tester.pumpWidget(
      _host(app, (context) async {
        result = await showDownloadVersionSheet(context, song: song, app: app);
        return result;
      }),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('选择下载版本'), findsOneWidget);
    expect(
      find.text('已探测到 4 个当前账号可用的版本，点选后再开始下载。带 VIP 标记的版本需要对应会员权益。'),
      findsOneWidget,
    );
    expect(find.text('超高品质'), findsOneWidget);
    expect(find.text('OGG · 640 kbps · 约 20.5 MB'), findsOneWidget);
    expect(find.text('MP3 · 320 kbps · 约 10.3 MB'), findsOneWidget);
    expect(find.text('FLAC · 无损'), findsOneWidget);
    expect(find.text('全局偏好：紧凑 · 任意格式'), findsOneWidget);

    await tester.tap(find.text('超高品质'));
    await tester.pump();
    await tester.tap(find.text('以后都用这个版本'));
    await tester.pump();
    expect(find.textContaining('将「超高品质」设为默认下载版本'), findsOneWidget);
    await tester.ensureVisible(find.text('下载此版本'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载此版本'));
    await tester.pumpAndSettle();

    expect(result?.tier, 'ultra');
    expect(result?.remember, isTrue);
  });

  testWidgets('unsupported source falls back to the global download policy', (
    tester,
  ) async {
    final app = AppState(
      _qualityApi(_report('kuwo', [], status: 'unsupported', supported: false)),
    );
    DownloadVersionChoice? result;
    const song = Song(
      id: '2',
      name: '另一首歌',
      artist: '歌手',
      source: 'kuwo',
      duration: 200,
    );
    await tester.pumpWidget(
      _host(app, (context) async {
        result = await showDownloadVersionSheet(context, song: song, app: app);
        return result;
      }),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    expect(find.text('该音源不提供可选音质档位，将按全局偏好下载音源默认版本。'), findsOneWidget);
    await tester.tap(find.text('按全局偏好下载'));
    await tester.pumpAndSettle();
    expect(result?.tier, '');
    expect(result?.remember, isFalse);
  });
}
