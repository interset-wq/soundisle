import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/player_controller.dart';
import '../../../core/tool_models.dart';
import '../../../core/tools_service.dart';
import '../../theme.dart';
import 'toolbox_common.dart';

const _minClipMs = 50;
const _maxFadeMs = 5000;
const _trimBitrates = [128, 192, 256, 320];

/// 剪辑: one source file, a typed or dragged range, optional fades, and a
/// preview that renders the cut into a temporary file and plays it.
class TrimTab extends StatefulWidget {
  const TrimTab({super.key, this.request});

  final ToolboxOpenRequest? request;

  @override
  State<TrimTab> createState() => _TrimTabState();
}

class _TrimTabState extends State<TrimTab> {
  String? _path;
  ToolMediaInfo? _info;
  bool _inspecting = false;
  String? _inspectError;
  int _startMs = 0;
  int _endMs = 0;
  int _fadeInMs = 0;
  int _fadeOutMs = 0;
  String _format = '';
  int _bitrate = 256;
  String _outputDir = '';
  final _startField = TextEditingController();
  final _endField = TextEditingController();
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
      if (request.paths.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _inspectPath(request.paths.first);
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant TrimTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final request = widget.request;
    if (request != null &&
        request.token != _seenRequest &&
        request.paths.isNotEmpty) {
      _seenRequest = request.token;
      _inspectPath(request.paths.first);
    }
  }

  @override
  void dispose() {
    _startField.dispose();
    _endField.dispose();
    super.dispose();
  }

  int get _durationMs => _info?.durationMs ?? 0;

  String? get _validation {
    if (_info == null) return null;
    if (_endMs <= _startMs) return '结束时间必须晚于开始时间。';
    final clip = _endMs - _startMs;
    if (clip < _minClipMs) return '选区至少需要 ${_minClipMs}ms。';
    if (_fadeInMs + _fadeOutMs > clip) return '淡入与淡出的总时长不能超过选区时长。';
    return null;
  }

  Future<void> _pick() async {
    final path = await pickToolFile(extensions: kToolAudioExts, label: '音频');
    if (!mounted || path == null) return;
    await _inspectPath(path);
  }

  Future<void> _inspectPath(String path) async {
    setState(() {
      _path = path;
      _info = null;
      _inspectError = null;
      _inspecting = true;
      _notice = null;
    });
    try {
      final info = await context.read<ToolsService>().inspect(path);
      if (!mounted) return;
      if (info.durationMs <= 0) {
        setState(() {
          _inspectError = '无法读取这个文件的时长，换一个文件或检查编码器是否可用。';
          _inspecting = false;
        });
        return;
      }
      setState(() {
        _info = info;
        _startMs = 0;
        _endMs = info.durationMs;
        _fadeInMs = 0;
        _fadeOutMs = 0;
        _syncFields();
        _inspecting = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _inspectError = error.message;
        _inspecting = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _inspectError = '$error';
        _inspecting = false;
      });
    }
  }

  void _syncFields() {
    _startField.text = formatClock(_startMs);
    _endField.text = formatClock(_endMs);
  }

  void _setRange(int start, int end) {
    final duration = _durationMs;
    setState(() {
      _startMs = start.clamp(0, duration);
      _endMs = end.clamp(0, duration);
      _syncFields();
    });
  }

  void _commitStart(String text) {
    final value = parseClock(text);
    if (value == null) {
      setState(_syncFields);
      return;
    }
    _setRange(value, _endMs);
  }

  void _commitEnd(String text) {
    final value = parseClock(text);
    if (value == null) {
      setState(_syncFields);
      return;
    }
    _setRange(_startMs, value);
  }

  Map<String, dynamic> _options() {
    final lossy =
        context.read<ToolsService>().capabilities?.output(_format)?.lossy ??
        false;
    return {
      if (_format.isNotEmpty) 'format': _format,
      if (lossy) 'bitrateKbps': _bitrate,
      'startMs': _startMs,
      'endMs': _endMs,
      'fadeInMs': _fadeInMs,
      'fadeOutMs': _fadeOutMs,
    };
  }

  Future<void> _preview(ToolsService tools) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final temp = await getTemporaryDirectory();
      final dir = '${temp.path}${Platform.pathSeparator}soundisle-preview';
      final result = await tools.enqueue({
        'kind': 'trim',
        'inputs': [_path],
        'outputDir': dir,
        'options': _options(),
      });
      if (!mounted) return;
      if (result.jobs.isEmpty) {
        _showRefused(result);
        return;
      }
      final finished = await tools.whenFinished(result.jobs.single.id);
      if (!mounted) return;
      if (finished.status != toolStatusDone || finished.output.isEmpty) {
        setState(() {
          _noticeTone = ToolNoticeTone.error;
          _notice =
              '预览失败：${finished.error.isEmpty ? toolErrorKindLabel(finished.errorKind) : finished.error}';
        });
        return;
      }
      await context.read<PlayerController>().playUri(Uri.file(finished.output));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.error;
        _notice = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _noticeTone = ToolNoticeTone.error;
        _notice = '预览失败：$error';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export(ToolsService tools, ToolCapabilities caps) async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final result = await tools.enqueue({
        'kind': 'trim',
        'inputs': [_path],
        'outputDir': _outputDir.isEmpty ? caps.defaultOutputDir : _outputDir,
        'options': _options(),
      });
      if (!mounted) return;
      if (result.jobs.isEmpty) {
        _showRefused(result);
        return;
      }
      setState(() {
        _noticeTone = ToolNoticeTone.info;
        _notice = '已加入剪辑任务，输出为新文件，原文件保持不变。';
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

  void _showRefused(ToolEnqueueResult result) {
    setState(() {
      _noticeTone = ToolNoticeTone.error;
      _notice = result.rejected.isEmpty
          ? '没有可处理的文件。'
          : result.rejected.first.reason;
    });
  }

  String _outputName(ToolCapabilities? caps) {
    final path = _path;
    if (path == null) return '';
    var ext = _format;
    if (ext.isEmpty) {
      final original = fileExtOf(path);
      final preferred = switch (original) {
        'mp3' => 'mp3',
        'm4a' || 'aac' => 'm4a',
        'flac' => 'flac',
        'wav' => 'wav',
        'ogg' || 'opus' => 'ogg',
        _ => 'flac',
      };
      final candidates = [preferred, 'mp3', 'm4a', 'flac', 'wav', 'ogg'];
      ext = preferred;
      if (caps != null && caps.output(preferred)?.available != true) {
        for (final id in candidates) {
          if (caps.output(id)?.available == true) {
            ext = id;
            break;
          }
        }
      }
    }
    return '${baseStem(path)} - 剪辑.$ext';
  }

  @override
  Widget build(BuildContext context) {
    final tools = context.watch<ToolsService>();
    final caps = tools.capabilities;
    final ready = caps != null && caps.available;
    final validation = _validation;
    final canRun = ready && !_busy && _info != null && validation == null;
    final selected = _format.isEmpty ? null : caps?.output(_format);
    final lossy = selected?.lossy ?? false;
    final clip = _endMs - _startMs;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        if (_notice != null) ...[
          ToolNotice(message: _notice!, tone: _noticeTone),
          const SizedBox(height: 12),
        ],
        if (!ready && caps != null) ...[
          ToolNotice(
            message: caps.message.isEmpty ? '当前没有可用的编码器，无法剪辑。' : caps.message,
            tone: ToolNoticeTone.warning,
          ),
          const SizedBox(height: 12),
        ],
        ToolPanel(
          title: '源文件',
          trailing: TextButton.icon(
            onPressed: _busy || _inspecting ? null : _pick,
            icon: const Icon(Icons.folder_open_rounded, size: 16),
            label: Text(
              _path == null ? '选择文件' : '更换',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          child: _path == null
              ? ToolEmptyState(
                  icon: Icons.content_cut_rounded,
                  title: '选择一个音频文件开始剪辑',
                  message: '剪辑在采样点上精确切割，不是关键帧切割。',
                  action: FilledButton.tonal(
                    onPressed: _pick,
                    child: const Text('选择音频文件', style: TextStyle(fontSize: 12)),
                  ),
                )
              : _inspecting
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : _inspectError != null
              ? ToolNotice(
                  message: _inspectError!,
                  tone: ToolNoticeTone.error,
                  actionLabel: '重新选择',
                  onAction: _pick,
                )
              : Row(
                  children: [
                    Icon(
                      Icons.audio_file_outlined,
                      size: 18,
                      color: context.neutral(0.5),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        baseName(_path!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Text(
                      '时长 ${formatDurationSeconds(_durationMs)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.neutral(0.5),
                      ),
                    ),
                  ],
                ),
        ),
        if (_info != null) ...[
          const SizedBox(height: 12),
          ToolPanel(
            title: '选区',
            trailing: Text(
              '长度 ${formatClock(clip < 0 ? 0 : clip)}',
              style: TextStyle(fontSize: 12, color: context.neutral(0.5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                RangeSlider(
                  min: 0,
                  max: _durationMs.toDouble(),
                  values: RangeValues(_startMs.toDouble(), _endMs.toDouble()),
                  onChanged: _busy
                      ? null
                      : (values) => setState(() {
                          _startMs = values.start.round();
                          _endMs = values.end.round();
                          _syncFields();
                        }),
                ),
                Row(
                  children: [
                    Expanded(
                      child: ToolField(
                        label: '开始 (mm:ss.mmm)',
                        child: _ClockField(
                          controller: _startField,
                          enabled: !_busy,
                          onSubmitted: _commitStart,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: ToolField(
                        label: '结束 (mm:ss.mmm)',
                        child: _ClockField(
                          controller: _endField,
                          enabled: !_busy,
                          onSubmitted: _commitEnd,
                        ),
                      ),
                    ),
                  ],
                ),
                if (validation != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    validation,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFFE0644F),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          ToolPanel(
            title: '淡入淡出',
            child: Column(
              children: [
                _FadeSlider(
                  label: '淡入',
                  valueMs: _fadeInMs,
                  enabled: !_busy,
                  onChanged: (ms) => setState(() => _fadeInMs = ms),
                ),
                _FadeSlider(
                  label: '淡出',
                  valueMs: _fadeOutMs,
                  enabled: !_busy,
                  onChanged: (ms) => setState(() => _fadeOutMs = ms),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ToolPanel(
            title: '输出',
            child: Wrap(
              spacing: 22,
              runSpacing: 14,
              children: [
                ToolField(
                  label: '格式',
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ToolChoice(
                        label: '保持原格式',
                        selected: _format.isEmpty,
                        onTap: _busy
                            ? null
                            : () => setState(() => _format = ''),
                      ),
                      for (final format
                          in caps?.outputFormats ?? const <ToolOutputFormat>[])
                        ToolChoice(
                          label: format.label,
                          selected: _format == format.id,
                          onTap: format.available && !_busy
                              ? () => setState(() => _format = format.id)
                              : null,
                          disabledReason: format.reason,
                        ),
                    ],
                  ),
                ),
                if (lossy)
                  ToolField(
                    label: '码率',
                    child: DropdownButton<int>(
                      value: _bitrate,
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final rate in _trimBitrates)
                          DropdownMenuItem(
                            value: rate,
                            child: Text(
                              '$rate kbps',
                              style: const TextStyle(fontSize: 12.5),
                            ),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) =>
                                setState(() => _bitrate = value ?? _bitrate),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ToolPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ToolOutputDirField(
                  path: _outputDir,
                  fallback: caps?.defaultOutputDir ?? '',
                  onChanged: (value) => setState(() => _outputDir = value),
                ),
                const SizedBox(height: 10),
                Text(
                  '将输出：${_outputName(caps)}',
                  style: TextStyle(fontSize: 11.5, color: context.neutral(0.5)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton.icon(
                onPressed: canRun ? () => _preview(tools) : null,
                icon: const Icon(Icons.headphones_rounded, size: 16),
                label: const Text('试听选区', style: TextStyle(fontSize: 12.5)),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: caps != null && canRun
                    ? () => _export(tools, caps)
                    : null,
                icon: _busy
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.content_cut_rounded, size: 16),
                label: const Text('导出剪辑', style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ClockField extends StatelessWidget {
  const _ClockField({
    required this.controller,
    required this.enabled,
    required this.onSubmitted,
  });

  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      style: const TextStyle(
        fontSize: 13,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      ),
      onSubmitted: onSubmitted,
      onEditingComplete: () => onSubmitted(controller.text),
    );
  }
}

class _FadeSlider extends StatelessWidget {
  const _FadeSlider({
    required this.label,
    required this.valueMs,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final int valueMs;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 40,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: context.neutral(0.6)),
          ),
        ),
        Expanded(
          child: Slider(
            min: 0,
            max: _maxFadeMs.toDouble(),
            divisions: _maxFadeMs ~/ 100,
            value: valueMs.toDouble(),
            onChanged: enabled ? (value) => onChanged(value.round()) : null,
          ),
        ),
        SizedBox(
          width: 56,
          child: Text(
            '${(valueMs / 1000).toStringAsFixed(1)} s',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: context.neutral(0.6),
            ),
          ),
        ),
      ],
    );
  }
}
