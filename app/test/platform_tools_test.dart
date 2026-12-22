import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/platform_tool_worker.dart';
import 'package:soundisle/core/platform_tools.dart';
import 'package:soundisle/core/tool_models.dart';

http.Response _response(Object value, [int status = 200]) => http.Response(
  jsonEncode(value),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _job({
  String status = 'queued',
  double progress = 0,
  bool cancelRequested = false,
  String output = '',
  String error = '',
  String errorKind = '',
}) => {
  'id': 'tool-1',
  'kind': 'convert',
  'status': status,
  'progress': progress,
  'input': 'input.mp4',
  'outputDir': 'out',
  'options': {'format': 'm4a', 'bitrateKbps': 128},
  'cancelRequested': cancelRequested,
  if (output.isNotEmpty) 'output': output,
  if (error.isNotEmpty) 'error': error,
  if (errorKind.isNotEmpty) 'errorKind': errorKind,
};

Map<String, dynamic> _platformCaps() => {
  'available': true,
  'engine': 'platform',
  'platform': 'android',
  'engineVersion': 'Android 15 (API 35)',
  'ffmpegAvailable': false,
  'outputFormats': [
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
    {'ext': 'mp4', 'kind': 'video', 'available': true},
  ],
  'defaultOutputDir': 'out/Toolbox',
  'message': '平台编解码器',
};

class _FakeBridge implements PlatformToolBridge {
  _FakeBridge({
    this.outputFile,
    this.failure,
    this.waitForCancel = false,
    this.onExecute,
  });

  final String? outputFile;
  final PlatformToolsException? failure;
  final bool waitForCancel;
  final void Function(String outputPath)? onExecute;
  bool cancelCalled = false;
  bool disposed = false;
  Completer<void> canceled = Completer<void>();
  bool capabilityCalled = false;

  @override
  Future<Map<String, dynamic>?> capabilities() async {
    capabilityCalled = true;
    return _platformCaps();
  }

  @override
  Future<ToolMediaInfo> inspect(String path) async => ToolMediaInfo(
    path: path,
    durationMs: 1000,
    audioTracks: const [ToolAudioTrack(index: 0, channels: 2, codec: 'aac')],
  );

  @override
  Future<String> stageInput(String path) async => path;

  @override
  Future<List<String>> execute({
    required String id,
    required String kind,
    required String input,
    required String outputPath,
    required Map<String, dynamic> options,
    void Function(double progress)? onProgress,
  }) async {
    onProgress?.call(0.4);
    if (waitForCancel) {
      await canceled.future.timeout(const Duration(seconds: 5));
      throw PlatformToolsException('canceled', '已取消');
    }
    if (failure != null) throw failure!;
    if (outputFile != null) {
      File(outputFile!).parent.createSync(recursive: true);
      File(outputFile!).writeAsStringSync('encoded output');
    }
    onExecute?.call(outputPath);
    return ['平台编解码器不写入标题与内嵌封面标签'];
  }

  @override
  Future<void> cancel(String id) async {
    cancelCalled = true;
    if (!canceled.isCompleted) canceled.complete();
  }

  @override
  void dispose() {
    disposed = true;
  }
}

void main() {
  test('platform capability JSON exposes engine identity and availability', () {
    final caps = ToolCapabilities.fromJson(_platformCaps());
    expect(caps.available, isTrue);
    expect(caps.isPlatform, isTrue);
    expect(caps.engineLabel, '平台编解码器');
    expect(caps.engineDetail, contains('Android'));
    expect(caps.engineDetail, contains('Android 15'));
    expect(caps.output('m4a')?.available, isTrue);
    expect(caps.output('mp3'), isNull);

    // Older cores without the additive fields keep ffmpeg-based behavior.
    final legacy = ToolCapabilities.fromJson({
      'ffmpegAvailable': true,
      'ffmpegSource': 'bundled',
      'ffmpegVersion': '9.0',
    });
    expect(legacy.available, isTrue);
    expect(legacy.engine, 'ffmpeg');
    expect(legacy.isPlatform, isFalse);
    expect(legacy.usesBundledFFmpeg, isTrue);
  });

  test(
    'platform worker registers, claims, reports progress and completes',
    () async {
      final dir = Directory.systemTemp.createTempSync('soundisle-worker-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final output = '${dir.path}${Platform.pathSeparator}out.m4a';
      final bridge = _FakeBridge(outputFile: output);
      final completed = Completer<void>();
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        final path = request.url.path;
        if (path == '/api/v1/tools/runtime') {
          return _response(_platformCaps());
        }
        if (path == '/api/v1/tools/jobs/next') {
          final claimed = requests
              .where((r) => r.contains('/jobs/next'))
              .length;
          if (claimed > 1) return _response({'job': null});
          return _response({'job': _job(), 'outputPath': output});
        }
        if (path == '/api/v1/tools/jobs/tool-1') {
          return _response(_job(status: 'running'));
        }
        if (path == '/api/v1/tools/jobs/tool-1/progress') {
          return _response(_job(status: 'running', progress: 0.4));
        }
        if (path == '/api/v1/tools/jobs/tool-1/complete') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (!completed.isCompleted) completed.complete();
          return _response(
            _job(status: 'done', progress: 1, output: body['output'] as String),
          );
        }
        return _response({'error': 'not found'}, 404);
      });
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:1',
        token: 'test',
        client: client,
      );
      final worker = PlatformToolWorker(
        api: api,
        bridge: bridge,
        pollInterval: const Duration(milliseconds: 10),
      );
      worker.start();
      await completed.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      worker.dispose();

      expect(bridge.capabilityCalled, isTrue);
      expect(bridge.disposed, isTrue);
      expect(File(output).existsSync(), isTrue);
      expect(requests, contains('POST /api/v1/tools/runtime'));
      expect(requests, contains('POST /api/v1/tools/jobs/next'));
      expect(requests, contains('POST /api/v1/tools/jobs/tool-1/progress'));
      expect(requests, contains('POST /api/v1/tools/jobs/tool-1/complete'));
    },
  );

  test(
    'platform worker reports native failures and removes partial output',
    () async {
      final dir = Directory.systemTemp.createTempSync('soundisle-worker-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final output = '${dir.path}${Platform.pathSeparator}partial.m4a';
      final bridge = _FakeBridge(
        outputFile: output,
        failure: PlatformToolsException('unsupported', '设备缺少 AAC 编码器'),
        onExecute: (_) {
          File(output).writeAsStringSync('partial');
        },
      );
      // Pre-create a partial output to verify the worker cleans it before failing.
      File(output).writeAsStringSync('partial');
      final failed = Completer<Map<String, dynamic>>();
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/tools/runtime') return _response(_platformCaps());
        if (path == '/api/v1/tools/jobs/next') {
          return _response({'job': _job(), 'outputPath': output});
        }
        if (path == '/api/v1/tools/jobs/tool-1') {
          return _response(_job(status: 'running'));
        }
        if (path == '/api/v1/tools/jobs/tool-1/fail') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (!failed.isCompleted) failed.complete(body);
          return _response(
            _job(
              status: 'failed',
              errorKind: '${body['errorKind']}',
              error: '${body['error']}',
            ),
          );
        }
        return _response({'error': 'not found'}, 404);
      });
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:1',
        token: 'test',
        client: client,
      );
      final worker = PlatformToolWorker(
        api: api,
        bridge: bridge,
        pollInterval: const Duration(milliseconds: 10),
      );
      worker.start();
      final report = await failed.future.timeout(const Duration(seconds: 5));
      worker.dispose();
      expect(report['errorKind'], 'unsupported');
      expect('${report['error']}', contains('AAC'));
      expect(File(output).existsSync(), isFalse);
    },
  );

  test(
    'platform worker observes cancelRequested and cancels native work',
    () async {
      final dir = Directory.systemTemp.createTempSync('soundisle-worker-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final output = '${dir.path}${Platform.pathSeparator}cancel.m4a';
      final bridge = _FakeBridge(outputFile: output, waitForCancel: true);
      final failed = Completer<Map<String, dynamic>>();
      var progressCalls = 0;
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/tools/runtime') return _response(_platformCaps());
        if (path == '/api/v1/tools/jobs/next') {
          return _response({'job': _job(), 'outputPath': output});
        }
        if (path == '/api/v1/tools/jobs/tool-1/progress') {
          progressCalls++;
          return _response(_job(status: 'running', cancelRequested: true));
        }
        if (path == '/api/v1/tools/jobs/tool-1') {
          return _response(_job(status: 'running', cancelRequested: true));
        }
        if (path == '/api/v1/tools/jobs/tool-1/fail') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          if (!failed.isCompleted) failed.complete(body);
          return _response(
            _job(status: 'canceled', errorKind: 'canceled', error: '已取消'),
          );
        }
        return _response({'error': 'not found'}, 404);
      });
      final api = ApiClient(
        baseUrl: 'http://127.0.0.1:1',
        token: 'test',
        client: client,
      );
      final worker = PlatformToolWorker(
        api: api,
        bridge: bridge,
        pollInterval: const Duration(milliseconds: 10),
      );
      worker.start();
      final report = await failed.future.timeout(const Duration(seconds: 6));
      worker.dispose();
      expect(progressCalls, greaterThan(0));
      expect(bridge.cancelCalled, isTrue);
      expect(report['errorKind'], 'canceled');
    },
  );
}
