import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/update_service.dart';
import '../theme.dart';

/// 更新浮条：查完有新版本、下载、校验、就绪、失败都在这里说一声。
///
/// 位置由 shell 决定（桌面在传输条上方、手机在 mini player 上方），它只负责
/// 自己这一条，不遮挡任何控件——用户明确要求过 mini player 永远不能被盖住。
class UpdatePill extends StatelessWidget {
  const UpdatePill({super.key});

  @override
  Widget build(BuildContext context) {
    final service = UpdateService.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        if (!service.showsPill) return const SizedBox.shrink();
        return LayoutBuilder(
          builder: (context, constraints) {
            final body = _PillBody(service: service);
            // 宽窗口上贴右更像一条通知，也让底部传输条保持完整；手机上必须
            // 整宽，否则两边的留白比按钮还宽。
            if (constraints.maxWidth < 900) return body;
            return Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 470),
                child: body,
              ),
            );
          },
        );
      },
    );
  }
}

class _PillBody extends StatelessWidget {
  const _PillBody({required this.service});

  final UpdateService service;

  @override
  Widget build(BuildContext context) {
    final label = service.release?.version ?? '';
    final (title, subtitle) = _texts(label);
    final tone = service.phase == UpdatePhase.error;
    final accent = tone ? const Color(0xFFE0644F) : AppColors.accent;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 9, 6, 9),
        decoration: context.shellPanelDecoration().copyWith(
          border: Border.all(
            color: tone ? accent.withValues(alpha: 0.35) : context.subtleBorder,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                tone
                    ? Icons.error_outline_rounded
                    : Icons.system_update_alt_rounded,
                size: 17,
                color: accent,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  if (service.phase == UpdatePhase.downloading)
                    _Progress(service: service, accent: accent)
                  else if (service.phase == UpdatePhase.verifying)
                    _Progress(service: service, accent: accent)
                  else
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.neutral(0.55),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ..._actions(context),
          ],
        ),
      ),
    );
  }

  /// 标题与副标题按阶段变化，文案尽量短——浮条只占一行高度。
  (String, String) _texts(String version) {
    switch (service.phase) {
      case UpdatePhase.available:
        return ('发现新版本 $version', '当前版本 ${service.currentVersionName}');
      case UpdatePhase.downloading:
        final total = service.total;
        final line = service.lineLabel;
        final size = total == null || total <= 0
            ? '已下载 ${_mb(service.received)}'
            : '${_mb(service.received)} / ${_mb(total)}';
        return ('正在下载 $version', line == null ? size : '$size · $line');
      case UpdatePhase.verifying:
        return ('正在校验更新包', '校验完成后即可安装');
      case UpdatePhase.ready:
        return (
          '更新包已就绪 $version',
          Platform.isAndroid
              ? '点「安装」唤起系统安装器'
              : Platform.isMacOS
              ? '点「打开目录」后将 DMG 中的 Soundisle 拖入「应用程序」'
              : '点「打开目录」解压覆盖旧版本',
        );
      case UpdatePhase.error:
        return ('更新没有完成', service.error ?? '请稍后重试');
      case UpdatePhase.idle:
      case UpdatePhase.checking:
        return ('更新', '');
    }
  }

  List<Widget> _actions(BuildContext context) {
    switch (service.phase) {
      case UpdatePhase.available:
        return [
          _TextAction(label: '立即更新', onTap: service.download),
          _CloseAction(onTap: service.postpone),
        ];
      case UpdatePhase.downloading:
      case UpdatePhase.verifying:
        return [_TextAction(label: '取消', onTap: service.cancel)];
      case UpdatePhase.ready:
        return [
          _TextAction(
            label: Platform.isAndroid ? '安装' : '打开目录',
            onTap: service.install,
          ),
          _CloseAction(onTap: service.dismiss),
        ];
      case UpdatePhase.error:
        return [
          if (service.needsInstallPermission)
            _TextAction(label: '去设置', onTap: service.openInstallSettings)
          else
            _TextAction(label: '重试', onTap: service.retry),
          _CloseAction(onTap: service.dismiss),
        ];
      case UpdatePhase.idle:
      case UpdatePhase.checking:
        return const [];
    }
  }

  static String _mb(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kb = bytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
    return '${(kb / 1024).toStringAsFixed(1)} MB';
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.service, required this.accent});

  final UpdateService service;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final value = service.phase == UpdatePhase.verifying
        ? null
        : service.progress;
    final percent = value == null ? '' : '${(value * 100).round()}%';
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: value,
              minHeight: 3,
              backgroundColor: context.neutral(0.08),
              valueColor: AlwaysStoppedAnimation(accent),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          service.phase == UpdatePhase.verifying ? '校验中' : percent,
          style: TextStyle(
            fontSize: 10.5,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: context.neutral(0.55),
          ),
        ),
      ],
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label, style: const TextStyle(fontSize: 11.5)),
    );
  }
}

class _CloseAction extends StatelessWidget {
  const _CloseAction({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: '关闭',
      visualDensity: VisualDensity.compact,
      iconSize: 16,
      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
      padding: EdgeInsets.zero,
      icon: Icon(Icons.close_rounded, color: context.neutral(0.45)),
    );
  }
}
