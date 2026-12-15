import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../core/app_state.dart';
import '../../../core/models.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../login_page.dart';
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
        .where((e) =>
            e.qrLogin && (enabledIds.contains(e.id) || (_cookies[e.id] ?? '').isNotEmpty))
        .toList();
    final loggedIn = app.sources.where((e) => (_cookies[e.id] ?? '').isNotEmpty).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsPaneHeader(
          title: '音源与账号',
          subtitle: '登录后可播放会员歌曲、查看我的歌单；未登录也能搜索试听。',
        ),
        const SizedBox(height: 18),
        SettingsSectionCard(
          title: '启用的音源',
          subtitle: '关掉的平台不会出现在任何音源选择里；海外平台需要代理，默认关闭',
          action: Text(
            '${enabledIds.length} / ${app.sources.length}',
            style: TextStyle(fontSize: 10.5, color: context.neutral(0.36)),
          ),
          children: [
            for (final source in app.sources)
              _sourceSwitchRow(app, source, enabledIds.contains(source.id)),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '至少保留一个 · 芯片顺序按此列表排列',
                      style: TextStyle(fontSize: 10.5, color: context.neutral(0.36)),
                    ),
                  ),
                  TextButton(
                    onPressed: () => app.setEnabledSources(
                      app.sources.map((e) => e.id).toList(),
                    ),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                    ),
                    child: const Text('全选', style: TextStyle(fontSize: 11)),
                  ),
                  TextButton(
                    onPressed: () => app.setEnabledSources(defaultEnabledSources),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                    ),
                    child: const Text('恢复默认', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsSectionCard(
          title: '默认搜索源',
          subtitle: '搜索时会同时查询勾选的平台，结果按来源分组',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              child: Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final source in searchSources)
                    SettingsChip(
                      label: source.name,
                      selected: app.defaultSources.contains(source.id),
                      onTap: () async {
                        final next = List<String>.from(app.defaultSources);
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
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '已选 ${app.defaultSources.length} 个 · 至少保留一个',
                      style: TextStyle(fontSize: 10.5, color: context.neutral(0.36)),
                    ),
                  ),
                  TextButton(
                    onPressed: () => app.setDefaultSources(
                      searchSources.map((e) => e.id).toList(),
                    ),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                    ),
                    child: const Text('全选', style: TextStyle(fontSize: 11)),
                  ),
                  TextButton(
                    onPressed: () => app.setDefaultSources([
                      for (final id in defaultEnabledSources)
                        if (enabledIds.contains(id)) id,
                    ]),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                    ),
                    child: const Text('恢复默认', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsSectionCard(
          title: '账号',
          subtitle: 'Cookie 只保存在本机，不上传服务器',
          action: _loading
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  '$loggedIn / ${accountSources.length} 已登录',
                  style: TextStyle(fontSize: 10.5, color: context.neutral(0.36)),
                ),
          children: [
            if (!_loading && accountSources.isEmpty)
              const SettingsRow(title: '暂无可用音乐源')
            else
              for (final source in accountSources)
                _accountRow(app, source, (_cookies[source.id] ?? '').isNotEmpty),
          ],
        ),
        SettingsDangerCard(
          title: '清除全部登录状态',
          body: '删除所有平台的 Cookie，会员曲库会立刻失效，需要重新扫码登录。',
          actionLabel: '清除全部',
          onPressed: _clearAll,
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
    return SettingsRow(
      title: source.name,
      subtitle: subtitle.isEmpty ? null : subtitle,
      dense: true,
      onTap: () => _toggleSource(app, source, enabled),
      trailing: Switch.adaptive(
        value: enabled,
        onChanged: (_) => _toggleSource(app, source, enabled),
      ),
    );
  }

  Future<void> _toggleSource(AppState app, SourceInfo source, bool enabled) async {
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
    final ok = const Color(0xFF54D68C);
    return SettingsRow(
      title: source.name,
      subtitle: hasCookie
          ? '已登录 · 会员歌曲可用'
          : (source.qrLogin
              ? '未登录 · 可扫码登录'
              : (source.note.isEmpty ? '未登录' : source.note)),
      leading: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: (hasCookie ? ok : AppColors.accent).withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Icon(
          hasCookie ? Icons.check_rounded : Icons.account_circle_outlined,
          size: 15,
          color: hasCookie ? ok : AppColors.accent,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasCookie)
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(color: ok, shape: BoxShape.circle),
            ),
          const SizedBox(width: 6),
          Icon(Icons.chevron_right_rounded, size: 17, color: context.neutral(0.32)),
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
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC02A3C)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final api = context.read<ApiClient>();
    final ids = _cookies.entries.where((e) => e.value.isNotEmpty).map((e) => e.key);
    for (final id in ids) {
      await api.setCookie(id, '');
    }
    await _loadCookies();
    if (mounted) showAppSnack(context, '已清除 ${ids.length} 个平台的登录状态');
  }

  Future<void> _showAccountSheet(AppState app, SourceInfo source, bool hasCookie) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Text(
                    source.name,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(width: 8),
                  if (source.note.isNotEmpty)
                    Expanded(
                      child: Text(
                        source.note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: context.neutral(0.4)),
                      ),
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
                  Navigator.pop(sheetContext);
                  await _qrLogin(source);
                },
              ),
            if (source.id == 'qq')
              ListTile(
                leading: const Icon(Icons.wechat_rounded),
                title: const Text('微信扫码登录'),
                subtitle: const Text('使用微信扫码，适合只登录过微信的账号'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _qrLogin(source, type: 'wx');
                },
              ),
            ListTile(
              leading: const Icon(Icons.key_rounded),
              title: Text(hasCookie ? '更新 Cookie' : '手动填写 Cookie'),
              onTap: () async {
                Navigator.pop(sheetContext);
                await _editCookie(source, hasCookie);
              },
            ),
            if (hasCookie)
              ListTile(
                leading: const Icon(Icons.logout_rounded, color: Colors.redAccent),
                title: const Text('退出登录', style: TextStyle(color: Colors.redAccent)),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await app.api.setCookie(source.id, '');
                  await _loadCookies();
                  if (mounted) showAppSnack(context, '已退出 ${source.name}');
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _qrLogin(SourceInfo source, {String type = ''}) async {
    final result = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => LoginPage(source: source.id, name: source.name, type: type),
    ));
    if (result == true) {
      await _loadCookies();
      if (mounted) showAppSnack(context, '${source.name} 登录成功');
    }
  }

  Future<void> _editCookie(SourceInfo source, bool hasCookie) async {
    final controller = TextEditingController(text: _cookies[source.id] ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${source.name} Cookie'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '从浏览器开发者工具复制 Cookie 请求头，粘贴到下方。',
              style: TextStyle(fontSize: 12, height: 1.5),
            ),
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
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          if (hasCookie)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, ''),
              child: const Text('清除', style: TextStyle(color: Colors.redAccent)),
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
      showAppSnack(context, result.trim().isEmpty ? '已清除 Cookie' : 'Cookie 已保存');
    }
  }
}