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

class _SearchSourceStatusCard extends StatelessWidget {
  const _SearchSourceStatusCard();

  String _statusLabel(SourceStatus? status, SourceInfo source) {
    if (status == null) {
      if (source.previewOnly) return '仅试听';
      if (source.needsConfig) return '需配置凭据';
      return '就绪';
    }
    switch (status.status) {
      case 'ready':
        return status.cookieConfigured ? '就绪 · 已配置凭据' : '就绪';
      case 'needs_login':
        return '需登录';
      case 'needs_config':
        return '需配置凭据';
      case 'preview_only':
        return '仅试听';
      case 'degraded':
        return '暂不可用';
      default:
        return status.status;
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final sources = app.enabledSources;
    if (sources.isEmpty) return const SizedBox.shrink();
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.hub_outlined, size: 17, color: AppColors.accent),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '音源能力与状态',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              if (app.sourceStatusLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  ),
                )
              else
                IconButton(
                  tooltip: '刷新音源状态',
                  visualDensity: VisualDensity.compact,
                  onPressed: () =>
                      app.refreshSourceStatuses(probe: true, refresh: true),
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '静态能力来自内置 music-lib 适配器；网络/限流错误只影响当前状态，不会变成永久不支持。',
            style: TextStyle(
              fontSize: 11,
              height: 1.4,
              color: context.neutral(0.46),
            ),
          ),
          if (app.sourceStatusError.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '状态探测失败：${app.sourceStatusError}',
              style: TextStyle(fontSize: 11, color: _warningInk(context)),
            ),
          ],
          const SizedBox(height: 8),
          for (final source in sources) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8, right: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 7,
                    runSpacing: 4,
                    children: [
                      SourceBadge(name: source.name),
                      Text(
                        _statusLabel(app.sourceStatus(source.id), source),
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: app.sourceStatus(source.id)?.degraded == true
                              ? _warningInk(context)
                              : context.neutral(0.56),
                        ),
                      ),
                      Text(
                        source.capabilitySummary,
                        style: TextStyle(
                          fontSize: 11,
                          color: context.neutral(0.42),
                        ),
                      ),
                    ],
                  ),
                  if (_detail(source, app.sourceStatus(source.id))
                      case final detail?)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        detail,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.35,
                          color: context.neutral(0.4),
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

  String? _detail(SourceInfo source, SourceStatus? status) {
    if (status != null && status.lastError.isNotEmpty) {
      return '最近失败：${status.lastError}'
          '${status.lastErrorKind.isEmpty ? '' : '（${status.lastErrorKind}）'}';
    }
    if (status != null && status.needsLogin) {
      final hint = source.credentialHint.isNotEmpty
          ? source.credentialHint
          : status.credentialHint;
      if (hint.isNotEmpty) return hint;
    }
    if (source.credentialHint.isNotEmpty &&
        (source.qrLogin || source.cookieLogin)) {
      return source.credentialHint;
    }
    if (source.caveats.isNotEmpty) return source.caveats.join('；');
    if (source.note.isNotEmpty) return source.note;
    return null;
  }
}

class _SourceStatusPanel extends StatelessWidget {
  const _SourceStatusPanel({
    required this.response,
    required this.kind,
    this.onRetryFailed,
    this.retrying = false,
  });

  final SearchResponse response;
  final String kind;
  final VoidCallback? onRetryFailed;
  final bool retrying;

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
    final skipped = groups
        .where((g) => g.skipped)
        .map((g) => '${g.name.isEmpty ? g.source : g.name}：${g.skipReason}')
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
          if (skipped.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              '已跳过不支持该功能的音源：${skipped.join('；')}',
              style: TextStyle(
                fontSize: 11,
                height: 1.4,
                color: context.neutral(0.46),
              ),
            ),
          ],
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
          if (onRetryFailed != null && errors.isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: retrying ? null : onRetryFailed,
                icon: retrying
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Icon(Icons.refresh_rounded, size: 15),
                label: Text(retrying ? '正在重试失败音源…' : '重试失败音源'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  textStyle: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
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
    final skipped = group.skipped;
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
              color: context.neutral(
                (failed || skipped) && count == 0 ? 0.34 : 0.55,
              ),
            ),
          ),
          if (failed) ...[
            const SizedBox(width: 5),
            Icon(
              Icons.error_outline_rounded,
              size: 14,
              color: _warningInk(context),
            ),
          ] else if (skipped) ...[
            const SizedBox(width: 5),
            Icon(
              Icons.remove_circle_outline_rounded,
              size: 13,
              color: context.neutral(0.38),
            ),
          ],
        ],
      ),
    );
    if (failed) return Tooltip(message: group.error, child: chip);
    if (skipped) {
      return Tooltip(
        message: group.skipReason.isEmpty ? '该音源不支持此功能' : group.skipReason,
        child: chip,
      );
    }
    return chip;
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

/// Results skeleton matching the real search layout: a status-panel card,
/// summary/toolbar row, then either dense song rows inside a card or the
/// responsive playlist/album card grid.
class _SearchResultsSkeleton extends StatefulWidget {
  const _SearchResultsSkeleton({required this.type});

  final String type;

  @override
  State<_SearchResultsSkeleton> createState() => _SearchResultsSkeletonState();
}

class _SearchResultsSkeletonState extends State<_SearchResultsSkeleton>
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
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? Colors.white : Colors.black;
    final fill = ink.withValues(alpha: dark ? 0.06 : 0.05);
    final line = ink.withValues(alpha: dark ? 0.10 : 0.08);
    final lineSoft = ink.withValues(alpha: dark ? 0.07 : 0.055);
    Widget block(double height, {double? width, double radius = 6}) {
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(radius),
        ),
      );
    }

    final skeleton = FadeTransition(
      opacity: Tween<double>(
        begin: 0.55,
        end: 1,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final horizontal = width < 560 ? 16.0 : 24.0;
          final statusPanel = Container(
            height: 46,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: context.subtleBorder),
            ),
          );
          final toolbar = Row(
            children: [
              Expanded(child: block(12, radius: 6)),
              const SizedBox(width: 12),
              Container(
                width: 132,
                height: 32,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
              ),
            ],
          );

          if (widget.type == 'song') {
            return ListView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
              children: [
                statusPanel,
                const SizedBox(height: 12),
                toolbar,
                const SizedBox(height: 14),
                SectionCard(
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 4,
                  ),
                  child: const LoadingList(
                    count: 7,
                    columns: 1,
                    padding: EdgeInsets.symmetric(horizontal: 8),
                  ),
                ),
              ],
            );
          }

          final columns = width >= 1180
              ? 6
              : width >= 940
              ? 5
              : width >= 700
              ? 4
              : width >= 460
              ? 3
              : 2;
          const spacing = 14.0;
          final tileWidth =
              (width - horizontal * 2 - spacing * (columns - 1)) / columns;
          Widget card() => SizedBox(
            width: tileWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: Container(
                    decoration: BoxDecoration(
                      color: line,
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 13,
                  width: tileWidth * 0.92,
                  decoration: BoxDecoration(
                    color: line,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  height: 13,
                  width: tileWidth * 0.62,
                  decoration: BoxDecoration(
                    color: line,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                const SizedBox(height: 5),
                Container(
                  height: 11,
                  width: tileWidth * 0.45,
                  decoration: BoxDecoration(
                    color: lineSoft,
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ],
            ),
          );
          return ListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 0),
            children: [
              statusPanel,
              const SizedBox(height: 12),
              block(12, width: 220),
              const SizedBox(height: 14),
              block(12, width: 96),
              const SizedBox(height: 10),
              Wrap(
                spacing: spacing,
                runSpacing: 18,
                children: [for (var i = 0; i < columns * 3; i++) card()],
              ),
            ],
          );
        },
      ),
    );
    return skeleton;
  }
}
