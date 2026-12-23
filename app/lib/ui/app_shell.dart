import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/export_service.dart';
import '../core/platform_actions.dart';
import '../core/tools_service.dart';
import '../core/update_service.dart';
import 'pages/home_page.dart';
import 'pages/library_page.dart';
import 'pages/player_page.dart';
import 'pages/playlists_page.dart';
import 'pages/search_page.dart';
import 'pages/settings/settings_shell.dart';
import 'pages/toolbox_page.dart';
import 'responsive.dart';
import 'shell_navigation.dart';
import 'widgets/agent_panel.dart';
import 'widgets/app_sidebar.dart';
import 'widgets/desktop_player_bar.dart';
import 'widgets/desktop_shortcuts.dart';
import 'widgets/mini_player.dart';
import 'widgets/phone_dock.dart';
import 'widgets/play_queue_panel.dart';
import 'widgets/shell_top_bar.dart';
import 'widgets/tools_pill.dart';
import 'widgets/update_pill.dart';
import 'theme.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  /// Page titles in `_pages` order; 工具 is a top-level destination everywhere.
  static const _titles = ['榜单', '我的', '设置', '歌单', '工具'];

  /// Index of the toolbox page in `_pages`, used by the sidebar and shortcuts.
  static const _toolboxIndex = 4;

  final GlobalKey<SearchPageState> _searchKey = GlobalKey<SearchPageState>();
  final GlobalKey<NavigatorState> _contentNavigatorKey =
      GlobalKey<NavigatorState>();
  final ValueNotifier<int> _index = ValueNotifier<int>(0);

  /// Soft cross-fade when the destination changes; the IndexedStack keeps
  /// every page's state, so only the incoming frame fades in.
  late final AnimationController _tabFade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  ToolsService? _tools;
  int _seenToolboxRequest = 0;

  late final List<Widget> _pages = <Widget>[
    HomePage(onOpenSearch: _openSearch, onOpenLibrary: () => _select(1)),
    LibraryPage(onOpenSearch: _openSearch),
    SettingsPage(onOpenSearch: _openSearch),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 启动检查只跑一次，受「启动时检查更新」开关控制；失败不打扰，
    // 真发现新版本才在 mini player 上方亮出浮条。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = context.read<AppState>();
      unawaited(
        UpdateService.instance.checkOnStartup(enabled: app.autoCheckUpdates),
      );
      // The toolbox job loop follows the shell on every platform so a
      // conversion started on the toolbox keeps reporting from any page; on
      // Android/iOS it also registers and runs the native codec worker.
      context.read<ToolsService>().start();
      context.read<ExportService>().start();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tools = context.read<ToolsService>();
    if (!identical(_tools, tools)) {
      _tools?.removeListener(_onToolsChanged);
      _tools = tools..addListener(_onToolsChanged);
      _seenToolboxRequest = tools.openRequest?.token ?? 0;
    }
  }

  @override
  void dispose() {
    _tabFade.dispose();
    _tools?.removeListener(_onToolsChanged);
    WidgetsBinding.instance.removeObserver(this);
    _index.dispose();
    super.dispose();
  }

  /// A page (currently the library) asked the toolbox to open with files.
  void _onToolsChanged() {
    final tools = _tools;
    if (!mounted || tools == null) return;
    final request = tools.openRequest;
    if (request == null || request.token == _seenToolboxRequest) return;
    _seenToolboxRequest = request.token;
    if (_index.value != _toolboxIndex) {
      _select(_toolboxIndex);
    }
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
    if (_index.value != index && !MediaQuery.disableAnimationsOf(context)) {
      _tabFade.forward(from: 0);
    }
    _index.value = index;
  }

  void _openSearch() {
    // 搜索挂在壳的内容导航里：桌面端侧栏、播放队列与底部播放条保持可见，
    // 不再把整窗占满；手机壳没有内容导航，回退为全屏路由。
    final route = MaterialPageRoute<void>(
      builder: (_) => SearchPage(key: _searchKey, showBack: true),
    );
    final contentNavigator = _contentNavigatorKey.currentState;
    if (contentNavigator != null) {
      contentNavigator.push(route);
    } else {
      Navigator.of(context, rootNavigator: true).push(route);
    }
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
        // Sits above the mini player, pushed by layout instead of floating over
        // it: a download finishing must never cover the transport controls.
        const UpdatePill(),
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
        return FadeTransition(
          opacity: Tween<double>(begin: 0.55, end: 1).animate(
            CurvedAnimation(parent: _tabFade, curve: Curves.easeOutCubic),
          ),
          child: IndexedStack(
            index: index,
            children: [
              ..._pages,
              // 歌单页懒加载：等首次切到这个 tab 才发起请求，骨架屏
              // 才有被看见的机会（其余页保持常驻）。
              PlaylistsPage(
                active: index == _pages.length,
                onOpenSearch: _openSearch,
              ),
              ToolboxPage(active: index == _toolboxIndex),
            ],
          ),
        );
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
          final sidebarCollapsed = app.sidebarCollapsed ?? !canExpandSidebar;
          shell = Scaffold(
            backgroundColor: Colors.transparent,
            body: Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              // Doubao-style header: a quiet strip above the
                              // rail and content. It is the brand cell plus a
                              // centred destination title and the window
                              // actions, with no search field - search is a
                              // destination of its own. The docked player
                              // brings its own top bar, so it opts out. The
                              // header stops at the queue dock so its actions
                              // ride the content column and the title stays
                              // centred over the content, not the window.
                              if (!app.nowPlayingOpen) ...[
                                ShellTopBar(
                                  title: _titles[index],
                                  sidebarCollapsed: sidebarCollapsed,
                                  onToggleSidebar: canExpandSidebar
                                      ? () => app.setSidebarCollapsed(
                                          !sidebarCollapsed,
                                        )
                                      : null,
                                  onSearch: _openSearch,
                                  onShortcuts: () =>
                                      showDesktopShortcutHelp(context),
                                  themeMode: app.settings.themeMode,
                                  accentFromCover: app.accentFromCover,
                                  onThemeMode: app.setThemeMode,
                                  onToggleAccentFromCover: () => app
                                      .setAccentFromCover(!app.accentFromCover),
                                ),
                                const SizedBox(height: 12),
                              ],
                              Expanded(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    AppSidebar(
                                      index: index,
                                      collapsed: sidebarCollapsed,
                                      onSelect: _select,
                                      onOpenAgent: () =>
                                          AgentPanel.show(context),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Navigator(
                                            key: _contentNavigatorKey,
                                            onGenerateRoute: (_) =>
                                                MaterialPageRoute(
                                                  builder: (_) => _tabsView(),
                                                ),
                                          ),
                                          // The now-playing view lives above
                                          // the tab content so the rail, docked
                                          // queue and transport bar stay usable,
                                          // like MusicPlayer2's main window.
                                          if (app.nowPlayingOpen)
                                            const PlayerPage(inShell: true),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (queueOpen) ...[
                          const SizedBox(width: 12),
                          PlayQueuePanel(
                            onClose: () => app.setPlayQueueOpen(false),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const UpdatePill(),
                ToolsPill(onOpen: () => _select(_toolboxIndex)),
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
          // Android draws edge to edge, so without this the greeting and the
          // chart rows slide under the clock. Clearing the status bar once here
          // keeps home, playlists and the library under one rule, and the
          // strip above stays the app background instead of showing song rows
          // behind the system icons.
          final topInset = MediaQuery.paddingOf(context).top;
          shell = Scaffold(
            backgroundColor: Colors.transparent,
            // Narrow desktop windows cannot fit the rail and the dock, so the
            // phone navigation bar plus the mini player carry navigation.
            body: Stack(
              children: [
                // Painted behind the status bar so the area above the content
                // matches the page instead of flashing the window colour.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: topInset,
                  child: ColoredBox(
                    color: Theme.of(context).scaffoldBackgroundColor,
                  ),
                ),
                Positioned.fill(
                  top: topInset,
                  // Pages that already reserve the status bar themselves (the
                  // search field, the settings list, the library's app bar) must not
                  // reserve it twice.
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: _content(),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: PhoneDock(
              selected: phoneNavSlot(index),
              onSelected: (slot) => _select(phoneTabOrder[slot]),
              destinations: const [
                PhoneDockDestination(
                  icon: Icons.leaderboard_outlined,
                  selectedIcon: Icons.leaderboard_rounded,
                  label: '榜单',
                ),
                PhoneDockDestination(
                  icon: Icons.queue_music_outlined,
                  selectedIcon: Icons.queue_music_rounded,
                  label: '歌单',
                ),
                PhoneDockDestination(
                  icon: Icons.library_music_outlined,
                  selectedIcon: Icons.library_music_rounded,
                  label: '我的',
                ),
                PhoneDockDestination(
                  icon: Icons.settings_outlined,
                  selectedIcon: Icons.settings_rounded,
                  label: '设置',
                ),
                PhoneDockDestination(
                  icon: Icons.build_circle_outlined,
                  selectedIcon: Icons.build_circle_rounded,
                  label: '工具',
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
            ? ShellNavigation(navigatorKey: _contentNavigatorKey, child: shell)
            : shell;
        final Widget body = DesktopShortcuts(
          onSearch: _openSearch,
          onBack: _desktopBack,
          onSelectTab: _select,
          onToggleQueue: () => app.setPlayQueueOpen(!app.playQueueOpen),
          child: shellBody,
        );

        final themed = ColoredBox(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _SonicShoreBackground(
                accent: AppColors.accent,
                dark: Theme.of(context).brightness == Brightness.dark,
              ),
              body,
            ],
          ),
        );

        return PopScope(
          canPop: index == 0,
          onPopInvokedWithResult: _handleBack,
          child: themed,
        );
      },
    );
  }
}

/// Ambient "sonic shore" backdrop: soft accent-tinted glows behind the shell.
///
/// This gives Soundisle its own atmosphere (ink + aurora tide) without fighting
/// content. It is deliberately cheap (no animation, a few gradients) and reacts
/// to the active accent, including cover-derived colors.
class _SonicShoreBackground extends StatelessWidget {
  const _SonicShoreBackground({required this.accent, required this.dark});

  final Color accent;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final base = dark ? const Color(0xFF070A12) : const Color(0xFFF4F6FC);
    final glowA = accent.withValues(alpha: dark ? 0.22 : 0.14);
    final glowB = AppColors.accentAlt.withValues(alpha: dark ? 0.16 : 0.10);
    final glowC = accent.withValues(alpha: dark ? 0.10 : 0.07);
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(color: base),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Top-left aurora bloom.
            Align(
              alignment: const Alignment(-1.15, -1.1),
              child: Container(
                width: 520,
                height: 520,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [glowA, glowA.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
            // Right-side tide glow.
            Align(
              alignment: const Alignment(1.1, -0.2),
              child: Container(
                width: 420,
                height: 420,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [glowB, glowB.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
            // Lower warm echo to keep the stage from feeling flat.
            Align(
              alignment: const Alignment(-0.2, 1.15),
              child: Container(
                width: 520,
                height: 360,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [glowC, glowC.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
            // A faint vertical sheen so glass panels have something to catch.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: dark ? 0.03 : 0.35),
                    Colors.transparent,
                    dark
                        ? Colors.black.withValues(alpha: 0.12)
                        : Colors.transparent,
                  ],
                  stops: const [0.0, 0.42, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
