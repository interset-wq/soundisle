import 'dart:io' show Platform;

import 'package:flutter/material.dart';

/// One entry of the settings category column.
enum SettingsSection {
  general('通用', Icons.palette_outlined, '外观、主题与交互'),
  playback('播放', Icons.graphic_eq_rounded, '音质、均衡器与曲尾衔接'),
  sources('音源', Icons.hub_outlined, '启用的平台与运行状态'),
  accounts('账号', Icons.account_circle_outlined, '登录、Cookie 与会员音质'),
  library('音乐库与下载', Icons.folder_copy_outlined, '目录、音质与离线导出'),
  system('系统与集成', Icons.devices_other_rounded, '启动项、通知与快捷键'),
  about('关于与更新', Icons.info_outline_rounded, '版本、更新与开源信息');

  const SettingsSection(this.label, this.icon, this.description);

  final String label;
  final IconData icon;
  final String description;
}

/// Categories are shown in three groups, from personal preferences to app
/// information.
const Map<String, List<SettingsSection>> kSettingsGroups = {
  '偏好': [SettingsSection.general, SettingsSection.playback],
  '内容': [
    SettingsSection.sources,
    SettingsSection.accounts,
    SettingsSection.library,
  ],
  '应用': [SettingsSection.system, SettingsSection.about],
};

/// One searchable destination inside a settings section.
///
/// The search box used to filter only the category names, which meant typing
/// "音质" or "桌面歌词" returned nothing. Every meaningful control now has an
/// entry so the search box can jump straight to its row.
class SettingsSearchEntry {
  const SettingsSearchEntry({
    required this.id,
    required this.section,
    required this.title,
    required this.subtitle,
    this.keywords = const [],
    this.windowsOnly = false,
    this.androidOnly = false,
    this.desktopOnly = false,
  });

  final String id;
  final SettingsSection section;
  final String title;
  final String subtitle;
  final List<String> keywords;
  final bool windowsOnly;
  final bool androidOnly;
  final bool desktopOnly;

  bool get available {
    if (windowsOnly && !Platform.isWindows) return false;
    if (androidOnly && !Platform.isAndroid) return false;
    if (desktopOnly &&
        !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      return false;
    }
    return true;
  }
}

const List<SettingsSearchEntry> kSettingsSearchEntries = [
  SettingsSearchEntry(
    id: 'theme',
    section: SettingsSection.general,
    title: '主题与外观',
    subtitle: '跟随系统、浅色或深色',
    keywords: [
      '主题',
      '外观',
      'theme',
      '深色',
      'dark',
      '浅色',
      'light',
      '跟随系统',
      'system',
      '颜色',
    ],
  ),
  SettingsSearchEntry(
    id: 'accent_cover',
    section: SettingsSection.general,
    title: '强调色跟随封面',
    subtitle: '播放时从专辑封面提取主色',
    keywords: ['强调色', '封面', '配色', 'accent', 'cover', '颜色'],
  ),
  SettingsSearchEntry(
    id: 'tap_song_player',
    section: SettingsSection.general,
    title: '点歌后进入播放页',
    subtitle: '点击歌曲后是否打开播放页',
    keywords: ['点歌', '播放页', '交互', 'tap', 'player', '点击'],
  ),
  SettingsSearchEntry(
    id: 'backup',
    section: SettingsSection.general,
    title: '数据备份与恢复',
    subtitle: '导出或合并恢复歌单、收藏、设置与听歌记录',
    keywords: [
      '备份',
      '恢复',
      '导出',
      '导入',
      '迁移',
      '换机',
      'backup',
      'restore',
      'export',
      'import',
    ],
  ),
  SettingsSearchEntry(
    id: 'loudness_mode',
    section: SettingsSection.playback,
    title: '响度归一化',
    subtitle: '关闭、按曲目或按专辑',
    keywords: [
      '响度',
      '归一化',
      '音量',
      'loudness',
      'lufs',
      'normalize',
      'album',
      'track',
    ],
  ),
  SettingsSearchEntry(
    id: 'loudness_target',
    section: SettingsSection.playback,
    title: '目标响度',
    subtitle: '-18 至 -12 LUFS',
    keywords: ['响度', '目标', 'lufs', 'target', '音量', 'volume'],
  ),
  SettingsSearchEntry(
    id: 'equalizer',
    section: SettingsSection.playback,
    title: '均衡器',
    subtitle: '音效预设与十段自定义调节',
    keywords: ['均衡器', '音效', 'eq', 'equalizer', '预设', '低音', '摇滚', '流行', '自定义'],
  ),
  SettingsSearchEntry(
    id: 'crossfade',
    section: SettingsSection.playback,
    title: '曲尾衔接',
    subtitle: '交叉淡入淡出与无缝播放',
    keywords: ['交叉', '淡入淡出', '无缝', '续播', 'crossfade', 'gapless', '衔接'],
  ),
  SettingsSearchEntry(
    id: 'sleep_timer',
    section: SettingsSection.playback,
    title: '定时关闭',
    subtitle: '15 分钟后、本曲结束后暂停',
    keywords: ['定时', '关闭', '睡眠', 'sleep', 'timer', '停止播放'],
  ),
  SettingsSearchEntry(
    id: 'enabled_sources',
    section: SettingsSection.sources,
    title: '启用的音源',
    subtitle: '启用、关闭并调整音源顺序',
    keywords: ['音源', 'source', '启用', '顺序', '优先级'],
  ),
  SettingsSearchEntry(
    id: 'accounts',
    section: SettingsSection.accounts,
    title: '账号与登录',
    subtitle: '扫码登录、Cookie 与退出登录',
    keywords: ['账号', '登录', '扫码', 'cookie', 'account', 'login', '会员', '微信'],
  ),
  SettingsSearchEntry(
    id: 'clear_accounts',
    section: SettingsSection.accounts,
    title: '清除全部登录状态',
    subtitle: '删除所有平台的 Cookie',
    keywords: ['清除', '退出', '登录', 'cookie', 'logout', '删除'],
  ),
  SettingsSearchEntry(
    id: 'download_dir',
    section: SettingsSection.library,
    title: '下载目录',
    subtitle: '新下载保存到哪里，同时作为曲库扫描目录',
    keywords: [
      '下载',
      '目录',
      '文件夹',
      'download',
      'directory',
      'folder',
      '路径',
      '存储',
    ],
  ),
  SettingsSearchEntry(
    id: 'download_quality',
    section: SettingsSection.library,
    title: '下载音质',
    subtitle: '优先下载最佳音质、高品质或无陨音乐',
    keywords: [
      '音质',
      '下载',
      '无损',
      'flac',
      '320',
      'quality',
      'lossless',
      'high',
      '码率',
    ],
  ),
  SettingsSearchEntry(
    id: 'download_tier',
    section: SettingsSection.library,
    title: '默认下载版本',
    subtitle: '记住某个平台的具体音频档位与格式，下载时优先使用',
    keywords: ['下载版本', '档位', 'ogg', 'kbps', 'tier', 'download', 'version'],
  ),
  SettingsSearchEntry(
    id: 'filename_template',
    section: SettingsSection.library,
    title: '文件命名',
    subtitle: '{artist} · {name} 等变量模板',
    keywords: ['命名', '文件名', '模板', 'naming', 'filename', 'template', '变量'],
  ),
  SettingsSearchEntry(
    id: 'lyrics_cache',
    section: SettingsSection.library,
    title: '保存歌词与封面',
    subtitle: '缓存到应用数据目录，离线也能看',
    keywords: ['歌词', '封面', '缓存', 'lyrics', 'cover', 'cache', '离线'],
  ),
  SettingsSearchEntry(
    id: 'export_assets',
    section: SettingsSection.library,
    title: '同时导出到音乐目录',
    subtitle: '在音乐目录保留 .lrc 与 .cover 文件',
    keywords: ['导出', '歌词', '封面', 'lrc', 'cover', 'export', '音乐目录'],
  ),
  SettingsSearchEntry(
    id: 'music_dirs',
    section: SettingsSection.library,
    title: '本地音乐库与扫描目录',
    subtitle: '添加自定义目录并重新扫描',
    keywords: [
      '本地',
      '音乐库',
      '扫描',
      '目录',
      '文件夹',
      'library',
      'scan',
      'rescan',
      '曲库',
    ],
  ),
  SettingsSearchEntry(
    id: 'autolaunch',
    section: SettingsSection.system,
    title: '开机自动启动',
    subtitle: '登录 Windows 后在后台运行',
    keywords: ['开机', '自启', '启动', 'autolaunch', 'startup', 'windows'],
    windowsOnly: true,
  ),
  SettingsSearchEntry(
    id: 'desktop_lyrics',
    section: SettingsSection.system,
    title: '桌面歌词',
    subtitle: '屏幕底部悬浮显示当前歌词行',
    keywords: ['桌面歌词', '悬浮', '歌词', 'desktop', 'lyrics'],
    windowsOnly: true,
  ),
  SettingsSearchEntry(
    id: 'shortcuts',
    section: SettingsSection.system,
    title: '键盘快捷键',
    subtitle: '查看全部快捷键与全局按键',
    keywords: ['快捷键', '键盘', '按键', 'shortcut', 'keyboard', 'f1', 'f11'],
    desktopOnly: true,
  ),
  SettingsSearchEntry(
    id: 'notifications',
    section: SettingsSection.system,
    title: '播放通知',
    subtitle: '通知权限、渠道与测试通知',
    keywords: ['通知', '权限', 'notification', 'channel', '测试'],
    androidOnly: true,
  ),
  SettingsSearchEntry(
    id: 'core_address',
    section: SettingsSection.system,
    title: '本地核心与数据目录',
    subtitle: '查看并复制本地服务地址与数据路径',
    keywords: [
      '核心',
      '服务',
      '地址',
      '数据目录',
      '端口',
      'core',
      'api',
      'data',
      'diagnostics',
      '诊断',
    ],
  ),
  SettingsSearchEntry(
    id: 'update_check',
    section: SettingsSection.about,
    title: '检查更新',
    subtitle: '下载并安装新版本',
    keywords: ['更新', '升级', '版本', 'update', 'version', '检查'],
  ),
  SettingsSearchEntry(
    id: 'auto_update',
    section: SettingsSection.about,
    title: '启动时检查更新',
    subtitle: '每天最多检查一次',
    keywords: ['更新', '启动', '自动', 'update', 'auto', 'check'],
  ),
  SettingsSearchEntry(
    id: 'links',
    section: SettingsSection.about,
    title: 'GitHub 仓库、问题反馈与版本发布',
    subtitle: '开源地址与更新日志',
    keywords: [
      'github',
      '仓库',
      '反馈',
      '问题',
      '版本',
      'release',
      'repo',
      'issue',
      'bug',
    ],
  ),
  SettingsSearchEntry(
    id: 'licenses',
    section: SettingsSection.about,
    title: '开源许可与第三方许可',
    subtitle: 'AGPL-3.0 与依赖许可',
    keywords: ['许可', '开源', 'license', 'agpl', '第三方', '依赖', 'star'],
  ),
];

/// Window between a search result tap and the section scroll. Public so tests
/// can pump deterministically without waiting on wall-clock delays.
const Duration kSettingsJumpDelay = Duration(milliseconds: 60);

/// Finds settings entries matching [query]. Every whitespace-separated token
/// must appear in the title, subtitle, section label or keywords. Title hits
/// rank before secondary matches and original order is stable otherwise.
List<SettingsSearchEntry> searchSettingsEntries(String query) {
  final tokens = query
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return const [];
  final full = tokens.join(' ');
  final hits = <(int, int, SettingsSearchEntry)>[];
  for (var i = 0; i < kSettingsSearchEntries.length; i++) {
    final entry = kSettingsSearchEntries[i];
    if (!entry.available) continue;
    final title = entry.title.toLowerCase();
    final haystack = [
      title,
      entry.subtitle.toLowerCase(),
      entry.section.label.toLowerCase(),
      ...entry.keywords.map((word) => word.toLowerCase()),
    ].join(' ');
    if (!tokens.every(haystack.contains)) continue;
    final rank = title == full || title.contains(full)
        ? 0
        : entry.keywords.any((word) => word.toLowerCase() == full)
        ? 1
        : 2;
    hits.add((rank, i, entry));
  }
  hits.sort((a, b) {
    final byRank = a.$1.compareTo(b.$1);
    return byRank != 0 ? byRank : a.$2.compareTo(b.$2);
  });
  return [for (final hit in hits) hit.$3];
}

/// Stable global keys for scrolling to a search hit after switching section.
abstract final class SettingsAnchors {
  static final Map<String, GlobalKey> _keys = {};

  static GlobalKey keyFor(String id) =>
      _keys.putIfAbsent(id, () => GlobalKey(debugLabel: 'settings-$id'));
}

/// Wraps a settings row or card so search can scroll straight to it.
class SettingsAnchor extends StatelessWidget {
  const SettingsAnchor({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(key: SettingsAnchors.keyFor(id), child: child);
  }
}

/// Lets other pages deep-link into a settings category (the 我 page sends the
/// user to 关于与更新, for example).
abstract final class SettingsNavigation {
  static final ValueNotifier<SettingsSection?> request =
      ValueNotifier<SettingsSection?>(null);

  static void open(SettingsSection section) => request.value = section;
}
