import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_state.dart';
import '../../../core/platform_actions.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'settings_widgets.dart';

/// 音乐库与下载：落盘位置、命名规则与扫描范围。
class LibrarySection extends StatefulWidget {
  const LibrarySection({super.key});

  @override
  State<LibrarySection> createState() => _LibrarySectionState();
}

class _LibrarySectionState extends State<LibrarySection> {
  bool _scanning = false;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final settings = app.settings;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsPaneHeader(
          title: '音乐库与下载',
          subtitle: '新下载存到哪里、怎么命名，以及本地音乐库的扫描范围。',
        ),
        const SizedBox(height: 18),
        SettingsSectionCard(
          title: '下载',
          subtitle: '下载目录同时作为本地音乐库自动扫描',
          children: [
            SettingsRow(
              title: '下载目录',
              subtitle: settings.downloadDir.isEmpty ? '尚未设置' : settings.downloadDir,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (canOpenDirectories)
                    IconButton(
                      tooltip: '在文件管理器中打开',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      onPressed: () => openInFileManager(context, settings.downloadDir),
                    ),
                  Icon(Icons.chevron_right_rounded, size: 17, color: context.neutral(0.32)),
                ],
              ),
              onTap: () async {
                final value = await _chooseDownloadDir(context, app);
                if (value == null || value.trim().isEmpty) return;
                await _updateSettings(app, downloadDir: value.trim());
              },
            ),
            SettingsRow(
              title: '文件命名',
              subtitle: '可用变量：{artist} 歌手、{name} 歌名、{album} 专辑、{source} 平台',
              trailing: SettingsValue(text: settings.filenameTemplate),
              onTap: () async {
                final value = await _askText(
                  context,
                  '文件命名模板',
                  settings.filenameTemplate,
                  hint: '例如 {artist} - {name}',
                );
                if (value == null || value.trim().isEmpty) return;
                await app.setFilenameTemplate(value.trim());
                if (context.mounted) showAppSnack(context, '已保存');
              },
            ),
          ],
        ),
        SettingsSectionCard(
          title: '歌词与封面',
          subtitle: '缓存在应用数据目录，音乐目录默认保持只有音频',
          children: [
            SettingsSwitchRow(
              title: '保存歌词与封面',
              subtitle: '播放时顺带获取，下次离线也能看到',
              value: settings.embedLyrics,
              onChanged: (value) async {
                await app.setSaveLyrics(value);
                if (context.mounted) showAppSnack(context, '已保存');
              },
            ),
            SettingsSwitchRow(
              title: '同时导出到音乐目录',
              subtitle: settings.embedLyrics
                  ? '为其他播放器保留 .lrc 与 .cover 文件'
                  : '先打开上一项「保存歌词与封面」',
              value: settings.exportAssetsToSongFolder,
              onChanged: settings.embedLyrics
                  ? (value) async {
                      await app.setExportAssetsToSongFolder(value);
                      if (context.mounted) showAppSnack(context, '已保存');
                    }
                  : null,
            ),
          ],
        ),
        SettingsSectionCard(
          title: '本地音乐库',
          subtitle: '来自下载目录、系统音乐文件夹与手动添加的目录',
          children: [
            SettingsRow(
              title: '已收录',
              subtitle: app.ready ? '换设备或换目录后可以手动重新扫描' : '正在读取音乐库…',
              trailing: Text(
                '${app.localSongs.length} 首',
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.5)),
              ),
            ),
            for (final dir in settings.musicDirs)
              SettingsRow(
                title: dir,
                subtitle: '自定义扫描目录',
                trailing: IconButton(
                  tooltip: '移除此目录',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  onPressed: () async {
                    final next = List<String>.of(settings.musicDirs)..remove(dir);
                    await _updateSettings(app, musicDirs: next);
                  },
                ),
              ),
            SettingsRow(
              title: '添加扫描目录',
              subtitle: '曲库存放在其他位置时添加到这里',
              trailing: const SettingsValue(text: '添加'),
              onTap: () async {
                final value = await _chooseMusicDir(context, app);
                if (value == null || value.trim().isEmpty) return;
                final next = List<String>.of(settings.musicDirs)
                  ..add(value.trim());
                await _updateSettings(app, musicDirs: next);
                if (context.mounted) showAppSnack(context, '已添加，开始重新扫描');
                if (context.mounted) await app.rescanLibrary();
              },
            ),
            SettingsRow(
              title: '重新扫描',
              subtitle: '扫描所有已配置目录，新增与删除的文件会同步到列表',
              trailing: _scanning
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const SettingsValue(text: '开始扫描'),
              onTap: _scanning
                  ? null
                  : () async {
                      setState(() => _scanning = true);
                      try {
                        await app.rescanLibrary();
                        if (context.mounted) {
                          showAppSnack(context, '扫描完成，共 ${app.localSongs.length} 首');
                        }
                      } catch (error) {
                        if (context.mounted) showAppSnack(context, '$error');
                      } finally {
                        if (mounted) setState(() => _scanning = false);
                      }
                    },
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Future<String?> _chooseDownloadDir(BuildContext context, AppState app) async {
    final current = app.settings.downloadDir.trim();
    if (canOpenDirectories) {
      try {
        return await getDirectoryPath(
          initialDirectory: current.isEmpty ? null : current,
          confirmButtonText: '选择此文件夹',
        );
      } catch (_) {
        // Fall back to typing the path when the native dialog is unavailable.
      }
    }
    if (!context.mounted) return null;
    return _askText(
      context,
      '下载目录',
      current,
      description: '新下载会保存到这里，这个目录也会作为本地音乐库自动扫描。',
    );
  }

  Future<String?> _chooseMusicDir(BuildContext context, AppState app) async {
    if (canOpenDirectories) {
      try {
        return await getDirectoryPath(
          initialDirectory: null,
          confirmButtonText: '选择此文件夹',
        );
      } catch (_) {
        // Fall back to typing the path when the native dialog is unavailable.
      }
    }
    if (!context.mounted) return null;
    return _askText(
      context,
      '添加扫描目录',
      '',
      description: '这个目录会加入本地音乐库的扫描范围。',
    );
  }

  Future<void> _updateSettings(
    AppState app, {
    String? downloadDir,
    List<String>? musicDirs,
  }) async {
    final api = context.read<ApiClient>();
    try {
      await api.updateSettings({
        'downloadDir': downloadDir ?? app.settings.downloadDir,
        'filenameTemplate': app.settings.filenameTemplate,
        'embedLyrics': app.settings.embedLyrics,
        'exportAssetsToSongFolder': app.settings.exportAssetsToSongFolder,
        'assetCacheDir': app.settings.assetCacheDir,
        'loudnessMode': app.settings.loudnessMode,
        'loudnessTargetLufs': app.settings.loudnessTarget,
        'defaultSearchSources': app.defaultSources,
        'preferredQuality': 'best',
        'themeMode': app.settings.themeMode,
        'musicDirs': musicDirs ?? app.settings.musicDirs,
      });
      await app.initialize();
      if (mounted) showAppSnack(context, '已保存');
    } catch (error) {
      if (mounted) showAppSnack(context, '$error');
    }
  }

  Future<String?> _askText(
    BuildContext context,
    String title,
    String initial, {
    String? hint,
    String? description,
  }) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (description != null) ...[
              Text(description, style: const TextStyle(fontSize: 12, height: 1.5)),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(hintText: hint),
              onSubmitted: (value) => Navigator.pop(context, value),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }
}