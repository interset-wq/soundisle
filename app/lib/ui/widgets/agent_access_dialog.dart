import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/backend.dart';
import 'common.dart';

/// Explains the three agent integrations the desktop app ships with and gives
/// copy-ready snippets. The app is otherwise invisible to an agent that only
/// scans installed programs, so the sidebar links here.
Future<void> showAgentAccessDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const _AgentAccessDialog(),
  );
}

class _AgentAccessDialog extends StatelessWidget {
  const _AgentAccessDialog();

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

    return AlertDialog(
      title: const Text('AI agent 接入'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '声屿自带 MCP server、命令行与 agent skill，agent 可以直接搜索、'
                '下载、管理播放队列和歌单。',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 18),
              const _Label('1. MCP 配置（Claude / opencode 等）'),
              _CopyBlock(text: mcp),
              const SizedBox(height: 16),
              const _Label('2. 命令行'),
              Text(
                '$cliQuoted --help\n'
                '$cliQuoted search "晴天" && $cliQuoted download "晴天" --wait',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              ),
              const SizedBox(height: 16),
              const _Label('3. Agent skill（可选，让 agent 学会用法）'),
              _CopyBlock(text: skill),
              const SizedBox(height: 8),
              Text(
                '支持的 agent：opencode、claude，也可用 --dir 指定任意 skills 目录。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge,
      ),
    );
  }
}

/// Monospace block with a copy button, used for the MCP JSON and the skill
/// install command. Copying is the whole point: agents read these files.
class _CopyBlock extends StatelessWidget {
  const _CopyBlock({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SelectableText(
              text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
            ),
          ),
          IconButton(
            tooltip: '复制',
            icon: const Icon(Icons.copy_rounded, size: 18),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) showAppSnack(context, '已复制');
            },
          ),
        ],
      ),
    );
  }
}
