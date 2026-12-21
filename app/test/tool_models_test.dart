import 'package:flutter_test/flutter_test.dart';
import 'package:soundisle/core/tool_models.dart';
import 'package:soundisle/ui/pages/toolbox/toolbox_common.dart';

void main() {
  test('capabilities parse formats and decodability', () {
    final caps = ToolCapabilities.fromJson({
      'ffmpegAvailable': true,
      'ffmpegSource': 'bundled',
      'ffmpegVersion': '9.0.2',
      'ffprobePath': '/app/ffmpeg/bin/ffprobe',
      'ffprobeSource': 'bundled',
      'defaultOutputDir': 'D:/Music/Toolbox',
      'outputFormats': [
        {
          'id': 'mp3',
          'label': 'MP3',
          'lossy': true,
          'supportsCover': true,
          'available': true,
        },
        {
          'id': 'wav',
          'label': 'WAV',
          'available': false,
          'reason': '缺少 pcm_s16le 编码器',
        },
      ],
      'inputFormats': [
        {'ext': 'flac', 'kind': 'audio', 'available': true},
        {'ext': 'wma', 'kind': 'audio', 'available': false, 'reason': '无法解码'},
      ],
    });

    expect(caps.ffmpegAvailable, isTrue);
    expect(caps.usesBundledFFmpeg, isTrue);
    expect(caps.ffmpegSourceLabel, '内置 ffmpeg');
    expect(caps.ffprobeSource, 'bundled');
    expect(caps.output('mp3')!.lossy, isTrue);
    expect(caps.output('wav')!.available, isFalse);
    expect(caps.output('wav')!.reason, contains('编码器'));
    expect(caps.output('ogg'), isNull);
    expect(caps.canDecode('.FLAC'), isTrue);
    expect(caps.canDecode('wma'), isFalse);
    expect(
      caps.canDecode('ape'),
      isFalse,
      reason: 'unknown exts are not usable',
    );
  });

  test('job keeps provider-facing fields and exposes its state', () {
    final job = ToolJob.fromJson({
      'id': 'tool-1',
      'kind': 'convert',
      'status': 'failed',
      'progress': 0.4,
      'error': '输入文件损坏',
      'errorKind': 'corrupt',
      'input': r'D:\Music\断桥.mp3',
      'outputDir': r'D:\Music\Toolbox',
      'output': '',
      'notes': ['M4A 不支持内嵌封面，已省略封面'],
      'createdAt': '2026-12-21T10:00:00Z',
    });

    expect(job.fileName, '断桥.mp3');
    expect(job.isActive, isFalse);
    expect(job.canRetry, isTrue);
    expect(job.progress, closeTo(0.4, 1e-9));
    expect(job.notes.single, contains('封面'));
    expect(job.createdAt, isNotNull);
    expect(toolErrorKindLabel(job.errorKind), contains('损坏'));
  });

  test('media info and enqueue results parse track lists and refusals', () {
    final media = ToolMediaInfo.fromJson({
      'path': '/v/a.mkv',
      'title': '演唱会',
      'durationMs': 183000,
      'audioTracks': [
        {'index': 0, 'codec': 'aac', 'channels': 2},
        {'index': 1, 'codec': 'opus', 'channels': 6, 'language': 'jpn'},
      ],
    });
    expect(media.audioTracks, hasLength(2));
    expect(media.audioTracks[1].language, 'jpn');

    final result = ToolEnqueueResult.fromJson({
      'jobs': <Map<String, dynamic>>[],
      'rejected': [
        {'input': 'x.wma', 'reason': '当前 ffmpeg 无法解码该音频格式'},
      ],
    });
    expect(result.jobs, isEmpty);
    expect(result.rejected.single.reason, contains('无法解码'));
  });

  test('repair plan keeps skipped rows and counts pending work', () {
    final plan = RepairPlan.fromJson({
      'changes': [
        {
          'op': 'rename',
          'path': 'a',
          'before': '¶ÏÇÅ.mp3',
          'after': '断桥残雪.mp3',
          'target': 'b',
        },
        {'op': 'rename', 'path': 'c', 'skipped': true, 'reason': '目标文件名已存在'},
      ],
      'pending': 1,
      'conflicts': 1,
      'aborted': false,
    });
    expect(plan.changes.last.skipped, isTrue);
    expect(plan.pending, 1);
    expect(plan.conflicts, 1);
    expect(plan.aborted, isFalse);
  });

  test('clock fields round-trip mm:ss.mmm', () {
    expect(formatClock(62345), '01:02.345');
    expect(parseClock('01:02.345'), 62345);
    expect(parseClock('1:02'), 62000);
    expect(parseClock('12.5'), 12500);
    expect(parseClock(''), isNull);
    expect(parseClock('abc'), isNull);
    expect(parseClock('1:2:3'), isNull);
    expect(parseClock('-4'), isNull);
  });

  test('output names use the source stem', () {
    expect(baseStem(r'D:\Music\断桥.flac'), '断桥');
    expect(baseStem('.hidden'), '.hidden');
    expect(fileExtOf('a.B.MP3'), 'mp3');
  });
}
