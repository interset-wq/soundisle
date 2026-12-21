import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/player_controller.dart';
import '../theme.dart';
import 'common.dart';
import 'cover_art.dart';
import 'player_route.dart';

/// Height of the desktop transport bar.
const double kDesktopPlayerBarHeight = 90;

/// The wide shell's transport bar.
///
/// Laid out like a hardware deck: a progress hairline runs across the top
/// edge, then a now-playing block on the left, the transport in the middle and
/// time / volume / queue controls on the right. The surface follows the active
/// theme instead of hard-coding a dark color.
class DesktopPlayerBar extends StatefulWidget {
  const DesktopPlayerBar({
    super.key,
    required this.queueOpen,
    required this.onToggleQueue,
  });

  final bool queueOpen;
  final VoidCallback onToggleQueue;

  @override
  State<DesktopPlayerBar> createState() => _DesktopPlayerBarState();
}

class _DesktopPlayerBarState extends State<DesktopPlayerBar> {
  /// Fraction under the pointer while the user scrubs the hairline, so the
  /// time readout previews the target before the seek commits.
  double? _preview;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final scheme = Theme.of(context).colorScheme;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: context.subtleBorder),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 24,
            offset: const Offset(0, -8),
          ),
        ],
      ),
      child: SizedBox(
        height: kDesktopPlayerBarHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final side = (constraints.maxWidth * 0.21).clamp(176.0, 288.0);
            final right = (constraints.maxWidth * 0.28).clamp(282.0, 312.0);
            return Column(
              children: [
                _ProgressBar(
                  player: player,
                  preview: _preview,
                  onPreview: (fraction) => setState(() => _preview = fraction),
                ),
                Expanded(
                  child: Row(
                    children: [
                      SizedBox(width: side, child: _NowPlaying(player: player)),
                      Expanded(child: _Transport(player: player)),
                      SizedBox(
                        width: right,
                        child: _RightControls(
                          player: player,
                          preview: _preview,
                          queueOpen: widget.queueOpen,
                          onToggleQueue: widget.onToggleQueue,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

String _fmt(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;
  final tail = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:$tail';
  }
  return '$minutes:$tail';
}

/// Full-width scrubber pinned to the top edge of the bar.
class _ProgressBar extends StatefulWidget {
  const _ProgressBar({
    required this.player,
    required this.preview,
    required this.onPreview,
  });

  final PlayerController player;
  final double? preview;
  final ValueChanged<double?> onPreview;

  @override
  State<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends State<_ProgressBar> {
  double? _drag;

  void _seekTo(double fraction) {
    final total = widget.player.effectiveDuration;
    if (total.inMilliseconds <= 0) return;
    unawaited(
      widget.player.seek(
        Duration(milliseconds: (fraction * total.inMilliseconds).round()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: widget.player.player.positionStream,
      builder: (context, snapshot) {
        final total = widget.player.effectiveDuration.inMilliseconds;
        final live = snapshot.data ?? widget.player.position;
        final preview = _drag ?? widget.preview;
        final position = preview == null
            ? live.inMilliseconds
            : (preview * total).round();
        final value = total <= 0 ? 0.0 : (position / total).clamp(0.0, 1.0);
        final active = _drag != null || widget.preview != null;

        return SizedBox(
          key: const ValueKey('transportProgress'),
          height: 14,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              double fractionAt(Offset local) =>
                  (local.dx / width).clamp(0.0, 1.0);

              return MouseRegion(
                cursor: SystemMouseCursors.click,
                onHover: (event) =>
                    widget.onPreview(fractionAt(event.localPosition)),
                onExit: (_) {
                  if (_drag == null) widget.onPreview(null);
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) =>
                      _seekTo(fractionAt(details.localPosition)),
                  onHorizontalDragStart: (details) => setState(
                    () => _drag = fractionAt(details.localPosition),
                  ),
                  onHorizontalDragUpdate: (details) => setState(
                    () => _drag = fractionAt(details.localPosition),
                  ),
                  onHorizontalDragEnd: (_) {
                    final next = _drag;
                    setState(() => _drag = null);
                    if (next != null) _seekTo(next);
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: AnimatedContainer(
                          duration: AppMotion.resolve(context, AppMotion.fast),
                          height: active ? 5 : 3,
                          color: context.neutral(0.08),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: value,
                          child: AnimatedContainer(
                            duration: AppMotion.resolve(context, AppMotion.fast),
                            height: active ? 5 : 3,
                            decoration: BoxDecoration(
                              gradient: context.accentGradient,
                            ),
                          ),
                        ),
                      ),
                      if (active)
                        Positioned(
                          left: (value * width - 4.5).clamp(0.0, width - 9.0),
                          top: -1,
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.accent.withValues(alpha: 0.35),
                                  spreadRadius: 3,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _NowPlaying extends StatelessWidget {
  const _NowPlaying({required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final song = player.audibleSong;
    final cover = song == null
        ? ''
        : app.api.coverUrl(song.cover, source: song.source);
    return Padding(
      padding: const EdgeInsets.only(left: 18, right: 8),
      child: Row(
        children: [
          InkWell(
            mouseCursor: song == null
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: song == null ? null : () => openPlayerPage(context),
            child: CoverArt(
              url: cover,
              size: 52,
              radius: 14,
              seed: song?.name ?? '',
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song?.name ?? '未在播放',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                    color: song == null
                        ? context.neutral(0.45)
                        : Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  song == null
                      ? '从音乐库或搜索结果开始'
                      : song.artist.isEmpty
                          ? app.sourceName(song.source)
                          : song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: context.neutral(0.42)),
                ),
              ],
            ),
          ),
          if (song != null) _LikeButton(song: song),
        ],
      ),
    );
  }
}

class _LikeButton extends StatelessWidget {
  const _LikeButton({required this.song});

  final Song song;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final favorite = app.isFavorite(song);
    return Tooltip(
      message: favorite ? '取消喜欢' : '喜欢',
      child: IconButton(
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        padding: EdgeInsets.zero,
        onPressed: () async {
          await app.toggleFavorite(song);
          if (!context.mounted) return;
          showAppSnack(
            context,
            app.isFavorite(song) ? '已添加到我喜欢的音乐' : '已取消喜欢',
            aboveBar: 100,
            duration: const Duration(milliseconds: 1500),
          );
        },
        icon: Icon(
          favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          size: 18,
          color: favorite ? AppColors.accentAlt : context.neutral(0.42),
        ),
      ),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.player});

  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final hasSong = player.hasSong;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _modeButton(context),
        const SizedBox(width: 12),
        _keyButton(
          context,
          icon: Icons.skip_previous_rounded,
          tooltip: '上一首（Ctrl + ←）',
          onTap: hasSong ? () => unawaited(player.previous()) : null,
        ),
        const SizedBox(width: 8),
        _playButton(context, hasSong),
        const SizedBox(width: 8),
        _keyButton(
          context,
          icon: Icons.skip_next_rounded,
          tooltip: '下一首（Ctrl + →）',
          onTap: hasSong ? () => unawaited(player.next()) : null,
        ),
      ],
    );
  }

  Widget _keyButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: onTap == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Icon(
                icon,
                size: 23,
                color: onTap == null
                    ? context.neutral(0.22)
                    : context.neutral(0.7),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeButton(BuildContext context) {
    final mode = player.playMode;
    final active = mode != PlaybackMode.sequential;
    final icon = switch (mode) {
      PlaybackMode.shuffle => Icons.shuffle_rounded,
      PlaybackMode.repeatOne => Icons.repeat_one_rounded,
      _ => Icons.repeat_rounded,
    };
    final label = switch (mode) {
      PlaybackMode.sequential => '顺序播放',
      PlaybackMode.repeatAll => '列表循环',
      PlaybackMode.repeatOne => '单曲循环',
      PlaybackMode.shuffle => '随机播放',
    };
    return Tooltip(
      message: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Material(
          color: active
              ? AppColors.accent.withValues(alpha: 0.12)
              : Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () {
              player.cyclePlayMode();
              showAppSnack(
                context,
                switch (player.playMode) {
                  PlaybackMode.sequential => '顺序播放',
                  PlaybackMode.repeatAll => '列表循环',
                  PlaybackMode.repeatOne => '单曲循环',
                  PlaybackMode.shuffle => '随机播放',
                },
                aboveBar: 100,
                duration: const Duration(milliseconds: 1500),
              );
            },
            child: SizedBox(
              width: 34,
              height: 34,
              child: Icon(
                icon,
                size: 18,
                color: active ? AppColors.accent : context.neutral(0.45),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _playButton(BuildContext context, bool hasSong) {
    return Tooltip(
      message: '播放 / 暂停（空格）',
      child: MouseRegion(
        cursor: hasSong ? SystemMouseCursors.click : MouseCursor.defer,
        child: AnimatedContainer(
          duration: AppMotion.resolve(context, AppMotion.fast),
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: hasSong
                ? context.accentGradient
                : LinearGradient(
                    colors: [
                      context.neutral(0.16),
                      context.neutral(0.12),
                    ],
                  ),
            boxShadow: hasSong
                ? [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.3),
                      blurRadius: 16,
                      offset: const Offset(0, 5),
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: hasSong ? () => unawaited(player.toggle()) : null,
              child: Center(
                child: player.loading
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: hasSong ? AppColors.onAccent : context.neutral(0.4),
                        ),
                      )
                    : Icon(
                        player.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 26,
                        color: hasSong ? AppColors.onAccent : context.neutral(0.3),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RightControls extends StatelessWidget {
  const _RightControls({
    required this.player,
    required this.preview,
    required this.queueOpen,
    required this.onToggleQueue,
  });

  final PlayerController player;
  final double? preview;
  final bool queueOpen;
  final VoidCallback onToggleQueue;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final room = constraints.maxWidth - 18;
        final showTime = room >= 260;
        final showVolume = room >= 150;
        final countSuffix = player.queue.isEmpty
            ? ''
            : ' · ${player.queue.length} 首';
        return Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (showTime) ...[
                _TimePair(player: player, preview: preview),
                const SizedBox(width: 12),
              ],
              if (showVolume) _VolumeControl(player: player),
              const SizedBox(width: 8),
              Tooltip(
                message: queueOpen
                    ? '收起播放队列$countSuffix (Ctrl+P)'
                    : '展开播放队列$countSuffix (Ctrl+P)',
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Material(
                    color: queueOpen
                        ? AppColors.accent.withValues(alpha: 0.14)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      onTap: onToggleQueue,
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: Icon(
                          queueOpen
                              ? Icons.queue_music_rounded
                              : Icons.queue_music_outlined,
                          size: 20,
                          color: queueOpen
                              ? AppColors.accent
                              : context.neutral(0.55),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TimePair extends StatelessWidget {
  const _TimePair({required this.player, this.preview});

  final PlayerController player;
  final double? preview;

  @override
  Widget build(BuildContext context) {
    final total = player.effectiveDuration;
    final style = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: context.neutral(0.42),
    );
    final previewInk = style.copyWith(color: AppColors.accent);
    return StreamBuilder<Duration>(
      stream: player.player.positionStream,
      builder: (context, snapshot) {
        final live = snapshot.data ?? player.position;
        final shown = preview == null
            ? live
            : Duration(
                milliseconds: (preview! * total.inMilliseconds).round(),
              );
        return SizedBox(
          width: 84,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              children: [
                Text(
                  _fmt(shown),
                  style: preview == null ? style : previewInk,
                ),
                Text(' / ', style: style),
                Text(_fmt(total), style: style),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _VolumeControl extends StatefulWidget {
  const _VolumeControl({required this.player});

  final PlayerController player;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  double? _drag;

  /// Volume restored when the speaker button unmutes.
  late double _lastAudible = widget.player.volume <= 0.001
      ? PlayerController.defaultVolume
      : widget.player.volume;

  @override
  Widget build(BuildContext context) {
    final volume = (_drag ?? widget.player.volume).clamp(0.0, 1.0);
    final muted = volume <= 0.001;
    final icon = muted
        ? Icons.volume_off_rounded
        : volume < 0.5
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded;
    return Row(
      children: [
        Tooltip(
          message: muted ? '取消静音' : '静音',
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: InkResponse(
              radius: 18,
              onTap: () {
                if (muted) {
                  unawaited(widget.player.setVolume(_lastAudible));
                } else {
                  _lastAudible = volume;
                  unawaited(widget.player.setVolume(0));
                }
              },
              child: SizedBox(
                width: 30,
                height: 30,
                child: Icon(icon, size: 18, color: context.neutral(0.5)),
              ),
            ),
          ),
        ),
        SizedBox(
          width: 84,
          height: 22,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              activeTrackColor: AppColors.accent,
              inactiveTrackColor: context.neutral(0.12),
              thumbColor: Theme.of(context).colorScheme.onSurface,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 9),
            ),
            child: Slider(
              value: volume,
              onChangeStart: (next) => setState(() => _drag = next),
              onChanged: (next) {
                setState(() => _drag = next);
                unawaited(widget.player.setVolume(next));
              },
              onChangeEnd: (next) {
                setState(() => _drag = null);
                if (next > 0.001) _lastAudible = next;
              },
            ),
          ),
        ),
      ],
    );
  }
}
