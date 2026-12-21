import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/auto_launch.dart';
import '../../../core/backend.dart';
import '../../../core/desktop_lyrics.dart';
import '../../../core/permissions.dart';
import '../../widgets/common.dart';
import '../../widgets/desktop_shortcuts.dart';
import 'settings_nav.dart';
import 'settings_widgets.dart';

/// 系统与集成：桌面能力、通知、快捷键与本地核心诊断。
///
/// Each card appears only on the platforms where it can actually do something.
class SystemSection extends StatefulWidget {
  const SystemSection({super.key});

  @override
  State<SystemSection> createState() => _SystemSectionState();
}

class _SystemSectionState extends State<SystemSection> {
  String _coreVersion = '';
  NotificationStatus? _notificationStatus;

  static bool get _isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final api = context.read<ApiClient>();
    String coreVersion = '';
    try {
      final health = await api.health();
      coreVersion = '${health['version'] ?? ''}';
    } catch (_) {}
    final status = await AppPermissions.notificationStatus();
    if (!mounted) return;
    setState(() {
      _coreVersion = coreVersion;
      _notificationStatus = status;
    });
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<ApiClient>();
    final dataDir = BackendService.instance.handle?.dataDir ?? '';
    final notification = _notificationStatus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsPaneHeader(
          icon: Icons.devices_other_rounded,
          title: '系统与集成',
          subtitle: '桌面能力、通知、快捷键与本地核心。这里只显示当前平台可用的选项。',
        ),
        const SizedBox(height: 4),
        if (Platform.isWindows)
          SettingsSectionCard(
            icon: Icons.desktop_windows_outlined,
            title: '桌面集成',
            subtitle: 'Windows 桌面端与系统托盘能力',
            children: const [
              SettingsAnchor(id: 'autolaunch', child: _AutoLaunchSwitch()),
              SettingsAnchor(
                id: 'desktop_lyrics',
                child: _DesktopLyricsSwitch(),
              ),
            ],
          ),
        if (notification != null)
          SettingsAnchor(
            id: 'notifications',
            child: SettingsSectionCard(
              icon: Icons.notifications_none_rounded,
              title: '通知',
              subtitle: 'Android 锁屏与通知栏的播放控制',
              action: SettingsBadge(
                label: notification.enabled ? '正常' : '需检查',
                tone: notification.enabled
                    ? SettingsBadgeTone.success
                    : SettingsBadgeTone.warning,
              ),
              children: [
                SettingsRow(
                  title: '播放通知',
                  subtitle: notification.label,
                  leading: SettingsGlyph(
                    icon: notification.enabled
                        ? Icons.notifications_active_rounded
                        : Icons.notifications_off_rounded,
                    color: _notificationColor(context, notification),
                  ),
                  trailing: IconButton(
                    tooltip: '刷新通知状态',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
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
                  leading: const SettingsGlyph(
                    icon: Icons.notification_add_outlined,
                  ),
                  trailing: const SettingsValue(text: '发送'),
                  onTap: _sendTestNotification,
                ),
              ],
            ),
          ),
        if (_isDesktop)
          SettingsAnchor(
            id: 'shortcuts',
            child: SettingsSectionCard(
              icon: Icons.keyboard_alt_outlined,
              title: '快捷键',
              subtitle: '任意页面都能用，不会打断正在播放的音乐',
              children: [
                SettingsRow(
                  title: '键盘快捷键',
                  subtitle: '按 ? 或 F1 查看全部，F11 全屏，Ctrl+F 搜索',
                  leading: const SettingsGlyph(icon: Icons.keyboard_rounded),
                  trailing: const SettingsValue(text: '查看'),
                  onTap: () => showDesktopShortcutHelp(context),
                ),
              ],
            ),
          ),
        SettingsAnchor(
          id: 'core_address',
          child: SettingsSectionCard(
            icon: Icons.dns_outlined,
            title: '本地核心',
            subtitle: '内嵌 Go 服务只监听本机，数据全部保存在本地',
            action: _coreVersion.isEmpty
                ? null
                : SettingsBadge(
                    label: '核心 $_coreVersion',
                    tone: SettingsBadgeTone.neutral,
                  ),
            children: [
              SettingsRow(
                title: '本地音乐核心',
                subtitle: api.baseUrl,
                leading: const SettingsGlyph(icon: Icons.lan_outlined),
                trailing: const SettingsValue(text: '复制'),
                onTap: () async {
                  await _copy(context, api.baseUrl, '核心地址已复制');
                },
              ),
              SettingsRow(
                title: '数据目录',
                subtitle: dataDir.isEmpty ? '—' : dataDir,
                leading: const SettingsGlyph(icon: Icons.storage_rounded),
                trailing: const SettingsValue(text: '复制'),
                onTap: () async {
                  if (dataDir.isEmpty) return;
                  await _copy(context, dataDir, '数据目录已复制');
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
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

  Color _notificationColor(BuildContext context, NotificationStatus status) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (!status.enabled) {
      return dark ? const Color(0xFFFF7A8A) : const Color(0xFFC02A3C);
    }
    if (!status.channelEnabled || status.channelImportance <= 0) {
      return dark ? const Color(0xFFFFB454) : const Color(0xFF9A5B00);
    }
    return dark ? const Color(0xFF54D68C) : const Color(0xFF158A52);
  }
}

/// 桌面歌词开关：监听控制器状态，悬浮窗自身被关闭时开关自动弹回。
class _DesktopLyricsSwitch extends StatelessWidget {
  const _DesktopLyricsSwitch();

  @override
  Widget build(BuildContext context) {
    final controller = DesktopLyricsController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return SettingsSwitchRow(
          title: '桌面歌词',
          subtitle: '屏幕底部悬浮显示当前歌词行，可拖动，置顶显示',
          leading: const SettingsGlyph(icon: Icons.subtitles_rounded),
          value: controller.enabled,
          onChanged: (value) =>
              DesktopLyricsController.instance.setEnabled(value),
        );
      },
    );
  }
}

/// 开机自启开关：状态来自注册表 Run 键，启动时异步读取一次。
class _AutoLaunchSwitch extends StatefulWidget {
  const _AutoLaunchSwitch();

  @override
  State<_AutoLaunchSwitch> createState() => _AutoLaunchSwitchState();
}

class _AutoLaunchSwitchState extends State<_AutoLaunchSwitch> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    AutoLaunch.isEnabled().then((value) {
      if (mounted) setState(() => _enabled = value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final value = _enabled;
    return SettingsSwitchRow(
      title: '开机自动启动',
      subtitle: '登录 Windows 后在后台自动运行，托盘里能看到播放状态',
      leading: const SettingsGlyph(icon: Icons.power_settings_new_rounded),
      value: value ?? false,
      onChanged: value == null
          ? null
          : (enabled) async {
              final ok = await AutoLaunch.setEnabled(enabled);
              if (ok && mounted) setState(() => _enabled = enabled);
            },
    );
  }
}
