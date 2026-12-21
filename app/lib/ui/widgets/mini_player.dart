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

/// Preview badge colour: the one warm tone kept in the transport chrome, so a
/// 30-second clip never looks like a full track.
const _kWarn = Color(0xFFFFC857);

/// Favourite heart, used across the shell.
const _kHeart = Color(0xFFFF6B9A);

/// Bottom mini player for phones and narrow windows.
/// Two layers only: a 2px progress hairline welded to the top edge, then a
/// single 62px row — cover, title/artist, favourite, play, next. Everything sits
/// on the surface colour with a 1px top hairline so the card reads as part of
/// the shell instead of a floating bar.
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
    final favorite = app.isFavorite(requested);

    // A floating capsule rather than a bar welded to the tab bar: on a phone the
    // bottom bar already reads as chrome, and two stacked bars look like a
    // desktop window squeezed onto a phone.
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: context.subtleBorder),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.24),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          child: Material(
            type: MaterialType.transparency,
            child: SwipeInkWell(
              onTap: () => openPlayerPage(context),
              onNext: () => player.next(),
              onPrevious: () => player.previous(),
              onSwipeUp: () => openPlayerPage(context),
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
                        backgroundColor: context.neutral(0.07),
                        valueColor: AlwaysStoppedAnimation(
                          AppColors.accent,
                        ),
                      );
                    },
                  ),
                  SizedBox(
                    height: 64,
                    child: Row(
                      children: [
                        const SizedBox(width: 10),
                        CoverArt(
                          url: cover,
                          size: 46,
                          radius: 12,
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
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.1,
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
                                        color: _kWarn.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text(
                                        '试听',
                                        style: TextStyle(
                                          fontSize: 8,
                                          fontWeight: FontWeight.w700,
                                          color: _kWarn,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                song.artist.isEmpty ? song.source : song.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: context.neutral(0.48),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _MiniButton(
                          tooltip: favorite ? '取消喜欢' : '喜欢',
                          onTap: () async {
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
                          child: Icon(
                            favorite
                                ? Icons.favorite_rounded
                                : Icons.favorite_border_rounded,
                            size: 18,
                            color: favorite
                                ? _kHeart
                                : context.neutral(0.5),
                          ),
                        ),
                        _MiniButton(
                          tooltip: player.playing ? '暂停' : '播放',
                          size: 40,
                          filled: true,
                          onTap: () => player.toggle(),
                          child: player.loading
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  player.playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 25,
                                  color: Colors.white,
                                ),
                        ),
                        _MiniButton(
                          tooltip: '下一首',
                          onTap: () => player.next(),
                          child: const Icon(
                            Icons.skip_next_rounded,
                            size: 24,
                          ),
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
        ),
      ),
    );
  }
}

class _MiniButton extends StatelessWidget {
  const _MiniButton({
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.size = 36,
    this.filled = false,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final double size;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: ClickCursor(
        child: Container(
          width: size,
          height: size,
          decoration: filled
              ? BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: context.accentGradient,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.28),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                )
              : null,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Center(child: child),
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