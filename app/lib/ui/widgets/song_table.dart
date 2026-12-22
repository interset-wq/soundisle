import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../responsive.dart';
import '../theme.dart';
import 'cover_art.dart';

/// A byte count as a short human label: 4.2 MB, 812 KB, 1.24 GB.
String formatBytes(int bytes) {
  if (bytes <= 0) return '—';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// Column layout shared by every desktop song table: `#` 38 / title flex 5 /
/// artist flex 3 / album flex 3 / duration 58 / size 66 / format 74 /
/// more 34. The size column is opt-in because a stream result has nothing to
/// report there.
class SongTableHeader extends StatelessWidget {
  const SongTableHeader({
    super.key,
    this.selecting = false,
    this.leadingLabel = '#',
    this.showSize = false,
  });

  final bool selecting;
  final String leadingLabel;
  final bool showSize;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.4,
      color: context.neutral(0.38),
    );
    // Phones cannot afford the album/file columns: at 390dp they would leave
    // the title a few characters wide.
    final compact =
        MediaQuery.sizeOf(context).width < AppBreakpoints.desktop;
    // 表头无边框：行本身用圆角悬浮样式，通栏分隔线反而显乱。
    return Container(
      height: 34,
      padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
      child: Row(
        children: [
          SizedBox(
            width: compact ? 26 : 38,
            child: Text(
              selecting ? '选' : leadingLabel,
              style: style,
              textAlign: TextAlign.center,
            ),
          ),
          Expanded(flex: 5, child: Text('标题', style: style)),
          if (!compact) Expanded(flex: 3, child: Text('专辑', style: style)),
          SizedBox(
            width: compact ? 48 : 58,
            child: Text('时长', style: style, textAlign: TextAlign.right),
          ),
          if (!compact)
            SizedBox(
              width: 110,
              child: Text('文件', style: style, textAlign: TextAlign.right),
            ),
          SizedBox(width: compact ? 30 : 34),
        ],
      ),
    );
  }
}

/// One 48px row of the desktop song table.
class SongTableRow extends StatefulWidget {
  const SongTableRow({
    super.key,
    required this.song,
    required this.index,
    required this.coverUrl,
    required this.onTap,
    this.onLongPress,
    this.onMore,
    this.selected = false,
    this.selecting = false,
    this.playing = false,
    this.showIndex = true,
    this.showSize = false,
  });

  final Song song;
  final int index;
  final String coverUrl;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMore;
  final bool selected;
  final bool selecting;
  final bool playing;

  /// Search results hide the ordinal; library rows keep it.
  final bool showIndex;

  /// Only the local library knows a file size, so the column is opt-in.
  final bool showSize;

  @override
  State<SongTableRow> createState() => _SongTableRowState();
}

class _SongTableRowState extends State<SongTableRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final selected = widget.selected;
    final format = [
      widget.song.ext.isEmpty ? '' : widget.song.ext.toUpperCase(),
      if (widget.song.bitrate > 0)
        widget.song.bitrate >= 1000
            ? '${(widget.song.bitrate / 1000).toStringAsFixed(0)}k'
            : '${widget.song.bitrate}',
    ].where((part) => part.isNotEmpty).join(' ');
    final compact = MediaQuery.sizeOf(context).width < AppBreakpoints.desktop;
    final artist = widget.song.displayArtist.isEmpty
        ? '未知艺术家'
        : widget.song.displayArtist;
    // The compact row hides the album/file columns, so fold the format and
    // size into the artist line instead of dropping them.
    final compactDetails = [
      format,
      if (widget.showSize) formatBytes(widget.song.size),
    ].where((part) => part.isNotEmpty && part != '—').join(' · ');
    final secondary = compact && compactDetails.isNotEmpty
        ? '$artist · $compactDetails'
        : artist;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Container(
          height: kSongRowExtent,
          margin: const EdgeInsets.symmetric(vertical: 2),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.12)
                : (_hover
                      ? Theme.of(context).colorScheme.surfaceContainerHigh
                            .withValues(alpha: 0.55)
                      : Colors.transparent),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.25)
                  : Colors.transparent,
            ),
          ),
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14),
          child: Row(
            children: [
              SizedBox(
                width: compact ? 26 : 38,
                child: Center(
                  child: widget.selecting
                      ? Icon(
                          selected
                              ? Icons.check_circle_rounded
                              : Icons.radio_button_unchecked_rounded,
                          size: 18,
                          color: selected ? accent : context.neutral(0.25),
                        )
                      : widget.playing
                      ? const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            EqBar(delay: 0),
                            EqBar(delay: 1),
                            EqBar(delay: 2),
                          ],
                        )
                      : Text(
                          widget.showIndex ? '${widget.index + 1}' : '',
                          style: TextStyle(
                            fontSize: 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: selected ? accent : context.neutral(0.24),
                          ),
                        ),
                ),
              ),
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    CoverArt(
                      url: widget.coverUrl,
                      size: 46,
                      radius: 12,
                      seed: widget.song.displayName,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            widget.song.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: widget.playing ? accent : null,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            secondary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: context.neutral(0.48),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (!compact)
                Expanded(
                  flex: 3,
                  child: Text(
                    widget.song.album.isEmpty ? '—' : widget.song.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.neutral(0.38),
                    ),
                  ),
                ),
              SizedBox(
                width: compact ? 48 : 58,
                child: Text(
                  widget.song.durationText,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: context.neutral(0.4),
                  ),
                ),
              ),
              if (!compact)
                SizedBox(
                  width: 110,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        format.isEmpty ? '—' : format,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: context.neutral(0.4),
                        ),
                      ),
                      if (widget.showSize) ...[
                        const SizedBox(height: 1),
                        Text(
                          formatBytes(widget.song.size),
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: context.neutral(0.34),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              SizedBox(
                width: compact ? 30 : 34,
                child: (_hover || selected || compact) && widget.onMore != null
                    ? InkResponse(
                        radius: 16,
                        onTap: widget.onMore,
                        child: Icon(
                          Icons.more_horiz_rounded,
                          size: 17,
                          color: context.neutral(0.55),
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Three little bars for the row that is playing.
class EqBar extends StatefulWidget {
  const EqBar({super.key, required this.delay});

  final int delay;

  @override
  State<EqBar> createState() => _EqBarState();
}

class _EqBarState extends State<EqBar> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 620 + widget.delay * 130),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Container(
          width: 2,
          height: 4 + 8 * _controller.value,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(1),
          ),
        );
      },
    );
  }
}
