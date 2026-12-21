part of 'search_page.dart';

Color _warningInk(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFFFC857)
    : const Color(0xFF9A6700);

class _SearchTabsBar extends StatelessWidget {
  const _SearchTabsBar({required this.controller});

  final TabController controller;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.subtleBorder),
      ),
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        dividerColor: Colors.transparent,
        labelColor: AppColors.accent,
        unselectedLabelColor: context.neutral(0.48),
        labelStyle: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
        unselectedLabelStyle: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
        labelPadding: const EdgeInsets.symmetric(horizontal: 12),
        tabs: const [
          Tab(
            height: 34,
            child: _TabLabel(icon: Icons.music_note_rounded, text: '单曲'),
          ),
          Tab(
            height: 34,
            child: _TabLabel(icon: Icons.queue_music_rounded, text: '歌单'),
          ),
          Tab(
            height: 34,
            child: _TabLabel(icon: Icons.album_rounded, text: '专辑'),
          ),
        ],
      ),
    );
  }
}

class _TabLabel extends StatelessWidget {
  const _TabLabel({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icon, size: 15), const SizedBox(width: 5), Text(text)],
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: AppColors.accent),
        const SizedBox(width: 6),
        Text(
          title,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _SearchChip extends StatelessWidget {
  const _SearchChip({
    required this.label,
    required this.onTap,
    this.icon,
    this.onDelete,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final shape = const RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(AppRadius.pill)),
    );
    final labelStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: context.neutral(0.72),
    );
    if (onDelete != null) {
      return InputChip(
        label: Text(label),
        avatar: icon == null
            ? null
            : Icon(icon, size: 14, color: context.neutral(0.4)),
        labelStyle: labelStyle,
        backgroundColor: context.subtleFill,
        side: BorderSide(color: context.subtleBorder),
        shape: shape,
        deleteIcon: Icon(
          Icons.close_rounded,
          size: 14,
          color: context.neutral(0.4),
        ),
        deleteIconColor: context.neutral(0.4),
        onDeleted: onDelete,
        onPressed: onTap,
      );
    }
    return ActionChip(
      label: Text(label),
      avatar: icon == null
          ? null
          : Icon(icon, size: 14, color: context.neutral(0.4)),
      labelStyle: labelStyle,
      backgroundColor: context.subtleFill,
      side: BorderSide(color: context.subtleBorder),
      shape: shape,
      onPressed: onTap,
    );
  }
}

class _SourceNameLabel extends StatelessWidget {
  const _SourceNameLabel({required this.source});

  final String source;

  @override
  Widget build(BuildContext context) {
    String name = source;
    try {
      name = context.watch<AppState>().sourceName(source);
    } catch (_) {}
    return SourceBadge(name: name, dense: true);
  }
}

class _HotRow extends StatefulWidget {
  const _HotRow({required this.index, required this.song, required this.onTap});

  final int index;
  final Song song;
  final VoidCallback onTap;

  @override
  State<_HotRow> createState() => _HotRowState();
}

class _HotRowState extends State<_HotRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final top = widget.index < 3;
    final song = widget.song;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: _hover
                ? Theme.of(context).colorScheme.surfaceContainerHigh
                      .withValues(alpha: 0.55)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text(
                  '${widget.index + 1}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: top ? FontWeight.w800 : FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: top ? AppColors.accent : context.neutral(0.32),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      song.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.displayArtist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.45),
                      ),
                    ),
                  ],
                ),
              ),
              if (song.duration > 0) ...[
                const SizedBox(width: 8),
                Text(
                  song.durationText,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: context.neutral(0.38),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              AnimatedOpacity(
                duration: const Duration(milliseconds: 120),
                opacity: _hover ? 1 : 0,
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 18,
                  color: context.neutral(0.6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceStatusPanel extends StatelessWidget {
  const _SourceStatusPanel({required this.response, required this.kind});

  final SearchResponse response;
  final String kind;

  String get _unit => kind == 'song'
      ? '首'
      : kind == 'album'
      ? '张'
      : '个';

  @override
  Widget build(BuildContext context) {
    final groups = response.groups;
    final errors = groups
        .where((g) => g.error.isNotEmpty)
        .map((g) => '${g.name.isEmpty ? g.source : g.name}：${g.error}')
        .toSet()
        .toList();
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final group in groups)
                _SourceStatChip(
                  group: group,
                  count: kind == 'song'
                      ? group.songs.length
                      : group.playlists.length,
                  unit: _unit,
                ),
            ],
          ),
          if (errors.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _warningInk(context).withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                border: Border.all(
                  color: _warningInk(context).withValues(alpha: 0.28),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.warning_amber_rounded,
                      size: 15,
                      color: _warningInk(context),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      '部分音源未返回完整结果：${errors.join('；')}',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.4,
                        color: context.neutral(0.64),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceStatChip extends StatelessWidget {
  const _SourceStatChip({
    required this.group,
    required this.count,
    required this.unit,
  });

  final SourceResult group;
  final int count;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final failed = group.error.isNotEmpty;
    final displayName = group.name.isEmpty ? group.source : group.name;
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SourceBadge(name: displayName, dense: true),
          const SizedBox(width: 6),
          Text(
            '$count $unit',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: context.neutral(failed && count == 0 ? 0.34 : 0.55),
            ),
          ),
          if (failed) ...[
            const SizedBox(width: 5),
            Icon(
              Icons.error_outline_rounded,
              size: 14,
              color: _warningInk(context),
            ),
          ],
        ],
      ),
    );
    if (!failed) return chip;
    return Tooltip(message: group.error, child: chip);
  }
}

class _ResultsToolbar extends StatelessWidget {
  const _ResultsToolbar({
    required this.summary,
    required this.bySource,
    required this.onChanged,
  });

  final String summary;
  final bool bySource;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final toggle = Wrap(
      spacing: 8,
      children: [
        PillChip(
          label: '智能聚合',
          selected: !bySource,
          onTap: () => onChanged(false),
        ),
        PillChip(
          label: '按来源',
          selected: bySource,
          onTap: () => onChanged(true),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final text = Text(
          summary,
          style: TextStyle(fontSize: 11.5, color: context.neutral(0.48)),
        );
        if (constraints.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [text, const SizedBox(height: 8), toggle],
          );
        }
        return Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: 12),
            toggle,
          ],
        );
      },
    );
  }
}

class _FlagBadge extends StatelessWidget {
  const _FlagBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: color.withValues(alpha: 0.3), width: 0.7),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          color: color,
          height: 1.2,
        ),
      ),
    );
  }
}

class _AggregatedSongRow extends StatelessWidget {
  const _AggregatedSongRow({
    required this.entry,
    required this.index,
    required this.songs,
  });

  final AggregatedSong entry;
  final int index;
  final List<Song> songs;

  @override
  Widget build(BuildContext context) {
    final song = entry.song;
    final app = context.watch<AppState>();
    final warn = _warningInk(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        hoverColor: Theme.of(context).colorScheme.surfaceContainerHigh
            .withValues(alpha: 0.5),
        onTap: () => playSongList(context, songs, index),
        onLongPress: () => showSongActions(context, song),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              CoverArt(
                url: app.api.coverUrl(song.cover, source: song.source),
                size: 48,
                radius: 14,
                seed: song.displayName,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            song.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                              height: 1.3,
                            ),
                          ),
                        ),
                        if (song.isPreview) ...[
                          const SizedBox(width: 5),
                          _FlagBadge(label: '试听', color: warn),
                        ],
                        if (song.isVip) ...[
                          const SizedBox(width: 5),
                          const _FlagBadge(
                            label: 'VIP',
                            color: Color(0xFFFFC857),
                          ),
                        ],
                        if (song.isInvalid) ...[
                          const SizedBox(width: 5),
                          const _FlagBadge(
                            label: '失效',
                            color: Color(0xFFFF6B7A),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        for (final source in entry.sources.take(3))
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: SourceBadge(name: source, dense: true),
                          ),
                        if (entry.sources.length > 3)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Text(
                              '+${entry.sources.length - 3}',
                              style: TextStyle(
                                fontSize: 9.5,
                                color: context.neutral(0.45),
                              ),
                            ),
                          ),
                        Flexible(
                          child: Text(
                            song.album.isEmpty
                                ? song.displayArtist
                                : '${song.displayArtist} · ${song.album}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: context.neutral(0.45),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (song.bitrate > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(
                    song.bitrate >= 320
                        ? 'SQ'
                        : (song.bitrate >= 192 ? 'HQ' : ''),
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: context.neutral(0.45),
                    ),
                  ),
                ),
              Text(
                song.durationText,
                style: TextStyle(
                  fontSize: 10.5,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: context.neutral(0.45),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: '更多操作',
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 18,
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

class _RawSongGroupCard extends StatelessWidget {
  const _RawSongGroupCard({required this.group, required this.onPlay});

  final SourceResult group;
  final ValueChanged<int> onPlay;

  @override
  Widget build(BuildContext context) {
    final label = group.name.isEmpty ? group.source : group.name;
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SourceGroupHeader(
            group: group,
            countLabel: '${group.songs.length} 首原始结果',
            embedded: true,
          ),
          if (group.error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: _warningInk(context),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '$label：${group.error}',
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.55),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (group.songs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Text(
                '这个音源没有返回歌曲',
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.42)),
              ),
            )
          else
            for (var i = 0; i < group.songs.length; i++)
              SongTile(
                song: group.songs[i],
                queue: group.songs,
                index: i,
                showSource: false,
                dense: true,
                onTap: () => onPlay(i),
              ),
        ],
      ),
    );
  }
}

class _SourceGroupHeader extends StatelessWidget {
  const _SourceGroupHeader({
    required this.group,
    required this.countLabel,
    this.embedded = false,
  });

  final SourceResult group;
  final String countLabel;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final label = group.name.isEmpty ? group.source : group.name;
    final row = Row(
      children: [
        SourceBadge(name: label),
        const SizedBox(width: 8),
        Text(
          countLabel,
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w500,
            color: context.neutral(0.45),
          ),
        ),
        if (group.error.isNotEmpty) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: group.error,
            child: Icon(
              Icons.error_outline_rounded,
              size: 15,
              color: _warningInk(context),
            ),
          ),
        ],
        const Spacer(),
        if (group.tookMs > 0)
          Text(
            '${group.tookMs}ms',
            style: TextStyle(fontSize: 10, color: context.neutral(0.34)),
          ),
      ],
    );
    if (embedded) return row;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.subtleBorder),
      ),
      child: row,
    );
  }
}
