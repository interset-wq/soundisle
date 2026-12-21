import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_state.dart';
import '../../core/local_grouping.dart';
import '../../core/models.dart';
import '../../core/platform_actions.dart';
import '../../core/player_controller.dart';
import '../../core/storage_bridge.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/cover_art.dart';
import '../widgets/common.dart';
import '../widgets/m3u_export.dart';
import '../widgets/m3u_import.dart';
import '../widgets/pills.dart';
import '../widgets/download_tile.dart';
import '../widgets/local_toolbox_sheet.dart';
import '../widgets/song_table.dart';
import '../widgets/media_cards.dart';
import '../widgets/song_tile.dart';
import 'collection_page.dart';
import 'duplicates_page.dart';
import 'history_page.dart';

part 'library_page.widgets.dart';
part 'library_page.local.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.onOpenSearch});

  final VoidCallback onOpenSearch;

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController = TabController(
    length: 4,
    vsync: this,
  );

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final favoriteCount = app.favorites?.songs.length ?? 0;
    final desktop = MediaQuery.sizeOf(context).width >= AppBreakpoints.desktop;
    final wide = usesDesktopShell(context);
    final tabs = _tabs(app, favoriteCount, desktop: desktop, segmented: wide);
    return Scaffold(
      // The app shell's Scaffold already resizes for the keyboard; letting
      // this nested Scaffold apply viewInsets again shrinks the body a second
      // time and leaves a blank area covering the content.
      resizeToAvoidBottomInset: false,
      // The wide shell already prints the destination in its top bar, so the
      // library draws its own heading instead of a second AppBar. The phone
      // shell gets the same large-title collapsing header as the other tabs.
      body: wide
          ? ContentFrame(
              maxWidth: kHomeMaxWidth,
              child: Column(
                children: [
                  _wideHeader(app, tabs),
                  Expanded(
                    child: TabBarView(
                      controller: _tabController,
                      children: [
                        _LocalTab(onOpenSearch: widget.onOpenSearch),
                        _FavoritesTab(onOpenSearch: widget.onOpenSearch),
                        _CollectionsTab(onOpenSearch: widget.onOpenSearch),
                        _DownloadsTab(onOpenSearch: widget.onOpenSearch),
                      ],
                    ),
                  ),
                ],
              ),
            )
          : NestedScrollView(
              // 榜单/歌单是顶层单滚动流，header 天然跟随内容收起；这里四个
              // 子 tab 各有自己的滚动体，必须交给 NestedScrollView 统一协调，
              // 否则内层吃掉滚动手势，大标题永远收不起来。
              headerSliverBuilder: (context, innerBoxIsScrolled) => [
                PageHeaderBar(
                  title: '我的',
                  actions: [
                    IconButton(
                      tooltip: '收听记录',
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const HistoryPage()),
                      ),
                      icon: const Icon(Icons.history_rounded),
                    ),
                    IconButton(
                      tooltip: '搜索',
                      onPressed: widget.onOpenSearch,
                      icon: const Icon(Icons.search_rounded),
                    ),
                    const SizedBox(width: 6),
                  ],
                  // Keep the tab strip as its own pinned sliver so it stays
                  // fixed under the standard header while content scrolls.
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _TabStripDelegate(tabs),
                ),
              ],
              body: ContentFrame(
                maxWidth: kHomeMaxWidth,
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _LocalTab(onOpenSearch: widget.onOpenSearch),
                    _FavoritesTab(onOpenSearch: widget.onOpenSearch),
                    _CollectionsTab(onOpenSearch: widget.onOpenSearch),
                    _DownloadsTab(onOpenSearch: widget.onOpenSearch),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _wideHeader(AppState app, Widget tabs) {
    final stats = [
      '${app.localSongs.length} 首本地歌曲',
      '${app.favorites?.songs.length ?? 0} 首喜欢',
      '${app.collections.length} 个歌单',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MY ISLAND  ·  我的岛',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.5,
                        color: AppColors.accent.withValues(alpha: 0.9),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      '我的音乐',
                      style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      stats,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: context.neutral(0.46),
                      ),
                    ),
                  ],
                ),
              ),
              // 最近播放 lost its home-page card, so it lives here next to the
              // library tabs on desktop.
              IconButton(
                tooltip: '最近播放',
                visualDensity: VisualDensity.compact,
                onPressed: () => Navigator.of(
                  context,
                ).push(MaterialPageRoute(builder: (_) => const HistoryPage())),
                icon: Icon(
                  Icons.history_rounded,
                  size: 19,
                  color: context.neutral(0.55),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Align(alignment: Alignment.centerLeft, child: tabs),
        ],
      ),
    );
  }

  /// Tabs are a segmented control in the wide shell and an underlined tab row
  /// on narrow windows.
  Widget _tabs(
    AppState app,
    int favoriteCount, {
    required bool desktop,
    required bool segmented,
  }) {
    return TabBar(
      controller: _tabController,
      // Segments hug their labels; the narrow tab row scrolls on phones.
      isScrollable: segmented ? true : !desktop,
      tabAlignment: segmented
          ? TabAlignment.start
          : (desktop ? TabAlignment.fill : TabAlignment.start),
      indicatorSize: segmented
          ? TabBarIndicatorSize.tab
          : TabBarIndicatorSize.label,
      indicator: segmented
          ? BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(AppRadius.pill),
            )
          : BoxDecoration(
              color: AppColors.accent,
              borderRadius: BorderRadius.circular(AppRadius.pill),
            ),
      indicatorPadding: segmented
          ? const EdgeInsets.symmetric(horizontal: 2)
          : const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      splashFactory: segmented ? NoSplash.splashFactory : null,
      overlayColor: segmented
          ? const WidgetStatePropertyAll(Colors.transparent)
          : null,
      dividerColor: Colors.transparent,
      labelColor: segmented
          ? AppColors.accent
          : Theme.of(context).colorScheme.surface,
      unselectedLabelColor: context.neutral(segmented ? 0.48 : 0.45),
      labelStyle: TextStyle(
        fontSize: segmented ? 12.5 : 13,
        fontWeight: FontWeight.w700,
      ),
      unselectedLabelStyle: TextStyle(
        fontSize: segmented ? 12.5 : 13,
        fontWeight: FontWeight.w500,
      ),
      labelPadding: segmented
          ? const EdgeInsets.symmetric(horizontal: 16)
          : null,
      tabs: [
        Tab(height: segmented ? 34 : null, text: '本地 ${app.localSongs.length}'),
        Tab(height: segmented ? 34 : null, text: '喜欢 $favoriteCount'),
        Tab(
          height: segmented ? 34 : null,
          text: '歌单 ${app.collections.length}',
        ),
        Tab(height: segmented ? 34 : null, text: '下载'),
      ],
    );
  }
}
