import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../../core/share_service.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/bilibili_meta_dialog.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/export_flow.dart';
import '../widgets/m3u_export.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_tile.dart';

class CollectionPage extends StatelessWidget {
  const CollectionPage({super.key, required this.id});

  final String id;

  Collection? _find(AppState app) {
    for (final collection in app.collections) {
      if (collection.id == id) return collection;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final collection = _find(app);
    if (collection == null) {
      // 集合列表还在加载时不判定“不存在”，用骨架屏占位避免闪现误导空态。
      return Scaffold(
        appBar: AppBar(title: const Text('歌单')),
        body: app.ready
            ? const EmptyState(icon: Icons.queue_music_rounded, title: '歌单不存在')
            : const LoadingList(count: 6, columns: 1),
      );
    }
    final songs = collection.songs;
    final first = songs.isNotEmpty ? songs.first : null;
    final cover = first == null
        ? ''
        : app.api.coverUrl(first.cover, source: first.source);

    return PageScaffold(
      title: collection.name,
      scrollHeader: true,
      actions: [
        HeadAction(
          tooltip: '更多操作',
          icon: Icons.more_horiz_rounded,
          onTap: () => _showActions(context, app, collection),
        ),
      ],
      header: _header(context, collection, cover, songs.length),
      toolbar: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 30,
            child: FilledButton.icon(
              onPressed: songs.isEmpty
                  ? null
                  : () => playSongList(context, songs, 0),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.play_arrow_rounded, size: 17),
              label: Text('播放全部 ${songs.length}'),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 30,
            child: OutlinedButton.icon(
              onPressed: songs.isEmpty ? null : () => _shuffle(context, songs),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                side: BorderSide(color: context.subtleBorder),
                foregroundColor: context.neutral(0.7),
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              icon: const Icon(Icons.shuffle_rounded, size: 15),
              label: const Text('随机'),
            ),
          ),
        ],
      ),
      child: RefreshIndicator(
        onRefresh: app.refreshCollections,
        child: songs.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                children: [
                  const SizedBox(height: 60),
                  EmptyState(
                    icon: collection.isFavorites
                        ? Icons.favorite_border_rounded
                        : Icons.playlist_add_rounded,
                    title: collection.isFavorites ? '还没有喜欢的歌曲' : '歌单还是空的',
                    subtitle: '在歌曲菜单中选择「喜欢」或「添加到歌单」',
                  ),
                ],
              )
            : GridView.builder(
                physics: const AlwaysScrollableScrollPhysics(
                  parent: BouncingScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  // Inside the shell a single full-width column reads better
                  // than the phone's two-up grid, which truncates names.
                  crossAxisCount: usesDesktopShell(context)
                      ? 1
                      : songListColumns(context),
                  mainAxisExtent: songRowExtent(context),
                  crossAxisSpacing: 8,
                ),
                itemCount: songs.length,
                itemBuilder: (context, index) {
                  final song = songs[index];
                  final playing = player.current?.key == song.key;
                  return SongTile(
                    song: song,
                    queue: songs,
                    index: index,
                    dense: true,
                    selected: playing,
                    playing: player.playing && playing,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${index + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            color: context.neutral(0.25),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: Icon(
                            Icons.remove_circle_outline_rounded,
                            size: 18,
                            color: context.neutral(0.35),
                          ),
                          tooltip: '从歌单移除',
                          onPressed: () =>
                              app.removeFromCollection(collection.id, song),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  /// Cover, label, name and count - the identity of a collection, kept compact
  /// so the songs start within the first screen.
  Widget _header(
    BuildContext context,
    Collection collection,
    String cover,
    int count,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        CoverArt(
          url: cover,
          size: 96,
          radius: 10,
          seed: collection.name,
          icon: collection.isFavorites
              ? Icons.favorite_rounded
              : Icons.queue_music_rounded,
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                collection.isFavorites ? '我喜欢的音乐' : '我的歌单',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.4,
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                collection.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '$count 首歌曲',
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.42)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _shuffle(BuildContext context, List<Song> songs) async {
    final list = List<Song>.from(songs)..shuffle();
    await playSongList(context, list, 0);
  }

  Future<void> _shareCollection(
    BuildContext context,
    Collection collection,
  ) async {
    final text = formatPlaylistShare(
      name: collection.name,
      songs: collection.songs,
    );
    try {
      final shared = await ShareService.shareText(
        text,
        subject: collection.name,
      );
      if (context.mounted) {
        showAppSnack(context, shared ? '已打开系统分享' : '歌单内容已复制');
      }
    } catch (error) {
      if (context.mounted) showAppSnack(context, '分享失败：$error');
    }
  }

  Future<void> _showActions(
    BuildContext context,
    AppState app,
    Collection collection,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!collection.isFavorites)
              ListTile(
                leading: const Icon(Icons.edit_rounded),
                title: const Text('重命名歌单'),
                onTap: () async {
                  Navigator.pop(sheet);
                  final name = await _askName(context, collection.name);
                  if (name == null || name.trim().isEmpty) return;
                  await app.renameCollection(collection.id, name.trim());
                },
              ),
            ListTile(
              leading: const Icon(Icons.share_rounded),
              title: const Text('分享歌单'),
              onTap: () {
                Navigator.pop(sheet);
                unawaited(_shareCollection(context, collection));
              },
            ),
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: const Text('下载全部'),
              onTap: () async {
                Navigator.pop(sheet);
                final targets = await confirmBilibiliMetadata(
                  context,
                  collection.songs,
                );
                if (targets == null) return;
                final result = await app.downloadSongs(targets);
                if (context.mounted) {
                  showAppSnack(context, app.describeDownloadEnqueue(result));
                }
              },
            ),
            if (collection.songs.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.devices_other_rounded),
                title: const Text('导出到设备'),
                subtitle: const Text(
                  '通用 MP3 / 无损 / TF 卡与车载文件夹',
                  style: TextStyle(fontSize: 11),
                ),
                onTap: () {
                  Navigator.pop(sheet);
                  showExportSheet(
                    context,
                    selectors: {'playlist': collection.id},
                    subtitle: '来源：歌单「${collection.name}」',
                    initialName: collection.name,
                  );
                },
              ),
            if (collection.songs.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('另存为 m3u 播放列表'),
                onTap: () {
                  Navigator.pop(sheet);
                  unawaited(
                    exportSongsAsM3U(
                      context,
                      name: collection.name,
                      songs: collection.songs,
                    ),
                  );
                },
              ),
            if (!collection.isFavorites)
              ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  '删除歌单',
                  style: TextStyle(color: Colors.redAccent),
                ),
                onTap: () async {
                  Navigator.pop(sheet);
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('删除歌单'),
                      content: Text('确定删除「${collection.name}」吗？'),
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
                  await app.deleteCollection(collection.id);
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<String?> _askName(BuildContext context, String initial) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('重命名歌单'),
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
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }
}
