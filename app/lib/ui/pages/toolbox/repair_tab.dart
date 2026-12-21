import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_state.dart';
import '../../../core/tool_models.dart';
import '../../../core/tools_service.dart';
import '../../theme.dart';
import 'toolbox_common.dart';

const _repairOpLabels = {
  'rename': ('文件名', '修复 GBK / Big5 造成的乱码文件名，同时改名 .lrc 与封面'),
  'lrc': ('.lrc 编码', '把非 UTF-8 的歌词改写为 UTF-8'),
  'meta': ('本地标签', '修正音乐库里显示的标题、艺人、专辑（不改动音频文件）'),
};

const _conflictLabels = {
  'skip': ('跳过', '目标已存在时跳过这一首'),
  'number': ('编号', '目标已存在时改成「名称 (1)」'),
  'abort': ('中止整批', '任何冲突都取消整批修复'),
};

/// 编码修复: choose files (or the whole library), preview every rename and
/// rewrite, apply the reviewed batch, and roll any applied batch back.
class RepairTab extends StatefulWidget {
  const RepairTab({super.key, this.request});

  final ToolboxOpenRequest? request;

  @override
  State<RepairTab> createState() => _RepairTabState();
}

class _RepairTabState extends State<RepairTab> {
  final List<String> _paths = [];
  final Set<String> _ops = {'rename', 'lrc', 'meta'};
  String _conflict = 'skip';
  RepairPlan? _plan;
  bool _previewing = false;
  bool _applying = false;
  String? _notice;
  ToolNoticeTone _noticeTone = ToolNoticeTone.info;
  List<ToolRepairRecord> _records = const [];
  bool _recordsLoaded = false;
  String? _recordsError;
  String? _rollingBack;
  int _seenRequest = 0;

  @override
  void initState() {
    super.initState();
    final request = widget.request;
    if (request != null) {
      _seenRequest = request.token;
      _addPaths(request.paths);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadRecords();
    });
  }

  @override
  void didUpdateWidget(covariant RepairTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final request = widget.request;
    if (request != null && request.token != _seenRequest) {
      _seenRequest = request.token;
      _changed(() => _addPaths(request.paths));
    }
  }

  void _addPaths(Iterable<String> paths) {
    for (final path in paths) {
      if (path.trim().isEmpty) continue;
      if (!_paths.contains(path)) _paths.add(path);
    }
  }

  ApiClient get _api => context.read<ApiClient>();

  /// Any edit invalidates the preview, so apply can only run what was shown.
  void _changed(VoidCallback change) {
    setState(() {
      change();
      _plan = null;
      _notice = null;
    });
  }

  Future<void> _pickFiles() async {
    final picked = await pickToolFiles(
      extensions: kToolRepairExts,
      label: '音频',
    );
    if (!mounted || picked.isEmpty) return;
    _changed(() {
      for (final path in picked) {
        if (!_paths.contains(path)) _paths.add(path);
      }
    });
  }

  void _useLibrary(AppState app) {
    final paths = [
      for (final song in app.localSongs)
        if ((song.extra['path'] ?? '').isNotEmpty) song.extra['path']!,
    ];
    if (paths.isEmpty) {
      setState(() {
        _noticeTone = ToolNoticeTone.warning;
        _notice = '音乐库里还没有本地歌曲。先在设置里添加音乐目录并扫描。';
      });
      return;
    }
    _changed(() {
      _paths
        ..clear()
        ..addAll(paths);
    });
  }

  Future<void> _loadRecords() async {
    try {
      final records = await _api.repairRecords();
      if (!mounted) return;
      setState(() {
        _records = records;
        _recordsError = null;
        _recordsLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _recordsError = '$error';
        _recordsLoaded = true;
      });
    }
  }

  List<String> get _opList => [
    for (final op in _repairOpLabels.keys)
      if (_ops.contains(op)) op,
  ];

  Future<void> _preview() async {
    setState(() {
      _previewing = true;
      _notice = null;
    });
    try {
      final plan = await _api.repairPreview(
        paths: _paths,
        ops: _opList,
        conflict: _conflict,
      );
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _noticeTone = plan.aborted ? ToolNoticeTone.error : ToolNoticeTone.info;
        _notice = plan.aborted
            ? '有 ${plan.conflicts} 个文件名冲突，「中止整批」已生效，请改用跳过或编号后再预览。'
            : plan.pending == 0
            ? '没有需要修复的内容。'
            : '预览完成：${plan.pending} 项待修复，确认无误后再应用。';
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.error;
        _notice = error.message;
      });
    } finally {
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _apply() async {
    setState(() {
      _applying = true;
      _notice = null;
    });
    try {
      final record = await _api.repairApply(
        paths: _paths,
        ops: _opList,
        conflict: _conflict,
      );
      if (!mounted) return;
      setState(() {
        _plan = null;
        _noticeTone = ToolNoticeTone.info;
        _notice = '已修复 ${record.appliedCount} 项，可在下方的修复记录中回滚。';
      });
      await _loadRecords();
      if (mounted) await context.read<AppState>().refreshLibrary();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.error;
        _notice = error.message;
      });
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _rollback(ToolRepairRecord record) async {
    setState(() {
      _rollingBack = record.id;
      _notice = null;
    });
    try {
      await _api.rollbackRepair(record.id);
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.info;
        _notice = '已回滚这次修复，文件名与歌词已恢复。';
      });
      await _loadRecords();
      if (mounted) await context.read<AppState>().refreshLibrary();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.error;
        _notice = error.message;
      });
    } finally {
      if (mounted) setState(() => _rollingBack = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final canPreview =
        _paths.isNotEmpty && _opList.isNotEmpty && !_previewing && !_applying;
    final canApply =
        plan != null &&
        plan.pending > 0 &&
        !plan.aborted &&
        !_applying &&
        !_previewing;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        if (_notice != null) ...[
          ToolNotice(message: _notice!, tone: _noticeTone),
          const SizedBox(height: 12),
        ],
        ToolPanel(
          title: '范围',
          trailing: Wrap(
            spacing: 4,
            children: [
              TextButton(
                onPressed: _previewing || _applying ? null : _pickFiles,
                child: const Text('添加文件', style: TextStyle(fontSize: 12)),
              ),
              Consumer<AppState>(
                builder: (context, app, _) => TextButton(
                  onPressed: _previewing || _applying
                      ? null
                      : () => _useLibrary(app),
                  child: Text('整个音乐库', style: const TextStyle(fontSize: 12)),
                ),
              ),
              if (_paths.isNotEmpty)
                TextButton(
                  onPressed: _previewing || _applying
                      ? null
                      : () => _changed(_paths.clear),
                  child: const Text('清空', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
          child: _paths.isEmpty
              ? const ToolEmptyState(
                  icon: Icons.build_circle_outlined,
                  title: '选择要修复的歌曲',
                  message: '可以挑几个文件，也可以直接修复整个音乐库。修复前会先给出预览。',
                )
              : Text(
                  '已选择 ${_paths.length} 个文件',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: context.neutral(0.65),
                  ),
                ),
        ),
        const SizedBox(height: 12),
        ToolPanel(
          title: '修复内容',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final entry in _repairOpLabels.entries)
                Material(
                  type: MaterialType.transparency,
                  child: CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _ops.contains(entry.key),
                    title: Text(
                      entry.value.$1,
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    subtitle: Text(
                      entry.value.$2,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.45),
                      ),
                    ),
                    onChanged: _previewing || _applying
                        ? null
                        : (value) => _changed(() {
                            if (value == true) {
                              _ops.add(entry.key);
                            } else {
                              _ops.remove(entry.key);
                            }
                          }),
                  ),
                ),
              const SizedBox(height: 10),
              ToolField(
                label: '目标已存在时',
                hint: _conflictLabels[_conflict]!.$2,
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final entry in _conflictLabels.entries)
                      ToolChoice(
                        label: entry.value.$1,
                        selected: _conflict == entry.key,
                        onTap: _previewing || _applying
                            ? null
                            : () => _changed(() => _conflict = entry.key),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton.icon(
              onPressed: canPreview ? _preview : null,
              icon: _previewing
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.preview_rounded, size: 16),
              label: const Text('预览修复', style: TextStyle(fontSize: 12.5)),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: canApply ? _apply : null,
              icon: _applying
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 16),
              label: Text(
                plan == null ? '应用修复' : '应用 ${plan.pending} 项',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
        if (plan != null) ...[
          const SizedBox(height: 12),
          _PlanView(plan: plan),
        ],
        const SizedBox(height: 18),
        _RecordsPanel(
          loaded: _recordsLoaded,
          error: _recordsError,
          records: _records,
          rollingBack: _rollingBack,
          onReload: _loadRecords,
          onRollback: _rollback,
        ),
      ],
    );
  }
}

class _PlanView extends StatelessWidget {
  const _PlanView({required this.plan});

  final RepairPlan plan;

  @override
  Widget build(BuildContext context) {
    if (plan.changes.isEmpty) {
      return const ToolEmptyState(
        icon: Icons.task_alt_rounded,
        title: '没有需要修复的内容',
      );
    }
    return ToolPanel(
      title: '预览 · ${plan.pending} 项待修复 · ${plan.conflicts} 项冲突',
      child: Column(
        children: [
          for (final change in plan.changes) _ChangeRow(change: change),
        ],
      ),
    );
  }
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow({required this.change});

  final RepairChange change;

  @override
  Widget build(BuildContext context) {
    final skipped = change.skipped;
    final tone = skipped ? const Color(0xFFD08A2E) : context.neutral(0.5);
    final label = switch (change.op) {
      'rename' => '文件名',
      'lrc' => '.lrc',
      'meta' => '标签 · ${change.field}',
      'input' => '跳过',
      _ => change.op,
    };
    final body = skipped
        ? (change.reason.isEmpty
              ? baseName(change.path)
              : '${baseName(change.path)} · ${change.reason}')
        : change.op == 'lrc'
        ? '${baseName(change.path)}  ${change.before} → ${change.after}'
        : '${change.before.isEmpty ? baseName(change.path) : change.before}  →  ${change.after}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: tone,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              body,
              style: TextStyle(
                fontSize: 12,
                height: 1.4,
                color: skipped ? tone : context.neutral(0.78),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordsPanel extends StatelessWidget {
  const _RecordsPanel({
    required this.loaded,
    required this.error,
    required this.records,
    required this.rollingBack,
    required this.onReload,
    required this.onRollback,
  });

  final bool loaded;
  final String? error;
  final List<ToolRepairRecord> records;
  final String? rollingBack;
  final VoidCallback onReload;
  final ValueChanged<ToolRepairRecord> onRollback;

  @override
  Widget build(BuildContext context) {
    return ToolPanel(
      title: '修复记录',
      trailing: IconButton(
        tooltip: '刷新',
        onPressed: onReload,
        visualDensity: VisualDensity.compact,
        icon: Icon(
          Icons.refresh_rounded,
          size: 18,
          color: context.neutral(0.5),
        ),
      ),
      child: !loaded
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          : error != null
          ? ToolNotice(
              message: '无法读取修复记录：$error',
              tone: ToolNoticeTone.error,
              actionLabel: '重试',
              onAction: onReload,
            )
          : records.isEmpty
          ? ToolEmptyState(
              icon: Icons.history_rounded,
              title: '还没有修复记录',
              message: '应用修复后会在这里出现，可随时回滚。',
            )
          : Column(
              children: [
                for (final record in records)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${record.createdAt == null ? '' : _stamp(record.createdAt!)} · ${record.appliedCount} 项',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                record.rolledBack
                                    ? '已回滚'
                                    : record.ops.join(' · '),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: context.neutral(0.45),
                                ),
                              ),
                            ],
                          ),
                        ),
                        OutlinedButton(
                          onPressed: record.rolledBack || rollingBack != null
                              ? null
                              : () => onRollback(record),
                          style: OutlinedButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            minimumSize: const Size(0, 30),
                          ),
                          child: Text(
                            rollingBack == record.id ? '回滚中…' : '回滚',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  static String _stamp(DateTime time) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }
}
