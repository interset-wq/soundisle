import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_state.dart';
import '../../../core/backup_io.dart';
import '../../../core/backup_models.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'settings_widgets.dart';

typedef BackupSaveFile = Future<String?> Function(String json, String fileName);
typedef BackupPickText = Future<String?> Function();

/// Settings card that exports and merge-restores playlists, favorites,
/// portable settings and listening history. Network and file IO are injected
/// so widget tests can drive the whole flow without platform plugins.
class BackupCard extends StatefulWidget {
  const BackupCard({
    super.key,
    this.saveFile = saveBackupFile,
    this.pickText = pickBackupText,
    this.now = _defaultNow,
  });

  final BackupSaveFile saveFile;
  final BackupPickText pickText;
  final DateTime Function() now;

  static DateTime _defaultNow() => DateTime.now();

  @override
  State<BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends State<BackupCard> {
  String? _busy;

  String _error(Object error) {
    if (error is ApiException) return error.message;
    return '$error';
  }

  Future<void> _export() async {
    if (_busy != null) return;
    final app = context.read<AppState>();
    setState(() => _busy = 'export');
    try {
      final bundle = await app.api.exportBackup();
      final json = const JsonEncoder.withIndent('  ').convert(bundle);
      final location = await widget.saveFile(
        json,
        backupFileName(widget.now()),
      );
      if (!mounted) return;
      if (location != null) {
        showAppSnack(context, '备份已导出到 $location');
      }
    } catch (error) {
      if (mounted) showAppSnack(context, '导出备份失败：${_error(error)}');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _import() async {
    if (_busy != null) return;
    final app = context.read<AppState>();
    String? raw;
    try {
      raw = await widget.pickText();
    } catch (error) {
      if (mounted) showAppSnack(context, '读取备份文件失败：${_error(error)}');
      return;
    }
    if (!mounted || raw == null) return;

    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      showAppSnack(context, '备份文件不是有效的 JSON');
      return;
    }
    if (decoded is! Map) {
      showAppSnack(context, '备份文件格式不正确：顶层必须是 JSON 对象');
      return;
    }
    final bundle = decoded.cast<String, dynamic>();
    if (bundle['format'] != 'soundisle-backup') {
      showAppSnack(context, '这不是声屿的备份文件（缺少 soundisle-backup 标识）');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('从备份恢复'),
        content: const Text(
          '将把备份中的歌单、收藏、设置和听歌记录合并到本机，不会删除本机已有内容。'
          '重复导入同一份备份也不会产生重复数据。\n\n是否继续？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = 'import');
    BackupImportSummary? summary;
    try {
      summary = await app.api.importBackup(bundle);
      await app.refreshAfterRestore();
    } catch (error) {
      if (mounted) showAppSnack(context, '恢复备份失败：${_error(error)}');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (!mounted || summary == null) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('备份已恢复'),
        content: Text(summary!.message),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('好'),
          ),
        ],
      ),
    );
  }

  Widget _trailing(String key) {
    if (_busy == key) {
      return const Padding(
        padding: EdgeInsets.all(4),
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return Icon(
      Icons.chevron_right_rounded,
      size: 18,
      color: context.neutral(0.34),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _busy != null;
    return SettingsSectionCard(
      icon: Icons.backup_outlined,
      title: '数据与备份',
      subtitle: '歌单、收藏、设置和听歌记录只保存在本机；换设备或重装前建议先导出一份备份',
      children: [
        SettingsRow(
          title: '导出备份',
          subtitle: '包含歌单/收藏、设置与听歌记录；不含登录 Cookie 和本机目录',
          leading: const SettingsGlyph(icon: Icons.upload_file_rounded),
          trailing: _trailing('export'),
          onTap: busy ? null : _export,
        ),
        SettingsRow(
          title: '从备份恢复',
          subtitle: '选择备份文件合并恢复，不会删除本机已有歌单和记录',
          leading: const SettingsGlyph(
            icon: Icons.settings_backup_restore_rounded,
          ),
          trailing: _trailing('import'),
          onTap: busy ? null : _import,
        ),
      ],
    );
  }
}
