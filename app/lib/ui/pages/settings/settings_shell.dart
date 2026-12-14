import 'dart:io';

import 'package:flutter/material.dart';

import '../../theme.dart';
import 'about_section.dart';
import 'agent_section.dart';
import 'general_section.dart';
import 'library_section.dart';
import 'playback_section.dart';
import 'settings_nav.dart';
import 'settings_widgets.dart';
import 'sources_section.dart';

/// 设置页：分类导航 + 单页内容。
///
/// Wide windows get the 196px category column; narrow windows turn it into a
/// horizontal strip. The sections themselves only render content, so the same
/// widget works in both layouts.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  SettingsSection _section = SettingsSection.general;
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    SettingsNavigation.request.addListener(_handleExternalRequest);
  }

  @override
  void dispose() {
    SettingsNavigation.request.removeListener(_handleExternalRequest);
    _scroll.dispose();
    super.dispose();
  }

  /// The deck's Agent button asks for the Agent category; the request is
  /// consumed so revisiting the page keeps whatever the user last chose.
  void _handleExternalRequest() {
    final request = SettingsNavigation.request.value;
    if (request == null) return;
    SettingsNavigation.request.value = null;
    if (mounted) _select(request);
  }

  void _select(SettingsSection section) {
    if (section == _section) return;
    setState(() => _section = section);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    return Scaffold(
      appBar: wide
          ? null
          : AppBar(
              title: const Text('设置', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
      body: SafeArea(
        top: wide,
        child: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: kSettingsNavWidth, child: _nav()),
                  VerticalDivider(width: 1, thickness: 1, color: context.subtleBorder),
                  Expanded(child: _content(wide: true)),
                ],
              )
            : Column(
                children: [
                  _tabStrip(),
                  Expanded(child: _content(wide: false)),
                ],
              ),
      ),
    );
  }

  Widget _nav() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 16),
      children: [
        for (final entry in _visibleGroups.entries) ...[
          SettingsNavGroupLabel(entry.key),
          for (final section in entry.value)
            SettingsNavItem(
              icon: section.icon,
              label: section.label,
              selected: section == _section,
              onTap: () => _select(section),
            ),
        ],
      ],
    );
  }

  /// 桌面 category is meaningless on phones, where there is no hardware
  /// keyboard or window chrome.
  bool get _showsDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  Map<String, List<SettingsSection>> get _visibleGroups {
    if (_showsDesktop) return kSettingsGroups;
    return {
      for (final entry in kSettingsGroups.entries)
        entry.key: entry.value.where((e) => e != SettingsSection.desktop).toList(),
    };
  }

  Widget _tabStrip() {
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        children: [
          for (final entry in _visibleGroups.entries)
            for (final section in entry.value)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: SettingsChip(
                  label: section.label,
                  selected: section == _section,
                  onTap: () => _select(section),
                ),
              ),
        ],
      ),
    );
  }

  Widget _content({required bool wide}) {
    return SingleChildScrollView(
      controller: _scroll,
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(wide ? 26 : 16, wide ? 20 : 12, wide ? 26 : 16, 120),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kSettingsMaxContent),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (wide)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(
                    '设置 · ${_section.label}',
                    style: TextStyle(
                      fontSize: 11.5,
                      letterSpacing: 0.3,
                      color: context.neutral(0.38),
                    ),
                  ),
                ),
              _buildSection(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSection() {
    if (!_showsDesktop && _section == SettingsSection.desktop) {
      return const GeneralSection();
    }
    return switch (_section) {
      SettingsSection.general => const GeneralSection(),
      SettingsSection.playback => const PlaybackSection(),
      SettingsSection.sources => const SourcesSection(),
      SettingsSection.library => const LibrarySection(),
      SettingsSection.agent => const AgentSection(),
      SettingsSection.desktop => const DesktopSection(),
      SettingsSection.about => const AboutSection(),
    };
  }
}