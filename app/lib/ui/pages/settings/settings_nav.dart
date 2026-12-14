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

/// Lets the deck's Agent button open settings directly on one category.
///
/// The sidebar entry stays visible on every page (that is deliberate), but it
/// no longer opens a transient dialog: it switches to this page instead.
abstract final class SettingsNavigation {
  static final ValueNotifier<SettingsSection?> request =
      ValueNotifier<SettingsSection?>(null);

  static void open(SettingsSection section) => request.value = section;
}