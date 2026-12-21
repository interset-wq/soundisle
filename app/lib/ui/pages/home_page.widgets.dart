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
                fontSize: 17,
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
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(action!),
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
                    onPressed: onSurprise,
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

/// 方案 A 榜单卡带：横滑封面卡，显式高度（规避无界高度测量坑）。
class _ChartStrip extends StatelessWidget {
  const _ChartStrip({required this.charts, required this.onOpen, this.onAll});

  final List<TopList> charts;
  final ValueChanged<TopList> onOpen;
  final VoidCallback? onAll;

  @override
  Widget build(BuildContext context) {
    if (charts.isEmpty) return const SizedBox.shrink();
    final app = context.watch<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Head(
          title: '更多榜单',
          action: onAll == null ? null : '全部榜单',
          onAction: onAll,
        ),
        SizedBox(
          height: 130,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: charts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final chart = charts[index];
              return ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 96,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CoverArt(
                        url: app.api.coverUrl(
                          chart.cover,
                          source: chart.source,
                        ),
                        size: double.infinity,
                        radius: 0,
                        seed: chart.name,
                        icon: Icons.leaderboard_rounded,
                      ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0x99000000), Color(0x00000000)],
                            stops: [0, 0.6],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 9,
                        right: 8,
                        bottom: 8,
                        child: Text(
                          chart.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => onOpen(chart),
                          mouseCursor: SystemMouseCursors.click,
                        ),
                      ),
                    ],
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

/// 榜单页骨架屏：与实际布局同构（英雄区 + 横滑卡带 + 热歌行），
/// 数据到达前的占位形状和真实 UI 一致。
class _ToplistSkeleton extends StatefulWidget {
  const _ToplistSkeleton();

  @override
  State<_ToplistSkeleton> createState() => _ToplistSkeletonState();
}

class _ToplistSkeletonState extends State<_ToplistSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.55,
        end: 1,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 断点必须与真实页面同源：home_page 用 MediaQuery 窗口宽度判定
          // twoPane/phone，而不是这里的内容宽度（窗口宽 − 页边距）。用
          // constraints 会在断点附近（如窗口 1040~1100）与真实布局错开。
          final windowWidth = MediaQuery.sizeOf(context).width;
          // >=560 同 _HotSection 的 twoColumn 阈值：热歌行成对双列。
          final twoColumn = windowWidth >= 560;
          // 同真实主推块的回退逻辑同步（home_page.dart _featuredBlock 外层）：
          // 真实块先按窗口宽过 twoPane 门槛，再用其 LayoutBuilder 的内容列宽
          // 判定"内容列 - 346 >= 420"，内容列被队列面板压窄时会回退 Hero。
          // 骨架没有真实块外层的 SliverPadding（左右各 24），换算后为
          // constraints - 48 >= 766。
          final twoPane =
              windowWidth >= 1040 && constraints.maxWidth - 48 >= 766;
          Widget hotRow(int i) => Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: context.neutral(0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 占位条宽度用占比而不是固定值：双列窄栏的 Expanded 只有
                    // 一百多像素，固定 150~210px 会横向溢出。
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: 0.62,
                      child: Container(
                        height: 12,
                        decoration: BoxDecoration(
                          color: context.neutral(0.16),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: 0.4,
                      child: Container(
                        height: 10,
                        decoration: BoxDecoration(
                          color: context.neutral(0.10),
                          borderRadius: BorderRadius.circular(6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
          Widget hotSection() {
            final rows = <Widget>[];
            if (!twoColumn) {
              for (var i = 0; i < 6; i++) {
                rows.add(hotRow(i));
                rows.add(const SizedBox(height: 14));
              }
            } else {
              for (var i = 0; i < 6; i += 2) {
                rows.add(
                  Row(
                    children: [
                      Expanded(child: hotRow(i)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: i + 1 < 6 ? hotRow(i + 1) : const SizedBox(),
                      ),
                    ],
                  ),
                );
                rows.add(const SizedBox(height: 14));
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: rows,
            );
          }

          if (twoPane) {
            // 桌面双栏：左主推榜单（标题条 + 聚光卡 + 排名行 + 按钮行），
            // 右固定 320px 的“更多榜单”2×2 封面卡；无横滑卡带。
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 180,
                              height: 14,
                              decoration: BoxDecoration(
                                color: context.neutral(0.16),
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Container(
                              height: 84,
                              decoration: BoxDecoration(
                                color: context.neutral(0.14),
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            const SizedBox(height: 12),
                            for (var i = 0; i < 4; i++) ...[
                              hotRow(i),
                              const SizedBox(height: 10),
                            ],
                            Row(
                              children: [
                                // 按钮占位用弹性宽度：110/120 固定值在双列
                                // 窄栏（~234px）会超出 3~27px。
                                Expanded(
                                  flex: 1,
                                  child: Container(
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: context.neutral(0.16),
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  flex: 2,
                                  child: Container(
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: context.neutral(0.10),
                                      borderRadius: BorderRadius.circular(15),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 26),
                      SizedBox(
                        width: 320,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 96,
                              height: 14,
                              decoration: BoxDecoration(
                                color: context.neutral(0.16),
                                borderRadius: BorderRadius.circular(7),
                              ),
                            ),
                            const SizedBox(height: 12),
                            for (var r = 0; r < 2; r++) ...[
                              Row(
                                children: [
                                  for (var c = 0; c < 2; c++) ...[
                                    if (c > 0) const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          AspectRatio(
                                            aspectRatio: 1,
                                            child: Container(
                                              decoration: BoxDecoration(
                                                color: context.neutral(0.12),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Container(
                                            width: 100,
                                            height: 10,
                                            decoration: BoxDecoration(
                                              color: context.neutral(0.14),
                                              borderRadius:
                                                  BorderRadius.circular(5),
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Container(
                                            width: 64,
                                            height: 8,
                                            decoration: BoxDecoration(
                                              color: context.neutral(0.10),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              if (r == 0) const SizedBox(height: 14),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  hotSection(),
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 英雄区
                Container(
                  height: 210,
                  decoration: BoxDecoration(
                    color: context.neutral(0.14),
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                const SizedBox(height: 24),
                // “更多榜单”标题条
                Container(
                  width: 96,
                  height: 14,
                  decoration: BoxDecoration(
                    color: context.neutral(0.16),
                    borderRadius: BorderRadius.circular(7),
                  ),
                ),
                const SizedBox(height: 12),
                // 横滑卡带
                SizedBox(
                  height: 130,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: 4,
                    separatorBuilder: (_, _) => const SizedBox(width: 10),
                    itemBuilder: (_, _) => Container(
                      width: 96,
                      decoration: BoxDecoration(
                        color: context.neutral(0.12),
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                // 热歌行 × 6（宽屏双列）
                hotSection(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _HotSection extends StatelessWidget {
  const _HotSection({
    required this.songs,
    required this.twoColumn,
    required this.player,
    required this.onPlayAll,
  });

  final List<Song> songs;
  final bool twoColumn;
  final PlayerController player;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    Widget row(int index) {
      return _HotSongRow(
        song: songs[index],
        rank: index + 1,
        queue: songs,
        index: index,
        player: player,
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: _Head(title: '热门歌曲', action: '播放全部', onAction: onPlayAll),
          ),
          if (!twoColumn)
            ...List.generate(songs.length, row)
          else
            for (var i = 0; i < songs.length; i += 2)
              Row(
                children: [
                  Expanded(child: row(i)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: i + 1 < songs.length ? row(i + 1) : const SizedBox(),
                  ),
                ],
              ),
        ],
      ),
    );
  }
}

/// 热门歌曲行：序号 + 封面 + 标题/歌手·专辑 两行 + 时长 + 更多。
/// 刻意不使用 accent：榜单区保持中性灰阶（网易云式），青蓝色只留给
/// 播放器状态等真正的操作反馈。
class _HotSongRow extends StatelessWidget {
  const _HotSongRow({
    required this.song,
    required this.rank,
    required this.queue,
    required this.index,
    required this.player,
  });

  final Song song;
  final int rank;
  final List<Song> queue;
  final int index;
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final active = player.current?.key == song.key;
    final playing = player.playing && active;
    final albumLine = [
      song.displayArtist,
      if (song.album.isNotEmpty) song.album,
    ].join(' · ');
    return Material(
      color: active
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
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '$rank',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: rank <= 3 ? FontWeight.w800 : FontWeight.w600,
                    color: rank <= 3 ? AppColors.accent : context.neutral(0.45),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              CoverArt(
                url: app.api.coverUrl(song.cover, source: song.source),
                size: 46,
                radius: 12,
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
                            color: context.neutral(0.92),
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            song.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: active ? context.neutral(0.92) : null,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      albumLine,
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
              const SizedBox(width: 10),
              if (song.duration > 0)
                Text(
                  song.durationText,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.neutral(0.45),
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
                  color: context.neutral(0.45),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
