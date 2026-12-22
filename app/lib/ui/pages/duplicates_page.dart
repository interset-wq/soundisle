import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/song_table.dart' show formatBytes;

/// Duplicate cleanup for the local library.
///
/// The core has grouped files by normalized artist + title for a while
/// (`/api/v1/library/duplicates`) and can quarantine them (`/api/v1/library/trash`),
/// but nothing in the app surfaced either endpoint. This page is that surface:
/// one card per duplicate set, a radio for which copy to keep, and a single
/// button that renames the rest to `*.trash` — never a delete, so a wrong pick
/// is one Explorer rename away from being undone.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  bool _loading = true;
  bool _applying = false;
  String? _error;
  List<DuplicateGroup> _groups = const [];

  /// Per-group keep choice, keyed by group key. Missing = the core's default.
  final Map<String, String> _keep = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<ApiClient>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final groups = await api.libraryDuplicates();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _keep.removeWhere((key, _) => !groups.any((g) => g.key == key));
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  String _keepPathOf(DuplicateGroup group) =>
      _keep[group.key] ?? group.keepPath;

  List<String> _removePathsOf(DuplicateGroup group) {
    final keep = _keepPathOf(group);
    return [
      for (final file in group.files)
        if (file.path != keep) file.path,
    ];
  }

  List<String> get _allRemovePaths => [
    for (final group in _groups) ..._removePathsOf(group),
  ];

  int get _reclaimBytes {
    var total = 0;
    for (final group in _groups) {
      final keep = _keepPathOf(group);
      for (final file in group.files) {
        if (file.path != keep) total += file.size;
      }
    }
    return total;
  }

  Future<void> _apply() async {
    final paths = _allRemovePaths;
    if (paths.isEmpty || _applying) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('回收 ${paths.length} 个重复文件？'),
        content: const Text(
          '这些文件会被改名成「文件名.trash」留在原目录，音频不会被删除，'
          '同名歌词和封面一起移走，曲库列表随即更新。\n\n'
          '想恢复时在文件管理器里去掉 .trash 后缀，重新扫描即可。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('回收'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _applying = true);
    try {
      final outcome = await context.read<ApiClient>().trashLocalSongs(
        paths,
        apply: true,
      );
      if (!mounted) return;
      // A quarantined file also produces lyric/cover moves, so report the
      // requested count rather than outcome.moved.length.
      final failed = outcome.skipped.length;
      showAppSnack(
        context,
        failed == 0
            ? '已回收 ${outcome.moved.length} 个文件'
            : '回收完成，${outcome.skipped.length} 个文件被跳过',
        duration: const Duration(seconds: 4),
      );
      await context.read<AppState>().refreshLibrary();
      await _load();
    } catch (error) {
      if (!mounted) return;
      showAppSnack(context, '回收失败：$error');
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final subtitle = _loading
        ? '正在扫描曲库'
        : _groups.isEmpty
        ? '按艺术家 + 标题归并本地文件'
        : '${_groups.length} 组 · 可回收 ${_allRemovePaths.length} 个文件、'
              '${formatBytes(_reclaimBytes)}';

    return PageScaffold(
      title: '重复歌曲',
      subtitle: subtitle,
      scrollHeader: true,
      actions: [
        HeadAction(
          icon: Icons.refresh_rounded,
          tooltip: '重新扫描',
          onTap: _applying ? () {} : _load,
        ),
      ],
      child: Column(
        children: [
          Expanded(child: _body(context)),
          if (_groups.isNotEmpty) _footer(context),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const LoadingList(count: 6);
    if (_error != null) {
      return EmptyState(
        icon: Icons.error_outline_rounded,
        title: '读不到重复列表',
        subtitle: '$_error\n重复检测由本地核心完成，稍后再试一次。',
        action: FilledButton(onPressed: _load, child: const Text('重试')),
      );
    }
    if (_groups.isEmpty) {
      return EmptyState(
        icon: Icons.copy_all_rounded,
        title: '没有重复歌曲',
        subtitle: '曲库里每首歌都只有一份文件。下载同名歌曲或重复导入后，这里会出现可回收的副本。',
        action: FilledButton(onPressed: _load, child: const Text('重新扫描')),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      itemCount: _groups.length,
      itemBuilder: (context, index) {
        final group = _groups[index];
        return _GroupCard(
          group: group,
          keepPath: _keepPathOf(group),
          onKeep: (path) => setState(() => _keep[group.key] = path),
        );
      },
    );
  }

  Widget _footer(BuildContext context) {
    final count = _allRemovePaths.length;
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 10),
      decoration: BoxDecoration(
        color: context.subtleFill,
        border: Border(top: BorderSide(color: context.subtleBorder)),
      ),
      child: Row(
        children: [
          Flexible(
            child: Text(
              '保留每组的选中项，其余移入 .trash',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: context.neutral(0.45)),
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: _applying ? null : _apply,
            icon: _applying
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_sweep_rounded, size: 17),
            label: Text('回收 $count 个文件'),
          ),
        ],
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.keepPath,
    required this.onKeep,
  });

  final DuplicateGroup group;
  final String keepPath;
  final ValueChanged<String> onKeep;

  @override
  Widget build(BuildContext context) {
    final extra = group.files.length - 1;
    final reclaim = group.files
        .where((file) => file.path != keepPath)
        .fold(0, (sum, file) => sum + file.size);
    final artist = group.artist.isEmpty ? '未知艺术家' : group.artist;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    group.name.isEmpty ? '未知标题' : group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '$artist · ${group.files.length} 份 · 可省 ${formatBytes(reclaim)}',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.neutral(0.42),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: context.subtleBorder),
          for (final file in group.files)
            _FileRow(
              file: file,
              keep: file.path == keepPath,
              onTap: () => onKeep(file.path),
            ),
          if (extra > 0) const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _FileRow extends StatefulWidget {
  const _FileRow({required this.file, required this.keep, required this.onTap});

  final DuplicateFile file;
  final bool keep;
  final VoidCallback onTap;

  @override
  State<_FileRow> createState() => _FileRowState();
}

class _FileRowState extends State<_FileRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final meta = [
      if (widget.file.ext.isNotEmpty) widget.file.ext.toUpperCase(),
      formatBytes(widget.file.size),
      if (widget.file.lossless) '无损',
    ].join(' · ');

    return ClickCursor(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: InkWell(
          onTap: widget.onTap,
          child: Container(
            height: 46,
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
            color: _hover ? context.neutral(0.03) : Colors.transparent,
            child: Row(
              children: [
                _KeepDot(selected: widget.keep),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.file.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: widget.keep ? null : context.neutral(0.62),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        meta,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: context.neutral(0.34),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  widget.keep ? '保留' : '移入 .trash',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: widget.keep ? FontWeight.w600 : FontWeight.w500,
                    color: widget.keep ? accent : context.neutral(0.32),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KeepDot extends StatelessWidget {
  const _KeepDot({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? accent : context.neutral(0.28),
          width: selected ? 4.5 : 1.2,
        ),
      ),
    );
  }
}
