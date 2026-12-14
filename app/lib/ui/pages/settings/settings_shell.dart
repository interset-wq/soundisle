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
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    SettingsNavigation.request.addListener(_handleExternalRequest);
  }

  @override
  void dispose() {
    SettingsNavigation.request.removeListener(_handleExternalRequest);
    _scroll.dispose();
    _search.dispose();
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
    if (_query.isNotEmpty) {
      _search.clear();
      setState(() => _query = '');
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Measure the page, not the window: the docked queue steals 340px, so a
    // wide window can still leave this page too narrow for a nav column.
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= kSettingsNavBreakpoint;
        return Scaffold(
          appBar: wide
              ? null
              : AppBar(
                  title: const Text(
                    '设置',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
          body: SafeArea(
            top: wide,
            child: wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(width: kSettingsNavWidth, child: _nav()),
                      VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: context.subtleBorder,
                      ),
                      Expanded(child: _content(wide: true)),
                    ],
                  )
                : Column(
                    children: [
                      _searchField(),
                      _tabStrip(),
                      Expanded(child: _content(wide: false)),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Widget _nav() {
    final hits = _hits;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchField(),
        Expanded(
          child: hits == null
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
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
                )
              : hits.isEmpty
              ? Center(
                  child: Text(
                    '没有匹配的设置',
                    style: TextStyle(fontSize: 12, color: context.neutral(0.3)),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                  children: [
                    for (final section in hits)
                      SettingsNavItem(
                        icon: section.icon,
                        label: section.label,
                        selected: section == _section,
                        onTap: () => _select(section),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  /// Typing narrows the nav; if the open category is no longer in the results
  /// the page jumps to the first hit, otherwise the chips and the content
  /// disagree (one chip "播放" while the body still shows "通用").
  void _applyQuery(String value) {
    setState(() {
      _query = value;
      final hits = _hits;
      if (hits != null && hits.isNotEmpty && !hits.contains(_section)) {
        _section = hits.first;
      }
    });
  }

  /// Matched categories, or null when the box is empty (show the normal nav).
  ///
  /// Matching is `contains`, not fuzzy: the vocabulary is small enough that a
  /// substring hit is what the user meant, and it keeps the ranking predictable.
  List<SettingsSection>? get _hits {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return null;
    return [
      for (final entry in _visibleGroups.entries)
        for (final section in entry.value)
          if (section.label.toLowerCase().contains(q) ||
              (kSettingsSectionKeywords[section] ?? const []).any(
                (word) => word.toLowerCase().contains(q),
              ))
            section,
    ];
  }

  Widget _searchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: SizedBox(
        height: 34,
        child: TextField(
          controller: _search,
          onChanged: _applyQuery,
          style: const TextStyle(fontSize: 12.5),
          cursorHeight: 14,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: context.subtleFill,
            hintText: '搜索设置',
            hintStyle: TextStyle(fontSize: 12.5, color: context.neutral(0.28)),
            contentPadding: const EdgeInsets.symmetric(vertical: 9),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 16,
              color: context.neutral(0.32),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 32),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: context.neutral(0.4),
                    ),
                    splashRadius: 12,
                    onPressed: () {
                      _search.clear();
                      setState(() => _query = '');
                    },
                  ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 30,
              minHeight: 30,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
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
    // Chips follow the search box on narrow layouts, so the same query filters
    // here instead of only in the nav column.
    final sections = _hits ?? [
      for (final entry in _visibleGroups.entries) ...entry.value,
    ];
    if (sections.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
        child: Text(
          '没有匹配的设置',
          style: TextStyle(fontSize: 12.5, color: context.neutral(0.3)),
        ),
      );
    }
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        children: [
          for (final section in sections)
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
        // Centre the capped column: with the queue dock closed a wide window
        // leaves ~600px of empty space on the right when this sticks left.
        alignment: Alignment.topCenter,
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