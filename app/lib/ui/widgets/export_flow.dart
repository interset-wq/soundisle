import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/export_models.dart';
import '../../core/export_service.dart';
import '../../core/app_state.dart';
import '../../core/platform_actions.dart';
import 'page_scaffold.dart';
import '../pages/toolbox/toolbox_common.dart';
import '../responsive.dart';
import '../theme.dart';
import 'common.dart';
import 'song_table.dart' show formatBytes;
part 'export_flow_widgets.dart';

/// Modal entry point shared by library multi-select, playlists, charts,
/// downloads and song menus.
Future<void> showExportSheet(
  BuildContext context, {
  required Map<String, dynamic> selectors,
  String? subtitle,
  String? initialName,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 760),
    builder: (sheetContext) {
      final height = MediaQuery.sizeOf(sheetContext).height;
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: height * 0.9),
          child: ExportFlow(
            selectors: selectors,
            subtitle: subtitle,
            initialName: initialName,
            inSheet: true,
          ),
        ),
      );
    },
  );
}

/// Full export planning/running flow. Used inside [showExportSheet] and the
/// toolbox "导出到设备" tab.
class ExportFlow extends StatefulWidget {
  const ExportFlow({
    super.key,
    required this.selectors,
    this.subtitle,
    this.initialName,
    this.inSheet = false,
    this.allowSourcePicker = false,
    this.active = true,
  });

  final Map<String, dynamic> selectors;
  final String? subtitle;
  final String? initialName;
  final bool inSheet;
  final bool allowSourcePicker;
  final bool active;

  @override
  State<ExportFlow> createState() => _ExportFlowState();
}

class _ExportFlowState extends State<ExportFlow> {
  final _destController = TextEditingController();
  final _nameController = TextEditingController();
  bool _destInitialized = false;

  String _presetId = '';
  int _bitrate = 0;
  String _layout = 'flat';
  bool _embedCover = true;
  bool _sidecarLyrics = true;
  bool _playlistFile = true;
  bool _asciiFilenames = false;
  String _sourceKind = 'library';
  String _collectionId = '';

  ExportJob? _plan;
  bool _planning = false;
  String? _notice;
  bool _noticeIsError = true;
  String? _jobId;
  String? _runError;
  bool _busy = false;
  Timer? _debounce;
  int _previewToken = 0;

  @override
  void initState() {
    super.initState();
    _nameController.text = widget.initialName?.trim() ?? '';
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<ExportService>().ensurePresets();
      });
    }
  }

  @override
  void didUpdateWidget(covariant ExportFlow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) context.read<ExportService>().ensurePresets();
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_destInitialized) {
      _destInitialized = true;
      final app = context.read<AppState>();
      final base = app.settings.downloadDir.trim();
      final sep = base.contains('\\') ? '\\' : '/';
      _destController.text = base.isEmpty ? '' : '$base${sep}Export';
      if (widget.active) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _presetId.isEmpty) {
            _pickDefaultPreset(context.read<ExportService>().presets);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _destController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  bool get _hasFixedSelectors => widget.selectors.isNotEmpty;

  void _pickDefaultPreset(List<ExportPreset> presets) {
    if (_presetId.isNotEmpty) return;
    ExportPreset? chosen;
    for (final preset in presets) {
      if (preset.id == 'tf-card-mp3' && preset.available) {
        chosen = preset;
        break;
      }
    }
    chosen ??= presets.isNotEmpty
        ? presets.firstWhere((p) => p.available, orElse: () => presets.first)
        : null;
    // Previewing an unavailable preset only produces an error banner; keep
    // the selection for context and explain it under the chips instead.
    if (chosen != null) _applyPreset(chosen, preview: chosen.available);
  }

  ExportPreset? _presetById(List<ExportPreset> presets, String id) {
    for (final preset in presets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  void _applyPreset(ExportPreset preset, {bool preview = true}) {
    setState(() {
      _presetId = preset.id;
      _bitrate = preset.lossy ? preset.bitrateDefault : 0;
      _layout = preset.layout.isEmpty ? 'flat' : preset.layout;
      _embedCover = preset.embedCover;
      _sidecarLyrics = preset.sidecarLyrics;
      _playlistFile = preset.playlistFile;
      _plan = null;
    });
    if (preview) _schedulePreview();
  }

  Map<String, dynamic> _currentSelectors() {
    if (_hasFixedSelectors) return Map<String, dynamic>.from(widget.selectors);
    switch (_sourceKind) {
      case 'downloads':
        return const {'downloads': true};
      case 'queue':
        return const {'queue': true};
      case 'history':
        return const {'history': true};
      case 'playlist':
        return {if (_collectionId.isNotEmpty) 'playlist': _collectionId};
      default:
        return const {'library': true};
    }
  }

  String get _sourceSummary {
    if (!_hasFixedSelectors) {
      return switch (_sourceKind) {
        'downloads' => '来源：已下载音乐',
        'queue' => '来源：当前播放队列',
        'history' => '来源：最近播放',
        'playlist' => '来源：本地歌单',
        _ => '来源：本地曲库',
      };
    }
    if (widget.subtitle != null && widget.subtitle!.trim().isNotEmpty) {
      return widget.subtitle!;
    }
    final selectors = widget.selectors;
    if (selectors['songs'] is List) {
      return '来源：${(selectors['songs'] as List).length} 首歌曲';
    }
    if (selectors['playlist'] != null) return '来源：本地歌单/收藏';
    if (selectors['downloads'] == true) return '来源：已下载音乐';
    if (selectors['downloadIds'] is List) return '来源：已下载任务';
    if (selectors['queue'] == true) return '来源：当前播放队列';
    if (selectors['history'] == true) return '来源：最近播放';
    if (selectors['toplists'] is List) return '来源：在线榜单';
    if (selectors['onlinePlaylists'] is List) return '来源：在线歌单';
    if (selectors['library'] == true) return '来源：本地曲库';
    return '来源：导出选择';
  }

  Map<String, dynamic> _buildBody() {
    final selectors = _currentSelectors();
    final body = <String, dynamic>{
      ...selectors,
      'preset': _presetId,
      'to': _destController.text.trim(),
      'layout': _layout,
      'embedCover': _embedCover,
      'sidecarLyrics': _sidecarLyrics,
      'playlistFile': _playlistFile,
      'asciiFilenames': _asciiFilenames,
      if (_bitrate > 0) 'bitrate': _bitrate,
      if (_nameController.text.trim().isNotEmpty)
        'name': _nameController.text.trim(),
    };
    return body;
  }

  bool get _canPreview {
    if (_presetId.isEmpty || _destController.text.trim().isEmpty) return false;
    final selectors = _currentSelectors();
    if (!_hasFixedSelectors &&
        _sourceKind == 'playlist' &&
        _collectionId.isEmpty) {
      return false;
    }
    return selectors.isNotEmpty;
  }

  void _schedulePreview() {
    _debounce?.cancel();
    if (!_canPreview) return;
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _preview();
    });
  }

  Future<void> _preview() async {
    if (!_canPreview || _planning) return;
    final token = ++_previewToken;
    final exports = context.read<ExportService>();
    setState(() {
      _planning = true;
      _notice = null;
    });
    try {
      final plan = await exports.previewExport(_buildBody());
      if (!mounted || token != _previewToken) return;
      setState(() {
        _plan = plan;
        _planning = false;
      });
    } catch (error) {
      if (!mounted || token != _previewToken) return;
      setState(() {
        _planning = false;
        _notice = '$error';
        _noticeIsError = true;
      });
    }
  }

  Future<void> _start({bool allowInsufficient = false}) async {
    if (!_canPreview || _busy) return;
    if (_plan?.blocked == true && !allowInsufficient) {
      final ok = await _confirmIgnoreSpace(_plan!);
      if (ok != true) return;
      allowInsufficient = true;
    }
    setState(() {
      _busy = true;
      _runError = null;
      _notice = null;
    });
    final exports = context.read<ExportService>();
    try {
      final body = _buildBody();
      if (allowInsufficient) body['allowInsufficientSpace'] = true;
      body['wait'] = false;
      final job = await exports.createExport(body);
      if (!mounted) return;
      setState(() {
        _jobId = job.id;
        _busy = false;
      });
      unawaited(_trackJob(job.id));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = '$error';
        _noticeIsError = true;
      });
    }
  }

  Future<void> _trackJob(String id) async {
    final exports = context.read<ExportService>();
    try {
      await exports.waitForJob(id);
    } catch (error) {
      if (mounted) setState(() => _runError = '$error');
    }
  }

  Future<bool?> _confirmIgnoreSpace(ExportJob plan) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('空间可能不足'),
        content: Text(
          '预计需要 ${formatBytes(plan.estimatedBytes)}，可用空间仅 '
          '${formatBytes(plan.freeSpaceBytes)}。\n\n继续导出可能在写入中途失败。'
          '建议清理空间、更换目标文件夹或选择更小的预设。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('仍然导出'),
          ),
        ],
      ),
    );
  }

  Future<void> _cancelJob(ExportJob job) async {
    try {
      await context.read<ExportService>().cancelExport(job.id);
    } catch (error) {
      if (mounted) {
        setState(() {
          _runError = '$error';
        });
      }
    }
  }

  Future<void> _retryJob(ExportJob job) async {
    try {
      await context.read<ExportService>().retryExport(job.id);
      unawaited(_trackJob(job.id));
    } catch (error) {
      if (mounted) {
        setState(() {
          _runError = '$error';
        });
      }
    }
  }

  Future<void> _saveCustomPreset(ExportPreset base) async {
    final controller = TextEditingController(
      text: base.lossy
          ? '我的 ${base.format.toUpperCase()} $_bitrate'
          : '我的 ${base.name}',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('保存自定义导出预设'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '预设名称',
            hintText: '例如：我的车载 MP3',
          ),
          onSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      final saved = await context.read<ExportService>().saveCustomPreset(
        name: name.trim(),
        base: base,
        bitrate: base.lossy ? _bitrate : 0,
        layout: _layout,
        embedCover: _embedCover,
        sidecarLyrics: _sidecarLyrics,
        playlistFile: _playlistFile,
      );
      if (!mounted) return;
      _applyPreset(saved, preview: false);
      setState(() {
        _notice = '已保存自定义预设「${saved.name}」';
        _noticeIsError = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _notice = '保存预设失败：$error';
        _noticeIsError = true;
      });
    }
  }

  Future<void> _deleteCustomPreset(ExportPreset preset) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除自定义预设'),
        content: Text('删除「${preset.name}」？已导出的文件不会受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await context.read<ExportService>().deleteCustomPreset(preset.id);
      if (!mounted) return;
      final presets = context.read<ExportService>().presets;
      if (presets.isNotEmpty) _applyPreset(presets.first, preview: false);
      setState(() {
        _notice = '已删除自定义预设';
        _noticeIsError = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _notice = '删除预设失败：$error';
          _noticeIsError = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final exports = context.watch<ExportService>();
    final presets = exports.presets;
    if (_presetId.isEmpty && presets.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _presetId.isEmpty) _pickDefaultPreset(presets);
      });
    }
    if (_presetId.isEmpty && presets.isNotEmpty) {
      // The post-frame callback above selects and previews the default preset.
    }
    final selected = _presetById(presets, _presetId);
    final job = _jobId == null ? null : exports.jobById(_jobId!);
    final activeJob = job != null && (job.isActive || job.status == 'planned');
    final content = <Widget>[
      if (widget.inSheet) ...[
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.devices_other_rounded,
                color: AppColors.accent,
                size: 21,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '导出到设备',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _sourceSummary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: context.neutral(0.45),
                    ),
                  ),
                ],
              ),
            ),
            if (activeJob)
              IconButton(
                tooltip: '收起当前任务',
                onPressed: () => setState(() => _jobId = null),
                icon: const Icon(Icons.close_rounded, size: 19),
              ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      if (!_hasFixedSelectors) ...[
        _SourcePicker(
          app: app,
          sourceKind: _sourceKind,
          collectionId: _collectionId,
          onSource: (kind) {
            setState(() {
              _sourceKind = kind;
              _plan = null;
            });
            _schedulePreview();
          },
          onCollection: (id) {
            setState(() {
              _sourceKind = 'playlist';
              _collectionId = id;
              _plan = null;
            });
            _schedulePreview();
          },
        ),
        const SizedBox(height: 12),
      ],
      if (_notice != null) ...[
        ToolNotice(
          message: _notice!,
          tone: _noticeIsError ? ToolNoticeTone.error : ToolNoticeTone.info,
          actionLabel: '关闭',
          onAction: () => setState(() => _notice = null),
        ),
        const SizedBox(height: 12),
      ],
      if (job != null)
        _ActiveJobView(
          job: job,
          runError: _runError,
          onCancel: _cancelJob,
          onRetry: _retryJob,
          onOpenFolder: canOpenDirectories
              ? () => openInFileManager(context, job.destination)
              : null,
          onNewExport: () => setState(() {
            _jobId = null;
            _runError = null;
            _plan = null;
            _schedulePreview();
          }),
        )
      else ...[
        _section(
          title: '目标设备与预设',
          trailing: selected != null
              ? TextButton.icon(
                  onPressed: () => _saveCustomPreset(selected),
                  icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                  label: const Text('保存为预设', style: TextStyle(fontSize: 12)),
                )
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (presets.isEmpty && exports.presetsLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              else if (presets.isEmpty)
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        exports.presetsError ?? '没有可用的导出预设',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    TextButton(
                      onPressed: () => exports.ensurePresets(refresh: true),
                      child: const Text('重试'),
                    ),
                  ],
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in presets)
                      _PresetChip(
                        preset: preset,
                        selected: preset.id == _presetId,
                        onTap: preset.available
                            ? () => _applyPreset(preset)
                            : null,
                      ),
                  ],
                ),
              if (presets.isNotEmpty && presets.every((p) => !p.available)) ...[
                const SizedBox(height: 10),
                Text(
                  isMobilePlatform(context)
                      ? '手机平台编解码器只能输出 M4A/WAV，这些 MP3 预设在此设备上不可用。可改用「格式转换」输出 M4A/WAV，或在桌面版导出 TF 卡/车载 MP3。'
                      : '当前编码器无法生成这些预设，请检查 ffmpeg 是否带有对应编码器。',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: context.neutral(0.55),
                  ),
                ),
              ],
              if (selected != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        selected.description,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: context.neutral(0.55),
                        ),
                      ),
                    ),
                    if (selected.custom)
                      IconButton(
                        tooltip: '删除自定义预设',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _deleteCustomPreset(selected),
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: context.neutral(0.4),
                        ),
                      ),
                  ],
                ),
                if (!selected.universal && selected.warning.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _WarningBanner(message: selected.warning),
                ],
                if (selected.lossy) ...[
                  const SizedBox(height: 12),
                  Text(
                    '码率 (kbps)',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: context.neutral(0.55),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final option in selected.bitrateOptions)
                        PagePill(
                          label: '$option',
                          selected: _bitrate == option,
                          onTap: () {
                            setState(() {
                              _bitrate = option;
                              _plan = null;
                            });
                            _schedulePreview();
                          },
                        ),
                      if (selected.bitrateOptions.isEmpty)
                        PagePill(
                          label: '${selected.bitrateDefault}',
                          selected: true,
                          onTap: () {},
                        ),
                    ],
                  ),
                  if (selected.format == 'mp3')
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'MP3 会优先选择来源的直接 MP3 档位，避免下载更大的 OGG/FLAC 后再转码；只在没有兼容档位时才转码一次。',
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.4,
                          color: context.neutral(0.46),
                        ),
                      ),
                    ),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _section(
          title: '目标文件夹与命名',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _destController,
                      decoration: const InputDecoration(
                        labelText: '目标文件夹 / TF 卡目录',
                        hintText: r'例如 D:\Music 或 E:\Music',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => _schedulePreview(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: '选择文件夹',
                    onPressed: () async {
                      final picked = await pickToolDirectory(
                        _destController.text.trim(),
                      );
                      if (picked != null && picked.trim().isNotEmpty) {
                        _destController.text = picked;
                        _schedulePreview();
                      }
                    },
                    icon: const Icon(Icons.folder_open_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: '导出名称（清单/播放列表文件名）',
                  hintText: '留空则使用 soundisle-export',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => _schedulePreview(),
              ),
              const SizedBox(height: 12),
              Text(
                '文件夹布局',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: context.neutral(0.55),
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  PagePill(
                    label: '平铺',
                    selected: _layout == 'flat',
                    onTap: () {
                      setState(() {
                        _layout = 'flat';
                        _plan = null;
                      });
                      _schedulePreview();
                    },
                  ),
                  PagePill(
                    label: '按歌手/专辑',
                    selected: _layout == 'artist_album',
                    onTap: () {
                      setState(() {
                        _layout = 'artist_album';
                        _plan = null;
                      });
                      _schedulePreview();
                    },
                  ),
                  PagePill(
                    label: '按歌单文件夹',
                    selected: _layout == 'playlist',
                    onTap: () {
                      setState(() {
                        _layout = 'playlist';
                        _plan = null;
                      });
                      _schedulePreview();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _ToggleRow(
                title: '内嵌封面',
                subtitle: '优先写入 JPEG 封面',
                value: _embedCover,
                onChanged: (value) {
                  setState(() {
                    _embedCover = value;
                    _plan = null;
                  });
                  _schedulePreview();
                },
              ),
              _ToggleRow(
                title: '生成 .lrc 歌词',
                subtitle: '有可用歌词时写入同名 .lrc',
                value: _sidecarLyrics,
                onChanged: (value) {
                  setState(() {
                    _sidecarLyrics = value;
                    _plan = null;
                  });
                  _schedulePreview();
                },
              ),
              _ToggleRow(
                title: '生成 .m3u8 播放列表',
                subtitle: '相对路径，方便拷到 TF 卡/车载设备',
                value: _playlistFile,
                onChanged: (value) {
                  setState(() {
                    _playlistFile = value;
                    _plan = null;
                  });
                  _schedulePreview();
                },
              ),
              _ToggleRow(
                title: 'ASCII 安全文件名',
                subtitle: '去掉中文与表情，适配菜单受限的老设备',
                value: _asciiFilenames,
                onChanged: (value) {
                  setState(() {
                    _asciiFilenames = value;
                    _plan = null;
                  });
                  _schedulePreview();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _section(
          title: '导出计划',
          trailing: _planning
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton.icon(
                  onPressed: _canPreview ? _preview : null,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('刷新预览', style: TextStyle(fontSize: 12)),
                ),
          child: _PlanView(
            plan: _plan,
            sourceSummary: _sourceSummary,
            canPreview: _canPreview,
            planning: _planning,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: !_canPreview || _busy ? null : () => _start(),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: _busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.drive_folder_upload_rounded, size: 19),
                label: Text(
                  _busy ? '正在创建导出任务…' : '开始导出',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: _canPreview && !_busy ? _preview : null,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.analytics_outlined, size: 18),
              label: const Text('预览'),
            ),
          ],
        ),
        const SizedBox(height: 18),
      ],
    ];
    final list = ListView(
      shrinkWrap: widget.inSheet,
      physics: widget.inSheet
          ? const ClampingScrollPhysics()
          : const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
      padding: EdgeInsets.fromLTRB(
        widget.inSheet ? 18 : 20,
        widget.inSheet ? 0 : 8,
        18,
        widget.inSheet ? 22 : 32,
      ),
      children: content,
    );
    if (widget.inSheet) return list;
    return list;
  }

  Widget _section({
    required String title,
    required Widget child,
    Widget? trailing,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}
