import 'package:flutter/foundation.dart';

/// A one-shot request from a page outside the shell (for example the player)
/// to open the search tab with a query. The shell listens for changes and
/// clears nothing: each [open] bumps [serial], so handling it once per call is
/// enough even when the shell rebuilds for other reasons.
class SearchIntent extends ChangeNotifier {
  String? _query;
  String _type = 'song';
  int _serial = 0;

  String? get query => _query;

  /// One of `song`, `playlist` or `album`, matching the search tabs.
  String get type => _type;

  int get serial => _serial;

  void open(String query, {String type = 'song'}) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _query = trimmed;
    _type = type;
    _serial++;
    notifyListeners();
  }
}
