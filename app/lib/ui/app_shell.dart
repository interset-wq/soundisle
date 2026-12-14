import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/platform_actions.dart';
import 'pages/home_page.dart';
import 'pages/library_page.dart';
import 'pages/me_page.dart';
import 'pages/player_page.dart';
import 'pages/search_page.dart';
import 'pages/settings/settings_nav.dart';
import 'pages/settings/settings_shell.dart';
import 'responsive.dart';
import 'shell_navigation.dart';
import 'widgets/app_sidebar.dart';
import 'widgets/desktop_player_bar.dart';
import 'widgets/desktop_shortcuts.dart';
import 'widgets/mini_player.dart';
import 'widgets/play_queue_panel.dart';
import 'widgets/shell_top_bar.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  /// Phone bottom bar order, as indices into [_pages]: 曲库第二，设置退到「我的」。
  /// Kept as a mapping instead of reordering [_pages] so the desktop rail and
  /// every `_select(n)` call site keep their meaning.
  static const List<int> _phoneTabs = [0, 2, 1, 4];

  final GlobalKey<SearchPageState> _searchKey = GlobalKey<SearchPageState>();
  final GlobalKey<NavigatorState> _contentNavigatorKey =
      GlobalKey<NavigatorState>();
  final ValueNotifier<int> _index = ValueNotifier<int>(0);
  final GlobalKey<ShellTopBarState> _topBarKey = GlobalKey<ShellTopBarState>();

  /// Route depth of the content navigator, so the header can grey out its back
  /// chevron when there is nothing to pop.
  final ValueNotifier<int> _navDepth = ValueNotifier<int>(0);
  late final NavigatorObserver _depthObserver =
      _ContentDepth((depth) => _navDepth.value = depth);

  late final List<Widget> _pages = <Widget>[
    HomePage(onOpenSearch: _openSearch, onOpenLibrary: () => _select(2)),
    SearchPage(key: _searchKey, showBack: false),
    LibraryPage(onOpenSearch: _openSearch),
    const SettingsPage(),
    // Phone-only: the bottom bar would otherwise spend a tab on 设置, which is
    // a low-frequency entry next to the library.
    const MePage(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _index.dispose();
    _navDepth.dispose();
    super.dispose();
  }

  /// Desktop users often add files from the file manager and switch back.
  /// Refresh then, but throttle so alt-tabbing does not rescan every time.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted || state != AppLifecycleState.resumed) return;
    final app = context.read<AppState>();
    if (!app.ready) return;
    // Playlists are tiny; refresh them every time the window comes back so
    // changes made through the CLI/MCP are visible even if an event was missed.
    unawaited(app.refreshCollections());
    if (!canOpenDirectories) return;
    unawaited(app.rescanLibraryIfStale());
  }

  /// Detail pages live in the content navigator on desktop, so the rail stays
  /// visible. Selecting a destination closes any detail page first.
  void _select(int index) {
    final app = context.read<AppState>();
    if (app.nowPlayingOpen) app.setNowPlayingOpen(false);
    _contentNavigatorKey.currentState?.popUntil((route) => route.isFirst);
    _index.value = index;
  }

  /// Ctrl F: the header field is the search entry, so focus it in place
  /// instead of jumping to the search tab (which still owns the results).
  void _focusHeaderSearch() {
    // The search tab hides the header field because its own is right there.
    if (_index.value == 1) {
      _searchKey.currentState?.focusSearch();
      return;
    }
    final bar = _topBarKey.currentState;
    if (bar == null) {
      _openSearch();
      return;
    }
    bar.focusSearch();
  }

  /// Enter in the header field: run the query on the search tab and leave the
  /// text in both fields so they never disagree.
  void _submitHeaderSearch(String query) {
    _select(1);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchKey.currentState?.search(query),
    );
  }

  void _contentBack() {
    final navigator = _contentNavigatorKey.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.maybePop();
      return;
    }
    _desktopBack();
  }

  void _openSearch() {
    _select(1);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchKey.currentState?.focusSearch(),
    );
  }

  /// Esc / Alt+Left on desktop: close dialogs first, then the top detail
  /// route, otherwise fall back to the home tab like the Android back button.
  void _desktopBack() {
    final app = context.read<AppState>();
    if (app.nowPlayingOpen) {
      app.setNowPlayingOpen(false);
      return;
    }
    final root = Navigator.of(context, rootNavigator: true);
    if (root.canPop()) {
      root.maybePop();
      return;
    }
    final navigator = _contentNavigatorKey.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.maybePop();
      return;
    }
    if (_index.value != 0) _select(0);
  }

  /// Android back returns to the home tab before leaving the app, matching the
  /// stock music app. On the home tab the system handles the exit normally.
  void _handleBack(bool didPop, Object? result) {
    if (didPop) return;
    if (_index.value != 0) _select(0);
  }

  /// Tab content plus the mini player, shared by the phone shell and the
  /// desktop content navigator.
  Widget _content() {
    return Column(
      children: [
        Expanded(child: _tabsView()),
        const AnimatedSize(
          duration: Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: MiniPlayer(),
        ),
      ],
    );
  }

  /// The four tabs without the phone mini player. Wide layouts put the shared
  /// transport bar below the content instead.
  Widget _tabsView() {
    return ValueListenableBuilder<int>(
      valueListenable: _index,
      builder: (context, index, _) {
        return IndexedStack(index: index, children: _pages);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return ValueListenableBuilder<int>(
      valueListenable: _index,
      builder: (context, index, _) {
        final wide = usesDesktopShell(context);

        final Widget shell;
        if (wide) {
          final queueOpen = app.playQueueOpen;
          // The 236px sidebar only pays for itself when the window still has
          // room for a usable grid beside it, so narrow desktops fall back to
          // the collapsed rail regardless of the saved preference.
          final canExpandSidebar =
              MediaQuery.sizeOf(context).width >= kSidebarAutoCollapseWidth;
          final sidebarCollapsed =
              app.sidebarCollapsed ?? !canExpandSidebar;
          shell = Scaffold(
            body: Column(
              children: [
                // Nuclear-style header: one full-width strip above the rail,
                // the content and the queue dock, so search and the window
                // actions never move and never belong to a single page. The
                // docked player brings its own top bar, so it opts out.
                if (!app.nowPlayingOpen)
                  ValueListenableBuilder<int>(
                    valueListenable: _navDepth,
                    builder: (context, depth, _) => ShellTopBar(
                      key: _topBarKey,
                      sidebarCollapsed: sidebarCollapsed,
                      showSearch: index != 1,
                      canGoBack: depth > 1,
                      onBack: _contentBack,
                      onSubmitSearch: _submitHeaderSearch,
                      onShortcuts: () => showDesktopShortcutHelp(context),
                      queueOpen: queueOpen,
                      onToggleQueue: () => app.setPlayQueueOpen(!queueOpen),
                    ),
                  ),
                Expanded(
                  child: Row(
                    children: [
                      SafeArea(
                        right: false,
                        child: AppSidebar(
                          index: index,
                          collapsed: sidebarCollapsed,
                          onSelect: _select,
                          onOpenAgent: () {
                            _select(3);
                            SettingsNavigation.open(SettingsSection.agent);
                          },
                          onToggleCollapsed: canExpandSidebar
                              ? () => app.setSidebarCollapsed(!sidebarCollapsed)
                              : null,
                        ),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Navigator(
                              key: _contentNavigatorKey,
                              observers: [_depthObserver],
                              onGenerateRoute: (_) => MaterialPageRoute(
                                builder: (_) => _tabsView(),
                              ),
                            ),
                            // The now-playing view lives above the tab
                            // content so the rail, docked queue and
                            // transport bar stay usable, like
                            // MusicPlayer2's main window.
                            if (app.nowPlayingOpen)
                              const PlayerPage(inShell: true),
                          ],
                        ),
                      ),
                      if (queueOpen) ...[
                        const VerticalDivider(width: 1),
                        PlayQueuePanel(
                          onClose: () => app.setPlayQueueOpen(false),
                        ),
                      ],
                    ],
                  ),
                ),
                DesktopPlayerBar(
                  queueOpen: queueOpen,
                  onToggleQueue: () => app.setPlayQueueOpen(!queueOpen),
                ),
              ],
            ),
          );
        } else if (app.nowPlayingOpen) {
          // On a phone the now-playing view is a full-screen sheet. Leaving the
          // tab bar under it would cover the 歌词/下载/队列/定时 row and imply a
          // tab you can leave the player through; the page has its own chevron.
          shell = const Scaffold(body: PlayerPage(inShell: true));
        } else {
          shell = Scaffold(
            // Narrow desktop windows cannot fit the rail and the dock, so the
            // phone navigation bar plus the mini player carry navigation.
            body: _content(),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                NavigationBar(
                  selectedIndex: _phoneTabs.indexOf(index).clamp(0, 3),
                  onDestinationSelected: (slot) => _select(_phoneTabs[slot]),
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_rounded),
                      label: '首页',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.library_music_outlined),
                      selectedIcon: Icon(Icons.library_music_rounded),
                      label: '曲库',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.search_rounded),
                      selectedIcon: Icon(Icons.search_rounded),
                      label: '搜索',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.person_outline_rounded),
                      selectedIcon: Icon(Icons.person_rounded),
                      label: '我的',
                    ),
                  ],
                ),
              ],
            ),
          );
        }

        // Installed for every window size: the handler lives on
        // HardwareKeyboard, and a narrow desktop window still wants F11 and
        // the transport keys.
        //
        // The wide shell exposes its content navigator so the docked now-playing
        // view can open search results and other detail pages without covering
        // the rail, the docked queue or the transport bar.
        final Widget shellBody = wide
            ? ShellNavigation(
                navigatorKey: _contentNavigatorKey,
                child: shell,
              )
            : shell;
        final Widget body = DesktopShortcuts(
          onSearch: _focusHeaderSearch,
          onBack: _desktopBack,
          onSelectTab: _select,
          onToggleQueue: () => app.setPlayQueueOpen(!app.playQueueOpen),
          child: shellBody,
        );

        return PopScope(
          canPop: index == 0,
          onPopInvokedWithResult: _handleBack,
          child: body,
        );
      },
    );
  }
}

/// Counts the content navigator's stack so the header knows when its back
/// chevron has somewhere to go. The initial route counts as one.
class _ContentDepth extends NavigatorObserver {
  _ContentDepth(this.onChanged);

  final ValueChanged<int> onChanged;
  int _depth = 0;

  void _emit(int value) {
    _depth = value;
    onChanged(_depth);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _emit(_depth + 1);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _emit(_depth - 1);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _emit(_depth - 1);
}
