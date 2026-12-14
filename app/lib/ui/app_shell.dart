import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/platform_actions.dart';
import 'pages/home_page.dart';
import 'pages/library_page.dart';
import 'pages/player_page.dart';
import 'pages/search_page.dart';
import 'pages/settings/settings_nav.dart';
import 'pages/settings/settings_shell.dart';
import 'responsive.dart';
import 'shell_navigation.dart';
import 'theme.dart';
import 'widgets/brand_mark.dart';
import 'widgets/common.dart';
import 'widgets/desktop_player_bar.dart';
import 'widgets/desktop_shortcuts.dart';
import 'widgets/mini_player.dart';
import 'widgets/play_queue_panel.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  final GlobalKey<SearchPageState> _searchKey = GlobalKey<SearchPageState>();
  final GlobalKey<NavigatorState> _contentNavigatorKey =
      GlobalKey<NavigatorState>();
  final ValueNotifier<int> _index = ValueNotifier<int>(0);

  late final List<Widget> _pages = <Widget>[
    HomePage(onOpenSearch: _openSearch, onOpenLibrary: () => _select(2)),
    SearchPage(key: _searchKey, showBack: false),
    LibraryPage(onOpenSearch: _openSearch),
    const SettingsPage(),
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
          shell = Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      SafeArea(
                        right: false,
                        child: SizedBox(
                          width: 78,
                          child: Column(
                            children: [
                              Expanded(
                                child: NavigationRail(
                                  selectedIndex: index,
                                  onDestinationSelected: _select,
                                  labelType: NavigationRailLabelType.all,
                                  minWidth: 78,
                                  groupAlignment: -0.9,
                                  leading: const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 14),
                                    child: BrandMark(size: 38, radius: 12),
                                  ),
                                  destinations: [
                                    NavigationRailDestination(
                                      icon: ClickCursor(
                                        child: Icon(Icons.home_rounded),
                                      ),
                                      selectedIcon: ClickCursor(
                                        child: Icon(Icons.home_rounded),
                                      ),
                                      label: ClickCursor(child: Text('首页')),
                                    ),
                                    NavigationRailDestination(
                                      icon: ClickCursor(
                                        child: Icon(Icons.search_rounded),
                                      ),
                                      selectedIcon: ClickCursor(
                                        child: Icon(Icons.search_rounded),
                                      ),
                                      label: ClickCursor(child: Text('搜索')),
                                    ),
                                    NavigationRailDestination(
                                      icon: ClickCursor(
                                        child: Icon(Icons.library_music_rounded),
                                      ),
                                      selectedIcon: ClickCursor(
                                        child: Icon(Icons.library_music_rounded),
                                      ),
                                      label: ClickCursor(child: Text('音乐库')),
                                    ),
                                    NavigationRailDestination(
                                      icon: ClickCursor(
                                        child: Icon(Icons.settings_rounded),
                                      ),
                                      selectedIcon: ClickCursor(
                                        child: Icon(Icons.settings_rounded),
                                      ),
                                      label: ClickCursor(child: Text('设置')),
                                    ),
                                  ],
                                ),
                              ),
                              const Divider(height: 1),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  _DeckAction(
                                    icon: Icons.smart_toy_rounded,
                                    tooltip: 'Agent 接入（设置 · Agent 接入）',
                                    statusDot: true,
                                    onTap: () {
                                      _select(3);
                                      SettingsNavigation.open(
                                        SettingsSection.agent,
                                      );
                                    },
                                  ),
                                  const SizedBox(width: 6),
                                  _DeckAction(
                                    icon: Icons.keyboard_rounded,
                                    tooltip: '键盘快捷键 (?)',
                                    onTap: () =>
                                        showDesktopShortcutHelp(context),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                            ],
                          ),
                        ),
                      ),
                      const VerticalDivider(width: 1),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Navigator(
                              key: _contentNavigatorKey,
                              onGenerateRoute: (_) => MaterialPageRoute(
                                builder: (_) => _tabsView(),
                              ),
                            ),
                            // The now-playing view lives above the tab content
                            // so the rail, docked queue and transport bar stay
                            // usable, like MusicPlayer2's main window.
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
        } else {
          shell = Scaffold(
            // Narrow desktop windows cannot fit the rail and the dock, so the
            // now-playing view fills the body above the phone navigation bar.
            body: app.nowPlayingOpen
                ? const PlayerPage(inShell: true)
                : _content(),
            bottomNavigationBar: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Divider(height: 1, thickness: 1, color: context.subtleBorder),
                NavigationBar(
                  selectedIndex: index,
                  onDestinationSelected: _select,
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.home_outlined),
                      selectedIcon: Icon(Icons.home_rounded),
                      label: '首页',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.search_rounded),
                      selectedIcon: Icon(Icons.search_rounded),
                      label: '搜索',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.library_music_outlined),
                      selectedIcon: Icon(Icons.library_music_rounded),
                      label: '音乐库',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings_rounded),
                      label: '设置',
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
          onSearch: _openSearch,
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

/// Compact entry at the bottom of the desktop rail ("the deck").
///
/// The rail is only 78px wide, so text labels got truncated to "Ag…"; these are
/// 30px hairline squares instead, sitting side by side under the settings item.
/// The agent one keeps a 5px accent dot, which is the only always-visible sign
/// that the MCP surface is live.
class _DeckAction extends StatefulWidget {
  const _DeckAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.statusDot = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool statusDot;

  @override
  State<_DeckAction> createState() => _DeckActionState();
}

class _DeckActionState extends State<_DeckAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final ink = context.neutral(_hover ? 0.88 : 0.58);
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Material(
          color: _hover ? context.neutral(0.06) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: widget.onTap,
            child: Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                border: Border.all(color: context.neutral(_hover ? 0.12 : 0.07)),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Stack(
                children: [
                  Center(child: Icon(widget.icon, size: 15, color: ink)),
                  if (widget.statusDot)
                    Positioned(
                      right: 4,
                      top: 4,
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                          color: AppColors.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
