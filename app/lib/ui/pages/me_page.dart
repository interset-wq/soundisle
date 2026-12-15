import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/song_table.dart' show formatBytes;
import '../widgets/song_tile.dart';
import 'collection_page.dart';
import 'downloads_page.dart';
import 'history_page.dart';
import 'library_page.dart' show askCollectionName;
import 'settings/settings_shell.dart';

/// Phone-only "我的": the library hub.
///
/// myMusic puts its library on the last tab and leads with three counters —
/// 喜欢 / 最近播放 / 下载 — instead of a list of links. A number is what tells you
/// whether there is anything there; a bare row of chevrons does not. So this
/// page is a bento of counts, one local-library row, and a horizontal strip of
/// playlists; every full list still lives on its own page.
///
/// 设置 moved to the header icon: it is a header-level action, not a library
/// section, and keeping it in the list pushed 歌单 below the fold.
class MePage extends StatelessWidget {
  const MePage({super.key, this.onOpenLibrary, this.onOpenPlaylists});

  /// Jumps to the 曲库 tab; the bottom bar owns tab state, so the page asks.
  final VoidCallback? onOpenLibrary;

  /// Jumps to the 歌单 tab.
  final VoidCallback? onOpenPlaylists;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final favoriteSongs = app.favorites?.songs ?? const <Song>[];
    final playlists = app.collections.where((e) => !e.isFavorites).toList();
    final localBytes = app.localSongs.fold<int>(
      0,
      (sum, song) => sum + math.max(0, song.size),
    );
    final downloaded = app.downloads.where((t) => t.status == 'done').length;
    final downloading = app.downloads
        .where((t) => t.status == 'waiting' || t.status == 'downloading')
        .length;

    return Scaffold(
      backgroundColor: Colors.transparent,
      // Phone-only page: open with a large left-aligned destination title that
      // collapses into the pinned header while scrolling, like the other tabs.
      body: CustomScrollView(
        slivers: [
          LargeTitleBar(title: '我的'),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _Header(onOpenSettings: () => _openSettings(context)),
                const SizedBox(height: 16),
                _Bento(
                  favoriteCount: favoriteSongs.length,
                  recentCount: app.recentSongs.length,
                  downloaded: downloaded,
                  downloading: downloading,
                  onFavorites: () => _openCollection(context, app.favorites),
                  onPlayFavorites: favoriteSongs.isEmpty
                      ? null
                      : () => context.read<PlayerController>().replaceQueue(
                          favoriteSongs,
                        ),
                  onRecent: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const HistoryPage()),
                  ),
                  onDownloads: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DownloadsPage()),
                  ),
                ),
                const SizedBox(height: 12),
                _LibraryRow(
                  songs: app.localSongs.length,
                  bytes: localBytes,
                  onTap: onOpenLibrary,
                ),
                const SizedBox(height: 22),
                _PlaylistsSection(
                  playlists: playlists,
                  onSeeAll: onOpenPlaylists,
                ),
                const SizedBox(height: 22),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Text(
                    '账号、云同步、社交与 MV 会在 v2 开放；这一版全部数据留在本机。',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.6,
                      color: context.neutral(0.33),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  void _openSettings(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
  }

  void _openCollection(BuildContext context, Collection? collection) {
    // 收藏夹是后端懒创建的：一次都没点过喜欢时 `favorites` 还是 null。这时
    // 卡片不该是个死按钮，去「曲库」的喜欢页（那里会建好并显示空态）。
    if (collection == null) {
      onOpenLibrary?.call();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => CollectionPage(id: collection.id)),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The pinned title bar above already says 我的; this row keeps
              // only the subtitle and the settings action.
              Text(
                '本地模式 · 音乐只在这台设备上',
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.neutral(0.42),
                ),
              ),
            ],
          ),
        ),
        _RoundIconButton(
          icon: Icons.tune_rounded,
          tooltip: '设置',
          onTap: onOpenSettings,
        ),
      ],
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: context.subtleFill,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Icon(icon, size: 18, color: context.neutral(0.62)),
        ),
      ),
    );
  }
}

/// 喜欢 in a tall card on the left, 最近播放 and 下载 stacked on the right.
class _Bento extends StatelessWidget {
  const _Bento({
    required this.favoriteCount,
    required this.recentCount,
    required this.downloaded,
    required this.downloading,
    required this.onFavorites,
    required this.onPlayFavorites,
    required this.onRecent,
    required this.onDownloads,
  });

  final int favoriteCount;
  final int recentCount;
  final int downloaded;
  final int downloading;
  final VoidCallback onFavorites;
  final VoidCallback? onPlayFavorites;
  final VoidCallback onRecent;
  final VoidCallback onDownloads;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    // 大数字和图标要当文字读，浅色主题下 #3ED6BE 在白底上约 1.8:1，换成
    // 深青；卡片底色仍然用同一个色的低透明度，两套主题看起来才是同一张卡。
    final accentInk = Theme.of(context).brightness == Brightness.dark
        ? accent
        : AppColors.lightAccent;
    return SizedBox(
      height: 168,
      child: Row(
        children: [
          Expanded(
            flex: 11,
            child: _Card(
              onTap: onFavorites,
              color: accent.withValues(alpha: 0.12),
              border: accent.withValues(alpha: 0.22),
              radius: 22,
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.favorite_rounded,
                          size: 18,
                          color: accentInk,
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$favoriteCount',
                            style: TextStyle(
                              fontSize: 32,
                              height: 1.05,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                              color: accentInk,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '首喜欢的歌',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: context.neutral(0.55),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (onPlayFavorites != null)
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: InkWell(
                        onTap: onPlayFavorites,
                        customBorder: const CircleBorder(),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 21,
                            color: AppColors.onAccent,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 9,
            child: Column(
              children: [
                Expanded(
                  child: _MiniTile(
                    title: '最近播放',
                    detail: recentCount == 0 ? '还没有记录' : '$recentCount 首',
                    onTap: onRecent,
                  ),
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: _MiniTile(
                    title: '下载',
                    detail: downloading > 0
                        ? '$downloaded 首 · 正在 $downloading'
                        : (downloaded == 0 ? '还没有下载' : '$downloaded 首'),
                    onTap: onDownloads,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.child,
    required this.onTap,
    required this.color,
    required this.border,
    this.radius = 20,
  });

  final Widget child;
  final VoidCallback onTap;
  final Color color;
  final Color border;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: border),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _MiniTile extends StatelessWidget {
  const _MiniTile({
    required this.title,
    required this.detail,
    required this.onTap,
  });

  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _Card(
      onTap: onTap,
      color: context.subtleFill,
      border: context.subtleBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: context.neutral(0.42)),
          ),
        ],
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({
    required this.songs,
    required this.bytes,
    required this.onTap,
  });

  final int songs;
  final int bytes;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final detail = songs == 0
        ? '还没有本地音乐'
        : '$songs 首 · ${formatBytes(bytes)}';
    return _Card(
      onTap: onTap ?? () {},
      color: context.subtleFill,
      border: context.subtleBorder,
      radius: 18,
      child: Row(
        children: [
          Icon(
            Icons.library_music_rounded,
            size: 20,
            color: context.neutral(0.55),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '本地音乐',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  style: TextStyle(fontSize: 11, color: context.neutral(0.4)),
                ),
              ],
            ),
          ),
          if (onTap != null)
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: context.neutral(0.22),
            ),
        ],
      ),
    );
  }
}

class _PlaylistsSection extends StatelessWidget {
  const _PlaylistsSection({required this.playlists, required this.onSeeAll});

  final List<Collection> playlists;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final app = context.read<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              '歌单',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
            const Spacer(),
            if (onSeeAll != null)
              TextButton(
                onPressed: onSeeAll,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: AppColors.accent,
                ),
                child: Text(
                  playlists.isEmpty ? '全部' : '全部 ${playlists.length} 个',
                  style: const TextStyle(fontSize: 11.5),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 158,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: playlists.length + 1,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              if (index == playlists.length) {
                return _NewPlaylistTile(
                  onTap: () async {
                    final name = await askCollectionName(context);
                    if (name == null || name.trim().isEmpty) return;
                    await app.createCollection(name.trim());
                  },
                );
              }
              final collection = playlists[index];
              return CollectionCard(
                collection: collection,
                width: 104,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CollectionPage(id: collection.id),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _NewPlaylistTile extends StatelessWidget {
  const _NewPlaylistTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 104,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                color: context.neutral(0.035),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: context.subtleBorder),
              ),
              child: Icon(
                Icons.add_rounded,
                size: 24,
                color: context.neutral(0.4),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '新建歌单',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.neutral(0.7),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '命名即可创建',
            style: TextStyle(fontSize: 10.5, color: context.neutral(0.35)),
          ),
        ],
      ),
    );
  }
}