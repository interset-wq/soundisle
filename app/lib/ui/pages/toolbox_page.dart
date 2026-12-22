import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/tool_models.dart';
import '../../core/tools_service.dart';
import '../theme.dart';
import '../widgets/export_flow.dart';
import '../widgets/page_scaffold.dart';
import 'toolbox/convert_tab.dart';
import 'toolbox/extract_tab.dart';
import 'toolbox/jobs_tab.dart';
import 'toolbox/repair_tab.dart';
import 'toolbox/toolbox_common.dart';
import 'toolbox/trim_tab.dart';

/// 工具箱 (desktop only): format conversion, encoding repair, trimming,
/// video → audio, and the shared job queue. Mounted by the shell at its own
/// destination; [active] defers the first probe until the user opens it.
class ToolboxPage extends StatefulWidget {
  const ToolboxPage({super.key, this.active = true});

  final bool active;

  @override
  State<ToolboxPage> createState() => _ToolboxPageState();
}

class _ToolboxPageState extends State<ToolboxPage> {
  static const _labels = ['格式转换', '编码修复', '剪辑', '视频转音频', '导出到设备', '任务'];

  int _tab = 0;
  bool _opened = false;
  bool _dragging = false;
  int _seenRequest = 0;
  String? _dropNotice;
  ToolNoticeTone _dropTone = ToolNoticeTone.info;

  @override
  void initState() {
    super.initState();
    if (widget.active) _open();
  }

  @override
  void didUpdateWidget(covariant ToolboxPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _open();
    if (!widget.active && _dragging) _dragging = false;
  }

  void _open() {
    _opened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<ToolsService>().ensureCapabilities());
    });
  }

  void _handleDrop(List<String> files) {
    final plan = planToolDrop(files, _tab);
    final messages = <String>[];
    if (plan.ignoredVideos > 0) {
      messages.add('已添加 ${plan.paths.length} 个音频文件；视频请切到「视频转音频」后拖入。');
    }
    if (plan.extraVideos > 0) {
      messages.add('一次只能提取一个视频，已使用第一个视频。');
    }
    if (plan.unsupported > 0) {
      messages.add('已忽略 ${plan.unsupported} 个不支持的文件。');
    }
    if (plan.isEmpty) {
      setState(() {
        _dragging = false;
        _dropTone = ToolNoticeTone.warning;
        _dropNotice = messages.isEmpty ? '没有可添加的文件。' : messages.join(' ');
      });
      return;
    }
    setState(() {
      _dragging = false;
      _tab = plan.tab;
      _dropTone = messages.isEmpty
          ? ToolNoticeTone.info
          : ToolNoticeTone.warning;
      _dropNotice = messages.isEmpty
          ? '已添加 ${plan.paths.length} 个文件。'
          : messages.join(' ');
    });
    context.read<ToolsService>().openToolbox(paths: plan.paths, tab: plan.tab);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && !_opened) return const SizedBox.shrink();
    final tools = context.watch<ToolsService>();
    final request = tools.openRequest;
    if (request != null && request.token != _seenRequest) {
      _seenRequest = request.token;
      _tab = request.tab.clamp(0, _labels.length - 1);
    }
    final caps = tools.capabilities;
    final probing =
        tools.capabilitiesLoading ||
        (caps == null && tools.capabilitiesError == null);

    final page = PageScaffold(
      title: '工具',
      subtitle: caps == null ? '本地转换、修复与剪辑' : '任务在后台排队，离开页面也会继续',
      toolbar: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < _labels.length; i++)
            PagePill(
              label: _labels[i],
              selected: _tab == i,
              count: i == 5 && tools.activeJobs.isNotEmpty
                  ? tools.activeJobs.length
                  : null,
              onTap: () => setState(() => _tab = i),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_dropNotice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: ToolNotice(
                message: _dropNotice!,
                tone: _dropTone,
                actionLabel: '关闭',
                onAction: () => setState(() => _dropNotice = null),
              ),
            ),
          if (tools.capabilitiesError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: ToolNotice(
                message: '无法检测 ffmpeg：${tools.capabilitiesError}',
                tone: ToolNoticeTone.error,
                actionLabel: '重试',
                onAction: () => tools.ensureCapabilities(refresh: true),
              ),
            )
          else if (probing)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: LinearProgressIndicator(minHeight: 2),
            )
          else if (caps != null && caps.ffmpegAvailable)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: _FfmpegSourceLine(caps: caps),
            ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                ConvertTab(request: request?.tab == 0 ? request : null),
                RepairTab(request: request?.tab == 1 ? request : null),
                TrimTab(request: request?.tab == 2 ? request : null),
                ExtractTab(request: request?.tab == 3 ? request : null),
                ExportFlow(
                  selectors: const {},
                  allowSourcePicker: true,
                  active: _tab == 4,
                ),
                const JobsTab(),
              ],
            ),
          ),
        ],
      ),
    );

    return DropTarget(
      enable: widget.active,
      onDragEntered: (_) {
        if (widget.active && !_dragging) setState(() => _dragging = true);
      },
      onDragExited: (_) {
        if (_dragging) setState(() => _dragging = false);
      },
      onDragDone: (details) {
        _handleDrop([for (final file in details.files) file.path]);
      },
      child: Stack(
        children: [
          page,
          if (_dragging && widget.active)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface
                        .withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    border: Border.all(color: AppColors.accent, width: 2),
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.file_download_outlined,
                          size: 36,
                          color: AppColors.accent,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '松开以添加文件',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '音频加入当前工具，视频进入「视频转音频」',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.neutral(0.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FfmpegSourceLine extends StatelessWidget {
  const _FfmpegSourceLine({required this.caps});

  final ToolCapabilities caps;

  @override
  Widget build(BuildContext context) {
    final bundled = caps.usesBundledFFmpeg;
    final detail = [
      if (caps.ffmpegVersion.isNotEmpty) caps.ffmpegVersion,
      if (bundled) 'LGPL · 无需安装',
    ].join(' · ');
    return Row(
      children: [
        Icon(
          bundled ? Icons.verified_outlined : Icons.build_circle_outlined,
          size: 15,
          color: bundled ? AppColors.accentAlt : context.neutral(0.45),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            [caps.ffmpegSourceLabel, if (detail.isNotEmpty) detail].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: context.neutral(0.5)),
          ),
        ),
      ],
    );
  }
}
