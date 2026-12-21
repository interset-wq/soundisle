import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soundisle/core/api_client.dart';
import 'package:soundisle/core/tool_presets.dart';
import 'package:soundisle/core/tools_service.dart';
import 'package:soundisle/ui/pages/toolbox/toolbox_common.dart';

void main() {
  test('built-in presets include the library MP3 recipe', () {
    final preset = builtinConvertPresets.firstWhere(
      (item) => item.id == 'mp3-320-library',
    );
    expect(preset.format, 'mp3');
    expect(preset.bitrateKbps, 320);
    expect(preset.outputDir, isEmpty, reason: 'empty uses the library Toolbox folder');
    expect(preset.name, contains('MP3'));
  });

  test('drop planning routes files by kind and current tab', () {
    final converted = planToolDrop([
      r'D:\Music\a.flac',
      r'D:\Music\b.mp3',
      r'D:\Music\a.flac',
      r'D:\Music\readme.txt',
    ], 0);
    expect(converted.tab, 0);
    expect(converted.paths, [r'D:\Music\a.flac', r'D:\Music\b.mp3']);
    expect(converted.unsupported, 1);

    final repaired = planToolDrop([r'D:\Music\a.mp3'], 1);
    expect(repaired.tab, 1);
    final trimmed = planToolDrop([r'D:\Music\a.mp3'], 2);
    expect(trimmed.tab, 2);
    final fromJobs = planToolDrop([r'D:\Music\a.mp3'], 4);
    expect(fromJobs.tab, 0);

    final video = planToolDrop([
      r'D:\Music\clip.mp4',
      r'D:\Music\other.mkv',
    ], 0);
    expect(video.tab, 3);
    expect(video.paths, [r'D:\Music\clip.mp4']);
    expect(video.extraVideos, 1);

    final mixed = planToolDrop([
      r'D:\Music\clip.mp4',
      r'D:\Music\a.mp3',
    ], 0);
    expect(mixed.tab, 0);
    expect(mixed.paths, [r'D:\Music\a.mp3']);
    expect(mixed.ignoredVideos, 1);

    final empty = planToolDrop([r'D:\Music\readme.txt'], 0);
    expect(empty.isEmpty, isTrue);
    expect(empty.unsupported, 1);
  });

  test('custom presets persist across ToolsService instances', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient(
      baseUrl: 'http://127.0.0.1:1',
      token: 'test',
      client: MockClient((_) async => http.Response('{}', 200)),
    );
    final first = ToolsService(api);
    addTearDown(first.dispose);
    await first.ensurePresetsLoaded();
    final saved = await first.saveConvertPreset(
      name: '我的播客',
      format: 'm4a',
      bitrateKbps: 128,
      sampleRate: 44100,
      channels: 'mono',
      outputDir: r'D:\Podcast',
    );
    expect(saved.custom, isTrue);
    expect(first.convertPresets.where((p) => p.custom), hasLength(1));

    final second = ToolsService(api);
    addTearDown(second.dispose);
    await second.ensurePresetsLoaded();
    final loaded = second.convertPresets.firstWhere((p) => p.id == saved.id);
    expect(loaded.name, '我的播客');
    expect(loaded.format, 'm4a');
    expect(loaded.outputDir, r'D:\Podcast');

    await second.deleteConvertPreset(saved.id);
    expect(second.convertPresets.where((p) => p.custom), isEmpty);
  });
}
