import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';

/// 歌单/收藏/榜单三张封面卡片：从 song_tile.dart 拆出，各页面共用。
/// 数据只读展示，点击行为由调用方通过回调注入。

class PlaylistCard extends StatelessWidget {
  const PlaylistCard({
    super.key,
    required this.playlist,
    this.onTap,
    this.width = 150,
  });

  final Playlist playlist;
  final VoidCallback? onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cover = app.api.coverUrl(playlist.cover, source: playlist.source);
    return SizedBox(
      width: width,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(10),
        hoverColor: context.neutral(0.055),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                CoverArt(
                  url: cover,
                  size: width,
                  radius: 16,
                  seed: playlist.name,
                  icon: Icons.queue_music_rounded,
                ),
                Positioned(
                  right: 8,
                  top: 8,
                  child: ifTrue(
                    playlist.playCount > 0,
                    _countChip(playlist.playCount),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              playlist.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              playlist.creator.isEmpty
                  ? app.sourceName(playlist.source)
                  : playlist.creator,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: context.neutral(0.4)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _countChip(int count) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.42),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.play_arrow_rounded, size: 11, color: Colors.white),
        const SizedBox(width: 1),
        Text(
          formatCount(count),
          style: const TextStyle(fontSize: 9, color: Colors.white),
        ),
      ],
    ),
  );

  Widget ifTrue(bool condition, Widget child) =>
      condition ? child : const SizedBox.shrink();
}

class CollectionCard extends StatelessWidget {
  const CollectionCard({
    super.key,
    required this.collection,
    this.onTap,
    this.width = 150,
  });

  final Collection collection;
  final VoidCallback? onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final first = collection.songs.isNotEmpty ? collection.songs.first : null;
    final cover = first == null
        ? ''
        : app.api.coverUrl(first.cover, source: first.source);
    return SizedBox(
      width: width,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(10),
        hoverColor: context.neutral(0.055),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                CoverArt(
                  url: cover,
                  size: width,
                  radius: 16,
                  seed: collection.name,
                  icon: collection.isFavorites
                      ? Icons.favorite_rounded
                      : Icons.queue_music_rounded,
                ),
                if (collection.isFavorites)
                  Positioned(
                    left: 8,
                    top: 8,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.36),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.favorite_rounded,
                        size: 13,
                        color: AppColors.accentAlt,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              collection.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              '${collection.songs.length} 首歌曲',
              style: TextStyle(fontSize: 10.5, color: context.neutral(0.4)),
            ),
          ],
        ),
      ),
    );
  }
}

class TopListCard extends StatelessWidget {
  const TopListCard({
    super.key,
    required this.topList,
    this.onTap,
    this.width = 200,
  });

  final TopList topList;
  final VoidCallback? onTap;
  final double width;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cover = app.api.coverUrl(topList.cover, source: topList.source);
    return SizedBox(
      width: width,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [context.neutral(0.07), context.neutral(0.025)],
            ),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Row(
            children: [
              CoverArt(
                url: cover,
                size: 62,
                radius: 12,
                seed: topList.name,
                icon: Icons.leaderboard_rounded,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      topList.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      topList.updateFrequency.isEmpty
                          ? '${topList.trackCount} 首'
                          : topList.updateFrequency,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        color: context.neutral(0.4),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SourceBadge(
                      name: app.sourceName(topList.source),
                      dense: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
