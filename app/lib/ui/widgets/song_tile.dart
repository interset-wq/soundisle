import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../../core/platform_actions.dart';
import '../../core/share_service.dart';
import '../pages/artist_page.dart';
import '../pages/playlist_page.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';
import 'download_version_sheet.dart';
import 'export_flow.dart';
import 'local_toolbox_sheet.dart';

import 'bilibili_meta_dialog.dart';
import 'song_table.dart' show formatBytes;
import 'local_assets_sheet.dart';
import 'player_route.dart';
import 'source_quality_sheet.dart';

class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.song,
    this.queue,
    this.index,
    this.onTap,
    this.showCover = true,
    this.showSource = true,
    this.dense = false,
    this.trailing,
    this.selected = false,
    this.playing = false,
    this.onLongPress,
  });

  final Song song;
  final List<Song>? queue;
  final int? index;
  final VoidCallback? onTap;
  final bool showCover;
  final bool showSource;
  final bool dense;
  final Widget? trailing;
  final bool selected;

  /// Shows an animated equaliser next to the title while this song is the one
  /// currently producing audio.
  final bool playing;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final api = app.api;
    final cover = api.coverUrl(song.cover, source: song.source);
    return Material(
      color: selected
          ? AppColors.accent.withValues(alpha: 0.12)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        hoverColor: Theme.of(context).colorScheme.surfaceContainerHigh
            .withValues(alpha: 0.55),
        onTap: () {
          HapticFeedback.selectionClick();
          (onTap ?? () => playSongList(context, queue ?? [song], index ?? 0))();
        },
        onLongPress: onLongPress == null
            ? null
            : () {
                HapticFeedback.mediumImpact();
                onLongPress!();
              },
        onSecondaryTap: () => showSongActions(context, song),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: 12,
            vertical: dense ? 7 : 9,
          ),
          child: Row(
            children: [
              if (showCover) ...[
                CoverArt(
                  url: cover,
                  size: dense ? 46 : 54,
                  radius: 13,
                  seed: song.displayName,
                ),
                const SizedBox(width: 13),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            song.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: dense ? 14 : 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                              color: selected ? AppColors.accent : null,
                            ),
                          ),
                        ),
                        if (song.isPreview) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFC857)
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '试听',
                              style: TextStyle(
                                fontSize: 8.5,
                                fontWeight: FontWeight.w800,
                                color:
                                    Theme.of(context).brightness ==
                                        Brightness.dark
                                    ? const Color(0xFFFFC857)
                                    : const Color(0xFF9A6700),
                              ),
                            ),
                          ),
                        ],
                        if (song.isVip) ...[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFC857)
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'VIP',
                              style: TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFFFC857),
                              ),
                            ),
                          ),
                        ],
                        if (playing) ...[
                          const SizedBox(width: 7),
                          const _PlayingBars(),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (showSource) ...[
                          SourceBadge(
                            name: app.sourceName(song.source),
                            dense: true,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            song.album.isEmpty
                                ? song.displayArtist
                                : '${song.displayArtist} · ${song.album}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: context.neutral(0.44),
                            ),
                          ),
                        ),
                        if (song.needsBilibiliMetadata) ...[
                          const SizedBox(width: 6),
                          Text(
                            '下载前需填写歌曲信息',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: AppColors.accent.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                        if (!dense && song.duration > 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            song.durationText,
                            style: TextStyle(
                              fontSize: 11,
                              color: context.neutral(0.42),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              trailing ??
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: context.neutral(0.45),
                    ),
                    onPressed: () => showSongActions(context, song),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayingBars extends StatefulWidget {
  const _PlayingBars();

  @override
  State<_PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<_PlayingBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 820),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 14,
      height: 13,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final phase = _controller.value * 2 * math.pi;
          final heights = <double>[
            5.5 + 6 * math.sin(phase).abs(),
            5.5 + 6 * math.sin(phase + 2.1).abs(),
            5.5 + 6 * math.sin(phase + 4.2).abs(),
          ];
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final height in heights)
                Container(
                  width: 2.5,
                  height: height,
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

Future<void> playSongList(
  BuildContext context,
  List<Song> songs,
  int index, {
  bool openPlayer = true,
}) async {
  if (songs.isEmpty) return;
  final player = context.read<PlayerController>();
  final app = context.read<AppState>();
  final safeIndex = index.clamp(0, songs.length - 1);
  // Start playback first so the player page has metadata to show immediately.
  await player.playSong(songs[safeIndex], queue: songs, startIndex: safeIndex);
  if (context.mounted && player.errorText != null) {
    showAppSnack(context, player.errorText!);
  }
  if (context.mounted && player.playInfo?.fallback == true) {
    showAppSnack(
      context,
      '原音源不可用，已自动切换到 ${app.sourceName(player.playInfo!.fallbackSource)}',
    );
  }
  if (context.mounted && player.playInfo?.preview == true) {
    showAppSnack(context, '当前为试听片段，登录或配置 Cookie 后可能获得完整歌曲');
  }
  app.refreshDownloads();
  if (openPlayer && app.tapSongOpensPlayer && context.mounted) {
    await openPlayerPage(context);
  }
}

Future<void> showSongActions(BuildContext context, Song song) async {
  final app = context.read<AppState>();
  final player = context.read<PlayerController>();
  // Keep the page context: the menu's own context is unmounted as soon as the
  // sheet pops, while the follow-up sheets run afterwards.
  final pageContext = context;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      return SafeArea(
        child: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: app,
            builder: (context, _) {
              final favorite = app.isFavorite(song);
              final downloaded = app.isDownloaded(song);
              final downloading = !downloaded && app.isDownloading(song);
              final sourceInfo = app.sourceInfo(song.source);
              final previewOnly = sourceInfo?.previewOnly == true;
              final artists = [
                for (final name in splitArtistNames(song.displayArtist))
                  if (name.trim().isNotEmpty && name.trim() != '未知歌手')
                    name.trim(),
              ];
              final canSwitch =
                  song.source != 'local' &&
                  app
                      .enabledSourcesSupporting('search_song')
                      .any((s) => s.id != song.source);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                    child: Row(
                      children: [
                        CoverArt(
                          url: app.api.coverUrl(
                            song.cover,
                            source: song.source,
                          ),
                          size: 54,
                          seed: song.displayName,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                song.displayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 15,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${song.displayArtist}${song.album.isEmpty ? '' : ' · ${song.album}'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.neutral(0.45),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.play_arrow_rounded),
                    title: const Text('立即播放'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      playSongList(context, [song], 0);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.queue_play_next_rounded),
                    title: const Text('下一首播放'),
                    onTap: () {
                      player.playNext(song);
                      Navigator.pop(sheetContext);
                      showAppSnack(context, '已添加到下一首');
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.playlist_add_rounded),
                    title: const Text('添加到播放队列'),
                    onTap: () {
                      player.addToQueue(song);
                      Navigator.pop(sheetContext);
                      showAppSnack(context, '已添加到播放队列');
                    },
                  ),
                  if (artists.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.person_search_rounded),
                      title: const Text('查看歌手'),
                      subtitle: artists.length > 1
                          ? Text(
                              '查看 ${artists.first}',
                              style: const TextStyle(fontSize: 11),
                            )
                          : null,
                      onTap: () {
                        Navigator.pop(sheetContext);
                        Navigator.of(pageContext).push(
                          MaterialPageRoute(
                            builder: (_) => ArtistPage(name: artists.first),
                          ),
                        );
                      },
                    ),
                  if (song.source == 'local') ...[
                    ListTile(
                      leading: const Icon(Icons.edit_outlined),
                      title: const Text('编辑歌曲信息'),
                      subtitle: const Text(
                        '修改标题、歌手和专辑，不改动音频文件',
                        style: TextStyle(fontSize: 11),
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        showLocalMetaEditor(pageContext, song);
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.auto_fix_high_rounded),
                      title: const Text('补全封面与歌词'),
                      subtitle: const Text(
                        '从在线歌曲匹配封面和歌词',
                        style: TextStyle(fontSize: 11),
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        showLocalAssetsSheet(pageContext, song);
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.build_circle_outlined),
                      title: const Text('用工具箱处理'),
                      subtitle: const Text(
                        '转换格式、剪辑或修复编码，输出到 Soundisle/Toolbox',
                        style: TextStyle(fontSize: 11),
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        showLocalToolboxSheet(
                          pageContext,
                          localToolboxPaths([song]),
                        );
                      },
                    ),
                    if (canOpenDirectories && song.link.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.folder_open_rounded),
                        title: const Text('在文件管理器中显示'),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          openInFileManager(
                            pageContext,
                            File(song.link).parent.path,
                          );
                        },
                      ),
                  ],
                  ListTile(
                    leading: Icon(
                      favorite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: favorite ? AppColors.accentAlt : null,
                    ),
                    title: Text(favorite ? '取消喜欢' : '喜欢'),
                    onTap: () async {
                      await app.toggleFavorite(song);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.playlist_add_check_rounded),
                    title: const Text('添加到歌单'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      showAddToCollection(context, song);
                    },
                  ),
                  if (song.link.isNotEmpty)
                    ListTile(
                      leading: const Icon(Icons.link_rounded),
                      title: const Text('复制歌曲链接'),
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: song.link));
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                        if (context.mounted) showAppSnack(context, '链接已复制');
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.share_rounded),
                    title: const Text('分享歌曲'),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      try {
                        final shared = await ShareService.shareText(
                          formatSongShare(
                            song,
                            sourceName: app.sourceName(song.source),
                          ),
                          subject: song.displayName,
                        );
                        if (pageContext.mounted) {
                          showAppSnack(
                            pageContext,
                            shared ? '已打开系统分享' : '分享内容已复制',
                          );
                        }
                      } catch (error) {
                        if (pageContext.mounted) {
                          showAppSnack(pageContext, '分享失败：$error');
                        }
                      }
                    },
                  ),
                  if (canSwitch)
                    ListTile(
                      leading: const Icon(Icons.swap_horiz_rounded),
                      title: const Text('切换音源 / 音质'),
                      subtitle: const Text(
                        '在其它音源里找同一首，保留播放进度',
                        style: TextStyle(fontSize: 11),
                      ),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        showSourceQualitySheet(pageContext, song);
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.devices_other_rounded),
                    title: const Text('导出到设备'),
                    subtitle: const Text(
                      '生成 TF 卡/车载/MP3 播放器可用的 MP3 文件夹',
                      style: TextStyle(fontSize: 11),
                    ),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      showExportSheet(
                        pageContext,
                        selectors: {
                          'songs': [song.toJson()],
                        },
                        subtitle: '来源：${song.displayName}',
                        initialName: song.displayName,
                      );
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('歌曲信息'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      showSongInfo(pageContext, song);
                    },
                  ),
                  if (song.source != 'local' && previewOnly)
                    ListTile(
                      leading: const Icon(Icons.workspace_premium_outlined),
                      title: const Text('仅提供试听片段'),
                      subtitle: Text(
                        sourceInfo?.credentialHint.isNotEmpty == true
                            ? sourceInfo!.credentialHint
                            : '该音源只返回试听片段，无法下载完整歌曲；请切换到其它完整音源。',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  if (song.source != 'local' && !previewOnly)
                    ListTile(
                      leading: Icon(
                        downloading
                            ? Icons.downloading_rounded
                            : downloaded
                            ? Icons.download_done_rounded
                            : Icons.download_rounded,
                        color: downloaded ? AppColors.accent : null,
                      ),
                      title: Text(
                        downloading
                            ? '正在下载…'
                            : downloaded
                            ? '已下载到本地'
                            : '下载到本地',
                        style: downloaded
                            ? TextStyle(color: AppColors.accent)
                            : null,
                      ),
                      subtitle: downloaded
                          ? const Text(
                              '音乐库 → 本地可离线播放，不会重复下载',
                              style: TextStyle(fontSize: 11),
                            )
                          : const Text(
                              '可按本次下载临时选择音质/格式（默认遵循设置）',
                              style: TextStyle(fontSize: 11),
                            ),
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        if (downloaded) {
                          showAppSnack(context, '已下载，可在音乐库 → 本地中播放');
                          return;
                        }
                        if (downloading) {
                          showAppSnack(context, '正在下载，可在音乐库 → 下载中查看进度');
                          return;
                        }
                        var target = song;
                        if (song.source == 'bilibili' &&
                            song.extra['meta_confirmed'] != 'true') {
                          if (!context.mounted) return;
                          final edited = await showBilibiliMetaEditor(
                            context,
                            song,
                          );
                          if (edited == null) return;
                          target = edited;
                        }
                        try {
                          if (!pageContext.mounted) return;
                          final result = await downloadSongWithVersionPicker(
                            pageContext,
                            app,
                            target,
                          );
                          if (result == null) return;
                          if (pageContext.mounted) {
                            showAppSnack(
                              pageContext,
                              app.describeDownloadEnqueue(result),
                            );
                          }
                        } catch (error) {
                          if (pageContext.mounted) {
                            showAppSnack(pageContext, '$error');
                          }
                        }
                      },
                    ),
                  if (song.source == 'local')
                    ListTile(
                      leading: const Icon(
                        Icons.delete_outline_rounded,
                        color: Colors.redAccent,
                      ),
                      title: const Text(
                        '删除本地文件',
                        style: TextStyle(color: Colors.redAccent),
                      ),
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('删除本地文件'),
                            content: Text(
                              '确定从磁盘删除「${song.name}」吗？此操作无法撤销，'
                              '会同时删除同名歌词与封面文件。',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: const Text('取消'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('删除'),
                              ),
                            ],
                          ),
                        );
                        if (confirmed != true) return;
                        try {
                          if (player.current?.key == song.key) {
                            await player.pause();
                          }
                          await app.api.deleteLocalSong(song);
                          await app.refreshLibrary();
                          await app.refreshDownloads();
                          if (context.mounted) showAppSnack(context, '已删除本地文件');
                        } catch (error) {
                          if (context.mounted) showAppSnack(context, '$error');
                        }
                      },
                    ),
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}

Future<void> showAddToCollection(BuildContext context, Song song) =>
    showAddToCollectionSongs(context, [song]);

Future<void> showAddToCollectionSongs(
  BuildContext context,
  List<Song> songs,
) async {
  if (songs.isEmpty) return;
  final app = context.read<AppState>();
  final single = songs.length == 1;
  // Normal playlists only accept local songs: an online entry would re-resolve
  // to a different fallback version later. Favorites are a "want to hear"
  // marker and keep accepting any source.
  final allLocal = songs.every((song) => song.source == 'local');
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      return SafeArea(
        child: SingleChildScrollView(
          child: ListenableBuilder(
            listenable: app,
            builder: (context, _) {
              final collections = app.collections
                  .where((e) => e.isFavorites || allLocal)
                  .toList();
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        single ? '添加到歌单' : '添加 ${songs.length} 首到歌单',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                  if (!allLocal)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text(
                        '普通歌单只收录本地音乐，先下载再添加；「我喜欢」不受限制。',
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  for (final collection in collections)
                    ListTile(
                      leading: Icon(
                        collection.isFavorites
                            ? Icons.favorite_rounded
                            : Icons.queue_music_rounded,
                        color: collection.isFavorites
                            ? AppColors.accentAlt
                            : null,
                      ),
                      title: Text(collection.name),
                      subtitle: Text('${collection.songs.length} 首'),
                      trailing: songs.every(collection.songs.contains)
                          ? const Icon(Icons.check_rounded, size: 18)
                          : null,
                      onTap: () async {
                        await app.addToCollection(collection.id, songs);
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                        if (context.mounted) {
                          showAppSnack(
                            context,
                            single
                                ? '已添加到「${collection.name}」'
                                : '已添加 ${songs.length} 首到「${collection.name}」',
                          );
                        }
                      },
                    ),
                  if (allLocal)
                    ListTile(
                      leading: const Icon(Icons.add_rounded),
                      title: const Text('新建歌单'),
                      onTap: () async {
                        final name = await _askName(context, '新建歌单');
                        if (name == null || name.trim().isEmpty) return;
                        final collection = await app.createCollection(
                          name.trim(),
                        );
                        await app.addToCollection(collection.id, songs);
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                      },
                    ),
                  const SizedBox(height: 8),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}

Future<String?> _askName(BuildContext context, String title) async {
  final controller = TextEditingController();
  final result = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(hintText: '歌单名称'),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('创建'),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}

void openPlaylist(
  BuildContext context,
  Playlist playlist, {
  List<Song>? initialSongs,
  String type = 'playlist',
}) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => PlaylistPage(
        source: playlist.source,
        id: playlist.id,
        name: playlist.name,
        cover: playlist.cover,
        creator: playlist.creator,
        description: playlist.description,
        trackCount: playlist.trackCount,
        initialSongs: initialSongs,
        type: type,
      ),
    ),
  );
}

/// A copy-friendly detail sheet: source, format, bitrate, size and the raw
/// ids/links. Handy when a track sounds wrong and you want to know what the
/// core actually resolved, and for pasting facts into a bug report.
Future<void> showSongInfo(BuildContext context, Song song) async {
  final app = context.read<AppState>();
  final rows = <MapEntry<String, String>>[
    MapEntry('歌名', song.displayName),
    if (song.displayName != song.name) MapEntry('原始歌名', song.name),
    MapEntry('歌手', song.displayArtist),
    if (song.displayArtist != song.artist) MapEntry('原始歌手', song.artist),
    if (song.album.isNotEmpty) MapEntry('专辑', song.album),
    MapEntry('来源', '${app.sourceName(song.source)}（${song.source}）'),
    if (song.ext.isNotEmpty) MapEntry('格式', song.ext.toUpperCase()),
    if (song.bitrate > 0) MapEntry('码率', '${song.bitrate} kbps'),
    if (song.size > 0) MapEntry('大小', formatBytes(song.size)),
    if (song.duration > 0) MapEntry('时长', song.durationText),
    if (song.isVip) MapEntry('会员', '需要会员才有完整音质'),
    if (song.isPreview) MapEntry('试听', '该来源仅提供试听片段'),
    if (song.isInvalid) MapEntry('状态', '探测标记为无效'),
    MapEntry('ID', song.id),
    if (song.link.isNotEmpty) MapEntry('链接', song.link),
    if (song.extra.isNotEmpty)
      MapEntry(
        '扩展字段',
        song.extra.entries.map((e) => '${e.key}=${e.value}').join('\n'),
      ),
  ];
  final plain = rows.map((e) => '${e.key}: ${e.value}').join('\n');
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('歌曲信息'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 52,
                        child: Text(
                          row.key,
                          style: TextStyle(
                            fontSize: 12,
                            color: dialogContext.neutral(0.42),
                          ),
                        ),
                      ),
                      Expanded(
                        child: SelectableText(
                          row.value,
                          style: const TextStyle(fontSize: 12.5, height: 1.4),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: plain));
            if (dialogContext.mounted) Navigator.pop(dialogContext);
            if (context.mounted) showAppSnack(context, '歌曲信息已复制');
          },
          child: const Text('复制全部'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
