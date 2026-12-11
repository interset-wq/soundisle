import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../core/app_state.dart';
import '../../core/backend.dart';
import '../../core/models.dart';
import '../../core/permissions.dart';
import '../../core/platform_actions.dart';
import '../../core/update_checker.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/brand_mark.dart';
import '../widgets/common.dart';
import '../widgets/desktop_shortcuts.dart';
import 'login_page.dart';

const _repoUrl = 'https://github.com/interset-wq/soundisle';
const _issuesUrl = '$_repoUrl/issues';
const _releasesUrl = '$_repoUrl/releases';
const _licenseUrl = '$_repoUrl/blob/main/LICENSE';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Map<String, String> _cookies = {};
  bool _loadingCookies = true;
  String _appVersion = '';
  String _coreVersion = '';
  bool _checkingUpdate = false;
  final UpdateChecker _updates = UpdateChecker();
  NotificationStatus? _notificationStatus;

  @override
  void initState() {
    super.initState();
    _loadCookies();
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

  Future<void> _refreshNotificationStatus() async {
    final status = await AppPermissions.notificationStatus();
    if (!mounted) return;
    setState(() => _notificationStatus = status);
  }

  /// Posts a normal notification so the user can verify the permission and
  /// channel without starting playback.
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
    await _refreshNotificationStatus();
  }

  Future<void> _loadCookies() async {
    final api = context.read<ApiClient>();
    try {
      final cookies = await api.cookies();
      if (!mounted) return;
      setState(() {
        _cookies = cookies;
        _loadingCookies = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingCookies = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final themeMode = switch (app.settings.themeMode) {
      'light' => 'light',
      'dark' => 'dark',
      _ => 'system',
    };
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ContentFrame(
        maxWidth: kSettingsMaxWidth,
        child: ListView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 140),
          children: [
            _sectionTitle('默认搜索源', '搜索时会同时查询勾选的平台'),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final source in app.sources.where((e) => e.search))
                        FilterChip(
                          label: Text(source.name),
                          selected: app.defaultSources.contains(source.id),
                          showCheckmark: false,
                          labelStyle: TextStyle(
                            fontSize: 12,
                            fontWeight: app.defaultSources.contains(source.id) ? FontWeight.w700 : FontWeight.w500,
                          ),
                          selectedColor: AppColors.accent.withValues(alpha: 0.24),
                          backgroundColor: context.neutral(0.045),
                          side: BorderSide.none,
                          onSelected: (selected) async {
                            final next = List<String>.from(app.defaultSources);
                            if (selected) {
                              if (!next.contains(source.id)) next.add(source.id);
                            } else {
                              if (next.length <= 1) {
                                showAppSnack(context, '至少保留一个搜索源');
                                return;
                              }
                              next.remove(source.id);
                            }
                            await app.setDefaultSources(next);
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          final all = app.sources.where((e) => e.search).map((e) => e.id).toList();
                          app.setDefaultSources(all);
                        },
                        child: const Text('全选', style: TextStyle(fontSize: 11.5)),
                      ),
                      TextButton(
                        onPressed: () => app.setDefaultSources(const ['netease', 'qq', 'kugou', 'kuwo', 'migu']),
                        child: const Text('恢复默认', style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            _sectionTitle('账号与登录', '扫码或填写 Cookie 后可播放会员歌曲、查看我的歌单'),
            SectionCard(
              padding: EdgeInsets.zero,
              child: _loadingCookies
                  ? const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
                  : Column(
                      children: [
                        for (final source in app.sources)
                          if (source.qrLogin || source.note.isNotEmpty || app.defaultSources.contains(source.id))
                            _accountTile(context, app, source),
                        if (app.sources.isEmpty)
                          const ListTile(title: Text('暂无音乐源')),
                      ],
                    ),
            ),
            _sectionTitle('下载', '修改下载目录、本地音乐扫描范围与文件命名规则'),
            SectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.folder_rounded),
                    title: const Text('下载目录'),
                    subtitle: Text(app.settings.downloadDir, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (canOpenDirectories)
                          IconButton(
                            tooltip: '在文件管理器中打开',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => openInFileManager(
                              context,
                              app.settings.downloadDir,
                            ),
                            icon: const Icon(
                              Icons.folder_open_rounded,
                              size: 20,
                            ),
                          ),
                        const Icon(Icons.chevron_right_rounded, size: 20),
                      ],
                    ),
                    onTap: () async {
                      final value = await _chooseDownloadDir(context, app);
                      if (value == null || value.trim().isEmpty) return;
                      await _updateSettings(app, downloadDir: value.trim());
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.drive_file_rename_outline_rounded),
                    title: const Text('文件命名'),
                    subtitle: Text(app.settings.filenameTemplate),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                    onTap: () async {
                      final value = await _askText(
                        context,
                        '文件命名模板',
                        app.settings.filenameTemplate,
                        hint: '例如 {artist} - {name}',
                        description: '可用变量：{artist} 歌手、{name} 歌名、{album} 专辑、{source} 平台',
                      );
                      if (value == null || value.trim().isEmpty) return;
                      await app.setFilenameTemplate(value.trim());
                      if (context.mounted) showAppSnack(context, '已保存');
                    },
                  ),
                  SwitchListTile.adaptive(
                    secondary: const Icon(Icons.lyrics_rounded),
                    title: const Text('保存歌词与封面'),
                    subtitle: const Text('存放在应用缓存中，音乐目录保持只有音频'),
                    value: app.settings.embedLyrics,
                    onChanged: (value) async {
                      await app.setSaveLyrics(value);
                      if (context.mounted) showAppSnack(context, '已保存');
                    },
                  ),
                  SwitchListTile.adaptive(
                    secondary: const Icon(Icons.ios_share_rounded),
                    title: const Text('同时导出到音乐目录'),
                    subtitle: const Text('为其他播放器保留 .lrc 与 .cover 文件'),
                    value: app.settings.exportAssetsToSongFolder,
                    onChanged: app.settings.embedLyrics
                        ? (value) async {
                            await app.setExportAssetsToSongFolder(value);
                            if (context.mounted) showAppSnack(context, '已保存');
                          }
                        : null,
                  ),
                ],
              ),
            ),
            if (Platform.isWindows || Platform.isLinux) ...[
              _sectionTitle('播放', '响度归一化让切歌前后的音量保持一致'),
              SectionCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                      child: SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<String>(
                          expandedInsets: EdgeInsets.zero,
                          segments: const [
                            ButtonSegment(value: 'off', label: Text('关闭')),
                            ButtonSegment(value: 'track', label: Text('按曲目')),
                            ButtonSegment(value: 'album', label: Text('按专辑')),
                          ],
                          selected: {app.settings.loudnessMode},
                          showSelectedIcon: false,
                          onSelectionChanged: (values) async {
                            await app.setLoudnessMode(values.first);
                            if (context.mounted) {
                              showAppSnack(context, '响度模式已更新');
                            }
                          },
                        ),
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.graphic_eq_rounded),
                      title: const Text('目标响度'),
                      subtitle: Text(
                        '${app.settings.loudnessTarget.toStringAsFixed(0)} LUFS'
                        ' · 关闭模式不处理',
                      ),
                      trailing: SizedBox(
                        width: 170,
                        child: Slider(
                          min: -18,
                          max: -12,
                          divisions: 6,
                          value: app.settings.loudnessTarget.clamp(-18, -12),
                          onChanged: app.settings.loudnessMode == 'off'
                              ? null
                              : (value) => app.setLoudnessTarget(value),
                        ),
                      ),
                    ),
                    const ListTile(
                      leading: Icon(Icons.hearing_rounded),
                      title: Text('只影响播放，不改文件'),
                      subtitle: Text('本地文件实时补偿音量；在线歌曲与暂不支持的编码保持原样'),
                    ),
                  ],
                ),
              ),
            ],
            _sectionTitle('外观', '选择跟随系统、浅色或深色界面'),
            SectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<String>(
                        expandedInsets: EdgeInsets.zero,
                        segments: const [
                          ButtonSegment(
                            value: 'system',
                            icon: Icon(Icons.brightness_auto_rounded, size: 16),
                            label: Text('跟随系统'),
                          ),
                          ButtonSegment(
                            value: 'light',
                            icon: Icon(Icons.light_mode_rounded, size: 16),
                            label: Text('浅色'),
                          ),
                          ButtonSegment(
                            value: 'dark',
                            icon: Icon(Icons.dark_mode_rounded, size: 16),
                            label: Text('深色'),
                          ),
                        ],
                        selected: {themeMode},
                        showSelectedIcon: false,
                        onSelectionChanged: (values) async {
                          await app.setThemeMode(values.first);
                          if (context.mounted) showAppSnack(context, '外观已更新');
                        },
                      ),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.open_in_full_rounded),
                    title: const Text('点歌后进入播放页'),
                    subtitle: const Text('关闭后点歌只开始播放，停留当前列表'),
                    trailing: Switch(
                      value: app.tapSongOpensPlayer,
                      onChanged: (value) => app.setTapSongOpensPlayer(value),
                    ),
                  ),
                ],
              ),
            ),
            if (MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop) ...[
              _sectionTitle('桌面', '键盘操作与快捷方式'),
              SectionCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.keyboard_alt_outlined),
                  title: const Text('键盘快捷键'),
                  subtitle: const Text('任意页面按 ? 或 F1 查看，F11 全屏'),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => showDesktopShortcutHelp(context),
                ),
              ),
            ],
            _sectionTitle('关于', null),
            SectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const BrandMark(size: 26, radius: 8),
                    title: const Text('声屿'),
                    subtitle: Text(
                      '版本 ${_appVersion.isEmpty ? '—' : _appVersion} · 核心 ${_coreVersion.isEmpty ? '—' : _coreVersion}',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                    onTap: () => _showAboutSheet(context),
                  ),
                  ListTile(
                    leading: const Icon(Icons.system_update_alt_rounded),
                    title: const Text('检查更新'),
                    subtitle: Text(
                      _checkingUpdate ? '正在从 GitHub 检查…' : '手动检查是否有新的正式版本',
                    ),
                    trailing: _checkingUpdate
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.chevron_right_rounded, size: 20),
                    onTap: _checkingUpdate ? null : _checkForUpdate,
                  ),
                  if (_notificationStatus != null)
                    ListTile(
                      leading: Icon(
                        _notificationStatus!.enabled
                            ? Icons.notifications_active_rounded
                            : Icons.notifications_off_rounded,
                        color: _notificationColor(context),
                      ),
                      title: const Text('播放通知'),
                      subtitle: Text(_notificationStatus!.label),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '刷新通知状态',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.refresh_rounded, size: 20),
                            onPressed: _refreshNotificationStatus,
                          ),
                          const Icon(Icons.chevron_right_rounded, size: 20),
                        ],
                      ),
                      onTap: AppPermissions.openChannelSettings,
                    ),
                  if (_notificationStatus != null)
                    ListTile(
                      leading: const Icon(Icons.notification_add_rounded),
                      title: const Text('发送测试通知'),
                      subtitle: const Text('不播放音乐，只验证通知权限与渠道是否正常'),
                      trailing: const Icon(Icons.send_rounded, size: 18),
                      onTap: _sendTestNotification,
                    ),
                  ListTile(
                    leading: const Icon(Icons.dns_rounded),
                    title: const Text('本地音乐核心'),
                    subtitle: Text(context.read<ApiClient>().baseUrl),
                  ),
                  ListTile(
                    leading: const Icon(Icons.storage_rounded),
                    title: const Text('数据目录'),
                    subtitle: Text(BackendService.instance.handle?.dataDir ?? '-'),
                  ),
                ],
              ),
            ),
            _sectionTitle('开源与反馈', '声屿以 AGPL-3.0 开源，欢迎参与改进'),
            _starCard(context),
            const SizedBox(height: 10),
            SectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.code_rounded),
                    title: const Text('GitHub 仓库'),
                    subtitle: const Text('interset-wq/soundisle'),
                    trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                    onTap: () => _openUrl(_repoUrl),
                  ),
                  ListTile(
                    leading: const Icon(Icons.bug_report_outlined),
                    title: const Text('问题反馈'),
                    subtitle: const Text('报告 Bug、提出功能建议'),
                    trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                    onTap: () => _openUrl(_issuesUrl),
                  ),
                  ListTile(
                    leading: const Icon(Icons.new_releases_outlined),
                    title: const Text('版本发布'),
                    subtitle: const Text('查看更新日志与历史版本'),
                    trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                    onTap: () => _openUrl(_releasesUrl),
                  ),
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: const Text('开源许可'),
                    subtitle: const Text('AGPL-3.0 · 查看许可证全文'),
                    trailing: const Icon(Icons.open_in_new_rounded, size: 18),
                    onTap: () => _openUrl(_licenseUrl),
                  ),
                  ListTile(
                    leading: const Icon(Icons.library_books_outlined),
                    title: const Text('第三方许可'),
                    subtitle: const Text('Flutter · just_audio · music-lib 等'),
                    trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                    onTap: _showLicenses,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Checks GitHub for the newest stable release.
  ///
  /// This is deliberately manual: the app never polls GitHub on its own, and
  /// [UpdateChecker] caches the answer for a few minutes so repeat taps stay
  /// inside the unauthenticated API quota.
  Future<void> _checkForUpdate() async {
    setState(() => _checkingUpdate = true);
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
      if (mounted) setState(() => _checkingUpdate = false);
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
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.5,
                  color: context.neutral(0.5),
                ),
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
              release.platformDownloadUrl == null
                  ? '去下载'
                  : release.platformDownloadLabel,
            ),
          ),
        ],
      ),
    );
  }

  /// Opens links in the browser; the app stays usable when none is installed.
  Future<void> _openUrl(String url) async {
    var ok = false;
    try {
      ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
    if (!ok && mounted) {
      showAppSnack(context, '无法打开链接，请检查是否安装了浏览器');
    }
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

  /// A small nudge to star the repository, kept above the link list so it is
  /// visible without hunting through the About section.
  Widget _starCard(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: LinearGradient(
          colors: [
            AppColors.accent.withValues(alpha: dark ? 0.24 : 0.13),
            AppColors.accentAlt.withValues(alpha: dark ? 0.18 : 0.09),
          ],
        ),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.22)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: dark ? 0.26 : 0.16),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.star_rounded,
              size: 22,
              color: AppColors.accent,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '喜欢声屿？',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  '在 GitHub 点个 Star，让更多人发现它',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.35,
                    color: context.neutral(0.55),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () => _openUrl(_repoUrl),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 14),
            ),
            child: const Text('去 Star', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  /// Intro sheet: what the app is, where the source lives and how to help.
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
                '声屿是一款以 Android 为主的跨平台音乐播放器，界面参考手机自带音乐 App。'
                '搜索、播放与曲库能力由内嵌的 Go 核心提供，不依赖云端部署。',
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

  Widget _sectionTitle(String title, String? subtitle) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 18, 6, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 3,
            height: 13,
            margin: const EdgeInsets.only(top: 2, right: 8),
            decoration: BoxDecoration(color: AppColors.accent, borderRadius: BorderRadius.circular(2)),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 10.5, color: context.neutral(0.44))),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Green when the media notification can be posted, amber when the channel
  /// is muted, red when the app or permission blocks notifications.
  Color _notificationColor(BuildContext context) {
    final status = _notificationStatus;
    if (status == null) return context.neutral(0.4);
    if (!status.enabled) return Colors.redAccent;
    if (!status.channelEnabled || status.channelImportance <= 0) return const Color(0xFFFFB02E);
    return const Color(0xFF54D68C);
  }

  Widget _accountTile(BuildContext context, AppState app, SourceInfo source) {
    final hasCookie = (_cookies[source.id] ?? '').isNotEmpty;
    return ListTile(
      leading: CircleAvatar(
        radius: 16,
        backgroundColor: (hasCookie ? const Color(0xFF54D68C) : AppColors.accent).withValues(alpha: 0.16),
        child: Icon(
          hasCookie ? Icons.check_rounded : Icons.account_circle_outlined,
          size: 18,
          color: hasCookie ? const Color(0xFF54D68C) : AppColors.accent,
        ),
      ),
      title: Text(source.name),
      subtitle: Text(
        hasCookie ? '已登录 · 会员歌曲可用' : (source.qrLogin ? '未登录 · 可扫码登录' : (source.note.isEmpty ? '未登录' : source.note)),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: () => _showAccountSheet(context, app, source, hasCookie),
    );
  }

  Future<void> _showAccountSheet(BuildContext context, AppState app, SourceInfo source, bool hasCookie) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Text(source.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  const SizedBox(width: 8),
                  if (source.note.isNotEmpty)
                    Expanded(
                      child: Text(source.note,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, color: context.neutral(0.4))),
                    ),
                ],
              ),
            ),
            if (source.qrLogin)
              ListTile(
                leading: const Icon(Icons.qr_code_scanner_rounded),
                title: const Text('扫码登录'),
                subtitle: Text(
                  source.id == 'qq' ? '使用 QQ 音乐 App 扫码' : '使用 ${source.name} App 扫码',
                ),
                onTap: () async {
                  Navigator.pop(sheet);
                  await _qrLogin(context, source);
                },
              ),
            if (source.id == 'qq')
              ListTile(
                leading: const Icon(Icons.wechat_rounded),
                title: const Text('微信扫码登录'),
                subtitle: const Text('使用微信扫码，适合只登录过微信的账号'),
                onTap: () async {
                  Navigator.pop(sheet);
                  await _qrLogin(context, source, type: 'wx');
                },
              ),
            ListTile(
              leading: const Icon(Icons.key_rounded),
              title: Text(hasCookie ? '更新 Cookie' : '手动填写 Cookie'),
              onTap: () async {
                Navigator.pop(sheet);
                await _editCookie(context, source, hasCookie);
              },
            ),
            if (hasCookie)
              ListTile(
                leading: const Icon(Icons.logout_rounded, color: Colors.redAccent),
                title: const Text('退出登录', style: TextStyle(color: Colors.redAccent)),
                onTap: () async {
                  Navigator.pop(sheet);
                  await app.api.setCookie(source.id, '');
                  await _loadCookies();
                  if (context.mounted) showAppSnack(context, '已退出 ${source.name}');
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _qrLogin(BuildContext context, SourceInfo source, {String type = ''}) async {
    final result = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => LoginPage(source: source.id, name: source.name, type: type),
    ));
    if (result == true) {
      await _loadCookies();
      if (context.mounted) showAppSnack(context, '${source.name} 登录成功');
    }
  }

  Future<void> _editCookie(BuildContext context, SourceInfo source, bool hasCookie) async {
    final controller = TextEditingController(text: _cookies[source.id] ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${source.name} Cookie'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('从浏览器开发者工具复制 Cookie 请求头，粘贴到下方。',
                style: TextStyle(fontSize: 12, height: 1.5)),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(hintText: 'Cookie 内容'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          if (hasCookie)
            TextButton(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('清除', style: TextStyle(color: Colors.redAccent)),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || !context.mounted) return;
    await context.read<ApiClient>().setCookie(source.id, result.trim());
    await _loadCookies();
    if (context.mounted) showAppSnack(context, result.trim().isEmpty ? '已清除 Cookie' : 'Cookie 已保存');
  }

  Future<void> _updateSettings(AppState app, {String? downloadDir}) async {
    final api = context.read<ApiClient>();
    try {
      final patch = {
        'downloadDir': downloadDir ?? app.settings.downloadDir,
        'filenameTemplate': app.settings.filenameTemplate,
        'embedLyrics': app.settings.embedLyrics,
        'exportAssetsToSongFolder': app.settings.exportAssetsToSongFolder,
        'assetCacheDir': app.settings.assetCacheDir,
        'loudnessMode': app.settings.loudnessMode,
        'loudnessTargetLufs': app.settings.loudnessTarget,
        'defaultSearchSources': app.defaultSources,
        'preferredQuality': 'best',
        'themeMode': app.settings.themeMode,
      };
      await api.updateSettings(patch);
      await app.initialize();
      if (mounted) showAppSnack(context, '已保存');
    } catch (error) {
      if (mounted) showAppSnack(context, '$error');
    }
  }

  /// Desktop users pick a folder with the native dialog; other platforms keep
  /// the text prompt because they have no file-manager integration.
  Future<String?> _chooseDownloadDir(BuildContext context, AppState app) async {
    final current = app.settings.downloadDir.trim();
    if (canOpenDirectories) {
      try {
        return await getDirectoryPath(
          initialDirectory: current.isEmpty ? null : current,
          confirmButtonText: '选择此文件夹',
        );
      } catch (_) {
        // Fall back to typing the path when the native dialog is unavailable.
      }
    }
    if (!context.mounted) return null;
    return _askText(
      context,
      '下载目录',
      current,
      description: '新下载会保存到这里，这个目录也会作为本地音乐库自动扫描。',
    );
  }

  Future<String?> _askText(BuildContext context, String title, String initial,
      {String? hint, String? description}) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (description != null) ...[
              Text(description, style: const TextStyle(fontSize: 12, height: 1.5)),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: controller,
              autofocus: true,
              decoration: InputDecoration(hintText: hint),
              onSubmitted: (value) => Navigator.pop(context, value),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('保存')),
        ],
      ),
    );
    controller.dispose();
    return result;
  }
}
