import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../theme.dart';

/// Asks the user for the real song name/artist before downloading a Bilibili
/// video. Titles are video titles, so using them untouched would produce wrong
/// metadata and very long file names.
Future<Song?> showBilibiliMetaEditor(BuildContext context, Song song) {
  return showDialog<Song>(
    context: context,
    builder: (dialogContext) => _BilibiliMetaDialog(song: song),
  );
}

/// Returns the songs ready to download, asking for real song/artist on every
/// unconfirmed Bilibili video first. Returns null when the user cancels any of
/// the dialogs, so the caller aborts instead of downloading wrong metadata.
Future<List<Song>?> confirmBilibiliMetadata(
  BuildContext context,
  Iterable<Song> songs,
) async {
  final confirmed = <Song>[];
  for (final song in songs) {
    if (song.source != 'bilibili' || song.extra['meta_confirmed'] == 'true') {
      confirmed.add(song);
      continue;
    }
    final edited = await showBilibiliMetaEditor(context, song);
    if (edited == null) return null;
    confirmed.add(edited);
  }
  return confirmed;
}

class _BilibiliMetaDialog extends StatefulWidget {
  const _BilibiliMetaDialog({required this.song});

  final Song song;

  @override
  State<_BilibiliMetaDialog> createState() => _BilibiliMetaDialogState();
}

class _BilibiliMetaDialogState extends State<_BilibiliMetaDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.song.displayName,
  );
  late final TextEditingController _artist = TextEditingController(
    text: widget.song.displayArtist,
  );
  late final TextEditingController _album = TextEditingController(
    text: widget.song.album == widget.song.extra['bvid']
        ? ''
        : widget.song.album,
  );
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _artist.dispose();
    _album.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final artist = _artist.text.trim();
    final album = _album.text.trim();
    if (name.isEmpty || artist.isEmpty) {
      setState(() => _error = '歌曲名和歌手都不能为空');
      return;
    }
    if (name == widget.song.displayName.trim() &&
        artist == widget.song.displayArtist.trim()) {
      setState(() => _error = 'B站视频标题不是歌曲信息，请先修改歌曲名或歌手');
      return;
    }
    Navigator.pop(
      context,
      widget.song.copyWith(
        name: name,
        artist: artist,
        album: album,
        extra: {...widget.song.extra, 'meta_confirmed': 'true'},
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('完善歌曲信息'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'B站视频标题由 UP主 自行填写，不能当作歌曲名和歌手。'
                '下载前请填写真实信息，文件名也会使用这里的内容。',
                style: TextStyle(fontSize: 12.5, color: context.neutral(0.5)),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                autofocus: true,
                maxLength: 100,
                decoration: const InputDecoration(
                  labelText: '歌曲名',
                  counterText: '',
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _artist,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: '歌手',
                  counterText: '',
                ),
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _album,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: '专辑（可选）',
                  counterText: '',
                ),
                onSubmitted: (_) => _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: const Text('保存并下载')),
      ],
    );
  }
}
