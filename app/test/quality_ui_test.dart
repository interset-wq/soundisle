import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/models.dart';
import 'package:soundisle/core/player_controller.dart';
import 'package:soundisle/ui/theme.dart';
import 'package:soundisle/ui/widgets/download_quality_sheet.dart';
import 'package:soundisle/ui/widgets/download_tile.dart';
import 'package:soundisle/ui/widgets/source_quality_sheet.dart';

void main() {
  test(
    'quality settings migrate legacy values and task report keeps fields',
    () {
      final legacy = AppSettings.fromJson({
        'preferredQuality': 'high',
        'preferredFormat': 'MP3',
      });
      expect(legacy.downloadProfile, 'high');
      expect(legacy.preferredFormat, 'mp3');
      expect(legacy.playbackQuality, 'best');

      final current = AppSettings.fromJson({
        'downloadProfile': 'compact',
        'preferredFormat': 'MP3',
        'playbackQuality': 'lossless',
      });
      expect(current.downloadProfile, 'compact');
      expect(current.preferredFormat, 'mp3');
      expect(current.playbackQuality, 'lossless');

      final task = DownloadTask.fromJson({
        'id': 'dl_1',
        'name': '晴天',
        'status': 'done',
        'profile': 'high',
        'requestedFormat': 'mp3',
        'chosenTier': 'high',
        'chosenTierLabel': '高品质',
        'sourceFormat': 'ogg',
        'outputFormat': 'mp3',
        'downgraded': false,
        'upgraded': false,
        'transcodeNeeded': true,
        'fallbackSteps': ['source-fallback:kugou'],
        'qualityReason': 'transcode needed',
        'actualExt': 'ogg',
        'actualBitrate': 320,
        'total': 5242880,
      });
      expect(task.profile, 'high');
      expect(task.requestedFormat, 'mp3');
      expect(task.chosenTier, 'high');
      expect(task.chosenTierLabel, '高品质');
      expect(task.sourceFormat, 'ogg');
      expect(task.outputFormat, 'mp3');
      expect(task.transcodeNeeded, isTrue);
      expect(task.downgraded, isFalse);
      expect(task.fallbackSteps, ['source-fallback:kugou']);
      expect(task.qualityReason, 'transcode needed');

      final report = SourceQualityReport.fromJson({
        'source': 'qq',
        'name': 'QQ 音乐',
        'status': 'available',
        'supported': true,
        'vipGated': true,
        'tiers': [
          {
            'value': 'lossless',
            'label': '无损品质',
            'format': 'flac',
            'vip': true,
            'available': true,
          },
          {
            'value': 'high',
            'label': '高品质 320k',
            'format': 'mp3',
            'bitrate': 320,
            'available': true,
          },
        ],
      });
      expect(report.available, isTrue);
      expect(report.vipGated, isTrue);
      expect(report.tiers.length, 2);
      expect(report.tiers.first.format, 'flac');
      expect(report.tiers.first.label, '无损品质');
      expect(report.tiers.last.bitrate, 320);
    },
  );

  testWidgets(
    'download quality picker explains profiles and returns override',
    (tester) async {
      DownloadQualityChoice? picked;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  picked = await showDownloadQualitySheet(
                    context,
                    initialProfile: 'best',
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('下载音质'), findsOneWidget);
      expect(find.text('紧凑'), findsOneWidget);
      expect(find.text('约 1 MB/分钟'), findsOneWidget);
      expect(find.textContaining('MP3 最通用'), findsOneWidget);

      await tester.tap(find.text('紧凑'));
      await tester.pump();
      await tester.tap(find.text('MP3').last);
      await tester.pump();
      final confirm = find.text('保存音质设置');
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(picked?.profile, 'compact');
      expect(picked?.format, 'mp3');
    },
  );

  testWidgets('download tile shows actual quality and transcode warning', (
    tester,
  ) async {
    final app = AppState(
      ApiClient(baseUrl: 'http://127.0.0.1:1', token: 'test'),
    );
    final task = DownloadTask(
      id: 'dl_1',
      name: '晴天',
      artist: '周杰伦',
      source: 'qq',
      status: 'done',
      path: '/music/qingtian.ogg',
      actualExt: 'ogg',
      sourceFormat: 'ogg',
      requestedFormat: 'mp3',
      outputFormat: 'mp3',
      transcodeNeeded: true,
      actualBitrate: 320,
      total: 5 * 1024 * 1024,
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: app,
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Column(children: [DownloadTile(task: task)]),
          ),
        ),
      ),
    );
    expect(find.textContaining('OGG · 320 kbps · 5.0 MB'), findsOneWidget);
    expect(find.textContaining('需转码为 MP3'), findsOneWidget);
  });

  testWidgets('source quality sheet shows runtime tiers and format hints', (
    tester,
  ) async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/qualities');
      return http.Response(
        jsonEncode({
          'sources': [
            {
              'source': 'qq',
              'name': 'QQ 音乐',
              'status': 'available',
              'supported': true,
              'vipGated': true,
              'tiers': [
                {
                  'value': 'lossless',
                  'label': '无损品质',
                  'format': 'flac',
                  'vip': true,
                  'available': true,
                },
                {
                  'value': 'high',
                  'label': '高品质 320k',
                  'format': 'mp3',
                  'bitrate': 320,
                  'available': true,
                },
              ],
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: client,
    );
    final app = AppState(api);
    app.settings = const AppSettings(
      enabledSources: ['qq'],
      downloadProfile: 'compact',
      preferredFormat: 'mp3',
      playbackQuality: 'high',
    );
    final player = PlayerController(api);
    addTearDown(player.dispose);
    const song = Song(
      id: '1',
      name: '晴天',
      artist: '周杰伦',
      source: 'qq',
      ext: 'mp3',
      bitrate: 320,
      duration: 269,
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<ApiClient>.value(value: api),
          ChangeNotifierProvider<AppState>.value(value: app),
          ChangeNotifierProvider<PlayerController>.value(value: player),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSourceQualitySheet(context, song),
                child: const Text('打开音源'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开音源'));
    await tester.pumpAndSettle();
    expect(find.textContaining('当前实际音质'), findsOneWidget);
    expect(find.textContaining('该音源可用音质'), findsOneWidget);
    expect(find.textContaining('高品质 320k'), findsOneWidget);
    expect(find.textContaining('无损品质'), findsOneWidget);
    expect(find.textContaining('目标格式 MP3'), findsOneWidget);
    expect(find.textContaining('播放与下载音质互相独立'), findsOneWidget);
  });
}
