import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api_client.dart';
import '../../../core/app_state.dart';
import '../../../core/backend.dart';
import '../../../core/permissions.dart';
import '../../../core/update_checker.dart';
import '../../../core/update_service.dart';
import '../../theme.dart';
import '../../widgets/brand_mark.dart';
import '../../widgets/common.dart';
import 'settings_widgets.dart';

const _repoUrl = 'https://github.com/interset-wq/soundisle';
const _issuesUrl = '$_repoUrl/issues';
const _releasesUrl = '$_repoUrl/releases';
const _licenseUrl = '$_repoUrl/blob/main/LICENSE';

/// 关于与更新：版本、更新、通知、诊断与开源信息各自成段，不再堆在一张卡里。
class AboutSection extends StatefulWidget {
  const AboutSection({super.key});

  @override
  State<AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends State<AboutSection> {
  String _appVersion = '';
  String _coreVersion = '';
  NotificationStatus? _notificationStatus;

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final api = context.read<ApiClient>();
    String appVersion = '';
    String coreVersion = '';
    try {
      final info = await PackageInfo.fromPlatform();
      final build = info.buildNumber.isEmpty ? '' : '+${info.buildNumber}';
      appVersion = '${info.version}$build';
    } catch (_) {}
    try {
      final health = await api.health();
      coreVersion = '${health['version'] ?? ''}';
    } catch (_) {}
    final status = await AppPermissions.notificationStatus();
    if (!mounted) return;
    setState(() {
      _appVersion = appVersion;
      _coreVersion = coreVersion;
      _notificationStatus = status;
    });
  }

  String get _versionLabel => _appVersion.isEmpty ? '—' : _appVersion;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _versionCard(context),
        SettingsSectionCard(
          title: '关于',
          subtitle: '版本、更新与通知。',
          children: [
            _UpdateBlock(versionLabel: _versionLabel),
            SettingsSwitchRow(
              title: '启动时检查更新',
              subtitle: '每天最多一次；查不到不会提示，发现新版才亮出更新条',
              value: context.watch<AppState>().autoCheckUpdates,
              onChanged: context.read<AppState>().setAutoCheckUpdates,
            ),
            if (_notificationStatus != null)
              SettingsRow(
                title: '播放通知',
                subtitle: _notificationStatus!.label,
                leading: Icon(
                  _notificationStatus!.enabled
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_off_rounded,
                  size: 17,
                  color: _notificationColor(context),
                ),
                trailing: IconButton(
                  tooltip: '刷新通知状态',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  onPressed: () async {
                    final status = await AppPermissions.notificationStatus();
                    if (!mounted) return;
                    setState(() => _notificationStatus = status);
                  },
                ),
                onTap: AppPermissions.openChannelSettings,
              ),
            if (_notificationStatus != null)
              SettingsRow(
                title: '发送测试通知',
                subtitle: '不播放音乐，只验证权限与渠道是否正常',
                trailing: const SettingsValue(text: '发送'),
                onTap: _sendTestNotification,
              ),
            SettingsRow(
              title: '本地音乐核心',
              subtitle: context.read<ApiClient>().baseUrl,
              trailing: const SettingsValue(text: '复制'),
              onTap: () async {
                await _copy(context, context.read<ApiClient>().baseUrl, '核心地址已复制');
              },
            ),
            SettingsRow(
              title: '数据目录',
              subtitle: BackendService.instance.handle?.dataDir ?? '—',
              trailing: const SettingsValue(text: '复制'),
              onTap: () async {
                final dir = BackendService.instance.handle?.dataDir ?? '';
                if (dir.isEmpty) return;
                await _copy(context, dir, '数据目录已复制');
              },
            ),
          ],
        ),
        const SizedBox(height: 10),
        _starCard(context),
        SettingsSectionCard(
          title: '开源与反馈',
          subtitle: '声屿以 AGPL-3.0 开源，欢迎参与改进',
          children: [
            SettingsRow(
              title: 'GitHub 仓库',
              subtitle: 'interset-wq/soundisle',
              trailing: const SettingsValue(text: '打开'),
              onTap: () => _openUrl(_repoUrl),
            ),
            SettingsRow(
              title: '问题反馈',
              subtitle: '报告 Bug、提出功能建议',
              trailing: const SettingsValue(text: '打开'),
              onTap: () => _openUrl(_issuesUrl),
            ),
            SettingsRow(
              title: '版本发布',
              subtitle: '查看更新日志与历史版本',
              trailing: const SettingsValue(text: 'GitHub'),
              onTap: () => _openUrl(_releasesUrl),
            ),
            SettingsRow(
              title: '开源许可',
              subtitle: 'AGPL-3.0',
              trailing: const SettingsValue(text: '查看'),
              onTap: () => _openUrl(_licenseUrl),
            ),
            SettingsRow(
              title: '第三方许可',
              subtitle: 'Flutter · just_audio · music-lib 等',
              trailing: const SettingsValue(text: '查看'),
              onTap: _showLicenses,
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _versionCard(BuildContext context) {
    final service = UpdateService.instance;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _showAboutSheet(context),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
        decoration: BoxDecoration(
          color: context.subtleFill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.subtleBorder),
        ),
      child: Row(
        children: [
          const BrandMark(size: 40, radius: 10),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '声屿 Soundisle',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(
                  '版本 $_versionLabel · 核心 ${_coreVersion.isEmpty ? '—' : _coreVersion}',
                  style: TextStyle(fontSize: 11, color: context.neutral(0.45)),
                ),
              ],
            ),
          ),
          ListenableBuilder(
            listenable: service,
            builder: (context, _) {
              final busy = service.busy;
              return TextButton(
                onPressed: busy ? null : service.check,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: busy
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('检查更新', style: TextStyle(fontSize: 11.5)),
              );
            },
          ),
        ],
        ),
      ),
    );
  }

  /// 关于弹层：app 简介、开源地址与 Star 入口，点版本卡任意处呼出。
  void _showAboutSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const BrandMark(size: 54, radius: 14),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '声屿 Soundisle',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '版本 ${_appVersion.isEmpty ? '—' : _appVersion} · 核心 ${_coreVersion.isEmpty ? '—' : _coreVersion}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.neutral(0.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(
                '声屿是一款 agent 友好、本地优先的跨平台音乐播放器与聚合平台：'
                'Flutter 负责界面，内嵌 Go 核心提供本地 HTTP/JSON API，桌面端还附带 CLI、MCP 与 agent skill。'
                '搜索、播放与曲库能力都在本地完成，不依赖云端部署。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: context.neutral(0.7),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                '项目以 AGPL-3.0 开源，欢迎提交 Issue 或 Pull Request。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: context.neutral(0.7),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openUrl(_repoUrl),
                      icon: const Icon(Icons.code_rounded, size: 17),
                      label: const Text('仓库'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openUrl(_issuesUrl),
                      icon: const Icon(Icons.bug_report_outlined, size: 17),
                      label: const Text('反馈'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openUrl(_licenseUrl),
                      icon: const Icon(Icons.description_outlined, size: 17),
                      label: const Text('许可'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _openUrl(_repoUrl),
                  icon: const Icon(Icons.star_rounded, size: 19),
                  label: const Text('在 GitHub 点个 Star'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _starCard(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 13, 12, 13),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(
          colors: [
            AppColors.accent.withValues(alpha: dark ? 0.16 : 0.1),
            AppColors.accentAlt.withValues(alpha: dark ? 0.12 : 0.06),
          ],
        ),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Icon(Icons.star_rounded, size: 18, color: AppColors.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '喜欢声屿？',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '在 GitHub 点个 Star，让更多人发现它',
                  style: TextStyle(fontSize: 10.5, color: context.neutral(0.5)),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _openUrl(_repoUrl),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text('去 Star', style: TextStyle(fontSize: 11.5)),
          ),
        ],
      ),
    );
  }

  Future<void> _copy(BuildContext context, String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showAppSnack(context, message);
  }

  Future<void> _sendTestNotification() async {
    final result = await AppPermissions.sendTestNotification();
    if (!mounted) return;
    final message = switch (result) {
      'posted' => '测试通知已发送，请下拉通知栏查看',
      'permission' => '通知权限未开启，请在系统设置中允许「声屿」通知',
      'app_disabled' => '系统已关闭「声屿」通知，请点按「播放通知」去开启',
      'channel_disabled' => '「通知测试」渠道被关闭，请在通知设置中重新允许',
      _ => '无法发送测试通知，请检查系统通知设置',
    };
    showAppSnack(context, message);
    final status = await AppPermissions.notificationStatus();
    if (!mounted) return;
    setState(() => _notificationStatus = status);
  }

  Color _notificationColor(BuildContext context) {
    final status = _notificationStatus;
    if (status == null) return context.neutral(0.4);
    if (!status.enabled) return Colors.redAccent;
    if (!status.channelEnabled || status.channelImportance <= 0) {
      return const Color(0xFFFFB02E);
    }
    return const Color(0xFF54D68C);
  }

  void _showLicenses() {
    showLicensePage(
      context: context,
      applicationName: '声屿 Soundisle',
      applicationVersion: _appVersion,
      applicationLegalese: '© 2026 声屿 Contributors · AGPL-3.0',
      applicationIcon: const Padding(
        padding: EdgeInsets.all(8),
        child: BrandMark(size: 48, radius: 12),
      ),
    );
  }

  Future<void> _openUrl(String url) async {
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) {
      showAppSnack(context, '无法打开链接，请检查是否安装了浏览器');
    }
  }
}

/// 「更新」这一行会在检查、待安装、下载、校验、就绪、失败之间切换。
///
/// 下载状态放在 [UpdateService] 单例里，所以离开这一页、页面重建都不会打断
/// 进度；shell 底部的浮条读的是同一份状态。
class _UpdateBlock extends StatefulWidget {
  const _UpdateBlock({required this.versionLabel});

  final String versionLabel;

  @override
  State<_UpdateBlock> createState() => _UpdateBlockState();
}

class _UpdateBlockState extends State<_UpdateBlock> {
  final UpdateService _service = UpdateService.instance;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onChanged);
    _service.ensureVersionLoaded();
  }

  @override
  void dispose() {
    _service.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    await _service.check();
    if (!mounted) return;
    final notice = _service.notice;
    if (notice != null && notice.isNotEmpty) showAppSnack(context, notice);
  }

  Future<void> _install() async {
    await _service.install();
    if (!mounted) return;
    final notice = _service.notice;
    if (notice != null && notice.isNotEmpty) showAppSnack(context, notice);
  }

  @override
  Widget build(BuildContext context) {
    switch (_service.phase) {
      case UpdatePhase.idle:
      case UpdatePhase.checking:
        return SettingsRow(
          title: '检查更新',
          subtitle: _service.phase == UpdatePhase.checking
              ? '正在获取最新版本…'
              : (_service.notice ?? '当前版本 ${widget.versionLabel}'),
          trailing: _service.phase == UpdatePhase.checking
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const SettingsValue(text: '检查'),
          onTap: _service.phase == UpdatePhase.checking ? null : _check,
        );
      case UpdatePhase.available:
        final release = _service.release;
        return _UpdatePanel(
          icon: Icons.system_update_alt_rounded,
          tone: AppColors.accent,
          title: '发现新版本 ${release?.version ?? ''}',
          subtitle: _releaseMeta(release),
          body: _notes(release?.notes ?? ''),
          actions: [
            _PrimaryAction(label: '立即更新', onTap: _service.download),
            _SecondaryAction(label: '暂不更新', onTap: _service.postpone),
          ],
        );
      case UpdatePhase.downloading:
      case UpdatePhase.verifying:
        final verifying = _service.phase == UpdatePhase.verifying;
        final progress = verifying ? null : _service.progress;
        return _UpdatePanel(
          icon: verifying ? Icons.verified_rounded : Icons.download_rounded,
          tone: AppColors.accent,
          title: verifying
              ? '正在校验更新包'
              : '正在下载 ${_service.release?.version ?? ''}',
          subtitle: verifying
              ? '校验大小与 SHA-256，通过后即可安装'
              : _downloadMeta(),
          body: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: context.neutral(0.08),
              valueColor: AlwaysStoppedAnimation<Color>(AppColors.accent),
            ),
          ),
          actions: [_SecondaryAction(label: '取消', onTap: _service.cancel)],
        );
      case UpdatePhase.ready:
        return _UpdatePanel(
          icon: Icons.check_circle_rounded,
          tone: AppColors.accent,
          title: '更新包已就绪 ${_service.release?.version ?? ''}',
          subtitle: Platform.isAndroid
              ? '已下载并校验完成，点「安装」唤起系统安装器'
              : '已下载并校验完成，点「打开目录」解压覆盖旧版本即可',
          body: const SizedBox.shrink(),
          actions: [
            _PrimaryAction(
              label: Platform.isAndroid ? '安装' : '打开目录',
              onTap: _install,
            ),
            _SecondaryAction(label: '关闭', onTap: _service.dismiss),
          ],
        );
      case UpdatePhase.error:
        final needsPermission = _service.needsInstallPermission;
        return _UpdatePanel(
          icon: Icons.error_outline_rounded,
          tone: const Color(0xFFE0644F),
          title: needsPermission ? '还差一步' : '更新没有完成',
          subtitle: _service.error ?? '请稍后重试',
          body: const SizedBox.shrink(),
          actions: [
            if (needsPermission)
              _PrimaryAction(label: '去系统设置', onTap: _service.openInstallSettings)
            else
              _PrimaryAction(label: '重试', onTap: _service.retry),
            _SecondaryAction(label: '关闭', onTap: _service.dismiss),
          ],
        );
    }
  }

  String _releaseMeta(AppRelease? release) {
    final parts = <String>['当前 ${widget.versionLabel}'];
    final size = release?.assetSize;
    if (size != null && size > 0) parts.add('安装包 ${_megabytes(size)}');
    if (Platform.isAndroid) parts.add('APK');
    return parts.join(' · ');
  }

  String _downloadMeta() {
    final total = _service.total;
    final received = _service.received;
    final parts = <String>[];
    if (total != null && total > 0) {
      final percent = (received / total * 100).clamp(0, 100).round();
      parts.add('$percent%');
      parts.add('${_megabytes(received)} / ${_megabytes(total)}');
    } else {
      parts.add('已下载 ${_megabytes(received)}');
    }
    final line = _service.lineLabel;
    if (line != null) parts.add(line);
    return parts.join(' · ');
  }

  static String _megabytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb < 1) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  /// 更新说明按行拆开，顺便把 Markdown 记号收掉：卡片里没有富文本渲染器，
  /// 露出 `##` 和 `-` 只会显得脏。标题行加粗，列表行前面点一个点。
  Widget _notes(String raw) {
    final lines = <(String, bool)>[];
    for (final source in raw.split('\n')) {
      final line = source.trim();
      if (line.isEmpty) continue;
      final heading = RegExp(r'^#{1,6}\s*').firstMatch(line) != null;
      var text = line
          .replaceFirst(RegExp(r'^#{1,6}\s*'), '')
          .replaceFirst(RegExp(r'^[-*+]\s+'), '')
          .replaceAll('**', '')
          .replaceAll(RegExp(r'`([^`]*)`'), r'$1')
          .trim();
      if (text.isEmpty) continue;
      lines.add((text, heading));
    }
    if (lines.isEmpty) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(maxHeight: 132),
      // 更新日志常常比卡片能放下的行数长，底部渐隐比半行字被硬切干净得多。
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white, Colors.white, Colors.transparent],
          stops: [0, 0.86, 1],
        ).createShader(rect),
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (text, heading) in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.5,
                      fontWeight: heading ? FontWeight.w700 : FontWeight.w400,
                      color: context.neutral(heading ? 0.72 : 0.5),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 更新状态卡片：图标 + 标题 + 说明 + 自定义主体（进度条 / 更新日志）+ 操作。
class _UpdatePanel extends StatelessWidget {
  const _UpdatePanel({
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.body,
    required this.actions,
  });

  final IconData icon;
  final Color tone;
  final String title;
  final String subtitle;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.13),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 17, color: tone),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.4,
                        color: context.neutral(0.45),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          body,
          const SizedBox(height: 11),
          Row(
            children: [
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                actions[i],
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _PrimaryAction extends StatelessWidget {
  const _PrimaryAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        minimumSize: const Size(0, 32),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}

class _SecondaryAction extends StatelessWidget {
  const _SecondaryAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(0, 32),
        foregroundColor: context.neutral(0.6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
      ),
      child: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}