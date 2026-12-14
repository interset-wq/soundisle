import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/player_controller.dart';
import '../responsive.dart';
import '../theme.dart';
import 'cover_art.dart';
import 'common.dart';
import 'player_route.dart';
import 'swipe_to_skip.dart';

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    if (!player.hasSong) return const SizedBox.shrink();
    final app = context.watch<AppState>();
    final requested = player.current!;
    final song = player.audibleSong ?? requested;
    final cover = app.api.coverUrl(song.cover, source: song.source);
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
        child: SwipeInkWell(
          onTap: () => openPlayerPage(context),
          onNext: () => player.next(),
          onPrevious: () => player.previous(),
          // heightFactor keeps the bar shrink-wrapped: a plain Center would
          // expand to the full bottom-navigation height and leave the body 0px.
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: kHomeMaxWidth),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StreamBuilder<Duration>(
                    stream: player.player.positionStream,
                    builder: (context, snapshot) {
                      final total = player.effectiveDuration.inMilliseconds;
                      final pos = snapshot.data?.inMilliseconds ?? 0;
                      final value = total <= 0
                          ? 0.0
                          : (pos / total).clamp(0.0, 1.0);
                      return LinearProgressIndicator(
                        value: value,
                        minHeight: 2.5,
                        backgroundColor: context.neutral(0.08),
                        valueColor: AlwaysStoppedAnimation(
                          Theme.of(context).colorScheme.primary,
                        ),
                      );
                    },
                  ),
                  SizedBox(
                    height: 66,
                    child: Row(
                      children: [
                        const SizedBox(width: 12),
                        CoverArt(
                          url: cover,
                          size: 46,
                          radius: 10,
                          seed: song.name,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      song.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (player.preview) ...[
                                    const SizedBox(width: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFFC857)
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text(
                                        '试听',
                                        style: TextStyle(
                                          fontSize: 8,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFFFC857),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                song.artist,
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
                        IconButton(
                          tooltip: app.isFavorite(requested) ? '取消喜欢' : '喜欢',
                          onPressed: () async {
                            await app.toggleFavorite(requested);
                            if (context.mounted) {
                              showAppSnack(
                                context,
                                app.isFavorite(requested)
                                    ? '已添加到我喜欢的音乐'
                                    : '已取消喜欢',
                                aboveBar: 74,
                                duration: const Duration(seconds: 1),
                              );
                            }
                          },
                          icon: Icon(
                            app.isFavorite(requested)
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 20,
                            color: app.isFavorite(requested)
                                ? const Color(0xFFFF6B9A)
                                : context.neutral(0.5),
                          ),
                        ),
                        IconButton(
                          tooltip: player.playing ? '暂停' : '播放',
                          onPressed: () => player.toggle(),
                          icon: player.loading
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(
                                  player.playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 30,
                                ),
                        ),
                        IconButton(
                          tooltip: '下一首',
                          onPressed: () => player.next(),
                          icon: const Icon(Icons.skip_next_rounded, size: 26),
                        ),
                        const SizedBox(width: 4),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom mini player for routed detail pages.
///
/// On phones and narrow windows the detail route covers the shell, so the page
/// supplies its own mini player. The wide desktop shell already shows the
/// transport bar below the content area; adding a second bar there would push
/// the page content up for nothing.
class PageMiniPlayer extends StatelessWidget {
  const PageMiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    if (!player.hasSong || usesDesktopShell(context)) {
      return const SizedBox.shrink();
    }
    return const SafeArea(top: false, child: MiniPlayer());
  }
}
