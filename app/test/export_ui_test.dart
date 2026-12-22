import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/export_models.dart';
import 'package:soundisle/core/export_service.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/pages/library_page.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/export_flow.dart';
import 'package:soundisle/ui/widgets/song_tile.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _presetJson(
  String id,
  String name,
  String format, {
  bool universal = true,
  bool lossy = true,
  String warning = '',
  bool custom = false,
}) => {
  'id': id,
  'name': name,
  'description': '$name 的说明',
  'format': format,
  'lossy': lossy,
  'qualityProfile': 'high',
  'bitrateDefault': lossy ? 192 : 0,
  'bitrateOptions': lossy ? [128, 192, 256, 320] : <int>[],
  'sampleRate': 44100,
  'channels': 'stereo',
  'tagVersion': format == 'mp3' ? 'ID3v2.3' : '',
  'embedCover': true,
  'sidecarLyrics': true,
  'playlistFile': true,
  'layout': 'flat',
  'filenameTemplate': '{index} - {artist} - {title}',
  'universal': universal,
  'warning': warning,
  'custom': custom,
  'available': true,
};

Map<String, dynamic> _jobJson({
  String id = 'exp_ui_1',
  String status = 'planned',
  bool dryRun = false,
  bool blocked = false,
  bool done = false,
  String itemStatus = 'planned',
}) => {
  'id': id,
  'status': status,
  'options': {
    'preset': 'tf-card-mp3',
    'presetName': '通用 MP3（TF 卡 / 车载）',
    'format': 'mp3',
    'lossy': true,
    'bitrateKbps': 192,
    'sampleRate': 44100,
    'channels': 'stereo',
    'tagVersion': 'ID3v2.3',
    'embedCover': true,
    'sidecarLyrics': true,
    'playlistFile': true,
    'layout': 'flat',
    'filenameTemplate': '{index} - {artist} - {title}',
    'universal': true,
  },
  'destination': r'D:\Music\Export',
  'name': '我的导出',
  'dryRun': dryRun,
  'blocked': blocked,
  'freeSpaceKnown': true,
  'freeSpaceBytes': 5 * 1024 * 1024,
  'sufficientSpace': !blocked,
  'estimatedBytes': 1320000,
  'actualBytes': done ? 1280000 : 0,
  'progress': done ? 1.0 : 0.45,
  'warnings': [
    blocked
        ? 'insufficient space: estimated 1.2 MiB, free 5.0 MiB'
        : '1 首将转码为 MP3',
  ],
  'summary': {
    'requested': 2,
    'resolved': 2,
    'duplicates': 0,
    'planned': itemStatus == 'planned' ? 2 : 0,
    'pending': itemStatus == 'pending' ? 2 : 0,
    'active': itemStatus == 'downloading' ? 1 : 0,
    'done': done ? 2 : 0,
    'skipped': 0,
    'failed': 0,
    'canceled': 0,
    'estimatedBytes': 1320000,
    'outputBytes': done ? 1280000 : 0,
  },
  'items': [
    {
      'index': 1,
      'song': {'id': '1', 'source': 'local', 'name': '晴天', 'artist': '周杰伦'},
      'status': itemStatus,
      'decision': 'transcode',
      'reason': 'format ogg -> mp3',
      'outputRel': '01 - 周杰伦 - 晴天.mp3',
      'outputPath': r'D:\Music\Export\01 - 周杰伦 - 晴天.mp3',
      'estimatedBytes': 780000,
      'outputBytes': done ? 760000 : 0,
      'progress': itemStatus == 'downloading' ? 0.4 : (done ? 1.0 : 0.0),
    },
    {
      'index': 2,
      'song': {'id': '2', 'source': 'local', 'name': '夜曲', 'artist': '周杰伦'},
      'status': itemStatus == 'downloading' ? 'pending' : itemStatus,
      'decision': 'passthrough',
      'reason': 'already mp3',
      'outputRel': '02 - 周杰伦 - 夜曲.mp3',
      'estimatedBytes': 520000,
      'outputBytes': done ? 510000 : 0,
      'progress': done ? 1.0 : 0.0,
    },
  ],
  'createdAt': '2026-12-22T10:00:00Z',
  'updatedAt': '2026-12-22T10:00:01Z',
};

Future<
  ({AppState app, ExportService exports, List<Map<String, dynamic>> requests})
>
_pumpExportFlow(
  WidgetTester tester, {
  required ThemeData theme,
  required Size size,
  Map<String, dynamic> selectors = const {
    'songs': [
      {'id': '1', 'source': 'local', 'name': '晴天', 'artist': '周杰伦'},
    ],
  },
  bool blocked = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final requests = <Map<String, dynamic>>[];
  var polls = 0;
  final client = MockClient((request) async {
    switch (request.url.path) {
      case '/api/v1/exports/presets':
        return _json({
          'presets': [
            _presetJson('tf-card-mp3', '通用 MP3（TF 卡 / 车载）', 'mp3'),
            _presetJson(
              'flac-lossless',
              'FLAC 无损（进阶）',
              'flac',
              universal: false,
              lossy: false,
              warning: 'FLAC 不是通用格式；设备只支持 MP3 时请选择通用 MP3 预设。',
            ),
            _presetJson('custom-test', '我的车载 MP3', 'mp3', custom: true),
          ],
          'total': 3,
        });
      case '/api/v1/exports/preview':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        return _json(
          _jobJson(
            status: 'planned',
            dryRun: true,
            blocked: blocked,
            itemStatus: 'planned',
          ),
        );
      case '/api/v1/exports':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        return _json(_jobJson(status: 'queued', itemStatus: 'pending'), 202);
      case '/api/v1/exports/exp_ui_1':
        polls++;
        if (polls == 1) {
          return _json(_jobJson(status: 'running', itemStatus: 'downloading'));
        }
        return _json(_jobJson(status: 'done', done: true, itemStatus: 'done'));
      default:
        return _json({'error': 'not found'}, 404);
    }
  });
  final api = ApiClient(
    baseUrl: 'http://127.0.0.1:1',
    token: 'test',
    client: client,
  );
  final app = AppState(api);
  app.settings = const AppSettings(downloadDir: r'D:\Music');
  addTearDown(app.dispose);
  final exports = ExportService(api);
  addTearDown(exports.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AppState>.value(value: app),
        ChangeNotifierProvider<ExportService>.value(value: exports),
      ],
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          body: ExportFlow(
            selectors: selectors,
            subtitle: '来源：1 首歌曲',
            initialName: '我的导出',
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return (app: app, exports: exports, requests: requests);
}

void main() {
  test('export models parse preview/job fields, warning and custom preset', () {
    final preset = ExportPreset.fromJson(
      _presetJson(
        'flac-lossless',
        'FLAC 无损（进阶）',
        'flac',
        universal: false,
        lossy: false,
        warning: '非通用格式',
      ),
    );
    expect(preset.id, 'flac-lossless');
    expect(preset.universal, isFalse);
    expect(preset.warning, contains('非通用'));
    expect(preset.bitrateOptions, isEmpty);

    final job = ExportJob.fromJson(
      _jobJson(status: 'done', done: true, itemStatus: 'done'),
    );
    expect(job.status, 'done');
    expect(job.isTerminal, isTrue);
    expect(job.options.preset, 'tf-card-mp3');
    expect(job.options.bitrateKbps, 192);
    expect(job.freeSpaceKnown, isTrue);
    expect(job.freeSpaceBytes, 5 * 1024 * 1024);
    expect(job.warnings, ['1 首将转码为 MP3']);
    expect(job.summary.done, 2);
    expect(job.items.length, 2);
    expect(job.items.first.song?.name, '晴天');
    expect(job.items.first.decision, 'transcode');
    expect(job.items.first.outputRel, '01 - 周杰伦 - 晴天.mp3');
    expect(job.items.first.outputBytes, 760000);
    expect(job.actualBytes, 1280000);
  });

  testWidgets(
    'export flow previews, shows plan sizes/warnings and runs to done',
    (tester) async {
      final host = await _pumpExportFlow(
        tester,
        theme: AppTheme.light(),
        size: const Size(390, 844),
      );
      expect(host.requests.length, 1);
      final previewBody = host.requests.first;
      expect(previewBody['preset'], 'tf-card-mp3');
      expect(previewBody['bitrate'], 192);
      expect(previewBody['to'], contains('Export'));
      expect((previewBody['songs'] as List).length, 1);

      expect(find.text('目标设备与预设'), findsOneWidget);
      expect(find.textContaining('通用 MP3'), findsWidgets);

      // Scroll down to the plan card and check count/size/warnings.
      await tester.scrollUntilVisible(
        find.text('导出计划'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
      expect(find.textContaining('计划 2 首'), findsOneWidget);
      expect(find.textContaining('预计'), findsWidgets);
      expect(find.textContaining('可用'), findsWidgets);
      expect(find.textContaining('1 首将转码为 MP3'), findsOneWidget);
      expect(find.textContaining('直接复制'), findsWidgets);

      await tester.scrollUntilVisible(
        find.text('开始导出'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('开始导出'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(host.requests.length, 2);
      expect(host.requests.last['wait'], isFalse);
      expect(find.textContaining('导出中'), findsOneWidget);
      expect(find.textContaining('下载中'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(find.textContaining('导出完成'), findsOneWidget);
      expect(find.textContaining('完成 2'), findsOneWidget);
      expect(find.textContaining('实际'), findsWidgets);
      expect(find.text('重试失败项'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'export flow warns on non-universal preset in dark desktop layout',
    (tester) async {
      final host = await _pumpExportFlow(
        tester,
        theme: AppTheme.dark(),
        size: const Size(1280, 860),
      );
      expect(host.requests.length, 1);
      await tester.tap(find.textContaining('FLAC 无损'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.textContaining('FLAC 不是通用格式'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('export flow blocks insufficient space until confirmed', (
    tester,
  ) async {
    final host = await _pumpExportFlow(
      tester,
      theme: AppTheme.light(),
      size: const Size(390, 844),
      blocked: true,
    );
    await tester.scrollUntilVisible(
      find.text('导出计划'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('目标空间不足'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('开始导出'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('开始导出'));
    await tester.pumpAndSettle();
    expect(find.text('空间可能不足'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      host.requests.length,
      1,
      reason: 'canceling the warning must not start',
    );
  });

  testWidgets('song menu and library batch bar expose export actions', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test');
    final app = AppState(api);
    final player = PlayerController(api);
    addTearDown(app.dispose);
    addTearDown(player.dispose);
    const song = Song(id: '1', name: '晴天', artist: '周杰伦', source: 'qq');
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<PlayerController>.value(value: player),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSongActions(context, song),
                child: const Text('open song'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open song'));
    await tester.pumpAndSettle();
    expect(find.text('导出到设备'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    var exported = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: LibraryBatchBar(
              enabled: true,
              showToolbox: true,
              onPlay: () {},
              onQueue: () {},
              onCollection: () {},
              onToolbox: () {},
              onExport: () => exported = true,
              onDelete: () {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('导出'));
    await tester.pump();
    expect(exported, isTrue);
  });
}
