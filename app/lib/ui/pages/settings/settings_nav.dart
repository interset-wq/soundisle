import 'package:flutter/material.dart';

/// One entry of the settings category column.
enum SettingsSection {
  general('通用', Icons.tune_rounded),
  playback('播放', Icons.equalizer_rounded),
  sources('音源与账号', Icons.public_rounded),
  library('音乐库与下载', Icons.folder_rounded),
  agent('Agent 接入', Icons.smart_toy_rounded),
  desktop('桌面', Icons.keyboard_rounded),
  about('关于与更新', Icons.info_outline_rounded);

  const SettingsSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Categories are shown in three groups, matching the design doc.
const Map<String, List<SettingsSection>> kSettingsGroups = {
  '个人': [SettingsSection.general, SettingsSection.playback],
  '内容': [
    SettingsSection.sources,
    SettingsSection.library,
    SettingsSection.agent,
  ],
  '系统': [SettingsSection.desktop, SettingsSection.about],
};

/// Extra words the search box accepts for a category.
///
/// The category labels are short ("播放", "通用"), so a user typing "音量" or
/// "volume" would otherwise get nothing. Only words that genuinely name a row
/// inside the category belong here.
const Map<SettingsSection, List<String>> kSettingsSectionKeywords = {
  SettingsSection.general: ['主题', 'theme', '深色', 'dark', '浅色', 'light', '点歌', '界面', '外观'],
  SettingsSection.playback: ['音量', 'volume', '响度', 'loudness', 'lufs', '归一化', 'normalize', '均衡'],
  SettingsSection.sources: ['音源', 'source', '账号', 'cookie', '登录', 'login', '会员', '平台'],
  SettingsSection.library: ['下载', 'download', '目录', 'directory', '命名', 'naming', '歌词', 'lyric', '封面', 'cover', '扫描', 'scan', '缓存', 'cache'],
  SettingsSection.agent: ['mcp', 'cli', '命令行', 'skill', 'agent', '接入', '提示词', 'prompt'],
  SettingsSection.desktop: ['快捷键', 'shortcut', '键盘', 'keyboard', '全屏', 'fullscreen'],
  SettingsSection.about: ['版本', 'version', '更新', 'update', '通知', 'notification', '诊断', 'diagnostics', '许可', 'license', '开源'],
};

/// Lets the deck's Agent button open settings directly on one category.
///
/// The sidebar entry stays visible on every page (that is deliberate), but it
/// no longer opens a transient dialog: it switches to this page instead.
abstract final class SettingsNavigation {
  static final ValueNotifier<SettingsSection?> request =
      ValueNotifier<SettingsSection?>(null);

  static void open(SettingsSection section) => request.value = section;
}