import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/search_intent.dart';
import 'pages/home_page.dart';
import 'pages/library_page.dart';
import 'pages/search_page.dart';
import 'pages/settings_page.dart';
import 'theme.dart';
import 'widgets/brand_mark.dart';
import 'widgets/mini_player.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final GlobalKey<SearchPageState> _searchKey = GlobalKey<SearchPageState>();
  int _index = 0;
  SearchIntent? _searchIntent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final intent = context.read<SearchIntent>();
    if (identical(intent, _searchIntent)) return;
    _searchIntent?.removeListener(_handleSearchIntent);
    _searchIntent = intent;
    intent.addListener(_handleSearchIntent);
  }

  @override
  void dispose() {
    _searchIntent?.removeListener(_handleSearchIntent);
    super.dispose();
  }

  /// Opens the search tab for a request coming from another page, such as the
  /// artist/album links on the player.
  void _handleSearchIntent() {
    final intent = _searchIntent;
    final query = intent?.query;
    if (intent == null || query == null || query.isEmpty) return;
    final type = intent.type;
    setState(() => _index = 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchKey.currentState?.search(query, type: type);
    });
  }

  void _select(int index) {
    setState(() => _index = index);
  }

  void _openSearch() {
    setState(() => _index = 1);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchKey.currentState?.focusSearch(),
    );
  }

  /// Android back returns to the home tab before leaving the app, matching the
  /// stock music app. On the home tab the system handles the exit normally.
  void _handleBack(bool didPop, Object? result) {
    if (didPop) return;
    if (_index != 0) _select(0);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 920;

    final pages = <Widget>[
      HomePage(onOpenSearch: _openSearch, onOpenLibrary: () => _select(2)),
      SearchPage(key: _searchKey, showBack: false),
      LibraryPage(onOpenSearch: _openSearch),
      const SettingsPage(),
    ];

    final Widget shell;
    if (wide) {
      shell = Scaffold(
        body: Row(
          children: [
            SafeArea(
              right: false,
              child: NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: _select,
                labelType: NavigationRailLabelType.all,
                minWidth: 78,
                groupAlignment: -0.9,
                leading: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 14),
                  child: BrandMark(size: 38, radius: 12),
                ),
                destinations: const [
                  NavigationRailDestination(
                    icon: Icon(Icons.home_rounded),
                    selectedIcon: Icon(Icons.home_rounded),
                    label: Text('首页'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.search_rounded),
                    selectedIcon: Icon(Icons.search_rounded),
                    label: Text('搜索'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.library_music_rounded),
                    selectedIcon: Icon(Icons.library_music_rounded),
                    label: Text('音乐库'),
                  ),
                  NavigationRailDestination(
                    icon: Icon(Icons.settings_rounded),
                    selectedIcon: Icon(Icons.settings_rounded),
                    label: Text('设置'),
                  ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: IndexedStack(index: _index, children: pages),
                  ),
                  const AnimatedSize(
                    duration: Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: MiniPlayer(),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      shell = Scaffold(
        body: Column(
          children: [
            Expanded(
              child: IndexedStack(index: _index, children: pages),
            ),
            const AnimatedSize(
              duration: Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: MiniPlayer(),
            ),
          ],
        ),
        bottomNavigationBar: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Divider(height: 1, thickness: 1, color: context.subtleBorder),
            NavigationBar(
              selectedIndex: _index,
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

    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: _handleBack,
      child: shell,
    );
  }
}
