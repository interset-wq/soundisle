part of 'player_page.dart';

extension _PlayerPageControls on _PlayerPageState {
  /// Opens the dedicated reading surface used by the phone player preview
  /// and the bottom action. The desktop shell keeps its inline lyric pane.
  void _openLyricsPage(BuildContext context) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute<void>(builder: (_) => const LyricsPage()));
  }

  Widget _bottomActions(
    BuildContext context,
    PlayerController player,
    AppState app,
    Song song, {
    bool allowLyricsToggle = true,
  }) {
    final isLocal = song.source == 'local';
    final downloaded = !isLocal && app.isDownloaded(song);
    final downloading = !isLocal && !downloaded && app.isDownloading(song);
    // Equal-width slots keep the row stable on narrow screens and when the
    // system font size is large.
    return Row(
      spacing: 6,
      children: [
        if (allowLyricsToggle)
          Expanded(
            child: _action(
              context,
              icon: _showLyrics ? Icons.image_rounded : Icons.lyrics_rounded,
              label: _showLyrics ? '封面' : '歌词',
              // On a phone the cover slot is too narrow to read from, so 歌词
              // opens the dedicated page; desktop keeps the inline pane.
              onTap: () {
                if (MediaQuery.sizeOf(context).width < 560) {
                  _openLyricsPage(context);
                  return;
                }
                _toggleLyrics();
              },
            ),
          ),
        Expanded(
          child: _action(
            context,
            icon: isLocal
                ? Icons.offline_pin_rounded
                : downloading
                ? Icons.downloading_rounded
                : downloaded
                ? Icons.download_done_rounded
                : Icons.download_rounded,
            label: isLocal
                ? '本地'
                : downloading
                ? '下载中'
                : (downloaded ? '已下载' : '下载'),
            active: isLocal || downloaded,
            onTap: () async {
              if (isLocal) {
                _notice('本地歌曲，无需下载');
                return;
              }
              if (downloaded) {
                _notice('已下载，可在音乐库 → 本地中播放');
                return;
              }
              if (downloading) {
                final messenger = ScaffoldMessenger.of(context);
                messenger.hideCurrentSnackBar();
                messenger.showSnackBar(
                  SnackBar(
                    content: const Text('正在下载'),
                    duration: const Duration(seconds: 3),
                    action: SnackBarAction(
                      label: '查看',
                      onPressed: () => openContentFromPlayer(
                        context,
                        inShell: widget.inShell,
                        builder: (_) => const DownloadsPage(),
                      ),
                    ),
                  ),
                );
                return;
              }
              try {
                final targets = await confirmBilibiliMetadata(context, [song]);
                if (targets == null || targets.isEmpty) return;
                if (!context.mounted) return;
                final result = await downloadSongWithVersionPicker(
                  context,
                  app,
                  targets.first,
                );
                if (result == null) return;
                if (context.mounted) {
                  _notice(app.describeDownloadEnqueue(result));
                }
              } catch (error) {
                if (context.mounted) _notice('$error');
              }
            },
          ),
        ),
        Expanded(
          child: _action(
            context,
            icon: Icons.speed_rounded,
            label: _speedLabel(player.speed),
            onTap: () => _showSpeedSheet(context, player),
          ),
        ),
        Expanded(
          child: _action(
            context,
            icon: Icons.bedtime_rounded,
            label: _sleepLabel(
              player.sleepRemaining,
              afterCurrent: player.sleepAfterCurrent,
            ),
            onTap: () => _showSleepSheet(context, player),
          ),
        ),
      ],
    );
  }

  /// Compact actual-stream label shown beside the source in the top pill,
  /// e.g. `OGG 640k` or `FLAC 无损`. Mirrors what the source sheet reports.
  String? _qualityBadgeText(PlayerController player, Song song) {
    final resolved = player.playInfo?.ext.trim() ?? '';
    final rawExt = resolved.isNotEmpty ? resolved : song.ext.trim();
    final ext = rawExt.isEmpty ? '' : rawExt.toUpperCase();
    final bitrate = song.bitrate;
    final lossless = const {
      'FLAC',
      'WAV',
      'ALAC',
      'APE',
      'AIFF',
      'DSF',
      'DFF',
    }.contains(ext);
    final parts = <String>[
      if (ext.isNotEmpty) ext,
      if (bitrate > 0) '${bitrate}k',
      if (lossless && bitrate <= 0) '无损',
    ];
    return parts.isEmpty ? null : parts.join(' ');
  }

  String _speedLabel(double speed) {
    if (speed == 1.0) return '倍速';
    if (speed == speed.roundToDouble()) return '${speed.toInt()}x';
    return '${speed}x';
  }

  String _sleepLabel(Duration? remaining, {bool afterCurrent = false}) {
    if (afterCurrent) return '本曲后';
    if (remaining == null) return '定时';
    final minutes = (remaining.inSeconds / 60).ceil();
    return minutes <= 0 ? '定时' : '$minutes分';
  }

  void _showSpeedSheet(BuildContext context, PlayerController player) {
    showSpeedSheet(context, player);
  }

  void _showSleepSheet(BuildContext context, PlayerController player) {
    showSleepSheet(
      context,
      player,
      remainingLabel: '剩余 ${_sleepLabel(player.sleepRemaining)}',
      onNotice: _notice,
    );
  }

  Widget _action(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    final color = active ? AppColors.accent : context.neutral(0.58);
    return Material(
      color: active
          ? AppColors.accent.withValues(alpha: 0.10)
          : Theme.of(context).colorScheme.surfaceContainerLow.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.55
                  : 0.72,
            ),
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11,
                  color: active ? AppColors.accent : context.neutral(0.48),
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _coverFixChip(BuildContext context, Song song) {
    return Material(
      color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(AppRadius.md),
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.28),
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => showLocalAssetsSheet(context, song),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_photo_alternate_outlined, size: 16),
              SizedBox(width: 6),
              Text(
                '补封面',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Header above the desktop lyric pane: title plus a lyric offset stepper
  /// that shifts timestamps without editing the file.
  Widget _lyricsHeader(BuildContext context, PlayerController player) {
    final offset = player.lyricOffset;
    final label = offset == 0
        ? '同步'
        : '${offset > 0 ? '+' : ''}${offset.toStringAsFixed(1)}s';
    return Row(
      children: [
        Icon(Icons.lyrics_rounded, size: 18, color: AppColors.accent),
        const SizedBox(width: 8),
        const Text(
          '歌词',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.1,
          ),
        ),
        const Spacer(),
        if (player.lyrics.isNotEmpty) ...[
          IconButton(
            tooltip: '歌词延后 0.5 秒',
            visualDensity: VisualDensity.compact,
            onPressed: offset <= -5
                ? null
                : () => player.setLyricOffset(offset - 0.5),
            icon: Icon(
              Icons.remove_circle_outline_rounded,
              size: 18,
              color: context.neutral(0.55),
            ),
          ),
          Tooltip(
            message: '恢复默认同步',
            child: InkWell(
              mouseCursor: SystemMouseCursors.click,
              borderRadius: BorderRadius.circular(8),
              onTap: offset == 0 ? null : () => player.setLyricOffset(0),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: offset == 0
                        ? context.neutral(0.45)
                        : AppColors.accent,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: '歌词提前 0.5 秒',
            visualDensity: VisualDensity.compact,
            onPressed: offset >= 5
                ? null
                : () => player.setLyricOffset(offset + 0.5),
            icon: Icon(
              Icons.add_circle_outline_rounded,
              size: 18,
              color: context.neutral(0.55),
            ),
          ),
        ],
      ],
    );
  }

  Widget _lyricsView(BuildContext context, PlayerController player) {
    if (player.lyricsLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (player.lyrics.isEmpty) {
      final song = player.current;
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.accent.withValues(alpha: 0.08),
                border: Border.all(color: context.subtleBorder),
              ),
              child: Icon(
                Icons.lyrics_outlined,
                size: 28,
                color: context.neutral(0.38),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              player.rawLyric.isEmpty ? '暂无歌词' : '歌词格式无法识别',
              style: TextStyle(color: context.neutral(0.45), fontSize: 13),
            ),
            if (song != null && song.source == 'local') ...[
              const SizedBox(height: 16),
              FilledButton.tonalIcon(
                onPressed: () =>
                    showLocalAssetsSheet(context, song, lyricsOnly: true),
                icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                label: const Text('在线补全歌词'),
              ),
            ],
          ],
        ),
      );
    }
    const lineExtent = 48.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Pad by half the viewport so the active line sits exactly in the
        // middle, and scroll by a constant extent per line.
        final pad = ((constraints.maxHeight - lineExtent) / 2).clamp(
          0.0,
          double.infinity,
        );
        return StreamBuilder<Duration>(
          stream: player.player.positionStream,
          builder: (context, snapshot) {
            final index = player.currentLyricIndex;
            if (index != _lastLyricIndex && index >= 0 && !_draggingLyrics) {
              _lastLyricIndex = index;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || !_lyricController.hasClients) return;
                final target = (index * lineExtent).clamp(
                  0.0,
                  _lyricController.position.maxScrollExtent,
                );
                _lyricController.animateTo(
                  target,
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutCubic,
                );
              });
            }
            return NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollStartNotification &&
                    notification.dragDetails != null) {
                  _draggingLyrics = true;
                } else if (notification is ScrollEndNotification) {
                  _draggingLyrics = false;
                }
                return false;
              },
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0, 0.16, 0.84, 1],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: ListView.builder(
                  controller: _lyricController,
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.symmetric(vertical: pad),
                  itemExtent: lineExtent,
                  itemCount: player.lyrics.length,
                  itemBuilder: (context, i) {
                    final active = i == index;
                    final karaoke =
                        active &&
                        i < player.wordLyrics.length &&
                        player.wordLyrics[i].hasWordTiming;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => player.seek(player.lyrics[i].time),
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: karaoke
                              ? _karaokeLine(
                                  player.wordLyrics[i],
                                  player.applyLyricOffset(
                                    snapshot.data ?? Duration.zero,
                                  ),
                                  context,
                                )
                              : _lyricLineText(player, i, active, context),
                        ),
                      ),
                    );
                  },
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// A plain lyric line (no word-level timing), with an animated style on the
  /// active one.
  Widget _lyricLineText(
    PlayerController player,
    int i,
    bool active,
    BuildContext context,
  ) {
    final active = i == player.currentLyricIndex;
    final near = (i - player.currentLyricIndex).abs() == 1;
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return AnimatedDefaultTextStyle(
      duration: const Duration(milliseconds: 200),
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: active ? 16.5 : 13.5,
        height: 1.3,
        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        color: active
            ? Color.lerp(onSurface, AppColors.accent, 0.58)
            : context.neutral(near ? 0.52 : 0.36),
      ),
      child: Text(
        player.lyrics[i].text,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// The active line with smooth word-level (karaoke) highlighting.
  Widget _karaokeLine(
    WordLyricLine line,
    Duration position,
    BuildContext context,
  ) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return LyricWordText(
      line: line,
      position: position,
      style: const TextStyle(
        fontSize: 16.5,
        height: 1.3,
        fontWeight: FontWeight.w700,
      ),
      dimColor: context.neutral(0.34),
      activeColor: Color.lerp(onSurface, AppColors.accent, 0.62)!,
      textAlign: TextAlign.center,
      maxLines: 2,
    );
  }
}
