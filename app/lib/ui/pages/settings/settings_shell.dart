import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../widgets/common.dart';
import 'about_section.dart';
import 'general_section.dart';
import 'library_section.dart';
import 'playback_section.dart';
import 'settings_nav.dart';
import 'settings_widgets.dart';
import 'sources_section.dart';
import 'accounts_section.dart';
import 'system_section.dart';

/// 设置页：分类导航 + 单页内容，支持按具体设置项搜索并跳转。
///
/// Wide windows get the 236px category column; narrow windows turn it into a
/// horizontal strip. The sections themselves only render content, so the same
/// widget works in both layouts.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.onOpenSearch});

  /// Opens the search page; null hides the top-right search icon.
  final VoidCallback? onOpenSearch;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  SettingsSection _section = SettingsSection.general;

  /// Phone layouts show the category catalog first and one section after it,
  /// instead of a chip strip over the content.
  bool _sectionOpen = false;
  final ScrollController _scroll = ScrollController();
  final ScrollController _pageScroll = ScrollController();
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
    _pageScroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// Another page asked for a category; the request is consumed so revisiting
  /// the page keeps whatever the user last chose.
  void _handleExternalRequest() {
    final request = SettingsNavigation.request.value;
    if (request == null) return;
    SettingsNavigation.request.value = null;
    if (mounted) _select(request);
  }

  bool get _searching => _query.trim().isNotEmpty;

  List<SettingsSearchEntry> get _results => searchSettingsEntries(_query);

  void _select(SettingsSection section) {
    final hadQuery = _query.isNotEmpty;
    // On phones the catalog is the first level: even the already-selected
    // section must open when its tile is tapped.
    if (section == _section && !hadQuery && _sectionOpen) return;
    if (hadQuery) _search.clear();
    setState(() {
      _section = section;
      _sectionOpen = true;
      _query = '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_pageScroll.hasClients) _pageScroll.jumpTo(0);
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _applyQuery(String value) {
    setState(() => _query = value);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      if (_pageScroll.hasClients) _pageScroll.jumpTo(0);
    });
  }

  void _clearSearch() {
    _search.clear();
    _applyQuery('');
  }

  /// Jumps from a search result to the matching section and scrolls its row
  /// into view once the section has laid out.
  void _openResult(SettingsSearchEntry entry) {
    final duration = AppMotion.resolve(context, AppMotion.slow);
    _search.clear();
    setState(() {
      _query = '';
      _section = entry.section;
      _sectionOpen = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(kSettingsJumpDelay);
      if (!mounted) return;
      final target = SettingsAnchors.keyFor(entry.id).currentContext;
      if (target == null) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          duration: duration,
          curve: AppMotion.curve,
          alignment: 0.08,
        ),
      );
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
          // Keyboard insets are handled by the outer app shell Scaffold.
          resizeToAvoidBottomInset: false,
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
                      Expanded(
                        child: _searching
                            ? _wideSearchResults()
                            : _wideContent(),
                      ),
                    ],
                  )
                // 窄屏：分类列表就是一级菜单，选中后进入单个分类，
                // 不再用横向 chip 条压在内容上。
                : CustomScrollView(
                    controller: _pageScroll,
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    slivers: [
                      if (_sectionOpen && !_searching)
                        PageHeaderBar(
                          // The section title lives in the header on phones;
                          // the sections drop their own heading (see
                          // SettingsPaneScope).
                          title: _section.label,
                          leading: IconButton(
                            tooltip: '返回设置分类',
                            onPressed: () =>
                                setState(() => _sectionOpen = false),
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              size: 20,
                            ),
                          ),
                        )
                      else
                        PageHeaderBar(
                          title: '设置',
                          actions: [
                            if (widget.onOpenSearch != null)
                              IconButton(
                                tooltip: '搜索',
                                onPressed: widget.onOpenSearch,
                                icon: const Icon(
                                  Icons.search_rounded,
                                  size: 21,
                                ),
                              ),
                            const SizedBox(width: 4),
                          ],
                        ),
                      SliverToBoxAdapter(child: _searchField(compact: false)),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 120),
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: kSettingsMaxContent,
                              ),
                              child: _searching
                                  ? _resultsBody()
                                  : _sectionOpen
                                  ? SettingsPaneScope(
                                      compact: true,
                                      child: _buildSection(),
                                    )
                                  : _catalog(),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Widget _nav() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _searchField(compact: true),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 16),
            children: [
              for (final entry in kSettingsGroups.entries) ...[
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
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: Row(
            children: [
              Icon(
                Icons.cloud_done_outlined,
                size: 14,
                color: context.neutral(0.34),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '更改会即时保存',
                  style: TextStyle(fontSize: 11, color: context.neutral(0.38)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _searchField({required bool compact}) {
    final scheme = Theme.of(context).colorScheme;
    final accent = AppColors.accent;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 12 : 16,
        compact ? 12 : 8,
        compact ? 12 : 16,
        10,
      ),
      child: SizedBox(
        height: compact ? 38 : 42,
        child: TextField(
          controller: _search,
          onChanged: _applyQuery,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 13),
          cursorHeight: 15,
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: scheme.surfaceContainer,
            hintText: compact ? '搜索设置' : '搜索设置项，例如“音质”“主题”',
            hintStyle: TextStyle(fontSize: 12.5, color: context.neutral(0.38)),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            prefixIcon: Icon(
              Icons.search_rounded,
              size: 18,
              color: context.neutral(0.42),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 38),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: '清除搜索',
                    icon: Icon(
                      Icons.close_rounded,
                      size: 16,
                      color: context.neutral(0.45),
                    ),
                    onPressed: _clearSearch,
                  ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 34,
              minHeight: 34,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide(color: context.subtleBorder),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide(
                color: accent.withValues(alpha: 0.8),
                width: 1.4,
              ),
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide.none,
            ),
          ),
        ),
      ),
    );
  }

  /// Phone first-level menu: grouped category cards with a short summary of
  /// what lives inside each section.
  Widget _catalog() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final group in kSettingsGroups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 14, 6, 8),
            child: Text(
              group.key,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color: context.neutral(0.4),
              ),
            ),
          ),
          for (final section in group.value)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _SettingsCatalogTile(
                section: section,
                onTap: () => _select(section),
              ),
            ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 14, 6, 0),
          child: Row(
            children: [
              Icon(
                Icons.cloud_done_outlined,
                size: 14,
                color: context.neutral(0.34),
              ),
              const SizedBox(width: 6),
              Text(
                '更改会即时保存',
                style: TextStyle(fontSize: 11, color: context.neutral(0.38)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _wideContent() {
    return SingleChildScrollView(
      controller: _scroll,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(30, 22, 30, 120),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kSettingsMaxContent),
          child: _buildSection(),
        ),
      ),
    );
  }

  Widget _wideSearchResults() {
    return SingleChildScrollView(
      controller: _scroll,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(30, 22, 30, 120),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kSettingsMaxContent),
          child: _resultsBody(),
        ),
      ),
    );
  }

  Widget _resultsBody() {
    final results = _results;
    if (results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 28),
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 34, 24, 30),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(color: context.subtleBorder),
          ),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.search_off_rounded,
                  size: 26,
                  color: AppColors.accent,
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '没有找到匹配的设置',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                '换个关键词试试，例如“主题”“音质”或“更新”。',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.5,
                  color: context.neutral(0.48),
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: _clearSearch,
                child: const Text('清除搜索'),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '找到 ${results.length} 项设置',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SettingsActionButton(
                label: '清除搜索',
                icon: Icons.close_rounded,
                onPressed: _clearSearch,
              ),
            ],
          ),
        ),
        for (var i = 0; i < results.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _SearchResultTile(
            entry: results[i],
            onTap: () => _openResult(results[i]),
          ),
        ],
      ],
    );
  }

  Widget _buildSection() {
    return switch (_section) {
      SettingsSection.general => const GeneralSection(),
      SettingsSection.playback => const PlaybackSection(),
      SettingsSection.sources => const SourcesSection(),
      SettingsSection.accounts => const AccountsSection(),
      SettingsSection.library => const LibrarySection(),
      SettingsSection.system => const SystemSection(),
      SettingsSection.about => const AboutSection(),
    };
  }
}

class _SearchResultTile extends StatelessWidget {
  const _SearchResultTile({required this.entry, required this.onTap});

  final SettingsSearchEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: context.subtleBorder),
      ),
      child: InkWell(
        onTap: onTap,
        hoverColor: scheme.primary.withValues(alpha: 0.045),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              SettingsGlyph(icon: entry.section.icon, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${entry.section.label} · ${entry.subtitle}',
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
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: context.neutral(0.32),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 设置页窄屏的分类条：钉在 PageHeaderBar 下方的固定高度 sliver。

/// One category row in the phone settings catalog.
class _SettingsCatalogTile extends StatelessWidget {
  const _SettingsCatalogTile({required this.section, required this.onTap});

  final SettingsSection section;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: context.subtleBorder),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          child: Row(
            children: [
              SettingsGlyph(icon: section.icon, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      section.label,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      section.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.neutral(0.48),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: context.neutral(0.32),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
