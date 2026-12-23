part of 'history_page.dart';

// --------------------------------------------------------------- formatting

String _fmtListenTotal(double seconds) {
  final value = seconds.round();
  if (value <= 0) return '0 分钟';
  if (value < 60) return '$value 秒';
  final hours = value ~/ 3600;
  final minutes = (value % 3600) ~/ 60;
  if (hours > 0) {
    return minutes > 0 ? '$hours 小时 $minutes 分钟' : '$hours 小时';
  }
  return '$minutes 分钟';
}

String _fmtListenShort(double seconds) {
  final value = seconds.round();
  if (value <= 0) return '0 分钟';
  if (value < 60) return '$value 秒';
  final hours = value ~/ 3600;
  final minutes = (value % 3600) ~/ 60;
  if (hours > 0) {
    return minutes > 0 ? '$hours 小时 $minutes 分' : '$hours 小时';
  }
  return '$minutes 分钟';
}

String _fmtClock(double seconds) {
  final total = seconds.round().clamp(0, 864000);
  final minutes = total ~/ 60;
  final secs = total % 60;
  return '$minutes:${secs.toString().padLeft(2, '0')}';
}

String _fmtTick(double seconds) {
  final value = seconds.round();
  if (value < 60) return '${value}s';
  final minutes = value ~/ 60;
  if (minutes < 60) return '${minutes}分';
  final hours = minutes / 60;
  return '${hours.toStringAsFixed(hours >= 10 ? 0 : 1)}时';
}

String _weekdayLabel(DateTime day) =>
    const ['一', '二', '三', '四', '五', '六', '日'][day.weekday - 1];

// ---------------------------------------------------------------- statistics

class _ListeningHero extends StatelessWidget {
  const _ListeningHero({required this.stats, required this.rangeDays});

  final PlaybackStats stats;
  final int rangeDays;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final accentAlt = AppColors.accentAlt;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final rangeLabel = switch (rangeDays) {
      30 => '近 30 天收听',
      7 => '近 7 天收听',
      _ => '累计收听',
    };
    final average = stats.totalPlays > 0
        ? stats.totalListenedSeconds / stats.totalPlays
        : 0.0;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: dark ? 0.26 : 0.14),
            accentAlt.withValues(alpha: dark ? 0.10 : 0.08),
            Theme.of(context).colorScheme.surface.withValues(alpha: 0.72),
          ],
        ),
        border: Border.all(color: accent.withValues(alpha: 0.22)),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -10,
            top: -18,
            child: Icon(
              Icons.graphic_eq_rounded,
              size: 112,
              color: accent.withValues(alpha: dark ? 0.16 : 0.10),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.headphones_rounded, size: 16, color: accent),
                  const SizedBox(width: 6),
                  Text(
                    rangeLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.neutral(0.6),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${stats.totalPlays} 次播放',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.neutral(0.45),
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  _fmtListenTotal(stats.totalListenedSeconds),
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    color: Theme.of(context).colorScheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                stats.totalPlays > 0
                    ? '平均每次 ${_fmtListenShort(average)} · 听过 ${stats.uniqueSongs} 首'
                    : '还没有可统计的收听时长',
                style: TextStyle(fontSize: 12, color: context.neutral(0.48)),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _HeroChip(
                    label: '今天',
                    value: _fmtListenShort(stats.todayListenedSeconds),
                  ),
                  _HeroChip(
                    label: '本周',
                    value: _fmtListenShort(stats.weekListenedSeconds),
                  ),
                  _HeroChip(label: '今日播放', value: '${stats.todayPlays} 次'),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 10.5, color: context.neutral(0.42)),
          ),
          const SizedBox(width: 5),
          Text(
            value,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _CompletionCard extends StatelessWidget {
  const _CompletionCard({required this.stats});

  final PlaybackStats stats;

  @override
  Widget build(BuildContext context) {
    final rate = stats.completionRate.clamp(0.0, 1.0);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle_outline_rounded,
                size: 15,
                color: AppColors.accent,
              ),
              const SizedBox(width: 6),
              const Text(
                '收听完整度',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                '${(rate * 100).round()}%',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.accent,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: LinearProgressIndicator(
              value: rate,
              minHeight: 6,
              backgroundColor: context.neutral(0.08),
              valueColor: AlwaysStoppedAnimation<Color>(AppColors.accent),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '完整听完 ${stats.completedPlays} 次 · 提前跳过 ${stats.skippedPlays} 次',
            style: TextStyle(fontSize: 11, color: context.neutral(0.45)),
          ),
        ],
      ),
    );
  }
}

class _WeeklyChart extends StatelessWidget {
  const _WeeklyChart({required this.daily});

  final List<HistoryDayStat> daily;

  @override
  Widget build(BuildContext context) {
    final days = daily.length > 7 ? daily.sublist(daily.length - 7) : daily;
    final hasListen = days.any((day) => day.listenedSeconds > 0);
    double valueOf(HistoryDayStat day) =>
        hasListen ? day.listenedSeconds : day.plays.toDouble();
    final maxValue = days.fold<double>(
      0,
      (max, day) => math.max(max, valueOf(day)),
    );
    final total = days.fold<double>(0, (sum, day) => sum + day.listenedSeconds);
    final today = DateTime.now();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '最近 7 天',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                total > 0
                    ? '共 ${_fmtListenShort(total)}'
                    : (hasListen ? '暂无收听' : '暂无播放'),
                style: TextStyle(
                  fontSize: 11,
                  color: context.neutral(0.42),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 108,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final day in days)
                  Expanded(
                    child: _DayBar(
                      day: day,
                      value: valueOf(day),
                      maxValue: maxValue,
                      isToday:
                          day.day != null &&
                          day.day!.year == today.year &&
                          day.day!.month == today.month &&
                          day.day!.day == today.day,
                      showListen: hasListen,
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

class _DayBar extends StatelessWidget {
  const _DayBar({
    required this.day,
    required this.value,
    required this.maxValue,
    required this.isToday,
    required this.showListen,
  });

  final HistoryDayStat day;
  final double value;
  final double maxValue;
  final bool isToday;
  final bool showListen;

  @override
  Widget build(BuildContext context) {
    final fraction = maxValue <= 0 ? 0.0 : (value / maxValue).clamp(0.0, 1.0);
    final height = value <= 0 ? 4.0 : 8.0 + fraction * 54.0;
    final accent = AppColors.accent;
    final date = day.day;
    final weekday = date == null ? '' : _weekdayLabel(date);
    final dateLabel = date == null ? day.date : '${date.month} 月 ${date.day} 日';
    final valueLabel = showListen
        ? _fmtListenShort(day.listenedSeconds)
        : '${day.plays} 次播放';
    return Semantics(
      label: '$dateLabel $valueLabel',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            SizedBox(
              height: 13,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  value <= 0 ? '' : _fmtTick(value),
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    color: isToday ? accent : context.neutral(0.4),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            AnimatedContainer(
              duration: AppMotion.resolve(
                context,
                const Duration(milliseconds: 280),
              ),
              curve: Curves.easeOutCubic,
              height: height,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(5),
                  bottom: Radius.circular(3),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: value <= 0
                      ? [context.neutral(0.10), context.neutral(0.05)]
                      : isToday
                      ? [accent, accent.withValues(alpha: 0.72)]
                      : [
                          accent.withValues(alpha: 0.42),
                          accent.withValues(alpha: 0.20),
                        ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isToday ? '今' : weekday,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                color: isToday ? accent : context.neutral(0.40),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RhythmCard extends StatelessWidget {
  const _RhythmCard({required this.hourly});

  final List<HistoryHourStat> hourly;

  @override
  Widget build(BuildContext context) {
    final hours = List<HistoryHourStat>.generate(
      24,
      (index) =>
          index < hourly.length ? hourly[index] : HistoryHourStat(hour: index),
    );
    final hasListen = hours.any((hour) => hour.listenedSeconds > 0);
    double valueOf(HistoryHourStat hour) =>
        hasListen ? hour.listenedSeconds : hour.plays.toDouble();
    var peak = 0;
    var maxValue = 0.0;
    for (var i = 0; i < hours.length; i++) {
      final value = valueOf(hours[i]);
      if (value > maxValue) {
        maxValue = value;
        peak = i;
      }
    }
    final accent = AppColors.accent;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '收听时段',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                maxValue > 0
                    ? '${peak.toString().padLeft(2, '0')} 点最常听'
                    : '暂无时段数据',
                style: TextStyle(
                  fontSize: 11,
                  color: context.neutral(0.42),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 58,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < hours.length; i++)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Container(
                        height: maxValue <= 0
                            ? 3
                            : 4 + (valueOf(hours[i]) / maxValue) * 50,
                        decoration: BoxDecoration(
                          color: maxValue <= 0 || valueOf(hours[i]) <= 0
                              ? context.neutral(0.08)
                              : i == peak
                              ? accent
                              : accent.withValues(
                                  alpha:
                                      0.18 +
                                      0.30 * (valueOf(hours[i]) / maxValue),
                                ),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final label in const ['0', '6', '12', '18', '23'])
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 9.5,
                    color: context.neutral(0.34),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.title, required this.hint});

  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(width: 9),
        Text(
          hint,
          style: TextStyle(fontSize: 11.5, color: context.neutral(0.35)),
        ),
      ],
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '统计刷新失败：$message',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: context.neutral(0.55)),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

class _ArtistRow extends StatelessWidget {
  const _ArtistRow({
    required this.rank,
    required this.stat,
    required this.fraction,
    required this.onTap,
  });

  final int rank;
  final HistoryArtistStat stat;
  final double fraction;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final initial = stat.name.isEmpty
        ? '?'
        : String.fromCharCode(stat.name.runes.first);
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: SizedBox(
            height: 46,
            child: Stack(
              children: [
                Positioned.fill(
                  child: FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fraction.clamp(0.04, 1.0),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 20,
                        child: Text(
                          '$rank',
                          style: TextStyle(
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: rank <= 3 ? accent : context.neutral(0.32),
                          ),
                        ),
                      ),
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.16),
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          initial,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          stat.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${stat.uniqueSongs} 首'
                        '${stat.listenedSeconds > 0 ? ' · ${_fmtListenShort(stat.listenedSeconds)}' : ''}',
                        style: TextStyle(
                          fontSize: 11,
                          color: context.neutral(0.42),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${stat.playCount} 次',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.neutral(0.55),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: context.neutral(0.30),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AlbumRow extends StatelessWidget {
  const _AlbumRow({
    required this.rank,
    required this.stat,
    required this.fraction,
  });

  final int rank;
  final HistoryAlbumStat stat;
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    return Container(
      height: 42,
      margin: const EdgeInsets.only(bottom: 2),
      child: Stack(
        children: [
          Positioned.fill(
            child: FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: fraction.clamp(0.04, 1.0),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.055),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: Text(
                    '$rank',
                    style: TextStyle(
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: rank <= 3 ? accent : context.neutral(0.32),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    stat.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (stat.artist.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      stat.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.neutral(0.45),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 10),
                Text(
                  '${stat.playCount} 次',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.neutral(0.55),
                    fontFeatures: const [FontFeature.tabularFigures()],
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

class _SourceStatChip extends StatelessWidget {
  const _SourceStatChip({required this.name, required this.stat});

  final String name;
  final HistorySourceStat stat;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SourceBadge(name: name, dense: true),
          const SizedBox(width: 8),
          Text(
            '${stat.playCount} 次',
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          if (stat.listenedSeconds > 0) ...[
            const SizedBox(width: 5),
            Text(
              _fmtListenShort(stat.listenedSeconds),
              style: TextStyle(
                fontSize: 10.5,
                color: context.neutral(0.42),
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
