import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../theme.dart';
import 'cover_art.dart';
import 'star_rating.dart';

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
/// source 70 / more 34. The size column is opt-in because a stream result has
/// nothing to report there; the rating column is opt-in too, because only a
/// library row can carry a stored rating.
class SongTableHeader extends StatelessWidget {
  const SongTableHeader({
    super.key,
    this.selecting = false,
    this.trailingLabel = '来源',
    this.leadingLabel = '#',
    this.showSize = false,
    this.showRating = false,
  });

  final bool selecting;
  final String trailingLabel;
  final String leadingLabel;
  final bool showSize;
  final bool showRating;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 10.5, color: context.neutral(0.32));
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.neutral(0.05))),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 38,
            child: Text(
              selecting ? '选' : leadingLabel,
              style: style,
              textAlign: TextAlign.center,
            ),
          ),
          Expanded(flex: 5, child: Text('标题', style: style)),
          Expanded(flex: 3, child: Text('艺术家', style: style)),
          Expanded(flex: 3, child: Text('专辑', style: style)),
          if (showRating)
            SizedBox(
              width: 76,
              child: Text('评分', style: style, textAlign: TextAlign.center),
            ),
          SizedBox(
            width: 58,
            child: Text('时长', style: style, textAlign: TextAlign.right),
          ),
          if (showSize)
            SizedBox(
              width: 66,
              child: Text('大小', style: style, textAlign: TextAlign.right),
            ),
          SizedBox(
            width: 74,
            child: Text('格式', style: style, textAlign: TextAlign.center),
          ),
          SizedBox(
            width: 70,
            child: Text(
              trailingLabel,
              style: style,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(width: 34),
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
    this.showRating = false,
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

  /// Only a library row can carry a stored rating.
  final bool showRating;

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
    final local = widget.song.source == 'local';

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Container(
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.06)
                : (_hover ? context.neutral(0.03) : Colors.transparent),
            border: Border(bottom: BorderSide(color: context.neutral(0.03))),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              SizedBox(
                width: 38,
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
                            fontFeatures: const [
                              FontFeature.tabularFigures(),
                            ],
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
                      size: 34,
                      radius: 6,
                      seed: widget.song.name,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.song.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: selected && widget.playing ? accent : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  widget.song.artist.isEmpty ? '未知艺术家' : widget.song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: context.neutral(0.55)),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  widget.song.album.isEmpty ? '—' : widget.song.album,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: context.neutral(0.42)),
                ),
              ),
              if (widget.showRating)
                SizedBox(
                  width: 76,
                  child: Center(child: SongRatingCell(song: widget.song)),
                ),
              SizedBox(
                width: 58,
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
              if (widget.showSize)
                SizedBox(
                  width: 66,
                  child: Text(
                    formatBytes(widget.song.size),
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: context.neutral(0.34),
                    ),
                  ),
                ),
              SizedBox(
                width: 74,
                child: Text(
                  format.isEmpty ? '—' : format,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: context.neutral(0.4)),
                ),
              ),
              SizedBox(
                width: 70,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: local
                          ? accent.withValues(alpha: 0.1)
                          : context.neutral(0.06),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      local
                          ? '本地'
                          : (widget.song.source.isEmpty
                                ? '在线'
                                : widget.song.source),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                        color: local ? accent : context.neutral(0.5),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 34,
                child: (_hover || selected) && widget.onMore != null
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