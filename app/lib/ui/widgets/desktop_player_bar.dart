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

/// Full-width desktop transport bar, modelled after MusicPlayer2.
///
/// It lives below the navigation rail and the content area, so the player is
/// reachable from every page. The seek bar keeps both timestamps outside the
/// track, and the queue button doubles as the docked panel toggle.
class DesktopPlayerBar extends StatelessWidget {
  const DesktopPlayerBar({
    super.key,
    required this.queueOpen,
    required this.onToggleQueue,
  });

  final bool queueOpen;
  final VoidCallback onToggleQueue;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final song = player.audibleSong;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        border: Border(top: BorderSide(color: context.subtleBorder)),
        boxShadow: dark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 18,
                  offset: const Offset(0, -6),
                ),
              ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SeekBar(player: player),
            SizedBox(
              height: 64,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 4),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: _TrackInfo(player: player, song: song),
                    ),
                    _Transport(player: player),
                    Expanded(
                      flex: 3,
                      child: _RightControls(
                        player: player,
                        queueOpen: queueOpen,
                        onToggleQueue: onToggleQueue,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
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

class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.player});

  final PlayerController player;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  /// Fraction while the user drags, so the thumb does not fight the position
  /// stream. Null when not dragging.
  double? _drag;

  /// Fraction under the pointer, so hovering previews the seek target before
  /// committing to it.
  double? _hover;

  @override
  Widget build(BuildContext context) {
    final total = widget.player.effectiveDuration;
    final totalMs = total.inMilliseconds;
    return StreamBuilder<Duration>(
      stream: widget.player.player.positionStream,
      builder: (context, snapshot) {
        final live = snapshot.data ?? widget.player.position;
        final preview = _drag ?? _hover;
        final position = preview == null
            ? live
            : Duration(milliseconds: (preview * totalMs).round());
        final value = totalMs <= 0
            ? 0.0
            : (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
        final timeStyle = TextStyle(
          fontSize: 10.5,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: preview == null ? context.neutral(0.42) : AppColors.accent,
        );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(
            children: [
              SizedBox(
                width: 46,
                child: Text(
                  _fmt(position),
                  textAlign: TextAlign.right,
                  style: timeStyle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: SizedBox(
                  height: 26,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      // The slider draws its track a thumb-radius inside the
                      // box; drop those margins so the preview matches the
                      // cursor.
                      void previewAt(Offset local) {
                        final width = constraints.maxWidth - 10;
                        if (width <= 0) return;
                        final next = ((local.dx - 5) / width).clamp(0.0, 1.0);
                        if (next == _hover) return;
                        setState(() => _hover = next);
                      }

                      return MouseRegion(
                        onHover: (event) => previewAt(event.localPosition),
                        onExit: (_) {
                          if (_hover != null) setState(() => _hover = null);
                        },
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 5,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12,
                            ),
                          ),
                          child: Slider(
                            value: value,
                            onChangeStart: totalMs <= 0
                                ? null
                                : (next) => setState(() => _drag = next),
                            onChanged: totalMs <= 0
                                ? null
                                : (next) => setState(() => _drag = next),
                            onChangeEnd: totalMs <= 0
                                ? null
                                : (next) {
                                    setState(() => _drag = null);
                                    unawaited(widget.player.seek(
                                      Duration(
                                        milliseconds: (next * totalMs).round(),
                                      ),
                                    ));
                                  },
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 46,
                child: Text(_fmt(total), style: timeStyle),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TrackInfo extends StatelessWidget {
  const _TrackInfo({required this.player, required this.song});

  final PlayerController player;
  final Song? song;

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final current = song;
    final cover = current == null
        ? ''
        : app.api.coverUrl(current.cover, source: current.source);
    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      borderRadius: BorderRadius.circular(10),
      onTap: current == null ? null : () => openPlayerPage(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          children: [
            CoverArt(
              url: cover,
              size: 44,
              radius: 10,
              seed: current?.name ?? '',
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    current?.name ?? '未在播放',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: current == null ? context.neutral(0.5) : null,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    current == null
                        ? '从音乐库或搜索结果开始'
                        : current.artist.isEmpty
                        ? app.sourceName(current.source)
                        : current.artist,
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
          ],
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
    return SizedBox(
      width: 250,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _playModeButton(context),
          IconButton(
            tooltip: '上一首（Ctrl + ←）',
            onPressed: hasSong ? () => unawaited(player.previous()) : null,
            iconSize: 26,
            icon: const Icon(Icons.skip_previous_rounded),
          ),
          _playButton(context, hasSong),
          IconButton(
            tooltip: '下一首（Ctrl + →）',
            onPressed: hasSong ? () => unawaited(player.next()) : null,
            iconSize: 26,
            icon: const Icon(Icons.skip_next_rounded),
          ),
          _favoriteButton(context, hasSong),
        ],
      ),
    );
  }

  Widget _playModeButton(BuildContext context) {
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
    return IconButton(
      tooltip: label,
      visualDensity: VisualDensity.compact,
      onPressed: () {
        player.cyclePlayMode();
        showAppSnack(
          context,
          switch (player.playMode) {
            PlaybackMode.sequential => '顺序播放',
            PlaybackMode.repeatAll => '列表循环',
            PlaybackMode.repeatOne => '单曲循环',
            PlaybackMode.shuffle => '随机播放',
          },
          aboveBar: 88,
          duration: const Duration(milliseconds: 1500),
        );
      },
      icon: Icon(
        icon,
        size: 20,
        color: active ? AppColors.accent : context.neutral(0.55),
      ),
    );
  }

  Widget _playButton(BuildContext context, bool hasSong) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: '播放 / 暂停（空格）',
        child: Material(
          color: hasSong ? context.invertedFill : context.neutral(0.12),
          shape: const CircleBorder(),
          child: InkWell(
            mouseCursor: SystemMouseCursors.click,
            customBorder: const CircleBorder(),
            onTap: hasSong ? () => unawaited(player.toggle()) : null,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: player.loading
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: context.invertedInk,
                        ),
                      )
                    : Icon(
                        player.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 28,
                        color: context.invertedInk,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _favoriteButton(BuildContext context, bool hasSong) {
    final song = player.current;
    if (song == null) {
      return IconButton(
        tooltip: '喜欢',
        onPressed: null,
        iconSize: 20,
        icon: const Icon(Icons.favorite_border_rounded),
      );
    }
    final app = context.watch<AppState>();
    final favorite = app.isFavorite(song);
    return IconButton(
      tooltip: favorite ? '取消喜欢' : '喜欢',
      visualDensity: VisualDensity.compact,
      onPressed: () async {
        await app.toggleFavorite(song);
        if (!context.mounted) return;
        showAppSnack(
          context,
          app.isFavorite(song) ? '已添加到我喜欢的音乐' : '已取消喜欢',
          aboveBar: 88,
          duration: const Duration(milliseconds: 1500),
        );
      },
      icon: Icon(
        favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        size: 20,
        color: favorite ? AppColors.accentAlt : context.neutral(0.55),
      ),
    );
  }
}

class _RightControls extends StatelessWidget {
  const _RightControls({
    required this.player,
    required this.queueOpen,
    required this.onToggleQueue,
  });

  final PlayerController player;
  final bool queueOpen;
  final VoidCallback onToggleQueue;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        _VolumeControl(player: player),
        Container(
          width: 1,
          height: 20,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          color: context.subtleBorder,
        ),
        IconButton(
          tooltip: queueOpen ? '收起播放队列 (Ctrl+P)' : '展开播放队列 (Ctrl+P)',
          isSelected: queueOpen,
          onPressed: onToggleQueue,
          icon: Badge.count(
            count: player.queue.length,
            isLabelVisible: player.queue.isNotEmpty,
            backgroundColor: AppColors.accent,
            child: Icon(
              queueOpen
                  ? Icons.queue_music_rounded
                  : Icons.queue_music_outlined,
              size: 22,
              color: queueOpen ? AppColors.accent : null,
            ),
          ),
        ),
      ],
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
        IconButton(
          tooltip: muted ? '取消静音' : '静音',
          visualDensity: VisualDensity.compact,
          onPressed: () {
            if (muted) {
              unawaited(widget.player.setVolume(_lastAudible));
            } else {
              _lastAudible = volume;
              unawaited(widget.player.setVolume(0));
            }
          },
          icon: Icon(icon, size: 20, color: context.neutral(0.6)),
        ),
        SizedBox(
          width: 82,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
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
