import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';

/// Applies a refreshed local song to the library and the player queue.
Future<void> applyLocalSongUpdate(
  BuildContext context,
  Song updated, {
  bool reloadLyrics = false,
}) async {
  final app = context.read<AppState>();
  final player = context.read<PlayerController>();
  await app.refreshLibrary();
  await app.replaceRecentSong(updated);
  player.updateSong(updated);
  if (reloadLyrics && player.current?.key == updated.key) {
    await player.loadLyrics(updated);
  }
}

/// Opens the title/artist/album editor for a local track.
Future<void> showLocalMetaEditor(BuildContext context, Song song) async {
  final updated = await showModalBottomSheet<Song>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _LocalMetaSheet(song: song),
  );
  if (updated == null || !context.mounted) return;
  await applyLocalSongUpdate(context, updated);
  if (context.mounted) showAppSnack(context, '歌曲信息已更新');
}

/// Lets the user pick an online match and copies its cover and lyrics onto a
/// local file that is missing artwork or lyrics.
Future<void> showLocalAssetsSheet(
  BuildContext context,
  Song song, {
  bool lyricsOnly = false,
}) async {
  final updated = await showModalBottomSheet<Song>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _LocalAssetsSheet(song: song, lyricsOnly: lyricsOnly),
  );
  if (updated == null || !context.mounted) return;
  await applyLocalSongUpdate(context, updated, reloadLyrics: true);
  if (context.mounted) showAppSnack(context, '已更新封面和歌词');
}

class _LocalMetaSheet extends StatefulWidget {
  const _LocalMetaSheet({required this.song});

  final Song song;

  @override
  State<_LocalMetaSheet> createState() => _LocalMetaSheetState();
}

class _LocalMetaSheetState extends State<_LocalMetaSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.song.name,
  );
  late final TextEditingController _artist = TextEditingController(
    text: widget.song.artist,
  );
  late final TextEditingController _album = TextEditingController(
    text: widget.song.album,
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _artist.dispose();
    _album.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final api = context.read<ApiClient>();
      final updated = await api.updateLocalMeta(
        widget.song,
        name: _name.text,
        artist: _artist.text,
        album: _album.text,
      );
      if (mounted) Navigator.pop(context, updated);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '编辑歌曲信息',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              '只修改显示信息，不会改动音频文件。留空则恢复文件自带的名称。',
              style: TextStyle(fontSize: 12, color: context.neutral(0.45)),
            ),
            const SizedBox(height: 18),
            _field('标题', _name, hint: widget.song.extra['fileName'] ?? ''),
            const SizedBox(height: 12),
            _field('歌手', _artist, hint: '未知歌手'),
            const SizedBox(height: 12),
            _field('专辑', _album, hint: '可选'),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('保存'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    String hint = '',
  }) {
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint.isEmpty ? null : hint,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

class _LocalAssetsSheet extends StatefulWidget {
  const _LocalAssetsSheet({required this.song, this.lyricsOnly = false});

  final Song song;
  final bool lyricsOnly;

  @override
  State<_LocalAssetsSheet> createState() => _LocalAssetsSheetState();
}

class _LocalAssetsSheetState extends State<_LocalAssetsSheet> {
  late final TextEditingController _query = TextEditingController(
    text: _initialQuery(),
  );
  List<Song> _results = const [];
  bool _loading = false;
  String? _error;
  String? _applyingKey;

  String _initialQuery() {
    final artist = widget.song.artist.trim();
    final name = widget.song.name.trim();
    if (artist.isEmpty || artist == '未知歌手' || artist == '未知') return name;
    return '$name $artist';
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _search();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<String> _searchSources(AppState app) {
    final searchable = [
      for (final source in app.sources)
        if (source.searchSong && source.id != 'local') source.id,
    ];
    final preferred = [
      for (final id in app.defaultSources)
        if (searchable.contains(id)) id,
    ];
    final rest = [
      for (final id in searchable)
        if (!preferred.contains(id)) id,
    ];
    return [...preferred, ...rest].take(4).toList();
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (query.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final app = context.read<AppState>();
      final response = await app.api.search(
        query: query,
        type: 'song',
        sources: _searchSources(app),
        limit: 10,
      );
      final seen = <String>{};
      final songs = <Song>[];
      for (final song in response.songs) {
        if (song.source == 'local' || song.key == widget.song.key) continue;
        if (seen.add(song.key)) songs.add(song);
      }
      if (!mounted) return;
      setState(() {
        _results = songs;
        _loading = false;
        if (songs.isEmpty) _error = '没有找到匹配的在线歌曲';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _apply(Song candidate) async {
    if (_applyingKey != null) return;
    setState(() => _applyingKey = candidate.key);
    try {
      final api = context.read<ApiClient>();
      final updated = await api.applyLocalAssets(widget.song, candidate);
      if (mounted) Navigator.pop(context, updated);
    } catch (error) {
      if (!mounted) return;
      setState(() => _applyingKey = null);
      showAppSnack(context, '$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final height = MediaQuery.sizeOf(context).height;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height * 0.74,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.lyricsOnly ? '在线补全歌词' : '补全封面与歌词',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '搜索一首在线歌曲，把它的封面和歌词保存到「${widget.song.name}」。',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.neutral(0.45),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
              child: TextField(
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  hintText: '歌名 歌手',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: IconButton(
                    tooltip: '搜索',
                    onPressed: _loading ? null : _search,
                    icon: const Icon(Icons.arrow_forward_rounded),
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
            Expanded(child: _body(app)),
          ],
        ),
      ),
    );
  }

  Widget _body(AppState app) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 32,
                color: context.neutral(0.3),
              ),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: context.neutral(0.45)),
              ),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _search, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
      itemCount: _results.length,
      itemBuilder: (context, index) {
        final song = _results[index];
        final applying = _applyingKey == song.key;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          leading: CoverArt(
            url: app.api.coverUrl(song.cover, source: song.source),
            size: 44,
            seed: song.name,
          ),
          title: Text(
            song.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
          subtitle: Text(
            '${song.artist}${song.album.isEmpty ? '' : ' · ${song.album}'}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: context.neutral(0.45)),
          ),
          trailing: applying
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SourceBadge(name: app.sourceName(song.source), dense: true),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: context.neutral(0.3),
                    ),
                  ],
                ),
          onTap: _applyingKey == null ? () => _apply(song) : null,
        );
      },
    );
  }
}
