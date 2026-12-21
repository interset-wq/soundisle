import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/app_state.dart';
import 'package:soundisle/core/tools_service.dart';
import 'package:soundisle/ui/pages/toolbox_page.dart';
import 'package:soundisle/ui/theme.dart';

Map<String, dynamic> _capabilities() => {
  'ffmpegAvailable': true,
  'ffmpegVersion': '9.0.2',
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

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Future<ToolsService> _pumpToolbox(
  WidgetTester tester,
  http.Client client, {
  bool active = true,
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1400, 900);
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
  addTearDown(tools.dispose);
  // The shell starts the service and loads the queue before the page exists.
  await tools.refreshJobs();

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider.value(value: app),
        ChangeNotifierProvider.value(value: tools),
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
        case '/api/tools/capabilities':
          return _json(_capabilities());
        case '/api/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/tools/repairs':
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
    expect(find.text('开始转换'), findsOneWidget);
    expect(find.textContaining('无法检测 ffmpeg'), findsNothing);

    await tester.tap(find.text('编码修复'));
    await tester.pumpAndSettle();
    expect(find.text('选择要修复的歌曲'), findsOneWidget);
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
        case '/api/tools/capabilities':
          calls++;
          if (calls == 1) return first.future;
          return _json(_capabilities());
        case '/api/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/tools/repairs':
          return _json({'records': <Object>[]});
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    await _pumpToolbox(tester, client);
    expect(find.byType(LinearProgressIndicator), findsWidgets);
    expect(find.textContaining('无法检测 ffmpeg'), findsNothing);

    first.complete(_json({'error': 'ffprobe 不可用'}, 500));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法检测 ffmpeg'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('无法检测 ffmpeg'), findsNothing);
    expect(find.text('FLAC'), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('inactive toolbox stays unmounted and never probes', (
    tester,
  ) async {
    var calls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/api/tools/capabilities') calls++;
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
        case '/api/tools/capabilities':
          return _json(_capabilities());
        case '/api/tools/jobs':
          return _json({'jobs': <Object>[]});
        case '/api/tools/repairs':
          return _json({'records': <Object>[]});
        case '/api/tools/inspect':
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
}
