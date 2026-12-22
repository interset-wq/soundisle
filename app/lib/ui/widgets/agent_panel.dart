import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/backend.dart';
import '../theme.dart';
import 'common.dart';
import '../pages/settings/settings_widgets.dart';

/// Agent 接入面板。桌面端唯一的入口是侧栏底部的 Agent 按钮，所以它是对话框
/// 而不是设置里的一页；「复制给 agent 的提示词」仍然放在最上面，那是这里唯一
/// 的主动作。
class AgentPanel extends StatelessWidget {
  const AgentPanel({super.key, this.onClose});

  final VoidCallback? onClose;

  /// Opens the panel as a centred dialog. Desktop only: the deck button is the
  /// single entry point, and the deck does not exist on narrow layouts.
  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (dialogContext) => Dialog(
        backgroundColor: Theme.of(dialogContext).colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        insetPadding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 700),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 2),
            child: AgentPanel(
              onClose: () => Navigator.of(dialogContext).pop(),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cli = BackendService.instance.cliBinaryPath;
    final mcp = const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'soundisle': {
          'command': cli,
          'args': ['mcp'],
        },
      },
    });
    final cliQuoted = cli.contains(' ') ? '"$cli"' : cli;
    final skill = '$cliQuoted skill install --agent opencode';
    final prompt = '请帮我接入「声屿 Soundisle」音乐播放器。\n\n'
        '1) 把下面的 MCP server 配置写进你的 MCP 配置文件：\n'
        '$mcp\n\n'
        '2) 安装声屿的 agent skill（支持 opencode / claude，其他 agent 可跳过）：\n'
        '$skill\n\n'
        '3) 完成后试一句：用声屿搜索《晴天》并下载第一首。\n\n'
        'CLI 路径：$cli';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsPaneHeader(
          title: 'Agent 接入',
          subtitle: '声屿自带 MCP server（find / play / download 等九个任务工具，支持批量与资源）、'
              '命令行与 agent skill，agent 可以直接搜索、下载、管理播放队列和歌单。',
          action: onClose == null
              ? null
              : IconButton(
                  tooltip: '关闭',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: onClose,
                ),
        ),
        const SizedBox(height: 18),
        _AgentHero(prompt: prompt),
        SettingsSectionCard(
          title: '当前状态',
          subtitle: '全部来自本机安装目录，不需要联网',
          children: [
            SettingsRow(
              title: 'MCP server',
              subtitle: '命令：$cli',
              leading: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: const Color(0xFF54D68C).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(Icons.check_rounded, size: 15, color: Color(0xFF54D68C)),
              ),
              trailing: const SettingsValue(text: '已就绪'),
            ),
            SettingsRow(
              title: '命令行',
              subtitle: '$cliQuoted --help',
              trailing: IconButton(
                tooltip: '复制路径',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy_rounded, size: 16),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: cli));
                  if (context.mounted) showAppSnack(context, '已复制 CLI 路径');
                },
              ),
            ),
            const SettingsRow(
              title: 'Agent skill',
              subtitle: 'opencode、claude，也可用 --dir 指定任意 skills 目录',
              trailing: SettingsValue(text: '可选'),
            ),
          ],
        ),
        SettingsSectionCard(
          title: '手动配置',
          subtitle: '不想用提示词时，把下面三段分别贴到对应位置',
          children: [
            _BlockRow(
              title: 'MCP 配置（Claude / opencode 等）',
              text: mcp,
            ),
            _BlockRow(
              title: '命令行',
              text: '$cliQuoted --help\n'
                  '$cliQuoted search "晴天" && $cliQuoted download "晴天" --wait',
            ),
            _BlockRow(
              title: 'Agent skill（让 agent 学会用法）',
              text: skill,
            ),
          ],
        ),
        const SettingsNote(
          '路径、命令都取自当前安装目录；换机器或改安装位置后，提示词里的路径会跟着变。'
          'MCP 支持 soundisle://skill 等资源、批量参数、dry-run/确认规则和结构化错误；'
          '删除歌单、取消任务、清理重复文件等操作需要先向你确认。',
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}

class _AgentHero extends StatelessWidget {
  const _AgentHero({required this.prompt});

  final String prompt;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: AppColors.accent.withValues(alpha: dark ? 0.08 : 0.06),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.smart_toy_rounded, size: 16, color: AppColors.accent),
              const SizedBox(width: 7),
              Text(
                '让你的 agent 自己装好',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: dark ? null : AppColors.lightAccent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '复制这段提示词发给 agent，它会写入 MCP 配置、安装 skill，然后就能用声屿搜索和下载。',
            style: TextStyle(fontSize: 11.5, height: 1.5, color: context.neutral(0.55)),
          ),
          const SizedBox(height: 11),
          Row(
            children: [
              FilledButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: prompt));
                  if (context.mounted) showAppSnack(context, '接入提示词已复制');
                },
                icon: const Icon(Icons.copy_rounded, size: 15),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.accent,
                  foregroundColor: AppColors.onAccent,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                ),
                label: const Text('复制接入提示词', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 10),
              Text(
                '含 MCP 配置与 skill 安装命令',
                style: TextStyle(fontSize: 10.5, color: context.neutral(0.4)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BlockRow extends StatelessWidget {
  const _BlockRow({required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: context.neutral(0.62)),
          ),
          const SizedBox(height: 7),
          SettingsCodeBlock(text: text),
        ],
      ),
    );
  }
}