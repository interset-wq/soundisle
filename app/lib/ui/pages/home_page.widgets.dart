part of 'home_page.dart';

/// The only chrome left above the charts: a refresh, right aligned.
class _ChartBar extends StatelessWidget {
  const _ChartBar({required this.enabled, required this.onRefresh});

  final bool enabled;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '刷新榜单',
          onPressed: enabled ? onRefresh : null,
          icon: Icon(
            Icons.refresh_rounded,
            size: 19,
            color: context.neutral(0.55),
          ),
        ),
      ],
    );
  }
}

class _Head extends StatelessWidget {
  const _Head({required this.title, this.action, this.onAction});

  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(action!),
                  const SizedBox(width: 1),
                  const Icon(Icons.chevron_right_rounded, size: 17),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// #1 of the featured chart: a tinted card with a big rank numeral instead of a
/// row, so the top of a chart reads as a destination rather than a list item.
class _ChartSpotlight extends StatelessWidget {
  const _ChartSpotlight({
    required this.song,
    required this.playing,
    required this.onPlay,
  });

  final Song song;
  final bool playing;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return LayoutBuilder(
      builder: (context, constraints) {
        // Phones get a smaller spotlight: at ~300dp of width the numeral, a
        // 68dp cover and the play button leave the title with nothing.
        final tight = constraints.maxWidth < 420;
        final coverSize = tight ? 52.0 : 68.0;
        return ClickCursor(
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            child: InkWell(
              onTap: onPlay,
              onLongPress: () => showSongActions(context, song),
              onSecondaryTap: () => showSongActions(context, song),
              borderRadius: BorderRadius.circular(AppRadius.xl),
              hoverColor: AppColors.accent.withValues(alpha: 0.06),
              child: ConstrainedBox(
                // On a stacked layout the row would otherwise stretch the whole
                // column and leave a lake of empty space before the play button.
                constraints: const BoxConstraints(maxWidth: 820),
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    tight ? 14 : 18,
                    16,
                    tight ? 10 : 16,
                    16,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.24),
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        AppColors.accent.withValues(alpha: 0.22),
                        AppColors.accentAlt.withValues(alpha: 0.10),
                        Theme.of(context).colorScheme.surfaceContainerLow
                            .withValues(alpha: 0.9),
                      ],
                      stops: const [0, 0.55, 1],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.accent.withValues(alpha: 0.10),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        child: Text(
                          '#1',
                          style: TextStyle(
                            fontSize: tight ? 12 : 13,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.2,
                            color: AppColors.accent,
                          ),
                        ),
                      ),
                      SizedBox(width: tight ? 10 : 16),
                      CoverArt(
                        url: app.api.coverUrl(song.cover, source: song.source),
                        size: coverSize,
                        radius: 16,
                        seed: song.displayName,
                      ),
                      SizedBox(width: tight ? 12 : 16),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.displayName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: tight ? 15 : 18,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              [
                                song.displayArtist,
                                if (song.album.isNotEmpty) song.album,
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: context.neutral(0.55),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(width: tight ? 6 : 12),
                      Tooltip(
                        message: '播放全部',
                        child: Container(
                          width: tight ? 40 : 46,
                          height: tight ? 40 : 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: context.accentGradient,
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.accent.withValues(alpha: 0.32),
                                blurRadius: 16,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Material(
                            color: Colors.transparent,
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: onPlay,
                              child: Icon(
                                playing
                                    ? Icons.graphic_eq_rounded
                                    : Icons.play_arrow_rounded,
                                size: tight ? 22 : 25,
                                color: AppColors.onAccent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One ranked row: numeral, optional cover, title/artist, duration, more.
class _RankRow extends StatelessWidget {
  const _RankRow({
    required this.song,
    required this.rank,
    required this.queue,
    required this.index,
    this.selected = false,
    this.playing = false,
  });

  final Song song;
  final int rank;
  final List<Song> queue;
  final int index;
  final bool selected;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final top = rank <= 3;
    return Material(
      color: selected
          ? AppColors.accent.withValues(alpha: 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(AppRadius.md),
        hoverColor: context.neutral(0.05),
        onTap: () => playSongList(context, queue, index),
        onSecondaryTap: () => showSongActions(context, song),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 4, 7),
          child: Row(
            children: [
              SizedBox(
                width: 26,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: top ? 14 : 12.5,
                    fontWeight: top ? FontWeight.w800 : FontWeight.w600,
                    color: top ? AppColors.accent : context.neutral(0.32),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              CoverArt(
                url: app.api.coverUrl(song.cover, source: song.source),
                size: 42,
                radius: 11,
                seed: song.name,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (playing) ...[
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 13,
                            color: AppColors.accent,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            song.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: playing ? AppColors.accent : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.displayArtist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.42),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (song.duration > 0)
                Text(
                  song.durationText,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.neutral(0.3),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '更多',
                onPressed: () => showSongActions(context, song),
                icon: Icon(
                  Icons.more_horiz_rounded,
                  size: 18,
                  color: context.neutral(0.35),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MoreCharts extends StatelessWidget {
  const _MoreCharts({
    required this.charts,
    required this.sourceName,
    required this.onOpen,
    required this.columns,
    this.limit = 6,
    this.onAll,
  });

  final List<TopList> charts;
  final String sourceName;
  final ValueChanged<TopList> onOpen;
  final int columns;
  final int limit;
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context) {
    if (charts.isEmpty) return const SizedBox.shrink();
    final shown = charts.take(limit).toList();
    final rows = <Widget>[];
    for (var i = 0; i < shown.length; i += columns) {
      final slice = shown.sublist(
        i,
        (i + columns) > shown.length ? shown.length : i + columns,
      );
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: i + columns < shown.length ? 14 : 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < columns; c++) ...[
                if (c > 0) const SizedBox(width: 12),
                Expanded(
                  child: c < slice.length
                      ? _ChartCard(
                          chart: slice[c],
                          sourceName: sourceName,
                          onTap: () => onOpen(slice[c]),
                        )
                      : const SizedBox(),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Head(
          title: '更多榜单',
          action: onAll == null ? null : '全部榜单',
          onAction: onAll,
        ),
        ...rows,
      ],
    );
  }
}

/// Soundisle signature hero: an ambient "sonic shore" banner.
class _SoundShoreHero extends StatelessWidget {
  const _SoundShoreHero({
    required this.onSearch,
    required this.onSurprise,
    required this.nowPlaying,
    required this.coverUrl,
    required this.onOpenPlayer,
  });

  final VoidCallback onSearch;
  final VoidCallback onSurprise;
  final Song? nowPlaying;
  final String coverUrl;
  final VoidCallback onOpenPlayer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final song = nowPlaying;
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: AppColors.accent.withValues(alpha: dark ? 0.22 : 0.16),
        ),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            AppColors.accent.withValues(alpha: dark ? 0.28 : 0.16),
            AppColors.accentAlt.withValues(alpha: dark ? 0.18 : 0.10),
            scheme.surfaceContainerLow.withValues(alpha: dark ? 0.72 : 0.92),
          ],
          stops: const [0.0, 0.45, 1.0],
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.accent.withValues(alpha: dark ? 0.16 : 0.10),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final compact = c.maxWidth < 760;
          final left = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: AppColors.accentAlt,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.accentAlt.withValues(alpha: 0.7),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'SOUND ISLE  ·  声屿',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.6,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                '今天，想听点什么？',
                style: TextStyle(
                  fontSize: compact ? 26 : 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  height: 1.15,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '在自己的岛上听歌，跨音源发现新声音。',
                style: TextStyle(
                  fontSize: 13.5,
                  height: 1.5,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed: () {
                      HapticFeedback.mediumImpact();
                      onSurprise();
                    },
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: const Text('随便听听'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: AppColors.onAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      textStyle: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onSearch,
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('去搜索'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      side: BorderSide(
                        color: scheme.outline.withValues(alpha: 0.5),
                      ),
                      foregroundColor: scheme.onSurface,
                      textStyle: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );

          final nowCard = _NowDriftingCard(
            song: song,
            coverUrl: coverUrl,
            onTap: onOpenPlayer,
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [left, const SizedBox(height: 18), nowCard],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(flex: 6, child: left),
              const SizedBox(width: 24),
              Expanded(flex: 4, child: nowCard),
            ],
          );
        },
      ),
    );
  }
}

/// Google Play-style "jump back in" shelf: recent tracks as compact cover
/// cards that resume playback from the tapped row.
class _RecentShelf extends StatelessWidget {
  const _RecentShelf({required this.songs, required this.compact});

  final List<Song> songs;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final cardWidth = compact ? 132.0 : 152.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Head(title: '继续聆听'),
        SizedBox(
          height: cardWidth + 58,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: songs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final song = songs[index];
              final artist = song.displayArtist.isEmpty
                  ? app.sourceName(song.source)
                  : song.displayArtist;
              return SizedBox(
                width: cardWidth,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    mouseCursor: SystemMouseCursors.click,
                    borderRadius: BorderRadius.circular(16),
                    hoverColor: context.neutral(0.05),
                    onTap: () => playSongList(context, songs, index),
                    onSecondaryTap: () => showSongActions(context, song),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CoverArt(
                          url: app.api.coverUrl(
                            song.cover,
                            source: song.source,
                          ),
                          size: cardWidth,
                          radius: 16,
                          seed: song.displayName,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          song.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.1,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.neutral(0.45),
                          ),
                        ),
                      ],
                    ),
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

/// Today's mix card under the hero. It is assembled on-device from favorites,
/// recent plays and already-loaded charts/hot songs, so opening home never
/// issues an extra network request for it.
class _DailyMixCard extends StatelessWidget {
  const _DailyMixCard({
    required this.songs,
    required this.personalized,
    required this.onPlay,
  });

  final List<Song> songs;
  final bool personalized;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final subtitle = personalized ? '根据收藏与最近播放生成' : '由今日榜单与热门填充';
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 420;
        return Container(
          padding: EdgeInsets.fromLTRB(
            compact ? 14 : 18,
            14,
            compact ? 12 : 16,
            14,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: AppColors.accentAlt.withValues(alpha: dark ? 0.24 : 0.20),
            ),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.accentAlt.withValues(alpha: dark ? 0.16 : 0.12),
                AppColors.accent.withValues(alpha: dark ? 0.12 : 0.07),
                scheme.surfaceContainerLow.withValues(
                  alpha: dark ? 0.74 : 0.92,
                ),
              ],
              stops: const [0, 0.5, 1],
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.accentAlt.withValues(
                  alpha: dark ? 0.10 : 0.07,
                ),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: compact ? 44 : 50,
                height: compact ? 44 : 50,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: context.accentGradient,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.28),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: compact ? 21 : 24,
                  color: AppColors.onAccent,
                ),
              ),
              SizedBox(width: compact ? 12 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          '每日推荐',
                          style: TextStyle(
                            fontSize: compact ? 15.5 : 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            '${songs.length} 首',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accent,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: context.neutral(0.5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: '播放每日推荐',
                child: FilledButton.icon(
                  onPressed: onPlay,
                  style: FilledButton.styleFrom(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 12 : 15,
                      vertical: 10,
                    ),
                    minimumSize: const Size(0, 40),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('播放'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NowDriftingCard extends StatelessWidget {
  const _NowDriftingCard({
    required this.song,
    required this.coverUrl,
    required this.onTap,
  });
  final Song? song;
  final String coverUrl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final has = song != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: has ? onTap : null,
        borderRadius: BorderRadius.circular(22),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh.withValues(
              alpha: dark ? 0.55 : 0.72,
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Row(
            children: [
              CoverArt(
                url: coverUrl,
                size: 84,
                radius: 18,
                seed: song?.displayName ?? 'Soundisle',
                icon: Icons.waves_rounded,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      has ? '正在漂流' : '声屿待命',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: AppColors.accent,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      has ? song!.displayName : '从一首歌开始',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      has
                          ? (song!.displayArtist.isEmpty
                                ? song!.source
                                : song!.displayArtist)
                          : '你的本地与在线音乐，都在这里汇合',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                has
                    ? Icons.play_circle_filled_rounded
                    : Icons.graphic_eq_rounded,
                size: 30,
                color: has
                    ? AppColors.accent
                    : scheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.chart,
    required this.sourceName,
    required this.onTap,
  });

  final TopList chart;
  final String sourceName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final source = chart.source.isEmpty
        ? sourceName
        : app.sourceName(chart.source);
    final detail = chart.updateFrequency.isNotEmpty
        ? chart.updateFrequency
        : (chart.trackCount > 0 ? '${chart.trackCount} 首' : source);
    return ClickCursor(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: context.subtleBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.md),
              child: AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CoverArt(
                      url: app.api.coverUrl(chart.cover, source: chart.source),
                      size: double.infinity,
                      radius: 0,
                      seed: chart.name,
                      icon: Icons.leaderboard_rounded,
                    ),
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: onTap,
                        hoverColor: Colors.black.withValues(alpha: 0.12),
                        child: Container(
                          alignment: Alignment.bottomRight,
                          padding: const EdgeInsets.all(8),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.play_arrow_rounded,
                              size: 19,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    chart.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: context.neutral(0.42),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 方案 A 英雄区：前三名封面拼贴 + 底部渐晕 + 大字榜单名 + 播放 FAB，
/// 整卡可点进榜单详情。全部由内置 Stack/InkWell/IconButton 组装。
class _HeroBlock extends StatelessWidget {
  const _HeroBlock({
    required this.chart,
    required this.songs,
    required this.onPlay,
    required this.onOpen,
  });

  final TopList chart;
  final List<Song> songs;
  final VoidCallback onPlay;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final covers = songs.take(3).toList();
    final meta = [
      chart.source.isEmpty ? '主推榜单' : app.sourceName(chart.source),
      if (chart.updateFrequency.isNotEmpty) chart.updateFrequency,
    ].join(' · ');

    // 只返回裸 CoverArt：外层调用处（Row/Column）已经包了 Expanded，
    // 这里再包一层会形成嵌套 Expanded，触发 ParentDataWidget 竞争报错。
    Widget coverTile(Song? song) {
      return CoverArt(
        url: song == null
            ? ''
            : app.api.coverUrl(song.cover, source: song.source),
        size: double.infinity,
        radius: 0,
        seed: song?.name ?? chart.name,
        icon: Icons.leaderboard_rounded,
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.xl),
      child: SizedBox(
        height: 232,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (covers.isEmpty)
              CoverArt(
                url: app.api.coverUrl(chart.cover, source: chart.source),
                size: double.infinity,
                radius: 0,
                seed: chart.name,
                icon: Icons.leaderboard_rounded,
              )
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 7, child: coverTile(covers.first)),
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: coverTile(
                            covers.length > 1 ? covers[1] : null,
                          ),
                        ),
                        Expanded(
                          child: coverTile(
                            covers.length > 2 ? covers[2] : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            // 底部渐晕，保证白字可读。
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Color(0xE606090B),
                    Color(0x5906090B),
                    Color(0x1406090B),
                  ],
                  stops: [0, 0.55, 1],
                ),
              ),
            ),
            // 整卡点击进详情；文字/FAB 在其后声明，保持可点。
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onOpen,
                  mouseCursor: SystemMouseCursors.click,
                ),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 13,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    meta,
                    style: TextStyle(
                      fontSize: 10.5,
                      letterSpacing: 1,
                      color: Colors.white.withValues(alpha: 0.62),
                    ),
                  ),
                  Text(
                    chart.name.isEmpty ? '主推榜单' : chart.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      height: 1.2,
                      color: Colors.white,
                    ),
                  ),
                  if (songs.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Text(
                          '①',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            fontStyle: FontStyle.italic,
                            color: AppColors.accent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '${songs.first.name} — ${songs.first.artist}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: IconButton.filled(
                tooltip: '播放全部',
                onPressed: onPlay,
                icon: const Icon(Icons.play_arrow_rounded, size: 24),
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 方案 A 榜单卡带：Google Play 式横滑书架，封面在上、标题与更新信息在下。
class _ChartStrip extends StatelessWidget {
  const _ChartStrip({required this.charts, required this.onOpen, this.onAll});

  final List<TopList> charts;
  final ValueChanged<TopList> onOpen;
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context) {
    if (charts.isEmpty) return const SizedBox.shrink();
    final app = context.watch<AppState>();
    final phone = MediaQuery.sizeOf(context).width < 560;
    final cardWidth = phone ? 104.0 : 120.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Head(
          title: '更多榜单',
          action: onAll == null ? null : '全部榜单',
          onAction: onAll,
        ),
        SizedBox(
          height: cardWidth + 62,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: charts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, index) {
              final chart = charts[index];
              final meta = chart.updateFrequency.isNotEmpty
                  ? chart.updateFrequency
                  : (chart.trackCount > 0
                        ? '${chart.trackCount} 首'
                        : app.sourceName(chart.source));
              return SizedBox(
                width: cardWidth,
                child: HoverLift(
                  child: Material(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                    child: InkWell(
                      mouseCursor: SystemMouseCursors.click,
                      borderRadius: BorderRadius.circular(16),
                      hoverColor: context.neutral(0.05),
                      onTap: () => onOpen(chart),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CoverArt(
                            url: app.api.coverUrl(
                              chart.cover,
                              source: chart.source,
                            ),
                            size: cardWidth,
                            radius: 16,
                            seed: chart.name,
                            icon: Icons.leaderboard_rounded,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            chart.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: context.neutral(0.42),
                            ),
                          ),
                        ],
                      ),
                    ),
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
