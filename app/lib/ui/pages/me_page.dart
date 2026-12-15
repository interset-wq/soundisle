import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../theme.dart';
import 'collection_page.dart';
import 'downloads_page.dart';
import 'history_page.dart';
import 'playlists_page.dart';
import 'settings/settings_nav.dart';
import 'settings/settings_shell.dart';

/// Phone-only "我的" tab: the low-frequency entries that do not deserve a tab
/// of their own — favourites, downloads, playlists, settings, about.
///
/// Desktop keeps 设置 as a rail entry; this page exists so the phone can cut the
/// bottom bar down to 首页 / 曲库 / 搜索 / 我的 and still reach everything.
class MePage extends StatelessWidget {
  const MePage({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final favorites = app.favorites;
    final playlists = app.collections.where((e) => !e.isFavorites).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 32),
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 6, bottom: 18),
              child: Text(
                '我的',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                ),
              ),
            ),
            const _AccountCard(),
            const SizedBox(height: 18),
            _MeGroup(
              children: [
                _MeRow(
                  icon: Icons.favorite_rounded,
                  iconColor: const Color(0xFFFF6B9A),
                  label: '我喜欢的音乐',
                  trailing: '${favorites?.songs.length ?? 0} 首',
                  onTap: favorites == null
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => CollectionPage(id: favorites.id),
                          ),
                        ),
                ),
                _MeRow(
                  icon: Icons.library_music_rounded,
                  iconColor: AppColors.accent,
                  label: '我的歌单',
                  trailing: '${playlists.length} 个',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PlaylistsPage()),
                  ),
                ),
                _MeRow(
                  icon: Icons.download_rounded,
                  iconColor: AppColors.accentAlt,
                  label: '已下载',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DownloadsPage()),
                  ),
                ),
                _MeRow(
                  icon: Icons.history_rounded,
                  label: '收听记录',
                  trailing: app.recentSongs.isEmpty
                      ? null
                      : '${app.recentSongs.length} 首',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const HistoryPage()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _MeGroup(
              children: [
                _MeRow(
                  icon: Icons.tune_rounded,
                  label: '设置',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsPage()),
                  ),
                ),
                _MeRow(
                  icon: Icons.info_outline_rounded,
                  label: '关于与更新',
                  onTap: () {
                    SettingsNavigation.open(SettingsSection.about);
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SettingsPage()),
                    );
                  },
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
              child: Text(
                '账号、云同步、社交与 MV 会在 v2 开放；这一版全部数据留在本机。',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.6,
                  color: context.neutral(0.35),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder for the v2 account slot, so adding it later does not reshuffle
/// the page.
class _AccountCard extends StatelessWidget {
  const _AccountCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: AppColors.accent.withValues(alpha: 0.14),
            ),
            child: Icon(
              Icons.person_outline_rounded,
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
                  '本地模式',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '不需要登录，音乐只在这台设备上',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: context.neutral(0.42),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MeGroup extends StatelessWidget {
  const _MeGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: context.subtleFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.subtleBorder),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 54,
                color: context.subtleBorder,
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _MeRow extends StatelessWidget {
  const _MeRow({
    required this.icon,
    required this.label,
    this.iconColor,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Color? iconColor;
  final String? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 54,
        child: Row(
          children: [
            const SizedBox(width: 14),
            Icon(icon, size: 19, color: iconColor ?? context.neutral(0.5)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
              ),
            ),
            if (trailing != null)
              Text(
                trailing!,
                style: TextStyle(fontSize: 11.5, color: context.neutral(0.35)),
              ),
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: context.neutral(0.22),
            ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }
}