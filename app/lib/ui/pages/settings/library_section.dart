import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_state.dart';
import '../../../core/local_import.dart';
import '../../../core/models.dart';
import '../../../core/platform_actions.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/download_quality_sheet.dart';
import 'settings_nav.dart';
import 'settings_widgets.dart';

/// 音乐库与下载：落盘位置、音质、命名规则与扫描范围。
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
          icon: Icons.folder_copy_outlined,
          title: '音乐库与下载',
          subtitle: '新下载存到哪里、怎么命名、下载什么音质，以及本地音乐库的扫描范围。',
        ),
        const SizedBox(height: 4),
        SettingsAnchor(
          id: 'download_dir',
          child: SettingsSectionCard(
            icon: Icons.download_rounded,
            title: '下载',
            subtitle: '下载目录同时作为本地音乐库自动扫描',
            children: [
              SettingsRow(
                title: '下载目录',
                subtitle: settings.downloadDir.isEmpty
                    ? '尚未设置，使用系统默认位置'
                    : settings.downloadDir,
                leading: const SettingsGlyph(icon: Icons.folder_rounded),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (canOpenDirectories)
                      IconButton(
                        tooltip: '在文件管理器中打开',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        onPressed: () =>
                            openInFileManager(context, settings.downloadDir),
                      ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: context.neutral(0.34),
                    ),
                  ],
                ),
                onTap: () async {
                  final value = await _chooseDownloadDir(context, app);
                  if (value == null || value.trim().isEmpty) return;
                  await _updateSettings(app, downloadDir: value.trim());
                },
              ),
              SettingsAnchor(
                id: 'download_quality',
                child: SettingsRow(
                  title: '下载音质',
                  subtitle:
                      '${qualityProfileLabel(settings.downloadProfile)}：'
                      '${qualityProfileSummary(settings.downloadProfile)}'
                      '${settings.preferredFormat.isEmpty ? ' · 默认格式任意' : ' · 目标格式 ${settings.preferredFormat.toUpperCase()}'}',
                  leading: const SettingsGlyph(
                    icon: Icons.high_quality_outlined,
                  ),
                  trailing: SettingsValue(
                    text: qualityProfileLabel(settings.downloadProfile),
                  ),
                  onTap: () async {
                    final choice = await showDownloadQualitySheet(
                      context,
                      initialProfile: settings.downloadProfile,
                      initialFormat: settings.preferredFormat,
                    );
                    if (choice == null) return;
                    await app.setDownloadProfile(choice.profile);
                    await app.setPreferredFormat(choice.format);
                    if (context.mounted) {
                      showAppSnack(
                        context,
                        '下载音质已更新为 ${qualityProfileLabel(choice.profile)}'
                        '${choice.format.isEmpty ? '' : ' · ${choice.format.toUpperCase()}'}',
                      );
                    }
                  },
                ),
              ),
              SettingsAnchor(
                id: 'download_tier',
                child: SettingsRow(
                  title: '默认下载版本',
                  subtitle: settings.downloadTier.isEmpty
                      ? '未指定：每次按品质偏好自动选择，也可在下载弹窗中勾选记住所选版本'
                      : '${downloadTierLabel(settings.downloadTier)}（精确档位，优先于品质偏好与格式）',
                  leading: const SettingsGlyph(icon: Icons.bookmark_rounded),
                  trailing: settings.downloadTier.isEmpty
                      ? const SettingsValue(text: '自动')
                      : TextButton(
                          onPressed: () async {
                            await app.setDownloadTier('');
                            if (context.mounted) {
                              showAppSnack(context, '已清除默认下载版本');
                            }
                          },
                          child: const Text('清除'),
                        ),
                ),
              ),
              SettingsAnchor(
                id: 'filename_template',
                child: SettingsRow(
                  title: '文件命名',
                  subtitle: '可用变量：{artist} 歌手、{name} 歌名、{album} 专辑、{source} 平台',
                  leading: const SettingsGlyph(icon: Icons.edit_note_rounded),
                  trailing: SettingsValue(text: settings.filenameTemplate),
                  onTap: () async {
                    final value = await _askText(
                      context,
                      '文件命名模板',
                      settings.filenameTemplate,
                      hint: '例如 {artist} - {name}',
                      description:
                          '保存时会预览实际文件名。可用变量：{artist}、{name}、{album}、{source}。',
                    );
                    if (value == null || value.trim().isEmpty) return;
                    await app.setFilenameTemplate(value.trim());
                    if (context.mounted) showAppSnack(context, '已保存');
                  },
                ),
              ),
            ],
          ),
        ),
        SettingsAnchor(
          id: 'lyrics_cache',
          child: SettingsSectionCard(
            icon: Icons.lyrics_outlined,
            title: '歌词与封面',
            subtitle: '缓存在应用数据目录，音乐目录默认保持只有音频',
            children: [
              SettingsSwitchRow(
                title: '保存歌词与封面',
                subtitle: '播放时顺带获取，下次离线也能看到',
                leading: const SettingsGlyph(icon: Icons.image_outlined),
                value: settings.embedLyrics,
                onChanged: (value) async {
                  await app.setSaveLyrics(value);
                  if (context.mounted) showAppSnack(context, '已保存');
                },
              ),
              SettingsAnchor(
                id: 'export_assets',
                child: SettingsSwitchRow(
                  title: '同时导出到音乐目录',
                  subtitle: settings.embedLyrics
                      ? '为其他播放器保留 .lrc 与 .cover 文件'
                      : '先打开上一项「保存歌词与封面」',
                  leading: const SettingsGlyph(
                    icon: Icons.drive_file_move_outline,
                  ),
                  value: settings.exportAssetsToSongFolder,
                  onChanged: settings.embedLyrics
                      ? (value) async {
                          await app.setExportAssetsToSongFolder(value);
                          if (context.mounted) showAppSnack(context, '已保存');
                        }
                      : null,
                ),
              ),
            ],
          ),
        ),
        SettingsAnchor(
          id: 'music_dirs',
          child: SettingsSectionCard(
            icon: Icons.library_music_rounded,
            title: '本地音乐库',
            subtitle: '来自下载目录、系统音乐文件夹与手动添加的目录',
            action: SettingsBadge(
              label: '${app.localSongs.length} 首',
              tone: SettingsBadgeTone.accent,
            ),
            children: [
              SettingsRow(
                title: '已收录',
                subtitle: app.ready
                    ? '下载目录与系统音乐文件夹自动扫描，换设备后可手动重新扫描'
                    : '正在读取音乐库…',
                leading: const SettingsGlyph(icon: Icons.library_music_rounded),
              ),
              if (LocalAudioImport.supported)
                SettingsRow(
                  title: '从设备导入音乐',
                  subtitle: '选择手机或平板中的音频文件，复制到曲库并立即扫描',
                  leading: const SettingsGlyph(icon: Icons.upload_file_rounded),
                  trailing: app.importingLocalAudio
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const SettingsValue(text: '导入'),
                  onTap: app.importingLocalAudio
                      ? null
                      : () async {
                          try {
                            final summary = await app.importLocalAudioFiles();
                            if (!context.mounted || summary == null) return;
                            showAppSnack(context, summary.message);
                          } catch (error) {
                            if (context.mounted) {
                              showAppSnack(context, '导入失败：$error');
                            }
                          }
                        },
                ),
              for (final dir in settings.musicDirs)
                SettingsRow(
                  title: dir,
                  subtitle: '自定义扫描目录',
                  leading: const SettingsGlyph(icon: Icons.folder_outlined),
                  trailing: IconButton(
                    tooltip: '移除此目录',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    onPressed: () async {
                      final next = List<String>.of(settings.musicDirs)
                        ..remove(dir);
                      await _updateSettings(app, musicDirs: next);
                    },
                  ),
                ),
              SettingsRow(
                title: '添加扫描目录',
                subtitle: '曲库存放在其他位置时添加到这里',
                leading: const SettingsGlyph(
                  icon: Icons.create_new_folder_outlined,
                ),
                trailing: const SettingsValue(text: '添加'),
                onTap: () async {
                  final value = await _chooseMusicDir(context, app);
                  if (value == null || value.trim().isEmpty) return;
                  final next = List<String>.of(settings.musicDirs)
                    ..add(value.trim());
                  await _updateSettings(app, musicDirs: next);
                  if (context.mounted) {
                    showAppSnack(context, '已添加，开始重新扫描');
                  }
                  if (context.mounted) await app.rescanLibrary();
                },
              ),
              SettingsRow(
                title: '重新扫描',
                subtitle: '扫描所有已配置目录，新增与删除的文件会同步到列表',
                leading: const SettingsGlyph(icon: Icons.refresh_rounded),
                trailing: _scanning
                    ? const SizedBox(
                        width: 16,
                        height: 16,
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
                            showAppSnack(
                              context,
                              '扫描完成，共 ${app.localSongs.length} 首',
                            );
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
    return _askText(context, '添加扫描目录', '', description: '这个目录会加入本地音乐库的扫描范围。');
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
        'preferredQuality': app.settings.preferredQuality,
        'downloadProfile': app.settings.downloadProfile,
        'preferredFormat': app.settings.preferredFormat,
        'playbackQuality': app.settings.playbackQuality,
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
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (description != null) ...[
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: context.neutral(0.58),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: controller,
                autofocus: true,
                decoration: InputDecoration(hintText: hint),
                onSubmitted: (value) => Navigator.pop(dialogContext, value),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }
}
