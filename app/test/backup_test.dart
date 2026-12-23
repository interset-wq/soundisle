import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/backup_models.dart';
import 'package:soundisle/ui/pages/settings/backup_card.dart';
import 'package:soundisle/ui/pages/settings/general_section.dart';
import 'package:soundisle/ui/pages/settings/settings_nav.dart';
import 'package:soundisle/ui/theme.dart';

Map<String, dynamic> _bundle() => {
  'format': 'soundisle-backup',
  'schemaVersion': 1,
  'appVersion': '2.1.0',
  'exportedAt': '2026-12-23T10:00:00Z',
  'settings': {'downloadProfile': 'high'},
  'collections': [
    {
      'id': 'pl_1',
      'name': '通勤',
      'songs': [
        {'id': 'local-1', 'name': '晴天', 'artist': '周杰伦', 'source': 'local'},
      ],
    },
  ],
  'history': [
    {
      'song': {'id': 'local-1', 'name': '晴天', 'source': 'local'},
      'playedAt': '2026-12-23T09:00:00Z',
      'listenedSeconds': 181.2,
      'completed': true,
    },
  ],
};

Map<String, dynamic> _summary() => {
  'collectionsCreated': 1,
  'collectionsMerged': 1,
  'songsAdded': 2,
  'songsSkipped': 1,
  'historyAdded': 3,
  'historySkipped': 1,
  'settingsApplied': true,
  'provider_future': {'kept': true},
};

ApiClient _api(
  List<http.Request> requests, {
  Map<String, dynamic>? summary,
  int importStatus = 200,
}) {
  final client = MockClient((request) async {
    requests.add(request);
    switch (request.url.path) {
      case '/api/v1/backup':
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode(_bundle()),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (importStatus != 200) {
          return http.Response(
            jsonEncode({
              'error': 'unsupported backup schemaVersion 2',
              'code': 'invalid_request',
              'hint': 'Update the app',
            }),
            importStatus,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode(summary ?? _summary()),
          200,
          headers: {'content-type': 'application/json'},
        );
      case '/api/v1/settings':
        return http.Response(
          jsonEncode({'downloadProfile': 'high', 'themeMode': 'system'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      case '/api/v1/collections':
        return http.Response(
          jsonEncode({'collections': []}),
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

Future<void> _pumpCard(
  WidgetTester tester,
  ApiClient api, {
  required ThemeData theme,
  required BackupSaveFile saveFile,
  required BackupPickText pickText,
  Size size = const Size(430, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final app = AppState(api);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider<AppState>.value(value: app),
      ],
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: BackupCard(saveFile: saveFile, pickText: pickText),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('BackupImportSummary parses counts, raw fields and summary text', () {
    final summary = BackupImportSummary.fromJson(_summary());
    expect(summary.collectionsCreated, 1);
    expect(summary.collectionsMerged, 1);
    expect(summary.songsAdded, 2);
    expect(summary.songsSkipped, 1);
    expect(summary.historyAdded, 3);
    expect(summary.historySkipped, 1);
    expect(summary.settingsApplied, isTrue);
    expect(summary.raw['provider_future'], {'kept': true});
    expect(summary.message, contains('歌单/收藏 新建 1、合并 1'));
    expect(summary.message, contains('歌曲新增 2 首'));
    expect(summary.message, contains('播放记录新增 3 条'));
    expect(summary.message, contains('设置已恢复'));

    final empty = BackupImportSummary.fromJson({});
    expect(empty.settingsApplied, isFalse);
    expect(empty.message, '没有需要新增的内容');
  });

  test('backupFileName is ASCII and timestamped', () {
    expect(
      backupFileName(DateTime(2026, 1, 2, 3, 4, 5)),
      'soundisle-backup-20260102-030405.json',
    );
  });

  test(
    'ApiClient exports and imports backups with the expected requests',
    () async {
      final requests = <http.Request>[];
      final api = _api(requests);
      final bundle = await api.exportBackup();
      expect(bundle['format'], 'soundisle-backup');
      expect(requests.last.method, 'GET');
      expect(requests.last.url.path, '/api/v1/backup');

      final summary = await api.importBackup(_bundle());
      expect(summary.collectionsCreated, 1);
      expect(summary.settingsApplied, isTrue);
      expect(requests.last.method, 'POST');
      final sent = jsonDecode(requests.last.body) as Map<String, dynamic>;
      expect(sent['format'], 'soundisle-backup');
      expect((sent['collections'] as List).length, 1);
      expect((sent['history'] as List).length, 1);
    },
  );

  test('settings search exposes the backup entry', () {
    final entry = kSettingsSearchEntries.firstWhere((e) => e.id == 'backup');
    expect(entry.section, SettingsSection.general);
    expect(entry.title, contains('备份'));
  });

  for (final theme in [AppTheme.light(), AppTheme.dark()]) {
    testWidgets(
      'GeneralSection shows the backup card on a phone (${theme.brightness.name})',
      (tester) async {
        final requests = <http.Request>[];
        final api = _api(requests);
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final app = AppState(api);
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<ApiClient>.value(value: api),
              ChangeNotifierProvider<AppState>.value(value: app),
            ],
            child: MaterialApp(
              theme: theme,
              home: const Scaffold(
                body: SingleChildScrollView(child: GeneralSection()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('数据与备份'), findsOneWidget);
        expect(find.text('导出备份'), findsOneWidget);
        expect(find.text('从备份恢复'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.scrollUntilVisible(find.text('从备份恢复'), 240);
        expect(find.text('从备份恢复'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('export saves the bundle JSON and reports the location', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _api(requests);
    String? savedJson;
    String? savedName;
    await _pumpCard(
      tester,
      api,
      theme: AppTheme.light(),
      saveFile: (json, name) async {
        savedJson = json;
        savedName = name;
        return '/tmp/$name';
      },
      pickText: () async => null,
    );

    await tester.tap(find.text('导出备份'));
    await tester.pumpAndSettle();
    expect(savedJson, isNotNull);
    expect(savedName, startsWith('soundisle-backup-'));
    expect(savedName, endsWith('.json'));
    final saved = jsonDecode(savedJson!) as Map<String, dynamic>;
    expect(saved['format'], 'soundisle-backup');
    expect((saved['collections'] as List).length, 1);
    expect(
      find.textContaining('备份已导出到 /tmp/soundisle-backup-'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('export cancellation shows no success message', (tester) async {
    final requests = <http.Request>[];
    final api = _api(requests);
    await _pumpCard(
      tester,
      api,
      theme: AppTheme.dark(),
      saveFile: (json, name) async => null,
      pickText: () async => null,
    );
    await tester.tap(find.text('导出备份'));
    await tester.pumpAndSettle();
    expect(find.textContaining('备份已导出到'), findsNothing);
    expect(requests.where((r) => r.url.path == '/api/v1/backup').length, 1);
  });

  testWidgets(
    'import confirms, merges, refreshes state and shows the summary',
    (tester) async {
      final requests = <http.Request>[];
      final api = _api(requests);
      await _pumpCard(
        tester,
        api,
        theme: AppTheme.light(),
        saveFile: (json, name) async => '/tmp/$name',
        pickText: () async => jsonEncode(_bundle()),
      );

      await tester.tap(find.text('从备份恢复'));
      await tester.pumpAndSettle();
      expect(find.text('从备份恢复'), findsNWidgets(2));
      expect(find.textContaining('不会删除本机已有内容'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '恢复'));
      await tester.pumpAndSettle();

      expect(find.text('备份已恢复'), findsOneWidget);
      expect(find.textContaining('歌单/收藏 新建 1、合并 1'), findsOneWidget);
      expect(find.textContaining('设置已恢复'), findsOneWidget);
      final post = requests.singleWhere(
        (r) => r.method == 'POST' && r.url.path == '/api/v1/backup',
      );
      expect((jsonDecode(post.body) as Map)['format'], 'soundisle-backup');
      expect(requests.any((r) => r.url.path == '/api/v1/settings'), isTrue);
      expect(requests.any((r) => r.url.path == '/api/v1/collections'), isTrue);

      await tester.tap(find.widgetWithText(FilledButton, '好'));
      await tester.pumpAndSettle();
      expect(find.text('备份已恢复'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('import cancel sends nothing', (tester) async {
    final requests = <http.Request>[];
    final api = _api(requests);
    await _pumpCard(
      tester,
      api,
      theme: AppTheme.light(),
      saveFile: (json, name) async => '/tmp/$name',
      pickText: () async => jsonEncode(_bundle()),
    );
    await tester.tap(find.text('从备份恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(
      requests.where(
        (r) => r.method == 'POST' && r.url.path == '/api/v1/backup',
      ),
      isEmpty,
    );
  });

  testWidgets('invalid JSON and foreign files fail before calling the core', (
    tester,
  ) async {
    final requests = <http.Request>[];
    final api = _api(requests);
    var picked = '{';
    await _pumpCard(
      tester,
      api,
      theme: AppTheme.light(),
      saveFile: (json, name) async => '/tmp/$name',
      pickText: () async => picked,
    );

    await tester.tap(find.text('从备份恢复'));
    await tester.pumpAndSettle();
    expect(find.textContaining('备份文件不是有效的 JSON'), findsOneWidget);

    picked = jsonEncode({'format': 'other', 'schemaVersion': 1});
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.text('从备份恢复'));
    await tester.pumpAndSettle();
    expect(find.textContaining('这不是声屿的备份文件'), findsOneWidget);
    expect(
      requests.where(
        (r) => r.method == 'POST' && r.url.path == '/api/v1/backup',
      ),
      isEmpty,
    );
  });

  testWidgets('core rejection surfaces the error message', (tester) async {
    final requests = <http.Request>[];
    final api = _api(requests, importStatus: 422);
    await _pumpCard(
      tester,
      api,
      theme: AppTheme.dark(),
      saveFile: (json, name) async => '/tmp/$name',
      pickText: () async => jsonEncode({..._bundle(), 'schemaVersion': 2}),
    );
    await tester.tap(find.text('从备份恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '恢复'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('恢复备份失败：unsupported backup schemaVersion 2'),
      findsOneWidget,
    );
    expect(find.text('备份已恢复'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
