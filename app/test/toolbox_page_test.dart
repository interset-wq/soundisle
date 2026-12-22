import 'dart:async';
import 'dart:convert';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/export_service.dart';
import 'package:soundisle/core/tools_service.dart';
import 'package:soundisle/ui/pages/toolbox_page.dart';
import 'package:soundisle/ui/pages/toolbox/repair_tab.dart';
import 'package:soundisle/ui/widgets/mini_player.dart';
import 'package:soundisle/ui/theme.dart';

Map<String, dynamic> _capabilities() => {
  'ffmpegAvailable': true,
  'ffmpegSource': 'bundled',
  'ffmpegVersion': '9.0.2',
  'ffprobeAvailable': true,
  'ffprobeSource': 'bundled',
  'defaultOutputDir': r'D:\Music\Toolbox',
  'outputFormats': [
    {
      'id': 'mp3',
      'label': 'MP3',
      'lossy': true,
      'supportsCover': true,
      'available': true,
    },
    {
      'id': 'flac',
      'label': 'FLAC',
      'lossy': false,
      'supportsCover': true,
      'available': true,
    },
  ],
  'inputFormats': [
    {'ext': 'mp3', 'kind': 'audio', 'available': true},
    {'ext': 'flac', 'kind': 'audio', 'available': true},
  ],
};

Map<String, dynamic> _platformCapabilities() => {
  'available': true,
  'engine': 'platform',
  'platform': 'android',
  'engineVersion': 'Android 15 (API 35)',
  'ffmpegAvailable': false,
  'ffprobeAvailable': false,
  'defaultOutputDir': '/storage/Music/Soundisle/Toolbox',
  'message': '使用平台编解码器：支持 M4A (AAC) 与 WAV。',
  'outputFormats': [
    {
      'id': 'mp3',
      'label': 'MP3',
      'encoder': 'libmp3lame',
      'lossy': true,
      'supportsCover': true,
      'available': false,
      'reason': '平台编解码器不支持 MP3 输出',
    },
    {
      'id': 'm4a',
      'label': 'M4A (AAC)',
      'encoder': 'MediaCodec AAC',
      'lossy': true,
      'supportsCover': false,
      'available': true,
    },
    {
      'id': 'wav',
      'label': 'WAV',
      'encoder': 'PCM 16-bit',
      'lossy': false,
      'supportsCover': false,
      'available': true,
    },
  ],
  'inputFormats': [
    {'ext': 'mp3', 'kind': 'audio', 'available': true},
    {'ext': 'mp4', 'kind': 'video', 'available': true},
  ],
};

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<ToolsService> _pumpToolbox(
  WidgetTester tester,
  http.Client client, {
  bool active = true,
  Size size = const Size(1400, 900),
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final api = ApiClient(
    baseUrl: 'http://127.0.0.1:1',
    token: 'test',
    client: client,
  );
  final app = AppState(api);
  final tools = ToolsService(api);
  final exports = ExportService(api);
  addTearDown(tools.dispose);
  addTearDown(exports.dispose);
  // The shell starts the service and loads the queue before the page exists.
  await tools.refreshJobs();

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider.value(value: app),
        ChangeNotifierProvider.value(value: tools),
        ChangeNotifierProvider.value(value: exports),
      ],
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(body: ToolboxPage(active: active)),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return tools;
}

void main() {
  testWidgets('toolbox shows empty states across its tabs', (tester) async {
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          return _json(_capabilities());
        case '/api/v1/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    await _pumpToolbox(tester, client);

    expect(find.text('工具'), findsOneWidget);
    for (final label in ['格式转换', '编码修复', '剪辑', '视频转音频', '任务']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('还没有选择文件'), findsOneWidget);
    expect(find.text('MP3'), findsOneWidget);
    expect(find.text('FLAC'), findsOneWidget);
    expect(find.text('快捷预设'), findsOneWidget);
    expect(find.text('320k MP3（入库）'), findsOneWidget);
    expect(find.textContaining('内置 ffmpeg'), findsOneWidget);
    expect(find.textContaining('无法检测本地转码能力'), findsNothing);

    await tester.tap(find.text('编码修复'));
    await tester.pumpAndSettle();
    expect(find.text('选择要修复的歌曲'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('还没有修复记录'),
      200,
      scrollable: find.descendant(
        of: find.byType(RepairTab),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('还没有修复记录'), findsOneWidget);

    await tester.tap(find.text('任务'));
    await tester.pumpAndSettle();
    expect(find.text('还没有任务'), findsOneWidget);
  });

  testWidgets('capability probe shows loading, then recovers after retry', (
    tester,
  ) async {
    final first = Completer<http.Response>();
    var calls = 0;
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          calls++;
          if (calls == 1) return first.future;
          return _json(_capabilities());
        case '/api/v1/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    await _pumpToolbox(tester, client);
    expect(find.byType(LinearProgressIndicator), findsWidgets);
    expect(find.textContaining('无法检测本地转码能力'), findsNothing);

    first.complete(_json({'error': 'ffprobe 不可用'}, 500));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法检测本地转码能力'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法检测本地转码能力'), findsNothing);
    expect(find.text('FLAC'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('inactive toolbox stays unmounted and never probes', (
    tester,
  ) async {
    var calls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/tools/capabilities') calls++;
      return _json(_capabilities());
    });
    addTearDown(() => expect(calls, 0));

    await _pumpToolbox(tester, client, active: false);

    expect(calls, 0);
    expect(find.text('还没有选择文件'), findsNothing);
  });

  testWidgets('library prefill seeds files and switches to the requested tab', (
    tester,
  ) async {
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          return _json(_capabilities());
        case '/api/v1/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        case '/api/v1/tools/inspect':
          return _json({
            'path': r'D:\Music\song.mp3',
            'title': 'song',
            'durationMs': 60000,
            'audioTracks': <Object>[],
          });
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    final tools = await _pumpToolbox(tester, client);
    tools.openToolbox(
      paths: [r'D:\Music\one.mp3', r'D:\Music\two.flac'],
      tab: 0,
    );
    await tester.pumpAndSettle();
    expect(find.text('one.mp3'), findsOneWidget);
    expect(find.text('two.flac'), findsOneWidget);

    tools.openToolbox(paths: [r'D:\Music\song.mp3'], tab: 1);
    await tester.pumpAndSettle();
    expect(find.text('选择要修复的歌曲'), findsNothing);
    expect(find.text('已选择 1 个文件'), findsOneWidget);

    tools.openToolbox(paths: [r'D:\Music\song.mp3'], tab: 2);
    await tester.pumpAndSettle();
    expect(find.text('song.mp3'), findsOneWidget);
    expect(find.textContaining('时长'), findsOneWidget);
  });

  testWidgets('preset applies conversion settings and enqueues them', (
    tester,
  ) async {
    Map<String, dynamic>? enqueued;
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          return _json(_capabilities());
        case '/api/v1/tools/jobs':
          if (request.method == 'POST') {
            enqueued = jsonDecode(request.body) as Map<String, dynamic>;
            return _json({
              'jobs': [
                {
                  'id': 'tool-1',
                  'kind': 'convert',
                  'status': 'queued',
                  'input': r'D:\Music\one.flac',
                },
              ],
            });
          }
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    final tools = await _pumpToolbox(tester, client);
    tools.openToolbox(paths: [r'D:\Music\one.flac'], tab: 0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('320k MP3（入库）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('默认输出到音乐库 Toolbox'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('开始转换 1 个文件'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始转换 1 个文件'));
    for (var i = 0; i < 10 && enqueued == null; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(enqueued, isNotNull);
    expect(enqueued!['kind'], 'convert');
    expect(enqueued!['inputs'], [r'D:\Music\one.flac']);
    expect(enqueued!['outputDir'], r'D:\Music\Toolbox');
    final options = enqueued!['options'] as Map<String, dynamic>;
    expect(options['format'], 'mp3');
    expect(options['bitrateKbps'], 320);
    expect(options['channels'], 'keep');
  });

  testWidgets('saving the current conversion settings adds a custom preset', (
    tester,
  ) async {
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          return _json(_capabilities());
        case '/api/v1/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    final tools = await _pumpToolbox(tester, client);
    await tester.tap(find.text('保存当前设置'));
    await tester.pumpAndSettle();
    expect(find.text('保存为预设'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '我的播客预设');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(tools.convertPresets.where((p) => p.custom), hasLength(1));
    expect(find.text('我的播客预设'), findsOneWidget);
    expect(find.textContaining('已保存预设「我的播客预设」'), findsOneWidget);
  });

  testWidgets('dropping audio routes to the current tool and reports ignores', (
    tester,
  ) async {
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          return _json(_capabilities());
        case '/api/v1/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    final tools = await _pumpToolbox(tester, client);
    await tester.tap(find.text('编码修复'));
    await tester.pumpAndSettle();

    final target = tester.widget<DropTarget>(find.byType(DropTarget));
    target.onDragDone!(
      DropDoneDetails(
        files: [
          DropItemFile(r'D:\Music\dropped.mp3'),
          DropItemFile(r'D:\Music\notes.txt'),
        ],
        localPosition: Offset.zero,
        globalPosition: Offset.zero,
      ),
    );
    await tester.pumpAndSettle();

    expect(tools.openRequest?.tab, 1);
    expect(tools.openRequest?.paths, [r'D:\Music\dropped.mp3']);
    expect(find.text('已选择 1 个文件'), findsOneWidget);
    expect(find.textContaining('已忽略 1 个不支持的文件'), findsOneWidget);
  });

  testWidgets('dropping a video opens the extractor and inspects it', (
    tester,
  ) async {
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          return _json(_capabilities());
        case '/api/v1/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        case '/api/v1/tools/inspect':
          return _json({
            'path': r'D:\Music\clip.mp4',
            'title': 'clip',
            'durationMs': 30000,
            'audioTracks': [
              {'index': 0, 'codec': 'aac', 'channels': 2},
            ],
          });
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    final tools = await _pumpToolbox(tester, client);
    final target = tester.widget<DropTarget>(find.byType(DropTarget));
    target.onDragDone!(
      DropDoneDetails(
        files: [DropItemFile(r'D:\Music\clip.mp4')],
        localPosition: Offset.zero,
        globalPosition: Offset.zero,
      ),
    );
    await tester.pumpAndSettle();

    expect(tools.openRequest?.tab, 3);
    expect(find.text('视频文件'), findsOneWidget);
    expect(find.text('音轨 1 · aac · 立体声'), findsOneWidget);
  });

  testWidgets('phone shell toolbox uses platform codecs and selects M4A', (
    tester,
  ) async {
    Map<String, dynamic>? enqueued;
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/api/v1/tools/capabilities':
          return _json(_platformCapabilities());
        case '/api/v1/tools/jobs':
          if (request.method == 'POST') {
            enqueued = jsonDecode(request.body) as Map<String, dynamic>;
            final options = enqueued!['options'] as Map<String, dynamic>;
            return _json({
              'jobs': [
                {
                  'id': 'tool-phone-1',
                  'kind': 'convert',
                  'status': 'queued',
                  'progress': 0,
                  'input': '/tmp/tone.mp3',
                  'outputDir': '/storage/Music/Soundisle/Toolbox',
                  'options': options,
                },
              ],
            }, 202);
          }
          return _json({'jobs': <Object>[]});
        case '/api/v1/tools/repairs':
          return _json({'records': <Object>[]});
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    final tools = await _pumpToolbox(
      tester,
      client,
      size: const Size(390, 844),
    );
    tools.openToolbox(paths: const ['/tmp/tone.mp3'], tab: 0);
    await tester.pumpAndSettle();

    expect(find.byType(PageMiniPlayer), findsNothing);
    expect(find.text('工具'), findsOneWidget);
    expect(find.textContaining('平台编解码器 · Android 15'), findsOneWidget);
    expect(find.text('M4A (AAC)'), findsOneWidget);
    expect(find.text('WAV'), findsOneWidget);
    expect(find.textContaining('tone.mp3'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.textContaining('开始转换'),
      250,
      scrollable: find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.ensureVisible(find.textContaining('开始转换'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('开始转换'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(enqueued, isNotNull);
    expect((enqueued!['options'] as Map<String, dynamic>)['format'], 'm4a');
    expect(tester.takeException(), isNull);
  });
}
