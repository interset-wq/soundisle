import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api_client.dart';
import '../../../core/backend.dart';
import '../../../core/permissions.dart';
import '../../../core/update_checker.dart';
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
  bool _checking = false;
  NotificationStatus? _notificationStatus;
  final UpdateChecker _updates = UpdateChecker();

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
        const SettingsPaneHeader(
          title: '关于与更新',
          subtitle: '版本、更新、通知与诊断信息。',
        ),
        const SizedBox(height: 18),
        _versionCard(context),
        SettingsSectionCard(
          title: '更新',
          subtitle: '只在你点击时检查，应用不会后台轮询 GitHub',
          children: [
            SettingsRow(
              title: '检查更新',
              subtitle: _checking ? '正在从 GitHub 获取最新版本…' : '当前版本 $_versionLabel',
              trailing: _checking
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const SettingsValue(text: '检查'),
              onTap: _checking ? null : _checkForUpdate,
            ),
            SettingsRow(
              title: '版本发布',
              subtitle: '查看更新日志与历史版本',
              trailing: const SettingsValue(text: 'GitHub'),
              onTap: () => _openUrl(_releasesUrl),
            ),
          ],
        ),
        if (_notificationStatus != null)
          SettingsSectionCard(
            title: '通知',
            subtitle: '播放控制通知与权限状态',
            children: [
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
              SettingsRow(
                title: '发送测试通知',
                subtitle: '不播放音乐，只验证权限与渠道是否正常',
                trailing: const SettingsValue(text: '发送'),
                onTap: _sendTestNotification,
              ),
            ],
          ),
        SettingsSectionCard(
          title: '诊断',
          subtitle: '反馈问题时用得上',
          children: [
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
            SettingsRow(
              title: '第三方许可',
              subtitle: 'Flutter · just_audio · music-lib 等',
              trailing: const SettingsValue(text: '查看'),
              onTap: _showLicenses,
            ),
          ],
        ),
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
              title: '开源许可',
              subtitle: 'AGPL-3.0',
              trailing: const SettingsValue(text: '查看'),
              onTap: () => _openUrl(_licenseUrl),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _starCard(context),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _versionCard(BuildContext context) {
    return Container(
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
          TextButton(
            onPressed: _checking ? null : _checkForUpdate,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text('检查更新', style: TextStyle(fontSize: 11.5)),
          ),
        ],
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
          const Icon(Icons.star_rounded, size: 18, color: AppColors.accent),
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

  /// Checks GitHub on demand only; [UpdateChecker] caches the answer for a few
  /// minutes so repeat taps stay inside the unauthenticated API quota.
  Future<void> _checkForUpdate() async {
    setState(() => _checking = true);
    try {
      final release = await _updates.latest();
      if (!mounted) return;
      if (release == null) {
        showAppSnack(context, '暂时没有可用的正式版本');
        return;
      }
      final current = normalizeVersion(_appVersion);
      if (current.isEmpty) {
        showAppSnack(context, '无法读取当前版本，请稍后重试');
        return;
      }
      if (isNewerVersion(current, release.version)) {
        await _showUpdateDialog(release);
      } else {
        showAppSnack(context, '已是最新版本（$current）');
      }
    } catch (_) {
      if (!mounted) return;
      showAppSnack(context, '检查更新失败，请检查网络后重试');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _showUpdateDialog(AppRelease release) async {
    final notes = release.notes.trim();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('发现新版本 ${release.version}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '当前版本 ${normalizeVersion(_appVersion)}，可更新到 ${release.version}。',
              style: const TextStyle(fontSize: 13, height: 1.5),
            ),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                  child: Text(
                    notes,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.55,
                      color: context.neutral(0.65),
                    ),
                  ),
                ),
              ),
            ],
            if (release.platformDownloadHint.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                release.platformDownloadHint,
                style: TextStyle(fontSize: 11.5, height: 1.5, color: context.neutral(0.5)),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('稍后'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _openUrl(release.pageUrl);
            },
            child: const Text('发布页'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _openUrl(release.platformDownloadUrl ?? release.pageUrl);
            },
            child: Text(
              release.platformDownloadUrl == null ? '去下载' : release.platformDownloadLabel,
            ),
          ),
        ],
      ),
    );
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