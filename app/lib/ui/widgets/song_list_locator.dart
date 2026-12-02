import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/models.dart';
import '../../core/player_controller.dart';

/// "Locate the current song" support for long, sliver-based song lists.
///
/// Playlist and ranking pages build their rows lazily, so the song that is
/// playing is usually outside the build window. The floating locate button
/// estimates the offset from the list sliver's start, jumps there, then
/// refines the position once the real row has been laid out.
mixin SongListLocator<T extends StatefulWidget> on State<T> {
  /// Dense [SongTile] row height: 44 px cover + 7 px vertical padding twice.
  static const double _rowExtent = 58;

  final ScrollController listController = ScrollController();
  final GlobalKey sliverKey = GlobalKey();
  final GlobalKey _currentRowKey = GlobalKey();

  int currentSongIndex(List<Song> songs, PlayerController player) {
    final current = player.current;
    if (current == null) return -1;
    return songs.indexWhere((song) => song.key == current.key);
  }

  /// Gives the now-playing row a stable key so it can be revealed precisely.
  Key? rowKeyAt(int index, int currentIndex) =>
      index == currentIndex ? _currentRowKey : null;

  Future<void> revealCurrentSong(
    List<Song> songs,
    PlayerController player, {
    bool animate = true,
    int columns = 1,
  }) async {
    final index = currentSongIndex(songs, player);
    if (index < 0 || !listController.hasClients) return;

    final position = listController.position;
    final render = sliverKey.currentContext?.findRenderObject();
    final listStart = render is RenderSliver
        ? render.constraints.precedingScrollExtent
        : 0.0;
    final row = index ~/ columns;
    final estimated =
        (listStart + row * _rowExtent - position.viewportDimension * 0.32)
            .clamp(0.0, position.maxScrollExtent);

    if (animate) {
      await listController.animateTo(
        estimated,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    } else {
      listController.jumpTo(estimated);
    }
    if (!mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;

    final rowContext = _currentRowKey.currentContext;
    if (rowContext == null || !rowContext.mounted) return;
    await Scrollable.ensureVisible(
      rowContext,
      alignment: 0.32,
      duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    listController.dispose();
    super.dispose();
  }
}
