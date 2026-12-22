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

import 'package:flutter_svg/flutter_svg.dart';

/// 音源与账号：默认搜索源与各平台登录状态。
class AccountsSection extends StatefulWidget {
  const AccountsSection({super.key});

  @override
  State<AccountsSection> createState() => _AccountsSectionState();
}

class _AccountsSectionState extends State<AccountsSection> {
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
    final qrSources = [
      for (final s in app.sources)
        if (s.qrLogin) s,
    ];
    final manualSources = [
      for (final s in app.sources)
        if (!s.qrLogin && s.loginSupported) s,
    ];
    final noLoginSources = [
      for (final s in app.sources)
        if (!s.loginSupported) s,
    ];
    final loggedIn = app.sources
        .where((e) => (_cookies[e.id] ?? '').isNotEmpty)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsPaneHeader(
          icon: Icons.hub_outlined,
          title: '\u97f3\u6e90\u4e0e\u8d26\u53f7',
          subtitle: '\u641c\u7d22\u5df2\u9ed8\u8ba4\u4f7f\u7528\u5168\u90e8\u97f3\u6e90\u3002\u767b\u5f55\u540e\u53ef\u83b7\u53d6\u4f1a\u5458\u97f3\u8d28\u5e76\u540c\u6b65\u6211\u7684\u6b4c\u5355\u3002',
        ),
        const SizedBox(height: 4),
        if (qrSources.isNotEmpty) ...[
          _accountGroup(
            context: context,
            app: app,
            id: 'accounts_qr',
            icon: Icons.qr_code_scanner_rounded,
            title: '扫码登录',
            subtitle: '支持 App 或微信扫码的平台',
            badge: '$loggedIn / ${qrSources.length} 已登录',
            sources: qrSources,
          ),
          const SizedBox(height: 12),
        ],
        if (manualSources.isNotEmpty) ...[
          _accountGroup(
            context: context,
            app: app,
            id: 'accounts_manual',
            icon: Icons.cookie_outlined,
            title: 'Cookie 登录',
            subtitle: '不提供扫码或可用 Cookie 补充登录的平台',
            badge: '${manualSources.length} 个平台',
            sources: manualSources,
          ),
          const SizedBox(height: 12),
        ],
        if (noLoginSources.isNotEmpty)
          _accountGroup(
            context: context,
            app: app,
            id: 'accounts_public',
            icon: Icons.public_rounded,
            title: '免登录音源',
            subtitle: '公开接口，不提供扫码或 Cookie 登录；部分功能受地区或版权限制',
            badge: '${noLoginSources.length} 个平台',
            sources: noLoginSources,
          ),
        if (loggedIn > 0) ...[
          const SizedBox(height: 12),
          SettingsAnchor(
            id: 'clear_accounts',
            child: SettingsDangerCard(
              title: '\u6e05\u9664\u5168\u90e8\u767b\u5f55\u72b6\u6001',
              body: '\u5220\u9664\u6240\u6709\u5e73\u53f0\u7684 Cookie\uff0c\u4f1a\u5458\u8d44\u683c\u4e0e\u6211\u7684\u6b4c\u5355\u5c06\u5931\u6548\uff0c\u9700\u8981\u91cd\u65b0\u767b\u5f55\u3002',
              actionLabel: '\u6e05\u9664\u5168\u90e8',
              onPressed: _clearAll,
            ),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _accountGroup({
    required BuildContext context,
    required AppState app,
    required String id,
    required IconData icon,
    required String title,
    required String subtitle,
    required String badge,
    required List<SourceInfo> sources,
  }) {
    return SettingsAnchor(
      id: id,
      child: SettingsSectionCard(
        icon: icon,
        title: title,
        subtitle: subtitle,
        action: SettingsBadge(label: badge, tone: SettingsBadgeTone.neutral),
        children: [
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: LayoutBuilder(
                builder: (context, c) {
                  final wide = c.maxWidth >= 560;
                  final tileWidth = wide ? (c.maxWidth - 10) / 2 : c.maxWidth;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      for (final source in sources)
                        SizedBox(
                          width: tileWidth,
                          child: _accountTile(
                            app,
                            source,
                            (_cookies[source.id] ?? '').isNotEmpty,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _accountTile(AppState app, SourceInfo source, bool hasCookie) {
    final scheme = Theme.of(context).colorScheme;
    final success = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF54D68C)
        : const Color(0xFF158A52);
    final status = hasCookie
        ? '已登录'
        : !source.loginSupported
        ? '无需登录'
        : source.qrLogin
        ? '支持扫码'
        : '仅支持 Cookie';
    final statusColor = hasCookie ? success : context.neutral(0.45);
    final actionLabel = hasCookie ? '管理' : '登录';
    final content = Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: hasCookie
              ? AppColors.accent.withValues(alpha: 0.22)
              : context.subtleBorder,
        ),
      ),
      child: Row(
        children: [
          _SourceAvatar(
            name: source.name,
            sourceId: source.id,
            active: hasCookie,
            size: 42,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  source.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: statusColor,
                          fontWeight: hasCookie
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (source.loginSupported)
            OutlinedButton(
              onPressed: () => _showAccountSheet(app, source, hasCookie),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                side: BorderSide(
                  color: hasCookie
                      ? context.subtleBorder
                      : AppColors.accent.withValues(alpha: 0.35),
                ),
                foregroundColor: hasCookie
                    ? scheme.onSurface
                    : AppColors.accent,
                textStyle: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: Text(actionLabel),
            ),
        ],
      ),
    );
    if (!source.loginSupported)
      return Material(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: content,
      );
    return Material(
      color: scheme.surfaceContainerLow.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        onTap: () => _showAccountSheet(app, source, hasCookie),
        child: content,
      ),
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
                        sourceId: source.id,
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
                                  : !source.loginSupported
                                  ? '免登录 · ${source.previewOnly ? '仅提供试听片段' : (source.note.isNotEmpty ? source.note : '公开接口')}'
                                  : (source.previewOnly
                                        ? '未登录 · 仅提供试听片段'
                                        : (source.credentialHint.isNotEmpty
                                              ? '未登录 · ${source.credentialHint}'
                                              : (source.qrLogin
                                                    ? '未登录 · 可扫码或填写 Cookie'
                                                    : '未登录 · 请填写 Cookie'))),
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
                  if (source.previewOnly || source.needsConfig)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        source.credentialHint.isNotEmpty
                            ? source.credentialHint
                            : '该音源需要平台凭据；未配置时功能受限。',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: context.neutral(0.52),
                        ),
                      ),
                    ),
                  for (final type
                      in (source.qrLoginTypes.isEmpty
                          ? (source.qrLogin ? const ['qr'] : const <String>[])
                          : source.qrLoginTypes))
                    if (type == 'wx')
                      _SheetAction(
                        icon: Icons.wechat_rounded,
                        tone: success,
                        title: '微信扫码登录',
                        subtitle: '使用微信扫码，适合只登录过微信的账号',
                        onTap: () async {
                          Navigator.pop(sheetContext);
                          await _qrLogin(source, type: 'wx');
                        },
                      )
                    else
                      _SheetAction(
                        icon: Icons.qr_code_scanner_rounded,
                        tone: AppColors.accent,
                        title: '扫码登录',
                        subtitle: '使用 ${source.name} App 扫码',
                        onTap: () async {
                          Navigator.pop(sheetContext);
                          await _qrLogin(source);
                        },
                      ),
                  if (source.cookieLogin || source.qrLogin)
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
class _SourceBrand {
  const _SourceBrand(this.color, this.icon);
  final Color color;
  final IconData icon;
}

_SourceBrand _brandFor(String id) {
  switch (id) {
    case 'netease':
      return const _SourceBrand(Color(0xFFE60026), Icons.cloud_rounded);
    case 'qq':
      return const _SourceBrand(Color(0xFF12B7F5), Icons.music_note_rounded);
    case 'kugou':
      return const _SourceBrand(Color(0xFF2D8CF0), Icons.headphones_rounded);
    case 'kuwo':
      return const _SourceBrand(Color(0xFFFFC107), Icons.graphic_eq_rounded);
    case 'migu':
      return const _SourceBrand(Color(0xFFE91E63), Icons.music_video_rounded);
    case 'bilibili':
      return const _SourceBrand(Color(0xFF00A1D6), Icons.live_tv_rounded);
    case 'spotify':
      return const _SourceBrand(Color(0xFF1DB954), Icons.podcasts_rounded);
    case 'youtube':
      return const _SourceBrand(
        Color(0xFFFF0000),
        Icons.play_circle_fill_rounded,
      );
    case 'apple':
      return const _SourceBrand(Color(0xFFFC3C44), Icons.apple_rounded);
    case 'tidal':
      return const _SourceBrand(Color(0xFF00FFFF), Icons.waves_rounded);
    case 'jiosaavn':
      return const _SourceBrand(Color(0xFF2BC5B4), Icons.album_rounded);
    default:
      return const _SourceBrand(
        AppColors.defaultAccent,
        Icons.music_note_rounded,
      );
  }
}

String? _sourceIconAsset(String id) {
  const known = {
    'netease',
    'qq',
    'kugou',
    'kuwo',
    'migu',
    'bilibili',
    'apple',
    'spotify',
    'soda',
    'youtubemusic',
    'joox',
    'qianqian',
    'fivesing',
    'jamendo',
    'yunting',
    'mhub',
    'local',
  };
  final key = id == 'youtube' ? 'youtubemusic' : id;
  if (!known.contains(key)) return null;
  return 'assets/icons/sources/$key.svg';
}

class _SourceAvatar extends StatelessWidget {
  const _SourceAvatar({
    required this.name,
    required this.active,
    this.size = 36,
    this.sourceId,
  });

  final String name;
  final bool active;
  final double size;
  final String? sourceId;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final base = active ? AppColors.accent : scheme.onSurfaceVariant;
    final asset = _sourceIconAsset(sourceId ?? '');
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.32),
        color: base.withValues(alpha: active ? 0.14 : 0.08),
        border: Border.all(color: base.withValues(alpha: active ? 0.28 : 0.12)),
      ),
      child: asset != null
          ? SvgPicture.asset(
              asset,
              width: size * 0.52,
              height: size * 0.52,
              colorFilter: ColorFilter.mode(
                active
                    ? AppColors.accent
                    : scheme.onSurfaceVariant.withValues(alpha: 0.75),
                BlendMode.srcIn,
              ),
            )
          : Icon(
              _brandFor(sourceId ?? '').icon,
              size: size * 0.48,
              color: active
                  ? AppColors.accent
                  : scheme.onSurfaceVariant.withValues(alpha: 0.75),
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
