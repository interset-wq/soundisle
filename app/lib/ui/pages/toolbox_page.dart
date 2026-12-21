import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/tools_service.dart';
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
  static const _labels = ['格式转换', '编码修复', '剪辑', '视频转音频', '任务'];

  int _tab = 0;
  bool _opened = false;
  int _seenRequest = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _open();
  }

  @override
  void didUpdateWidget(covariant ToolboxPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _open();
  }

  void _open() {
    _opened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<ToolsService>().ensureCapabilities());
    });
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

    return PageScaffold(
      title: '工具',
      subtitle: '在本机转换、修复与剪辑音频。任务在后台排队，离开页面也会继续。',
      toolbar: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (var i = 0; i < _labels.length; i++)
            PagePill(
              label: _labels[i],
              selected: _tab == i,
              count: i == 4 && tools.activeJobs.isNotEmpty
                  ? tools.activeJobs.length
                  : null,
              onTap: () => setState(() => _tab = i),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
            ),
          Expanded(
            child: IndexedStack(
              index: _tab,
              children: [
                ConvertTab(request: request?.tab == 0 ? request : null),
                RepairTab(request: request?.tab == 1 ? request : null),
                TrimTab(request: request?.tab == 2 ? request : null),
                const ExtractTab(),
                const JobsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
