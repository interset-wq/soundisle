import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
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
import '../widgets/song_list_locator.dart';
import '../widgets/song_tile.dart';

class PlaylistPage extends StatefulWidget {
  const PlaylistPage({
    super.key,
    required this.source,
    this.id = '',
    required this.name,
    this.cover = '',
    this.creator = '',
    this.description = '',
    this.trackCount = 0,
    this.initialSongs,
    this.type = 'playlist',
    this.extra,
  });

  final String source;
  final String id;
  final String name;
  final String cover;
  final String creator;
  final String description;
  final int trackCount;
  final List<Song>? initialSongs;
  final String type;
  final Map<String, String>? extra;

  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage>
    with SongListLocator<PlaylistPage> {
  List<Song> _songs = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _songs = widget.initialSongs ?? const [];
    _loading = _songs.isEmpty;
    if (widget.id.isNotEmpty) {
      _load();
    } else {
      _loading = false;
    }
  }

  Future<void> _load() async {
    final api = context.read<ApiClient>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final detail = widget.type == 'album'
          ? await api.album(widget.source, widget.id)
          : await api.playlist(widget.source, widget.id);
      if (!mounted) return;
      setState(() {
        _songs = detail.songs;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is ApiException ? error.message : '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final player = context.watch<PlayerController>();
    final cover = app.api.coverUrl(widget.cover, source: widget.source);
    final currentIndex = currentSongIndex(_songs, player);
    final songColumns = songListColumns(context);
    final sideInset = contentSideInset(context, kListMaxWidth);
    final fabInset = sideInset > 16 ? sideInset - 16 : 0.0;
    final meta = [
      if (widget.source.isNotEmpty) app.sourceName(widget.source),
      if (widget.creator.isNotEmpty) widget.creator,
      '${_songs.length} 首',
    ].join(' · ');
    final title = widget.type == 'album' ? '专辑' : '歌单';

    return PageScaffold(
      title: widget.name,
      scrollHeader: true,
      floatingActionButton: currentIndex < 0
          ? null
          : Padding(
              padding: EdgeInsets.only(right: fabInset),
              child: FloatingActionButton.small(
                tooltip: '定位当前播放',
                backgroundColor: Theme.of(context).colorScheme.surface,
                foregroundColor: AppColors.accent,
                onPressed: () =>
                    revealCurrentSong(_songs, player, columns: songColumns),
                child: const Icon(Icons.gps_fixed_rounded, size: 20),
              ),
            ),
      actions: [
        HeadAction(
          tooltip: '下载全部',
          icon: Icons.download_rounded,
          onTap: () => _downloadAll(context, app),
        ),
        HeadAction(
          tooltip: '收藏歌单',
          icon: Icons.playlist_add_rounded,
          onTap: () => _showAddAll(context, app),
        ),
        HeadAction(
          tooltip: '更多',
          icon: Icons.more_horiz_rounded,
          onTap: () => _showCollectionActions(context, app),
        ),
      ],
      header: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          CoverArt(
            url: cover,
            size: 108,
            radius: 22,
            seed: widget.name,
            icon: widget.type == 'album'
                ? Icons.album_rounded
                : Icons.queue_music_rounded,
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.6,
                      color: AppColors.accent,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    height: 1.18,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: context.neutral(0.45)),
                ),
              ],
            ),
          ),
        ],
      ),
      toolbar: SizedBox(
        height: 38,
        child: FilledButton.icon(
          onPressed: _songs.isEmpty
              ? null
              : () => playSongList(context, _songs, 0),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            textStyle: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
            shape: const StadiumBorder(),
          ),
          icon: const Icon(Icons.play_arrow_rounded, size: 19),
          label: Text('播放全部 ${_songs.length}'),
        ),
      ),
      child: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          key: scrollKey,
          primary: true,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            if (widget.description.trim().isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: _ExpandableText(text: widget.description),
                ),
              ),
            if (_loading)
              const SliverToBoxAdapter(
                child: SizedBox(height: 320, child: LoadingList(count: 8)),
              )
            else if (_error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: '加载失败',
                  subtitle: _error,
                  action: FilledButton(
                    onPressed: _load,
                    child: const Text('重试'),
                  ),
                ),
              )
            else if (_songs.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(icon: Icons.music_off_rounded, title: '暂无歌曲'),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverGrid.builder(
                  key: sliverKey,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: songColumns,
                    mainAxisExtent: songRowExtent(context),
                    crossAxisSpacing: 8,
                  ),
                  itemCount: _songs.length,
                  itemBuilder: (context, index) {
                    final song = _songs[index];
                    final playing = player.current?.key == song.key;
                    return SongTile(
                      key: rowKeyAt(index, currentIndex),
                      song: song,
                      queue: _songs,
                      index: index,
                      dense: true,
                      selected: playing,
                      playing: player.playing && playing,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: index < 3 ? 14 : 11,
                                fontWeight: index < 3
                                    ? FontWeight.w800
                                    : FontWeight.w500,
                                color: index < 3
                                    ? AppColors.accent
                                    : context.neutral(0.28),
                              ),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.more_horiz_rounded,
                              size: 19,
                              color: context.neutral(0.4),
                            ),
                            onPressed: () => showSongActions(context, song),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadAll(BuildContext context, AppState app) async {
    if (_songs.isEmpty) return;
    try {
      final targets = await confirmBilibiliMetadata(context, _songs);
      if (targets == null) return;
      final result = await app.downloadSongs(targets);
      if (context.mounted) {
        showAppSnack(context, app.describeDownloadEnqueue(result));
      }
    } catch (error) {
      if (context.mounted) showAppSnack(context, '$error');
    }
  }

  Future<void> _showCollectionActions(
    BuildContext context,
    AppState app,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.playlist_add_check_rounded),
                title: const Text('添加全部到歌单'),
                onTap: () {
                  Navigator.pop(sheet);
                  _showAddAll(context, app);
                },
              ),
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: const Text('下载全部'),
                onTap: () {
                  Navigator.pop(sheet);
                  _downloadAll(context, app);
                },
              ),
              ListTile(
                leading: const Icon(Icons.share_rounded),
                title: const Text('分享歌单'),
                onTap: () {
                  Navigator.pop(sheet);
                  _shareCollection(context, app);
                },
              ),
              if (_songs.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.devices_other_rounded),
                  title: const Text('导出到设备'),
                  subtitle: const Text(
                    '通用 MP3 / 无损 / TF 卡与车载文件夹',
                    style: TextStyle(fontSize: 11),
                  ),
                  onTap: () {
                    Navigator.pop(sheet);
                    final selectors = widget.id.isNotEmpty
                        ? <String, dynamic>{
                            if (widget.type == 'album')
                              'albums': [
                                {'source': widget.source, 'id': widget.id},
                              ]
                            else
                              'onlinePlaylists': [
                                {'source': widget.source, 'id': widget.id},
                              ],
                          }
                        : <String, dynamic>{
                            'songs': [for (final song in _songs) song.toJson()],
                          };
                    showExportSheet(
                      context,
                      selectors: selectors,
                      subtitle: '来源：${widget.name}',
                      initialName: widget.name,
                    );
                  },
                ),
              if (_songs.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.playlist_add_rounded),
                  title: const Text('另存为 m3u 播放列表'),
                  onTap: () {
                    Navigator.pop(sheet);
                    unawaited(
                      exportSongsAsM3U(
                        context,
                        name: widget.name,
                        songs: _songs,
                      ),
                    );
                  },
                ),
              if (widget.type == 'playlist' && widget.id.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.open_in_new_rounded),
                  title: const Text('在浏览器中打开'),
                  onTap: () {
                    Navigator.pop(sheet);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareCollection(BuildContext context, AppState app) async {
    final text = formatPlaylistShare(
      name: widget.name,
      description: widget.description,
      sourceName: widget.source.isEmpty ? '' : app.sourceName(widget.source),
      songs: _songs,
    );
    try {
      final shared = await ShareService.shareText(text, subject: widget.name);
      if (context.mounted) {
        showAppSnack(context, shared ? '已打开系统分享' : '歌单内容已复制');
      }
    } catch (error) {
      if (context.mounted) showAppSnack(context, '分享失败：$error');
    }
  }

  Future<void> _showAddAll(BuildContext context, AppState app) async {
    if (_songs.isEmpty) return;
    final allLocal = _songs.every((song) => song.source == 'local');
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '收藏到歌单',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              if (!allLocal)
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '普通歌单只收录本地音乐，先下载再添加；「我喜欢」不受限制。',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              for (final collection in app.collections.where(
                (e) => e.isFavorites || allLocal,
              ))
                ListTile(
                  leading: Icon(
                    collection.isFavorites
                        ? Icons.favorite_rounded
                        : Icons.queue_music_rounded,
                    color: collection.isFavorites ? AppColors.accentAlt : null,
                  ),
                  title: Text(collection.name),
                  subtitle: Text('${collection.songs.length} 首'),
                  onTap: () async {
                    try {
                      await app.addToCollection(collection.id, _songs);
                      if (sheet.mounted) Navigator.pop(sheet);
                      if (context.mounted) {
                        showAppSnack(context, '已添加到「${collection.name}」');
                      }
                    } catch (error) {
                      if (context.mounted) {
                        showAppSnack(
                          context,
                          error is ApiException ? error.message : '$error',
                        );
                      }
                    }
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExpandableText extends StatefulWidget {
  const _ExpandableText({required this.text});

  final String text;

  @override
  State<_ExpandableText> createState() => _ExpandableTextState();
}

class _ExpandableTextState extends State<_ExpandableText> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Text(
        widget.text,
        maxLines: _expanded ? null : 2,
        overflow: _expanded ? null : TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          height: 1.5,
          color: context.neutral(0.42),
        ),
      ),
    );
  }
}
