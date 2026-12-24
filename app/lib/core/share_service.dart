import 'dart:io';

import 'package:flutter/services.dart';

import 'models.dart';

/// Formats a single song as human-readable share text.
String formatSongShare(Song song, {String sourceName = ''}) {
  final title = song.displayName.trim().isEmpty
      ? '未知歌曲'
      : song.displayName.trim();
  final artist = song.displayArtist.trim();
  final lines = <String>[
    artist.isEmpty || artist == '未知歌手' ? title : '$title - $artist',
  ];
  if (song.album.trim().isNotEmpty) lines.add('专辑：${song.album.trim()}');
  if (sourceName.trim().isNotEmpty) lines.add('来源：${sourceName.trim()}');
  if (song.link.trim().isNotEmpty) lines.add(song.link.trim());
  return lines.join('\n');
}

/// Formats a playlist or collection as share text, capping the track list so a
/// huge playlist does not produce an unusable share payload.
String formatPlaylistShare({
  required String name,
  required List<Song> songs,
  String description = '',
  String sourceName = '',
  int maxTracks = 50,
}) {
  final lines = <String>[name.trim().isEmpty ? '歌单' : name.trim()];
  if (description.trim().isNotEmpty) lines.add(description.trim());
  final meta = <String>[
    if (sourceName.trim().isNotEmpty) sourceName.trim(),
    '${songs.length} 首',
  ];
  lines.add(meta.join(' · '));
  if (songs.isNotEmpty) {
    lines.add('');
    final shown = songs.take(maxTracks < 1 ? 1 : maxTracks).toList();
    for (var index = 0; index < shown.length; index++) {
      final song = shown[index];
      final title = song.displayName.trim().isEmpty
          ? '未知歌曲'
          : song.displayName.trim();
      final artist = song.displayArtist.trim();
      final suffix = artist.isEmpty || artist == '未知歌手' ? '' : ' - $artist';
      lines.add('${index + 1}. $title$suffix');
    }
    if (songs.length > shown.length) {
      lines.add('…等 ${songs.length} 首');
    }
  }
  return lines.join('\n');
}

/// Opens the native share sheet on phones/tablets, or copies the text to the
/// clipboard on platforms without a share sheet.
class ShareService {
  ShareService._();

  static const MethodChannel _channel = MethodChannel('app.soundisle/share');

  static bool get supported => Platform.isAndroid || Platform.isIOS;

  /// Returns true when a native share sheet was opened, false when the text
  /// was copied to the clipboard instead.
  static Future<bool> shareText(String text, {String? subject}) async {
    if (!supported) {
      await Clipboard.setData(ClipboardData(text: text));
      return false;
    }
    await _channel.invokeMethod<bool>('shareText', {
      'text': text,
      if (subject != null && subject.trim().isNotEmpty) 'subject': subject,
    });
    return true;
  }
}
