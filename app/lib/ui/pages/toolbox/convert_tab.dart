import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/tool_models.dart';
import '../../../core/tool_presets.dart';
import '../../../core/tools_service.dart';
import '../../theme.dart';
import 'toolbox_common.dart';

const _bitrateOptions = [96, 128, 192, 256, 320];
const _sampleRateOptions = [0, 44100, 48000, 96000];

/// 格式转换: pick audio files, choose the target container and encoder
/// options, and queue one job per file.
class ConvertTab extends StatefulWidget {
  const ConvertTab({super.key, this.request});

  final ToolboxOpenRequest? request;

  @override
  State<ConvertTab> createState() => _ConvertTabState();
}

class _ConvertTabState extends State<ConvertTab> {
  final List<String> _inputs = [];
  final Map<String, String> _refused = {};
  String _format = 'mp3';
  int _bitrate = 192;
  int _sampleRate = 0;
  String _channels = 'keep';
  String _outputDir = '';
  bool _busy = false;
  String? _notice;
  ToolNoticeTone _noticeTone = ToolNoticeTone.info;
  int _seenRequest = 0;

  @override
  void initState() {
    super.initState();
    final request = widget.request;
    if (request != null) {
      _seenRequest = request.token;
      _addInputs(request.paths);
    }
  }

  @override
  void didUpdateWidget(covariant ConvertTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final request = widget.request;
    if (request != null && request.token != _seenRequest) {
      _seenRequest = request.token;
      setState(() {
        _addInputs(request.paths);
        _notice = null;
      });
    }
  }

  void _addInputs(Iterable<String> paths) {
    for (final path in paths) {
      if (path.trim().isEmpty) continue;
      if (!_inputs.contains(path)) _inputs.add(path);
      _refused.remove(path);
    }
  }

  /// Picks the selected format when the active engine supports it, otherwise
  /// the first available output format (for example M4A instead of MP3 on a
  /// phone's platform codecs).
  String _effectiveFormat(ToolCapabilities? caps) {
    if (caps == null) return _format;
    if (caps.output(_format)?.available == true) return _format;
    for (final format in caps.outputFormats) {
      if (format.available) return format.id;
    }
    return _format;
  }

  bool _matchesPreset(ToolPreset preset, {String? format}) => preset.matches(
    format: format ?? _format,
    bitrateKbps: _bitrate,
    sampleRate: _sampleRate,
    channels: _channels,
    outputDir: _outputDir,
  );

  void _applyPreset(ToolCapabilities? caps, ToolPreset preset) {
    if (caps != null && caps.output(preset.format)?.available != true) return;
    setState(() {
      _format = preset.format;
      _bitrate = preset.bitrateKbps;
      _sampleRate = preset.sampleRate;
      _channels = preset.channels;
      _outputDir = preset.outputDir;
      _notice = null;
    });
  }

  Future<void> _savePreset(ToolsService tools) async {
    final formatId = _effectiveFormat(tools.capabilities);
    final suggested = formatId == 'flac'
        ? 'FLAC 无损归档'
        : '${formatId.toUpperCase()} $_bitrate kbps';
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _SavePresetDialog(initialName: suggested),
    );
    final trimmed = name?.trim() ?? '';
    if (!mounted || trimmed.isEmpty) return;
    final preset = await tools.saveConvertPreset(
      name: trimmed,
      format: formatId,
      bitrateKbps: _bitrate,
      sampleRate: _sampleRate,
      channels: _channels,
      outputDir: _outputDir,
    );
    if (!mounted) return;
    setState(() {
      _noticeTone = ToolNoticeTone.info;
      _notice = '已保存预设「${preset.name}」。';
    });
  }

  Future<void> _pick() async {
    final picked = await pickToolFiles(extensions: kToolAudioExts, label: '音频');
    if (!mounted || picked.isEmpty) return;
    setState(() {
      for (final path in picked) {
        if (!_inputs.contains(path)) _inputs.add(path);
      }
      _notice = null;
    });
  }

  Future<void> _start(ToolsService tools, ToolCapabilities caps) async {
    final formatId = _effectiveFormat(caps);
    final format = caps.output(formatId);
    final lossy = format?.lossy ?? false;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final result = await tools.enqueue({
        'kind': 'convert',
        'inputs': _inputs,
        'outputDir': _outputDir.isEmpty ? caps.defaultOutputDir : _outputDir,
        'options': {
          'format': formatId,
          if (lossy) 'bitrateKbps': _bitrate,
          'sampleRate': _sampleRate,
          'channels': _channels,
        },
      });
      if (!mounted) return;
      setState(() {
        final accepted = {for (final job in result.jobs) job.input};
        _inputs.removeWhere(accepted.contains);
        _refused
          ..clear()
          ..addEntries(result.rejected.map((r) => MapEntry(r.input, r.reason)));
        _noticeTone = ToolNoticeTone.info;
        _notice = result.rejected.isEmpty
            ? '已加入 ${result.jobs.length} 个转换任务，可在「任务」里查看进度。'
            : '已加入 ${result.jobs.length} 个任务，${result.rejected.length} 个文件被跳过（见下方原因）。';
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.error;
        _notice = error.message;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tools = context.watch<ToolsService>();
    final caps = tools.capabilities;
    final ready = caps != null && caps.available;
    final formatId = _effectiveFormat(caps);
    final outputFormats = caps?.outputFormats ?? const <ToolOutputFormat>[];
    final selectedFormat = caps?.output(formatId);
    final lossy = selectedFormat?.lossy ?? false;
    final blockedReason = !ready
        ? (caps?.message.isNotEmpty == true ? caps!.message : '正在检测本地转码能力…')
        : null;
    final presets = tools.convertPresets;
    ToolPreset? activePreset;
    for (final preset in presets) {
      if (_matchesPreset(preset, format: formatId)) {
        activePreset = preset;
        break;
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        if (_notice != null) ...[
          ToolNotice(message: _notice!, tone: _noticeTone),
          const SizedBox(height: 12),
        ],
        ToolPanel(
          title: '快捷预设',
          trailing: TextButton.icon(
            onPressed: _busy ? null : () => _savePreset(tools),
            icon: const Icon(Icons.bookmark_add_outlined, size: 16),
            label: const Text('保存当前设置', style: TextStyle(fontSize: 12)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in presets)
                    _PresetChip(
                      preset: preset,
                      selected: activePreset?.id == preset.id,
                      enabled:
                          !_busy &&
                          (caps == null ||
                              (caps.output(preset.format)?.available ?? false)),
                      onTap: () => _applyPreset(caps, preset),
                      onDelete: preset.custom && !_busy
                          ? () => tools.deleteConvertPreset(preset.id)
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                activePreset?.description ?? '一键套用常用参数；自定义预设会保存在本机，下次打开仍可使用。',
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.45)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ToolPanel(
          title: '源文件',
          trailing: TextButton.icon(
            onPressed: _busy ? null : _pick,
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('添加文件', style: TextStyle(fontSize: 12)),
          ),
          child: _inputs.isEmpty
              ? ToolEmptyState(
                  icon: Icons.audio_file_outlined,
                  title: '还没有选择文件',
                  message: '支持 ${kToolAudioExts.join('、')}。无法解码的格式会在提交时说明原因。',
                  action: FilledButton.tonal(
                    onPressed: _busy ? null : _pick,
                    child: const Text('选择音频文件', style: TextStyle(fontSize: 12)),
                  ),
                )
              : Column(
                  children: [
                    for (final path in _inputs)
                      _InputRow(
                        path: path,
                        refusedReason: _refused[path],
                        onRemove: _busy
                            ? null
                            : () => setState(() {
                                _inputs.remove(path);
                                _refused.remove(path);
                              }),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        ToolPanel(
          title: '输出格式',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final format in outputFormats)
                ToolChoice(
                  label: format.label,
                  selected: formatId == format.id,
                  onTap: format.available && !_busy
                      ? () => setState(() => _format = format.id)
                      : null,
                  disabledReason: format.reason.isEmpty
                      ? '当前编码器不支持该格式'
                      : format.reason,
                ),
              if (outputFormats.isEmpty)
                Text(
                  '等待编码器检测结果…',
                  style: TextStyle(fontSize: 12, color: context.neutral(0.45)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ToolPanel(
          title: '编码选项',
          child: Wrap(
            spacing: 22,
            runSpacing: 14,
            children: [
              ToolField(
                label: '码率',
                hint: lossy ? null : '无损格式不使用码率。',
                child: DropdownButton<int>(
                  value: _bitrate,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final rate in _bitrateOptions)
                      DropdownMenuItem(
                        value: rate,
                        child: Text(
                          '$rate kbps',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                  ],
                  onChanged: lossy && !_busy
                      ? (value) => setState(() => _bitrate = value ?? _bitrate)
                      : null,
                ),
              ),
              ToolField(
                label: '采样率',
                child: DropdownButton<int>(
                  value: _sampleRate,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final rate in _sampleRateOptions)
                      DropdownMenuItem(
                        value: rate,
                        child: Text(
                          rate == 0
                              ? '保持原样'
                              : '${(rate / 1000).toStringAsFixed(rate % 1000 == 0 ? 0 : 1)} kHz',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _sampleRate = value ?? 0),
                ),
              ),
              ToolField(
                label: '声道',
                child: Wrap(
                  spacing: 6,
                  children: [
                    for (final option in const [
                      ('keep', '保持'),
                      ('mono', '单声道'),
                      ('stereo', '立体声'),
                    ])
                      ToolChoice(
                        label: option.$2,
                        selected: _channels == option.$1,
                        onTap: _busy
                            ? null
                            : () => setState(() => _channels = option.$1),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ToolPanel(
          child: ToolOutputDirField(
            path: _outputDir,
            fallback: caps?.defaultOutputDir ?? '',
            onChanged: (value) => setState(() => _outputDir = value),
          ),
        ),
        const SizedBox(height: 16),
        if (blockedReason != null) ...[
          ToolNotice(
            message: blockedReason,
            tone: caps?.available == false
                ? ToolNoticeTone.warning
                : ToolNoticeTone.info,
          ),
          const SizedBox(height: 12),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: caps != null && ready && !_busy && _inputs.isNotEmpty
                ? () => _start(tools, caps)
                : null,
            icon: _busy
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow_rounded, size: 18),
            label: Text(
              _inputs.isEmpty ? '开始转换' : '开始转换 ${_inputs.length} 个文件',
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
        ),
      ],
    );
  }
}

class _SavePresetDialog extends StatefulWidget {
  const _SavePresetDialog({required this.initialName});

  final String initialName;

  @override
  State<_SavePresetDialog> createState() => _SavePresetDialogState();
}

class _SavePresetDialogState extends State<_SavePresetDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('保存为预设'),
      content: SizedBox(
        width: 320,
        child: TextField(
          controller: _controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(labelText: '预设名称', counterText: ''),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.preset,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.onDelete,
  });

  final ToolPreset preset;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final chip = InputChip(
      label: Text(
        preset.name,
        style: TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: !enabled
              ? context.neutral(0.3)
              : selected
              ? accent
              : context.neutral(0.6),
        ),
      ),
      selected: selected,
      onSelected: enabled ? (_) => onTap() : null,
      onDeleted: onDelete,
      deleteIcon: const Icon(Icons.close_rounded, size: 14),
      deleteButtonTooltipMessage: '删除预设',
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      side: BorderSide(
        color: selected ? accent.withValues(alpha: 0.32) : Colors.transparent,
      ),
      selectedColor: accent.withValues(alpha: 0.1),
      backgroundColor: context.neutral(0.04),
      disabledColor: context.neutral(0.02),
    );
    return Tooltip(
      message: preset.description.isEmpty
          ? preset.name
          : '${preset.name}\n${preset.description}',
      child: chip,
    );
  }
}

class _InputRow extends StatelessWidget {
  const _InputRow({required this.path, this.refusedReason, this.onRemove});

  final String path;
  final String? refusedReason;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final refused = refusedReason != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(
            refused ? Icons.warning_amber_rounded : Icons.music_note_rounded,
            size: 16,
            color: refused ? const Color(0xFFD08A2E) : context.neutral(0.45),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  baseName(path),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  refused ? refusedReason! : path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: refused
                        ? const Color(0xFFD08A2E)
                        : context.neutral(0.4),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '移除',
            onPressed: onRemove,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: context.neutral(0.5),
            ),
          ),
        ],
      ),
    );
  }
}
