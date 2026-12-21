import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_state.dart';
import '../../../core/models.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../login_page.dart';
import 'settings_nav.dart';
import 'settings_widgets.dart';

/// Mirrors the core's curated default switch list: the mainland services that
/// work without a proxy. 恢复默认 restores exactly this.
const defaultEnabledSources = ['netease', 'qq', 'kugou', 'kuwo'];

/// 音源与账号：默认搜索源与各平台登录状态。
class SourcesSection extends StatefulWidget {
  const SourcesSection({super.key});

  @override
  State<SourcesSection> createState() => _SourcesSectionState();
}

class _SourcesSectionState extends State<SourcesSection> {
  Map<String, String> _cookies = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadCookies();
  }

  Future<void> _loadCookies() async {
    try {
      final cookies = await context.read<ApiClient>().cookies();
      if (!mounted) return;
      setState(() {
        _cookies = cookies;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final enabledIds = app.enabledSources.map((e) => e.id).toList();
    final searchSources = app.enabledSources.where((e) => e.search).toList();
    final accountSources = app.sources
        .where(
          (e) =>
              e.qrLogin &&
              (enabledIds.contains(e.id) || (_cookies[e.id] ?? '').isNotEmpty),
        )
        .toList();
    final loggedIn = app.sources
        .where((e) => (_cookies[e.id] ?? '').isNotEmpty)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsPaneHeader(
          icon: Icons.hub_outlined,
          title: '音源与账号',
          subtitle: '登录后可播放会员歌曲、查看我的歌单；未登录也能搜索试听。',
        ),
        const SizedBox(height: 4),
        SettingsAnchor(
          id: 'enabled_sources',
          child: SettingsSectionCard(
            icon: Icons.hub_outlined,
            title: '启用的音源',
            subtitle: '关掉的平台不会出现在任何音源选择里；海外平台需要代理，默认关闭',
            action: SettingsBadge(
              label: '${enabledIds.length} / ${app.sources.length}',
              tone: SettingsBadgeTone.accent,
            ),
            children: [
              for (final source in app.sources)
                _sourceSwitchRow(app, source, enabledIds.contains(source.id)),
              SettingsCardFooter(
                hint: '至少保留一个音源 · 芯片顺序按此列表排列',
                actions: [
                  SettingsActionButton(
                    label: '全选',
                    onPressed: () => app.setEnabledSources(
                      app.sources.map((e) => e.id).toList(),
                    ),
                  ),
                  SettingsActionButton(
                    label: '恢复默认',
                    onPressed: () =>
                        app.setEnabledSources(defaultEnabledSources),
                  ),
                ],
              ),
            ],
          ),
        ),
        SettingsAnchor(
          id: 'search_sources',
          child: SettingsSectionCard(
            icon: Icons.manage_search_rounded,
            title: '默认搜索源',
            subtitle: '搜索时会同时查询勾选的平台，结果按来源分组',
            action: SettingsBadge(
              label: '${app.defaultSources.length} 个',
              tone: SettingsBadgeTone.accent,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: searchSources.isEmpty
                    ? Text(
                        '先启用至少一个支持搜索的音源',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: context.neutral(0.48),
                        ),
                      )
                    : Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final source in searchSources)
                            SettingsChip(
                              label: source.name,
                              selected: app.defaultSources.contains(source.id),
                              onTap: () async {
                                final next = List<String>.from(
                                  app.defaultSources,
                                );
                                if (next.contains(source.id)) {
                                  if (next.length <= 1) {
                                    showAppSnack(context, '至少保留一个搜索源');
                                    return;
                                  }
                                  next.remove(source.id);
                                } else {
                                  next.add(source.id);
                                }
                                await app.setDefaultSources(next);
                              },
                            ),
                        ],
                      ),
              ),
              SettingsCardFooter(
                hint: '已选 ${app.defaultSources.length} 个 · 至少保留一个',
                actions: [
                  SettingsActionButton(
                    label: '全选',
                    onPressed: () => app.setDefaultSources(
                      searchSources.map((e) => e.id).toList(),
                    ),
                  ),
                  SettingsActionButton(
                    label: '恢复默认',
                    onPressed: () => app.setDefaultSources([
                      for (final id in defaultEnabledSources)
                        if (enabledIds.contains(id)) id,
                    ]),
                  ),
                ],
              ),
            ],
          ),
        ),
        SettingsAnchor(
          id: 'accounts',
          child: SettingsSectionCard(
            icon: Icons.account_circle_outlined,
            title: '账号',
            subtitle: 'Cookie 只保存在本机，不上传服务器',
            action: _loading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : SettingsBadge(
                    label: '$loggedIn / ${accountSources.length} 已登录',
                    tone: loggedIn > 0
                        ? SettingsBadgeTone.success
                        : SettingsBadgeTone.neutral,
                  ),
            children: [
              if (_loading)
                const SettingsRow(
                  title: '正在读取登录状态…',
                  leading: SettingsGlyph(icon: Icons.sync_rounded, size: 32),
                )
              else if (accountSources.isEmpty)
                const SettingsRow(
                  title: '暂无可用音乐源',
                  subtitle: '启用支持登录的平台后会显示在这里',
                  leading: SettingsGlyph(
                    icon: Icons.account_circle_outlined,
                    size: 32,
                  ),
                )
              else
                for (final source in accountSources)
                  _accountRow(
                    app,
                    source,
                    (_cookies[source.id] ?? '').isNotEmpty,
                  ),
            ],
          ),
        ),
        if (loggedIn > 0)
          SettingsAnchor(
            id: 'clear_accounts',
            child: SettingsDangerCard(
              title: '清除全部登录状态',
              body: '删除所有平台的 Cookie，会员曲库会立刻失效，需要重新扫码登录。',
              actionLabel: '清除全部',
              onPressed: _clearAll,
            ),
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  /// One platform switch: what it can do, and whether it is on.
  Widget _sourceSwitchRow(AppState app, SourceInfo source, bool enabled) {
    final tags = <String>[
      if (source.search) '搜索',
      if (source.recommend) '推荐歌单',
      if (source.category) '分类',
      if (source.topList) '榜单',
      if (source.qrLogin) '扫码登录',
    ];
    final subtitle = [
      if (source.note.isNotEmpty) source.note,
      if (tags.isNotEmpty) tags.join(' · '),
    ].join(' · ');
    return SettingsAnchor(
      id: 'source_${source.id}',
      child: SettingsRow(
        title: source.name,
        subtitle: subtitle.isEmpty ? null : subtitle,
        dense: true,
        leading: _SourceAvatar(name: source.name, active: enabled),
        onTap: () => _toggleSource(app, source, enabled),
        trailing: SettingsSwitch(
          value: enabled,
          onChanged: (_) => _toggleSource(app, source, enabled),
        ),
      ),
    );
  }

  Future<void> _toggleSource(
    AppState app,
    SourceInfo source,
    bool enabled,
  ) async {
    final ids = app.enabledSources.map((e) => e.id).toList();
    if (enabled) {
      if (ids.length <= 1) {
        showAppSnack(context, '至少保留一个音源');
        return;
      }
      ids.remove(source.id);
    } else {
      ids.add(source.id);
    }
    await app.setEnabledSources(ids);
  }

  Widget _accountRow(AppState app, SourceInfo source, bool hasCookie) {
    final success = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF54D68C)
        : const Color(0xFF158A52);
    final subtitle = hasCookie
        ? '已登录 · 会员歌曲可用'
        : (source.qrLogin
              ? '未登录 · 可扫码登录'
              : (source.note.isEmpty ? '未登录' : source.note));
    return SettingsRow(
      title: source.name,
      subtitle: subtitle,
      leading: SettingsGlyph(
        icon: hasCookie ? Icons.check_rounded : Icons.account_circle_outlined,
        color: hasCookie ? success : AppColors.accent,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsBadge(
            label: hasCookie ? '已登录' : '未登录',
            tone: hasCookie
                ? SettingsBadgeTone.success
                : SettingsBadgeTone.neutral,
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.chevron_right_rounded,
            size: 18,
            color: context.neutral(0.32),
          ),
        ],
      ),
      onTap: () => _showAccountSheet(app, source, hasCookie),
    );
  }

  Future<void> _clearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清除全部登录状态？'),
        content: const Text(
          '所有平台的 Cookie 会被删除，会员曲库会立刻失效。'
          '已经下载的文件和播放列表不受影响。',
          style: TextStyle(fontSize: 13, height: 1.55),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final api = context.read<ApiClient>();
    final ids = _cookies.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => e.key)
        .toList();
    for (final id in ids) {
      await api.setCookie(id, '');
    }
    await _loadCookies();
    if (mounted) showAppSnack(context, '已清除 ${ids.length} 个平台的登录状态');
  }

  Future<void> _showAccountSheet(
    AppState app,
    SourceInfo source,
    bool hasCookie,
  ) async {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final success = dark ? const Color(0xFF54D68C) : const Color(0xFF158A52);
    final danger = dark ? const Color(0xFFFF7A8A) : const Color(0xFFC02A3C);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      _SourceAvatar(
                        name: source.name,
                        active: hasCookie,
                        size: 42,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              source.name,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.2,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              hasCookie
                                  ? '已登录 · 会员歌曲可用'
                                  : (source.note.isNotEmpty
                                        ? '未登录 · ${source.note}'
                                        : '未登录 · 扫码或填写 Cookie'),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                height: 1.4,
                                color: context.neutral(0.48),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SettingsBadge(
                        label: hasCookie ? '已登录' : '未登录',
                        tone: hasCookie
                            ? SettingsBadgeTone.success
                            : SettingsBadgeTone.neutral,
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (source.qrLogin)
                    _SheetAction(
                      icon: Icons.qr_code_scanner_rounded,
                      tone: AppColors.accent,
                      title: '扫码登录',
                      subtitle: source.id == 'qq'
                          ? '使用 QQ 音乐 App 扫码'
                          : '使用 ${source.name} App 扫码',
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        await _qrLogin(source);
                      },
                    ),
                  if (source.id == 'qq')
                    _SheetAction(
                      icon: Icons.wechat_rounded,
                      tone: success,
                      title: '微信扫码登录',
                      subtitle: '使用微信扫码，适合只登录过微信的账号',
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        await _qrLogin(source, type: 'wx');
                      },
                    ),
                  _SheetAction(
                    icon: Icons.key_rounded,
                    tone: AppColors.accentAlt,
                    title: hasCookie ? '更新 Cookie' : '手动填写 Cookie',
                    subtitle: '从浏览器开发者工具复制 Cookie 请求头',
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await _editCookie(source, hasCookie);
                    },
                  ),
                  if (hasCookie)
                    _SheetAction(
                      icon: Icons.logout_rounded,
                      tone: danger,
                      title: '退出登录',
                      subtitle: '删除本机保存的 Cookie',
                      titleColor: danger,
                      onTap: () async {
                        Navigator.pop(sheetContext);
                        await app.api.setCookie(source.id, '');
                        await _loadCookies();
                        if (mounted) {
                          showAppSnack(context, '已退出 ${source.name}');
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _qrLogin(SourceInfo source, {String type = ''}) async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            LoginPage(source: source.id, name: source.name, type: type),
      ),
    );
    if (result == true) {
      await _loadCookies();
      if (mounted) showAppSnack(context, '${source.name} 登录成功');
    }
  }

  Future<void> _editCookie(SourceInfo source, bool hasCookie) async {
    final controller = TextEditingController(text: _cookies[source.id] ?? '');
    final danger = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF7A8A)
        : const Color(0xFFC02A3C);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${source.name} Cookie'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '从浏览器开发者工具复制 Cookie 请求头，粘贴到下方。',
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: context.neutral(0.58),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(hintText: 'Cookie 内容'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          if (hasCookie)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, ''),
              child: Text('清除', style: TextStyle(color: danger)),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    await context.read<ApiClient>().setCookie(source.id, result.trim());
    await _loadCookies();
    if (mounted) {
      showAppSnack(
        context,
        result.trim().isEmpty ? '已清除 Cookie' : 'Cookie 已保存',
      );
    }
  }
}

/// Rounded initial badge for a source; disables to neutral when the platform
/// is switched off.
class _SourceAvatar extends StatelessWidget {
  const _SourceAvatar({
    required this.name,
    required this.active,
    this.size = 32,
  });

  final String name;
  final bool active;
  final double size;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accent;
    final tone = active ? accent : context.neutral(0.38);
    final initial = name.trim().isEmpty ? '?' : name.trim().characters.first;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? accent.withValues(alpha: 0.13) : context.neutral(0.06),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color: active ? accent.withValues(alpha: 0.2) : context.subtleBorder,
        ),
      ),
      child: Text(
        initial.toUpperCase(),
        style: TextStyle(
          fontSize: size * 0.38,
          fontWeight: FontWeight.w800,
          color: tone,
        ),
      ),
    );
  }
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.titleColor,
  });

  final IconData icon;
  final Color tone;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Color? titleColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
            child: Row(
              children: [
                SettingsGlyph(icon: icon, color: tone, size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          color: context.neutral(0.48),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: context.neutral(0.34),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
