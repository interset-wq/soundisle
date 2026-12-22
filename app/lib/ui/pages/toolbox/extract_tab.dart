import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/tool_models.dart';
import '../../../core/tools_service.dart';
import '../../theme.dart';
import 'toolbox_common.dart';

const _extractFormats = ['mp3', 'm4a', 'flac', 'wav'];
const _extractBitrates = [128, 192, 256, 320];

/// 视频转音频: one video, a chosen audio track, and a title that becomes both
/// the file name and the embedded title tag, so the result lands in the
/// library under the same naming rules as downloads.
class ExtractTab extends StatefulWidget {
  const ExtractTab({super.key, this.request});

  final ToolboxOpenRequest? request;

  @override
  State<ExtractTab> createState() => _ExtractTabState();
}

class _ExtractTabState extends State<ExtractTab> {
  String? _path;
  ToolMediaInfo? _info;
  bool _inspecting = false;
  String? _inspectError;
  int _track = 0;
  String _title = '';
  final _titleField = TextEditingController();
  String _format = 'mp3';
  int _bitrate = 192;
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
      if (request.paths.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _inspectPath(request.paths.first);
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant ExtractTab oldWidget) {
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
    _titleField.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final path = await pickToolFile(extensions: kToolVideoExts, label: '视频');
    if (!mounted || path == null) return;
    await _inspectPath(path);
  }

  Future<void> _inspectPath(String path) async {
    final tools = context.read<ToolsService>();
    setState(() {
      _path = path;
      _info = null;
      _inspectError = null;
      _inspecting = true;
      _notice = null;
    });
    try {
      final info = await tools.inspect(path);
      if (!mounted) return;
      if (info.audioTracks.isEmpty) {
        setState(() {
          _inspectError = '这个视频没有可用的音频轨道。';
          _inspecting = false;
        });
        return;
      }
      setState(() {
        _info = info;
        _track = 0;
        _title = info.title.isNotEmpty ? info.title : baseStem(path);
        _titleField.text = _title;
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

  String _effectiveFormat(ToolCapabilities? caps) {
    if (caps == null) return _format;
    if (caps.output(_format)?.available == true) return _format;
    for (final format in caps.outputFormats) {
      if (_extractFormats.contains(format.id) && format.available) {
        return format.id;
      }
    }
    return _format;
  }

  Future<void> _extract(ToolsService tools, ToolCapabilities caps) async {
    final formatId = _effectiveFormat(caps);
    final lossy = caps.output(formatId)?.lossy ?? false;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final result = await tools.enqueue({
        'kind': 'extract',
        'inputs': [_path],
        'outputDir': _outputDir.isEmpty ? caps.defaultOutputDir : _outputDir,
        'options': {
          'format': formatId,
          if (lossy) 'bitrateKbps': _bitrate,
          'track': _track,
          'title': _title.trim(),
        },
      });
      if (!mounted) return;
      if (result.jobs.isEmpty) {
        setState(() {
          _noticeTone = ToolNoticeTone.error;
          _notice = result.rejected.isEmpty
              ? '没有可处理的文件。'
              : result.rejected.first.reason;
        });
        return;
      }
      setState(() {
        _noticeTone = ToolNoticeTone.info;
        _notice = '已加入提取任务，可在「任务」里查看进度。';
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

  String _trackLabel(ToolAudioTrack track) {
    final parts = <String>[
      '音轨 ${track.index + 1}',
      if (track.codec.isNotEmpty) track.codec,
      if (track.channels > 0) _channelsLabel(track.channels),
      // 'und' is the extractor's "undetermined" placeholder, not a language.
      if (track.language.isNotEmpty && track.language != 'und')
        track.language,
      if (track.title.isNotEmpty) track.title,
    ];
    return parts.join(' · ');
  }

  String _channelsLabel(int channels) => switch (channels) {
    1 => '单声道',
    2 => '立体声',
    _ => '$channels 声道',
  };

  @override
  Widget build(BuildContext context) {
    final tools = context.watch<ToolsService>();
    final caps = tools.capabilities;
    final ready = caps != null && caps.available;
    final formatId = _effectiveFormat(caps);
    final formats = [
      for (final id in _extractFormats)
        if (caps?.output(id) != null) caps!.output(id)!,
    ];
    final lossy = caps?.output(formatId)?.lossy ?? false;
    final canRun = ready && !_busy && _info != null && _title.trim().isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        if (_notice != null) ...[
          ToolNotice(message: _notice!, tone: _noticeTone),
          const SizedBox(height: 12),
        ],
        if (!ready && caps != null) ...[
          ToolNotice(
            message: caps.message.isEmpty ? '当前没有可用的编码器，无法提取音频。' : caps.message,
            tone: ToolNoticeTone.warning,
          ),
          const SizedBox(height: 12),
        ],
        ToolPanel(
          title: '视频文件',
          trailing: TextButton.icon(
            onPressed: _busy || _inspecting ? null : _pick,
            icon: const Icon(Icons.video_file_outlined, size: 16),
            label: Text(
              _path == null ? '选择视频' : '更换',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          child: _path == null
              ? ToolEmptyState(
                  icon: Icons.movie_outlined,
                  title: '选择一个视频文件',
                  message: '支持 ${kToolVideoExts.join('、')}。',
                  action: FilledButton.tonal(
                    onPressed: _pick,
                    child: const Text('选择视频文件', style: TextStyle(fontSize: 12)),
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
              : Text(
                  baseName(_path!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
        ),
        if (_info != null) ...[
          const SizedBox(height: 12),
          ToolPanel(
            title: '音轨',
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final track in _info!.audioTracks)
                  ToolChoice(
                    label: _trackLabel(track),
                    selected: _track == track.index,
                    onTap: _busy
                        ? null
                        : () => setState(() => _track = track.index),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ToolPanel(
            title: '输出',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ToolField(
                  label: '标题（文件名与标签）',
                  hint: '与下载文件使用相同的命名规则，非法字符会被替换。',
                  child: TextField(
                    controller: _titleField,
                    enabled: !_busy,
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    onChanged: (value) => setState(() => _title = value),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 22,
                  runSpacing: 14,
                  children: [
                    ToolField(
                      label: '格式',
                      child: Wrap(
                        spacing: 6,
                        children: [
                          for (final format in formats)
                            ToolChoice(
                              label: format.label,
                              selected: formatId == format.id,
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
                            for (final rate in _extractBitrates)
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
                              : (value) => setState(
                                  () => _bitrate = value ?? _bitrate,
                                ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                ToolOutputDirField(
                  path: _outputDir,
                  fallback: caps?.defaultOutputDir ?? '',
                  onChanged: (value) => setState(() => _outputDir = value),
                ),
                const SizedBox(height: 10),
                Text(
                  '将输出：${_title.trim().isEmpty ? '（请填写标题）' : _title.trim()}.$formatId',
                  style: TextStyle(fontSize: 11.5, color: context.neutral(0.5)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: caps != null && canRun
                  ? () => _extract(tools, caps)
                  : null,
              icon: _busy
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.audiotrack_rounded, size: 16),
              label: const Text('提取音频', style: TextStyle(fontSize: 12.5)),
            ),
          ),
        ],
      ],
    );
  }
}
